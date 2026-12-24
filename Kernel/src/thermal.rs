// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Heat carried through the model by conduction, at rest: ∇·(k∇T) + q = 0 on a grid of cubes.
//!
//! The model is cut into cells, and how much of each cell every solid fills is measured
//! ([`Mix`]); the rest of it is the medium the solids stand in. From that each cell has a
//! conductivity along each axis: what fills a cell side by side conducts in parallel,
//! what is stacked along the way conducts in series, so that a sheet a tenth of a cell thick
//! carries a tenth of what a cell of it would along itself, and next to nothing more than the
//! medium across. Two cells that share a face are joined by the conductance of half a cell of
//! each in series, G = A / (d/2k₁ + d/2k₂ + R″), which is what keeps the flux right across a
//! jump from copper to air; R″ is a contact resistance where the two are different solids. A cell on the outside of the grid meets the surroundings through
//! half a cell and, where the edge convects, a film of 1/h.
//!
//! What comes of that is a symmetric positive definite system in the temperatures of the cells
//! not held at one, solved by conjugate gradients preconditioned by its diagonal. It is done
//! when the residual is a millionth of the right hand side and the heat put in is the heat taken
//! out to a part in a thousand.
//!
//! Only conduction: nothing moves and nothing radiates. Lengths are millimeters coming in and
//! meters inside; temperatures are whatever the surroundings are given in.

use serde::{Deserialize, Serialize};
use springrep::{
    math::{Point3, Vec3},
    measure,
    rays::Rays,
    topo::Brep,
};

pub mod kept;

/// What the outside of the grid is to heat.
#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Edge {
    /// Loses heat to the surroundings through a film of coefficient `h`.
    Convection,
    /// Held at the temperature of the surroundings.
    Fixed,
    /// Passes nothing.
    Insulated,
    /// The medium carries nothing by conduction: instead each face of a solid that meets it
    /// loses heat through a film of `h` (or the solid's own) to the medium beside it, which is
    /// at the temperature of the surroundings outside, and one well mixed temperature in each
    /// pocket of it that the solids close off. Only for [`study`]; to [`solve`] it is
    /// [`Edge::Insulated`].
    Surfaces,
}

/// A grid of cubes and what is in each: `n` cells along x, y and z, x running fastest.
pub struct Problem<'a> {
    pub n: [usize; 3],
    /// A cell's side, in meters.
    pub d: f64,
    /// W/(m·K) in each cell, along x, y and z, for the half of it towards the low side and the
    /// half towards the high: what is between the cell's middle and each of its faces. Nothing
    /// passes a half of none.
    pub k: [[&'a [f64]; 2]; 3],
    /// Watts made in each cell.
    pub q: &'a [f64],
    /// The temperature a cell is held at, or NaN for one that is solved for.
    pub fixed: &'a [f64],
    /// Which solid each cell is, for the contact resistance between two of them; 0 is the medium.
    pub bodies: Option<&'a [u16]>,
    /// m²·K/W between cells of different solids.
    pub contact: f64,
    /// The six sides of the grid: low x, high x, low y, high y, low z, high z.
    pub edges: [Edge; 6],
    /// W/(m²·K), where the edge convects.
    pub h: f64,
    /// The temperature of the surroundings.
    pub ambient: f64,
    /// The residual to stop at, as a share of the right hand side.
    pub tolerance: f64,
    pub iterations: usize,
    /// W/K from each cell straight to the surroundings, besides what the edges give; or empty.
    pub sink: &'a [f64],
    /// W/K between two cells that are not neighbors.
    pub links: &'a [(u32, u32, f64)],
    /// Temperatures to start from, where some are known that should be near.
    pub start: Option<&'a [f64]>,
}

/// What each cell is joined to besides its neighbors.
struct Far {
    at: Vec<u32>,
    to: Vec<(u32, f64)>,
}

impl Far {
    fn new(len: usize, links: &[(u32, u32, f64)]) -> Far {
        if links.is_empty() {
            return Far { at: Vec::new(), to: Vec::new() };
        }
        let mut at = vec![0u32; len + 1];
        for &(a, b, _) in links {
            at[a as usize + 1] += 1;
            at[b as usize + 1] += 1;
        }
        for c in 0..len {
            at[c + 1] += at[c];
        }
        let mut next = at.clone();
        let mut to = vec![(0, 0.0); links.len() * 2];
        for &(a, b, g) in links {
            for (from, other) in [(a, b), (b, a)] {
                to[next[from as usize] as usize] = (other, g);
                next[from as usize] += 1;
            }
        }
        Far { at, to }
    }

    fn of(&self, c: usize) -> &[(u32, f64)] {
        if self.at.is_empty() { &[] } else { &self.to[self.at[c] as usize..self.at[c + 1] as usize] }
    }
}

/// The temperatures, and the conductances they were found with.
pub struct Field {
    /// NaN in a cell that nothing settles: one with no path to anything of a known temperature.
    pub t: Vec<f64>,
    /// The conductance, in W/K, between each cell and the next along x, y and z.
    pub g: [Vec<f64>; 3],
    /// And between each cell and the surroundings.
    pub out: Vec<f64>,
    pub iterations: usize,
    /// The residual left, as a share of the right hand side.
    pub residual: f64,
    pub converged: bool,
    /// Watts put in: by what makes heat, and by whatever is held warmer than what it touches.
    pub power_in: f64,
    /// Watts taken out: to the surroundings, and by whatever is held cooler.
    pub power_out: f64,
}

#[cfg(test)]
impl Field {
    /// How far the heat in is from the heat out, as a share of the larger.
    pub fn imbalance(&self) -> f64 {
        let most = self.power_in.max(self.power_out);
        if most > 0.0 { (self.power_in - self.power_out).abs() / most } else { 0.0 }
    }
}

/// Runs `work` on each stretch of whole layers of the grid, on as many threads as are worth it,
/// and gives back what each made, in order.
fn layers<T: Send>(len: usize, layer: usize, work: impl Fn(std::ops::Range<usize>) -> T + Sync) -> Vec<T> {
    let threads = if len < 100_000 { 1 } else { std::thread::available_parallelism().map_or(1, |n| n.get()).min(8) };
    let count = len / layer.max(1);
    let per = count.div_ceil(threads).max(1) * layer.max(1);
    let ranges: Vec<_> = (0..len).step_by(per).map(|start| start..(start + per).min(len)).collect();
    if ranges.len() <= 1 {
        return ranges.into_iter().map(&work).collect();
    }
    std::thread::scope(|scope| {
        let handles: Vec<_> = ranges.into_iter().map(|range| crate::threads::spawn(scope, || work(range))).collect();
        handles.into_iter().map(|h| h.join().expect("a layer of the grid")).collect()
    })
}

/// The same, where each stretch writes its own part of each of `outs`, which are all one length.
fn fill<const N: usize, T: Send>(
    mut outs: [&mut [f64]; N], layer: usize, work: impl Fn(usize, [&mut [f64]; N]) -> T + Sync,
) -> Vec<T> {
    let len = outs[0].len();
    let threads = if len < 100_000 { 1 } else { std::thread::available_parallelism().map_or(1, |n| n.get()).min(8) };
    let per = (len / layer.max(1)).div_ceil(threads).max(1) * layer.max(1);
    if per >= len {
        return vec![work(0, outs)];
    }
    std::thread::scope(|scope| {
        let mut handles = Vec::new();
        let mut start = 0;
        while start < len {
            let take = per.min(len - start);
            let heads = outs.each_mut().map(|rest| {
                let (head, tail) = std::mem::take(rest).split_at_mut(take);
                *rest = tail;
                head
            });
            let work = &work;
            handles.push(crate::threads::spawn(scope, move || work(start, heads)));
            start += take;
        }
        handles.into_iter().map(|h| h.join().expect("a layer of the grid")).collect()
    })
}

/// One of the grids a guess at the temperatures is improved over: the cells themselves, or
/// blocks of eight of the grid before. A block is joined to the next by all that joins their
/// cells, and to what is held by all that joins its cells to it, which is what the cells'
/// equations come to when every cell of a block is given the block's temperature.
struct Level {
    n: [usize; 3],
    /// W/K between each cell and the next along x, y and z.
    g: [Vec<f64>; 3],
    /// W/K between each cell and everything it is joined to: nothing for a cell left out.
    diagonal: Vec<f64>,
    /// And of that, what is to things of a known temperature.
    sink: Vec<f64>,
    /// The guess, what it is to come to, and room to work in.
    x: Vec<f64>,
    b: Vec<f64>,
    t: Vec<f64>,
}

impl Level {
    /// How far each pass moves a cell towards what its neighbors say.
    const EASE: f64 = 0.8;

    fn new(n: [usize; 3], g: [Vec<f64>; 3], sink: Vec<f64>, live: impl Fn(usize) -> bool) -> Level {
        let len = sink.len();
        let steps = [1, n[0], n[0] * n[1]];
        let mut diagonal = vec![0.0; len];
        for c in (0..len).filter(|&c| live(c)) {
            let mut sum = sink[c];
            for axis in 0..3 {
                sum += g[axis][c];
                if c >= steps[axis] {
                    sum += g[axis][c - steps[axis]];
                }
            }
            diagonal[c] = sum;
        }
        Level { n, g, diagonal, sink, x: vec![0.0; len], b: vec![0.0; len], t: vec![0.0; len] }
    }

    /// The grid of this one's cells taken eight at a time.
    fn coarser(&self) -> Level {
        let [nx, ny, nz] = self.n;
        let m = [nx.div_ceil(2), ny.div_ceil(2), nz.div_ceil(2)];
        let len = m[0] * m[1] * m[2];
        let mut g = [vec![0.0; len], vec![0.0; len], vec![0.0; len]];
        let mut sink = vec![0.0; len];
        let mut live = vec![false; len];
        for z in 0..nz {
            for y in 0..ny {
                for x in 0..nx {
                    let c = x + nx * (y + ny * z);
                    if self.diagonal[c] == 0.0 {
                        continue;
                    }
                    let block = x / 2 + m[0] * (y / 2 + m[1] * (z / 2));
                    live[block] = true;
                    sink[block] += self.sink[c];
                    // What joins it to the next block; what joins it to one of its own is
                    // nothing to the block.
                    for (axis, at) in [x, y, z].into_iter().enumerate() {
                        if at % 2 == 1 {
                            g[axis][block] += self.g[axis][c];
                        }
                    }
                }
            }
        }
        Level::new(m, g, sink, |c| live[c])
    }

    /// Puts in `t` how far each cell is from what it is to come to.
    fn miss(&mut self) {
        let Level { n, g, diagonal, x, b, t, .. } = self;
        let steps = [1, n[0], n[0] * n[1]];
        let (g, diagonal, x, b) = (&*g, &*diagonal, &*x, &*b);
        fill([&mut t[..]], steps[2], |start, [t]| {
            for (i, t) in t.iter_mut().enumerate() {
                let c = start + i;
                if diagonal[c] == 0.0 {
                    *t = 0.0;
                    continue;
                }
                let mut s = diagonal[c] * x[c];
                for axis in 0..3 {
                    let step = steps[axis];
                    let ahead = g[axis][c];
                    if ahead != 0.0 {
                        s -= ahead * x[c + step];
                    }
                    if c >= step {
                        let behind = g[axis][c - step];
                        if behind != 0.0 {
                            s -= behind * x[c - step];
                        }
                    }
                }
                *t = b[c] - s;
            }
        });
    }

    /// Moves every cell towards what its neighbors say, `passes` times.
    fn smooth(&mut self, passes: usize) {
        for _ in 0..passes {
            self.miss();
            let Level { n, diagonal, x, t, .. } = self;
            let (diagonal, t) = (&*diagonal, &*t);
            fill([&mut x[..]], n[0] * n[1], |start, [x]| {
                for (i, x) in x.iter_mut().enumerate() {
                    let d = diagonal[start + i];
                    if d != 0.0 {
                        *x += Level::EASE * t[start + i] / d;
                    }
                }
            });
        }
    }

    /// Improves the guess of the first of `levels` with the help of the rest: smooths it,
    /// has the next grid find what the blocks are out by as a whole, twice over, and smooths
    /// it again. The same going down as coming up, so that what it does to a right hand side
    /// is symmetric, as conjugate gradients needs of it.
    fn cycle(levels: &mut [Level]) {
        let Some((here, rest)) = levels.split_first_mut() else { return };
        let Some(next) = rest.first_mut() else {
            here.smooth(30);
            return;
        };
        here.smooth(1);
        here.miss();
        let (n, m) = (here.n, next.n);
        let t = &here.t;
        fill([&mut next.b[..]], m[0] * m[1], |start, [b]| {
            for (i, b) in b.iter_mut().enumerate() {
                let block = start + i;
                let at = [block % m[0], block / m[0] % m[1], block / (m[0] * m[1])];
                let mut sum = 0.0;
                for z in (2 * at[2]..2 * at[2] + 2).take_while(|&z| z < n[2]) {
                    for y in (2 * at[1]..2 * at[1] + 2).take_while(|&y| y < n[1]) {
                        for x in (2 * at[0]..2 * at[0] + 2).take_while(|&x| x < n[0]) {
                            sum += t[x + n[0] * (y + n[1] * z)];
                        }
                    }
                }
                *b = sum;
            }
        });
        next.x.fill(0.0);
        Level::cycle(rest);
        Level::cycle(rest);
        let found = &rest[0].x;
        let diagonal = &here.diagonal;
        fill([&mut here.x[..]], n[0] * n[1], |start, [x]| {
            for (i, x) in x.iter_mut().enumerate() {
                let c = start + i;
                if diagonal[c] != 0.0 {
                    let at = [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
                    *x += found[at[0] / 2 + m[0] * (at[1] / 2 + m[1] * (at[2] / 2))];
                }
            }
        });
        here.smooth(1);
    }
}

pub fn solve(p: &Problem) -> Result<Field, String> {
    let [nx, ny, nz] = p.n;
    let len = nx * ny * nz;
    if len == 0 || p.k.iter().flatten().any(|k| k.len() != len) || p.q.len() != len || p.fixed.len() != len {
        return Err("the grid and what is in it are not the same size".into());
    }
    if (!p.sink.is_empty() && p.sink.len() != len) || p.start.is_some_and(|t| t.len() != len) {
        return Err("the grid and what is in it are not the same size".into());
    }
    if p.links.iter().any(|&(a, b, _)| a as usize >= len || b as usize >= len || a == b) {
        return Err("a link is to a cell that is not there".into());
    }
    if p.bodies.is_some_and(|b| b.len() != len) {
        return Err("the grid and its solids are not the same size".into());
    }
    if !(p.d > 0.0) {
        return Err("a cell needs a size".into());
    }
    let steps = [1, nx, nx * ny];
    let area = p.d * p.d;
    let half = |k: f64| p.d / (2.0 * k);

    // Between each cell and the next along each axis.
    let between = |a: usize, b: usize, axis: usize| -> f64 {
        let (ka, kb) = (p.k[axis][1][a], p.k[axis][0][b]);
        if !(ka > 0.0 && kb > 0.0) {
            return 0.0;
        }
        let touch = match p.bodies {
            Some(bodies) if bodies[a] != bodies[b] && bodies[a] != 0 && bodies[b] != 0 => p.contact.max(0.0),
            _ => 0.0,
        };
        area / (half(ka) + half(kb) + touch)
    };
    let mut g = [vec![0.0; len], vec![0.0; len], vec![0.0; len]];
    let mut out = vec![0.0; len];
    for z in 0..nz {
        for y in 0..ny {
            for x in 0..nx {
                let c = x + nx * (y + ny * z);
                if x + 1 < nx {
                    g[0][c] = between(c, c + 1, 0);
                }
                if y + 1 < ny {
                    g[1][c] = between(c, c + nx, 1);
                }
                if z + 1 < nz {
                    g[2][c] = between(c, c + nx * ny, 2);
                }
                // Each face it has on the outside of the grid.
                let sides = [x == 0, x + 1 == nx, y == 0, y + 1 == ny, z == 0, z + 1 == nz];
                for side in (0..6).filter(|&side| sides[side]) {
                    let k = p.k[side / 2][side % 2][c];
                    if k > 0.0 {
                        out[c] += match p.edges[side] {
                            Edge::Insulated | Edge::Surfaces => 0.0,
                            Edge::Fixed => area / half(k),
                            Edge::Convection if p.h > 0.0 => area / (half(k) + 1.0 / p.h),
                            Edge::Convection => 0.0,
                        };
                    }
                }
            }
        }
    }

    for (out, sink) in out.iter_mut().zip(p.sink) {
        *out += sink.max(0.0);
    }
    let far = Far::new(len, p.links);

    // What a cell is joined to, and by how much.
    let around = |c: usize| {
        let (g, far) = (&g, &far);
        (0..3)
            .flat_map(move |axis| {
                let step = steps[axis];
                let ahead = (g[axis][c] > 0.0).then(|| (c + step, g[axis][c]));
                let behind = (c >= step && g[axis][c - step] > 0.0).then(|| (c - step, g[axis][c - step]));
                ahead.into_iter().chain(behind)
            })
            .chain(far.of(c).iter().filter(|link| link.1 > 0.0).map(|&(other, g)| (other as usize, g)))
    };

    // Which cells are solved for: those not held, and with a way to something that is, or to
    // the surroundings. An island with none has no temperature to find.
    let held: Vec<bool> = p.fixed.iter().map(|t| !t.is_nan()).collect();
    let mut active = vec![false; len];
    let mut stack: Vec<usize> = (0..len)
        .filter(|&c| !held[c] && (out[c] > 0.0 || around(c).any(|(other, _)| held[other])))
        .collect();
    for &c in &stack {
        active[c] = true;
    }
    while let Some(c) = stack.pop() {
        for (other, _) in around(c) {
            if !held[other] && !active[other] {
                active[other] = true;
                stack.push(other);
            }
        }
    }

    // Temperatures above the surroundings: A·θ = b, with A's diagonal apart.
    let mut diagonal = vec![0.0; len];
    let mut b = vec![0.0; len];
    for c in (0..len).filter(|&c| active[c]) {
        let mut sum = out[c];
        let mut from = p.q[c];
        for (other, g) in around(c) {
            sum += g;
            if held[other] {
                from += g * (p.fixed[other] - p.ambient);
            }
        }
        diagonal[c] = sum;
        b[c] = from;
    }
    let layer = nx * ny;
    let norm = |v: &[f64]| layers(len, layer, |r| v[r].iter().map(|x| x * x).sum::<f64>()).iter().sum::<f64>().sqrt();
    let scale = norm(&b);

    // One row of A times `v`, which is nothing where a cell is not solved for.
    let times = |c: usize, v: &[f64]| -> f64 {
        let mut s = diagonal[c] * v[c];
        for axis in 0..3 {
            let step = steps[axis];
            let ahead = g[axis][c];
            if ahead != 0.0 {
                s -= ahead * v[c + step];
            }
            if c >= step {
                s -= g[axis][c - step] * v[c - step];
            }
        }
        for &(other, g) in far.of(c) {
            if g > 0.0 {
                s -= g * v[other as usize];
            }
        }
        s
    };

    let mut theta = vec![0.0; len];
    if let Some(start) = p.start {
        for c in (0..len).filter(|&c| active[c] && start[c].is_finite()) {
            theta[c] = start[c] - p.ambient;
        }
    }
    let mut residual = 0.0;
    let mut iterations = 0;
    let mut converged = true;
    // Heat in and out, with the temperatures as they stand.
    let balance = |theta: &[f64]| -> (f64, f64) {
        let sums = layers(len, layer, |range| {
            let (mut put, mut taken) = (0.0, 0.0);
            let mut add = |watts: f64| if watts > 0.0 { put += watts } else { taken -= watts };
            for c in range.filter(|&c| active[c]) {
                add(p.q[c]);
                add(-out[c] * theta[c]);
                for (other, g) in around(c).filter(|&(other, _)| held[other]) {
                    add(g * (p.fixed[other] - p.ambient - theta[c]));
                }
            }
            (put, taken)
        });
        sums.iter().fold((0.0, 0.0), |(a, b), (c, d)| (a + c, b + d))
    };
    if scale > 0.0 {
        converged = false;
        let mut r = b.clone();
        if p.start.is_some() {
            fill([&mut r], layer, |start, [r]| {
                for (i, r) in r.iter_mut().enumerate() {
                    if active[start + i] {
                        *r -= times(start + i, &theta);
                    }
                }
            });
        }
        // What makes a residual into a step worth taking: on a grid of any size, a guess at
        // what would put it right, found over coarser and coarser grids, so that how many steps
        // it takes does not grow with how fine the cells are; on a small one, each cell's own
        // share of it. Links between cells that are not neighbors are left out of the guess.
        let mut grids: Vec<Level> = Vec::new();
        if len >= 4096 {
            let joined = [0, 1, 2].map(|axis| {
                let mut joined = g[axis].clone();
                for c in 0..len {
                    if joined[c] != 0.0 && !(active[c] && active[c + steps[axis]]) {
                        joined[c] = 0.0;
                    }
                }
                joined
            });
            let mut sink = vec![0.0; len];
            for c in (0..len).filter(|&c| active[c]) {
                let mut rest = diagonal[c];
                for axis in 0..3 {
                    rest -= joined[axis][c];
                    if c >= steps[axis] {
                        rest -= joined[axis][c - steps[axis]];
                    }
                }
                sink[c] = rest.max(0.0);
            }
            grids.push(Level::new(p.n, joined, sink, |c| active[c]));
            while grids.last().is_some_and(|last| last.x.len() > 512) && grids.len() < 16 {
                let next = grids.last().expect("a grid").coarser();
                grids.push(next);
            }
        }
        let mut soften = |r: &[f64], z: &mut [f64]| {
            if let Some(first) = grids.first_mut() {
                first.b.copy_from_slice(r);
                first.x.fill(0.0);
                Level::cycle(&mut grids);
                z.copy_from_slice(&grids[0].x);
            } else {
                for c in (0..len).filter(|&c| active[c]) {
                    z[c] = r[c] / diagonal[c];
                }
            }
        };
        let mut z = vec![0.0; len];
        soften(&r, &mut z);
        let mut dir = z.clone();
        let mut ap = vec![0.0; len];
        let mut rz: f64 = layers(len, layer, |range| range.map(|c| r[c] * z[c]).sum::<f64>()).iter().sum();
        let mut target = p.tolerance.max(1e-14);
        while iterations < p.iterations {
            iterations += 1;
            let dap: f64 = fill([&mut ap], layer, |start, [ap]| {
                let mut sum = 0.0;
                for (i, ap) in ap.iter_mut().enumerate() {
                    let c = start + i;
                    if !active[c] {
                        *ap = 0.0;
                        continue;
                    }
                    let s = times(c, &dir);
                    *ap = s;
                    sum += s * dir[c];
                }
                sum
            })
            .iter()
            .sum();
            if !(dap > 0.0) {
                break;
            }
            let alpha = rz / dap;
            let rr: f64 = fill([&mut theta, &mut r], layer, |start, [theta, r]| {
                let mut rr = 0.0;
                for i in 0..theta.len() {
                    let c = start + i;
                    if active[c] {
                        theta[i] += alpha * dir[c];
                        r[i] -= alpha * ap[c];
                        rr += r[i] * r[i];
                    }
                }
                rr
            })
            .iter()
            .sum();
            residual = rr.sqrt() / scale;
            if residual <= target {
                // Small enough; but the heat has to add up as well, and where it does not yet,
                // carry on to a tenth of that.
                let (put, taken) = balance(&theta);
                if (put - taken).abs() <= 5e-4 * put.max(taken) || target <= 1e-13 {
                    converged = true;
                    break;
                }
                target *= 0.1;
            }
            soften(&r, &mut z);
            let next: f64 = layers(len, layer, |range| range.map(|c| r[c] * z[c]).sum::<f64>()).iter().sum();
            let beta = next / rz;
            rz = next;
            fill([&mut dir], layer, |start, [dir]| {
                for (i, d) in dir.iter_mut().enumerate() {
                    *d = z[start + i] + beta * *d;
                }
            });
        }
    }

    let (power_in, power_out) = balance(&theta);
    let t = (0..len)
        .map(|c| if held[c] { p.fixed[c] } else if active[c] { theta[c] + p.ambient } else { f64::NAN })
        .collect();
    Ok(Field { t, g, out, iterations, residual, converged, power_in, power_out })
}

/// How much of each cell about it one solid fills.
struct Share {
    /// The first cell of the box of cells the solid reaches into, and how many it is each way.
    low: [usize; 3],
    n: [usize; 3],
    /// The share of each of those cells' volume that is the solid's.
    f: Vec<f32>,
    /// For each axis, a bit: whether some ray that way through the cell was in the solid all
    /// the way, so that it joins one side of the cell to the other.
    through: Vec<u8>,
    /// For each axis, a bit: whether the solid reaches a face of the cell that way, and so goes
    /// on into the next.
    reaches: Vec<u8>,
    /// Whether it has the better part of any cell: a solid that has not is thinner than the
    /// cells, and is only ever a part of what is in one.
    core: bool,
    /// The most it has of any cell.
    most: f32,
    /// Its volume as the cells found it over its volume as measured: how well they follow it.
    followed: f64,
    /// The same by the rays along each axis alone.
    followed_along: [f64; 3],
}

impl Share {
    /// Where in its box a cell of the grid is, if it is in it.
    fn local(&self, cell: [usize; 3]) -> Option<usize> {
        let mut at = [0; 3];
        for axis in 0..3 {
            at[axis] = cell[axis].checked_sub(self.low[axis]).filter(|&i| i < self.n[axis])?;
        }
        Some(at[0] + self.n[0] * (at[1] + self.n[1] * at[2]))
    }
}

/// The rays that went along one axis, and where each was inside a solid.
struct Cast {
    /// For each ray: the cell its row starts at, the share of a cell's cross-section it stands
    /// for, and where its crossings start in `inside`.
    rays: Vec<(usize, f64, usize)>,
    /// A solid, from 0, where along the row the ray was inside it, in cells, and the faces of
    /// the solid, by the kernel's numbers, it went in and came out by.
    inside: Vec<(u16, f64, f64, u32, u32)>,
}

/// What is in each cell of a grid, of several solids and the medium between them.
///
/// Rays go down every row of cells along all three axes, several to a cell, and where each is
/// inside which solid is kept. Where a solid's own box ends inside a cell the rays are spread
/// over each side of that edge, not over the cell, so that a sheet lying along the rays and
/// much thinner than a cell is still met by rays of its own, each counting for as much of the
/// cell as it stands for.
pub struct Mix {
    n: [usize; 3],
    /// Which solid each cell is counted as, from 1, or 0 for the medium: the one with the better
    /// part of it, or failing that the largest of those too thin to have the better part of any.
    pub labels: Vec<u16>,
    shares: Vec<Share>,
    casts: Vec<Cast>,
    /// For each cell, where its solids are in `parts`.
    starts: Vec<u32>,
    /// A solid, from 1, and its share of the cell.
    parts: Vec<(u16, f32)>,
}

impl Mix {
    pub fn new(solids: &[&Brep], origin: [f64; 3], d: f64, n: [usize; 3], samples: usize) -> Result<Mix, String> {
        if solids.len() >= u16::MAX as usize {
            return Err("too many solids".into());
        }
        if !(d > 0.0) {
            return Err("a cell needs a size".into());
        }
        let samples = samples.clamp(1, 8);
        let len = n[0] * n[1] * n[2];
        let steps = [1, n[0], n[0] * n[1]];
        let boxes: Vec<([f64; 3], [f64; 3])> = solids
            .iter()
            .map(|solid| {
                let bounds = measure::bbox(solid);
                (bounds.min.to_array(), bounds.max.to_array())
            })
            .collect();
        let mut shares: Vec<Share> = boxes
            .iter()
            .map(|(least, most)| {
                let (mut low, mut count) = ([0; 3], [0; 3]);
                for axis in 0..3 {
                    let first = ((least[axis] - origin[axis]) / d).floor().max(0.0) as usize;
                    let end = (((most[axis] - origin[axis]) / d).ceil().max(0.0) as usize).min(n[axis]);
                    low[axis] = first.min(n[axis]);
                    count[axis] = end.saturating_sub(low[axis]);
                }
                let size = count[0] * count[1] * count[2];
                Share {
                    low,
                    n: count,
                    f: vec![0.0; size],
                    through: vec![0; size],
                    reaches: vec![0; size],
                    core: false,
                    most: 0.0,
                    followed: 0.0,
                    followed_along: [0.0; 3],
                }
            })
            .collect();

        // Along one axis: the rays, and for each solid how much of each of its cells they found
        // inside it and which of them it goes through.
        let along = |axis: usize| -> Result<(Cast, Vec<Vec<f32>>, Vec<Vec<bool>>), String> {
            let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
            let rays: Vec<Rays> = solids.iter().map(|s| Rays::new(s).map_err(|e| e.to_string())).collect::<Result<_, _>>()?;
            // Where across each cell the rays go, and how much of the cell's width each stands
            // for: so many to each stretch between the cell's sides and any solid's edge inside it.
            let across = |side: usize| -> Vec<Vec<(f64, f64)>> {
                (0..n[side])
                    .map(|cell| {
                        let (from, to) = (origin[side] + cell as f64 * d, origin[side] + (cell + 1) as f64 * d);
                        let mut cuts = vec![from, to];
                        for (least, most) in &boxes {
                            cuts.extend([least[side], most[side]].into_iter().filter(|&e| e > from + 1e-9 * d && e < to - 1e-9 * d));
                        }
                        cuts.sort_by(f64::total_cmp);
                        cuts.windows(2)
                            .filter(|w| w[1] - w[0] > 1e-9 * d)
                            .filter(|w| {
                                let middle = (w[0] + w[1]) / 2.0;
                                boxes.iter().any(|(least, most)| middle > least[side] && middle < most[side])
                            })
                            .flat_map(|w| {
                                let (a, wide) = (w[0], w[1] - w[0]);
                                // A hair off the even places, where faces drawn on round numbers are.
                                (0..samples).map(move |i| {
                                    (a + (i as f64 + 0.5 + 1.3e-5) / samples as f64 * wide, wide / (samples as f64 * d))
                                })
                            })
                            .collect()
                    })
                    .collect()
            };
            let (us, vs) = (across(u), across(v));
            let mut cast = Cast { rays: Vec::new(), inside: Vec::new() };
            let mut filled: Vec<Vec<f32>> = shares.iter().map(|s| vec![0.0; s.f.len()]).collect();
            let mut through: Vec<Vec<bool>> = shares.iter().map(|s| vec![false; s.f.len()]).collect();
            let start = origin[axis] - d;
            let reach = (n[axis] + 2) as f64 * d;
            let mut direction = [0.0; 3];
            direction[axis] = 1.0;
            let direction = Vec3::from_array(direction);
            for cv in 0..n[v] {
                for cu in 0..n[u] {
                    for &(pu, wu) in &us[cu] {
                        for &(pv, wv) in &vs[cv] {
                            let begun = cast.inside.len();
                            for (body, (least, most)) in boxes.iter().enumerate() {
                                if !(pu > least[u] && pu < most[u] && pv > least[v] && pv < most[v]) {
                                    continue;
                                }
                                let mut o = [0.0; 3];
                                (o[axis], o[u], o[v]) = (start, pu, pv);
                                let mut hits = rays[body].cast(Point3::from_array(o), direction, (0.0, reach)).map_err(|e| e.to_string())?;
                                if hits.len() % 2 == 1 {
                                    // It ran along a face or through a corner: once more, a little aside.
                                    o[u] += 1e-4 * wu * d;
                                    o[v] += 1.7e-4 * wv * d;
                                    hits = rays[body].cast(Point3::from_array(o), direction, (0.0, reach)).map_err(|e| e.to_string())?;
                                    if hits.len() % 2 == 1 {
                                        continue;
                                    }
                                }
                                for pair in hits.chunks(2) {
                                    let (from, to) = ((pair[0].t / d - 1.0).max(0.0), (pair[1].t / d - 1.0).min(n[axis] as f64));
                                    if to > from {
                                        let faces = (pair[0].face.index() as u32, pair[1].face.index() as u32);
                                        cast.inside.push((body as u16, from, to, faces.0, faces.1));
                                    }
                                }
                            }
                            if cast.inside.len() == begun {
                                continue;
                            }
                            let weight = wu * wv;
                            cast.inside[begun..].sort_by(|a, b| a.1.total_cmp(&b.1));
                            cast.rays.push((cu * steps[u] + cv * steps[v], weight, begun));
                            let mut cell = [0; 3];
                            (cell[u], cell[v]) = (cu, cv);
                            for &(body, from, to, ..) in &cast.inside[begun..] {
                                for along in from as usize..n[axis] {
                                    let inside = to.min(along as f64 + 1.0) - from.max(along as f64);
                                    if inside <= 0.0 {
                                        break;
                                    }
                                    cell[axis] = along;
                                    let Some(local) = shares[body as usize].local(cell) else { continue };
                                    filled[body as usize][local] += (weight * inside) as f32;
                                    if inside >= 1.0 - 1e-6 {
                                        through[body as usize][local] = true;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Ok((cast, filled, through))
        };
        let found: Vec<_> = std::thread::scope(|scope| {
            let along = &along;
            let handles: Vec<_> = (0..3).map(|axis| crate::threads::spawn(scope, move || along(axis))).collect();
            handles.into_iter().map(|h| h.join().unwrap_or_else(|_| Err("the kernel failed following a ray".into()))).collect()
        });
        let mut casts = Vec::with_capacity(3);
        let volumes: Vec<f64> = solids.iter().map(|solid| measure::volume(solid).abs()).collect();
        let part = |total: f64, volume: f64| if volume > 0.0 { total / volume } else if total > 0.0 { 1.0 } else { 0.0 };
        for (axis, one) in found.into_iter().enumerate() {
            let (cast, filled, through) = one?;
            for ((share, volume), (filled, through)) in shares.iter_mut().zip(&volumes).zip(filled.into_iter().zip(through)) {
                // Each axis' rays are one measure of the same shares: a thin solid is measured
                // best by those that cross it and worst by those beside it, so they are averaged.
                share.followed_along[axis] = part(filled.iter().map(|&x| x as f64).sum::<f64>() * d * d * d, *volume);
                for (f, more) in share.f.iter_mut().zip(filled) {
                    *f += more / 3.0;
                }
                for (local, through) in through.into_iter().enumerate() {
                    share.through[local] |= (through as u8) << axis;
                }
            }
            casts.push(cast);
        }
        for (share, &volume) in shares.iter_mut().zip(&volumes) {
            let total: f64 = share.f.iter().map(|&x| x as f64).sum::<f64>() * d * d * d;
            share.followed = part(total, volume);
            // It goes on into the next cell along an axis where it is in that one too.
            let steps = [1, share.n[0], share.n[0] * share.n[1]];
            for local in 0..share.f.len() {
                if share.f[local] <= 0.0 {
                    continue;
                }
                let at = [local % share.n[0], local / share.n[0] % share.n[1], local / steps[2]];
                for axis in 0..3 {
                    let before = at[axis] > 0 && share.f[local - steps[axis]] > 0.0;
                    let after = at[axis] + 1 < share.n[axis] && share.f[local + steps[axis]] > 0.0;
                    share.reaches[local] |= ((before || after) as u8) << axis;
                }
            }
            if total > 0.0 {
                // Set right by its real volume, which the kernel knows exactly, unless that is so
                // far off that the cells have not followed it at all.
                let scale = (1.0 / share.followed).clamp(0.5, 2.0) as f32;
                for f in &mut share.f {
                    *f = (*f * scale).min(1.0);
                }
            }
            share.most = share.f.iter().fold(0.0, |m, &f| m.max(f));
            share.core = share.most >= 0.5;
        }

        // Each cell's solids, one cell after another.
        let each = |share: &Share, visit: &mut dyn FnMut(usize, usize)| {
            for z in 0..share.n[2] {
                for y in 0..share.n[1] {
                    for x in 0..share.n[0] {
                        let local = x + share.n[0] * (y + share.n[1] * z);
                        if share.f[local] > 1e-7 {
                            visit((share.low[0] + x) + n[0] * ((share.low[1] + y) + n[1] * (share.low[2] + z)), local);
                        }
                    }
                }
            }
        };
        let mut starts = vec![0u32; len + 1];
        for share in &shares {
            each(share, &mut |cell, _| starts[cell + 1] += 1);
        }
        for cell in 0..len {
            starts[cell + 1] += starts[cell];
        }
        let mut next = starts.clone();
        let mut parts = vec![(0u16, 0f32); starts[len] as usize];
        for (index, share) in shares.iter().enumerate() {
            each(share, &mut |cell, local| {
                parts[next[cell] as usize] = (index as u16 + 1, share.f[local]);
                next[cell] += 1;
            });
        }
        let labels = (0..len)
            .map(|cell| {
                let here = &parts[starts[cell] as usize..starts[cell + 1] as usize];
                let most = |thin: bool| {
                    here.iter()
                        .filter(|p| shares[p.0 as usize - 1].core != thin && (thin || p.1 >= 0.5))
                        .max_by(|a, b| a.1.total_cmp(&b.1))
                        .map(|p| p.0)
                };
                most(false).or_else(|| most(true)).unwrap_or(0)
            })
            .collect();
        Ok(Mix { n, labels, shares, casts, starts, parts })
    }

    /// The solids in a cell, each from 1, and how much of it each has.
    pub fn parts(&self, cell: usize) -> &[(u16, f32)] {
        &self.parts[self.starts[cell] as usize..self.starts[cell + 1] as usize]
    }

    fn place(&self, cell: usize) -> [usize; 3] {
        [cell % self.n[0], cell / self.n[0] % self.n[1], cell / (self.n[0] * self.n[1])]
    }

    /// Whether a solid, from 1, is one its cells hold at a temperature in `cell`: where it has
    /// as much of the cell as it has of any, or, for one thinner than the cells, where the cell
    /// is counted as its own.
    pub fn holds(&self, body: usize, cell: usize) -> bool {
        let share = &self.shares[body - 1];
        if !share.core {
            return self.labels[cell] as usize == body;
        }
        share.local(self.place(cell)).is_some_and(|local| share.f[local] >= 0.99 * share.most)
    }

    /// Which face of its solid each side of a solid's cell on its outside lies on: for each
    /// such side, `(cell, side)` with sides low x, high x, low y, …, the kernel's number of the
    /// face. A side faces something other than its own solid: the medium, another solid, or the
    /// edge of the grid.
    ///
    /// The rays tell where they crossed which face. A side takes the face most of the rays
    /// crossing its way, going out of the solid through it, crossed in its cell or the one past
    /// it; failing that, the face most crossed in its cell any way; and failing that, in the
    /// cells about it. A staircase of cells along a slanted face is so given the face it stands
    /// for, and a side where two faces meet the one with the most of it.
    pub fn surface_faces(&self) -> std::collections::HashMap<(u32, u8), u32> {
        use std::collections::HashMap;
        let n = self.n;
        let steps = [1, n[0], n[0] * n[1]];
        let len = self.labels.len();
        // Each crossing in each cell: the solid, from 1, the face, the side it goes out by, and
        // how much of the cell's section its ray stands for.
        let mut crossed: HashMap<u32, Vec<(u16, u32, u8, f64)>> = HashMap::new();
        for (axis, cast) in self.casts.iter().enumerate() {
            for (index, &(start, weight, begun)) in cast.rays.iter().enumerate() {
                let end = cast.rays.get(index + 1).map_or(cast.inside.len(), |next| next.2);
                for &(body, from, to, into, out) in &cast.inside[begun..end] {
                    let last = n[axis] as f64 - 1.0;
                    let enters = from.floor().clamp(0.0, last) as usize;
                    let leaves = (to.ceil() - 1.0).clamp(0.0, last) as usize;
                    for (at, face, side) in [(enters, into, 2 * axis), (leaves, out, 2 * axis + 1)] {
                        crossed.entry((start + at * steps[axis]) as u32).or_default().push((body + 1, face, side as u8, weight));
                    }
                }
            }
        }
        let at = |c: usize| [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
        let index = |place: [usize; 3]| place[0] + n[0] * (place[1] + n[1] * place[2]);
        // The face most crossed among `cells`, by `body`, and on `side` where one is given.
        let most = |cells: &[usize], body: u16, side: Option<u8>| -> Option<u32> {
            let mut tally: Vec<(u32, f64)> = Vec::new();
            for &c in cells {
                for &(b, face, s, weight) in crossed.get(&(c as u32)).map_or(&[][..], |v| &v[..]) {
                    if b != body || side.is_some_and(|side| side != s) {
                        continue;
                    }
                    match tally.iter_mut().find(|entry| entry.0 == face) {
                        Some(entry) => entry.1 += weight,
                        None => tally.push((face, weight)),
                    }
                }
            }
            tally.into_iter().max_by(|a, b| a.1.total_cmp(&b.1)).map(|entry| entry.0)
        };
        let mut faces = HashMap::new();
        for c in (0..len).filter(|&c| self.labels[c] != 0) {
            let body = self.labels[c];
            for side in 0..6u8 {
                let next = past(n, at(c), side as usize).map(index);
                if next.is_some_and(|next| self.labels[next] == body) {
                    continue;
                }
                let face = most(&[c], body, Some(side))
                    .or_else(|| next.and_then(|next| most(&[next], body, Some(side))))
                    .or_else(|| most(&[c], body, None))
                    .or_else(|| {
                        let place = at(c);
                        let mut about = Vec::with_capacity(26);
                        for dz in -1i64..=1 {
                            for dy in -1i64..=1 {
                                for dx in -1i64..=1 {
                                    let near = [place[0] as i64 + dx, place[1] as i64 + dy, place[2] as i64 + dz];
                                    if (dx, dy, dz) != (0, 0, 0) && (0..3).all(|a| near[a] >= 0 && (near[a] as usize) < n[a]) {
                                        about.push(index(near.map(|x| x as usize)));
                                    }
                                }
                            }
                        }
                        most(&about, body, None)
                    });
                if let Some(face) = face {
                    faces.insert((c as u32, side), face);
                }
            }
        }
        faces
    }

    /// Whether a solid, from 1, is thinner than the cells; and how well they followed it.
    pub fn followed(&self, body: usize) -> (bool, f64) {
        (!self.shares[body - 1].core, self.shares[body - 1].followed)
    }

    /// The conductivity of each half of each cell along each axis, for solids and a medium of
    /// `k`, the medium's first: for each axis, the halves towards the low side and the high.
    ///
    /// A cell has one temperature: its solid's where it is counted as a solid's or the medium
    /// carries nothing, and the medium's otherwise. Along each ray through it that is at the
    /// cell's middle if the middle is in the one whose temperature it is, and otherwise at the
    /// nearest face of a solid, where the two meet.
    /// From there to each end of the cell the ray is a column of whatever it passes through, one
    /// after the other: in series. The rays through a cell are side by side: in parallel. So a
    /// sheet lying along an axis adds its share of a cell to what the cell carries that way, one
    /// lying across adds its thickness over its conductivity to the resistance, and a part whose
    /// face is inside a cell is joined to the rest of itself and parted from what is past it.
    ///
    /// A solid thinner than the cells that conducts better than the medium and crosses a cell
    /// on a slant leaves it by a face no ray follows it to: it would be cut by the medium at
    /// every cell. Towards such a face it is taken instead to conduct by the greater of its shares of
    /// the cells either side.
    pub fn conductivity(&self, k: &[f64]) -> [[Vec<f64>; 2]; 3] {
        let medium = k[0];
        let len = self.labels.len();
        let steps = [1, self.n[0], self.n[0] * self.n[1]];
        // By solid and its cell: the axes along which it is on a slant.
        let slanted: Vec<Vec<u8>> = self
            .shares
            .iter()
            .enumerate()
            .map(|(body, share)| {
                let eligible = !share.core && k[body + 1] > medium;
                (0..share.f.len())
                    .map(|local| {
                        let (through, reaches) = (share.through[local], share.reaches[local]);
                        if eligible && share.f[local] > 0.0 && through.count_ones() <= 1 { reaches & !through } else { 0 }
                    })
                    .collect()
            })
            .collect();
        let mut out = [0, 1, 2].map(|_| [vec![medium; len], vec![medium; len]]);
        // The resistance of a stretch of the medium, in cells over W/(m·K).
        let gap = |length: f64| if length <= 1e-9 { 0.0 } else if medium > 0.0 { length / medium } else { f64::INFINITY };
        for (axis, cast) in self.casts.iter().enumerate() {
            // What one ray is inside, cell by cell: the cell along the row, the solid and its
            // conductivity, and from where to where in the cell.
            let mut pieces: Vec<(usize, usize, f64, f64, f64)> = Vec::new();
            for (index, &(row, weight, begun)) in cast.rays.iter().enumerate() {
                let end = cast.rays.get(index + 1).map_or(cast.inside.len(), |next| next.2);
                let mut cell = self.place(row);
                pieces.clear();
                for &(body, from, to, ..) in &cast.inside[begun..end] {
                    let share = &self.shares[body as usize];
                    for along in from as usize..self.n[axis] {
                        let (a, b) = (from.max(along as f64) - along as f64, to.min(along as f64 + 1.0) - along as f64);
                        if b <= a {
                            break;
                        }
                        cell[axis] = along;
                        let Some(local) = share.local(cell) else { continue };
                        if slanted[body as usize][local] >> axis & 1 == 0 {
                            pieces.push((along, body as usize, k[body as usize + 1], a, b));
                        }
                    }
                }
                pieces.sort_by(|a, b| a.0.cmp(&b.0).then(a.3.total_cmp(&b.3)));
                let mut first = 0;
                while first < pieces.len() {
                    let along = pieces[first].0;
                    let last = first + pieces[first..].iter().take_while(|p| p.0 == along).count();
                    let here = &pieces[first..last];
                    first = last;
                    // Where the cell's temperature is, along this ray.
                    let index = row + along * steps[axis];
                    // The solids about the middle, as one stretch.
                    let (mut from, mut to) = (0.5, 0.5);
                    for p in here.iter().filter(|p| p.3 <= 0.5) {
                        if p.4 >= 0.5 && from == to {
                            (from, to) = (p.3, p.4);
                        }
                    }
                    if to > from {
                        for p in here.iter().rev() {
                            if p.4 >= from - 1e-9 && p.3 < from {
                                from = p.3;
                            }
                        }
                        for p in here {
                            if p.3 <= to + 1e-9 && p.4 > to {
                                to = p.4;
                            }
                        }
                    }
                    let node = if medium <= 0.0 || self.labels[index] != 0 {
                        if to > from {
                            0.5
                        } else {
                            here.iter().flat_map(|p| [p.3, p.4]).min_by(|a, b| (a - 0.5).abs().total_cmp(&(b - 0.5).abs())).unwrap_or(0.5)
                        }
                    } else if to <= from || (from <= 1e-9 && to >= 1.0 - 1e-9) {
                        0.5
                    } else if from <= 1e-9 || (to < 1.0 - 1e-9 && to - 0.5 < 0.5 - from) {
                        to
                    } else {
                        from
                    };
                    // The resistance from there to each end, and whether the section of a thin
                    // solid on the way needs setting right for how the rays counted it.
                    let (mut low, mut high, mut at, mut fit, mut best) = (0.0, 0.0, 0.0f64, 1.0, 0.0);
                    for &(_, body, solid, a, b) in here {
                        let a = a.max(at);
                        if b <= a {
                            continue;
                        }
                        // The medium before it, then the solid itself, each side of the node.
                        low += gap(a.min(node) - at.min(node));
                        high += gap(a.max(node) - at.max(node));
                        let inside = |from: f64, to: f64| if to > from { (to - from) / solid } else { 0.0 };
                        low += inside(a.min(node), b.min(node));
                        high += inside(a.max(node), b.max(node));
                        at = b;
                        let share = &self.shares[body];
                        if !share.core && solid > best && share.followed_along[axis] > 0.0 {
                            fit = (1.0 / share.followed_along[axis]).clamp(0.5, 2.0);
                            best = solid;
                        }
                    }
                    low += gap(1.0f64.min(node) - at.min(node));
                    high += gap(1.0 - at.max(node));
                    // A solid that runs the whole way along the ray, in a cell counted as the
                    // medium's, is the edge of one whose own cells are beside this one. What it
                    // carries it carries at their temperature and not the medium's, so it is
                    // counted as theirs: the solid then has all of its section, and no skin of
                    // cells that carry heat well and are joined to it badly.
                    let mut into = index;
                    if medium > 0.0 && self.labels[index] == 0 && from <= 1e-9 && to >= 1.0 - 1e-9 {
                        let body = here[0].1 as u16 + 1;
                        cell[axis] = along;
                        'beside: for across in [(axis + 1) % 3, (axis + 2) % 3] {
                            if cell[across] > 0 && self.labels[index - steps[across]] == body {
                                into = index - steps[across];
                                break 'beside;
                            }
                            if cell[across] + 1 < self.n[across] && self.labels[index + steps[across]] == body {
                                into = index + steps[across];
                                break 'beside;
                            }
                        }
                    }
                    for (side, resistance) in [low, high].into_iter().enumerate() {
                        // Half a cell of the medium is what was there before this ray was counted.
                        let carried = if resistance.is_finite() { 0.5 / resistance.max(1e-12) } else { 0.0 };
                        out[axis][side][into] += weight * fit * (carried - medium);
                    }
                }
            }
        }
        // On a slant: towards each cell it goes on into, by the greater of its shares of the
        // two, which is nearer how much of the face between them it crosses than either alone.
        for (body, share) in self.shares.iter().enumerate() {
            let more = k[body + 1] - medium;
            let near = [1, share.n[0], share.n[0] * share.n[1]];
            for (local, &axes) in slanted[body].iter().enumerate().filter(|&(_, &axes)| axes != 0) {
                let at = [local % share.n[0], local / share.n[0] % share.n[1], local / near[2]];
                let cell = (share.low[0] + at[0]) + self.n[0] * ((share.low[1] + at[1]) + self.n[1] * (share.low[2] + at[2]));
                for axis in (0..3).filter(|axis| axes >> axis & 1 == 1) {
                    let next = [
                        (at[axis] > 0).then(|| share.f[local - near[axis]]),
                        (at[axis] + 1 < share.n[axis]).then(|| share.f[local + near[axis]]),
                    ];
                    for (side, next) in next.into_iter().enumerate() {
                        if let Some(next) = next.filter(|&next| next > 0.0) {
                            out[axis][side][cell] += share.f[local].max(next) as f64 * more;
                        }
                    }
                }
            }
        }
        for side in out.iter_mut().flatten() {
            for k in side.iter_mut() {
                *k = k.max(0.0);
            }
        }
        out
    }
}

/// Which solid each cell of a grid is counted as: 0 for none, and otherwise the solid's place
/// in `solids`, counted from 1. A cell is the solid's that has the better part of it; a solid
/// too thin to have the better part of any cell has those it is the most of.
#[cfg(test)]
pub fn voxelize(solids: &[&Brep], origin: [f64; 3], d: f64, n: [usize; 3]) -> Result<Vec<u16>, String> {
    Ok(Mix::new(solids, origin, d, n, samples())?.labels)
}

fn tolerance() -> f64 {
    1e-6
}

fn iterations() -> usize {
    20_000
}

fn edge() -> Edge {
    Edge::Convection
}

fn samples() -> usize {
    2
}

/// What to study: a grid about the solids, and what each of them is. Each list is by a solid's
/// place among them, counted from 1, with the medium's first.
#[derive(Deserialize)]
pub struct Ask {
    /// The grid's low corner, in the solids' units, which are millimeters.
    origin: [f64; 3],
    cells: [usize; 3],
    /// A cell's side, in millimeters.
    spacing: f64,
    /// W/(m·K).
    conductivity: Vec<f64>,
    /// Watts made in the whole of each, spread evenly through it.
    #[serde(default)]
    power: Vec<f64>,
    /// The temperature each is held at, or none.
    #[serde(default)]
    fixed: Vec<Option<f64>>,
    /// m²·K/W where two solids touch.
    #[serde(default)]
    contact: f64,
    #[serde(default = "edge")]
    edge: Edge,
    #[serde(default)]
    h: f64,
    #[serde(default)]
    ambient: f64,
    #[serde(default = "tolerance")]
    tolerance: f64,
    #[serde(default = "iterations")]
    iterations: usize,
    /// How many rays across a cell, each way, measure what is in it.
    #[serde(default = "samples")]
    samples: usize,
    /// Whether the solids radiate, to the surroundings and to each other.
    #[serde(default)]
    radiation: bool,
    /// How well each radiates, from 0 to 1; the medium's is not used.
    #[serde(default)]
    emissivity: Vec<f64>,
    /// W/(m²·K) from each solid's faces to the medium, where the edge is
    /// [`Edge::Surfaces`]; `h` for any not given. The medium's is not used.
    #[serde(default)]
    films: Vec<f64>,
    /// What is done to some faces of a solid, apart from the rest of it.
    #[serde(default, rename = "faceLoads")]
    face_loads: Vec<FaceLoad>,
}

/// Something done to some faces of one solid: held at a temperature, heated with a power spread
/// over them by area, or given a film of their own. Several may be said at once.
#[derive(Deserialize)]
pub struct FaceLoad {
    /// The solid, from 1.
    body: usize,
    /// The faces, by the kernel's numbers.
    faces: Vec<u32>,
    #[serde(default)]
    temperature: Option<f64>,
    /// Watts.
    #[serde(default)]
    power: Option<f64>,
    /// W/(m²·K), where the edge is [`Edge::Surfaces`].
    #[serde(default)]
    film: Option<f64>,
}

/// What became of the faces of a [`FaceLoad`].
#[derive(Serialize, Default, Clone)]
pub struct FaceReport {
    /// How many sides of cells were found on them: none where they are too small for the cells.
    sides: usize,
    /// Their area as those sides stand for it, in m².
    area: f64,
    /// The mean temperature of the cells they are on, by area.
    mean: Option<f64>,
    /// Watts out through them: into the part where they are held or heated, or into the air
    /// where they have a film.
    watts: f64,
}

impl Ask {
    /// How many cells there are, unless that is more than can be counted.
    pub fn len(&self) -> Option<usize> {
        self.cells.iter().try_fold(1usize, |all, &n| all.checked_mul(n)).filter(|&all| all <= 1 << 28)
    }
}

/// What became of one solid, or of the medium.
#[derive(Serialize, Default, Clone)]
pub struct Body {
    /// How many cells are counted as its own.
    cells: usize,
    /// How many of them nothing settles the temperature of.
    unsettled: usize,
    /// The coolest and warmest of its own cells, and their mean by how much of each it has; or,
    /// for one with no cell of its own, the mean of all it has any of.
    min: Option<f64>,
    mean: Option<f64>,
    max: Option<f64>,
    /// Watts it gives straight to the surroundings, through the outside of the grid.
    out: f64,
    /// Its volume as the cells found it, over what it really is: near 1 where they followed it,
    /// and 0 where they missed it altogether.
    followed: f64,
    /// Whether it is thinner than the cells, and has the better part of none.
    thin: bool,
    /// Watts it radiates to the surroundings, which are among those it gives them.
    radiated: f64,
}

#[derive(Serialize)]
pub struct Report {
    bodies: Vec<Body>,
    /// Watts from one to another across the faces their cells share: `[from, to, watts]`, each
    /// pair once, the lower number first, negative where the heat goes the other way.
    flows: Vec<(usize, usize, f64)>,
    #[serde(rename = "powerIn")]
    power_in: f64,
    #[serde(rename = "powerOut")]
    power_out: f64,
    imbalance: f64,
    iterations: usize,
    residual: f64,
    converged: bool,
    /// How many times the temperatures were found, each with the radiation of the last.
    passes: usize,
    /// For each of the ask's face loads, in order.
    faces: Vec<FaceReport>,
}

/// W/(m²·K⁴).
const STEFAN: f64 = 5.670374419e-8;
/// 0 °C, in kelvin.
const ICE: f64 = 273.15;

/// The cell past a side of this one, if there is one: sides are low x, high x, low y, …
fn past(n: [usize; 3], place: [usize; 3], side: usize) -> Option<[usize; 3]> {
    let mut next = place;
    if side % 2 == 0 {
        next[side / 2] = place[side / 2].checked_sub(1)?;
    } else {
        next[side / 2] = place[side / 2] + 1;
    }
    (next[side / 2] < n[side / 2]).then_some(next)
}

/// What one face of each solid's cells is worth of its real surface, in m², across each axis.
///
/// The faces each solid's cells have across each axis are counted, and how much of it the rays
/// along that axis crossed, which is its surface as seen along the axis: a sheet on edge has a
/// cell's height of faces and its own thickness of surface. Seen along all three a slanted or
/// curved surface counts for more than it is, so the whole is brought to what the solid's
/// surface measures. The medium's is nothing.
fn worth(solids: &[&Brep], mix: &Mix, d: f64) -> Vec<[f64; 3]> {
    let (labels, n) = (&mix.labels[..], mix.n);
    let len = labels.len();
    let at = |c: usize| [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
    let index = |place: [usize; 3]| place[0] + n[0] * (place[1] + n[1] * place[2]);
    let mut faces = vec![[0usize; 3]; solids.len() + 1];
    for c in (0..len).filter(|&c| labels[c] != 0) {
        for side in 0..6 {
            if past(n, at(c), side).is_none_or(|next| labels[index(next)] != labels[c]) {
                faces[labels[c] as usize][side / 2] += 1;
            }
        }
    }
    let mut crossed = vec![[0.0f64; 3]; solids.len() + 1];
    for (axis, cast) in mix.casts.iter().enumerate() {
        for (index, &(_, weight, begun)) in cast.rays.iter().enumerate() {
            let end = cast.rays.get(index + 1).map_or(cast.inside.len(), |next| next.2);
            for &(body, ..) in &cast.inside[begun..end] {
                crossed[body as usize + 1][axis] += 2.0 * weight * d * d;
            }
        }
    }
    (0..=solids.len())
        .map(|body| {
            let seen: f64 = crossed[body].iter().sum();
            if body == 0 || seen <= 0.0 {
                return [0.0; 3];
            }
            let fit = (measure::area_and_volume(solids[body - 1]).0.abs() * 1e-6 / seen).clamp(0.5, 1.0);
            [0, 1, 2].map(|axis| {
                if faces[body][axis] == 0 { 0.0 } else { (fit * crossed[body][axis] / faces[body][axis] as f64).min(1.5 * d * d) }
            })
        })
        .collect()
}

/// Heat carried off the solids' faces by the medium about them, where it is not solved as a
/// conductor ([`Edge::Surfaces`]).
///
/// The medium's cells are split into pockets, each those that reach one another face to face:
/// any that reaches the outside of the grid is the open medium, at the temperature of the
/// surroundings, and each of the rest is closed off by the solids and mixed through, so all of
/// it is at one temperature, which is solved for in one of its cells. Each face of a solid's
/// cell on the medium is worth its share of the solid's real surface, times the solid's film.
struct Film {
    /// W/K from each cell to the surroundings.
    sink: Vec<f64>,
    /// W/K from a solid's cell to the cell that stands for the closed pocket beside it.
    links: Vec<(u32, u32, f64)>,
    /// Each cell's pocket: `OPEN` for the open medium, `NONE` for a solid's cell, or which of
    /// `cells` it is.
    pockets: Vec<u32>,
    /// The cell each closed pocket is solved in.
    cells: Vec<u32>,
}

impl Film {
    const NONE: u32 = u32::MAX;
    const OPEN: u32 = u32::MAX - 1;

    /// `films` is each solid's film, the medium's first; `own` a film of its own for a side of
    /// a cell, `(cell, side)`, where one has it.
    fn new(mix: &Mix, worth: &[[f64; 3]], films: &[f64], own: &std::collections::HashMap<(u32, u8), f64>) -> Film {
        let (labels, n) = (&mix.labels[..], mix.n);
        let len = labels.len();
        let at = |c: usize| [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
        let index = |place: [usize; 3]| place[0] + n[0] * (place[1] + n[1] * place[2]);
        let mut pockets = vec![Film::NONE; len];
        let mut cells = Vec::new();
        let mut stack = Vec::new();
        for start in 0..len {
            if labels[start] != 0 || pockets[start] != Film::NONE {
                continue;
            }
            // Flood the pocket, noting whether it reaches the outside and a cell of it with no
            // solid in it to stand for it.
            let mut members = vec![start];
            let mut open = false;
            pockets[start] = Film::OPEN - 1;
            stack.push(start);
            while let Some(c) = stack.pop() {
                for side in 0..6 {
                    match past(n, at(c), side) {
                        None => open = true,
                        Some(next) => {
                            let next = index(next);
                            if labels[next] == 0 && pockets[next] == Film::NONE {
                                pockets[next] = Film::OPEN - 1;
                                members.push(next);
                                stack.push(next);
                            }
                        }
                    }
                }
            }
            let mark = if open {
                Film::OPEN
            } else {
                let stand = members.iter().copied().find(|&c| mix.parts(c).is_empty()).unwrap_or(start);
                cells.push(stand as u32);
                (cells.len() - 1) as u32
            };
            for c in members {
                pockets[c] = mark;
            }
        }
        let mut sink = vec![0.0; len];
        let mut links = Vec::new();
        for c in (0..len).filter(|&c| labels[c] != 0) {
            let body = labels[c] as usize;
            let h = films.get(body).copied().unwrap_or(0.0).max(0.0);
            for side in 0..6 {
                let h = own.get(&(c as u32, side as u8)).copied().unwrap_or(h).max(0.0);
                if h <= 0.0 {
                    continue;
                }
                let g = h * worth[body][side / 2];
                match past(n, at(c), side).map(index) {
                    None => sink[c] += g,
                    Some(next) if labels[next] == 0 => match pockets[next] {
                        Film::OPEN => sink[c] += g,
                        pocket => links.push((c as u32, cells[pocket as usize], g)),
                    },
                    Some(_) => {}
                }
            }
        }
        Film { sink, links, pockets, cells }
    }
}

/// The faces that radiate, and what each sees.
///
/// A face radiates where a cell counted as a solid's meets one of the medium. It sees whatever
/// is straight ahead of it: another solid's face, which it then exchanges with as one of two
/// plates would, or nothing before the outside of the grid, which is the surroundings. What
/// each face is worth is the solid's real surface over the faces its cells have, axis by axis, since a
/// staircase of cells has more outside than what it stands for.
struct Glow {
    /// σ·A·ε from each cell to the surroundings, in W/K⁴.
    room: Vec<f64>,
    /// σ·A/(1/ε₁ + 1/ε₂ − 1) between two cells.
    pairs: Vec<(u32, u32, f64)>,
}

impl Glow {
    fn new(solids: &[&Brep], mix: &Mix, d: f64, emissivity: &[f64]) -> Glow {
        let (labels, n) = (&mix.labels[..], mix.n);
        let len = labels.len();
        let at = |c: usize| [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
        let index = |place: [usize; 3]| place[0] + n[0] * (place[1] + n[1] * place[2]);
        let worth = worth(solids, mix, d);
        let shines = |body: usize| emissivity.get(body).copied().unwrap_or(0.0).clamp(0.0, 1.0);
        let mut glow = Glow { room: vec![0.0; len], pairs: Vec::new() };
        for c in (0..len).filter(|&c| labels[c] != 0) {
            let body = labels[c] as usize;
            let own = shines(body);
            if own <= 0.0 {
                continue;
            }
            for side in 0..6 {
                let Some(mut ahead) = past(n, at(c), side) else { continue };
                if labels[index(ahead)] != 0 {
                    continue;
                }
                let seen = loop {
                    match past(n, ahead, side) {
                        None => break None,
                        Some(next) if labels[index(next)] != 0 => break Some(index(next)),
                        Some(next) => ahead = next,
                    }
                };
                match seen {
                    None => glow.room[c] += STEFAN * worth[body][side / 2] * own,
                    // Each pair once: from the one that looks up the axis.
                    Some(other) if side % 2 == 1 => {
                        let theirs = shines(labels[other] as usize);
                        if theirs > 0.0 {
                            let area = worth[body][side / 2].min(worth[labels[other] as usize][side / 2]);
                            glow.pairs.push((c as u32, other as u32, STEFAN * area / (1.0 / own + 1.0 / theirs - 1.0)));
                        }
                    }
                    Some(_) => {}
                }
            }
        }
        glow
    }
}

/// Cuts the space about `solids` into cells, solves `ask` over them and says what became of
/// each solid. Which solid each cell is counted as goes into `labels`, and each cell's
/// temperature into `temperatures`, where there is somewhere to put them.
#[cfg(test)]
pub fn study(
    solids: &[&Brep], ask: &Ask, labels: Option<&mut [u16]>, temperatures: Option<&mut [f32]>,
) -> Result<Report, String> {
    study_of(solids, &[], ask, labels, temperatures)
}

/// [`study`], the solids named by `ids`, by which what they fill of the grid is kept for the
/// next study of them on the same grid ([`kept`]); with none it is not.
pub fn study_of(
    solids: &[&Brep], ids: &[u64], ask: &Ask, labels: Option<&mut [u16]>, temperatures: Option<&mut [f32]>,
) -> Result<Report, String> {
    let len = ask.len().ok_or("the grid is too large")?;
    let count = solids.len() + 1;
    if ask.conductivity.len() != count {
        return Err("each solid needs a conductivity, and the medium".into());
    }
    let mix = kept::mix(solids, ids, ask.origin, ask.spacing, ask.cells, ask.samples)?;
    // Where the faces convect, the medium conducts nothing: what it carries is the films'.
    let surfaces = ask.edge == Edge::Surfaces;
    let mut conductivity = ask.conductivity.clone();
    if surfaces {
        conductivity[0] = 0.0;
    }
    let k = mix.conductivity(&conductivity);
    let of = |list: &[f64], body: usize| list.get(body).copied().unwrap_or(0.0);
    let held = |body: usize| ask.fixed.get(body).copied().flatten();

    // Heat is made through a solid in proportion to how much of it is where, in the cells that
    // are counted as its own, or wherever it is if none is; a solid is held at a temperature in
    // the cells that are its own.
    let mut sizes = vec![0.0; count];
    let mut anywhere = vec![0.0; count];
    for cell in 0..len {
        for &(body, share) in mix.parts(cell) {
            anywhere[body as usize] += share as f64;
            if mix.labels[cell] == body {
                sizes[body as usize] += share as f64;
            }
        }
    }
    let own: Vec<bool> = sizes.iter().map(|&size| size > 0.0).collect();
    for (size, anywhere) in sizes.iter_mut().zip(anywhere) {
        if *size <= 0.0 {
            *size = anywhere;
        }
    }
    let mut q = vec![0.0; len];
    let mut fixed = vec![f64::NAN; len];
    for cell in 0..len {
        for &(body, share) in mix.parts(cell) {
            let body = body as usize;
            if sizes[body] > 0.0 && (!own[body] || mix.labels[cell] as usize == body) {
                q[cell] += of(&ask.power, body) * share as f64 / sizes[body];
            }
            if let Some(t) = held(body).filter(|_| mix.holds(body, cell)) {
                fixed[cell] = t;
            }
        }
    }
    // Faces loaded apart from the rest of their solid: the sides of cells found on each. A face
    // held at a temperature holds the cells it is on; a power is spread over its sides by area;
    // a film of its own replaces its solid's on its sides.
    let worths = worth(solids, &mix, ask.spacing * 1e-3);
    let tags = if ask.face_loads.is_empty() { Default::default() } else { mix.surface_faces() };
    let loaded: Vec<Vec<(u32, u8)>> = ask
        .face_loads
        .iter()
        .map(|load| {
            let mut sides: Vec<(u32, u8)> = tags
                .iter()
                .filter(|&(&(c, _), face)| mix.labels[c as usize] as usize == load.body && load.faces.contains(face))
                .map(|(&side, _)| side)
                .collect();
            sides.sort_unstable();
            sides
        })
        .collect();
    let area = |&(c, side): &(u32, u8)| worths[mix.labels[c as usize] as usize][side as usize / 2];
    let mut own_films = std::collections::HashMap::new();
    for (load, sides) in ask.face_loads.iter().zip(&loaded) {
        if let Some(t) = load.temperature {
            for &(c, _) in sides {
                fixed[c as usize] = t;
            }
        }
        if let Some(watts) = load.power {
            let total: f64 = sides.iter().map(area).sum();
            if total > 0.0 {
                for side in sides {
                    q[side.0 as usize] += watts * area(side) / total;
                }
            }
        }
        if let Some(h) = load.film {
            for &side in sides {
                own_films.insert(side, h);
            }
        }
    }
    // Radiation goes as the fourth power of the temperature, so the temperatures are found
    // again and again, each time with what the last ones say a degree more would radiate, until
    // they stop changing. To the surroundings that is the tangent at the last temperature; to
    // another face it is the chord between the two, which keeps what is solved symmetric.
    let glow = ask.radiation.then(|| Glow::new(solids, &mix, ask.spacing * 1e-3, &ask.emissivity));
    let film = surfaces.then(|| {
        let films: Vec<f64> = (0..count).map(|body| ask.films.get(body).copied().unwrap_or(ask.h)).collect();
        Film::new(&mix, &worths, &films, &own_films)
    });
    let room = ask.ambient + ICE;
    let kelvin = |t: f64| (t + ICE).max(1.0);
    let fourth = |t: f64| t * t * t * t;
    let mut now: Vec<f64> = fixed.iter().map(|&t| if t.is_nan() { ask.ambient } else { t }).collect();
    // What the films give, which radiation's tangent is added to on each pass.
    let mut sink = film.as_ref().map_or(Vec::new(), |film| film.sink.clone());
    let mut links = film.as_ref().map_or(Vec::new(), |film| film.links.clone());
    // What a degree more of each cell radiates to the surroundings, as the tangent goes.
    let mut lit: Vec<f64> = Vec::new();
    let mut made = q.clone();
    let (mut passes, mut settled, mut before, mut ease, mut steps_taken) = (0, true, f64::INFINITY, 1.0, 0);
    let field = loop {
        passes += 1;
        if let Some(glow) = &glow {
            lit = glow.room.iter().zip(&now).map(|(&c, &t)| 4.0 * c * kelvin(t).powi(3)).collect();
            for c in 0..len {
                let t = kelvin(now[c]);
                made[c] = q[c] + lit[c] * (t - room) - glow.room[c] * (fourth(t) - fourth(room));
            }
            sink = match &film {
                Some(film) => film.sink.iter().zip(&lit).map(|(a, b)| a + b).collect(),
                None => lit.clone(),
            };
            links = film.as_ref().map_or(Vec::new(), |film| film.links.clone());
            links.extend(glow.pairs.iter().map(|&(a, b, c)| {
                let (ta, tb) = (kelvin(now[a as usize]), kelvin(now[b as usize]));
                (a, b, c * (ta * ta + tb * tb) * (ta + tb))
            }));
        }
        let field = solve(&Problem {
            n: ask.cells,
            d: ask.spacing * 1e-3,
            k: [0, 1, 2].map(|axis| [&k[axis][0][..], &k[axis][1][..]]),
            q: &made,
            fixed: &fixed,
            bodies: Some(&mix.labels),
            contact: ask.contact,
            edges: [if surfaces { Edge::Insulated } else { ask.edge }; 6],
            h: ask.h,
            ambient: ask.ambient,
            tolerance: ask.tolerance,
            iterations: ask.iterations,
            sink: &sink,
            links: &links,
            start: (passes > 1).then_some(&now[..]),
        })?;
        steps_taken += field.iterations;
        if glow.is_none() {
            break field;
        }
        let (mut change, mut span) = (0.0f64, 0.0f64);
        for (now, &t) in now.iter().zip(&field.t).filter(|(_, t)| !t.is_nan()) {
            change = change.max((t - *now).abs());
            span = span.max((t - ask.ambient).abs());
        }
        settled = change <= 1e-5 * span + 1e-7;
        if settled || passes >= 40 {
            break field;
        }
        // Where they swing further each time, go half way.
        if passes > 2 && change > before {
            ease = 0.5;
        }
        before = change;
        for (now, &t) in now.iter_mut().zip(&field.t).filter(|(_, t)| !t.is_nan()) {
            *now += ease * (t - *now);
        }
    };
    // What each cell radiates to the surroundings, as its temperature stands; and what the
    // tangent it was solved with says besides, which the heat counted in and out both hold.
    let shone = |c: usize| glow.as_ref().map_or(0.0, |glow| glow.room[c] * (fourth(kelvin(field.t[c])) - fourth(room)));
    let (mut power_in, mut power_out) = (field.power_in, field.power_out);
    if let Some(glow) = &glow {
        for c in (0..len).filter(|&c| glow.room[c] > 0.0 && !field.t[c].is_nan()) {
            if fixed[c].is_nan() {
                let lent = made[c] - q[c];
                power_in -= lent;
                power_out -= lent;
            } else {
                power_in += shone(c).abs();
                power_out += shone(c).abs();
            }
        }
    }

    // A held cell's film to the surroundings, which the solver never counted, since it solves
    // only for the cells not held.
    if let Some(film) = &film {
        for c in (0..len).filter(|&c| film.sink[c] > 0.0 && !fixed[c].is_nan()) {
            let watts = (film.sink[c] * (fixed[c] - ask.ambient)).abs();
            power_in += watts;
            power_out += watts;
        }
    }
    // The temperatures as they are told: the open medium at the surroundings', and each closed
    // pocket all at the temperature of the cell it was solved in.
    let mut told = field.t.clone();
    if let Some(film) = &film {
        for c in 0..len {
            match film.pockets[c] {
                Film::NONE => {}
                Film::OPEN => {
                    if told[c].is_nan() && mix.parts(c).is_empty() {
                        told[c] = ask.ambient;
                    }
                }
                pocket => {
                    let stand = film.cells[pocket as usize] as usize;
                    if c != stand && mix.parts(c).is_empty() {
                        told[c] = field.t[stand];
                    }
                }
            }
        }
    }
    // What went through each loaded face.
    let steps = [1, ask.cells[0], ask.cells[0] * ask.cells[1]];
    // Watts out of a held cell into everything not held: its neighbors, the surroundings, and
    // what it is linked to.
    let leaving = |c: usize| -> f64 {
        let t = told[c];
        if t.is_nan() {
            return 0.0;
        }
        let mut watts = (field.out[c] - lit.get(c).copied().unwrap_or(0.0)) * (t - ask.ambient) + shone(c);
        let mut to = |other: usize, g: f64| {
            if g > 0.0 && fixed[other].is_nan() && !told[other].is_nan() {
                watts += g * (t - told[other]);
            }
        };
        for axis in 0..3 {
            to(c + steps[axis], field.g[axis][c]);
            if c >= steps[axis] {
                to(c - steps[axis], field.g[axis][c - steps[axis]]);
            }
        }
        for &(a, b, g) in &links {
            if a as usize == c {
                to(b as usize, g);
            } else if b as usize == c {
                to(a as usize, g);
            }
        }
        watts
    };
    let faces: Vec<FaceReport> = ask
        .face_loads
        .iter()
        .zip(&loaded)
        .map(|(load, sides)| {
            let mut entry = FaceReport { sides: sides.len(), ..Default::default() };
            let (mut sum, mut of) = (0.0, 0.0);
            for side in sides {
                entry.area += area(side);
                let t = told[side.0 as usize];
                if !t.is_nan() {
                    sum += area(side) * t;
                    of += area(side);
                }
            }
            entry.mean = (of > 0.0).then(|| sum / of);
            entry.watts = if load.temperature.is_some() {
                let mut cells: Vec<usize> = sides.iter().map(|side| side.0 as usize).collect();
                cells.dedup();
                cells.into_iter().map(leaving).sum()
            } else if let Some(watts) = load.power {
                watts
            } else if let (Some(h), Some(film)) = (load.film, &film) {
                let n = ask.cells;
                let at = |c: usize| [c % n[0], c / n[0] % n[1], c / (n[0] * n[1])];
                sides
                    .iter()
                    .map(|&(c, side)| {
                        let fluid = match past(n, at(c as usize), side as usize).map(|p| p[0] + n[0] * (p[1] + n[1] * p[2])) {
                            None => ask.ambient,
                            Some(next) if mix.labels[next] == 0 => match film.pockets[next] {
                                Film::OPEN => ask.ambient,
                                pocket => told[film.cells[pocket as usize] as usize],
                            },
                            Some(_) => return 0.0,
                        };
                        let t = told[c as usize];
                        if t.is_nan() || fluid.is_nan() { 0.0 } else { h.max(0.0) * area(&(c, side)) * (t - fluid) }
                    })
                    .sum()
            } else {
                0.0
            };
            entry
        })
        .collect();
    let mut report = vec![Body::default(); count];
    for (body, entry) in report.iter_mut().enumerate().skip(1) {
        (entry.thin, entry.followed) = mix.followed(body);
    }
    // By how much of each cell it has: in the cells counted as its own, and in all.
    let mut sums = vec![(0.0, 0.0); count];
    let mut spread = vec![(0.0, 0.0); count];
    let mut flows = std::collections::BTreeMap::<(usize, usize), f64>::new();
    // What crosses from a face to the closed pocket of medium beside it.
    for &(a, b, g) in film.iter().flat_map(|film| &film.links) {
        let (ta, tb) = (told[a as usize], told[b as usize]);
        if ta.is_nan() || tb.is_nan() {
            continue;
        }
        let from = mix.labels[a as usize] as usize;
        *flows.entry((0, from)).or_default() -= g * (ta - tb);
    }
    // What crosses from face to face by radiation.
    for &(a, b, c) in glow.iter().flat_map(|glow| &glow.pairs) {
        let (ta, tb) = (field.t[a as usize], field.t[b as usize]);
        if ta.is_nan() || tb.is_nan() {
            continue;
        }
        let watts = c * (fourth(kelvin(ta)) - fourth(kelvin(tb)));
        if !fixed[a as usize].is_nan() && !fixed[b as usize].is_nan() {
            // Between two that are held, which the solver never saw.
            power_in += watts.abs();
            power_out += watts.abs();
        }
        let (from, to) = (mix.labels[a as usize] as usize, mix.labels[b as usize] as usize);
        if from < to {
            *flows.entry((from, to)).or_default() += watts;
        } else if to < from {
            *flows.entry((to, from)).or_default() -= watts;
        }
    }
    let steps = [1, ask.cells[0], ask.cells[0] * ask.cells[1]];
    // Whose each cell is, for what is said of it: a medium that carries nothing has no
    // temperature and passes no heat, so a cell counted as its own with some of a solid in it
    // is that solid's.
    let whose = |c: usize| -> usize {
        match mix.labels[c] {
            0 if conductivity[0] <= 0.0 => {
                mix.parts(c).iter().max_by(|a, b| a.1.total_cmp(&b.1)).map_or(0, |part| part.0 as usize)
            }
            label => label as usize,
        }
    };
    for c in 0..len {
        // The open medium is the surroundings, where the faces convect: nothing to tell of it.
        if film.as_ref().is_some_and(|film| film.pockets[c] == Film::OPEN && mix.parts(c).is_empty()) {
            continue;
        }
        let body = whose(c);
        let t = told[c];
        let entry = &mut report[body];
        entry.cells += 1;
        if t.is_nan() {
            entry.unsettled += 1;
            continue;
        }
        entry.min = Some(entry.min.map_or(t, |m: f64| m.min(t)));
        entry.max = Some(entry.max.map_or(t, |m: f64| m.max(t)));
        let tangent = lit.get(c).copied().unwrap_or(0.0);
        entry.out += (field.out[c] - tangent) * (t - ask.ambient) + shone(c);
        entry.radiated += shone(c);
        let mut medium = 1.0;
        for &(part, share) in mix.parts(c) {
            let to = if part as usize == body { &mut sums } else { &mut spread };
            to[part as usize].0 += share as f64 * t;
            to[part as usize].1 += share as f64;
            medium -= share as f64;
        }
        if medium > 0.0 {
            let to = if body == 0 { &mut sums } else { &mut spread };
            to[0].0 += medium * t;
            to[0].1 += medium;
        }
        for axis in 0..3 {
            let g = field.g[axis][c];
            if g == 0.0 {
                continue;
            }
            let other = c + steps[axis];
            let next = whose(other);
            if next == body || told[other].is_nan() {
                continue;
            }
            let watts = g * (t - told[other]);
            if body < next {
                *flows.entry((body, next)).or_default() += watts;
            } else {
                *flows.entry((next, body)).or_default() -= watts;
            }
        }
    }
    for (body, entry) in report.iter_mut().enumerate() {
        let (sum, of) = if sums[body].1 > 0.0 { sums[body] } else { spread[body] };
        if of > 0.0 {
            entry.mean = Some(sum / of);
        }
    }
    if let Some(labels) = labels {
        labels.copy_from_slice(&mix.labels);
    }
    if let Some(temperatures) = temperatures {
        for (out, t) in temperatures.iter_mut().zip(&told) {
            *out = *t as f32;
        }
    }
    let imbalance = if power_in.max(power_out) > 0.0 { (power_in - power_out).abs() / power_in.max(power_out) } else { 0.0 };
    Ok(Report {
        bodies: report,
        flows: flows.into_iter().map(|((a, b), w)| (a, b, w)).collect(),
        power_in,
        power_out,
        imbalance,
        iterations: steps_taken,
        residual: field.residual,
        converged: field.converged && settled,
        passes,
        faces,
    })
}
