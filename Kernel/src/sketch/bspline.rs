// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! B-splines said by their poles, as FreeCAD and OpenCascade say them: a
//! degree, the poles with a weight each, and the distinct knots with how many
//! times each counts. A periodic one lists its poles once and its knots over
//! one period, the first and the last a period apart and counting the same.
//!
//! springrep takes a polynomial spline of degree 3 or less as it is, open or
//! periodic. It has no profile segment for a rational spline, nor for one of
//! a higher degree, so such a spline goes in as its rational Bézier pieces,
//! one to each knot span: the same curve exactly, under one name.

use serde::Deserialize;
use springrep::{
    geom::{BSpline, Curve, NurbsCurve},
    math::{Vec2, Vec3},
    profile::Segment,
};

/// The highest degree springrep's own spline has.
const SPLINE_DEGREE: usize = 3;

/// A B-spline by its poles. `weights` is empty when every weight is 1.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub struct Poles {
    pub degree: usize,
    pub poles: Vec<[f64; 2]>,
    #[serde(default)]
    pub weights: Vec<f64>,
    pub knots: Vec<f64>,
    pub mults: Vec<usize>,
    #[serde(default)]
    pub periodic: bool,
}

/// The same spline with its knots written out one by one, as the textbooks
/// evaluate it. A periodic one is unrolled: its poles carry on round past the
/// last by `degree` more and its knots a period on, so the curve over one
/// period is the open algorithm's between `knots[degree]` and
/// `knots[poles.len()]`.
#[derive(Clone, Debug)]
pub struct Flat {
    pub degree: usize,
    pub knots: Vec<f64>,
    pub poles: Vec<[f64; 2]>,
    pub weights: Vec<f64>,
    pub periodic: bool,
}

impl Poles {
    fn weight(&self, i: usize) -> f64 {
        self.weights.get(i).copied().unwrap_or(1.0)
    }

    /// Whether it says a spline OpenCascade would take, and why not.
    pub fn check(&self) -> Result<(), String> {
        let (p, n, m) = (self.degree, self.poles.len(), self.knots.len());
        if p == 0 {
            return Err("a B-spline's degree is at least 1".into());
        }
        if n <= p {
            return Err(format!("a B-spline of degree {p} needs more than {p} poles, not {n}"));
        }
        if !self.weights.is_empty() && self.weights.len() != n {
            return Err(format!("a B-spline of {n} poles has {} weights", self.weights.len()));
        }
        if self.weights.iter().any(|w| !(w.is_finite() && *w > 0.0)) {
            return Err("a B-spline's weights are above 0".into());
        }
        if self.poles.iter().flatten().any(|x| !x.is_finite()) {
            return Err("a B-spline's poles are finite".into());
        }
        if m < 2 || self.mults.len() != m {
            return Err("a B-spline has two knots or more, each with how many times it counts".into());
        }
        if self.knots.iter().any(|k| !k.is_finite()) || self.knots.windows(2).any(|w| w[1] <= w[0]) {
            return Err("a B-spline's knots rise".into());
        }
        if self.mults.contains(&0) {
            return Err("a B-spline's knots each count once or more".into());
        }
        if self.periodic {
            if self.mults[0] != self.mults[m - 1] {
                return Err("a periodic B-spline's first and last knots count the same".into());
            }
            if self.mults.iter().any(|&k| k > p) {
                return Err(format!("a periodic B-spline's knots count {p} times at most"));
            }
            let counted: usize = self.mults[..m - 1].iter().sum();
            if counted != n {
                return Err(format!("a periodic B-spline of {n} poles has knots counting {counted} over a period"));
            }
        } else {
            if self.mults.iter().any(|&k| k > p + 1) {
                return Err(format!("a B-spline's knots count {} times at most", p + 1));
            }
            if self.mults[1..m - 1].iter().any(|&k| k > p) {
                return Err(format!("a B-spline's inner knots count {p} times at most"));
            }
            let counted: usize = self.mults.iter().sum();
            if counted != n + p + 1 {
                return Err(format!(
                    "a B-spline of {n} poles and degree {p} has knots counting {}, not {counted}",
                    n + p + 1
                ));
            }
        }
        Ok(())
    }

    /// Its knots written out one by one, a periodic one unrolled.
    ///
    /// OpenCascade puts a periodic spline's first knot at the last place it
    /// counts in the written-out vector at position `degree`, and ties the
    /// basis function at position `i` to the pole at `i mod n`
    /// (`BSplCLib::KnotSequence`, `BSplCLib::PoleIndex`). Over one period
    /// the written-out knots are the distinct ones each repeated, the last
    /// left out: `s₀ … sₙ₋₁`, and on beyond as `sⱼ₊ₙ = sⱼ + period`.
    pub fn flat(&self) -> Result<Flat, String> {
        self.check()?;
        let (p, n, m) = (self.degree, self.poles.len(), self.knots.len());
        let repeat = |upto: usize| -> Vec<f64> {
            self.knots[..upto]
                .iter()
                .zip(&self.mults)
                .flat_map(|(&k, &times)| std::iter::repeat_n(k, times))
                .collect()
        };
        if !self.periodic {
            return Ok(Flat {
                degree: p,
                knots: repeat(m),
                poles: self.poles.clone(),
                weights: (0..n).map(|i| self.weight(i)).collect(),
                periodic: false,
            });
        }
        let period = self.knots[m - 1] - self.knots[0];
        let one = repeat(m - 1);
        let at = |j: isize| -> f64 {
            let n = n as isize;
            one[j.rem_euclid(n) as usize] + j.div_euclid(n) as f64 * period
        };
        let shift = self.mults[0] as isize - 1 - p as isize;
        Ok(Flat {
            degree: p,
            knots: (0..=n + 2 * p).map(|i| at(i as isize + shift)).collect(),
            poles: (0..n + p).map(|i| self.poles[i % n]).collect(),
            weights: (0..n + p).map(|i| self.weight(i % n)).collect(),
            periodic: true,
        })
    }

    /// The same spline run the other way: its poles, weights and knots in
    /// the opposite order, each knot reflected about the middle of the
    /// domain, so the parameter covers the same range.
    ///
    /// A periodic one's poles are turned round as well as reversed: the
    /// basis function at its first knot belongs to pole 0 (see `flat`), and
    /// after the reflection the one there belonged to pole `degree − m`,
    /// `m` the first knot's count. An open one's is `−1`, which is plain
    /// reversal.
    pub fn reversed(&self) -> Poles {
        let (a, b) = (self.knots[0], self.knots[self.knots.len() - 1]);
        let n = self.poles.len() as isize;
        let lead = if self.periodic { self.degree as isize - self.mults[0] as isize } else { -1 };
        let from = |i: usize| (lead - i as isize).rem_euclid(n) as usize;
        let mut out = self.clone();
        out.poles = (0..self.poles.len()).map(|i| self.poles[from(i)]).collect();
        if !self.weights.is_empty() {
            out.weights = (0..self.weights.len()).map(|i| self.weights[from(i)]).collect();
        }
        out.knots = self.knots.iter().rev().map(|k| a + b - k).collect();
        out.mults.reverse();
        out
    }

    /// The pieces of profile it makes: springrep's own spline when it can
    /// take it whole, otherwise its Bézier pieces.
    pub fn segments(&self) -> Result<Vec<Segment>, String> {
        let flat = self.flat()?;
        if !flat.is_rational() && flat.degree <= SPLINE_DEGREE && (flat.periodic || !flat.is_closed()) {
            return Ok(vec![Segment::Spline { curve: flat.spline()?, reversed: false }]);
        }
        Ok(flat.beziers())
    }

    /// The curve in the sketch's own coordinates, z = 0: springrep's spline
    /// where it can take it, otherwise a NURBS curve.
    pub fn curve(&self) -> Result<Curve, String> {
        let flat = self.flat()?;
        if !flat.is_rational() && flat.degree <= SPLINE_DEGREE {
            return Ok(Curve::BSpline(flat.spline()?));
        }
        let points = flat.poles.iter().map(|p| Vec3::new(p[0], p[1], 0.0)).collect();
        let weights = flat.is_rational().then(|| flat.weights.clone());
        NurbsCurve::new(flat.degree, flat.knots.clone(), points, weights)
            .map(|c| Curve::Nurbs(Box::new(c)))
            .map_err(|e| e.to_string())
    }

    /// Where it starts and where it ends.
    pub fn ends(&self) -> Result<([f64; 2], [f64; 2]), String> {
        let flat = self.flat()?;
        let (a, b) = flat.domain();
        Ok((flat.at(a), flat.at(b)))
    }
}

impl Flat {
    pub fn is_rational(&self) -> bool {
        self.weights.iter().any(|&w| (w - self.weights[0]).abs() > 1e-12 * self.weights[0])
    }

    pub fn domain(&self) -> (f64, f64) {
        (self.knots[self.degree], self.knots[self.poles.len()])
    }

    /// Whether it comes back to where it began.
    pub fn is_closed(&self) -> bool {
        let (a, b) = self.domain();
        let (p, q) = (self.at(a), self.at(b));
        self.periodic || (p[0] - q[0]).hypot(p[1] - q[1]) <= super::JOIN
    }

    /// springrep's spline, for one of degree 3 or less with equal weights.
    fn spline(&self) -> Result<BSpline, String> {
        let points: Vec<Vec3> = self.poles.iter().map(|p| Vec3::new(p[0], p[1], 0.0)).collect();
        if self.periodic {
            BSpline::periodic(self.degree, self.knots.clone(), points)
        } else {
            BSpline::new(self.degree, self.knots.clone(), points)
        }
        .map_err(|e| e.to_string())
    }

    /// The span `[knots[k], knots[k + 1])` that holds `t`, kept inside the
    /// domain and off empty spans.
    fn span(&self, t: f64) -> usize {
        let (p, n) = (self.degree, self.poles.len());
        let mut k = p;
        while k + 1 < n && self.knots[k + 1] <= t {
            k += 1;
        }
        k
    }

    /// The polar form of the span `k`'s piece at `args`, one for each
    /// degree, in homogeneous coordinates `(w·x, w·y, w)`: de Boor's steps
    /// with a different parameter at each. With every argument `t` it is the
    /// point at `t`; with `a` taken `degree − j` times and `b` taken `j`
    /// times, it is control point `j` of the piece from `a` to `b` as a
    /// Bézier (L. Ramshaw, "Blossoms are polar forms", CAGD 6(4), 1989).
    fn blossom(&self, k: usize, args: &[f64]) -> [f64; 3] {
        let p = self.degree;
        let u = &self.knots;
        let mut d: Vec<[f64; 3]> = (0..=p)
            .map(|j| {
                let i = k - p + j;
                let (q, w) = (self.poles[i], self.weights[i]);
                [q[0] * w, q[1] * w, w]
            })
            .collect();
        for r in 1..=p {
            let t = args[r - 1];
            for j in (r..=p).rev() {
                let i = k - p + j;
                let width = u[i + p + 1 - r] - u[i];
                let a = if width == 0.0 { 0.0 } else { (t - u[i]) / width };
                d[j] = [0, 1, 2].map(|c| d[j - 1][c] * (1.0 - a) + d[j][c] * a);
            }
        }
        d[p]
    }

    /// The point at `t`, inside the domain.
    pub fn at(&self, t: f64) -> [f64; 2] {
        let h = self.blossom(self.span(t), &vec![t; self.degree]);
        [h[0] / h[2], h[1] / h[2]]
    }

    /// The curve as rational Béziers, one to each knot span in the domain,
    /// end to end; a single span that closes on itself is halved, since a
    /// profile takes only a circle or a periodic spline as a loop alone.
    pub fn beziers(&self) -> Vec<Segment> {
        let p = self.degree;
        let (a, b) = self.domain();
        let mut cuts: Vec<f64> = vec![a];
        cuts.extend(self.knots.iter().copied().filter(|&k| k > a && k < b));
        cuts.push(b);
        cuts.dedup();
        if cuts.len() == 2 && self.is_closed() {
            cuts.insert(1, (a + b) / 2.0);
        }
        cuts.windows(2)
            .map(|w| {
                let (s, e) = (w[0], w[1]);
                let k = self.span((s + e) / 2.0);
                let (ctrl, weights) = (0..=p)
                    .map(|j| {
                        let mut args = vec![s; p - j];
                        args.extend(std::iter::repeat_n(e, j));
                        let h = self.blossom(k, &args);
                        (Vec2::new(h[0] / h[2], h[1] / h[2]), h[2])
                    })
                    .unzip();
                Segment::Bezier { ctrl, weights }
            })
            .collect()
    }
}

#[cfg(test)]
mod tests;
