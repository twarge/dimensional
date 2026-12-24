// SPDX-License-Identifier: Apache-2.0

//! The modes parts ring at: K φ = ω² M φ for the lowest few, M the mass lumped at the nodes,
//! found by LOBPCG (Knyazev's locally optimal block preconditioned conjugate gradients) with the
//! static study's multigrid as its preconditioner.
//!
//! Each step takes, for every mode not yet found, the residual K x − λ M x through one V-cycle
//! of K + αM, and the best combination of the modes, those corrections and the last step's
//! change (the Rayleigh–Ritz step) is the next guess. A part nothing holds can move whole
//! without bending, and K resists none of that: those six motions are known and left out of
//! the guesses, and the shift α, a millionth of the stiffest element's own frequency squared,
//! keeps the V-cycle's coarsest grid from being singular.
//!
//! The modes found are kept a while, by all they were found from (see [`Kept`]): a study of how
//! the parts ring, a shock and a vibration of the same parts held the same way want the same
//! modes, and each opened in turn would otherwise find them again.

use std::hash::{Hash, Hasher};
use std::sync::{Arc, Mutex};

use super::eigen::{gram, mix, orthonormal, symmetric};
use crate::structural::{Cube, Elements, Level, Multigrid, Report, Setup, node_position};

/// The lowest modes, as LOBPCG found them.
pub(crate) struct Eigen {
    /// ω², 1/s², least first.
    pub values: Vec<f64>,
    /// Each mode's displacement at every direction of every node, m, M-normalized: φᵀ M φ = 1.
    pub vectors: Vec<Vec<f64>>,
    pub iterations: usize,
    /// The largest residual of a mode wanted, as a share of K φ.
    pub residual: f64,
    pub converged: bool,
}

/// Modes found lately, each by a key of everything LOBPCG was given: the elements, their
/// stiffness and mass, the directions the fixtures hold, each material's cube (its Poisson's
/// ratio's), the grid's place and spacing (the rigid motions), the shift, and how many modes were
/// wanted. Those make the same modes to the last bit, whatever study asked. A study that wants
/// fewer finds its own: the first of more, found with a larger block, differ from them in the last
/// few digits, and what a study finds is not to hang on what was studied before it. The most
/// recently used are kept, a few, and no more than [`Kept::ROOM`] bytes of them.
pub(crate) struct Kept {
    entries: Vec<(u128, usize, Arc<Eigen>)>,
}

impl Kept {
    const ROOM: usize = 1 << 30;
    const MOST: usize = 6;

    fn shared() -> &'static Mutex<Kept> {
        static KEPT: Mutex<Kept> = Mutex::new(Kept { entries: Vec::new() });
        &KEPT
    }

    /// The key of the modes `fine` and `cubes` give, on the grid `ask` places, `rigid` left out.
    fn key(cells: &Elements, ask: &crate::structural::Ask, fine: &Level, cubes: &[Cube]) -> u128 {
        let mut halves = [std::hash::DefaultHasher::new(), std::hash::DefaultHasher::new()];
        halves[1].write_u64(0x9e37_79b9_7f4a_7c15);
        for h in halves.iter_mut() {
            fine.n.hash(h);
            fine.elements.hash(h);
            for (material, stiffness) in &fine.fine {
                material.hash(h);
                stiffness.to_bits().hash(h);
            }
            for m in &fine.mass {
                m.to_bits().hash(h);
            }
            fine.free.hash(h);
            fine.shift.to_bits().hash(h);
            for cube in cubes {
                for x in &cube.k {
                    x.to_bits().hash(h);
                }
            }
            cells.body.hash(h);
            for x in ask.origin {
                x.to_bits().hash(h);
            }
            ask.spacing.to_bits().hash(h);
        }
        (halves[0].finish() as u128) << 64 | halves[1].finish() as u128
    }

    /// The `want` modes kept for `key`.
    fn take(key: u128, want: usize) -> Option<Eigen> {
        let mut kept = Self::shared().lock().ok()?;
        let at = kept.entries.iter().position(|(k, found, _)| *k == key && *found == want)?;
        let entry = kept.entries.remove(at);
        let eigen = Eigen {
            values: entry.2.values.clone(),
            vectors: entry.2.vectors.clone(),
            iterations: entry.2.iterations,
            residual: entry.2.residual,
            converged: entry.2.converged,
        };
        kept.entries.insert(0, entry);
        Some(eigen)
    }

    /// Keeps `eigen`, found for `key` with `want` asked for, first.
    fn keep(key: u128, want: usize, eigen: &Eigen) {
        let Ok(mut kept) = Self::shared().lock() else { return };
        let copy = Eigen {
            values: eigen.values.clone(),
            vectors: eigen.vectors.clone(),
            iterations: eigen.iterations,
            residual: eigen.residual,
            converged: eigen.converged,
        };
        kept.entries.retain(|(k, found, _)| *k != key || *found != want);
        kept.entries.insert(0, (key, want, Arc::new(copy)));
        let mut used = 0;
        let mut count = 0;
        kept.entries.retain(|(_, _, e)| {
            used += e.vectors.iter().map(|v| v.len() * 8).sum::<usize>();
            count += 1;
            count == 1 || (count <= Self::MOST && used <= Self::ROOM)
        });
    }

    /// Forgets every mode kept.
    #[cfg(test)]
    pub(crate) fn forget() {
        if let Ok(mut kept) = Self::shared().lock() {
            kept.entries.clear();
        }
    }
}

/// What a study of modes has to hand once they are found.
pub(crate) struct Modal {
    pub cubes: Vec<Cube>,
    /// The multigrid, its first level the cells' own as held, with K + shift M.
    pub grid: Multigrid,
    /// Each direction of each node's mass, kg; nothing where it is held or nothing is.
    pub mass: Vec<f64>,
    pub shift: f64,
    /// Rigid motions of pieces nothing holds, left out of the modes.
    pub rigid: usize,
    pub found: Eigen,
    /// ω² past which a mode is the stiffest element's own: what "nothing" is measured against.
    pub scale: f64,
    /// Whether the modes were kept from a study before, not found anew.
    pub reused: bool,
}

impl Modal {
    /// Sets up the cells and finds `want` modes. `told` hears how far it has got, from 0 to 1.
    pub fn find(
        cells: &Elements, ask: &crate::structural::Ask, setup: Setup, want: usize, report: &mut Report, told: &mut dyn FnMut(f64),
    ) -> Result<Modal, String> {
        let pieces = setup.pieces(cells, &[]);
        let Setup { cubes, mut fine } = setup;
        if fine.fine.is_empty() {
            return Err("there is nothing to study".into());
        }
        let node_count = fine.node_count();

        // Each node's mass, and the stiffest element's own frequency squared.
        let mut mass = vec![0.0; 3 * node_count];
        let mut scale = 0.0f64;
        for cell in 0..cells.body.len() {
            let element = fine.elements[cell];
            if element == 0 {
                continue;
            }
            let e = element as usize - 1;
            let m = fine.mass[e];
            let (material, stiffness) = fine.fine[e];
            let k = &cubes[material as usize].k;
            let diagonal = (0..24).map(|i| k[i * 24 + i]).fold(0.0, f64::max);
            if m > 0.0 {
                scale = scale.max(stiffness * diagonal / m);
            }
            for node in fine.corners(cell) {
                for d in 0..3 {
                    mass[3 * node + d] += m;
                }
            }
        }
        for node in 0..node_count {
            for d in 0..3 {
                if !fine.free[node][d] {
                    mass[3 * node + d] = 0.0;
                }
            }
        }
        if !(scale > 0.0) {
            return Err("the parts have no mass: give them materials".into());
        }

        // The rigid motions of each piece nothing holds, about its middle.
        let mut rigid = Vec::new();
        for (piece, held) in &pieces {
            if *held {
                continue;
            }
            let mut nodes: Vec<usize> = piece.iter().flat_map(|&cell| fine.corners(cell)).collect();
            nodes.sort_unstable();
            nodes.dedup();
            let total: f64 = nodes.iter().map(|&n| mass[3 * n]).sum();
            if !(total > 0.0) {
                continue;
            }
            let mut middle = [0.0; 3];
            for &n in &nodes {
                let p = node_position(ask, n);
                for a in 0..3 {
                    middle[a] += mass[3 * n] * p[a] * 1e-3 / total;
                }
            }
            for motion in 0..6 {
                let mut v = vec![0.0; 3 * node_count];
                for &n in &nodes {
                    let p = node_position(ask, n);
                    let r = [p[0] * 1e-3 - middle[0], p[1] * 1e-3 - middle[1], p[2] * 1e-3 - middle[2]];
                    let u = match motion {
                        0 => [1.0, 0.0, 0.0],
                        1 => [0.0, 1.0, 0.0],
                        2 => [0.0, 0.0, 1.0],
                        3 => [0.0, -r[2], r[1]],
                        4 => [r[2], 0.0, -r[0]],
                        _ => [-r[1], r[0], 0.0],
                    };
                    v[3 * n..3 * n + 3].copy_from_slice(&u);
                }
                rigid.push(v);
            }
        }
        let rigid = orthonormal(rigid, None, &mass).0;
        // As the time goes: the levels take a twentieth or so, LOBPCG the rest.
        told(0.01);

        // The levels: K alone where everything is held, else with a little of the mass.
        let shift = if pieces.iter().any(|(_, held)| !held) { 1e-6 * scale } else { 0.0 };
        fine.shift = shift;
        let backup = fine.clone();
        let (grid, shift) = match Setup::multigrid(fine, &cubes) {
            Ok(grid) => (grid, shift),
            // Held, but along too few ways to stand: rollers alone, say.
            Err(why) if why == "held" && shift == 0.0 => {
                let mut fine = backup;
                fine.shift = 1e-6 * scale;
                (Setup::multigrid(fine, &cubes).map_err(|_| "the parts cannot be held still enough to ring".to_string())?, 1e-6 * scale)
            }
            Err(why) => return Err(why),
        };
        report.levels = grid.levels.len();
        told(0.05);
        let mut grid = grid;
        // Kept from a study of the same parts held the same way, or found.
        let key = Kept::key(cells, ask, &grid.levels[0], &cubes);
        if let Some(found) = Kept::take(key, want) {
            told(1.0);
            return Ok(Modal { cubes, grid, mass, shift, rigid: rigid.len(), found, scale, reused: true });
        }
        let found = lobpcg(&mut grid, &cubes, &mass, &rigid, want, 1e-5, 400, scale, &mut |share| told(0.05 + 0.95 * share));
        // Not what a study stopped partway found: that is never told back.
        Kept::keep(key, want, &found);
        Ok(Modal { cubes, grid, mass, shift, rigid: rigid.len(), found, scale, reused: false })
    }
}

/// How many steps the largest residual is given to halve before LOBPCG is taken to have stalled.
const STALL: usize = 40;

/// The `want` lowest modes of K φ = λ M φ over the directions the multigrid's first level frees,
/// none of them along `rigid` (M-orthonormal). `scale` is about the largest λ there is.
pub(crate) fn lobpcg(
    grid: &mut Multigrid, cubes: &[Cube], mass: &[f64], rigid: &[Vec<f64>], want: usize, tolerance: f64, limit: usize,
    scale: f64, told: &mut dyn FnMut(f64),
) -> Eigen {
    let size = mass.len();
    let free: Vec<bool> = (0..size).map(|i| grid.levels[0].free[i / 3][i % 3] && mass[i] > 0.0).collect();
    let free_count = free.iter().filter(|f| **f).count();
    let room = free_count.saturating_sub(rigid.len());
    let block = (want + (want / 4).max(3)).min(room);
    let want = want.min(block);
    let empty = Eigen { values: Vec::new(), vectors: Vec::new(), iterations: 0, residual: 0.0, converged: true };
    if block == 0 {
        return empty;
    }
    let deflate = |x: &mut [f64]| {
        for y in rigid {
            let c: f64 = y.iter().zip(mass).zip(x.iter()).map(|((y, m), x)| y * m * x).sum();
            if c != 0.0 {
                for (x, y) in x.iter_mut().zip(y) {
                    *x -= c * y;
                }
            }
        }
    };
    let stiffness = |grid: &Multigrid, x: &[f64]| -> Vec<f64> {
        let mut y = vec![0.0; size];
        grid.levels[0].apply_with(cubes, x, &mut y, 0.0);
        y
    };
    // A V-cycle for each of `rs` at once, nothing where nothing moves, and none of the rigid
    // motions.
    let precondition = |grid: &Multigrid, rs: &[Vec<f64>]| -> Vec<Vec<f64>> {
        let refs: Vec<&[f64]> = rs.iter().map(|r| r.as_slice()).collect();
        let mut zs = grid.precondition_all(cubes, &refs);
        for z in zs.iter_mut() {
            for (z, f) in z.iter_mut().zip(&free) {
                if !f {
                    *z = 0.0;
                }
            }
            deflate(z);
        }
        zs
    };
    // The same, of M v for each of `vs`.
    let smooth = |grid: &Multigrid, vs: Vec<Vec<f64>>| -> Vec<Vec<f64>> {
        let weighted: Vec<Vec<f64>> = vs.iter().map(|v| v.iter().zip(mass).map(|(v, m)| v * m).collect()).collect();
        precondition(grid, &weighted)
    };

    // A start: random, smoothed by the V-cycle twice, made orthonormal after each, and topped
    // up with more of the random where the smoothing has all but folded some together. Where
    // parts are slender and their stiffnesses far apart, one V-cycle is near enough K⁻¹ M that
    // two turn a block of random guesses into a few directions, and the rest would be lost.
    let mut seed = 0x2545_f491_4f6c_dd1du64;
    let mut random = |count: usize| -> Vec<Vec<f64>> {
        (0..count)
            .map(|_| {
                (0..size)
                    .map(|i| {
                        seed ^= seed << 13;
                        seed ^= seed >> 7;
                        seed ^= seed << 17;
                        if free[i] { (seed >> 11) as f64 / (1u64 << 53) as f64 - 0.5 } else { 0.0 }
                    })
                    .collect()
            })
            .collect()
    };
    let mut x = random(block);
    for pass in 0..2 {
        x = orthonormal(smooth(grid, x), None, mass).0;
        for _ in 0..3 {
            if x.len() >= block {
                break;
            }
            let more = random(block - x.len());
            x.extend(if pass == 0 { smooth(grid, more) } else { more });
            x = orthonormal(x, None, mass).0;
        }
    }
    if x.is_empty() {
        return empty;
    }
    let mut kx: Vec<Vec<f64>> = x.iter().map(|v| stiffness(grid, v)).collect();
    let mut values = Vec::new();
    let mut p: Vec<Vec<f64>> = Vec::new();
    let mut kp: Vec<Vec<f64>> = Vec::new();
    let mut iterations = 0;
    let mut worst;
    // The largest residual of each step, for how fast it falls.
    let mut fallen: Vec<f64> = Vec::new();
    let mut furthest = 0.0f64;
    let mut residuals = vec![f64::INFINITY; x.len()];

    loop {
        // Rayleigh–Ritz over [X W P], each part orthonormal and X apart from the rest.
        let (w, kw) = if iterations == 0 {
            (Vec::new(), Vec::new())
        } else {
            let active: Vec<usize> = (0..x.len()).filter(|&j| residuals[j] > tolerance).collect();
            let r: Vec<Vec<f64>> = active
                .iter()
                .map(|&j| kx[j].iter().zip(&x[j]).zip(mass).map(|((k, x), m)| k - values[j] * m * x).collect())
                .collect();
            let mut w = precondition(grid, &r);
            for _ in 0..2 {
                let c = gram(&x, &w, Some(mass));
                let refs: Vec<&[f64]> = x.iter().map(|v| v.as_slice()).collect();
                let along = mix(&refs, &c, w.len());
                for (w, a) in w.iter_mut().zip(along) {
                    for (w, a) in w.iter_mut().zip(a) {
                        *w -= a;
                    }
                }
            }
            let w = orthonormal(w, None, mass).0;
            let kw: Vec<Vec<f64>> = w.iter().map(|v| stiffness(grid, v)).collect();
            if !p.is_empty() {
                for (basis, kbasis) in [(&x, &kx), (&w, &kw)] {
                    if basis.is_empty() {
                        continue;
                    }
                    let c = gram(basis, &p, Some(mass));
                    let refs: Vec<&[f64]> = basis.iter().map(|v| v.as_slice()).collect();
                    let krefs: Vec<&[f64]> = kbasis.iter().map(|v| v.as_slice()).collect();
                    let along = mix(&refs, &c, p.len());
                    let kalong = mix(&krefs, &c, p.len());
                    for ((p, kp), (a, ka)) in p.iter_mut().zip(kp.iter_mut()).zip(along.into_iter().zip(kalong)) {
                        for (p, a) in p.iter_mut().zip(a) {
                            *p -= a;
                        }
                        for (kp, ka) in kp.iter_mut().zip(ka) {
                            *kp -= ka;
                        }
                    }
                }
                let (np, nkp) = orthonormal(std::mem::take(&mut p), Some(std::mem::take(&mut kp)), mass);
                p = np;
                kp = nkp.unwrap_or_default();
            }
            (w, kw)
        };
        let s: Vec<&[f64]> = x.iter().chain(&w).chain(&p).map(|v| v.as_slice()).collect();
        let ks: Vec<&[f64]> = kx.iter().chain(&kw).chain(&kp).map(|v| v.as_slice()).collect();
        let k = s.len();
        let mut a = gram(&s, &ks, None);
        let b = gram(&s, &s, Some(mass));
        for i in 0..k {
            for j in 0..i {
                let mean = 0.5 * (a[i * k + j] + a[j * k + i]);
                a[i * k + j] = mean;
                a[j * k + i] = mean;
            }
        }
        // B^{-1/2}, over the directions S spans well.
        let (db, ub) = symmetric(&b, k);
        let top = db.last().cloned().unwrap_or(0.0);
        let keep: Vec<usize> = (0..k).filter(|&i| db[i] > 1e-12 * top).collect();
        let kept = keep.len();
        let mut half = vec![0.0; k * kept];
        for (c, &e) in keep.iter().enumerate() {
            let scale = 1.0 / db[e].sqrt();
            for i in 0..k {
                half[i * kept + c] = ub[i * k + e] * scale;
            }
        }
        // H = halfᵀ A half.
        let mut ah = vec![0.0; k * kept];
        for i in 0..k {
            for c in 0..kept {
                ah[i * kept + c] = (0..k).map(|j| a[i * k + j] * half[j * kept + c]).sum();
            }
        }
        let mut h = vec![0.0; kept * kept];
        for r in 0..kept {
            for c in 0..kept {
                h[r * kept + c] = (0..k).map(|i| half[i * kept + r] * ah[i * kept + c]).sum();
            }
        }
        for r in 0..kept {
            for c in 0..r {
                let mean = 0.5 * (h[r * kept + c] + h[c * kept + r]);
                h[r * kept + c] = mean;
                h[c * kept + r] = mean;
            }
        }
        let (theta, zh) = symmetric(&h, kept);
        let cols = block.min(kept);
        // The coefficients over S: half × the first columns of zh.
        let mut coefficients = vec![0.0; k * cols];
        for i in 0..k {
            for c in 0..cols {
                coefficients[i * cols + c] = (0..kept).map(|e| half[i * kept + e] * zh[e * kept + c]).sum();
            }
        }
        let xs = x.len();
        let new_x = mix(&s, &coefficients, cols);
        let new_kx = mix(&ks, &coefficients, cols);
        let (new_p, new_kp) = if k > xs {
            let lower = &coefficients[xs * cols..];
            (mix(&s[xs..], lower, cols), mix(&ks[xs..], lower, cols))
        } else {
            (Vec::new(), Vec::new())
        };
        drop((s, ks));
        p = new_p;
        kp = new_kp;
        x = new_x;
        kx = new_kx;
        values = theta[..cols].to_vec();

        // How far each is from a mode.
        residuals = (0..x.len())
            .map(|j| {
                let mut r2 = 0.0;
                let mut k2 = 0.0;
                for t in 0..size {
                    let mx = mass[t] * x[j][t];
                    let r = kx[j][t] - values[j] * mx;
                    r2 += r * r;
                    k2 += kx[j][t] * kx[j][t] + (values[j] * mx).powi(2);
                }
                // A rigid motion has no K x to measure against: the largest λ stands in.
                let floor: f64 = (0..size).map(|t| (mass[t] * x[j][t]).powi(2)).sum::<f64>() * (1e-10 * scale).powi(2);
                (r2 / (k2 + floor).max(1e-300)).sqrt()
            })
            .collect();
        worst = residuals.iter().take(want).cloned().fold(0.0, f64::max);
        iterations += 1;
        fallen.push(worst.max(1e-300).ln());
        // How far it has got: the steps taken, over those and the steps left at the rate the
        // residual has fallen over the last few, to the tolerance. The residual sits near one
        // for a while before it falls, ten steps or so of the thirty it usually takes; while it
        // does, as many steps are taken to be left as make thirty, or as have been taken if
        // more. It stays where it has been where that is further.
        let back = fallen.len().saturating_sub(6);
        let rate = (fallen[back] - fallen[fallen.len() - 1]) / (fallen.len() - 1 - back).max(1) as f64;
        let room = limit.saturating_sub(iterations) as f64;
        let steps = iterations as f64;
        let left = if worst <= tolerance {
            0.0
        } else if rate > 0.05 {
            ((worst / tolerance).ln() / rate).min(room)
        } else {
            (30.0 - steps).max(steps).min(room)
        };
        furthest = furthest.max(steps / (steps + left));
        told(furthest);
        // Stalled: within a hundred times the tolerance, where the frequencies are already good
        // to about its square, and not halved over the last forty steps. Where the parts'
        // stiffnesses are far apart it can settle there, short of the tolerance, and would be
        // worked at to the limit for nothing: the modes are as good as they will get, and the
        // study says they had not settled. Further off it is not stalled but slow, and goes on.
        let stalled = worst < 100.0 * tolerance
            && fallen.len() > STALL
            && fallen[fallen.len() - 1 - STALL] - fallen[fallen.len() - 1] < std::f64::consts::LN_2;
        if worst <= tolerance || iterations >= limit || x.len() < want || stalled {
            break;
        }
    }
    told(1.0);
    let count = want.min(x.len());
    // Each the way its largest movement is positive, so that the same parts give the same
    // modes the same way round.
    let mut vectors: Vec<Vec<f64>> = x.into_iter().take(count).collect();
    for v in vectors.iter_mut() {
        let largest = v.iter().cloned().fold(0.0f64, |m, x| if x.abs() > m.abs() { x } else { m });
        if largest < 0.0 {
            v.iter_mut().for_each(|x| *x = -*x);
        }
    }
    Eigen { values: values.into_iter().take(count).collect(), vectors, iterations, residual: worst, converged: worst <= tolerance }
}
