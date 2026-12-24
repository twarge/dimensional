// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! How far parts bend and how hard they are stressed under loads: linear static elasticity,
//! ∇·σ + b = 0, on a grid of cubes.
//!
//! The space about the solids is cut into cubes and how much of each every solid fills is
//! measured by casting rays, as the thermal study does ([`Mix`]). Every cube with material in it
//! is an eight-node hexahedron, given its share of its material's stiffness (a cube a third full
//! is a third as stiff), and two solids that touch fill cubes that share nodes, which bonds them.
//!
//! Each cube is the same shape, so there is one element matrix per material. It has Wilson's
//! incompatible modes (the bubbles 1−ξ², 1−η², 1−ζ² in each displacement, condensed out), which
//! keep a plain trilinear brick from locking in bending: on a cube it bends exactly.
//!
//! The stiffness system K u = f is solved by conjugate gradients preconditioned with a geometric
//! multigrid V-cycle. The fine level is matrix free; each coarser level's cell is eight of the
//! level below, its element matrix the Galerkin product Pᵀ K P of its children with P trilinear,
//! which holds element by element on a regular grid. The coarsest is factored whole.
//!
//! Stress is found at the corners of each element, where the surface is, and averaged at each
//! node by how full each element about it is. Lengths come in millimeters and are meters inside;
//! stresses go out in MPa and displacements in millimeters.

use serde::{Deserialize, Serialize};
use springrep::topo::Brep;

use crate::thermal::Mix;

/// What a solid is made of, as far as stiffness and strength go.
#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Material {
    /// Young's modulus, Pa.
    pub e: f64,
    /// Poisson's ratio.
    pub nu: f64,
    /// kg/m³.
    #[serde(default)]
    pub density: f64,
    /// Where it yields, Pa; nothing for none known.
    #[serde(default, rename = "yield")]
    pub yields: f64,
    /// Its loss factor: what a cycle of straining it turns into heat, over 2π times the energy
    /// it springs back with. Only how parts ring and are shaken use it.
    #[serde(default)]
    pub loss: f64,
    /// How it carries heat, W/(m·K), holds it, J/(kg·K), and grows with it, per kelvin. How parts
    /// ring uses them for the heat that flows from what a mode squeezes to what it stretches;
    /// with none known, none flows.
    #[serde(default)]
    pub conductivity: f64,
    #[serde(default)]
    pub heat: f64,
    #[serde(default)]
    pub expansion: f64,
    /// Whether it breaks rather than yields, as glass, silicon and ceramics do: it is then judged
    /// by its largest principal stress against `yields`, its strength in tension, and not by
    /// von Mises.
    #[serde(default)]
    pub brittle: bool,
}

/// How two solids that touch hold each other where they do.
#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub enum Touch {
    /// Glued: nothing slides or comes apart. Two solids that touch fill cells that share nodes,
    /// which is all it takes.
    #[default]
    Bonded,
    /// Pressed together they bear on each other and slide freely, and pulled they come apart:
    /// only a pressure crosses.
    Frictionless,
    /// Pressed together they hold as if bonded, and pulled they come apart: no tension crosses.
    NoTension,
}

/// How two solids, from 1, touch: what the study says of all, said again for these.
#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Contact {
    pub a: usize,
    pub b: usize,
    pub kind: Touch,
}

/// How a face holds what it touches.
#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Hold {
    /// In all three directions.
    Fixed,
    /// Only along `axis`, square to the face, so that it slides in its own plane: a roller, or
    /// a plane of symmetry.
    Roller,
}

/// Faces held, as points sampled on them.
#[derive(Deserialize, Debug)]
pub struct Fixture {
    pub kind: Hold,
    /// For a roller: 0, 1 or 2 for x, y or z.
    #[serde(default)]
    pub axis: usize,
    /// The solid whose faces they are, from 1.
    pub body: usize,
    /// x, y, z of each point, in millimeters.
    pub points: Vec<f64>,
}

/// Forces put on faces, as points sampled on them, each with its share of the force.
#[derive(Deserialize, Debug)]
pub struct Load {
    /// The solid whose faces they are, from 1.
    pub body: usize,
    /// x, y, z of each point, in millimeters.
    pub points: Vec<f64>,
    /// x, y, z of the force at each point, in newtons.
    pub forces: Vec<f64>,
}

/// What to study: a grid about the solids, what each solid is made of, and what holds and
/// loads them.
#[derive(Deserialize)]
pub struct Ask {
    /// The grid's low corner, in millimeters.
    pub origin: [f64; 3],
    pub cells: [usize; 3],
    /// A cell's side, in millimeters.
    pub spacing: f64,
    /// One for each solid, in their order.
    pub materials: Vec<Material>,
    #[serde(default)]
    pub fixtures: Vec<Fixture>,
    #[serde(default)]
    pub loads: Vec<Load>,
    /// m/s² that every part is pulled by: gravity, or what it accelerates by, reversed.
    #[serde(default)]
    pub acceleration: [f64; 3],
    /// The residual to stop at, as a share of the load.
    #[serde(default = "tolerance")]
    pub tolerance: f64,
    #[serde(default = "iterations")]
    pub iterations: usize,
    /// How many rays across a cell, each way, measure what is in it.
    #[serde(default = "samples")]
    pub samples: usize,
    /// How the solids touch where nothing in `contacts` says otherwise.
    #[serde(default)]
    pub contact: Touch,
    #[serde(default)]
    pub contacts: Vec<Contact>,
    /// For each cell, x running fastest, how much warmer it is than where the solids are free of
    /// stress, K: each grows by its expansion times that. Nothing for no warmth at all.
    #[serde(default)]
    pub temperatures: Vec<f32>,
}

fn tolerance() -> f64 {
    1e-8
}

fn iterations() -> usize {
    2000
}

fn samples() -> usize {
    2
}

impl Ask {
    /// How many cells there are, unless that is more than can be counted.
    pub fn len(&self) -> Option<usize> {
        self.cells.iter().try_fold(1usize, |all, &n| all.checked_mul(n)).filter(|&all| all <= 1 << 26)
    }

    /// How many nodes there are: the corners of the cells.
    pub fn nodes(&self) -> Option<usize> {
        self.len()?;
        Some((self.cells[0] + 1) * (self.cells[1] + 1) * (self.cells[2] + 1))
    }
}

/// What became of one solid.
#[derive(Serialize, Default, Clone, Debug)]
pub struct Body {
    /// How many elements are counted as its own.
    pub elements: usize,
    /// The largest von Mises stress at its nodes, MPa.
    #[serde(rename = "maxStress")]
    pub max_stress: Option<f64>,
    /// The largest displacement of its nodes, mm.
    #[serde(rename = "maxDisplacement")]
    pub max_displacement: Option<f64>,
    /// The largest principal stress at its nodes, MPa: the tension a brittle solid breaks by.
    #[serde(rename = "maxPrincipal")]
    pub max_principal: Option<f64>,
    /// Its yield over its largest von Mises stress; for a brittle solid, its strength over its
    /// largest principal stress.
    #[serde(rename = "minSafety")]
    pub min_safety: Option<f64>,
    /// Its volume as the cells found it, over what it really is.
    pub followed: f64,
    /// Whether anything holds it, by itself or through what it touches.
    pub held: bool,
    /// How many cells across it is where it is thin (see [`Elements::across`]).
    pub across: f64,
}

#[derive(Serialize, Default, Debug)]
pub struct Report {
    pub bodies: Vec<Body>,
    pub iterations: usize,
    pub residual: f64,
    pub converged: bool,
    /// How many grids the multigrid used, the cells' own first.
    pub levels: usize,
    /// The solids nothing holds, from 1: nothing was solved where there are any.
    pub unheld: Vec<usize>,
    /// Newtons put on, all told, and what the fixtures push back with: the same and opposite
    /// once it has settled.
    pub applied: [f64; 3],
    pub reaction: [f64; 3],
    /// Where the largest von Mises stress is, mm, and it, MPa.
    #[serde(rename = "maxStressAt")]
    pub max_stress_at: Option<[f64; 3]>,
    #[serde(rename = "maxStress")]
    pub max_stress: Option<f64>,
    /// Where the smallest is, and it.
    #[serde(rename = "minStressAt")]
    pub min_stress_at: Option<[f64; 3]>,
    #[serde(rename = "minStress")]
    pub min_stress: Option<f64>,
    /// Where the largest displacement is, mm, and it, mm.
    #[serde(rename = "maxDisplacementAt")]
    pub max_displacement_at: Option<[f64; 3]>,
    #[serde(rename = "maxDisplacement")]
    pub max_displacement: Option<f64>,
    /// Nodes held, and points of fixtures and loads that found no element to act on.
    pub held: usize,
    pub missed: usize,
    /// Each pair of solids that touch other than bonded, and what became of where they do.
    pub contacts: Vec<Touched>,
    /// The solids that came away from what held them once their contacts opened, from 1:
    /// nothing was solved past that.
    pub separated: Vec<usize>,
    /// How many times it was solved for the contacts to settle which are open, and whether
    /// they did.
    pub rounds: usize,
    pub settled: bool,
}

/// What became of where two solids touch.
#[derive(Serialize, Default, Clone, Debug)]
pub struct Touched {
    /// The solids, from 1.
    pub a: usize,
    pub b: usize,
    /// The cells it was found in, and how many of them came apart.
    pub cells: usize,
    pub open: usize,
}

/// How many numbers each node gives: its displacement in mm, x, y and z, and its stress in MPa,
/// xx, yy, zz, yz, xz, xy.
pub const PER_NODE: usize = 9;

// MARK: The element

/// A unit cube of a material of unit Young's modulus: its stiffness, and how its stress at each
/// corner follows from the displacements of its corners.
struct Cube {
    /// 24 × 24, by corner then x, y, z; corner j is at (j & 1, j >> 1 & 1, j >> 2 & 1).
    k: Vec<f64>,
    /// For each corner, 6 × 24: σ (xx, yy, zz, yz, xz, xy) at it from the corners' displacements.
    stress: Vec<Vec<f64>>,
    /// What a unit strain alike every way (ε₀ = I, as warmth makes) pushes the corners with,
    /// ∫ Bᵀ D ε₀, and the stress it is, D ε₀: the same at every corner, since the bubbles take
    /// none of it on a cube.
    thermal: [f64; 24],
    thermal_stress: [f64; 6],
}

/// D times a strain.
fn times(d: &[[f64; 6]; 6], c: &[f64; 6]) -> [f64; 6] {
    std::array::from_fn(|i| (0..6).map(|j| d[i][j] * c[j]).sum())
}

/// The elasticity of a layer that bears only across itself, along `n`, with unit modulus:
/// σ = (n·ε·n) n ⊗ n, which in engineering shears is a aᵀ with a = (n_x², n_y², n_z², n_y n_z,
/// n_x n_z, n_x n_y).
fn across(n: [f64; 3]) -> [[f64; 6]; 6] {
    let a = [n[0] * n[0], n[1] * n[1], n[2] * n[2], n[1] * n[2], n[0] * n[2], n[0] * n[1]];
    std::array::from_fn(|i| std::array::from_fn(|j| a[i] * a[j]))
}

/// What warmth alike every way does to a cube of elasticity `d`, read at its eight points.
fn warmed(d: &[[f64; 6]; 6]) -> ([f64; 24], [f64; 6]) {
    let g = 1.0 / 3f64.sqrt();
    let sigma = times(d, &[1.0, 1.0, 1.0, 0.0, 0.0, 0.0]);
    let mut f = [0.0; 24];
    for q in 0..8 {
        let p = [if q & 1 == 1 { g } else { -g }, if q >> 1 & 1 == 1 { g } else { -g }, if q >> 2 & 1 == 1 { g } else { -g }];
        let b = strains(&gradients(p).0);
        for i in 0..24 {
            f[i] += (0..6).map(|r| b[i][r] * sigma[r]).sum::<f64>() / 8.0;
        }
    }
    (f, sigma)
}

/// The elasticity of a material of unit modulus, engineering shears.
fn elasticity(nu: f64) -> [[f64; 6]; 6] {
    let c = 1.0 / ((1.0 + nu) * (1.0 - 2.0 * nu));
    let mut d = [[0.0; 6]; 6];
    for i in 0..3 {
        for j in 0..3 {
            d[i][j] = if i == j { c * (1.0 - nu) } else { c * nu };
        }
        d[i + 3][i + 3] = 0.5 / (1.0 + nu);
    }
    d
}

/// The strain-displacement rows of `count` fields with gradients `g`, each moving x, y and z.
fn strains(g: &[[f64; 3]]) -> Vec<[f64; 6]> {
    // By column (field × 3 + direction): the six strains it makes.
    let mut columns = vec![[0.0; 6]; g.len() * 3];
    for (f, g) in g.iter().enumerate() {
        columns[3 * f][0] = g[0];
        columns[3 * f + 1][1] = g[1];
        columns[3 * f + 2][2] = g[2];
        columns[3 * f + 1][3] = g[2];
        columns[3 * f + 2][3] = g[1];
        columns[3 * f][4] = g[2];
        columns[3 * f + 2][4] = g[0];
        columns[3 * f][5] = g[1];
        columns[3 * f + 1][5] = g[0];
    }
    columns
}

/// The gradients, along x, y and z of a unit cube, of the eight corner functions and the three
/// bubbles at a point given from −1 to 1.
fn gradients(p: [f64; 3]) -> ([[f64; 3]; 8], [[f64; 3]; 3]) {
    let mut corners = [[0.0; 3]; 8];
    for (j, g) in corners.iter_mut().enumerate() {
        let s = [((j & 1) as f64) * 2.0 - 1.0, ((j >> 1 & 1) as f64) * 2.0 - 1.0, ((j >> 2 & 1) as f64) * 2.0 - 1.0];
        for a in 0..3 {
            let mut v = s[a] / 8.0;
            for b in 0..3 {
                if b != a {
                    v *= 1.0 + s[b] * p[b];
                }
            }
            // d/dx = 2 d/dξ on a cube of side 1.
            g[a] = 2.0 * v;
        }
    }
    let mut bubbles = [[0.0; 3]; 3];
    for m in 0..3 {
        bubbles[m][m] = 2.0 * (-2.0 * p[m]);
    }
    (corners, bubbles)
}

/// Solves `a` x = each column of `b` in place, `a` n × n and `b` n × m, by Gauss elimination.
fn solve_dense(mut a: Vec<f64>, n: usize, mut b: Vec<f64>, m: usize) -> Vec<f64> {
    for col in 0..n {
        let pivot = (col..n).max_by(|&i, &j| a[i * n + col].abs().total_cmp(&a[j * n + col].abs())).unwrap_or(col);
        if pivot != col {
            for k in 0..n {
                a.swap(col * n + k, pivot * n + k);
            }
            for k in 0..m {
                b.swap(col * m + k, pivot * m + k);
            }
        }
        let d = a[col * n + col];
        for row in col + 1..n {
            let f = a[row * n + col] / d;
            if f == 0.0 {
                continue;
            }
            for k in col..n {
                a[row * n + k] -= f * a[col * n + k];
            }
            for k in 0..m {
                b[row * m + k] -= f * b[col * m + k];
            }
        }
    }
    for col in (0..n).rev() {
        let d = a[col * n + col];
        for k in 0..m {
            let mut s = b[col * m + k];
            for j in col + 1..n {
                s -= a[col * n + j] * b[j * m + k];
            }
            b[col * m + k] = s / d;
        }
    }
    b
}

impl Cube {
    /// A plain brick, with no bubbles, of elasticity `d`: for a layer where two solids touch,
    /// whose elasticity has nothing to bend the bubbles by.
    fn plain(d: [[f64; 6]; 6]) -> Cube {
        let g = 1.0 / 3f64.sqrt();
        let mut k = vec![0.0; 24 * 24];
        for q in 0..8 {
            let p = [if q & 1 == 1 { g } else { -g }, if q >> 1 & 1 == 1 { g } else { -g }, if q >> 2 & 1 == 1 { g } else { -g }];
            let b = strains(&gradients(p).0);
            let db: Vec<[f64; 6]> = b.iter().map(|c| times(&d, c)).collect();
            for i in 0..24 {
                for j in 0..24 {
                    k[i * 24 + j] += (0..6).map(|r| b[i][r] * db[j][r]).sum::<f64>() / 8.0;
                }
            }
        }
        let stress = (0..8)
            .map(|c| {
                let p = [((c & 1) as f64) * 2.0 - 1.0, ((c >> 1 & 1) as f64) * 2.0 - 1.0, ((c >> 2 & 1) as f64) * 2.0 - 1.0];
                let b = strains(&gradients(p).0);
                let mut s = vec![0.0; 6 * 24];
                for col in 0..24 {
                    let sigma = times(&d, &b[col]);
                    for r in 0..6 {
                        s[r * 24 + col] = sigma[r];
                    }
                }
                s
            })
            .collect();
        let (thermal, thermal_stress) = warmed(&d);
        Cube { k, stress, thermal, thermal_stress }
    }

    fn new(nu: f64) -> Cube {
        let d = elasticity(nu);
        let g = 1.0 / 3f64.sqrt();
        let mut kuu = vec![0.0; 24 * 24];
        let mut kua = vec![0.0; 24 * 9];
        let mut kaa = vec![0.0; 9 * 9];
        // D times each column of a strain matrix.
        let times = |c: &[f64; 6]| -> [f64; 6] {
            let mut out = [0.0; 6];
            for i in 0..6 {
                out[i] = (0..6).map(|j| d[i][j] * c[j]).sum();
            }
            out
        };
        let dot = |a: &[f64; 6], b: &[f64; 6]| -> f64 { (0..6).map(|i| a[i] * b[i]).sum() };
        for q in 0..8 {
            let p = [if q & 1 == 1 { g } else { -g }, if q >> 1 & 1 == 1 { g } else { -g }, if q >> 2 & 1 == 1 { g } else { -g }];
            let (corners, bubbles) = gradients(p);
            let b = strains(&corners);
            let e = strains(&bubbles);
            let db: Vec<[f64; 6]> = b.iter().map(times).collect();
            let de: Vec<[f64; 6]> = e.iter().map(times).collect();
            // The volume of a unit cube spread over eight points.
            let w = 1.0 / 8.0;
            for i in 0..24 {
                for j in 0..24 {
                    kuu[i * 24 + j] += w * dot(&b[i], &db[j]);
                }
                for j in 0..9 {
                    kua[i * 9 + j] += w * dot(&b[i], &de[j]);
                }
            }
            for i in 0..9 {
                for j in 0..9 {
                    kaa[i * 9 + j] += w * dot(&e[i], &de[j]);
                }
            }
        }
        // The bubbles, from the corners: α = −Kaa⁻¹ Kau u.
        let mut kau = vec![0.0; 9 * 24];
        for i in 0..24 {
            for j in 0..9 {
                kau[j * 24 + i] = kua[i * 9 + j];
            }
        }
        let follow = solve_dense(kaa, 9, kau, 24);
        let mut k = kuu;
        for i in 0..24 {
            for j in 0..24 {
                k[i * 24 + j] -= (0..9).map(|m| kua[i * 9 + m] * follow[m * 24 + j]).sum::<f64>();
            }
        }
        // Symmetric, to the last bit.
        for i in 0..24 {
            for j in 0..i {
                let mean = 0.5 * (k[i * 24 + j] + k[j * 24 + i]);
                k[i * 24 + j] = mean;
                k[j * 24 + i] = mean;
            }
        }
        let stress = (0..8)
            .map(|c| {
                let p = [((c & 1) as f64) * 2.0 - 1.0, ((c >> 1 & 1) as f64) * 2.0 - 1.0, ((c >> 2 & 1) as f64) * 2.0 - 1.0];
                let (corners, bubbles) = gradients(p);
                let b = strains(&corners);
                let e = strains(&bubbles);
                // Strain from each corner displacement, with the bubbles it brings.
                let mut s = vec![0.0; 6 * 24];
                for col in 0..24 {
                    let mut strain = b[col];
                    for m in 0..9 {
                        let a = -follow[m * 24 + col];
                        for r in 0..6 {
                            strain[r] += e[m][r] * a;
                        }
                    }
                    let sigma = times(&strain);
                    for r in 0..6 {
                        s[r * 24 + col] = sigma[r];
                    }
                }
                s
            })
            .collect();
        let (thermal, thermal_stress) = warmed(&d);
        Cube { k, stress, thermal, thermal_stress }
    }
}

// MARK: Running in parallel

/// Runs `work` over stretches of `out`, each a whole number of `unit`s, on as many threads as are
/// worth it; `work` is given where its stretch starts.
fn split(out: &mut [f64], unit: usize, work: impl Fn(usize, &mut [f64]) + Sync) {
    let len = out.len();
    let threads = if len < 60_000 { 1 } else { std::thread::available_parallelism().map_or(1, |n| n.get()).min(8) };
    let per = (len / unit.max(1)).div_ceil(threads).max(1) * unit.max(1);
    if per >= len {
        work(0, out);
        return;
    }
    std::thread::scope(|scope| {
        let work = &work;
        for (index, chunk) in out.chunks_mut(per).enumerate() {
            crate::threads::spawn(scope, move || work(index * per, chunk));
        }
    });
}

// MARK: The levels

/// One of the grids: the cells themselves, or blocks of eight of the grid before.
#[derive(Clone)]
struct Level {
    /// Cells along x, y and z; there is a node more each way.
    n: [usize; 3],
    /// For each cell, its element from 1, or 0 for none.
    elements: Vec<u32>,
    /// On the cells' own grid: each element's material and its stiffness scale, E × share × h.
    fine: Vec<(u16, f64)>,
    /// On the cells' own grid: each element's mass at each of its corners, kg, an eighth of
    /// what it holds. Empty where nothing asks for it.
    mass: Vec<f64>,
    /// How much of the mass goes with the stiffness on the cells' own grid: K + shift × M, in
    /// 1/s². Nothing for the stiffness alone. A study of how parts ring that nothing holds has
    /// a stiffness that does not resist moving whole, and the mass makes it one that can be
    /// solved; the coarser grids take it with the rest by their Galerkin products.
    shift: f64,
    /// On coarser grids: each element's 24 × 24 matrix.
    coarse: Vec<f32>,
    /// Each node's 3 × 3 block of the diagonal, inverted over the directions that move; zero
    /// for a node nothing moves.
    smooth: Vec<[f64; 9]>,
    /// The smoother's damping ω: a little over one over the largest eigenvalue of D⁻¹K, which
    /// grows as Poisson's ratio nears a half; a fixed ω that suits steel makes the smoother
    /// diverge on plastics.
    ease: f64,
    /// Whether each direction of each node is free: on the cells' own grid, where the fixtures
    /// are; on coarser grids, where anything is.
    free: Vec<[bool; 3]>,
}

impl Level {
    fn nodes(&self) -> [usize; 3] {
        [self.n[0] + 1, self.n[1] + 1, self.n[2] + 1]
    }

    fn node_count(&self) -> usize {
        let m = self.nodes();
        m[0] * m[1] * m[2]
    }

    /// The nodes of a cell's corners, in corner order.
    fn corners(&self, cell: usize) -> [usize; 8] {
        let [nx, ny, _] = self.n;
        let [mx, my, _] = self.nodes();
        let (x, y, z) = (cell % nx, cell / nx % ny, cell / (nx * ny));
        let base = x + mx * (y + my * z);
        [base, base + 1, base + mx, base + mx + 1, base + mx * my, base + mx * my + 1, base + mx * my + mx, base + mx * my + mx + 1]
    }

    /// Each element's matrix entry (i, j), scaled.
    #[inline]
    fn entry(&self, cubes: &[Cube], element: usize, i: usize, j: usize) -> f64 {
        if self.coarse.is_empty() {
            let (material, scale) = self.fine[element];
            let mass = if i == j && self.shift != 0.0 { self.shift * self.mass[element] } else { 0.0 };
            scale * cubes[material as usize].k[i * 24 + j] + mass
        } else {
            self.coarse[element * 576 + i * 24 + j] as f64
        }
    }

    /// y = K x over the directions that are free; nothing in the rest. On the cells' own grid
    /// with its shift, K + shift × M.
    fn apply(&self, cubes: &[Cube], x: &[f64], y: &mut [f64]) {
        self.apply_with(cubes, x, y, self.shift);
    }

    /// y = (K + shift × M) x on the cells' own grid; on a coarser one, its own matrices.
    fn apply_with(&self, cubes: &[Cube], x: &[f64], y: &mut [f64], shift: f64) {
        let [nx, ny, nz] = self.n;
        let [mx, my, _] = self.nodes();
        split(y, 3 * mx * my, |start, out| {
            for (offset, chunk) in out.chunks_mut(3).enumerate() {
                let node = start / 3 + offset;
                let free = self.free[node];
                if free == [false; 3] {
                    chunk.fill(0.0);
                    continue;
                }
                let (i, j, k) = (node % mx, node / mx % my, node / (mx * my));
                let mut sum = [0.0; 3];
                for corner in 0..8 {
                    let (bx, by, bz) = (corner & 1, corner >> 1 & 1, corner >> 2 & 1);
                    if i < bx || j < by || k < bz || i - bx >= nx || j - by >= ny || k - bz >= nz {
                        continue;
                    }
                    let cell = (i - bx) + nx * ((j - by) + ny * (k - bz));
                    let element = self.elements[cell];
                    if element == 0 {
                        continue;
                    }
                    let element = element as usize - 1;
                    let nodes = self.corners(cell);
                    if self.coarse.is_empty() {
                        let (material, scale) = self.fine[element];
                        let k = &cubes[material as usize].k;
                        for (c, &n) in nodes.iter().enumerate() {
                            let f = self.free[n];
                            for d in 0..3 {
                                if !f[d] {
                                    continue;
                                }
                                let v = x[3 * n + d];
                                if v == 0.0 {
                                    continue;
                                }
                                for r in 0..3 {
                                    sum[r] += scale * k[(3 * corner + r) * 24 + 3 * c + d] * v;
                                }
                            }
                        }
                        if shift != 0.0 {
                            let m = shift * self.mass[element];
                            for r in 0..3 {
                                sum[r] += m * x[3 * node + r];
                            }
                        }
                    } else {
                        let m = &self.coarse[element * 576..element * 576 + 576];
                        for (c, &n) in nodes.iter().enumerate() {
                            for d in 0..3 {
                                let v = x[3 * n + d];
                                if v == 0.0 {
                                    continue;
                                }
                                for r in 0..3 {
                                    sum[r] += m[(3 * corner + r) * 24 + 3 * c + d] as f64 * v;
                                }
                            }
                        }
                    }
                }
                for r in 0..3 {
                    chunk[r] = if free[r] { sum[r] } else { 0.0 };
                }
            }
        });
    }

    /// Works out each node's diagonal block and which of its directions anything moves.
    fn settle(&mut self, cubes: &[Cube]) {
        let count = self.node_count();
        let mut blocks = vec![[0.0f64; 9]; count];
        for cell in 0..self.elements.len() {
            let element = self.elements[cell];
            if element == 0 {
                continue;
            }
            let element = element as usize - 1;
            for (c, &n) in self.corners(cell).iter().enumerate() {
                for r in 0..3 {
                    for d in 0..3 {
                        blocks[n][r * 3 + d] += self.entry(cubes, element, 3 * c + r, 3 * c + d);
                    }
                }
            }
        }
        let largest = blocks.iter().map(|b| b[0].max(b[4]).max(b[8])).fold(0.0, f64::max);
        let fine = self.coarse.is_empty();
        self.smooth = vec![[0.0; 9]; count];
        for n in 0..count {
            let mut b = blocks[n];
            let mut free = if fine { self.free[n] } else { [true; 3] };
            for d in 0..3 {
                if b[d * 4] <= 1e-14 * largest {
                    free[d] = false;
                }
            }
            for d in 0..3 {
                if !free[d] {
                    for e in 0..3 {
                        b[d * 3 + e] = if d == e { 1.0 } else { 0.0 };
                        b[e * 3 + d] = if d == e { 1.0 } else { 0.0 };
                    }
                }
            }
            self.free[n] = free;
            if free == [false; 3] {
                continue;
            }
            if let Some(mut inverse) = invert3(&b) {
                for d in 0..3 {
                    if !free[d] {
                        for e in 0..3 {
                            inverse[d * 3 + e] = 0.0;
                            inverse[e * 3 + d] = 0.0;
                        }
                    }
                }
                self.smooth[n] = inverse;
            } else {
                self.free[n] = [false; 3];
            }
        }
        self.ease = self.damping(cubes);
    }

    /// ω for the smoother: 1.2 over the largest eigenvalue of D⁻¹K, found by a few rounds of
    /// the power method from a rough start, which finds the high, jagged modes quickly.
    fn damping(&self, cubes: &[Cube]) -> f64 {
        let len = 3 * self.node_count();
        let mut v = vec![0.0; len];
        let mut seed = 0x9e37_79b9_7f4a_7c15u64;
        for (i, v) in v.iter_mut().enumerate() {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            if self.free[i / 3][i % 3] {
                *v = (seed >> 11) as f64 / (1u64 << 53) as f64 - 0.5;
            }
        }
        let mut w = vec![0.0; len];
        let mut largest = 0.0;
        for _ in 0..15 {
            let size = dot(&v, &v).sqrt();
            if !(size > 0.0) {
                return 0.5;
            }
            v.iter_mut().for_each(|x| *x /= size);
            self.apply(cubes, &v, &mut w);
            for (n, s) in self.smooth.iter().enumerate() {
                let r = [w[3 * n], w[3 * n + 1], w[3 * n + 2]];
                for d in 0..3 {
                    v[3 * n + d] = s[d * 3] * r[0] + s[d * 3 + 1] * r[1] + s[d * 3 + 2] * r[2];
                }
            }
            largest = dot(&v, &v).sqrt();
        }
        // The power method creeps up on the largest from below: leave room.
        if largest > 0.0 { (1.2 / largest).min(1.0) } else { 0.5 }
    }

    /// The grid of this one's cells taken eight at a time, its elements the Galerkin products
    /// of theirs.
    fn coarser(&self, cubes: &[Cube], weights: &[Vec<(usize, usize, f64)>; 8]) -> Level {
        let [nx, ny, nz] = self.n;
        let m = [nx / 2, ny / 2, nz / 2];
        let len = m[0] * m[1] * m[2];
        let mut elements = vec![0u32; len];
        let mut count = 0u32;
        for z in 0..nz {
            for y in 0..ny {
                for x in 0..nx {
                    if self.elements[x + nx * (y + ny * z)] != 0 {
                        let block = x / 2 + m[0] * (y / 2 + m[1] * (z / 2));
                        if elements[block] == 0 {
                            count += 1;
                            elements[block] = count;
                        }
                    }
                }
            }
        }
        let mut coarse = vec![0f32; count as usize * 576];
        let fine = self.coarse.is_empty();
        split_f32(&mut coarse, 576, |start, out| {
            let first = start / 576;
            let mut sum = vec![0.0f64; 576];
            let mut child = vec![0.0f64; 576];
            for block in 0..len {
                let e = elements[block];
                if e == 0 || ((e as usize - 1) < first) || ((e as usize - 1) >= first + out.len() / 576) {
                    continue;
                }
                sum.fill(0.0);
                let (bx, by, bz) = (block % m[0], block / m[0] % m[1], block / (m[0] * m[1]));
                for (place, weights) in weights.iter().enumerate() {
                    let (cx, cy, cz) = (2 * bx + (place & 1), 2 * by + (place >> 1 & 1), 2 * bz + (place >> 2 & 1));
                    let cell = cx + nx * (cy + ny * cz);
                    let element = self.elements[cell];
                    if element == 0 {
                        continue;
                    }
                    let element = element as usize - 1;
                    let nodes = self.corners(cell);
                    for i in 0..24 {
                        for j in 0..24 {
                            child[i * 24 + j] = self.entry(cubes, element, i, j);
                        }
                    }
                    if fine {
                        // What a fixture holds moves nothing, so the coarse grids see none of it.
                        for (c, &n) in nodes.iter().enumerate() {
                            for d in 0..3 {
                                if !self.free[n][d] {
                                    let at = 3 * c + d;
                                    for k in 0..24 {
                                        child[at * 24 + k] = 0.0;
                                        child[k * 24 + at] = 0.0;
                                    }
                                }
                            }
                        }
                    }
                    for &(a, big_a, wa) in weights {
                        for &(b, big_b, wb) in weights {
                            let w = wa * wb;
                            for r in 0..3 {
                                for d in 0..3 {
                                    sum[(3 * big_a + r) * 24 + 3 * big_b + d] += w * child[(3 * a + r) * 24 + 3 * b + d];
                                }
                            }
                        }
                    }
                }
                let at = (e as usize - 1 - first) * 576;
                for (o, s) in out[at..at + 576].iter_mut().zip(&sum) {
                    *o = *s as f32;
                }
            }
        });
        let nodes = (m[0] + 1) * (m[1] + 1) * (m[2] + 1);
        let mut level = Level {
            n: m,
            elements,
            fine: Vec::new(),
            mass: Vec::new(),
            shift: 0.0,
            coarse,
            smooth: Vec::new(),
            ease: 0.5,
            free: vec![[true; 3]; nodes],
        };
        level.settle(cubes);
        level
    }

    /// r on this grid's nodes, gathered onto the next one's by the transpose of interpolation.
    fn restrict(&self, r: &[f64], next: &Level, out: &mut [f64]) {
        let [mx, my, mz] = self.nodes();
        let [cx, cy, _] = next.nodes();
        split(out, 3 * cx * cy, |start, out| {
            for (offset, chunk) in out.chunks_mut(3).enumerate() {
                let node = start / 3 + offset;
                let (i, j, k) = (node % cx, node / cx % cy, node / (cx * cy));
                let mut sum = [0.0; 3];
                for dz in -1i64..=1 {
                    let z = 2 * k as i64 + dz;
                    if z < 0 || z >= mz as i64 {
                        continue;
                    }
                    for dy in -1i64..=1 {
                        let y = 2 * j as i64 + dy;
                        if y < 0 || y >= my as i64 {
                            continue;
                        }
                        for dx in -1i64..=1 {
                            let x = 2 * i as i64 + dx;
                            if x < 0 || x >= mx as i64 {
                                continue;
                            }
                            let w = [dx, dy, dz].iter().map(|&d| if d == 0 { 1.0 } else { 0.5 }).product::<f64>();
                            let f = x as usize + mx * (y as usize + my * z as usize);
                            for d in 0..3 {
                                if self.free[f][d] {
                                    sum[d] += w * r[3 * f + d];
                                }
                            }
                        }
                    }
                }
                chunk.copy_from_slice(&sum);
            }
        });
    }

    /// Adds to x on this grid what `found` on the next is, interpolated.
    fn prolong(&self, found: &[f64], next: &Level, x: &mut [f64]) {
        let [mx, my, _] = self.nodes();
        let [cx, cy, _] = next.nodes();
        split(x, 3 * mx * my, |start, out| {
            for (offset, chunk) in out.chunks_mut(3).enumerate() {
                let node = start / 3 + offset;
                let free = self.free[node];
                if free == [false; 3] {
                    continue;
                }
                let at = [node % mx, node / mx % my, node / (mx * my)];
                let mut sum = [0.0; 3];
                let span = |a: usize| -> [(usize, f64); 2] {
                    if at[a] % 2 == 0 { [(at[a] / 2, 1.0), (0, 0.0)] } else { [(at[a] / 2, 0.5), (at[a] / 2 + 1, 0.5)] }
                };
                let (sx, sy, sz) = (span(0), span(1), span(2));
                for &(z, wz) in &sz {
                    if wz == 0.0 {
                        continue;
                    }
                    for &(y, wy) in &sy {
                        if wy == 0.0 {
                            continue;
                        }
                        for &(x, wx) in &sx {
                            if wx == 0.0 {
                                continue;
                            }
                            let c = x + cx * (y + cy * z);
                            let w = wx * wy * wz;
                            for d in 0..3 {
                                sum[d] += w * found[3 * c + d];
                            }
                        }
                    }
                }
                for d in 0..3 {
                    if free[d] {
                        chunk[d] += sum[d];
                    }
                }
            }
        });
    }

    /// x += ω D⁻¹ (b − K x), `passes` times; with `zero`, x starts at nothing.
    fn relax(&self, cubes: &[Cube], b: &[f64], x: &mut [f64], work: &mut [f64], passes: usize, zero: bool) {
        let ease = self.ease;
        if zero {
            x.fill(0.0);
        }
        for pass in 0..passes {
            if pass == 0 && zero {
                work.copy_from_slice(b);
            } else {
                self.apply(cubes, x, work);
                for (w, b) in work.iter_mut().zip(b) {
                    *w = b - *w;
                }
            }
            for (n, s) in self.smooth.iter().enumerate() {
                let r = [work[3 * n], work[3 * n + 1], work[3 * n + 2]];
                for d in 0..3 {
                    x[3 * n + d] += ease * (s[d * 3] * r[0] + s[d * 3 + 1] * r[1] + s[d * 3 + 2] * r[2]);
                }
            }
        }
    }
}

fn split_f32(out: &mut [f32], unit: usize, work: impl Fn(usize, &mut [f32]) + Sync) {
    let len = out.len();
    let threads = if len < 576 * 64 { 1 } else { std::thread::available_parallelism().map_or(1, |n| n.get()).min(8) };
    let per = (len / unit.max(1)).div_ceil(threads).max(1) * unit.max(1);
    if per >= len {
        work(0, out);
        return;
    }
    std::thread::scope(|scope| {
        let work = &work;
        for (index, chunk) in out.chunks_mut(per).enumerate() {
            crate::threads::spawn(scope, move || work(index * per, chunk));
        }
    });
}

fn invert3(m: &[f64; 9]) -> Option<[f64; 9]> {
    let det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
    if !(det.abs() > 0.0) || !det.is_finite() {
        return None;
    }
    let i = 1.0 / det;
    Some([
        (m[4] * m[8] - m[5] * m[7]) * i,
        (m[2] * m[7] - m[1] * m[8]) * i,
        (m[1] * m[5] - m[2] * m[4]) * i,
        (m[5] * m[6] - m[3] * m[8]) * i,
        (m[0] * m[8] - m[2] * m[6]) * i,
        (m[2] * m[3] - m[0] * m[5]) * i,
        (m[3] * m[7] - m[4] * m[6]) * i,
        (m[1] * m[6] - m[0] * m[7]) * i,
        (m[0] * m[4] - m[1] * m[3]) * i,
    ])
}

/// The coarsest grid, factored whole: its free directions and their Cholesky factor.
struct Bottom {
    dofs: Vec<usize>,
    factor: Vec<f64>,
}

impl Bottom {
    fn new(level: &Level, cubes: &[Cube]) -> Result<Bottom, String> {
        let count = level.node_count();
        let mut place = vec![usize::MAX; 3 * count];
        let mut dofs = Vec::new();
        for n in 0..count {
            for d in 0..3 {
                if level.free[n][d] {
                    place[3 * n + d] = dofs.len();
                    dofs.push(3 * n + d);
                }
            }
        }
        let size = dofs.len();
        if size > 3000 {
            return Err("the coarsest grid is too large to factor".into());
        }
        let mut a = vec![0.0; size * size];
        for cell in 0..level.elements.len() {
            let element = level.elements[cell];
            if element == 0 {
                continue;
            }
            let nodes = level.corners(cell);
            for i in 0..24 {
                let pi = place[3 * nodes[i / 3] + i % 3];
                if pi == usize::MAX {
                    continue;
                }
                for j in 0..24 {
                    let pj = place[3 * nodes[j / 3] + j % 3];
                    if pj != usize::MAX {
                        a[pi * size + pj] += level.entry(cubes, element as usize - 1, i, j);
                    }
                }
            }
        }
        let largest = (0..size).map(|i| a[i * size + i]).fold(0.0, f64::max);
        for j in 0..size {
            let mut d = a[j * size + j];
            for k in 0..j {
                d -= a[j * size + k] * a[j * size + k];
            }
            if !(d > 1e-10 * largest) {
                return Err("held".into());
            }
            let d = d.sqrt();
            a[j * size + j] = d;
            for i in j + 1..size {
                let mut s = a[i * size + j];
                for k in 0..j {
                    s -= a[i * size + k] * a[j * size + k];
                }
                a[i * size + j] = s / d;
            }
        }
        Ok(Bottom { dofs, factor: a })
    }

    fn solve(&self, b: &[f64], x: &mut [f64]) {
        let size = self.dofs.len();
        let a = &self.factor;
        let mut y: Vec<f64> = self.dofs.iter().map(|&d| b[d]).collect();
        for i in 0..size {
            let mut s = y[i];
            for k in 0..i {
                s -= a[i * size + k] * y[k];
            }
            y[i] = s / a[i * size + i];
        }
        for i in (0..size).rev() {
            let mut s = y[i];
            for k in i + 1..size {
                s -= a[k * size + i] * y[k];
            }
            y[i] = s / a[i * size + i];
        }
        x.fill(0.0);
        for (&d, v) in self.dofs.iter().zip(y) {
            x[d] = v;
        }
    }
}

/// The weights trilinear interpolation gives each child of a block of eight: for the child in
/// each place, (its corner, the block's corner, the weight), where the weight is not nothing.
fn child_weights() -> [Vec<(usize, usize, f64)>; 8] {
    std::array::from_fn(|place| {
        let mut out = Vec::new();
        for c in 0..8 {
            let q = [(place & 1) + (c & 1), (place >> 1 & 1) + (c >> 1 & 1), (place >> 2 & 1) + (c >> 2 & 1)];
            for big in 0..8 {
                let o = [big & 1, big >> 1 & 1, big >> 2 & 1];
                let w: f64 = (0..3).map(|a| if o[a] == 1 { q[a] as f64 / 2.0 } else { 1.0 - q[a] as f64 / 2.0 }).product();
                if w > 0.0 {
                    out.push((c, big, w));
                }
            }
        }
        out
    })
}

/// The multigrid: every level, and room to work in on each.
struct Multigrid {
    levels: Vec<Level>,
    bottom: Option<Bottom>,
    work: Vec<[Vec<f64>; 3]>,
}

impl Multigrid {
    /// z ≈ K⁻¹ r, by one V-cycle.
    fn precondition(&mut self, cubes: &[Cube], r: &[f64], z: &mut [f64]) {
        let Multigrid { levels, bottom, work } = self;
        work[0][0].copy_from_slice(r);
        Self::cycle(levels, bottom.as_ref(), work, cubes);
        z.copy_from_slice(&work[0][1]);
    }

    /// z ≈ K⁻¹ r for each of `rs`, by a V-cycle each, several at once, each on a thread of its
    /// own with room of its own: one cycle alone keeps few of the cores busy, the coarser levels
    /// being too small to share out.
    fn precondition_all(&self, cubes: &[Cube], rs: &[&[f64]]) -> Vec<Vec<f64>> {
        let mut out: Vec<Vec<f64>> = rs.iter().map(|r| vec![0.0; r.len()]).collect();
        if rs.is_empty() {
            return out;
        }
        let threads = rs.len().min(std::thread::available_parallelism().map_or(1, |n| n.get()).min(8));
        let per = rs.len().div_ceil(threads);
        std::thread::scope(|scope| {
            for (rs, zs) in rs.chunks(per).zip(out.chunks_mut(per)) {
                crate::threads::spawn(scope, move || {
                    let mut work: Vec<[Vec<f64>; 3]> =
                        self.levels.iter().map(|l| std::array::from_fn(|_| vec![0.0; 3 * l.node_count()])).collect();
                    for (r, z) in rs.iter().zip(zs) {
                        work[0][0].copy_from_slice(r);
                        Self::cycle(&self.levels, self.bottom.as_ref(), &mut work, cubes);
                        z.copy_from_slice(&work[0][1]);
                    }
                });
            }
        });
        out
    }

    /// On the first of `levels`: x (work[0][1]) from b (work[0][0]), with the rest below it.
    fn cycle(levels: &[Level], bottom: Option<&Bottom>, work: &mut [[Vec<f64>; 3]], cubes: &[Cube]) {
        let level = &levels[0];
        let (here, rest) = work.split_first_mut().expect("room on every level");
        let [b, x, t] = here;
        if levels.len() == 1 {
            match bottom {
                Some(bottom) => bottom.solve(b, x),
                None => level.relax(cubes, b, x, t, 40, true),
            }
            return;
        }
        level.relax(cubes, b, x, t, 2, true);
        level.apply(cubes, x, t);
        for (t, b) in t.iter_mut().zip(b.iter()) {
            *t = b - *t;
        }
        level.restrict(t, &levels[1], &mut rest[0][0]);
        Self::cycle(&levels[1..], bottom, rest, cubes);
        level.prolong(&rest[0][1], &levels[1], x);
        level.relax(cubes, b, x, t, 2, false);
    }
}

/// Multigrids made lately for static studies, the most recently used first, each with the
/// cubes it was made with: a study solved again with only its loads or warmth changed has the
/// same stiffness held the same way, and takes its levels and its factored coarsest grid from
/// here rather than making them again, which is a sixth to a quarter of a study. One is taken
/// only for a first level the same as the one it was made from to the last bit, its elements,
/// their materials, stiffness and mass, and the directions held, and the same cubes: so it is the
/// one that would be made. While a study uses it, it is no longer here. A few are kept, and no
/// more than [`Grids::ROOM`] bytes of them, though the last is kept whatever its size.
struct Grids {
    entries: Vec<KeptGrid>,
}

/// A multigrid, with the cubes' stiffness it was made with and the directions its first level
/// held before it was settled, which then lets go of every direction of a node no element has.
struct KeptGrid {
    stiffness: Vec<Vec<f64>>,
    free: Vec<[bool; 3]>,
    grid: Multigrid,
}

impl Grids {
    const ROOM: usize = 1 << 30;
    const MOST: usize = 3;

    fn shared() -> &'static std::sync::Mutex<Grids> {
        static KEPT: std::sync::Mutex<Grids> = std::sync::Mutex::new(Grids { entries: Vec::new() });
        &KEPT
    }

    /// Whether `kept` was made from `fine` with `cubes`.
    fn same(kept: &KeptGrid, fine: &Level, cubes: &[Cube]) -> bool {
        let level = &kept.grid.levels[0];
        let stiffness =
            |k: &Vec<f64>, c: &Cube| k.len() == c.k.len() && k.iter().zip(&c.k).all(|(a, b)| a.to_bits() == b.to_bits());
        kept.stiffness.len() == cubes.len()
            && kept.stiffness.iter().zip(cubes).all(|(k, c)| stiffness(k, c))
            && kept.free == fine.free
            && Self::same_level(level, fine)
    }

    /// Whether `kept`, a multigrid's first level, has the elements of `fine`.
    fn same_level(kept: &Level, fine: &Level) -> bool {
        kept.n == fine.n
            && kept.shift.to_bits() == fine.shift.to_bits()
            && kept.coarse.is_empty()
            && fine.coarse.is_empty()
            && kept.elements == fine.elements
            && kept.fine.len() == fine.fine.len()
            && kept.fine.iter().zip(&fine.fine).all(|(a, b)| a.0 == b.0 && a.1.to_bits() == b.1.to_bits())
            && kept.mass.len() == fine.mass.len()
            && kept.mass.iter().zip(&fine.mass).all(|(a, b)| a.to_bits() == b.to_bits())
    }

    /// The multigrid made from `fine` with `cubes`, if one is kept, its room to work in cleared.
    fn take(fine: &Level, cubes: &[Cube]) -> Option<Multigrid> {
        let mut kept = Self::shared().lock().ok()?;
        let at = kept.entries.iter().position(|entry| Self::same(entry, fine, cubes))?;
        let KeptGrid { mut grid, .. } = kept.entries.remove(at);
        drop(kept);
        #[cfg(test)]
        GRIDS_TAKEN.with(|taken| taken.set(taken.get() + 1));
        for room in grid.work.iter_mut().flatten() {
            room.fill(0.0);
        }
        Some(grid)
    }

    /// Keeps `grid`, made with `cubes` from a first level that held `free`, first.
    fn keep(grid: Multigrid, free: Vec<[bool; 3]>, cubes: &[Cube]) {
        let Ok(mut kept) = Self::shared().lock() else { return };
        kept.entries.insert(0, KeptGrid { stiffness: cubes.iter().map(|c| c.k.clone()).collect(), free, grid });
        let (mut used, mut count) = (0, 0);
        kept.entries.retain(|entry| {
            used += entry.grid.bytes() + entry.free.len() * 3;
            count += 1;
            count == 1 || (count <= Self::MOST && used <= Self::ROOM)
        });
    }
}

#[cfg(test)]
thread_local! {
    /// How many multigrids this thread has taken from those kept, for the tests.
    static GRIDS_TAKEN: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

impl Multigrid {
    /// About how many bytes it holds.
    fn bytes(&self) -> usize {
        let levels: usize = self
            .levels
            .iter()
            .map(|l| {
                l.elements.len() * 4 + l.fine.len() * 16 + l.mass.len() * 8 + l.coarse.len() * 4 + l.smooth.len() * 72
                    + l.free.len() * 3
            })
            .sum();
        let work: usize = self.work.iter().flatten().map(|w| w.len() * 8).sum();
        let bottom = self.bottom.as_ref().map_or(0, |b| b.dofs.len() * 8 + b.factor.len() * 8);
        levels + work + bottom
    }
}

// MARK: The study


fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(a, b)| a * b).sum()
}

/// σ's von Mises stress.
pub fn von_mises(s: &[f64]) -> f64 {
    let (xx, yy, zz, yz, xz, xy) = (s[0], s[1], s[2], s[3], s[4], s[5]);
    (0.5 * ((xx - yy).powi(2) + (yy - zz).powi(2) + (zz - xx).powi(2)) + 3.0 * (yz * yz + xz * xz + xy * xy)).sqrt()
}

/// σ's largest principal stress.
pub fn largest_principal(s: &[f64]) -> f64 {
    let (a, b, c, d, e, f) = (s[0], s[1], s[2], s[3], s[4], s[5]);
    let p1 = f * f + e * e + d * d;
    let q = (a + b + c) / 3.0;
    if p1 <= 1e-24 * (a * a + b * b + c * c) {
        return a.max(b).max(c);
    }
    let p2 = (a - q).powi(2) + (b - q).powi(2) + (c - q).powi(2) + 2.0 * p1;
    let p = (p2 / 6.0).sqrt();
    if !(p > 0.0) {
        return q;
    }
    let (ba, bb, bc, bd, be, bf) = ((a - q) / p, (b - q) / p, (c - q) / p, d / p, e / p, f / p);
    let det = ba * (bb * bc - bd * bd) - bf * (bf * bc - bd * be) + be * (bf * bd - bb * be);
    let r = (det / 2.0).clamp(-1.0, 1.0);
    q + 2.0 * p * (r.acos() / 3.0).cos()
}

/// [`study_told`], told nothing: for the tests.
#[cfg(test)]
pub fn study(
    solids: &[&Brep], ask: &Ask, labels: Option<&mut [u16]>, nodes: Option<&mut [f32]>,
) -> Result<Report, String> {
    study_told(solids, &[], ask, labels, nodes, &|_| {})
}

/// How much of a study is over once the solids are cut into cells, and once the levels are
/// made: the rest, but for a little at the end, is the solving. As a bracket of two bolt holes
/// took its time, on grids of 64 to 224 cells a side: the cutting hardly any of it, the levels
/// a sixth to a quarter.
const CUT: f64 = 0.02;
const LEVELED: f64 = 0.18;
const SOLVED: f64 = 0.97;

/// Works out the displacements and stresses of `solids` under what `ask` says, with `told` how
/// far it has got as it goes, from zero to one and never back. Writes which solid each cell's
/// element is counted as into `labels` (0 for no element) and, for each node, [`PER_NODE`]
/// numbers into `nodes`: NaN for a node of no element. What the solids fill of the grid is kept
/// by their `ids` for the next study of them on the same grid, and taken from there if it was
/// (see [`crate::thermal::kept`]); with no ids it is made and not kept.
pub fn study_told(
    solids: &[&Brep], ids: &[u64], ask: &Ask, labels: Option<&mut [u16]>, nodes: Option<&mut [f32]>, told: &dyn Fn(f64),
) -> Result<Report, String> {
    told(0.0);
    let len = ask.len().ok_or("the grid is too large")?;
    if ask.materials.len() != solids.len() {
        return Err("each solid needs a material".into());
    }
    for m in &ask.materials {
        if !(m.e > 0.0) || !(m.nu > -0.99 && m.nu < 0.49) {
            return Err("a material needs a stiffness, and a Poisson's ratio below a half".into());
        }
    }
    let mix = crate::thermal::kept::mix(solids, ids, ask.origin, ask.spacing, ask.cells, ask.samples)?;
    let elements = Elements::new(&mix, ask, len);
    told(CUT);
    let report = study_cells_told(&elements, ask, labels, nodes, |body| mix.followed(body).1, told)?;
    told(1.0);
    Ok(report)
}

/// The cubes with material in them: for each cell, its solid from 1 (0 for none), its share
/// of material, and what that share is.
pub struct Elements {
    /// Solid from 1, or 0 where there is no element.
    pub body: Vec<u16>,
    /// E × share, Pa.
    pub stiffness: Vec<f64>,
    /// kg/m³ × share.
    pub density: Vec<f64>,
    /// What warming it a kelvin would stress it by were it held, E × expansion × share, Pa/K.
    pub thermal: Vec<f64>,
    /// How full it is, from 0 to 1, which its stresses count for at its nodes.
    pub share: Vec<f64>,
    /// Which solids are in it, from 1, for finding a face's own cells.
    pub holds: Vec<Vec<u16>>,
}

impl Elements {
    /// Less than this much of a cell is no element.
    const LEAST: f64 = 0.01;

    /// How many cells across each solid is, from 1, where it is thin: through each of its
    /// elements, the fewest of its own cells in a row along x, y or z, each counted by how full
    /// it is; and of those, the most that a fifth of its elements are within, so that a part
    /// thin only at an edge or a corner is not called thin. Nothing for a solid with no
    /// element. A part one or two cells thick bends too stiffly, and is stressed as an average
    /// through its thickness.
    pub fn across(&self, n: [usize; 3], solids: usize) -> Vec<f64> {
        let len = n[0] * n[1] * n[2];
        let mut least = vec![f64::INFINITY; len];
        let strides = [1, n[0], n[0] * n[1]];
        for axis in 0..3 {
            let (stride, count) = (strides[axis], n[axis]);
            // Each line along the axis, by the cell it starts from.
            for start in (0..len).filter(|&c| (c / stride) % count == 0) {
                let mut along = 0;
                while along < count {
                    let body = self.body[start + along * stride];
                    if body == 0 {
                        along += 1;
                        continue;
                    }
                    let mut end = along;
                    let mut sum = 0.0;
                    while end < count && self.body[start + end * stride] == body {
                        sum += self.share[start + end * stride];
                        end += 1;
                    }
                    for k in along..end {
                        let cell = start + k * stride;
                        least[cell] = least[cell].min(sum);
                    }
                    along = end;
                }
            }
        }
        let mut each: Vec<Vec<f64>> = vec![Vec::new(); solids];
        for cell in 0..len {
            let body = self.body[cell] as usize;
            if body > 0 && body <= solids {
                each[body - 1].push(least[cell]);
            }
        }
        each.into_iter()
            .map(|mut runs| {
                if runs.is_empty() {
                    return 0.0;
                }
                let at = runs.len() / 5;
                *runs.select_nth_unstable_by(at, f64::total_cmp).1
            })
            .collect()
    }

    fn new(mix: &Mix, ask: &Ask, len: usize) -> Elements {
        let mut out = Elements {
            body: vec![0; len],
            stiffness: vec![0.0; len],
            density: vec![0.0; len],
            thermal: vec![0.0; len],
            share: vec![0.0; len],
            holds: vec![Vec::new(); len],
        };
        for cell in 0..len {
            let parts = mix.parts(cell);
            let total: f64 = parts.iter().map(|p| p.1 as f64).sum();
            if total < Self::LEAST {
                continue;
            }
            let scale = if total > 1.0 { 1.0 / total } else { 1.0 };
            let label = match mix.labels[cell] {
                0 => parts.iter().max_by(|a, b| a.1.total_cmp(&b.1)).map_or(0, |p| p.0),
                label => label,
            };
            out.body[cell] = label;
            out.share[cell] = total.min(1.0);
            for &(body, share) in parts {
                let m = &ask.materials[body as usize - 1];
                out.stiffness[cell] += m.e * share as f64 * scale;
                out.density[cell] += m.density * share as f64 * scale;
                out.thermal[cell] += m.e * m.expansion * share as f64 * scale;
                out.holds[cell].push(body);
            }
        }
        out
    }

    /// From cells filled wholly by one solid or another as `fill` says, for tests.
    #[cfg(test)]
    #[allow(dead_code)]
    pub fn filled(ask: &Ask, fill: impl Fn([usize; 3]) -> u16) -> Elements {
        let len = ask.len().unwrap();
        let n = ask.cells;
        let mut out = Elements {
            body: vec![0; len],
            stiffness: vec![0.0; len],
            density: vec![0.0; len],
            thermal: vec![0.0; len],
            share: vec![0.0; len],
            holds: vec![Vec::new(); len],
        };
        for cell in 0..len {
            let body = fill([cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1])]);
            if body == 0 {
                continue;
            }
            let m = &ask.materials[body as usize - 1];
            out.body[cell] = body;
            out.share[cell] = 1.0;
            out.stiffness[cell] = m.e;
            out.density[cell] = m.density;
            out.thermal[cell] = m.e * m.expansion;
            out.holds[cell].push(body);
        }
        out
    }
}

/// Where node `node` of `ask`'s grid is, mm.
fn node_position(ask: &Ask, node: usize) -> [f64; 3] {
    let [mx, my] = [ask.cells[0] + 1, ask.cells[1] + 1];
    let i = [node % mx, node / mx % my, node / (mx * my)];
    std::array::from_fn(|a| ask.origin[a] + i[a] as f64 * ask.spacing)
}

/// The element a point of a face of `body` acts on, and where in it the point is, from 0 to 1.
fn locate(cells: &Elements, ask: &Ask, p: &[f64], body: usize) -> Option<(usize, [f64; 3])> {
    let n = ask.cells;
    let at: [f64; 3] = std::array::from_fn(|a| (p[a] - ask.origin[a]) / ask.spacing);
    let base: [i64; 3] = std::array::from_fn(|a| at[a].floor() as i64);
    let mut best: Option<(f64, f64, usize)> = None;
    for dz in -1..=1 {
        for dy in -1..=1 {
            for dx in -1..=1 {
                let c = [base[0] + dx, base[1] + dy, base[2] + dz];
                if (0..3).any(|a| c[a] < 0 || c[a] >= n[a] as i64) {
                    continue;
                }
                let cell = c[0] as usize + n[0] * (c[1] as usize + n[1] * c[2] as usize);
                if cells.body[cell] == 0 {
                    continue;
                }
                // How far the point is outside the cell, in cells.
                let off: f64 = (0..3).map(|a| (c[a] as f64 - at[a]).max(at[a] - c[a] as f64 - 1.0).max(0.0).powi(2)).sum::<f64>().sqrt();
                if off > 0.75 {
                    continue;
                }
                let own = cells.holds[cell].contains(&(body as u16));
                // Its own cells first, then the nearest, then the fullest.
                let rank = if own { 0.0 } else { 10.0 } + off;
                if best.is_none_or(|(r, s, _)| rank < r - 1e-9 || (rank < r + 1e-9 && cells.share[cell] > s)) {
                    best = Some((rank, cells.share[cell], cell));
                }
            }
        }
    }
    let (_, _, cell) = best?;
    let c = [cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1])];
    Some((cell, std::array::from_fn(|a| (at[a] - c[a] as f64).clamp(0.0, 1.0))))
}

// MARK: Where solids touch

/// A cell of the layer between two solids that touch other than bonded: a cell of one of them
/// with a cell of the other about it, so that every node the two share is a corner of the
/// layer's cells. Its stiffness is what holds them together, and is taken away where they come
/// apart; frictionless, it bears only along `normal`, across the layer.
struct Layer {
    cell: usize,
    /// Which of the pairs it is between.
    pair: usize,
    kind: Touch,
    /// Square to where they touch, a unit vector.
    normal: [f64; 3],
}

/// How solids `a` and `b`, from 1, touch.
fn touch(ask: &Ask, a: usize, b: usize) -> Touch {
    ask.contacts.iter().rev().find(|c| (c.a, c.b) == (a, b) || (c.a, c.b) == (b, a)).map_or(ask.contact, |c| c.kind)
}

/// The layers between solids that touch other than bonded, and the pairs, from 1, they are
/// between. The layer is in the solid of the two with more cells, where a cell taken from its
/// stiffness matters least.
fn layers(cells: &Elements, ask: &Ask) -> (Vec<Layer>, Vec<(usize, usize, Touch)>) {
    let solids = ask.materials.len();
    if ask.contact == Touch::Bonded && ask.contacts.iter().all(|c| c.kind == Touch::Bonded) {
        return (Vec::new(), Vec::new());
    }
    let n = ask.cells;
    let len = cells.body.len();
    let mut counts = vec![0usize; solids + 1];
    for &b in &cells.body {
        counts[b as usize] += 1;
    }
    let mut pairs: Vec<(usize, usize, Touch)> = Vec::new();
    let mut found: Vec<Layer> = Vec::new();
    // For each cell, its place in `found`, to smooth the normals by.
    let mut place = vec![usize::MAX; len];
    for cell in 0..len {
        let own = cells.body[cell] as usize;
        if own == 0 {
            continue;
        }
        let c = [cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1])];
        // Of each other solid about it, which way it lies from it: by the cells beside its
        // faces where there are any, which a flat face's own edge has too, and only then by
        // those at its edges and corners.
        let mut away: Vec<(usize, [f64; 3], usize, [f64; 3])> = Vec::new();
        for dz in -1i64..=1 {
            for dy in -1i64..=1 {
                for dx in -1i64..=1 {
                    let o = [c[0] as i64 + dx, c[1] as i64 + dy, c[2] as i64 + dz];
                    if (0..3).any(|a| o[a] < 0 || o[a] >= n[a] as i64) {
                        continue;
                    }
                    let other = cells.body[o[0] as usize + n[0] * (o[1] as usize + n[1] * o[2] as usize)] as usize;
                    if other == 0 || other == own {
                        continue;
                    }
                    let kind = touch(ask, own, other);
                    // In the larger of the two, the later of two alike.
                    let here = (counts[own], own) > (counts[other], other);
                    if kind == Touch::Bonded || !here {
                        continue;
                    }
                    let d = [-dx as f64, -dy as f64, -dz as f64];
                    let r2 = d.iter().map(|v| v * v).sum::<f64>();
                    let side = r2 == 1.0;
                    let entry = match away.iter().position(|a| a.0 == other) {
                        Some(a) => a,
                        None => {
                            away.push((other, [0.0; 3], 0, [0.0; 3]));
                            away.len() - 1
                        }
                    };
                    let a = &mut away[entry];
                    for k in 0..3 {
                        if side {
                            a.1[k] += d[k];
                        } else {
                            a.3[k] += d[k] / r2;
                        }
                    }
                    a.2 += 1;
                }
            }
        }
        // Against the solid it touches most.
        let Some(&(other, sides, _, rest)) = away.iter().max_by_key(|a| a.2) else { continue };
        let normal = if sides.iter().any(|&v| v != 0.0) { sides } else { rest };
        let (a, b) = (own.min(other), own.max(other));
        let pair = match pairs.iter().position(|p| (p.0, p.1) == (a, b)) {
            Some(p) => p,
            None => {
                pairs.push((a, b, touch(ask, a, b)));
                pairs.len() - 1
            }
        };
        place[cell] = found.len();
        found.push(Layer { cell, pair, kind: pairs[pair].2, normal });
    }
    // Smoothed among the layer's cells of the same pair, which straightens the steps a slanted or
    // curved face makes of the cells; then made unit.
    for _ in 0..2 {
        let before: Vec<([f64; 3], usize)> = found.iter().map(|l| (l.normal, l.pair)).collect();
        for layer in found.iter_mut() {
            let cell = layer.cell;
            let c = [cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1])];
            let mut sum = [0.0; 3];
            for dz in -1i64..=1 {
                for dy in -1i64..=1 {
                    for dx in -1i64..=1 {
                        let o = [c[0] as i64 + dx, c[1] as i64 + dy, c[2] as i64 + dz];
                        if (0..3).any(|a| o[a] < 0 || o[a] >= n[a] as i64) {
                            continue;
                        }
                        let p = place[o[0] as usize + n[0] * (o[1] as usize + n[1] * o[2] as usize)];
                        if p == usize::MAX || before[p].1 != layer.pair {
                            continue;
                        }
                        let (v, _) = before[p];
                        let size = v.iter().map(|x| x * x).sum::<f64>().sqrt().max(1e-300);
                        for k in 0..3 {
                            sum[k] += v[k] / size;
                        }
                    }
                }
            }
            layer.normal = sum;
        }
    }
    for layer in found.iter_mut() {
        let size = layer.normal.iter().map(|v| v * v).sum::<f64>().sqrt();
        layer.normal = if size > 1e-12 { layer.normal.map(|v| v / size) } else { [0.0, 0.0, 1.0] };
    }
    (found, pairs)
}

/// What every study starts from: a cube for each solid, and the cells' own level, its elements
/// counted to their solids in `report` and held where the fixtures hold it.
struct Setup {
    cubes: Vec<Cube>,
    fine: Level,
}

impl Setup {
    /// `holds`: whether the fixtures hold it, which a drop's do not.
    fn new(cells: &Elements, ask: &Ask, report: &mut Report, holds: bool) -> Result<Setup, String> {
        let n = ask.cells;
        let len = n[0] * n[1] * n[2];
        let h = ask.spacing * 1e-3;
        // One cube for each solid, by its Poisson's ratio.
        let cubes: Vec<Cube> = ask.materials.iter().map(|m| Cube::new(m.nu)).collect();
        let mut fine = Level {
            n,
            elements: vec![0; len],
            fine: Vec::new(),
            mass: Vec::new(),
            shift: 0.0,
            coarse: Vec::new(),
            smooth: Vec::new(),
            ease: 0.5,
            free: vec![[true; 3]; (n[0] + 1) * (n[1] + 1) * (n[2] + 1)],
        };
        for cell in 0..len {
            if cells.body[cell] != 0 {
                fine.fine.push((cells.body[cell] - 1, cells.stiffness[cell] * h));
                fine.mass.push(cells.density[cell] * h * h * h / 8.0);
                fine.elements[cell] = fine.fine.len() as u32;
                report.bodies[cells.body[cell] as usize - 1].elements += 1;
            }
        }

        // Fixtures: the nodes of each point's element within three quarters of a cell of it.
        for fixture in ask.fixtures.iter().filter(|_| holds) {
            if fixture.kind == Hold::Roller && fixture.axis > 2 {
                return Err("a roller holds along x, y or z".into());
            }
            for p in fixture.points.chunks_exact(3) {
                let Some((cell, _)) = locate(cells, ask, p, fixture.body) else {
                    report.missed += 1;
                    continue;
                };
                let corners = fine.corners(cell);
                let near: Vec<(usize, f64)> = corners
                    .iter()
                    .map(|&node| {
                        let at = node_position(ask, node);
                        (node, (0..3).map(|a| (at[a] - p[a]).powi(2)).sum::<f64>().sqrt() / ask.spacing)
                    })
                    .collect();
                let closest = near.iter().map(|x| x.1).fold(f64::INFINITY, f64::min);
                for (node, distance) in near {
                    if distance <= 0.75 || distance <= closest + 1e-9 {
                        match fixture.kind {
                            Hold::Fixed => fine.free[node] = [false; 3],
                            Hold::Roller => fine.free[node][fixture.axis] = false,
                        }
                    }
                }
            }
        }
        report.held = fine.free.iter().filter(|f| **f != [true; 3]).count();
        Ok(Setup { cubes, fine })
    }

    /// The pieces the elements make, each a list of cells that share nodes, and whether
    /// anything holds it.
    fn pieces(&self, cells: &Elements, apart: &[bool]) -> Vec<(Vec<usize>, bool)> {
        let n = self.fine.n;
        let len = n[0] * n[1] * n[2];
        // A cell that has come apart joins nothing, and is in no piece.
        let mut seen = if apart.is_empty() { vec![false; len] } else { apart.to_vec() };
        let mut out = Vec::new();
        for start in 0..len {
            if cells.body[start] == 0 || seen[start] {
                continue;
            }
            seen[start] = true;
            let mut queue = vec![start];
            let mut piece = Vec::new();
            // Along which directions anything holds it; with nothing apart, held at all is
            // enough, as it was before contacts could open, and a piece held only one way is
            // left for the solve to find wanting.
            let mut ways = [false; 3];
            while let Some(cell) = queue.pop() {
                piece.push(cell);
                for &node in &self.fine.corners(cell) {
                    for d in 0..3 {
                        ways[d] |= !self.fine.free[node][d];
                    }
                }
                let c = [cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1])];
                for dz in -1i64..=1 {
                    for dy in -1i64..=1 {
                        for dx in -1i64..=1 {
                            let o = [c[0] as i64 + dx, c[1] as i64 + dy, c[2] as i64 + dz];
                            if (0..3).any(|a| o[a] < 0 || o[a] >= n[a] as i64) {
                                continue;
                            }
                            let next = o[0] as usize + n[0] * (o[1] as usize + n[1] * o[2] as usize);
                            if cells.body[next] != 0 && !seen[next] {
                                seen[next] = true;
                                queue.push(next);
                            }
                        }
                    }
                }
            }
            let held = if apart.is_empty() { ways.iter().any(|&w| w) } else { ways.iter().all(|&w| w) };
            out.push((piece, held));
        }
        out
    }

    /// The solids nothing holds, from 1: those with an element in a piece that reaches no held
    /// node through the nodes its elements share.
    fn unheld(&self, cells: &Elements, solids: usize) -> Vec<usize> {
        self.unheld_apart(cells, solids, &[])
    }

    /// The same, with the cells `apart` says have come apart, where two solids touch, joining
    /// nothing.
    fn unheld_apart(&self, cells: &Elements, solids: usize, apart: &[bool]) -> Vec<usize> {
        let mut unheld = vec![false; solids];
        for (piece, held) in self.pieces(cells, apart) {
            if !held {
                for cell in piece {
                    unheld[cells.body[cell] as usize - 1] = true;
                }
            }
        }
        unheld.iter().enumerate().filter(|(_, u)| **u).map(|(i, _)| i + 1).collect()
    }

    /// The levels, halved while every side still halves and the coarsest is large, and the
    /// coarsest factored. "held" where the coarsest has a direction nothing resists.
    fn multigrid(mut fine: Level, cubes: &[Cube]) -> Result<Multigrid, String> {
        fine.settle(cubes);
        let weights = child_weights();
        let mut levels = vec![fine];
        loop {
            let last = levels.last().expect("a level");
            let nodes = last.free.iter().filter(|f| **f != [false; 3]).count();
            if nodes * 3 <= 1500 || last.n.iter().any(|&c| c % 2 != 0 || c < 2) {
                break;
            }
            let next = last.coarser(cubes, &weights);
            levels.push(next);
        }
        let bottom = match Bottom::new(levels.last().expect("a level"), cubes) {
            Ok(bottom) => Some(bottom),
            Err(why) if why == "held" => return Err(why),
            Err(_) => None,
        };
        let work = levels.iter().map(|l| std::array::from_fn(|_| vec![0.0; 3 * l.node_count()])).collect();
        Ok(Multigrid { levels, bottom, work })
    }
}

/// u for K u = f on the free directions of the multigrid's first level, by conjugate gradients
/// preconditioned with a V-cycle, from nothing; f is nothing where the fixtures hold. `step` is
/// told each step's count and how far the residual is down. Gives u, the steps and the residual
/// as a share of f; "held" where K turns out to resist nothing along some way.
fn conjugate_gradients(
    grid: &mut Multigrid, cubes: &[Cube], f: &[f64], tolerance: f64, iterations: usize, step: &mut dyn FnMut(usize, f64),
) -> Result<(Vec<f64>, usize, f64), String> {
    let size = f.len();
    let mut u = vec![0.0; size];
    let mut r = f.to_vec();
    let mut z = vec![0.0; size];
    let mut q = vec![0.0; size];
    let norm = dot(f, f).sqrt();
    let mut residual = if norm > 0.0 { 1.0 } else { 0.0 };
    let mut steps = 0;
    if norm > 0.0 {
        grid.precondition(cubes, &r, &mut z);
        let mut p = z.clone();
        let mut rz = dot(&r, &z);
        while steps < iterations {
            steps += 1;
            grid.levels[0].apply(cubes, &p, &mut q);
            let pq = dot(&p, &q);
            if !(pq > 0.0) {
                return Err("held".into());
            }
            let alpha = rz / pq;
            for i in 0..size {
                u[i] += alpha * p[i];
                r[i] -= alpha * q[i];
            }
            residual = dot(&r, &r).sqrt() / norm;
            if residual <= tolerance {
                break;
            }
            step(steps, residual);
            grid.precondition(cubes, &r, &mut z);
            let next = dot(&r, &z);
            let beta = next / rz;
            rz = next;
            for i in 0..size {
                p[i] = z[i] + beta * p[i];
            }
        }
    }
    Ok((u, steps, residual))
}

/// Stress at each element's corners from displacements `u` (m), averaged at each node by how full
/// each element is, Pa, six to a node: and which nodes are an element's.
fn stresses(cells: &Elements, ask: &Ask, cubes: &[Cube], level: &Level, u: &[f64]) -> (Vec<f64>, Vec<bool>) {
    let len = cells.body.len();
    let node_count = level.node_count();
    let h = ask.spacing * 1e-3;
    let mut stress = vec![0.0; 6 * node_count];
    let mut weight = vec![0.0; node_count];
    let mut used = vec![false; node_count];
    let warm = ask.temperatures.len() == len;
    for cell in 0..len {
        let body = cells.body[cell];
        if body == 0 {
            continue;
        }
        let material = &ask.materials[body as usize - 1];
        // Its own cube: its material's, or a layer's where it touches another solid.
        let element = level.elements[cell];
        let which = if element > 0 && !level.fine.is_empty() { level.fine[element as usize - 1].0 as usize } else { body as usize - 1 };
        let cube = &cubes[which];
        let corners = level.corners(cell);
        let mut ue = [0.0; 24];
        for (c, &node) in corners.iter().enumerate() {
            ue[3 * c..3 * c + 3].copy_from_slice(&u[3 * node..3 * node + 3]);
        }
        // A layer where solids touch says little of the stress of either, and counts for
        // little where a solid's own cells say more.
        let w = cells.share[cell] * if which >= ask.materials.len() { 1e-3 } else { 1.0 };
        // What it would grow by were nothing to hold it, which is no stress.
        let free = if warm { material.expansion * ask.temperatures[cell] as f64 } else { 0.0 };
        for (c, &node) in corners.iter().enumerate() {
            used[node] = true;
            let s = &cube.stress[c];
            for r in 0..6 {
                let v: f64 = (0..24).map(|j| s[r * 24 + j] * ue[j]).sum();
                stress[6 * node + r] += w * material.e * (v / h - free * cube.thermal_stress[r]);
            }
            weight[node] += w;
        }
    }
    for node in 0..node_count {
        if weight[node] > 0.0 {
            for r in 0..6 {
                stress[6 * node + r] /= weight[node];
            }
        }
    }
    (stress, used)
}

/// The study, from the elements already found, with `told` how far it has got (see
/// [`study_told`]).
pub fn study_cells_told(
    cells: &Elements, ask: &Ask, labels: Option<&mut [u16]>, nodes_out: Option<&mut [f32]>,
    followed: impl Fn(usize) -> f64, told: &dyn Fn(f64),
) -> Result<Report, String> {
    let n = ask.cells;
    let len = n[0] * n[1] * n[2];
    let h = ask.spacing * 1e-3;
    let mut report = Report::default();
    let thin = cells.across(n, ask.materials.len());
    report.bodies =
        (1..=ask.materials.len()).map(|b| Body { followed: followed(b), across: thin[b - 1], ..Body::default() }).collect();
    if let Some(labels) = labels {
        labels.copy_from_slice(&cells.body);
    }
    let Setup { cubes, fine } = Setup::new(cells, ask, &mut report, true)?;
    let node_count = fine.node_count();
    let node_at = |node: usize| node_position(ask, node);

    // Loads: each point's force to its element's nodes, by trilinear weights.
    let mut f = vec![0.0; 3 * node_count];
    for load in &ask.loads {
        if load.forces.len() != load.points.len() {
            return Err("each point of a load needs a force".into());
        }
        for (p, force) in load.points.chunks_exact(3).zip(load.forces.chunks_exact(3)) {
            let Some((cell, t)) = locate(cells, ask, p, load.body) else {
                report.missed += 1;
                continue;
            };
            for (c, &node) in fine.corners(cell).iter().enumerate() {
                let w: f64 = (0..3).map(|a| if c >> a & 1 == 1 { t[a] } else { 1.0 - t[a] }).product();
                for d in 0..3 {
                    f[3 * node + d] += w * force[d];
                }
            }
            for d in 0..3 {
                report.applied[d] += force[d];
            }
        }
    }
    // Gravity, or an acceleration: each element's weight shared among its corners.
    if ask.acceleration.iter().any(|&a| a != 0.0) {
        for cell in 0..len {
            if cells.body[cell] == 0 {
                continue;
            }
            let mass = cells.density[cell] * h * h * h;
            for &node in &fine.corners(cell) {
                for d in 0..3 {
                    f[3 * node + d] += mass * ask.acceleration[d] / 8.0;
                }
            }
            for d in 0..3 {
                report.applied[d] += mass * ask.acceleration[d];
            }
        }
    }

    // What nothing holds: elements that reach no held node through the nodes they share.
    let setup = Setup { cubes, fine };
    report.unheld = setup.unheld(cells, ask.materials.len());
    for (b, body) in report.bodies.iter_mut().enumerate() {
        body.held = !report.unheld.contains(&(b + 1)) && body.elements > 0;
    }
    if !report.unheld.is_empty() {
        return Ok(report);
    }
    let Setup { mut cubes, mut fine } = setup;
    if fine.fine.is_empty() {
        return Err("there is nothing to study".into());
    }
    let not_held = "The parts are not held firmly: add fixtures so that they can neither slide nor turn.";
    if !ask.temperatures.is_empty() && ask.temperatures.len() != len {
        return Err("the temperatures are not one to a cell".into());
    }

    // Where solids touch other than bonded: a layer of cells whose stiffness is what holds them,
    // all of it to begin with, none where they come apart, and only across the layer where they
    // slide. Each frictionless direction a cube of its own, the directions rounded to share them.
    let (layers, pairs) = layers(cells, ask);
    let materials = ask.materials.len();
    let mut open = vec![false; layers.len()];
    let mut closed = Vec::with_capacity(layers.len());
    if !layers.is_empty() {
        cubes.push(Cube::plain([[0.0; 6]; 6]));
        let mut slides: std::collections::HashMap<[i32; 3], u16> = std::collections::HashMap::new();
        for layer in &layers {
            closed.push(match layer.kind {
                Touch::Frictionless => {
                    let key = layer.normal.map(|v| (v * 40.0).round() as i32);
                    *slides.entry(key).or_insert_with(|| {
                        let size = key.iter().map(|&v| (v * v) as f64).sum::<f64>().sqrt();
                        cubes.push(Cube::plain(across(key.map(|v| v as f64 / size))));
                        (cubes.len() - 1) as u16
                    })
                }
                _ => cells.body[layer.cell] - 1,
            });
        }
    }
    let gap = materials as u16;
    // Which cells have come apart, for finding what nothing holds.
    let mut apart = vec![false; if layers.is_empty() { 0 } else { len }];

    let mut furthest = 0.0f64;
    let mut found: Option<(Vec<f64>, Vec<f64>, Multigrid)> = None;
    let mut rounds = 0;
    let mut settled = true;
    loop {
        rounds += 1;
        for (index, layer) in layers.iter().enumerate() {
            let element = fine.elements[layer.cell] as usize - 1;
            fine.fine[element].0 = if open[index] { gap } else { closed[index] };
            apart[layer.cell] = open[index];
        }
        // A solid held only through contacts that have come apart has come away.
        if open.iter().any(|&o| o) {
            let check = Setup { cubes, fine };
            let away = check.unheld_apart(cells, materials, &apart);
            Setup { cubes, fine } = check;
            if !away.is_empty() {
                report.separated = away.clone();
                report.unheld = away;
                for (b, body) in report.bodies.iter_mut().enumerate() {
                    body.held = !report.unheld.contains(&(b + 1)) && body.elements > 0;
                }
                if let Some((_, _, grid)) = found.take() {
                    Grids::keep(grid, fine.free.clone(), &cubes);
                }
                break;
            }
        }
        // Warmth: each element pushes its corners out by what holding it would take.
        let mut f = f.clone();
        if !ask.temperatures.is_empty() {
            for cell in 0..len {
                let element = fine.elements[cell];
                let warmer = ask.temperatures[cell] as f64;
                if element == 0 || warmer == 0.0 {
                    continue;
                }
                let cube = &cubes[fine.fine[element as usize - 1].0 as usize];
                let push = cells.thermal[cell] * warmer * h * h;
                for (c, &node) in fine.corners(cell).iter().enumerate() {
                    for d in 0..3 {
                        f[3 * node + d] += push * cube.thermal[3 * c + d];
                    }
                }
            }
        }
        let mut grid = match Grids::take(&fine, &cubes) {
            Some(grid) => grid,
            None => Setup::multigrid(fine.clone(), &cubes).map_err(|why| if why == "held" { not_held.to_string() } else { why })?,
        };
        report.levels = grid.levels.len();
        if rounds == 1 {
            told(LEVELED);
        }

        // Conjugate gradients.
        let put = f.clone();
        for node in 0..node_count {
            for d in 0..3 {
                if !grid.levels[0].free[node][d] {
                    f[3 * node + d] = 0.0;
                }
            }
        }
        let (u, steps, residual) = conjugate_gradients(&mut grid, &cubes, &f, ask.tolerance, ask.iterations, &mut |steps, residual| {
            // The residual falls by about as many times at each step, so how far it has
            // fallen of how far it has to is how far the steps have got: but for the first
            // few, which hardly move it, so that the share of the fall runs behind the share
            // of the steps early on and is raised to a power under one to make it up. It is
            // not steady, and what is told never goes back.
            if residual > 0.0 && ask.tolerance > 0.0 && ask.tolerance < 1.0 {
                let fallen = ((1.0 / residual).ln() / (1.0 / ask.tolerance).ln()).clamp(0.0, 1.0);
                let by_steps = steps as f64 / ask.iterations.max(1) as f64;
                furthest = furthest.max(fallen.powf(0.75).max(by_steps));
                told(LEVELED + (SOLVED - LEVELED) * furthest);
            }
        })
        .map_err(|why| if why == "held" { not_held.to_string() } else { why })?;
        report.iterations += steps;
        report.residual = residual;
        report.converged = residual <= ask.tolerance;

        // Which layers are pulled apart, and which of those apart are pressed together again:
        // by the stress across each at its middle, or for one apart how far its sides have
        // come together, past what warmth alone would make of it.
        let mut changed = false;
        let middle = strains(&gradients([0.0; 3]).0);
        for (index, layer) in layers.iter().enumerate() {
            let corners = fine.corners(layer.cell);
            let mut strain = [0.0; 6];
            for (c, &node) in corners.iter().enumerate() {
                for d in 0..3 {
                    for r in 0..6 {
                        strain[r] += middle[3 * c + d][r] * u[3 * node + d] / h;
                    }
                }
            }
            let body = cells.body[layer.cell] as usize;
            let warmer = if ask.temperatures.is_empty() { 0.0 } else { ask.temperatures[layer.cell] as f64 };
            let free = ask.materials[body - 1].expansion * warmer;
            for r in 0..3 {
                strain[r] -= free;
            }
            let n = layer.normal;
            let a = [n[0] * n[0], n[1] * n[1], n[2] * n[2], n[1] * n[2], n[0] * n[2], n[0] * n[1]];
            let across: f64 = (0..6).map(|r| a[r] * strain[r]).sum();
            let now = if open[index] {
                across > 1e-12
            } else {
                // The stress across it, per unit modulus.
                let d = if layer.kind == Touch::Frictionless { None } else { Some(elasticity(ask.materials[body - 1].nu)) };
                let pull = match d {
                    None => across,
                    Some(d) => {
                        let sigma = times(&d, &strain);
                        (0..6).map(|r| a[r] * sigma[r]).sum::<f64>()
                    }
                };
                pull > 1e-12
            };
            if now != open[index] {
                open[index] = now;
                changed = true;
            }
        }
        // The round before's levels are kept too: the next study of these parts begins, as
        // this one did, with every contact closed.
        if let Some((_, _, before)) = found.replace((u, put, grid)) {
            Grids::keep(before, fine.free.clone(), &cubes);
        }
        if !changed {
            break;
        }
        if rounds >= 30 {
            settled = false;
            break;
        }
    }
    report.rounds = rounds;
    report.settled = settled;
    report.contacts = pairs
        .iter()
        .enumerate()
        .map(|(p, &(a, b, _))| Touched {
            a,
            b,
            cells: layers.iter().filter(|l| l.pair == p).count(),
            open: layers.iter().zip(&open).filter(|(l, o)| l.pair == p && **o).count(),
        })
        .collect();
    let Some((u, put, grid)) = found else { return Ok(report) };
    told(SOLVED);

    // What the fixtures push back with: K u − f where they hold, K taken whole.
    let whole = Level {
        n,
        elements: grid.levels[0].elements.clone(),
        fine: grid.levels[0].fine.clone(),
        mass: Vec::new(),
        shift: 0.0,
        coarse: Vec::new(),
        smooth: Vec::new(),
        ease: 0.5,
        free: vec![[true; 3]; node_count],
    };
    let size = 3 * node_count;
    let mut ku = vec![0.0; size];
    whole.apply(&cubes, &u, &mut ku);
    let held = &grid.levels[0].free;
    for node in 0..node_count {
        for d in 0..3 {
            if !held[node][d] {
                // What was put on a held node goes straight into the fixture.
                report.reaction[d] += ku[3 * node + d] - put[3 * node + d];
            }
        }
    }

    // Stress at each element's corners, averaged at each node by how full each element is.
    let (stress, used) = stresses(cells, ask, &cubes, &grid.levels[0], &u);

    // Each solid's largest stress and displacement, at the nodes of its elements.
    let vm: Vec<f64> = (0..node_count).map(|node| von_mises(&stress[6 * node..6 * node + 6])).collect();
    let pulled: Vec<f64> = (0..node_count).map(|node| largest_principal(&stress[6 * node..6 * node + 6])).collect();
    let moved = |node: usize| (u[3 * node].powi(2) + u[3 * node + 1].powi(2) + u[3 * node + 2].powi(2)).sqrt() * 1e3;
    for cell in 0..len {
        let body = cells.body[cell];
        if body == 0 {
            continue;
        }
        let entry = &mut report.bodies[body as usize - 1];
        for &node in &grid.levels[0].corners(cell) {
            let s = vm[node] * 1e-6;
            entry.max_stress = Some(entry.max_stress.map_or(s, |m| m.max(s)));
            let p = pulled[node] * 1e-6;
            entry.max_principal = Some(entry.max_principal.map_or(p, |m| m.max(p)));
            let d = moved(node);
            entry.max_displacement = Some(entry.max_displacement.map_or(d, |m| m.max(d)));
        }
    }
    for (body, material) in report.bodies.iter_mut().zip(&ask.materials) {
        if material.yields > 0.0 {
            // A brittle solid breaks where it is pulled hardest, however hard it is squeezed.
            let judged = if material.brittle { body.max_principal } else { body.max_stress };
            body.min_safety = judged.map(|s| if s > 0.0 { material.yields * 1e-6 / s } else { f64::INFINITY });
        }
    }
    for node in (0..node_count).filter(|&node| used[node]) {
        let s = vm[node] * 1e-6;
        if report.max_stress.is_none_or(|m| s > m) {
            report.max_stress = Some(s);
            report.max_stress_at = Some(node_at(node));
        }
        if report.min_stress.is_none_or(|m| s < m) {
            report.min_stress = Some(s);
            report.min_stress_at = Some(node_at(node));
        }
        let d = moved(node);
        if report.max_displacement.is_none_or(|m| d > m) {
            report.max_displacement = Some(d);
            report.max_displacement_at = Some(node_at(node));
        }
    }

    if let Some(out) = nodes_out {
        for node in 0..node_count {
            let slot = &mut out[PER_NODE * node..PER_NODE * node + PER_NODE];
            if !used[node] {
                slot.fill(f32::NAN);
                continue;
            }
            for d in 0..3 {
                slot[d] = (u[3 * node + d] * 1e3) as f32;
            }
            for r in 0..6 {
                slot[3 + r] = (stress[6 * node + r] * 1e-6) as f32;
            }
        }
    }
    Grids::keep(grid, fine.free, &cubes);
    Ok(report)
}

pub mod dynamics;

#[cfg(test)]
mod tests;
