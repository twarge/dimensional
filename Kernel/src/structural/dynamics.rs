// SPDX-License-Identifier: Apache-2.0

//! How parts move when they ring, are struck, are shaken or are dropped, on the static study's
//! grid of cubes: their modes; a shock that comes in through what holds them; random vibration
//! that comes in the same way; and a fall onto a hard floor.
//!
//! The first three rest on the modes. Each mode is an oscillator of its own, driven by the base's
//! acceleration as much as the mode's participation says; a shock is the sum of their responses
//! in time, worked out exactly for an acceleration that runs straight between samples, and random
//! vibration the sum of their responses' spectra, cross-terms and all. Modes above those found
//! answer the base as if it stood still: what the parts would do under the acceleration held
//! steady, less what the modes found already give of it, is added as one more "mode" that follows
//! the base's acceleration itself (the missing-mass correction).
//!
//! A drop is its own: the parts move freely onto a floor nothing gets through, stepped in time
//! explicitly (see `drop.rs`).
//!
//! What comes back is a report, and numbers for each node that is an element's, in the order of
//! the nodes: `fields` sets of [`PER_NODE`] numbers each (a mode's or a moment's displacement in
//! mm and stress in MPa), then `extra` numbers for each node.

use serde::{Deserialize, Serialize};
use springrep::topo::Brep;

use super::{Ask, Body, Cube, Elements, Level, PER_NODE, Report, Setup, conjugate_gradients, node_position, stresses, von_mises};

mod drop;
mod eigen;
mod heat;
mod modes;
#[cfg(test)]
mod tests;

use modes::Modal;

/// Standard gravity, m/s².
pub const G: f64 = 9.80665;

#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Analysis {
    Modes,
    Shock,
    Vibration,
    Drop,
}

/// The shape of a shock's pulse of acceleration.
#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub enum Shape {
    HalfSine,
    Haversine,
    /// Rising evenly to its peak and dropping at once: a terminal-peak sawtooth.
    Sawtooth,
    /// Rising and falling over a tenth of it each, flat between.
    Trapezoid,
    Square,
}

#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Pulse {
    pub shape: Shape,
    /// m/s².
    pub peak: f64,
    /// s.
    pub duration: f64,
}

impl Pulse {
    /// The base's acceleration at `t`, m/s².
    pub fn at(&self, t: f64) -> f64 {
        let s = t / self.duration;
        if !(0.0..=1.0).contains(&s) {
            return 0.0;
        }
        self.peak
            * match self.shape {
                Shape::HalfSine => (std::f64::consts::PI * s).sin(),
                Shape::Haversine => 0.5 * (1.0 - (2.0 * std::f64::consts::PI * s).cos()),
                Shape::Sawtooth => s,
                Shape::Trapezoid => (s / 0.1).min(1.0).min((1.0 - s) / 0.1),
                Shape::Square => 1.0,
            }
    }
}

/// A fall onto a floor.
#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Fall {
    /// How fast the parts are going when they reach the floor, m/s.
    pub speed: f64,
    /// The way they go, towards the floor.
    pub down: [f64; 3],
    /// How long to follow them for, s; nothing for until they have left the floor a while.
    #[serde(default)]
    pub duration: f64,
    /// How many moments of it to keep, to be played back.
    #[serde(default = "frames")]
    pub frames: usize,
}

fn frames() -> usize {
    40
}

fn ten() -> usize {
    10
}

fn damping() -> f64 {
    0.02
}

fn upward() -> [f64; 3] {
    [0.0, 0.0, 1.0]
}

/// What to study: the static study's grid, materials and fixtures, and what moves them.
#[derive(Deserialize)]
pub struct DynamicAsk {
    #[serde(flatten)]
    pub base: Ask,
    pub analysis: Analysis,
    /// How many modes to find.
    #[serde(default = "ten")]
    pub modes: usize,
    /// The share of critical damping added to each mode, for joints, mounts and air, over
    /// what its materials lose.
    #[serde(default = "damping")]
    pub damping: f64,
    /// The way the base moves, for a shock or vibration.
    #[serde(default = "upward")]
    pub direction: [f64; 3],
    #[serde(default)]
    pub pulse: Option<Pulse>,
    /// A shock response spectrum instead of a pulse: (Hz, m/s²), the peak acceleration an
    /// oscillator of each frequency reaches.
    #[serde(default)]
    pub spectrum: Vec<[f64; 2]>,
    /// The base's acceleration spectral density: (Hz, (m/s²)²/Hz).
    #[serde(default)]
    pub psd: Vec<[f64; 2]>,
    #[serde(default)]
    pub fall: Option<Fall>,
    /// How warm the parts are, K.
    #[serde(default = "room")]
    pub temperature: f64,
    /// Each material's stiffness and loss at each frequency, at that temperature: (Hz, E′/E, η),
    /// rising in frequency. A plastic's; none for what is as stiff and lossy at every frequency.
    #[serde(default)]
    pub dynamic: Vec<Vec<[f64; 3]>>,
}

fn room() -> f64 {
    heat::ROOM
}

/// A material's stiffness over its Young's modulus and its loss factor at `hz`: from its table,
/// log–log between the frequencies it gives and as at the end beyond them, or else as it is.
fn dynamic_at(table: Option<&Vec<[f64; 3]>>, material: &super::Material, hz: f64) -> (f64, f64) {
    let Some(table) = table.filter(|t| t.len() >= 2 && t.iter().all(|r| r[0] > 0.0 && r[1] > 0.0 && r[2] > 0.0)) else {
        return (1.0, material.loss.max(0.0));
    };
    let last = table.len() - 1;
    if hz <= table[0][0] {
        return (table[0][1], table[0][2]);
    }
    if hz >= table[last][0] {
        return (table[last][1], table[last][2]);
    }
    let i = table.partition_point(|r| r[0] <= hz).clamp(1, last);
    let (a, b) = (table[i - 1], table[i]);
    let t = (hz.ln() - a[0].ln()) / (b[0].ln() - a[0].ln());
    ((a[1].ln() + t * (b[1].ln() - a[1].ln())).exp(), (a[2].ln() + t * (b[2].ln() - a[2].ln())).exp())
}

#[derive(Serialize, Default, Clone, Debug)]
pub struct Mode {
    /// Hz.
    pub frequency: f64,
    /// Γ along x, y and z: how much the base moving that way drives it, √kg.
    pub participation: [f64; 3],
    /// Γ², kg.
    #[serde(rename = "effectiveMass")]
    pub effective_mass: [f64; 3],
    /// Of the mass the base moves.
    pub share: [f64; 3],
    /// Whether it bends nothing: a part not held, moving whole.
    pub rigid: bool,
    /// The share of the strain energy it stores in each part, in the order of the materials:
    /// what its damping is made of, each part's material losing its own share of it.
    pub strain: Vec<f64>,
    /// The loss factor its materials give it, each part's as much as it strains that part: the
    /// modal strain energy method. Its damping is half this and `thermoelastic`, and what is
    /// added.
    pub loss: f64,
    /// The loss factor of the heat that flows, as it rings, from what it squeezes to what it
    /// stretches.
    pub thermoelastic: f64,
    /// Hz, as the modes are solved: every material as stiff as its Young's modulus says. A
    /// plastic is stiffer strained faster, and `frequency` is where the mode rings with each
    /// material as stiff as it is there.
    pub solved: f64,
}

/// A moment of a shock or a drop.
#[derive(Serialize, Default, Clone, Debug)]
pub struct Frame {
    /// s.
    pub time: f64,
    /// For a shock: how much of each field the moment is (each mode's coordinate, and the
    /// missing mass's share, which is the base's acceleration reversed).
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub coordinates: Vec<f64>,
    /// For a shock: each mode's coordinate's acceleration, 1/s² × √kg·m.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub accelerations: Vec<f64>,
    /// The base's acceleration then, m/s²; for a drop, what the floor pushes with, N.
    pub base: f64,
}

#[derive(Serialize, Default, Clone, Debug)]
pub struct DynamicBody {
    pub elements: usize,
    pub followed: f64,
    pub held: bool,
    /// How many cells across it is where it is thin (see [`Elements::across`]).
    pub across: f64,
    /// The largest von Mises stress at its nodes, MPa: over the whole of a shock or drop, three
    /// standard deviations of a vibration.
    #[serde(rename = "maxStress")]
    pub max_stress: Option<f64>,
    /// mm: the furthest it goes, or a vibration's standard deviation.
    #[serde(rename = "maxDisplacement")]
    pub max_displacement: Option<f64>,
    #[serde(rename = "minSafety")]
    pub min_safety: Option<f64>,
    /// g: the most it is shaken, or a vibration's standard deviation.
    #[serde(rename = "maxAcceleration")]
    pub max_acceleration: Option<f64>,
    /// A vibration's von Mises stress, one standard deviation, MPa.
    #[serde(rename = "rmsStress")]
    pub rms_stress: Option<f64>,
}

#[derive(Serialize, Default, Debug)]
pub struct DynamicReport {
    pub bodies: Vec<DynamicBody>,
    /// The nodes that are an element's, which the numbers go by.
    pub used: usize,
    pub fields: usize,
    pub extra: usize,
    pub modes: Vec<Mode>,
    /// Rigid motions of parts nothing holds, left out of the modes.
    pub rigid: usize,
    /// kg of the parts that move: all but what the fixtures hold.
    #[serde(rename = "movingMass")]
    pub moving_mass: f64,
    /// kg of all the parts, held or not.
    pub mass: f64,
    pub iterations: usize,
    pub residual: f64,
    pub converged: bool,
    /// Whether the modes were those another study of the same parts, held the same way, found.
    pub reused: bool,
    pub levels: usize,
    pub unheld: Vec<usize>,
    pub held: usize,
    pub missed: usize,
    pub frames: Vec<Frame>,
    /// The moment the largest stress is reached.
    pub peak: Option<Frame>,
    #[serde(rename = "maxStress")]
    pub max_stress: Option<f64>,
    #[serde(rename = "maxStressAt")]
    pub max_stress_at: Option<[f64; 3]>,
    #[serde(rename = "maxDisplacement")]
    pub max_displacement: Option<f64>,
    #[serde(rename = "maxDisplacementAt")]
    pub max_displacement_at: Option<[f64; 3]>,
    #[serde(rename = "maxAcceleration")]
    pub max_acceleration: Option<f64>,
    #[serde(rename = "maxAccelerationAt")]
    pub max_acceleration_at: Option<[f64; 3]>,
    /// A step in time, s, how many were taken, and how long was followed.
    pub step: f64,
    pub steps: usize,
    pub duration: f64,
    /// A vibration's input, g RMS, and its spectrum and the response's where the parts are
    /// shaken most, (Hz, g²/Hz).
    #[serde(rename = "inputRms")]
    pub input_rms: f64,
    pub input: Vec<[f64; 2]>,
    pub response: Vec<[f64; 2]>,
    /// Miles's equation for the mode the base drives most, g RMS: √(π/2 f Q PSD(f)).
    pub miles: Option<f64>,
    /// Which mode that is, from 0.
    #[serde(rename = "milesMode")]
    pub miles_mode: Option<usize>,
    /// A drop: how fast the parts hit the floor, m/s; when they touched it and left, s; the
    /// most the floor pushed with, N; how hard it slowed them on average while they touched it,
    /// g, which is what a drop's g usually means (the most it pushed with, over their weight, is
    /// the front of the wave it sends up them, and far more); how fast they leave.
    pub speed: f64,
    pub contact: Option<[f64; 2]>,
    #[serde(rename = "peakForce")]
    pub peak_force: f64,
    pub deceleration: f64,
    pub rebound: f64,
    /// J: the parts' energy as they reach the floor, and at the end moving and strained.
    pub energy: [f64; 3],
    /// (s, N): what the floor pushed with.
    pub force: Vec<[f64; 2]>,
}

const CUT: f64 = 0.02;

/// Works out what `ask` asks of `solids`. Writes which solid each cell's element is counted as
/// into `labels`; gives back the report and each used node's numbers (see the module's notes).
/// What the solids fill of the grid is kept by their `ids`, as the static study's is.
pub fn study_told(
    solids: &[&Brep], ids: &[u64], ask: &DynamicAsk, labels: Option<&mut [u16]>, told: &dyn Fn(f64),
) -> Result<(DynamicReport, Vec<f32>), String> {
    told(0.0);
    let base = &ask.base;
    let len = base.len().ok_or("the grid is too large")?;
    if base.materials.len() != solids.len() {
        return Err("each solid needs a material".into());
    }
    for m in &base.materials {
        if !(m.e > 0.0) || !(m.nu > -0.99 && m.nu < 0.49) {
            return Err("a material needs a stiffness, and a Poisson's ratio below a half".into());
        }
        if !(m.density > 0.0) {
            return Err("a material needs a density for its parts to have mass".into());
        }
    }
    let mix = crate::thermal::kept::mix(solids, ids, base.origin, base.spacing, base.cells, base.samples)?;
    let cells = Elements::new(&mix, base, len);
    told(CUT);
    let out = study_cells_told(&cells, ask, labels, |body| mix.followed(body).1, told)?;
    told(1.0);
    Ok(out)
}

/// [`study_told`], from the elements already found.
pub fn study_cells_told(
    cells: &Elements, ask: &DynamicAsk, labels: Option<&mut [u16]>, followed: impl Fn(usize) -> f64, told: &dyn Fn(f64),
) -> Result<(DynamicReport, Vec<f32>), String> {
    let base = &ask.base;
    let mut counts = Report::default();
    let thin = cells.across(base.cells, base.materials.len());
    counts.bodies =
        (1..=base.materials.len()).map(|b| Body { followed: followed(b), across: thin[b - 1], ..Body::default() }).collect();
    if let Some(labels) = labels {
        labels.copy_from_slice(&cells.body);
    }
    let mut report = DynamicReport::default();
    let values = match ask.analysis {
        Analysis::Drop => drop::fall(cells, ask, &mut counts, &mut report, told)?,
        _ => modal_study(cells, ask, &mut counts, &mut report, told)?,
    };
    report.held = counts.held;
    report.missed = counts.missed;
    if report.levels == 0 {
        report.levels = counts.levels;
    }
    if report.bodies.len() != counts.bodies.len() {
        report.bodies = vec![DynamicBody::default(); counts.bodies.len()];
    }
    for (out, counted) in report.bodies.iter_mut().zip(&counts.bodies) {
        out.elements = counted.elements;
        out.followed = counted.followed;
        out.held = counted.held;
        out.across = counted.across;
    }
    Ok((report, values))
}

/// The nodes that are an element's corner, in order.
fn used_nodes(cells: &Elements, ask: &Ask) -> Vec<usize> {
    let n = ask.cells;
    let mx = n[0] + 1;
    let my = n[1] + 1;
    let mut used = vec![false; mx * my * (n[2] + 1)];
    for cell in 0..cells.body.len() {
        if cells.body[cell] == 0 {
            continue;
        }
        let (x, y, z) = (cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1]));
        let at = x + mx * (y + my * z);
        for corner in [0, 1, mx, mx + 1, mx * my, mx * my + 1, mx * my + mx, mx * my + mx + 1] {
            used[at + corner] = true;
        }
    }
    used.iter().enumerate().filter(|(_, u)| **u).map(|(i, _)| i).collect()
}

/// Each solid's nodes: for each used node, the solids of the elements it is a corner of, as a
/// bit set (the first 64 solids).
fn node_bodies(cells: &Elements, ask: &Ask, used: &[usize]) -> Vec<u64> {
    let n = ask.cells;
    let mx = n[0] + 1;
    let my = n[1] + 1;
    let mut place = std::collections::HashMap::with_capacity(used.len());
    for (i, &node) in used.iter().enumerate() {
        place.insert(node, i);
    }
    let mut out = vec![0u64; used.len()];
    for cell in 0..cells.body.len() {
        let body = cells.body[cell];
        if body == 0 {
            continue;
        }
        let (x, y, z) = (cell % n[0], cell / n[0] % n[1], cell / (n[0] * n[1]));
        let at = x + mx * (y + my * z);
        for corner in [0, 1, mx, mx + 1, mx * my, mx * my + 1, mx * my + mx, mx * my + mx + 1] {
            if let Some(&i) = place.get(&(at + corner)) {
                out[i] |= 1u64 << ((body as usize - 1).min(63));
            }
        }
    }
    out
}

/// Appends `u` (m) and `stress` (Pa) at the used nodes, nine numbers each, in mm and MPa.
fn pack(out: &mut Vec<f32>, used: &[usize], u: &[f64], stress: &[f64]) {
    for &n in used {
        for d in 0..3 {
            out.push((u[3 * n + d] * 1e3) as f32);
        }
        for r in 0..6 {
            out.push((stress[6 * n + r] * 1e-6) as f32);
        }
    }
}

/// `v` made a unit vector, or a message saying it needs a way.
fn unit(v: [f64; 3], what: &str) -> Result<[f64; 3], String> {
    let length = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    if !(length > 0.0) || !length.is_finite() {
        return Err(format!("{what} needs a direction"));
    }
    Ok([v[0] / length, v[1] / length, v[2] / length])
}

/// `table`'s value at `f`, between its points on a log-log scale, and its first or last
/// beyond them. Points are (x, y) with x rising.
pub fn interpolate(table: &[[f64; 2]], f: f64) -> f64 {
    let Some(first) = table.first() else { return 0.0 };
    let last = table[table.len() - 1];
    if f <= first[0] {
        return first[1];
    }
    if f >= last[0] {
        return last[1];
    }
    for pair in table.windows(2) {
        let ([f0, y0], [f1, y1]) = (pair[0], pair[1]);
        if f >= f0 && f <= f1 {
            if y0 <= 0.0 || y1 <= 0.0 || f0 <= 0.0 {
                let t = (f - f0) / (f1 - f0).max(1e-300);
                return y0 + t * (y1 - y0);
            }
            let t = (f / f0).ln() / (f1 / f0).ln();
            return (y0.ln() + t * (y1 / y0).ln()).exp();
        }
    }
    last[1]
}

fn check_table(table: &[[f64; 2]], what: &str) -> Result<(), String> {
    if table.len() < 2 {
        return Err(format!("{what} needs two points at least"));
    }
    if table.iter().any(|p| !(p[0] > 0.0) || !(p[1] >= 0.0) || !p[0].is_finite() || !p[1].is_finite())
        || table.windows(2).any(|w| !(w[1][0] > w[0][0]))
    {
        return Err(format!("{what} goes up in frequency, each point above nothing"));
    }
    Ok(())
}

// MARK: Modes, a shock and vibration

/// A mode's coefficients for one step of an oscillator of unit mass, ω and ζ, driven by a force
/// that runs straight between samples Δt apart: q and q̇ next from q, q̇ and the force now and
/// next, exactly (Chopra, Dynamics of Structures, table 5.2.1).
pub(crate) fn stepping(omega: f64, zeta: f64, dt: f64) -> [f64; 8] {
    let k = omega * omega;
    let root = (1.0 - zeta * zeta).sqrt();
    let wd = omega * root;
    let e = (-zeta * omega * dt).exp();
    let (s, c) = (wd * dt).sin_cos();
    let r = zeta / root;
    let a = e * (r * s + c);
    let b = e * s / wd;
    let cc = (2.0 * zeta / (omega * dt) + e * (((1.0 - 2.0 * zeta * zeta) / (wd * dt) - r) * s - (1.0 + 2.0 * zeta / (omega * dt)) * c)) / k;
    let d = (1.0 - 2.0 * zeta / (omega * dt) + e * ((2.0 * zeta * zeta - 1.0) / (wd * dt) * s + 2.0 * zeta / (omega * dt) * c)) / k;
    let a2 = -e * omega / root * s;
    let b2 = e * (c - r * s);
    let c2 = (-1.0 / dt + e * ((omega / root + zeta / (dt * root)) * s + c / dt)) / k;
    let d2 = (1.0 - e * (r * s + c)) / (k * dt);
    [a, b, cc, d, a2, b2, c2, d2]
}

/// The strain energy `u` stores in each part, as a share of it all: ½ uᵀ K u element by element,
/// each element's to the part it is of.
fn strain_shares(cells: &Elements, base: &Ask, cubes: &[Cube], level: &Level, u: &[f64]) -> Vec<f64> {
    let h = base.spacing * 1e-3;
    let mut energy = vec![0.0; base.materials.len()];
    for cell in 0..cells.body.len() {
        let body = cells.body[cell] as usize;
        if body == 0 {
            continue;
        }
        let k = &cubes[body - 1].k;
        let mut ue = [0.0; 24];
        for (c, &node) in level.corners(cell).iter().enumerate() {
            ue[3 * c..3 * c + 3].copy_from_slice(&u[3 * node..3 * node + 3]);
        }
        let mut twice = 0.0;
        for i in 0..24 {
            let row: f64 = (0..24).map(|j| k[i * 24 + j] * ue[j]).sum();
            twice += ue[i] * row;
        }
        energy[body - 1] += 0.5 * cells.stiffness[cell] * h * twice;
    }
    let total: f64 = energy.iter().sum();
    if total > 0.0 {
        energy.iter_mut().for_each(|e| *e /= total);
    }
    energy
}

fn modal_study(
    cells: &Elements, ask: &DynamicAsk, counts: &mut Report, report: &mut DynamicReport, told: &dyn Fn(f64),
) -> Result<Vec<f32>, String> {
    let base = &ask.base;
    let driven = ask.analysis != Analysis::Modes;
    let setup = Setup::new(cells, base, counts, true)?;
    if driven {
        // A shock or a vibration comes in through what holds the parts.
        counts.unheld = setup.unheld(cells, base.materials.len());
        for (b, body) in counts.bodies.iter_mut().enumerate() {
            body.held = !counts.unheld.contains(&(b + 1)) && body.elements > 0;
        }
        if !counts.unheld.is_empty() {
            report.unheld = counts.unheld.clone();
            return Ok(Vec::new());
        }
    } else {
        let unheld = setup.unheld(cells, base.materials.len());
        for (b, body) in counts.bodies.iter_mut().enumerate() {
            body.held = !unheld.contains(&(b + 1)) && body.elements > 0;
        }
        report.unheld = unheld;
    }
    // The share of the ring the modes fill, the rest being what is made of them: where heat flows
    // in them, what it loses, a solve of the heat equation for each mode that takes as long, all
    // told, as a sixth of finding them; and the shaking or the shock.
    let warms = ask.temperature > 0.0
        && base.materials.iter().any(|m| m.expansion != 0.0 && m.conductivity > 0.0 && m.heat > 0.0);
    let found_share = match (driven, warms) {
        (false, false) => 0.95,
        (false, true) => 0.82,
        (true, false) => 0.75,
        (true, true) => 0.65,
    };
    let lost_share = if driven { 0.75 } else { 0.97 };
    let want = ask.modes.clamp(1, 60);
    let mut modal = Modal::find(cells, base, setup, want, counts, &mut |share| told(CUT + (found_share - CUT) * share))?;
    report.iterations = modal.found.iterations;
    report.residual = modal.found.residual;
    report.converged = modal.found.converged;
    report.reused = modal.reused;
    report.levels = modal.grid.levels.len();
    report.rigid = modal.rigid;
    let node_count = modal.grid.levels[0].node_count();
    let size = 3 * node_count;
    let used = used_nodes(cells, base);
    report.used = used.len();
    let count = modal.found.values.len();

    // How much each mode is driven along x, y and z, and the mass the base moves.
    let mut moving = [0.0; 3];
    for t in 0..size {
        moving[t % 3] += modal.mass[t];
    }
    report.moving_mass = moving[0].max(moving[1]).max(moving[2]);
    for (value, vector) in modal.found.values.iter().zip(&modal.found.vectors) {
        let mut gamma = [0.0; 3];
        for t in 0..size {
            gamma[t % 3] += vector[t] * modal.mass[t];
        }
        let rigid = *value < 1e-9 * modal.scale;
        report.modes.push(Mode {
            frequency: if rigid { 0.0 } else { value.max(0.0).sqrt() / (2.0 * std::f64::consts::PI) },
            participation: gamma,
            effective_mass: gamma.map(|g| g * g),
            share: std::array::from_fn(|d| if moving[d] > 0.0 { gamma[d] * gamma[d] / moving[d] } else { 0.0 }),
            rigid,
            strain: if rigid { vec![0.0; base.materials.len()] } else { strain_shares(cells, base, &modal.cubes, &modal.grid.levels[0], vector) },
            loss: 0.0,
            thermoelastic: 0.0,
            solved: 0.0,
        });
    }
    // Each mode as stiff and as lossy as its materials are at its own frequency: its strain
    // energy in each scales as that material's stiffness, so its frequency squared as the sum
    // (Rayleigh's quotient, its shape kept), found again until it holds.
    let heat = heat::Heat::new(cells, base, &modal.grid.levels[0], ask.temperature);
    let mut stiffened = vec![1.0; report.modes.len()];
    for (i, mode) in report.modes.iter_mut().enumerate() {
        mode.solved = mode.frequency;
        let at = |hz: f64| -> (f64, f64) {
            let (mut stiffness, mut lost) = (0.0, 0.0);
            for (b, (share, m)) in mode.strain.iter().zip(&base.materials).enumerate() {
                let (storage, loss) = dynamic_at(ask.dynamic.get(b), m, hz);
                stiffness += share * storage;
                lost += share * storage * loss;
            }
            (stiffness, lost)
        };
        if !mode.rigid && mode.frequency > 0.0 {
            let mut hz = mode.frequency;
            for _ in 0..100 {
                let next = mode.solved * at(hz).0.max(1e-12).sqrt();
                let done = (next - hz).abs() <= 1e-12 * hz;
                hz = next;
                if done {
                    break;
                }
            }
            let (stiffness, lost) = at(hz);
            mode.frequency = hz;
            if stiffness > 0.0 {
                stiffened[i] = stiffness;
                mode.loss = lost / stiffness;
            }
        } else {
            mode.loss = mode.strain.iter().zip(&base.materials).map(|(share, m)| share * m.loss.max(0.0)).sum();
        }
    }
    // What heat flowing in each mode loses: each mode a solve of its own, on a thread of its own,
    // as many at once as there are cores to spare.
    if let Some(heat) = &heat {
        let (level, cubes) = (&modal.grid.levels[0], &modal.cubes);
        let jobs: Vec<(usize, f64)> = report
            .modes
            .iter()
            .enumerate()
            .filter(|(_, m)| !m.rigid)
            .map(|(i, m)| (i, 2.0 * std::f64::consts::PI * m.frequency))
            .collect();
        let at_once = std::thread::available_parallelism().map_or(1, |n| n.get()).clamp(1, 8);
        let mut done = 0;
        for batch in jobs.chunks(at_once) {
            let lost: Vec<(usize, f64)> = std::thread::scope(|scope| {
                let handles: Vec<_> = batch
                    .iter()
                    .map(|&(i, omega)| {
                        let vector = &modal.found.vectors[i];
                        crate::threads::spawn(scope, move || (i, heat.loss(cells, base, cubes, level, vector, omega)))
                    })
                    .collect();
                handles.into_iter().map(|h| h.join().expect("a thread that finds what heat loses")).collect()
            });
            for (i, loss) in lost {
                report.modes[i].thermoelastic = loss;
            }
            done += batch.len();
            told(found_share + (lost_share - found_share) * done as f64 / jobs.len() as f64);
        }
    }
    let h = base.spacing * 1e-3;
    report.mass = cells.density.iter().map(|d| d * h * h * h).sum();

    // Each mode's displacement and stress, per unit of its coordinate.
    let mut values = Vec::with_capacity((count + 2) * used.len() * PER_NODE);
    let mut mode_stress = Vec::with_capacity(count);
    for (vector, stiffer) in modal.found.vectors.iter().zip(&stiffened) {
        // Strained at its own frequency, a plastic is stiffer and stressed more for each
        // millimeter it moves.
        let (mut stress, _) = stresses(cells, base, &modal.cubes, &modal.grid.levels[0], vector);
        stress.iter_mut().for_each(|s| *s *= stiffer);
        pack(&mut values, &used, vector, &stress);
        mode_stress.push(stress);
    }
    report.fields = count;
    if !driven {
        return Ok(values);
    }

    // The missing mass: what the parts do under the base's acceleration held steady, K u = M r,
    // less what the modes found give of it.
    let n = unit(ask.direction, "the base's movement")?;
    if modal.shift != 0.0 {
        return Err("The parts are not held firmly: fix the faces the shaking comes in by, so that they can neither slide nor turn.".into());
    }
    let mut f = vec![0.0; size];
    for t in 0..size {
        f[t] = modal.mass[t] * n[t % 3];
    }
    let (mut steady, _, _) = conjugate_gradients(&mut modal.grid, &modal.cubes, &f, 1e-9, 2000, &mut |_, _| {})
        .map_err(|_| "The parts are not held firmly: add fixtures so that they can neither slide nor turn.".to_string())?;
    let gammas: Vec<f64> = report.modes.iter().map(|m| m.participation[0] * n[0] + m.participation[1] * n[1] + m.participation[2] * n[2]).collect();
    let elastic: Vec<bool> = report.modes.iter().map(|m| !m.rigid).collect();
    for i in 0..count {
        if !elastic[i] {
            continue;
        }
        let w = gammas[i] / modal.found.values[i];
        for (s, v) in steady.iter_mut().zip(&modal.found.vectors[i]) {
            *s -= w * v;
        }
    }
    let (steady_stress, _) = stresses(cells, base, &modal.cubes, &modal.grid.levels[0], &steady);
    pack(&mut values, &used, &steady, &steady_stress);
    report.fields = count + 1;
    told(0.8);
    // Each mode's share of critical damping: half the loss factor its materials and the heat
    // flowing in it give it, which is the same at its own frequency, and what is added.
    let zetas: Vec<f64> = report.modes.iter().map(|m| (0.5 * (m.loss + m.thermoelastic) + ask.damping.max(0.0)).min(0.5)).collect();
    let omegas: Vec<f64> = report.modes.iter().map(|m| 2.0 * std::f64::consts::PI * m.frequency).collect();
    let bodies = node_bodies(cells, base, &used);
    let yields: Vec<f64> = base.materials.iter().map(|m| m.yields).collect();
    let places: Vec<[f64; 3]> = used.iter().map(|&node| node_position(base, node)).collect();
    report.bodies = vec![DynamicBody::default(); base.materials.len()];

    let worst = match (ask.analysis, ask.pulse) {
        (Analysis::Shock, Some(pulse)) => shock(&values, used.len(), count, &gammas, &omegas, &elastic, &zetas, n, pulse, report, told)?,
        (Analysis::Shock, None) => {
            check_table(&ask.spectrum, "a shock response spectrum")?;
            spectrum_shock(&mut values, used.len(), count, &gammas, &omegas, &elastic, &ask.spectrum, report)
        }
        _ => {
            check_table(&ask.psd, "a vibration's spectrum")?;
            vibration(&values, used.len(), count, &gammas, &omegas, &elastic, &zetas, n, &ask.psd, report)?
        }
    };
    worst.finish(&mut values, &bodies, &yields, &places, report);
    Ok(values)
}

/// For each used node: the worst von Mises stress (MPa), how fast it is shaken (g), how far it
/// goes (mm); for a vibration, one standard deviation of each, and nine more numbers before them.
struct Worst {
    /// Numbers for each node, `per` of them.
    numbers: Vec<f32>,
    per: usize,
    /// Where in each node's numbers the stress, the acceleration and the displacement are.
    stress: usize,
    acceleration: usize,
    displacement: usize,
    /// The stress is reported this many times over: a vibration's three standard deviations.
    over: f64,
    /// Whether the displacement is three numbers, x, y and z, to be taken together.
    across: bool,
}

impl Worst {
    fn finish(self, values: &mut Vec<f32>, bodies: &[u64], yields: &[f64], places: &[[f64; 3]], report: &mut DynamicReport) {
        let used = places.len();
        for j in 0..used {
            let at = &self.numbers[j * self.per..(j + 1) * self.per];
            let d = if self.across {
                let x = &at[self.displacement..self.displacement + 3];
                ((x[0] * x[0] + x[1] * x[1] + x[2] * x[2]) as f64).sqrt()
            } else {
                at[self.displacement] as f64
            };
            let (s, a) = (at[self.stress] as f64 * self.over, at[self.acceleration] as f64);
            if report.max_stress.is_none_or(|m| s > m) {
                report.max_stress = Some(s);
                report.max_stress_at = Some(places[j]);
            }
            if report.max_acceleration.is_none_or(|m| a > m) {
                report.max_acceleration = Some(a);
                report.max_acceleration_at = Some(places[j]);
            }
            if report.max_displacement.is_none_or(|m| d > m) {
                report.max_displacement = Some(d);
                report.max_displacement_at = Some(places[j]);
            }
            for (b, body) in report.bodies.iter_mut().enumerate() {
                if bodies[j] >> b.min(63) & 1 == 0 {
                    continue;
                }
                body.max_stress = Some(body.max_stress.map_or(s, |m| m.max(s)));
                body.max_acceleration = Some(body.max_acceleration.map_or(a, |m| m.max(a)));
                body.max_displacement = Some(body.max_displacement.map_or(d, |m| m.max(d)));
                if self.over != 1.0 {
                    let r = s / self.over;
                    body.rms_stress = Some(body.rms_stress.map_or(r, |m| m.max(r)));
                }
            }
        }
        for (body, &y) in report.bodies.iter_mut().zip(yields) {
            if y > 0.0 {
                body.min_safety = body.max_stress.map(|s| if s > 0.0 { y * 1e-6 / s } else { f64::INFINITY });
            }
        }
        report.extra = self.per;
        values.extend_from_slice(&self.numbers);
    }
}

/// Each used node's numbers of `fields` fields from `values`: k × 9, field by field.
fn node_fields(values: &[f32], used: usize, fields: usize, j: usize, out: &mut [f64]) {
    for k in 0..fields {
        let at = (k * used + j) * PER_NODE;
        for c in 0..PER_NODE {
            out[k * PER_NODE + c] = values[at + c] as f64;
        }
    }
}

/// Runs `work` over the used nodes on as many threads as are worth it, each with the nodes from
/// `lo` to `hi`, and gives back what each gave back, in order.
fn over_nodes<R: Send>(used: usize, cost: usize, work: impl Fn(usize, usize) -> R + Sync) -> Vec<R> {
    let count = eigen::threads(used * cost);
    let per = used.div_ceil(count).max(1);
    std::thread::scope(|scope| {
        let work = &work;
        let handles: Vec<_> =
            (0..count).filter(|t| t * per < used).map(|t| crate::threads::spawn(scope, move || work(t * per, ((t + 1) * per).min(used)))).collect();
        handles.into_iter().map(|h| h.join().expect("a thread over the nodes")).collect()
    })
}

/// A shock pulse through the base: each mode integrated in time, and the worst at each node
/// over the moments sampled.
#[allow(clippy::too_many_arguments)]
fn shock(
    values: &[f32], used: usize, count: usize, gammas: &[f64], omegas: &[f64], elastic: &[bool], zetas: &[f64], n: [f64; 3],
    pulse: Pulse, report: &mut DynamicReport, told: &dyn Fn(f64),
) -> Result<Worst, String> {
    if !(pulse.duration > 0.0) || !pulse.peak.is_finite() {
        return Err("a shock needs a duration and a peak".into());
    }
    let lowest = (0..count).filter(|&i| elastic[i]).map(|i| omegas[i]).fold(f64::INFINITY, f64::min);
    let highest = (0..count).filter(|&i| elastic[i]).map(|i| omegas[i]).fold(0.0, f64::max);
    let two_pi = 2.0 * std::f64::consts::PI;
    // Long enough after the pulse for the slowest mode to swing through and back.
    let after = if lowest.is_finite() { 1.5 * two_pi / lowest } else { pulse.duration };
    let end = pulse.duration + after.min(2.0).max(pulse.duration);
    let mut dt = pulse.duration / 200.0;
    if highest > 0.0 {
        dt = dt.min(two_pi / highest / 20.0);
    }
    let steps = ((end / dt).ceil() as usize).clamp(1, 200_000);
    let dt = end / steps as f64;
    report.step = dt;
    report.steps = steps;
    report.duration = end;

    // Each mode's coordinate and its rate at every step.
    let a: Vec<f64> = (0..=steps).map(|s| pulse.at(s as f64 * dt)).collect();
    let mut q = vec![vec![0.0; steps + 1]; count];
    let mut qd = vec![vec![0.0; steps + 1]; count];
    for i in 0..count {
        if !elastic[i] {
            continue;
        }
        let c = stepping(omegas[i], zetas[i], dt);
        let (mut x, mut v) = (0.0, 0.0);
        for s in 0..steps {
            let (p0, p1) = (-gammas[i] * a[s], -gammas[i] * a[s + 1]);
            let nx = c[0] * x + c[1] * v + c[2] * p0 + c[3] * p1;
            let nv = c[4] * x + c[5] * v + c[6] * p0 + c[7] * p1;
            x = nx;
            v = nv;
            q[i][s + 1] = x;
            qd[i][s + 1] = v;
        }
    }
    let qdd = |i: usize, s: usize| -gammas[i] * a[s] - 2.0 * zetas[i] * omegas[i] * qd[i][s] - omegas[i] * omegas[i] * q[i][s];
    let moment = |s: usize| -> Frame {
        let mut coordinates: Vec<f64> = (0..count).map(|i| q[i][s]).collect();
        coordinates.push(-a[s]);
        Frame { time: s as f64 * dt, coordinates, accelerations: (0..count).map(|i| if elastic[i] { qdd(i, s) } else { 0.0 }).collect(), base: a[s] }
    };

    // The moments sampled for the worst: eight to a period of the fastest mode that matters.
    let fields = count + 1;
    let mut biggest = vec![0.0f64; fields];
    for i in 0..count {
        biggest[i] = q[i].iter().fold(0.0f64, |m, x| m.max(x.abs()));
    }
    biggest[count] = pulse.peak.abs();
    let mut reach = vec![0.0f64; fields];
    for j in 0..used {
        for k in 0..fields {
            let at = (k * used + j) * PER_NODE;
            let s: [f64; 6] = std::array::from_fn(|r| values[at + 3 + r] as f64);
            reach[k] = reach[k].max(von_mises(&s));
        }
    }
    let largest = (0..fields).map(|k| biggest[k] * reach[k]).fold(0.0, f64::max);
    let fastest = (0..count).filter(|&i| elastic[i] && biggest[i] * reach[i] >= 0.01 * largest).map(|i| omegas[i] / two_pi).fold(0.0, f64::max);
    let wanted = (end * 8.0 * fastest.max(1.0 / pulse.duration)).ceil() as usize;
    let samples = wanted.clamp(200, 1500).min(steps + 1);
    let picked: Vec<usize> = (0..samples).map(|k| ((k as f64 * steps as f64 / (samples - 1).max(1) as f64).round() as usize).min(steps)).collect();
    let coefficients: Vec<Vec<f64>> = picked.iter().map(|&s| moment(s).coordinates).collect();
    let accelerations: Vec<Vec<f64>> = picked.iter().map(|&s| moment(s).accelerations).collect();
    let bases: Vec<f64> = picked.iter().map(|&s| a[s]).collect();
    told(0.85);

    // At each node, the worst over the moments: three numbers, and the largest stress anywhere
    // at each moment.
    let parts = over_nodes(used, fields * PER_NODE * samples, |lo, hi| {
        let mut numbers = vec![0f32; 3 * (hi - lo)];
        let mut tops = vec![0.0f64; samples];
        let mut local = vec![0.0; fields * PER_NODE];
        for j in lo..hi {
            node_fields(values, used, fields, j, &mut local);
            let (mut s_max, mut a_max, mut d_max) = (0.0f64, 0.0f64, 0.0f64);
            for (k, c) in coefficients.iter().enumerate() {
                let mut field = [0.0; PER_NODE];
                for (f, w) in c.iter().enumerate() {
                    if *w == 0.0 {
                        continue;
                    }
                    for x in 0..PER_NODE {
                        field[x] += w * local[f * PER_NODE + x];
                    }
                }
                let vm = von_mises(&field[3..]);
                s_max = s_max.max(vm);
                tops[k] = tops[k].max(vm);
                d_max = d_max.max((field[0] * field[0] + field[1] * field[1] + field[2] * field[2]).sqrt());
                // What the node is shaken by: the base, and the modes' own acceleration.
                let mut acc = [bases[k] * n[0], bases[k] * n[1], bases[k] * n[2]];
                for (i, w) in accelerations[k].iter().enumerate() {
                    for d in 0..3 {
                        acc[d] += w * local[i * PER_NODE + d] * 1e-3;
                    }
                }
                a_max = a_max.max((acc[0] * acc[0] + acc[1] * acc[1] + acc[2] * acc[2]).sqrt() / G);
            }
            let at = 3 * (j - lo);
            numbers[at] = s_max as f32;
            numbers[at + 1] = a_max as f32;
            numbers[at + 2] = d_max as f32;
        }
        (numbers, tops)
    });
    let mut numbers = Vec::with_capacity(3 * used);
    let mut tops = vec![0.0f64; samples];
    for (part, top) in parts {
        numbers.extend(part);
        for (t, x) in tops.iter_mut().zip(top) {
            *t = t.max(x);
        }
    }
    let worst = (0..samples).max_by(|&x, &y| tops[x].total_cmp(&tops[y])).unwrap_or(0);
    report.peak = Some(moment(picked[worst]));
    // Moments to play it back by.
    let shown = 400.min(steps + 1);
    report.frames = (0..shown).map(|k| moment(((k as f64 * steps as f64 / (shown - 1).max(1) as f64).round() as usize).min(steps))).collect();
    Ok(Worst { numbers, per: 3, stress: 0, acceleration: 1, displacement: 2, over: 1.0, across: false })
}

/// A shock given by its response spectrum: each mode's peak from the spectrum at its frequency,
/// the modes' peaks taken together as the root of the sum of their squares, with the missing
/// mass at the spectrum's last acceleration. Adds that, a field of no sign, as the last field.
#[allow(clippy::too_many_arguments)]
fn spectrum_shock(
    values: &mut Vec<f32>, used: usize, count: usize, gammas: &[f64], omegas: &[f64], elastic: &[bool], spectrum: &[[f64; 2]],
    report: &mut DynamicReport,
) -> Worst {
    let two_pi = 2.0 * std::f64::consts::PI;
    let fields = count + 1;
    // Each mode's peak coordinate, and the missing mass's.
    let mut peaks = vec![0.0; fields];
    let mut shaken = vec![0.0; count];
    for i in 0..count {
        if elastic[i] {
            let sa = interpolate(spectrum, omegas[i] / two_pi);
            peaks[i] = gammas[i].abs() * sa / (omegas[i] * omegas[i]);
            shaken[i] = gammas[i].abs() * sa;
        }
    }
    let zpa = spectrum[spectrum.len() - 1][1];
    peaks[count] = zpa;
    let read: &[f32] = values;
    let parts = over_nodes(used, fields * PER_NODE, |lo, hi| {
        let mut numbers = vec![0f32; 3 * (hi - lo)];
        let mut field = vec![0f32; PER_NODE * (hi - lo)];
        let mut local = vec![0.0; fields * PER_NODE];
        for j in lo..hi {
            node_fields(read, used, fields, j, &mut local);
            let mut squares = [0.0; PER_NODE];
            let (mut vm2, mut a2, mut d2) = (0.0, (zpa).powi(2), 0.0);
            for k in 0..fields {
                let part: Vec<f64> = (0..PER_NODE).map(|c| peaks[k] * local[k * PER_NODE + c]).collect();
                for c in 0..PER_NODE {
                    squares[c] += part[c] * part[c];
                }
                vm2 += von_mises(&part[3..]).powi(2);
                d2 += part[0] * part[0] + part[1] * part[1] + part[2] * part[2];
                if k < count {
                    let m = (local[k * PER_NODE].powi(2) + local[k * PER_NODE + 1].powi(2) + local[k * PER_NODE + 2].powi(2)).sqrt() * 1e-3;
                    a2 += (shaken[k] * m).powi(2);
                }
            }
            let at = 3 * (j - lo);
            numbers[at] = vm2.sqrt() as f32;
            numbers[at + 1] = (a2.sqrt() / G) as f32;
            numbers[at + 2] = d2.sqrt() as f32;
            for c in 0..PER_NODE {
                field[(j - lo) * PER_NODE + c] = squares[c].sqrt() as f32;
            }
        }
        (numbers, field)
    });
    let mut numbers = Vec::with_capacity(3 * used);
    for (part, field) in parts {
        numbers.extend(part);
        values.extend(field);
    }
    report.fields = fields + 1;
    let mut coordinates = vec![0.0; fields + 1];
    coordinates[fields] = 1.0;
    report.peak = Some(Frame { time: 0.0, coordinates, accelerations: Vec::new(), base: zpa });
    Worst { numbers, per: 3, stress: 0, acceleration: 1, displacement: 2, over: 1.0, across: false }
}

/// Random vibration through the base: the spectral density of every quantity from the modes'
/// transfer functions, integrated over frequency.
#[allow(clippy::too_many_arguments)]
fn vibration(
    values: &[f32], used: usize, count: usize, gammas: &[f64], omegas: &[f64], elastic: &[bool], zetas: &[f64], n: [f64; 3],
    psd: &[[f64; 2]], report: &mut DynamicReport,
) -> Result<Worst, String> {
    let two_pi = 2.0 * std::f64::consts::PI;
    let (low, high) = (psd[0][0], psd[psd.len() - 1][0]);
    // Frequencies: evenly on a log scale, and thick about each mode's peak.
    let mut grid: Vec<f64> = (0..=600).map(|k| low * (high / low).powf(k as f64 / 600.0)).collect();
    for i in 0..count {
        if !elastic[i] {
            continue;
        }
        let f = omegas[i] / two_pi;
        let width = zetas[i].max(1e-7);
        for k in 0..=80 {
            let angle = -1.5 + 3.0 * k as f64 / 80.0;
            let at = f * (1.0 + width * angle.tan());
            if at > low && at < high {
                grid.push(at);
            }
        }
    }
    grid.sort_by(|a, b| a.total_cmp(b));
    grid.dedup_by(|a, b| (*a - *b).abs() <= 1e-12 * b.abs());
    let fields = count + 1;
    // ∫ Re(Hk H̄l) S df over the modes and the missing mass, whose transfer is −1; and for the
    // acceleration, J over the base (1) and the modes (−ω² H).
    let mut integral = vec![0.0; fields * fields];
    let mut j_base = 0.0;
    let mut j_cross = vec![0.0; count];
    let mut j_modes = vec![0.0; count * count];
    let mut previous: Option<(f64, Vec<(f64, f64)>, f64)> = None;
    let transfer = |f: f64| -> Vec<(f64, f64)> {
        let w = two_pi * f;
        let mut h: Vec<(f64, f64)> = (0..count)
            .map(|i| {
                if !elastic[i] {
                    return (0.0, 0.0);
                }
                let re = omegas[i] * omegas[i] - w * w;
                let im = 2.0 * zetas[i] * omegas[i] * w;
                let d = re * re + im * im;
                // −Γ / (re + i im)
                (-gammas[i] * re / d, gammas[i] * im / d)
            })
            .collect();
        h.push((-1.0, 0.0));
        h
    };
    let mut input = Vec::new();
    for &f in &grid {
        let s = interpolate(psd, f);
        let h = transfer(f);
        if let Some((f0, h0, s0)) = &previous {
            let df = f - f0;
            for k in 0..fields {
                for l in 0..fields {
                    let now = (h[k].0 * h[l].0 + h[k].1 * h[l].1) * s;
                    let before = (h0[k].0 * h0[l].0 + h0[k].1 * h0[l].1) * s0;
                    integral[k * fields + l] += 0.5 * df * (now + before);
                }
            }
            let (w, w0) = (two_pi * f, two_pi * f0);
            j_base += 0.5 * df * (s + s0);
            for i in 0..count {
                let g = (-w * w * h[i].0, -w * w * h[i].1);
                let g0 = (-w0 * w0 * h0[i].0, -w0 * w0 * h0[i].1);
                j_cross[i] += 0.5 * df * (g.0 * s + g0.0 * s0);
                for l in 0..count {
                    let gl = (-w * w * h[l].0, -w * w * h[l].1);
                    let gl0 = (-w0 * w0 * h0[l].0, -w0 * w0 * h0[l].1);
                    j_modes[i * count + l] += 0.5 * df * ((g.0 * gl.0 + g.1 * gl.1) * s + (g0.0 * gl0.0 + g0.1 * gl0.1) * s0);
                }
            }
        }
        previous = Some((f, h, s));
    }
    let stride = (grid.len() / 240).max(1);
    for (k, &f) in grid.iter().enumerate() {
        if k % stride == 0 || k + 1 == grid.len() {
            input.push([f, interpolate(psd, f) / (G * G)]);
        }
    }
    report.input = input;
    report.input_rms = j_base.max(0.0).sqrt() / G;
    // Miles for the mode the base drives most of those in the band, if it drives one much: the
    // check of the response by one oscillator alone.
    let shaken = |i: usize| gammas[i] * gammas[i] / report.moving_mass.max(1e-300);
    if let Some(i) = (0..count)
        .filter(|&i| elastic[i] && omegas[i] / two_pi >= low && omegas[i] / two_pi <= high && shaken(i) >= 0.05)
        .max_by(|&x, &y| gammas[x].abs().total_cmp(&gammas[y].abs()))
    {
        let f = omegas[i] / two_pi;
        let q = 1.0 / (2.0 * zetas[i].max(1e-7));
        report.miles = Some((std::f64::consts::PI / 2.0 * f * q * interpolate(psd, f) / (G * G)).sqrt());
        report.miles_mode = Some(i);
    }

    // At each node: each of the nine numbers' standard deviation, von Mises's by Segalman's
    // mean square (the trace of its quadratic form with the stresses' covariance), and the
    // acceleration's.
    const A: [[f64; 6]; 6] = [
        [1.0, -0.5, -0.5, 0.0, 0.0, 0.0],
        [-0.5, 1.0, -0.5, 0.0, 0.0, 0.0],
        [-0.5, -0.5, 1.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 3.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 0.0, 3.0, 0.0],
        [0.0, 0.0, 0.0, 0.0, 0.0, 3.0],
    ];
    let per = 11;
    let parts = over_nodes(used, fields * fields * PER_NODE, |lo, hi| {
        let mut numbers = vec![0f32; per * (hi - lo)];
        let mut local = vec![0.0; fields * PER_NODE];
        let mut y = vec![0.0; fields * PER_NODE];
        for j in lo..hi {
            node_fields(values, used, fields, j, &mut local);
            for k in 0..fields {
                for c in 0..PER_NODE {
                    y[k * PER_NODE + c] = (0..fields).map(|l| integral[k * fields + l] * local[l * PER_NODE + c]).sum();
                }
            }
            let cov = |a: usize, b: usize| -> f64 { (0..fields).map(|k| local[k * PER_NODE + a] * y[k * PER_NODE + b]).sum() };
            let at = per * (j - lo);
            for c in 0..PER_NODE {
                numbers[at + c] = cov(c, c).max(0.0).sqrt() as f32;
            }
            let mut square = 0.0;
            for a in 0..6 {
                for b in 0..6 {
                    if A[a][b] != 0.0 {
                        square += A[a][b] * cov(3 + a, 3 + b);
                    }
                }
            }
            numbers[at + 9] = square.max(0.0).sqrt() as f32;
            let mut a2 = 0.0;
            for d in 0..3 {
                let phi: Vec<f64> = (0..count).map(|i| local[i * PER_NODE + d] * 1e-3).collect();
                let mut e = n[d] * n[d] * j_base;
                for i in 0..count {
                    e += 2.0 * n[d] * phi[i] * j_cross[i];
                    for l in 0..count {
                        e += phi[i] * phi[l] * j_modes[i * count + l];
                    }
                }
                a2 += e.max(0.0);
            }
            numbers[at + 10] = (a2.sqrt() / G) as f32;
        }
        numbers
    });
    let numbers: Vec<f32> = parts.into_iter().flatten().collect();

    // The response's spectrum where it is shaken most.
    if let Some(j) = (0..used).max_by(|&x, &y| numbers[x * per + 10].total_cmp(&numbers[y * per + 10])) {
        let mut local = vec![0.0; fields * PER_NODE];
        node_fields(values, used, fields, j, &mut local);
        let stride = (grid.len() / 400).max(1);
        report.response = grid
            .iter()
            .enumerate()
            .filter(|(k, _)| k % stride == 0 || k + 1 == grid.len())
            .map(|(_, &f)| {
                let w = two_pi * f;
                let h = transfer(f);
                let mut total = 0.0;
                for d in 0..3 {
                    let (mut re, mut im) = (n[d], 0.0);
                    for i in 0..count {
                        let phi = local[i * PER_NODE + d] * 1e-3;
                        re += -w * w * h[i].0 * phi;
                        im += -w * w * h[i].1 * phi;
                    }
                    total += re * re + im * im;
                }
                [f, total * interpolate(psd, f) / (G * G)]
            })
            .collect();
    }
    Ok(Worst { numbers, per, stress: 9, acceleration: 10, displacement: 0, over: 3.0, across: true })
}
