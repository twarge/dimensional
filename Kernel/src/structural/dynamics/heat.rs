// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Thermoelastic damping: what a mode loses to the heat that flows, as it rings, from what it
//! squeezes, which warms, to what it stretches, which cools.
//!
//! Strained with no time for heat to move, a cell's corner warms by θ = −α T₀ tr σ / ρc. Heat
//! then flows as
//!
//!   ρc ∂θ/∂t = ∇·(k∇θ) + ρc ∂θ_ad/∂t,
//!
//! which at the mode's own frequency ω, on the cells' nodes with trilinear elements, is
//!
//!   (K + iωC) θ = iω C θ_ad
//!
//! with K the elements' conductance and C their heat capacity, consistent rather than lumped
//! so that heat with no time to move warms each point as θ_ad says. Each cycle turns
//! (π/ω) ∫ k|∇θ|²/T₀ into heat (the entropy it makes, times T₀), and the loss factor is that
//! over 2π times the mode's strain energy. This holds however fast heat moves against the
//! mode: slowly, θ is nearly even and little flows; quickly, θ is θ_ad and little has time to;
//! most is lost between, where Zener's relaxation peaks. Heat stays in the parts: none leaves
//! through what holds them or into the air. Parts that touch pass it across.

use super::super::{Ask, Cube, Elements, Level, gradients};

/// The parts' temperature as they ring unless the study says, K.
pub const ROOM: f64 = 293.15;

/// The heat problem of the parts' cells, the same for every mode.
pub struct Heat {
    /// Each element that carries heat: its cell, its corners, its conductance k·h and capacity
    /// ρc·h³, each times how full it is, and −αT₀/ρc, by which its stress warms it.
    elements: Vec<(usize, [usize; 8], f64, f64, f64)>,
    /// A unit cube's conductance and its capacity, 8 × 8, by corner.
    conductance: [[f64; 8]; 8],
    capacity: [[f64; 8]; 8],
    /// The nodes' own conductance and capacity, for the preconditioner.
    diagonal: Vec<(f64, f64)>,
    /// How warm the parts are, K.
    temperature: f64,
}

impl Heat {
    /// The heat problem of parts at `temperature`, K, or nothing when no part's material says
    /// how it carries, holds and grows with heat.
    pub fn new(cells: &Elements, base: &Ask, level: &Level, temperature: f64) -> Option<Heat> {
        let h = base.spacing * 1e-3;
        // ∫∇Nᵢ·∇Nⱼ and ∫NᵢNⱼ over a unit cube, by 2 × 2 × 2 Gauss points: exact for trilinear Nᵢ.
        let mut conductance = [[0.0; 8]; 8];
        let mut capacity = [[0.0; 8]; 8];
        let g = 1.0 / 3f64.sqrt();
        for point in 0..8 {
            let p = [if point & 1 == 0 { -g } else { g }, if point & 2 == 0 { -g } else { g }, if point & 4 == 0 { -g } else { g }];
            let (slopes, _) = gradients(p);
            let shape: [f64; 8] = std::array::from_fn(|j| {
                (0..3).map(|a| 0.5 * (1.0 + if j >> a & 1 == 1 { p[a] } else { -p[a] })).product()
            });
            for i in 0..8 {
                for j in 0..8 {
                    conductance[i][j] += 0.125 * (0..3).map(|a| slopes[i][a] * slopes[j][a]).sum::<f64>();
                    capacity[i][j] += 0.125 * shape[i] * shape[j];
                }
            }
        }
        let mut elements = Vec::new();
        let mut diagonal = vec![(0.0, 0.0); level.node_count()];
        for cell in 0..cells.body.len() {
            let body = cells.body[cell] as usize;
            if body == 0 {
                continue;
            }
            let m = &base.materials[body - 1];
            if m.conductivity <= 0.0 || m.heat <= 0.0 || m.density <= 0.0 {
                continue;
            }
            let share = cells.share[cell];
            let (k, c) = (m.conductivity * h * share, m.density * m.heat * h * h * h * share);
            let corners = level.corners(cell);
            for (i, &node) in corners.iter().enumerate() {
                diagonal[node].0 += k * conductance[i][i];
                diagonal[node].1 += c * capacity[i][i];
            }
            elements.push((cell, corners, k, c, -m.expansion * temperature / (m.density * m.heat)));
        }
        let warms = cells.body.iter().any(|&b| {
            let m = b.checked_sub(1).map(|b| &base.materials[b as usize]);
            m.is_some_and(|m| m.expansion != 0.0 && m.conductivity > 0.0 && m.heat > 0.0)
        });
        (warms && temperature > 0.0).then_some(Heat { elements, conductance, capacity, diagonal, temperature })
    }

    /// The loss factor of the mode of shape `u`, meters at each node along x, y and z, ringing at
    /// `omega`, rad/s: what heat flowing turns into heat each cycle over 2π times its strain
    /// energy.
    pub fn loss(&self, cells: &Elements, base: &Ask, cubes: &[Cube], level: &Level, u: &[f64], omega: f64) -> f64 {
        if omega <= 0.0 {
            return 0.0;
        }
        let h = base.spacing * 1e-3;
        // The strain energy, and what the heat equation is driven by: iω C θ_ad, all imaginary.
        let mut energy = 0.0;
        for cell in 0..cells.body.len() {
            let body = cells.body[cell] as usize;
            if body == 0 {
                continue;
            }
            let k = &cubes[body - 1].k;
            let ue = corner_values(level.corners(cell), u);
            let mut twice = 0.0;
            for i in 0..24 {
                twice += ue[i] * (0..24).map(|j| k[i * 24 + j] * ue[j]).sum::<f64>();
            }
            energy += 0.5 * cells.stiffness[cell] * h * twice;
        }
        if energy <= 0.0 {
            return 0.0;
        }
        let n = self.diagonal.len();
        let mut drive = vec![0.0; n];
        for &(cell, corners, _, c, warmth) in &self.elements {
            let body = cells.body[cell] as usize;
            let m = &base.materials[body - 1];
            let cube = &cubes[body - 1];
            let ue = corner_values(corners, u);
            // θ_ad at each corner from its trace of stress, which the cube's incompatible modes
            // make right across a bending element.
            let warm: [f64; 8] = std::array::from_fn(|corner| {
                let s = &cube.stress[corner];
                let trace: f64 = (0..3).map(|r| (0..24).map(|j| s[r * 24 + j] * ue[j]).sum::<f64>()).sum();
                warmth * m.e / h * trace
            });
            for i in 0..8 {
                drive[corners[i]] += omega * c * (0..8).map(|j| self.capacity[i][j] * warm[j]).sum::<f64>();
            }
        }
        let (re, im) = self.solve(&drive, omega);
        // ∫ k|∇θ|² over the elements: its real and imaginary parts' alike.
        let mut flowed = 0.0;
        for &(_, corners, k, _, _) in &self.elements {
            for part in [&re, &im] {
                let t: [f64; 8] = std::array::from_fn(|i| part[corners[i]]);
                for i in 0..8 {
                    flowed += k * t[i] * (0..8).map(|j| self.conductance[i][j] * t[j]).sum::<f64>();
                }
            }
        }
        flowed / (self.temperature * 2.0 * omega * energy)
    }

    /// θ from (K + iωC) θ = i·`drive`, by conjugate orthogonal conjugate gradients (van der Vorst
    /// and Melissen): CG for a complex symmetric matrix, its products unconjugated, with each
    /// node's own entry as the preconditioner.
    fn solve(&self, drive: &[f64], omega: f64) -> (Vec<f64>, Vec<f64>) {
        let n = drive.len();
        let product = |xr: &[f64], xi: &[f64], yr: &mut [f64], yi: &mut [f64]| {
            yr.iter_mut().for_each(|v| *v = 0.0);
            yi.iter_mut().for_each(|v| *v = 0.0);
            for &(_, corners, k, c, _) in &self.elements {
                let (tr, ti): ([f64; 8], [f64; 8]) = (std::array::from_fn(|i| xr[corners[i]]), std::array::from_fn(|i| xi[corners[i]]));
                for i in 0..8 {
                    let (mut kr, mut ki, mut cr, mut ci) = (0.0, 0.0, 0.0, 0.0);
                    for j in 0..8 {
                        kr += self.conductance[i][j] * tr[j];
                        ki += self.conductance[i][j] * ti[j];
                        cr += self.capacity[i][j] * tr[j];
                        ci += self.capacity[i][j] * ti[j];
                    }
                    yr[corners[i]] += k * kr - omega * c * ci;
                    yi[corners[i]] += k * ki + omega * c * cr;
                }
            }
        };
        // z = r / (K_nn + iωC_nn).
        let precondition = |rr: &[f64], ri: &[f64], zr: &mut [f64], zi: &mut [f64]| {
            for v in 0..n {
                let (a, b) = (self.diagonal[v].0, omega * self.diagonal[v].1);
                let d = a * a + b * b;
                if d > 0.0 {
                    zr[v] = (rr[v] * a + ri[v] * b) / d;
                    zi[v] = (ri[v] * a - rr[v] * b) / d;
                } else {
                    zr[v] = 0.0;
                    zi[v] = 0.0;
                }
            }
        };
        let unconjugated = |ar: &[f64], ai: &[f64], br: &[f64], bi: &[f64]| -> (f64, f64) {
            let mut s = (0.0, 0.0);
            for v in 0..n {
                s.0 += ar[v] * br[v] - ai[v] * bi[v];
                s.1 += ar[v] * bi[v] + ai[v] * br[v];
            }
            s
        };
        let divide = |a: (f64, f64), b: (f64, f64)| {
            let d = b.0 * b.0 + b.1 * b.1;
            ((a.0 * b.0 + a.1 * b.1) / d, (a.1 * b.0 - a.0 * b.1) / d)
        };
        let (mut xr, mut xi) = (vec![0.0; n], vec![0.0; n]);
        let (mut rr, mut ri) = (vec![0.0; n], drive.to_vec());
        let (mut zr, mut zi) = (vec![0.0; n], vec![0.0; n]);
        let (mut qr, mut qi) = (vec![0.0; n], vec![0.0; n]);
        precondition(&rr, &ri, &mut zr, &mut zi);
        let (mut pr, mut pi) = (zr.clone(), zi.clone());
        let mut rho = unconjugated(&rr, &ri, &zr, &zi);
        let size = drive.iter().map(|d| d * d).sum::<f64>().sqrt();
        if size == 0.0 {
            return (xr, xi);
        }
        for _ in 0..10_000 {
            product(&pr, &pi, &mut qr, &mut qi);
            let pq = unconjugated(&pr, &pi, &qr, &qi);
            if pq.0 == 0.0 && pq.1 == 0.0 {
                break;
            }
            let alpha = divide(rho, pq);
            for v in 0..n {
                xr[v] += alpha.0 * pr[v] - alpha.1 * pi[v];
                xi[v] += alpha.0 * pi[v] + alpha.1 * pr[v];
                rr[v] -= alpha.0 * qr[v] - alpha.1 * qi[v];
                ri[v] -= alpha.0 * qi[v] + alpha.1 * qr[v];
            }
            let left = rr.iter().zip(&ri).map(|(a, b)| a * a + b * b).sum::<f64>().sqrt();
            if left <= 1e-10 * size {
                break;
            }
            precondition(&rr, &ri, &mut zr, &mut zi);
            let next = unconjugated(&rr, &ri, &zr, &zi);
            let beta = divide(next, rho);
            rho = next;
            for v in 0..n {
                let (a, b) = (pr[v], pi[v]);
                pr[v] = zr[v] + beta.0 * a - beta.1 * b;
                pi[v] = zi[v] + beta.0 * b + beta.1 * a;
            }
        }
        (xr, xi)
    }
}

/// The 24 values of `u` at a cell's corners, by corner then x, y, z.
fn corner_values(corners: [usize; 8], u: &[f64]) -> [f64; 24] {
    let mut ue = [0.0; 24];
    for (c, &node) in corners.iter().enumerate() {
        ue[3 * c..3 * c + 3].copy_from_slice(&u[3 * node..3 * node + 3]);
    }
    ue
}
