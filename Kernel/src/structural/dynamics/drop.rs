// SPDX-License-Identifier: Apache-2.0

//! A fall onto a hard floor, stepped in time explicitly.
//!
//! The parts reach the floor at a speed, every node going that way at it, and are followed from
//! then by central differences: each node's acceleration from what its elements push it with,
//! over its mass lumped there, then its velocity half a step on, then where it is. Nothing is
//! solved, so a step costs one pass over the elements; it must be short enough for the fastest
//! wave to cross no more than an element in it, which Irons's bound gives from each element's
//! own largest frequency.
//!
//! An element pushes back on its corners as the static study's brick does, but turned with it:
//! the deformation's rotation at its middle (the polar part of the deformation gradient) is
//! taken out before its stiffness is applied and put back after, so that a part that turns as it
//! lands is not strained by turning. Each element's stiffness acts on where its corners are plus
//! a little of how fast they go, which damps the fastest ringing a grid of cubes makes and
//! leaves what the parts do alone.
//!
//! The floor is a plane square to the way the parts fall, through the first point of them to
//! reach it. A node that would pass it is put back on it and loses its speed into it: what it
//! loses, over a step, is what the floor pushes with.

use super::{DynamicAsk, DynamicReport, Frame, G, PER_NODE, Worst, eigen::symmetric, node_bodies, unit, used_nodes};
use crate::structural::{Elements, Report, Setup, node_position, von_mises};

/// One element: its corners among the used nodes, its material's cube, its stiffness scale
/// (E × share × h), and the modulus its stresses are read with (its solid's own, as the static
/// study reads them).
struct Brick {
    corners: [u32; 8],
    material: u16,
    scale: f64,
    modulus: f64,
}

/// The rotation in the polar decomposition of F, by Newton's iteration (F + F⁻ᵀ)/2.
fn rotation(f: [f64; 9]) -> [f64; 9] {
    let mut x = f;
    for _ in 0..20 {
        let m = &x;
        let det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
        if !(det > 1e-12) {
            return [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        }
        let i = 1.0 / det;
        // The inverse's transpose: the cofactors over the determinant.
        let it = [
            (m[4] * m[8] - m[5] * m[7]) * i,
            (m[5] * m[6] - m[3] * m[8]) * i,
            (m[3] * m[7] - m[4] * m[6]) * i,
            (m[2] * m[7] - m[1] * m[8]) * i,
            (m[0] * m[8] - m[2] * m[6]) * i,
            (m[1] * m[6] - m[0] * m[7]) * i,
            (m[1] * m[5] - m[2] * m[4]) * i,
            (m[2] * m[3] - m[0] * m[5]) * i,
            (m[0] * m[4] - m[1] * m[3]) * i,
        ];
        let next: [f64; 9] = std::array::from_fn(|k| 0.5 * (x[k] + it[k]));
        let change: f64 = (0..9).map(|k| (next[k] - x[k]).abs()).sum();
        x = next;
        if change < 1e-13 {
            break;
        }
    }
    x
}

/// What an element does with its corners displaced by `w` (m): the rotation, and the
/// displacements with it taken out.
fn turned(w: &[[f64; 3]; 8], h: f64) -> ([f64; 9], [f64; 24]) {
    let mut f = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
    for (c, w) in w.iter().enumerate() {
        let s = [((c & 1) as f64) * 2.0 - 1.0, ((c >> 1 & 1) as f64) * 2.0 - 1.0, ((c >> 2 & 1) as f64) * 2.0 - 1.0];
        for i in 0..3 {
            for j in 0..3 {
                f[i * 3 + j] += w[i] * s[j] * 0.25 / h;
            }
        }
    }
    let r = rotation(f);
    let mut local = [0.0; 24];
    for (c, w) in w.iter().enumerate() {
        let p = [(c & 1) as f64 * h, (c >> 1 & 1) as f64 * h, (c >> 2 & 1) as f64 * h];
        let x = [p[0] + w[0], p[1] + w[1], p[2] + w[2]];
        for i in 0..3 {
            // Rᵀ x − p.
            local[3 * c + i] = r[i] * x[0] + r[3 + i] * x[1] + r[6 + i] * x[2] - p[i];
        }
    }
    (r, local)
}

pub(super) fn fall(
    cells: &Elements, ask: &DynamicAsk, counts: &mut Report, report: &mut DynamicReport, told: &dyn Fn(f64),
) -> Result<Vec<f32>, String> {
    let base = &ask.base;
    let fall = ask.fall.ok_or("a drop needs how fast the parts land and the way they fall")?;
    if !(fall.speed >= 0.0) || !fall.speed.is_finite() {
        return Err("a drop needs a height".into());
    }
    let down = unit(fall.down, "a drop")?;
    let Setup { cubes, fine } = Setup::new(cells, base, counts, false)?;
    for body in counts.bodies.iter_mut() {
        body.held = body.elements > 0;
    }
    if fine.fine.is_empty() {
        return Err("there is nothing to study".into());
    }
    let h = base.spacing * 1e-3;
    let used = used_nodes(cells, base);
    let count = used.len();
    report.used = count;
    let mut place = vec![u32::MAX; fine.node_count()];
    for (i, &node) in used.iter().enumerate() {
        place[node] = i as u32;
    }

    // The elements, each node's mass, and which elements' corners each node is.
    let mut bricks = Vec::with_capacity(fine.fine.len());
    let mut mass = vec![0.0; count];
    let mut fastest = 0.0f64;
    let largest: Vec<f64> = cubes.iter().map(|cube| symmetric(&cube.k, 24).0.last().cloned().unwrap_or(0.0)).collect();
    for cell in 0..cells.body.len() {
        let element = fine.elements[cell];
        if element == 0 {
            continue;
        }
        let e = element as usize - 1;
        let (material, scale) = fine.fine[e];
        let corners = fine.corners(cell).map(|node| place[node]);
        for &c in &corners {
            mass[c as usize] += fine.mass[e];
        }
        if fine.mass[e] > 0.0 {
            fastest = fastest.max(scale * largest[material as usize] / fine.mass[e]);
        }
        let label = cells.body[cell] as usize - 1;
        bricks.push(Brick { corners, material, scale, modulus: base.materials[label].e });
    }
    let mut touching: Vec<Vec<(u32, u8)>> = vec![Vec::new(); count];
    for (e, brick) in bricks.iter().enumerate() {
        for (c, &node) in brick.corners.iter().enumerate() {
            touching[node as usize].push((e as u32, c as u8));
        }
    }
    let weights: Vec<f64> = {
        let mut w = vec![0.0; count];
        for (brick, cell) in bricks.iter().zip((0..cells.body.len()).filter(|&c| cells.body[c] != 0)) {
            for &c in &brick.corners {
                w[c as usize] += cells.share[cell];
            }
        }
        w
    };
    let shares: Vec<f64> = (0..cells.body.len()).filter(|&c| cells.body[c] != 0).map(|c| cells.share[c]).collect();
    let total: f64 = mass.iter().sum();
    let rest: Vec<[f64; 3]> = used.iter().map(|&node| node_position(base, node).map(|x| x * 1e-3)).collect();

    // The step: under what the stiffest element's own frequency allows, with the damping.
    let omega = fastest.sqrt();
    if !(omega > 0.0) {
        return Err("the parts have no stiffness or no mass".into());
    }
    let beta = 0.1 / omega;
    let zeta = 0.5 * beta * omega;
    let dt = 0.9 * 2.0 / omega * ((1.0 + zeta * zeta).sqrt() - zeta);
    let floor = rest.iter().map(|p| p[0] * down[0] + p[1] * down[1] + p[2] * down[2]).fold(f64::NEG_INFINITY, f64::max);
    let cap = if fall.duration > 0.0 { fall.duration } else { 0.005 };
    let limit = ((cap / dt).ceil() as usize).min(400_000);
    report.speed = fall.speed;
    report.step = dt;

    // u and v for each node, and the impulse the floor gave it in the last step.
    const PER: usize = 7;
    let mut state = vec![0.0; PER * count];
    for j in 0..count {
        for d in 0..3 {
            state[PER * j + 3 + d] = fall.speed * down[d];
        }
    }
    let mut pushed = vec![0.0; 24 * bricks.len()];
    let gravity = [G * down[0], G * down[1], G * down[2]];

    // Each element's push on its corners, turned back into place.
    let forces = |state: &[f64], out: &mut [f64]| {
        crate::structural::split(out, 24 * 64, |start, chunk| {
            for (offset, f) in chunk.chunks_mut(24).enumerate() {
                let brick = &bricks[start / 24 + offset];
                let mut w = [[0.0; 3]; 8];
                for (c, &node) in brick.corners.iter().enumerate() {
                    let at = PER * node as usize;
                    for d in 0..3 {
                        w[c][d] = state[at + d] + beta * state[at + 3 + d];
                    }
                }
                let (r, local) = turned(&w, h);
                let k = &cubes[brick.material as usize].k;
                for c in 0..8 {
                    let mut l = [0.0; 3];
                    for (i, l) in l.iter_mut().enumerate() {
                        let row = &k[(3 * c + i) * 24..(3 * c + i) * 24 + 24];
                        *l = brick.scale * row.iter().zip(&local).map(|(a, b)| a * b).sum::<f64>();
                    }
                    for i in 0..3 {
                        f[3 * c + i] = r[i * 3] * l[0] + r[i * 3 + 1] * l[1] + r[i * 3 + 2] * l[2];
                    }
                }
            }
        });
    };

    // The stresses at each node now, Pa, share by share: in the elements' own frames (for von
    // Mises, which is the same however it is turned) or turned into the model's (`whole`).
    let nodal = |state: &[f64], whole: bool| -> Vec<f64> {
        let mut corners = vec![0.0; 48 * bricks.len()];
        crate::structural::split(&mut corners, 48 * 64, |start, chunk| {
            for (offset, out) in chunk.chunks_mut(48).enumerate() {
                let e = start / 48 + offset;
                let brick = &bricks[e];
                let mut w = [[0.0; 3]; 8];
                for (c, &node) in brick.corners.iter().enumerate() {
                    w[c].copy_from_slice(&state[PER * node as usize..PER * node as usize + 3]);
                }
                let (r, local) = turned(&w, h);
                let cube = &cubes[brick.material as usize];
                for c in 0..8 {
                    let s = &cube.stress[c];
                    let mut sigma = [0.0; 6];
                    for (row, sigma) in sigma.iter_mut().enumerate() {
                        *sigma = brick.modulus / h * s[row * 24..row * 24 + 24].iter().zip(&local).map(|(a, b)| a * b).sum::<f64>();
                    }
                    if whole {
                        // R σ Rᵀ, σ as xx yy zz yz xz xy.
                        let m = [sigma[0], sigma[5], sigma[4], sigma[5], sigma[1], sigma[3], sigma[4], sigma[3], sigma[2]];
                        let mut rm = [0.0; 9];
                        for i in 0..3 {
                            for j in 0..3 {
                                rm[i * 3 + j] = (0..3).map(|k| r[i * 3 + k] * m[k * 3 + j]).sum();
                            }
                        }
                        let mut turned = [0.0; 9];
                        for i in 0..3 {
                            for j in 0..3 {
                                turned[i * 3 + j] = (0..3).map(|k| rm[i * 3 + k] * r[j * 3 + k]).sum();
                            }
                        }
                        sigma = [turned[0], turned[4], turned[8], turned[5], turned[2], turned[1]];
                    }
                    out[6 * c..6 * c + 6].copy_from_slice(&sigma);
                }
            }
        });
        let mut sums = vec![0.0; 6 * count];
        let corners = &corners;
        crate::structural::split(&mut sums, 6 * 256, |start, chunk| {
            for (offset, out) in chunk.chunks_mut(6).enumerate() {
                let j = start / 6 + offset;
                if !(weights[j] > 0.0) {
                    continue;
                }
                for &(e, c) in &touching[j] {
                    let share = shares[e as usize];
                    let at = 48 * e as usize + 6 * c as usize;
                    for k in 0..6 {
                        out[k] += share * corners[at + k];
                    }
                }
                for x in out.iter_mut() {
                    *x /= weights[j];
                }
            }
        });
        sums
    };
    // The parts' own movement as a whole, mass by mass: what is drawn is what they do apart
    // from it.
    let mean = |state: &[f64], at: usize| -> [f64; 3] {
        let mut m = [0.0; 3];
        for j in 0..count {
            for d in 0..3 {
                m[d] += mass[j] * state[PER * j + at + d];
            }
        }
        m.map(|x| x / total)
    };

    let mut worst = vec![0f32; 2 * count];
    let mut frames: Vec<(f64, Vec<f32>)> = Vec::new();
    let mut every = 8usize;
    let wanted_frames = fall.frames.clamp(4, 200);
    let mut peak: (f64, f64, Vec<f64>) = (0.0, 0.0, state.clone());
    let mut force = Vec::new();
    let mut first: Option<f64> = None;
    let mut last = 0.0;
    let mut steps = 0;
    let mut t = 0.0;
    let mut peak_force = 0.0f64;
    let keep = |state: &[f64], frames: &mut Vec<(f64, Vec<f32>)>, t: f64| {
        let m = mean(state, 0);
        let mut u = Vec::with_capacity(3 * count);
        for j in 0..count {
            for d in 0..3 {
                u.push((state[PER * j + d] - m[d]) as f32);
            }
        }
        frames.push((t, u));
    };
    keep(&state, &mut frames, 0.0);
    while steps < limit {
        forces(&state, &mut pushed);
        let pushed = &pushed;
        crate::structural::split(&mut state, PER * 256, |start, chunk| {
            for (offset, s) in chunk.chunks_mut(PER).enumerate() {
                let j = start / PER + offset;
                let mut f = [0.0; 3];
                for &(e, c) in &touching[j] {
                    let at = 24 * e as usize + 3 * c as usize;
                    for d in 0..3 {
                        f[d] += pushed[at + d];
                    }
                }
                let m = mass[j];
                for d in 0..3 {
                    s[3 + d] += dt * (gravity[d] - f[d] / m);
                    s[d] += dt * s[3 + d];
                }
                s[6] = 0.0;
                let p = &rest[j];
                let depth = (p[0] + s[0]) * down[0] + (p[1] + s[1]) * down[1] + (p[2] + s[2]) * down[2] - floor;
                if depth > 0.0 {
                    for d in 0..3 {
                        s[d] -= depth * down[d];
                    }
                    let into = s[3] * down[0] + s[4] * down[1] + s[5] * down[2];
                    if into > 0.0 {
                        for d in 0..3 {
                            s[3 + d] -= into * down[d];
                        }
                        s[6] = m * into;
                    }
                }
            }
        });
        steps += 1;
        t = steps as f64 * dt;
        let impulse: f64 = (0..count).map(|j| state[PER * j + 6]).sum();
        let push = impulse / dt;
        if impulse > 0.0 {
            first.get_or_insert(t);
            last = t;
        }
        peak_force = peak_force.max(push);
        force.push([t, push]);

        if steps % 5 == 0 {
            let sums = nodal(&state, false);
            let m = mean(&state, 0);
            let mut top = 0.0f64;
            for j in 0..count {
                let vm = von_mises(&sums[6 * j..6 * j + 6]) * 1e-6;
                top = top.max(vm);
                worst[2 * j] = worst[2 * j].max(vm as f32);
                let u = (0..3).map(|d| (state[PER * j + d] - m[d]).powi(2)).sum::<f64>().sqrt() * 1e3;
                worst[2 * j + 1] = worst[2 * j + 1].max(u as f32);
            }
            if top > peak.0 {
                peak = (top, t, state.clone());
            }
        }
        if steps % every == 0 {
            keep(&state, &mut frames, t);
            if frames.len() >= 2 * wanted_frames {
                let kept: Vec<(f64, Vec<f32>)> = frames.drain(..).enumerate().filter(|(i, _)| i % 2 == 0).map(|(_, f)| f).collect();
                frames = kept;
                every *= 2;
            }
        }
        if steps % 200 == 0 {
            told(0.05 + 0.85 * (t / cap).min(1.0));
        }
        // Once the parts have left the floor and rung a while, unless told how long to go on.
        if fall.duration <= 0.0 {
            if let Some(began) = first {
                let lasted = last - began;
                if t - last > (3.0 * lasted).max(1e-3) {
                    break;
                }
            }
        }
    }
    if frames.last().is_none_or(|f| f.0 < t) {
        keep(&state, &mut frames, t);
    }
    report.steps = steps;
    report.duration = t;
    report.contact = first.map(|began| [began, last]);
    report.peak_force = peak_force;
    let v = mean(&state, 3);
    report.rebound = -(v[0] * down[0] + v[1] * down[1] + v[2] * down[2]);
    // The change in how fast they go, down as they land to up as they leave, over how long the
    // floor took to make it.
    report.deceleration = first
        .map(|began| last - began)
        .filter(|&lasted| lasted > 0.0)
        .map_or(0.0, |lasted| (fall.speed + report.rebound.max(0.0)) / lasted / G);
    // Energy as they land, and at the end, moving and strained.
    let kinetic: f64 = (0..count).map(|j| 0.5 * mass[j] * (0..3).map(|d| state[PER * j + 3 + d].powi(2)).sum::<f64>()).sum();
    let strained: f64 = bricks
        .iter()
        .map(|brick| {
            let mut w = [[0.0; 3]; 8];
            for (c, &node) in brick.corners.iter().enumerate() {
                w[c].copy_from_slice(&state[PER * node as usize..PER * node as usize + 3]);
            }
            let (_, local) = turned(&w, h);
            let k = &cubes[brick.material as usize].k;
            let mut e = 0.0;
            for i in 0..24 {
                e += local[i] * (0..24).map(|j| k[i * 24 + j] * local[j]).sum::<f64>();
            }
            0.5 * brick.scale * e
        })
        .sum();
    report.energy = [0.5 * total * fall.speed * fall.speed, kinetic, strained];
    let stride = (force.len() / 1500).max(1);
    report.force = force
        .chunks(stride)
        .map(|chunk| {
            let top = chunk.iter().cloned().fold([chunk[0][0], 0.0], |m, x| if x[1] > m[1] { x } else { m });
            [chunk[chunk.len() - 1][0], top[1]]
        })
        .collect();

    // The fields: each moment kept, and the worst, displacement and stress in the model's frame.
    let mut values = Vec::with_capacity((frames.len() + 1) * count * PER_NODE + 2 * count);
    let field = |u: &[f32], state: &[f64], values: &mut Vec<f32>| {
        let sums = nodal(state, true);
        for j in 0..count {
            for d in 0..3 {
                values.push(u[3 * j + d] * 1e3);
            }
            for k in 0..6 {
                values.push((sums[6 * j + k] * 1e-6) as f32);
            }
        }
    };
    let mut scratch = vec![0.0; PER * count];
    for (time, u) in &frames {
        for j in 0..count {
            for d in 0..3 {
                scratch[PER * j + d] = u[3 * j + d] as f64;
            }
        }
        field(u, &scratch, &mut values);
        report.frames.push(Frame { time: *time, coordinates: Vec::new(), accelerations: Vec::new(), base: 0.0 });
    }
    {
        let m = mean(&peak.2, 0);
        let u: Vec<f32> = (0..count).flat_map(|j| (0..3).map(move |d| (j, d))).map(|(j, d)| (peak.2[PER * j + d] - m[d]) as f32).collect();
        field(&u, &peak.2, &mut values);
    }
    for (k, frame) in report.frames.iter_mut().enumerate() {
        frame.base = force.iter().take_while(|f| f[0] <= frames[k].0).last().map_or(0.0, |f| f[1]);
    }
    report.peak = Some(Frame { time: peak.1, coordinates: Vec::new(), accelerations: Vec::new(), base: 0.0 });
    report.fields = frames.len() + 1;
    told(0.97);

    // Each part's worst.
    let bodies = node_bodies(cells, base, &used);
    let places: Vec<[f64; 3]> = used.iter().map(|&node| node_position(base, node)).collect();
    report.bodies = vec![Default::default(); base.materials.len()];
    let mut numbers = Vec::with_capacity(3 * count);
    for j in 0..count {
        numbers.extend([worst[2 * j], 0.0, worst[2 * j + 1]]);
    }
    let yields: Vec<f64> = base.materials.iter().map(|m| m.yields).collect();
    Worst { numbers, per: 3, stress: 0, acceleration: 1, displacement: 2, over: 1.0, across: false }
        .finish(&mut values, &bodies, &yields, &places, report);
    report.max_acceleration = None;
    report.max_acceleration_at = None;
    for body in report.bodies.iter_mut() {
        body.max_acceleration = None;
    }
    report.converged = true;
    Ok(values)
}
