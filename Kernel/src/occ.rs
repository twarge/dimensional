// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! A solid as OpenCascade's BREP text, the form FreeCAD stores each object's shape in: the
//! other way from `brep.rs`, which reads it.
//!
//! The kernel and OpenCascade keep a solid alike: faces on surfaces, each bounded by loops of
//! edges on curves, an edge of a closed surface used twice where the surface meets itself, an
//! edge with no length where it comes to a point, and for every use of an edge by a face its
//! course in the surface's own parameters, by the edge's parameter. The five simple surfaces,
//! the swept ones and the conics run by the same parameters in both. So a solid is written as
//! it stands: its surfaces and curves exactly, each spline over just the stretch its edge or
//! face uses (which is how one that closes on itself is given the ends OpenCascade wants), and
//! each course on a surface as a line where it is one, the kernel's own spline where it keeps
//! one, and otherwise a cubic through the points the kernel projects, with as many points as
//! bring it within a hundredth of the kernel's tolerance of the edge.
//!
//! Three things the kernel allows and OpenCascade does not are put OpenCascade's way. A face
//! may wind past a turn of its surface, as the land between a thread's turns winds round its
//! cylinder: it is written as a face for each turn from zero it lies in, cut along the
//! surface where each turn ends, and its edges are cut there with it. A face may run out along
//! an edge and back, where another part of the solid touches it: the edge is left out of that
//! face. And a cone may open past a right angle: it is the same cone measured the other way
//! along, with its normal turned over.
//!
//! What has no such form is refused, by name, and whoever asked writes that solid some other
//! way: a ruled surface, an ellipse longer across than along, a face that winds round
//! anything but the turns of a surface of revolution.
//!
//! The format is the one `brep.rs` describes, version 1.

use std::collections::{HashMap, HashSet};
use std::f64::consts::{FRAC_PI_2, PI, TAU};
use std::fmt::Write as _;

use springrep::{
    geom::{BSpline, Circle, Cone, Curve, Line, NurbsSurface, Surface},
    math::{Frame, Transform, Vec2, Vec3},
    topo::{Brep, CoedgeId, EdgeId, FaceId, PCurve, VertexId},
};

type Result<T> = std::result::Result<T, String>;

/// The least tolerance OpenCascade works to: nothing is written as nearer than this.
const LEAST: f64 = 1e-7;

/// How near a fitted course brings its surface's point to its edge's before it is taken.
const FIT: f64 = 1e-9;

/// How far from its edge a course may leave its surface's point and still be written: the
/// edge is then said to be that loose.
const LOOSE: f64 = 1e-3;

/// A number as OpenCascade reads one.
fn num(x: f64) -> String {
    if x == 0.0 {
        return "0".into();
    }
    if (1e-5..1e16).contains(&x.abs()) { format!("{x}") } else { format!("{x:e}") }
}

fn vec(v: Vec3) -> String {
    format!("{} {} {}", num(v.x), num(v.y), num(v.z))
}

/// A frame as the simple curves and surfaces give theirs: where, the axis, and the two across.
fn frame(f: &Frame) -> String {
    format!("{} {} {} {}", vec(f.origin), vec(f.z), vec(f.x), vec(f.y))
}

/// A control point with its weight: `(w·x, w·y, w·z, w)`.
type H = [f64; 4];

fn mix(a: H, b: H, t: f64) -> H {
    std::array::from_fn(|i| a[i] + (b[i] - a[i]) * t)
}

/// Splines that share their knots: a curve is one row, a surface a row for each control point
/// across the way the knots run.
#[derive(Clone, Debug)]
struct Net {
    degree: usize,
    knots: Vec<f64>,
    rows: Vec<Vec<H>>,
}

impl Net {
    fn count(&self) -> usize {
        self.rows[0].len()
    }

    fn domain(&self) -> (f64, f64) {
        (self.knots[self.degree], self.knots[self.count()])
    }

    /// `t`, or the knot it is within rounding of.
    fn snapped(&self, t: f64) -> f64 {
        let (a, b) = self.domain();
        let slack = 1e-12 * (b - a).abs().max(t.abs()).max(1.0);
        self.knots.iter().copied().find(|k| (k - t).abs() <= slack).unwrap_or(t)
    }

    fn times(&self, t: f64) -> usize {
        self.knots.iter().filter(|&&k| k == t).count()
    }

    /// Puts the knot `t` in once more, which changes no point of the spline (Boehm 1980).
    fn insert(&mut self, t: f64) {
        let p = self.degree;
        let k = self.knots.iter().rposition(|&x| x <= t).expect("a knot at or before the one put in");
        for row in &mut self.rows {
            let mut out = Vec::with_capacity(row.len() + 1);
            for i in 0..=row.len() {
                if i + p <= k {
                    out.push(row[i]);
                } else if i > k || self.knots[i] == t {
                    out.push(row[i - 1]);
                } else {
                    let share = (t - self.knots[i]) / (self.knots[i + p] - self.knots[i]);
                    out.push(mix(row[i - 1], row[i], share));
                }
            }
            *row = out;
        }
        self.knots.insert(k + 1, t);
    }

    /// The stretch from `a` to `b`, both within the domain, as a spline that starts and ends on
    /// its first and last control points, in the same parameter.
    fn cut(&self, a: f64, b: f64) -> Result<Net> {
        let p = self.degree;
        let (lo, hi) = self.domain();
        let (a, b) = (self.snapped(a.max(lo)), self.snapped(b.min(hi)));
        if !(a < b) {
            return Err("a spline with no stretch of itself to be written over".into());
        }
        let mut s = self.clone();
        for t in [a, b] {
            while s.times(t) < p {
                s.insert(t);
            }
        }
        let from = s.knots.iter().rposition(|&k| k == a).expect("the knot just put in");
        let to = s.knots.iter().position(|&k| k == b).expect("the knot just put in");
        let mut knots = vec![a; p + 1];
        knots.extend_from_slice(&s.knots[from + 1..to]);
        knots.extend(std::iter::repeat_n(b, p + 1));
        let rows = s.rows.iter().map(|row| row[from - p..to].to_vec()).collect();
        Ok(Net { degree: p, knots, rows })
    }

    /// The stretch from `a` to `b` of a spline that may close on itself with `period`: there
    /// the stretch may start in any turn and run on past where the spline's own turn ends, up
    /// to one whole turn.
    fn over(&self, a: f64, b: f64, period: Option<f64>) -> Result<Net> {
        let (lo, hi) = self.domain();
        let slack = 1e-9 * (hi - lo).abs().max(1.0);
        let Some(period) = period else {
            if a < lo - slack || b > hi + slack {
                return Err("an edge or a face that runs past the end of its spline".into());
            }
            return self.cut(a, b);
        };
        let turn = self.cut(lo, hi)?;
        let turns = ((a - lo) / period + 1e-12).floor();
        let (from, to) = (a - turns * period, b - turns * period);
        let mut piece = if to <= hi + slack {
            turn.cut(from, to)?
        } else {
            if to - period > from + slack {
                return Err("an edge or a face that runs more than once round its spline".into());
            }
            let (first, second) = (turn.cut(from, hi)?, turn.cut(lo, to - period)?);
            let p = turn.degree;
            let mut knots = first.knots[..first.knots.len() - 1].to_vec();
            knots.extend(second.knots[p + 1..].iter().map(|k| k + period));
            let rows = (first.rows.iter().zip(&second.rows))
                .map(|(a, b)| a.iter().chain(&b[1..]).copied().collect())
                .collect();
            Net { degree: p, knots, rows }
        };
        for k in &mut piece.knots {
            *k += turns * period;
        }
        Ok(piece)
    }

    fn rational(&self) -> bool {
        self.rows.iter().flatten().any(|q| (q[3] - 1.0).abs() > 1e-15)
    }

    /// Each knot once, with how many times it counts.
    fn knots(knots: &[f64]) -> (usize, String) {
        let mut runs: Vec<(f64, usize)> = Vec::new();
        for &k in knots {
            match runs.last_mut() {
                Some((last, n)) if *last == k => *n += 1,
                _ => runs.push((k, 1)),
            }
        }
        (runs.len(), runs.iter().map(|(k, n)| format!(" {} {n}", num(*k))).collect())
    }

    /// The first row as a curve, in space or (`flat`) in a surface's parameters.
    fn curve(&self, flat: bool) -> String {
        let rational = self.rational();
        let (runs, knots) = Net::knots(&self.knots);
        let mut out = format!("7 {} 0 {} {} {runs} ", rational as u8, self.degree, self.count());
        for q in &self.rows[0] {
            let w = q[3];
            let _ = write!(out, " {} {}", num(q[0] / w), num(q[1] / w));
            if !flat {
                let _ = write!(out, " {}", num(q[2] / w));
            }
            if rational {
                let _ = write!(out, " {}", num(w));
            }
        }
        out + &knots
    }
}

fn homogeneous(points: &[Vec3], weights: Option<&[f64]>) -> Vec<H> {
    (points.iter().enumerate())
        .map(|(i, p)| {
            let w = weights.map_or(1.0, |w| w[i]);
            [p.x * w, p.y * w, p.z * w, w]
        })
        .collect()
}

/// A spline curve's net and the period it closes with, or neither for a line or a conic.
fn net(curve: &Curve) -> Option<(Net, Option<f64>)> {
    let plain = |s: &BSpline| Net {
        degree: s.degree(),
        knots: s.knots().to_vec(),
        rows: vec![homogeneous(s.control_points(), None)],
    };
    Some(match curve {
        Curve::BSpline(s) => (plain(s), s.period()),
        Curve::Intersection(c) => (plain(&c.approx), c.approx.period()),
        Curve::Nurbs(n) => (
            Net {
                degree: n.degree(),
                knots: n.knots().to_vec(),
                rows: vec![homogeneous(n.control_points(), n.weights())],
            },
            n.period(),
        ),
        Curve::Line(_) | Curve::Circle(_) | Curve::Ellipse(_) => return None,
    })
}

/// A curve in space as it is written: a line or a conic whole, a spline over `range`, or over
/// all of itself where no range is given and it does not close.
fn curve(curve: &Curve, range: Option<(f64, f64)>) -> Result<String> {
    Ok(match curve {
        Curve::Line(l) => {
            if (l.dir.norm() - 1.0).abs() > 1e-9 {
                return Err("a line that does not run by its length".into());
            }
            format!("1 {} {}", vec(l.origin), vec(l.dir))
        }
        Curve::Circle(c) => format!("2 {} {}", frame(&c.frame), num(c.radius)),
        Curve::Ellipse(e) => {
            if e.minor > e.major {
                return Err("an ellipse longer across than along".into());
            }
            format!("3 {} {} {}", frame(&e.frame), num(e.major), num(e.minor))
        }
        _ => {
            let (net, period) = net(curve).expect("a spline");
            let (a, b) = range.unwrap_or(net.domain());
            net.over(a, b, period)?.curve(false)
        }
    })
}

/// Whether a curve closes on itself as a spline does, with ends OpenCascade must be given.
fn closes_as_spline(curve: &Curve) -> bool {
    curve.period().is_some() && net(curve).is_some()
}

/// A spline surface over the stretch `(u, v)` of its parameters wherever it closes on itself,
/// and over all of itself wherever it does not.
fn spline_surface(s: &NurbsSurface, spans: [(f64, f64); 2]) -> Result<String> {
    let (nu, nv) = s.counts();
    let points = homogeneous(s.control_points(), s.weights());
    let (ku, kv) = s.knots();
    let (du, dv) = s.degrees();
    // Along u: a row for each v.
    let along_u = Net {
        degree: du,
        knots: ku.to_vec(),
        rows: (0..nv).map(|j| (0..nu).map(|i| points[i * nv + j]).collect()).collect(),
    };
    let ((u0, u1), (v0, v1)) = s.domain();
    let along_u = match s.u_period() {
        Some(period) => along_u.over(spans[0].0, spans[0].1, Some(period))?,
        None => along_u.cut(u0, u1)?,
    };
    let nu = along_u.count();
    // Along v: a row for each u.
    let along_v = Net {
        degree: dv,
        knots: kv.to_vec(),
        rows: (0..nu).map(|i| (0..nv).map(|j| along_u.rows[j][i]).collect()).collect(),
    };
    let along_v = match s.v_period() {
        Some(period) => along_v.over(spans[1].0, spans[1].1, Some(period))?,
        None => along_v.cut(v0, v1)?,
    };
    let nv = along_v.count();
    let rational = along_v.rational();
    let (runs_u, knots_u) = Net::knots(&along_u.knots);
    let (runs_v, knots_v) = Net::knots(&along_v.knots);
    let r = rational as u8;
    let mut out = format!("9 {r} {r} 0 0 {du} {dv} {nu} {nv} {runs_u} {runs_v} ");
    for row in &along_v.rows {
        for q in row {
            let w = q[3];
            let _ = write!(out, " {} {} {}", num(q[0] / w), num(q[1] / w), num(q[2] / w));
            if rational {
                let _ = write!(out, " {}", num(w));
            }
        }
    }
    Ok(out + &knots_u + &knots_v)
}

/// The half angle a cone is written with, which OpenCascade keeps within a right angle either
/// way, and whether the cone so written runs the other way along its length. One opened past
/// a right angle is the same cone, about the same axis, with the half turn taken off its
/// angle and its length measured backwards: which turns its own normal over.
fn cone(c: &Cone) -> Result<(f64, bool)> {
    let a = c.half_angle;
    let (angle, turned) = if a.abs() < FRAC_PI_2 { (a, false) } else { (a - PI.copysign(a), true) };
    if c.radius < 0.0 || angle.abs() < 1e-12 || angle.abs() > FRAC_PI_2 - 1e-12 {
        return Err("a cone measured from past its point, or with no slope".into());
    }
    Ok((angle, turned))
}

/// Whether a surface is written with its second parameter run backwards, and so its own
/// normal turned over.
fn turned(s: &Surface) -> bool {
    matches!(s, Surface::Cone(c) if cone(c).is_ok_and(|(_, turned)| turned))
}

/// A surface as it is written for a face that lies over `spans` of its parameters.
fn surface(s: &Surface, spans: [(f64, f64); 2]) -> Result<String> {
    Ok(match s {
        Surface::Plane(p) => format!("1 {}", frame(&p.frame)),
        Surface::Cylinder(c) => format!("2 {} {}", frame(&c.frame), num(c.radius)),
        Surface::Cone(c) => format!("3 {} {} {}", frame(&c.frame), num(c.radius), num(cone(c)?.0)),
        Surface::Sphere(s) => format!("4 {} {}", frame(&s.frame), num(s.radius)),
        Surface::Torus(t) => format!("5 {} {} {}", frame(&t.frame), num(t.major), num(t.minor)),
        Surface::Extrusion(e) => {
            let range = closes_as_spline(&e.curve).then_some(spans[0]);
            format!("6 {}\n{}", vec(e.dir), curve(&e.curve, range)?)
        }
        Surface::Revolution(r) => {
            let range = closes_as_spline(&r.curve).then_some(spans[1]);
            format!("7 {} {}\n{}", vec(r.origin), vec(r.axis), curve(&r.curve, range)?)
        }
        Surface::Nurbs(n) => spline_surface(n, spans)?,
        Surface::Ruled(_) => return Err("a ruled surface".into()),
    })
}

/// The whole turns of a full circle a surface's parameters may be moved by, along u and along
/// v: OpenCascade keeps such a face within one turn from zero. A parameter that closes as a
/// spline does is not moved: its surface is written over the face's own stretch.
fn turns(s: &Surface) -> [bool; 2] {
    let conic = |c: &Curve| matches!(c, Curve::Circle(_) | Curve::Ellipse(_));
    match s {
        Surface::Cylinder(_) | Surface::Cone(_) | Surface::Sphere(_) => [true, false],
        Surface::Torus(_) => [true, true],
        Surface::Revolution(r) => [true, conic(&r.curve)],
        Surface::Extrusion(e) => [conic(&e.curve), false],
        Surface::Plane(_) | Surface::Ruled(_) | Surface::Nurbs(_) => [false, false],
    }
}

/// Where a surface as it is written has a point the kernel has at given parameters: the
/// second parameter backwards where `back`, then moved by `shift`.
struct Placed {
    back: bool,
    shift: Vec2,
}

impl Placed {
    fn way(&self, d: Vec2) -> Vec2 {
        Vec2::new(d.x, if self.back { -d.y } else { d.y })
    }

    fn point(&self, p: Vec2) -> Vec2 {
        self.way(p) + self.shift
    }
}

/// An edge's course on a surface, by the edge's parameter.
enum Course {
    Line { origin: Vec2, dir: Vec2 },
    Spline(BSpline),
}

impl Course {
    fn at(&self, t: f64) -> Vec2 {
        match self {
            Course::Line { origin, dir } => *origin + *dir * t,
            Course::Spline(s) => {
                let p = s.eval(t);
                Vec2::new(p.x, p.y)
            }
        }
    }

    /// As it is written over `range`, on a surface written with its parameters as `to` puts
    /// the kernel's.
    fn text(&self, range: (f64, f64), to: &Placed) -> Result<String> {
        Ok(match self {
            Course::Line { origin, dir } => {
                let (origin, dir) = (to.point(*origin), to.way(*dir));
                let dir = &dir;
                if (dir.norm() - 1.0).abs() < 1e-14 {
                    format!("1 {} {} {} {}", num(origin.x), num(origin.y), num(dir.x), num(dir.y))
                } else {
                    // A line OpenCascade runs by its length; this one by the edge's parameter.
                    let (a, b) = (origin + *dir * range.0, origin + *dir * range.1);
                    format!(
                        "7 0 0 1 2 2  {} {} {} {} {} 2 {} 2",
                        num(a.x),
                        num(a.y),
                        num(b.x),
                        num(b.y),
                        num(range.0),
                        num(range.1)
                    )
                }
            }
            Course::Spline(s) => {
                let mut net = Net {
                    degree: s.degree(),
                    knots: s.knots().to_vec(),
                    rows: vec![homogeneous(s.control_points(), None)],
                };
                let (lo, hi) = net.domain();
                if range.0 > lo || range.1 < hi {
                    net = net.over(range.0, range.1, s.period())?;
                }
                for q in &mut net.rows[0] {
                    let at = to.point(Vec2::new(q[0], q[1]));
                    (q[0], q[1]) = (at.x, at.y);
                }
                net.curve(true)
            }
        })
    }
}

/// `count + 1` parameters evenly from `a` to `b`.
fn evenly(a: f64, b: f64, count: usize) -> Vec<f64> {
    (0..=count).map(|i| if i == count { b } else { a + (b - a) * i as f64 / count as f64 }).collect()
}

/// One use of an edge by a face.
struct Use {
    coedge: CoedgeId,
    edge: EdgeId,
    range: (f64, f64),
    course: Course,
    /// How far the surface's point on the course leaves the edge's own.
    off: f64,
    /// Where it starts and ends in the surface's parameters, the way the loop runs.
    ends: [Vec2; 2],
    /// A box its course lies in.
    span: [Vec2; 2],
    /// Whole periods it is moved by to meet the use before it in its loop.
    shift: Vec2,
    /// How its face's surface is written, in the first strip of a face that winds.
    to: Placed,
    /// Whether OpenCascade's loop runs against the edge here.
    turned: bool,
}

impl Use {
    /// Where it is at `t` in its surface's parameters as written.
    fn written(&self, t: f64) -> Vec2 {
        self.to.point(self.course.at(t))
    }

    /// Where between its ends it passes over a whole turn from zero, of the first `lines`.
    fn crossings(&self, lines: usize) -> Vec<f64> {
        let (t0, t1) = self.range;
        let ts = evenly(t0, t1, 256);
        let us: Vec<f64> = ts.iter().map(|&t| self.written(t).x).collect();
        let mut found = Vec::new();
        for line in 1..=lines {
            let at = line as f64 * TAU;
            for i in 0..ts.len() - 1 {
                if (us[i] >= at) == (us[i + 1] >= at) {
                    continue;
                }
                let (mut a, mut z) = (ts[i], ts[i + 1]);
                let rising = us[i + 1] >= at;
                for _ in 0..60 {
                    let mid = 0.5 * (a + z);
                    if (self.written(mid).x >= at) == rising { z = mid } else { a = mid }
                }
                found.push(0.5 * (a + z));
            }
        }
        found.sort_by(f64::total_cmp);
        // One that only touches a turn and comes back passes over nothing, nor does one
        // that reaches it at its end.
        let near = 1e-9 * (t1 - t0);
        let mut kept: Vec<f64> = Vec::new();
        for t in found {
            if t - t0 <= near || t1 - t <= near {
                continue;
            }
            match kept.last() {
                Some(last) if t - last <= near => {
                    kept.pop();
                }
                _ => kept.push(t),
            }
        }
        kept
    }

    /// The strip its stretch from `a` to `b` lies in, of a face cut at `lines` whole turns.
    /// A stretch along a cut is of the strip the face is beside it in: to the left of the
    /// way OpenCascade runs it, which is the kernel's way unless the face is turned.
    fn strip(&self, a: f64, b: f64, lines: usize) -> usize {
        if lines == 0 {
            return 0;
        }
        let (from, mid, to) = (self.written(a), self.written(0.5 * (a + b)), self.written(b));
        let turn = (mid.x / TAU).round();
        let on = |p: Vec2| (p.x - turn * TAU).abs() < 1e-7;
        let strip = if on(from) && on(mid) && on(to) {
            // Up the cut the face is behind it, down the cut ahead.
            let up = (to.y > from.y) != self.turned;
            turn - if up { 1.0 } else { 0.0 }
        } else {
            (mid.x / TAU).floor()
        };
        (strip.max(0.0) as usize).min(lines)
    }
}

/// A face that is not flat, as it is written.
struct Plan {
    uses: Vec<Use>,
    /// Whether its surface is written with its second parameter backwards.
    back: bool,
    /// The whole turns its parameters are moved by, to start within one turn from zero.
    home: Vec2,
    /// How many whole turns from zero it is cut at: none unless it winds.
    lines: usize,
}

/// An edge as the pieces it is written in: where it is cut, its ends among them, the vertex
/// at each of those, and the edge between each two.
struct Pieces {
    ts: Vec<f64>,
    corners: Vec<usize>,
    stretches: Vec<usize>,
}

/// One piece of an edge in a loop, the way OpenCascade runs the loop.
#[derive(Clone, Copy)]
struct Step {
    /// The edge, and whether the loop runs against it.
    part: (bool, usize),
    strip: usize,
    from: usize,
    to: usize,
    /// How far along a cut it ends, by the surface's second parameter as written.
    height: f64,
}

/// The curve of `s` at its first parameter `u`, by its second: what a face is cut along where
/// a turn ends.
fn iso(s: &Surface, u: f64) -> Result<Curve> {
    let round = |f: &Frame, center: Vec3, radius: f64| {
        let x = f.radial(u);
        Curve::Circle(Circle { frame: Frame { origin: center, x, y: f.z, z: x.cross(f.z) }, radius })
    };
    Ok(match s {
        Surface::Cylinder(_) | Surface::Cone(_) => {
            let (origin, _, dir) = s.d1(u, 0.0);
            Curve::Line(Line { origin, dir })
        }
        Surface::Sphere(sphere) => round(&sphere.frame, sphere.frame.origin, sphere.radius),
        Surface::Torus(t) => round(&t.frame, t.frame.origin + t.frame.radial(u) * t.major, t.minor),
        Surface::Revolution(r) => r.curve.transformed(&Transform::rotation(r.origin, r.axis, u)),
        Surface::Extrusion(e) => Curve::Line(Line { origin: e.curve.eval(u), dir: e.dir }),
        _ => return Err("a face that winds more than once round its surface".into()),
    })
}

/// The coedge's parameters at `ts`, which rise.
fn uvs(b: &Brep, c: CoedgeId, ts: &[f64]) -> Vec<Vec2> {
    if b.coedge(c).reversed {
        let back: Vec<f64> = ts.iter().rev().copied().collect();
        let mut out = b.coedge_uvs(c, &back);
        out.reverse();
        out
    } else {
        b.coedge_uvs(c, ts)
    }
}

/// How far `course` on `s` leaves `curve`, looked at `count` places between `a` and `b`.
fn off(s: &Surface, course: &Course, curve: &Curve, (a, b): (f64, f64), count: usize) -> f64 {
    (0..count)
        .map(|i| {
            let t = a + (b - a) * (i as f64 + 0.5) / count as f64;
            let uv = course.at(t);
            s.eval(uv.x, uv.y).dist(curve.eval(t))
        })
        .fold(0.0, f64::max)
}

/// The course of coedge `c` on its face's surface.
fn course(b: &Brep, c: CoedgeId) -> Result<Use> {
    let co = b.coedge(c);
    let edge = b.edge(co.edge);
    let s = &b.face(b.coedge_face(c)).surface;
    let range = edge.range;
    if !(range.0 < range.1) {
        return Err("an edge over no stretch of its curve".into());
    }
    let span = range.1 - range.0;
    let line = |points: &[Vec2]| {
        let dir = (points[points.len() - 1] - points[0]) * (1.0 / span);
        Course::Line { origin: points[0] - dir * range.0, dir }
    };
    let mut ts = evenly(range.0, range.1, 8);
    let mut points = uvs(b, c, &ts);
    let size = points.iter().fold(1.0_f64, |m, p| m.max(p.x.abs()).max(p.y.abs()));
    let course = match &co.pcurve {
        PCurve::Affine { origin, dir } => Course::Line { origin: *origin, dir: *dir },
        PCurve::Spline { uv } => Course::Spline(uv.clone()),
        PCurve::Projected { .. } => {
            let straight = line(&points);
            let bent = (ts.iter().zip(&points)).map(|(t, p)| straight.at(*t).dist(*p)).fold(0.0, f64::max);
            let near = |course: &Course, count: usize| match &edge.curve {
                Some(curve) => off(s, course, curve, range, count),
                None => 0.0,
            };
            if bent <= 1e-12 * size && near(&straight, 16) <= FIT {
                straight
            } else {
                // A cubic through twice the points until it holds the edge.
                loop {
                    let lifted: Vec<Vec3> = points.iter().map(|p| Vec3::new(p.x, p.y, 0.0)).collect();
                    let fitted = BSpline::interpolate_at(&lifted, &ts)
                        .map_err(|_| "an edge whose course on its face no curve could be put through")?;
                    let fitted = Course::Spline(fitted);
                    if near(&fitted, 2 * (ts.len() - 1)) <= FIT || ts.len() > 1024 {
                        break fitted;
                    }
                    ts = evenly(range.0, range.1, 2 * (ts.len() - 1));
                    points = uvs(b, c, &ts);
                }
            }
        }
    };
    let off = match &edge.curve {
        Some(curve) => off(s, &course, curve, range, 4 * (ts.len() - 1)),
        None => 0.0,
    };
    if off > LOOSE {
        return Err(format!("an edge {off:.2e} from where its face's surface says it runs"));
    }
    let ends = [course.at(range.0), course.at(range.1)];
    let ends = if co.reversed { [ends[1], ends[0]] } else { ends };
    let low = points.iter().fold(ends[0], |m, p| Vec2::new(m.x.min(p.x), m.y.min(p.y)));
    let high = points.iter().fold(ends[0], |m, p| Vec2::new(m.x.max(p.x), m.y.max(p.y)));
    let turned = co.reversed != (b.face(b.coedge_face(c)).reversed != self::turned(s));
    let to = Placed { back: false, shift: Vec2::ZERO };
    Ok(Use { coedge: c, edge: co.edge, range, course, off, ends, span: [low, high], shift: Vec2::ZERO, to, turned })
}

/// The pairs of uses of one edge by face `f`, one each way.
fn twice(b: &Brep, f: FaceId) -> Vec<(CoedgeId, CoedgeId)> {
    let mut by_edge: HashMap<EdgeId, Vec<CoedgeId>> = HashMap::new();
    for &l in &b.face(f).loops {
        if !b.is_vertex_loop(l) {
            for &c in &b.lp(l).coedges {
                by_edge.entry(b.coedge(c).edge).or_default().push(c);
            }
        }
    }
    let mut pairs: Vec<(CoedgeId, CoedgeId)> = (by_edge.into_values())
        .filter(|cs| cs.len() == 2 && b.coedge(cs[0]).reversed != b.coedge(cs[1]).reversed)
        .map(|cs| (cs[0], cs[1]))
        .collect();
    pairs.sort();
    pairs
}

/// One shape of the file's list: what it says of itself, and the shapes it is made of, each
/// with whether it is turned over.
struct Shape {
    head: String,
    parts: Vec<(bool, usize)>,
}

#[derive(Default)]
struct Writer {
    flat: Vec<String>,
    curves: Vec<String>,
    surfaces: Vec<String>,
    shapes: Vec<Shape>,
}

impl Writer {
    /// Adds a shape, and gives where in the list it stands, from 1.
    fn shape(&mut self, head: String, parts: Vec<(bool, usize)>) -> usize {
        self.shapes.push(Shape { head, parts });
        self.shapes.len()
    }

    /// Writes every solid of `b`, and gives where each stands.
    fn solids(&mut self, b: &Brep) -> Result<Vec<usize>> {
        let faces: Vec<FaceId> = (b.solid_ids())
            .flat_map(|s| b.solid(s).shells.clone())
            .flat_map(|sh| b.shell(sh).faces.clone())
            .collect();
        if faces.is_empty() {
            return Err("nothing solid".into());
        }

        // Each face's surface, and each use of an edge by a face that is not flat: a flat
        // face's are left for OpenCascade to work out, as it does for its own. A face that
        // winds past a turn of its surface is written as a strip for each turn, each on a
        // surface of its own, and its edges are cut where they pass from strip to strip.
        let mut surface_of: HashMap<(FaceId, usize), usize> = HashMap::new();
        let mut flat_of: HashMap<(CoedgeId, usize), usize> = HashMap::new();
        // The uses of an edge a face only runs out along and back by, which bound nothing.
        let mut spurs: HashSet<CoedgeId> = HashSet::new();
        let mut loose: HashMap<EdgeId, f64> = HashMap::new();
        let mut cuts: HashMap<EdgeId, Vec<f64>> = HashMap::new();
        let mut plans: HashMap<FaceId, Plan> = HashMap::new();
        for &f in &faces {
            let face = b.face(f);
            let s = &face.surface;
            if matches!(s, Surface::Plane(_)) {
                self.surfaces.push(surface(s, [(0.0, 0.0); 2])?);
                surface_of.insert((f, 0), self.surfaces.len());
                // A flat face meets itself nowhere: an edge it uses both ways is a spur.
                for (c, d) in twice(b, f) {
                    spurs.extend([c, d]);
                }
                continue;
            }
            let periods = [s.u_period(), s.v_period()];
            let mut uses = Vec::new();
            for &l in &face.loops {
                if b.is_vertex_loop(l) {
                    continue;
                }
                // Each use starts where the one before it ends, whole periods apart at most.
                let mut last: Option<Vec2> = None;
                for &c in &b.lp(l).coedges {
                    let mut u = course(b, c)?;
                    if let Some(last) = last {
                        let gap = [last.x - u.ends[0].x, last.y - u.ends[0].y];
                        let whole: [f64; 2] =
                            std::array::from_fn(|i| periods[i].map_or(0.0, |p| (gap[i] / p).round() * p));
                        u.shift = Vec2::new(whole[0], whole[1]);
                    }
                    last = Some(u.ends[1] + u.shift);
                    uses.push(u);
                }
            }
            // An edge the face uses both ways is where its surface meets itself if the two
            // uses lie a period apart, and a spur if they lie in one place.
            for (c, d) in twice(b, f) {
                let at = |c: CoedgeId, end: usize| {
                    uses.iter().find(|u| u.coedge == c).map(|u| u.ends[end] + u.shift)
                };
                let (Some(from), Some(back)) = (at(c, 0), at(d, 1)) else { continue };
                let apart = [(from.x - back.x).abs(), (from.y - back.y).abs()];
                if (0..2).all(|i| periods[i].is_none_or(|p| apart[i] < p / 2.0)) {
                    spurs.extend([c, d]);
                }
            }
            let spurred = uses.iter().any(|u| spurs.contains(&u.coedge));
            uses.retain(|u| !spurs.contains(&u.coedge));
            if uses.is_empty() {
                return Err("a face with no edge".into());
            }
            let low = (uses.iter()).fold(Vec2::new(f64::MAX, f64::MAX), |m, u| {
                Vec2::new(m.x.min(u.span[0].x + u.shift.x), m.y.min(u.span[0].y + u.shift.y))
            });
            let high = (uses.iter()).fold(Vec2::new(f64::MIN, f64::MIN), |m, u| {
                Vec2::new(m.x.max(u.span[1].x + u.shift.x), m.y.max(u.span[1].y + u.shift.y))
            });
            // The face within one turn from zero, where its surface goes round by turns.
            let back = turned(s);
            let (low, high) = if back {
                (Vec2::new(low.x, -high.y), Vec2::new(high.x, -low.y))
            } else {
                (low, high)
            };
            let round = turns(s);
            let home = Vec2::new(
                if round[0] { -((low.x / TAU + 1e-9).floor()) * TAU } else { 0.0 },
                if round[1] { -((low.y / TAU + 1e-9).floor()) * TAU } else { 0.0 },
            );
            // OpenCascade has a face lie within one turn of a surface that closes on itself.
            // One that winds on past where it started, as the land between a thread's turns
            // does round its cylinder, is cut where each turn from zero ends; which is
            // done here for a surface that goes round by turns, about its axis.
            let wide = [high.x - low.x, high.y - low.y];
            let wound = |i: usize| periods[i].is_some_and(|p| wide[i] > p * (1.0 + 1e-9));
            let lines = if wound(0) && round[0] && !wound(1) && !spurred {
                ((high.x + home.x) / TAU - 1e-9).ceil() as usize - 1
            } else if wound(0) || wound(1) {
                return Err("a face that winds more than once round its surface".into());
            } else {
                0
            };
            // A spline that closes on itself is written over the face's stretch and a little
            // more, or over one whole turn from where the face starts.
            let span = |i: usize, low: f64, high: f64| match periods[i] {
                Some(p) if high - low >= p * (1.0 - 1e-9) => (low, low + p),
                Some(p) => {
                    let pad = (0.01 * p).min((p - (high - low)) / 2.0);
                    (low - pad, high + pad)
                }
                None => (low, high),
            };
            let text = surface(s, [span(0, low.x, high.x), span(1, low.y, high.y)])?;
            for strip in 0..=lines {
                self.surfaces.push(text.clone());
                surface_of.insert((f, strip), self.surfaces.len());
            }
            for u in &mut uses {
                u.to = Placed { back, shift: Placed { back, shift: Vec2::ZERO }.way(u.shift) + home };
                // Where it passes from one strip to the next, and the strips it lies in.
                let crossed = if lines > 0 { u.crossings(lines) } else { Vec::new() };
                let mut ends = vec![u.range.0];
                ends.extend(&crossed);
                ends.push(u.range.1);
                let mut strips: Vec<usize> = ends.windows(2).map(|w| u.strip(w[0], w[1], lines)).collect();
                strips.sort();
                strips.dedup();
                for strip in strips {
                    let to = Placed { back, shift: u.to.shift - Vec2::new(strip as f64 * TAU, 0.0) };
                    self.flat.push(u.course.text(u.range, &to)?);
                    flat_of.insert((u.coedge, strip), self.flat.len());
                }
                if !crossed.is_empty() {
                    cuts.entry(u.edge).or_default().extend(crossed);
                }
                let worst = loose.entry(u.edge).or_insert(0.0);
                *worst = worst.max(u.off);
            }
            plans.insert(f, Plan { uses, back, home, lines });
        }

        // Edges, each cut wherever a face that winds cuts it, with its curve and its course
        // on every face that is not flat, and the vertices they run between.
        let face_reversed = |f: FaceId| b.face(f).reversed != turned(&b.face(f).surface);
        let reversed = |c: CoedgeId| b.coedge(c).reversed != face_reversed(b.coedge_face(c));
        let mut edges: Vec<EdgeId> = Vec::new();
        for &f in &faces {
            for &l in &b.face(f).loops {
                if !b.is_vertex_loop(l) {
                    let bounding = b.lp(l).coedges.iter().filter(|c| !spurs.contains(c));
                    edges.extend(bounding.map(|&c| b.coedge(c).edge));
                }
            }
        }
        edges.sort();
        edges.dedup();
        let mut edge_slack: HashMap<EdgeId, f64> = HashMap::new();
        let mut vertex_slack: HashMap<VertexId, f64> = HashMap::new();
        for &e in &edges {
            let edge = b.edge(e);
            let slack = LEAST.max(b.edge_tolerance(e)).max(1.05 * loose.get(&e).copied().unwrap_or(0.0));
            edge_slack.insert(e, slack);
            for (v, t) in [(edge.start, edge.range.0), (edge.end, edge.range.1)] {
                let away = edge.curve.as_ref().map_or(0.0, |c| c.eval(t).dist(b.vertex(v).point));
                let worst = vertex_slack.entry(v).or_insert(LEAST.max(b.vertex_tolerance(v)));
                *worst = worst.max(slack).max(1.05 * away);
            }
        }
        let mut vertex_at: HashMap<VertexId, usize> = HashMap::new();
        let mut pieces_of: HashMap<EdgeId, Pieces> = HashMap::new();
        for &e in &edges {
            let edge = b.edge(e);
            for v in [edge.start, edge.end] {
                if !vertex_at.contains_key(&v) {
                    let at = self.corner(b.vertex(v).point, vertex_slack[&v]);
                    vertex_at.insert(v, at);
                }
            }
            // Where it is cut, in order, each place once, and none at its ends.
            let (t0, t1) = edge.range;
            let near = 1e-9 * (t1 - t0);
            let mut ts = vec![t0];
            let mut inside = cuts.remove(&e).unwrap_or_default();
            inside.sort_by(f64::total_cmp);
            for t in inside {
                if t - ts[ts.len() - 1] > near && t1 - t > near {
                    ts.push(t);
                }
            }
            ts.push(t1);
            let curve_at = match &edge.curve {
                Some(c) => {
                    self.curves.push(curve(c, Some(edge.range))?);
                    Some(self.curves.len())
                }
                None if ts.len() > 2 => return Err("a face that winds round a point of its surface".into()),
                None => None,
            };
            // A vertex put where an edge is cut is as loose as the edge is from its faces,
            // which is how far the cut along the face may pass from it.
            let mut corners = vec![vertex_at[&edge.start]];
            for &t in &ts[1..ts.len() - 1] {
                let point = edge.curve.as_ref().expect("a cut edge has a curve").eval(t);
                corners.push(self.corner(point, 2.0 * edge_slack[&e]));
            }
            corners.push(vertex_at[&edge.end]);
            let mut stretches = Vec::new();
            for i in 0..ts.len() - 1 {
                let (a, z) = (num(ts[i]), num(ts[i + 1]));
                let mut head = format!("Ed\n {} 1 1 {}\n", num(edge_slack[&e]), edge.curve.is_none() as u8);
                if let Some(at) = curve_at {
                    let _ = writeln!(head, "1  {at} 0 {a} {z}");
                }
                // By face and strip, in the order they come: one use, or the two of a seam.
                let mut by_face: Vec<((FaceId, usize), Vec<CoedgeId>)> = Vec::new();
                for &c in b.edge_uses(e) {
                    let f = b.coedge_face(c);
                    let Some(plan) = plans.get(&f) else { continue };
                    let Some(u) = plan.uses.iter().find(|u| u.coedge == c) else { continue };
                    let key = (f, u.strip(ts[i], ts[i + 1], plan.lines));
                    match by_face.iter_mut().find(|(k, _)| *k == key) {
                        Some((_, cs)) => cs.push(c),
                        None => by_face.push((key, vec![c])),
                    }
                }
                for ((f, strip), cs) in by_face {
                    let on = surface_of[&(f, strip)];
                    match cs[..] {
                        [c] => {
                            let _ = writeln!(head, "2  {} {on} 0 {a} {z}", flat_of[&(c, strip)]);
                        }
                        [c, d] if reversed(c) != reversed(d) => {
                            // The course of the use that runs the edge's own way comes first.
                            let (ahead, back) = if reversed(c) { (d, c) } else { (c, d) };
                            let (ahead, back) = (flat_of[&(ahead, strip)], flat_of[&(back, strip)]);
                            let _ = writeln!(head, "3  {ahead} {back}CN {on} 0 {a} {z}");
                        }
                        _ => return Err("an edge a face uses more than twice, or twice the same way".into()),
                    }
                }
                head.push_str("0\n\n0101000\n");
                stretches.push(self.shape(head, vec![(false, corners[i]), (true, corners[i + 1])]));
            }
            pieces_of.insert(e, Pieces { ts, corners, stretches });
        }

        // Loops, faces, shells and solids. OpenCascade runs a loop round its surface's own
        // normal, the kernel round the face's, so a turned face's loops are turned; and a face
        // is turned as well where its surface is written with its normal turned over.
        let mut face_at: HashMap<FaceId, Vec<usize>> = HashMap::new();
        for &f in &faces {
            let face = b.face(f);
            let lines = plans.get(&f).map_or(0, |p| p.lines);
            if lines > 0 {
                let strips = self.strips(b, f, &plans[&f], &pieces_of, &surface_of, face_reversed(f))?;
                face_at.insert(f, strips);
                continue;
            }
            let mut wires = Vec::new();
            for &l in &face.loops {
                if b.is_vertex_loop(l) {
                    continue;
                }
                // A loop less its spurs is one loop, or several where a spur led to an island:
                // what lies between a spur's two uses is a loop of its own.
                let mut open: Vec<(EdgeId, Vec<(bool, usize)>)> = Vec::new();
                let mut parts: Vec<(bool, usize)> = Vec::new();
                let mut whole = Vec::new();
                for &c in &b.lp(l).coedges {
                    let e = b.coedge(c).edge;
                    if !spurs.contains(&c) {
                        // The edge's pieces the way the loop runs it.
                        let pieces = &pieces_of[&e].stretches;
                        let turned = reversed(c);
                        if b.coedge(c).reversed {
                            parts.extend(pieces.iter().rev().map(|&at| (turned, at)));
                        } else {
                            parts.extend(pieces.iter().map(|&at| (turned, at)));
                        }
                    } else if open.last().is_some_and(|(o, _)| *o == e) {
                        let (_, before) = open.pop().expect("the spur just seen");
                        whole.push(std::mem::replace(&mut parts, before));
                    } else {
                        open.push((e, std::mem::take(&mut parts)));
                    }
                }
                // A loop that starts between a spur's uses ends there too.
                for (_, before) in open.into_iter().rev() {
                    parts.splice(0..0, before);
                }
                whole.push(parts);
                for mut parts in whole.into_iter().filter(|p| !p.is_empty()) {
                    if face_reversed(f) {
                        parts.reverse();
                    }
                    wires.push((false, self.shape("Wi\n\n0101100\n".into(), parts)));
                }
            }
            let head = format!("Fa\n0  {} {} 0\n\n0111000\n", num(LEAST), surface_of[&(f, 0)]);
            face_at.insert(f, vec![self.shape(head, wires)]);
        }
        let mut solids = Vec::new();
        for s in b.solid_ids() {
            let mut shells = Vec::new();
            for &sh in &b.solid(s).shells {
                let parts = (b.shell(sh).faces.iter())
                    .flat_map(|f| face_at[f].iter().map(|&at| (face_reversed(*f), at)))
                    .collect();
                shells.push((false, self.shape("Sh\n\n0101100\n".into(), parts)));
            }
            solids.push(self.shape("So\n\n1100000\n".into(), shells));
        }
        Ok(solids)
    }

    /// Adds a vertex.
    fn corner(&mut self, point: Vec3, slack: f64) -> usize {
        self.shape(format!("Ve\n{}\n{}\n0 0\n\n0101101\n", num(slack), vec(point)), Vec::new())
    }

    /// Writes face `f`, which winds past a turn of its surface, as a face for each turn from
    /// zero it lies in, and gives where each stands. Its loops are followed the way
    /// OpenCascade runs them, the face on the left; where one passes into the next strip the
    /// cut between the two strips is followed instead, to where a loop comes back in.
    fn strips(
        &mut self,
        b: &Brep,
        f: FaceId,
        plan: &Plan,
        pieces_of: &HashMap<EdgeId, Pieces>,
        surface_of: &HashMap<(FaceId, usize), usize>,
        face_reversed: bool,
    ) -> Result<Vec<usize>> {
        let lost = || "a face that winds round its surface in a way that could not be followed".to_string();
        let face = b.face(f);
        // Each loop as the pieces of its edges, the way OpenCascade runs it.
        let mut loops: Vec<Vec<Step>> = Vec::new();
        for &l in &face.loops {
            if b.is_vertex_loop(l) {
                continue;
            }
            let mut steps = Vec::new();
            for &c in &b.lp(l).coedges {
                let co = b.coedge(c);
                let use_ = plan.uses.iter().find(|u| u.coedge == c).ok_or_else(lost)?;
                let pieces = &pieces_of[&co.edge];
                // Whether the loop, run OpenCascade's way, runs against the edge: the
                // kernel's own way does where the coedge is reversed.
                let against = co.reversed != face_reversed;
                let mut own: Vec<Step> = (0..pieces.stretches.len())
                    .map(|i| {
                        let (i, j) = if against { (i + 1, i) } else { (i, i + 1) };
                        Step {
                            part: (against, pieces.stretches[i.min(j)]),
                            strip: use_.strip(pieces.ts[i.min(j)], pieces.ts[i.max(j)], plan.lines),
                            from: pieces.corners[i],
                            to: pieces.corners[j],
                            height: use_.written(pieces.ts[j]).y,
                        }
                    })
                    .collect();
                if against {
                    own.reverse();
                }
                // A turned face's loop is run backwards: its edges in the other order.
                if face_reversed {
                    steps.splice(0..0, own);
                } else {
                    steps.extend(own);
                }
            }
            loops.push(steps);
        }

        // Where the loops pass from strip to strip: on the cut at `line` turns, going up to
        // the next strip or down to the one before, at a vertex and a height along the cut.
        let mut crossings: Vec<Vec<(f64, bool, usize)>> = vec![Vec::new(); plan.lines + 1];
        for steps in &loops {
            for (i, step) in steps.iter().enumerate() {
                let next = &steps[(i + 1) % steps.len()];
                if next.strip == step.strip {
                    continue;
                }
                if next.strip.abs_diff(step.strip) != 1 {
                    return Err(lost());
                }
                crossings[next.strip.max(step.strip)].push((step.height, next.strip > step.strip, step.to));
            }
        }
        // Along a cut the face lies from where a loop passes up over it to where the next
        // passes back down: each such stretch is an edge, of the strip before going up and
        // of the strip after coming down.
        let s = &face.surface;
        let sense = if plan.back { -1.0 } else { 1.0 };
        let mut onward: HashMap<(usize, usize), ((bool, usize), usize)> = HashMap::new();
        for line in 1..=plan.lines {
            let found = &mut crossings[line];
            found.sort_by(|a, b| a.0.total_cmp(&b.0));
            if found.len() % 2 != 0 || found.chunks(2).any(|pair| !pair[0].1 || pair[1].1) {
                return Err(lost());
            }
            let along = iso(s, line as f64 * TAU - plan.home.x)?;
            for pair in found.chunks(2) {
                let (low, high) = (pair[0], pair[1]);
                // The cut's own curve runs by the kernel's second parameter.
                let t = |height: f64| sense * (height - plan.home.y);
                let (from, to) = if plan.back { (high, low) } else { (low, high) };
                let range = (t(from.0), t(to.0));
                if !(range.0 < range.1) {
                    return Err(lost());
                }
                self.curves.push(curve(&along, Some(range))?);
                let (a, z) = (num(range.0), num(range.1));
                let mut head = format!("Ed\n {} 1 1 0\n1  {} 0 {a} {z}\n", num(LEAST), self.curves.len());
                for (strip, at) in [(line - 1, TAU), (line, 0.0)] {
                    self.flat.push(format!("1 {} {} 0 {}", num(at), num(plan.home.y), num(sense)));
                    let _ = writeln!(head, "2  {} {} 0 {a} {z}", self.flat.len(), surface_of[&(f, strip)]);
                }
                head.push_str("0\n\n0101000\n");
                let edge = self.shape(head, vec![(false, from.2), (true, to.2)]);
                // Up the cut for the strip before it, down for the strip after.
                onward.insert((line - 1, low.2), ((plan.back, edge), high.2));
                onward.insert((line, high.2), ((!plan.back, edge), low.2));
            }
        }

        // Each strip's loops: a run of steps in the strip, the cut from where it ends to
        // where the next run starts, and so on round.
        let mut wires: Vec<Vec<usize>> = vec![Vec::new(); plan.lines + 1];
        let mut runs: Vec<(usize, Vec<Step>)> = Vec::new();
        for steps in loops {
            let Some(first) = (0..steps.len()).find(|&i| steps[i].strip != steps[(i + steps.len() - 1) % steps.len()].strip)
            else {
                // A loop that stays in one strip is a loop of that strip.
                let parts = steps.iter().map(|s| s.part).collect();
                wires[steps[0].strip].push(self.shape("Wi\n\n0101100\n".into(), parts));
                continue;
            };
            let mut steps = steps;
            steps.rotate_left(first);
            for step in steps {
                match runs.last_mut() {
                    Some((strip, run)) if *strip == step.strip && run.last().is_some_and(|l| l.to == step.from) => {
                        run.push(step)
                    }
                    _ => runs.push((step.strip, vec![step])),
                }
            }
        }
        let mut starting: HashMap<(usize, usize), usize> = HashMap::new();
        for (i, (strip, run)) in runs.iter().enumerate() {
            if starting.insert((*strip, run[0].from), i).is_some() {
                return Err(lost());
            }
        }
        let mut used = vec![false; runs.len()];
        for start in 0..runs.len() {
            if used[start] {
                continue;
            }
            let strip = runs[start].0;
            let mut parts = Vec::new();
            let mut at = start;
            loop {
                if used[at] {
                    return Err(lost());
                }
                used[at] = true;
                let run = &runs[at].1;
                parts.extend(run.iter().map(|s| s.part));
                let end = run[run.len() - 1].to;
                let (part, arrive) = *onward.get(&(strip, end)).ok_or_else(lost)?;
                parts.push(part);
                at = *starting.get(&(strip, arrive)).ok_or_else(lost)?;
                if at == start {
                    break;
                }
            }
            wires[strip].push(self.shape("Wi\n\n0101100\n".into(), parts));
        }
        let mut made = Vec::new();
        for (strip, wires) in wires.into_iter().enumerate() {
            if wires.is_empty() {
                continue;
            }
            let head = format!("Fa\n0  {} {} 0\n\n0111000\n", num(LEAST), surface_of[&(f, strip)]);
            made.push(self.shape(head, wires.into_iter().map(|w| (false, w)).collect()));
        }
        Ok(made)
    }

    /// The file: every shape listed, the one at `top` the shape it is of, placed by
    /// `location` where there is one.
    fn text(&self, top: usize, location: Option<&Transform>) -> Result<String> {
        let mut out = String::from("CASCADE Topology V1, (c) Matra-Datavision\n");
        match location {
            None => out.push_str("Locations 0\n"),
            Some(t) => {
                out.push_str("Locations 1\n1\n");
                for row in 0..3 {
                    let shift = [t.t.x, t.t.y, t.t.z][row];
                    let _ = writeln!(
                        out,
                        "{} {} {} {} ",
                        num(t.r[row][0]),
                        num(t.r[row][1]),
                        num(t.r[row][2]),
                        num(shift)
                    );
                }
            }
        }
        let list = |out: &mut String, name: &str, all: &[String]| {
            let _ = writeln!(out, "{name} {}", all.len());
            for one in all {
                out.push_str(one);
                out.push('\n');
            }
        };
        list(&mut out, "Curve2ds", &self.flat);
        list(&mut out, "Curves", &self.curves);
        out.push_str("Polygon3D 0\nPolygonOnTriangulations 0\n");
        list(&mut out, "Surfaces", &self.surfaces);
        // Shapes are referred to by how far from the end of the list they stand.
        let total = self.shapes.len();
        let _ = write!(out, "Triangulations 0\n\nTShapes {total}\n");
        for shape in &self.shapes {
            out.push_str(&shape.head);
            for (turned, at) in &shape.parts {
                let _ = write!(out, "{}{} 0 ", if *turned { '-' } else { '+' }, total - at + 1);
            }
            out.push_str("*\n");
        }
        let _ = write!(out, "\n+{} {}\n", total - top + 1, location.is_some() as u8);
        if out.contains("NaN") || out.contains("inf") {
            return Err("a number that is none".into());
        }
        Ok(out)
    }
}

/// The solids of `pieces`, each moved by its own placement, as one shape in OpenCascade's
/// BREP text: a solid, or the solids together where there are several. `location` is written
/// as the place the shape stands at, over and above where its geometry puts it.
pub fn write(pieces: &[(&Brep, Transform)], location: Option<&Transform>) -> Result<String> {
    let mut writer = Writer::default();
    let mut solids = Vec::new();
    for (brep, placement) in pieces {
        let mut moved = (*brep).clone();
        moved.transform(placement);
        solids.extend(writer.solids(&moved)?);
    }
    let top = match solids[..] {
        [] => return Err("nothing solid".into()),
        [one] => one,
        _ => writer.shape("Co\n\n1100000\n".into(), solids.iter().map(|s| (false, *s)).collect()),
    };
    writer.text(top, location)
}

#[cfg(test)]
mod tests {
    use super::*;
    use springrep::primitive;

    fn written(b: &Brep) -> String {
        write(&[(b, Transform::IDENTITY)], None).unwrap()
    }

    fn count(text: &str, name: &str) -> usize {
        let line = text.lines().find(|l| l.starts_with(name)).unwrap();
        line[name.len()..].trim().parse().unwrap()
    }

    #[test]
    fn a_block_is_six_planes_and_twelve_lines() {
        let block = primitive::block(&Frame::WORLD, Vec3::new(1.0, 2.0, 3.0), "b").unwrap();
        let text = written(&block);
        assert_eq!(count(&text, "Surfaces"), 6);
        assert_eq!(count(&text, "Curves"), 12);
        assert_eq!(count(&text, "Curve2ds"), 0);
        // Eight corners, twelve edges, six loops, six faces, a shell and a solid.
        assert_eq!(count(&text, "TShapes"), 34);
        assert!(text.lines().filter(|l| l.starts_with("1 ")).count() >= 18);
    }

    #[test]
    fn a_cylinder_is_one_round_face_met_along_a_seam() {
        let cylinder = primitive::cylinder(&Frame::WORLD, 2.0, 5.0, "c").unwrap();
        let text = written(&cylinder);
        assert_eq!(count(&text, "Surfaces"), 3);
        let side = text.lines().skip_while(|l| !l.starts_with("Surfaces")).nth(3).unwrap();
        assert!(side.starts_with("2 0 0 0 0 0 1 1 0 0 ") && side.ends_with(" 1 0 2"), "{side}");
        assert_eq!(count(&text, "Curves"), 3);
        // The side's two rims, and the seam's course at either end of the turn.
        assert_eq!(count(&text, "Curve2ds"), 4);
        let seam = text.lines().find(|l| l.starts_with("3  ")).unwrap();
        assert!(seam.contains("CN"), "{seam}");
    }

    #[test]
    fn a_sphere_comes_to_a_point_at_each_pole() {
        let sphere = primitive::sphere(&Frame::WORLD, 2.0, "s").unwrap();
        let text = written(&sphere);
        assert_eq!(count(&text, "Surfaces"), 1);
        assert_eq!(count(&text, "Curves"), 1);
        assert_eq!(text.matches("Ed\n 1e-7 1 1 1\n").count(), 2, "{text}");
    }

    #[test]
    fn a_torus_is_kept_within_one_turn_from_zero() {
        let torus = primitive::torus(&Frame::WORLD, 5.0, 1.0, "t").unwrap();
        let text = written(&torus);
        let flat: Vec<&str> = text.lines().skip_while(|l| !l.starts_with("Curve2ds")).skip(1).take(4).collect();
        for line in flat {
            let numbers: Vec<f64> = line.split_whitespace().skip(1).map(|n| n.parse().unwrap()).collect();
            assert!(numbers[0] >= 0.0 && numbers[1] >= 0.0, "{line}");
        }
    }

    #[test]
    fn a_placed_shape_says_where_it_stands() {
        let block = primitive::block(&Frame::WORLD, Vec3::new(1.0, 1.0, 1.0), "b").unwrap();
        let at = Transform::translation(Vec3::new(1.0, 2.0, 3.0));
        let text = write(&[(&block, Transform::IDENTITY)], Some(&at)).unwrap();
        assert!(text.contains("Locations 1\n1\n1 0 0 1 \n0 1 0 2 \n0 0 1 3 \n"), "{text}");
        assert!(text.trim_end().ends_with(" 1"));
        let two = write(&[(&block, Transform::IDENTITY), (&block, at)], None).unwrap();
        assert!(two.contains("\nCo\n"));
    }

    /// A stretch of a spline is the spline there, whether it lies in one turn or runs on into
    /// the next.
    #[test]
    fn a_stretch_of_a_spline_is_the_spline_there() {
        let points: Vec<Vec3> = (0..9)
            .map(|i| {
                let a = TAU * i as f64 / 9.0;
                Vec3::new(3.0 * a.cos(), 2.0 * a.sin(), (2.0 * a).sin())
            })
            .collect();
        let closed = BSpline::interpolate_periodic(&points).unwrap();
        let (net, period) = net(&Curve::BSpline(closed.clone())).unwrap();
        let (lo, hi) = closed.domain();
        let period = period.unwrap();
        for (a, b) in [(lo + 0.1 * period, lo + 0.6 * period), (lo + 0.7 * period, lo + 1.4 * period), (lo, hi)] {
            let piece = net.over(a, b, Some(period)).unwrap();
            assert_eq!(piece.domain(), (a, b));
            let ctrl = piece.rows[0].iter().map(|q| Vec3::new(q[0], q[1], q[2])).collect();
            let open = BSpline::new(piece.degree, piece.knots.clone(), ctrl).unwrap();
            for i in 0..=20 {
                let t = a + (b - a) * i as f64 / 20.0;
                assert!(open.eval(t).dist(closed.eval(t)) < 1e-12, "at {t}");
            }
        }
    }
}
