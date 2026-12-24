// SPDX-License-Identifier: Apache-2.0

//! The modes, a shock, random vibration and a drop against answers in closed form: an
//! oscillator stepped exactly, a cantilever's and a free bar's modes, a shock long enough to be
//! steady and one that rings, a cantilever under white noise, and a bar dropped on its end.

use super::modes::Kept;
use super::*;
use crate::structural::{Fixture, Hold, Material, Touch};
use crate::{DMSolid, Op, run};
use std::f64::consts::PI;

fn solid(text: &str) -> DMSolid {
    let op: Op = serde_json::from_str(text).expect("the operation parses");
    run(&op, &[]).expect("the operation builds")
}

fn slab(at: [f64; 3], size: [f64; 3]) -> DMSolid {
    solid(&format!(
        r#"{{"op":"block","frame":{{"o":[{},{},{}],"z":[0,0,1],"x":[1,0,0]}},"size":[{},{},{}],"name":"slab"}}"#,
        at[0], at[1], at[2], size[0], size[1], size[2]
    ))
}

const ALUMINUM: Material = Material { e: 70e9, nu: 0.3, density: 2700.0, yields: 276e6, loss: 0.0, conductivity: 0.0, heat: 0.0, expansion: 0.0, brittle: false };

/// Points on the square face x = `at` of a bar of side `side`, `step` apart.
fn face(at: f64, side: f64, step: f64) -> Vec<f64> {
    let count = (side / step).round() as usize;
    let mut points = Vec::new();
    for j in 0..count {
        for i in 0..count {
            points.extend([at, (i as f64 + 0.5) * side / count as f64, (j as f64 + 0.5) * side / count as f64]);
        }
    }
    points
}

/// A cantilever 100 × 10 × 10 mm of aluminum, held at x = 0, cut into 1.25 mm cubes.
fn cantilever(analysis: Analysis) -> DynamicAsk {
    DynamicAsk {
        base: Ask {
            origin: [0.0, 0.0, 0.0],
            cells: [80, 8, 8],
            spacing: 1.25,
            materials: vec![ALUMINUM],
            fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: face(0.0, 10.0, 0.25) }],
            loads: Vec::new(),
            acceleration: [0.0; 3],
            tolerance: 1e-9,
            iterations: 2000,
            samples: 2,
            contact: Touch::Bonded,
            contacts: Vec::new(),
            temperatures: Vec::new(),
        },
        analysis,
        modes: 6,
        damping: 0.02,
        direction: [0.0, 0.0, 1.0],
        pulse: None,
        spectrum: Vec::new(),
        psd: Vec::new(),
        fall: None,
        temperature: super::heat::ROOM,
        dynamic: Vec::new(),
    }
}

fn study(solids: &[&DMSolid], ask: &DynamicAsk) -> (DynamicReport, Vec<f32>) {
    let breps: Vec<&Brep> = solids.iter().map(|s| &s.brep).collect();
    let told = std::cell::RefCell::new(Vec::new());
    let out = study_told(&breps, &[], ask, None, &|share| told.borrow_mut().push(share)).expect("it is studied");
    let told = told.into_inner();
    assert!(told.first() == Some(&0.0) && told.last() == Some(&1.0), "{told:?}");
    out
}

/// The numbers at the used node nearest `p`: its place among them.
fn place(ask: &Ask, used: &[usize], p: [f64; 3]) -> usize {
    let n = ask.cells;
    let i: [usize; 3] = std::array::from_fn(|a| ((p[a] - ask.origin[a]) / ask.spacing).round() as usize);
    let node = i[0] + (n[0] + 1) * (i[1] + (n[1] + 1) * i[2]);
    used.binary_search(&node).expect("a node of the parts")
}

/// The used nodes of a grid the parts fill: all of them.
fn all(ask: &Ask, used: usize) -> Vec<usize> {
    assert_eq!(used, ask.nodes().unwrap(), "the parts fill the grid");
    (0..used).collect()
}

/// The cantilever's first bending frequency, Euler–Bernoulli: (β₁L)²/(2πL²) √(EI/ρA).
fn bending(beta_l: f64, length: f64, depth: f64) -> f64 {
    let (l, h) = (length * 1e-3, depth * 1e-3);
    beta_l * beta_l / (2.0 * PI * l * l) * (ALUMINUM.e / ALUMINUM.density * h * h / 12.0).sqrt()
}

/// Stepping an oscillator is exact for a force that runs straight between samples, however few:
/// a step of force against its response in closed form.
#[test]
fn an_oscillator_steps_exactly() {
    let (omega, zeta) = (2.0 * PI * 100.0, 0.05);
    let dt = 0.3 / 100.0;
    let c = stepping(omega, zeta, dt);
    let p = 3.0;
    let (mut q, mut v) = (0.0, 0.0);
    let wd = omega * (1.0 - zeta * zeta).sqrt();
    for s in 1..=20 {
        let nq = c[0] * q + c[1] * v + c[2] * p + c[3] * p;
        let nv = c[4] * q + c[5] * v + c[6] * p + c[7] * p;
        q = nq;
        v = nv;
        let t = s as f64 * dt;
        let want = p / (omega * omega)
            * (1.0 - (-zeta * omega * t).exp() * ((wd * t).cos() + zeta / (1.0 - zeta * zeta).sqrt() * (wd * t).sin()));
        assert!((q - want).abs() < 1e-12 * p / (omega * omega), "at {t}: {q} for {want}");
    }
    // A half-sine shock rings an undamped oscillator most, about 1.77 times its peak over ω²,
    // when its period is about 1.25 times the pulse.
    let mut most = 0.0f64;
    for k in 0..=60 {
        let ft = 0.5 + k as f64 * 0.01;
        let pulse = Pulse { shape: Shape::HalfSine, peak: 1.0, duration: ft / 100.0 };
        let dt = pulse.duration / 400.0;
        let c = stepping(omega, 1e-6, dt);
        let (mut q, mut v, mut top) = (0.0f64, 0.0, 0.0f64);
        for s in 0..4000 {
            let (p0, p1) = (pulse.at(s as f64 * dt), pulse.at((s + 1) as f64 * dt));
            let nq = c[0] * q + c[1] * v + c[2] * p0 + c[3] * p1;
            v = c[4] * q + c[5] * v + c[6] * p0 + c[7] * p1;
            q = nq;
            top = top.max(q.abs());
        }
        most = most.max(top * omega * omega);
    }
    println!("half-sine shock: at most {most:.3} times");
    assert!(most > 1.74 && most < 1.80, "{most}");
}

/// A cantilever rings at Euler–Bernoulli's frequencies, bending each way alike, and its first
/// bending moves about 61 % of its mass.
#[test]
fn a_cantilever_rings_at_its_bending_frequencies() {
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let ask = cantilever(Analysis::Modes);
    let (report, values) = study(&[&beam], &ask);
    let f: Vec<f64> = report.modes.iter().map(|m| m.frequency).collect();
    let first = bending(1.8751, 100.0, 10.0);
    let second = bending(4.6941, 100.0, 10.0);
    println!("cantilever modes {f:.1?} Hz in {} steps; Euler–Bernoulli {first:.1} and {second:.1} Hz", report.iterations);
    assert!(report.converged, "{report:?}");
    assert_eq!(report.rigid, 0);
    assert_eq!(report.fields, report.modes.len());
    assert_eq!(values.len(), report.fields * report.used * PER_NODE);
    for k in 0..2 {
        assert!((f[k] - first).abs() < 0.03 * first, "{} for {first}", f[k]);
    }
    // The second bending is lowered by shear, a few per cent at L/h = 10.
    for k in 2..4 {
        assert!(f[k] < 1.01 * second && f[k] > 0.9 * second, "{} for {second}", f[k]);
    }
    let share_y = report.modes[0].share[1] + report.modes[1].share[1];
    let share_z = report.modes[0].share[2] + report.modes[1].share[2];
    println!("first bending moves {:.3} of the mass along y and {:.3} along z", share_y, share_z);
    assert!((share_y - 0.613).abs() < 0.03 && (share_z - 0.613).abs() < 0.03);
}

/// A mode stores its strain energy where it bends, which is what its damping is made of. A
/// cantilever made of two halves, glued end to end, keeps in the half by its root
/// ∫₀^½ φ''² / ∫₀¹ φ''² of each bending's energy, φ Euler–Bernoulli's shape: 94.9 % of the first
/// bending's and 55.9 % of the second's. Twisting and stretching strain it as cos(πx/2L), so that
/// half keeps ½ + 1/π of theirs, 81.8 %.
#[test]
fn a_mode_stores_its_strain_where_it_bends() {
    let root = slab([0.0, 0.0, 0.0], [50.0, 10.0, 10.0]);
    let tip = slab([50.0, 0.0, 0.0], [50.0, 10.0, 10.0]);
    let mut ask = cantilever(Analysis::Modes);
    ask.base.materials = vec![ALUMINUM, ALUMINUM];
    let (report, _) = study(&[&root, &tip], &ask);
    let mass = ALUMINUM.density * 100e-3 * 10e-3 * 10e-3;
    println!("mass {:.5} kg for {mass:.5}", report.mass);
    assert!((report.mass - mass).abs() < 1e-3 * mass);
    for mode in &report.modes {
        println!("{:.1} Hz: strain {:.3?}", mode.frequency, mode.strain);
        assert_eq!(mode.strain.len(), 2);
        assert!((mode.strain.iter().sum::<f64>() - 1.0).abs() < 1e-9);
    }
    for k in 0..2 {
        assert!((report.modes[k].strain[0] - 0.949).abs() < 0.02, "{:?}", report.modes[k].strain);
    }
    for k in 2..4 {
        assert!((report.modes[k].strain[0] - 0.559).abs() < 0.05, "{:?}", report.modes[k].strain);
    }
    for k in 4..6 {
        assert!((report.modes[k].strain[0] - (0.5 + 1.0 / PI)).abs() < 0.01, "{:?}", report.modes[k].strain);
    }
}

/// A bar nothing holds rings free–free: six rigid motions left out, and its first bending at
/// (4.730)²/(2πL²) √(EI/ρA).
#[test]
fn a_free_bar_rings_free() {
    let bar = slab([0.0, 0.0, 0.0], [100.0, 20.0, 10.0]);
    let mut ask = cantilever(Analysis::Modes);
    ask.base.cells = [80, 16, 8];
    ask.base.fixtures.clear();
    ask.modes = 3;
    let (report, _) = study(&[&bar], &ask);
    let f: Vec<f64> = report.modes.iter().map(|m| m.frequency).collect();
    let want = bending(4.7300, 100.0, 10.0);
    println!("free bar modes {f:.1?} Hz in {} steps; free–free bending {want:.1} Hz", report.iterations);
    assert_eq!(report.rigid, 6);
    assert!(report.modes.iter().all(|m| !m.rigid));
    assert!(f[0] < 1.01 * want && f[0] > 0.93 * want, "{} for {want}", f[0]);
}

/// A shock far longer than the cantilever's period moves it as its peak acceleration held steady
/// does; a half-sine as long as about 0.8 of its period swings it about 1.7 times as far.
#[test]
fn a_shock_is_steady_when_long_and_rings_when_short() {
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let peak = 100.0 * G;
    // Steady: what a static study of the same acceleration gives at the tip.
    let mut steady = cantilever(Analysis::Modes).base;
    steady.acceleration = [0.0, 0.0, -peak];
    let breps = [&beam.brep];
    let mut nodes = vec![0f32; PER_NODE * steady.nodes().unwrap()];
    crate::structural::study(&breps, &steady, None, Some(&mut nodes)).expect("the steady study solves");
    let tip_node = |ask: &Ask| {
        let n = ask.cells;
        let i = [80usize, 4, 4];
        i[0] + (n[0] + 1) * (i[1] + (n[1] + 1) * i[2])
    };
    let still = nodes[PER_NODE * tip_node(&steady) + 2] as f64;
    for (duration, low, high) in [(0.05, 0.98, 1.06), (0.8 / bending(1.8751, 100.0, 10.0), 1.55, 1.85)] {
        let mut ask = cantilever(Analysis::Shock);
        ask.damping = 0.001;
        ask.pulse = Some(Pulse { shape: Shape::HalfSine, peak, duration });
        let (report, values) = study(&[&beam], &ask);
        let used = all(&ask.base, report.used);
        let j = place(&ask.base, &used, [100.0, 5.0, 5.0]);
        let fields = report.fields;
        let extra = &values[fields * report.used * PER_NODE..];
        let moved = extra[3 * j + 2] as f64;
        println!(
            "a {:.2} ms shock moves the tip {moved:.4} mm, {:.3} times the steady {:.4} mm; the worst at {:.3} ms",
            duration * 1e3,
            moved / still.abs(),
            still.abs(),
            report.peak.as_ref().map_or(0.0, |p| p.time * 1e3)
        );
        assert!(moved / still.abs() > low && moved / still.abs() < high, "{moved} for {still}");
        assert_eq!(report.frames.len(), 400);
        assert!(report.max_stress.is_some() && report.bodies[0].min_safety.is_some());
    }
}

/// White noise through a cantilever's root shakes its tip as its modes say: an oscillator under
/// white noise of S₀ per hertz moves Γφ √(S₀ / 8ζω³). The square bar's two first bendings ring
/// at one frequency, each some of the way along z, so they move it together, their Γφ summed.
#[test]
fn white_noise_shakes_a_cantilever_as_its_modes_say() {
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let mut ask = cantilever(Analysis::Vibration);
    let s0 = 0.01 * G * G;
    ask.psd = vec![[20.0, s0], [2000.0, s0]];
    let (report, values) = study(&[&beam], &ask);
    println!("input {:.3} g RMS; Miles {:?} g RMS; most {:?} g RMS", report.input_rms, report.miles, report.max_acceleration);
    assert!((report.input_rms - (0.01f64 * 1980.0).sqrt()).abs() < 1e-3 * report.input_rms);
    let used = all(&ask.base, report.used);
    let j = place(&ask.base, &used, [100.0, 5.0, 5.0]);
    let fields = report.fields;
    let extra = &values[fields * report.used * PER_NODE..];
    let rms_z = extra[11 * j + 2] as f64 * 1e-3;
    // The modes in the band along z, those of one frequency together.
    let mut groups: Vec<(f64, f64)> = Vec::new();
    for (i, mode) in report.modes.iter().enumerate() {
        if mode.frequency > 2000.0 {
            continue;
        }
        let phi = values[(i * report.used + j) * PER_NODE + 2] as f64 * 1e-3;
        let moved = mode.participation[2] * phi;
        match groups.iter_mut().find(|(f, _)| (f - mode.frequency).abs() < 2e-3 * f) {
            Some(group) => group.1 += moved,
            None => groups.push((mode.frequency, moved)),
        }
    }
    let want = groups.iter().map(|(f, moved)| moved * moved * s0 / (8.0 * ask.damping * (2.0 * PI * f).powi(3))).sum::<f64>().sqrt();
    println!("tip moves {:.5} mm RMS, its modes in closed form {:.5} mm", rms_z * 1e3, want * 1e3);
    assert!((rms_z - want).abs() < 0.03 * want, "{rms_z} for {want}");
    // Miles's equation for the tip's acceleration, against the modes' own.
    let miles = report.miles.unwrap();
    let most = report.max_acceleration.unwrap();
    assert!(most > 0.8 * miles, "{most} for {miles}");
    // Three standard deviations of the stress against the yield.
    assert!(report.bodies[0].rms_stress.is_some());
    let three = report.bodies[0].max_stress.unwrap();
    assert!((three / report.bodies[0].rms_stress.unwrap() - 3.0).abs() < 1e-6);
}

/// A material's loss damps each mode as damping added would: by half its loss factor, as a share
/// of critical. Aluminum that loses 0.04 is shaken and struck as aluminum that loses nothing
/// with 2 % added. And a mode loses each part's loss as much as it strains that part.
#[test]
fn a_materials_loss_damps_its_modes() {
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let ask = |analysis: Analysis, loss: f64, damping: f64| {
        let mut ask = cantilever(analysis);
        ask.base.materials = vec![Material { loss, ..ALUMINUM }];
        ask.damping = damping;
        ask.psd = vec![[20.0, 0.01 * G * G], [2000.0, 0.01 * G * G]];
        ask.pulse = Some(Pulse { shape: Shape::HalfSine, peak: 100.0 * G, duration: 1e-3 });
        ask
    };
    for analysis in [Analysis::Vibration, Analysis::Shock] {
        let (lossy, by_loss) = study(&[&beam], &ask(analysis, 0.04, 0.0));
        let (_, by_added) = study(&[&beam], &ask(analysis, 0.0, 0.02));
        assert!(lossy.modes.iter().all(|m| (m.loss - 0.04).abs() < 1e-9), "{:?}", lossy.modes.iter().map(|m| m.loss).collect::<Vec<_>>());
        let most = by_added.iter().fold(0f32, |m, v| m.max(v.abs()));
        let apart = by_loss.iter().zip(&by_added).fold(0f32, |m, (a, b)| m.max((a - b).abs()));
        println!("{analysis:?}: the two differ by {apart:e} of {most:e}");
        assert!(by_loss.len() == by_added.len() && apart <= 1e-5 * most);
    }
    let root = slab([0.0, 0.0, 0.0], [50.0, 10.0, 10.0]);
    let tip = slab([50.0, 0.0, 0.0], [50.0, 10.0, 10.0]);
    let mut halves = cantilever(Analysis::Modes);
    halves.base.materials = vec![Material { loss: 0.04, ..ALUMINUM }, ALUMINUM];
    let (report, _) = study(&[&root, &tip], &halves);
    for mode in &report.modes {
        assert!((mode.loss - 0.04 * mode.strain[0]).abs() < 1e-12);
    }
}

/// Heat flowing across a bending bar, from the side it squeezes to the side it stretches, loses
/// what Zener worked out for a beam (in Lifshitz and Roukes's closed form), whether it flows
/// freely across in a cycle, barely, or between, where it loses most. Its conductivity is
/// chosen so that the bar's first bending is each of those.
#[test]
fn heat_flowing_across_a_bending_bar_loses_as_zener_says() {
    use super::heat::ROOM;
    let bar = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let mut ask = cantilever(Analysis::Modes);
    ask.base.fixtures.clear();
    ask.modes = 2;
    let (expansion, heat) = (23e-6, 900.0);
    let relaxation = ALUMINUM.e * expansion * expansion * ROOM / (ALUMINUM.density * heat);
    let depth = 10e-3;
    let (first, _) = study(&[&bar], &ask);
    let omega = 2.0 * PI * first.modes[0].frequency;
    assert_eq!(first.modes[0].thermoelastic, 0.0, "no heat flows in a material that does not say how");
    for xi in [0.7, 2.2, 4.0, 7.0, 15.0] {
        // ξ = h √(ω/2χ), so χ = ω h² / 2ξ².
        let diffusivity = omega * depth * depth / (2.0 * xi * xi);
        ask.base.materials = vec![Material { conductivity: diffusivity * ALUMINUM.density * heat, heat, expansion, ..ALUMINUM }];
        let (report, _) = study(&[&bar], &ask);
        let want = relaxation * (6.0 / (xi * xi) - 6.0 / (xi * xi * xi) * (xi.sinh() + xi.sin()) / (xi.cosh() + xi.cos()));
        for mode in &report.modes {
            println!("ξ {xi}: {:.0} Hz loses {:.4e}, Zener {want:.4e}, {:+.1} %", mode.frequency, mode.thermoelastic, 100.0 * (mode.thermoelastic / want - 1.0));
            assert!((mode.thermoelastic - want).abs() < 0.07 * want, "{} for {want}", mode.thermoelastic);
        }
    }
}

/// A material stiffer strained faster, as a plastic is, rings where its stiffness there and its
/// frequency agree, losing what it loses there; and is shaken as a material that stiff at every
/// frequency would be, near enough.
#[test]
fn a_plastic_rings_as_stiff_as_it_is_at_its_own_frequency() {
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let mut ask = cantilever(Analysis::Modes);
    ask.modes = 4;
    let (plain, _) = study(&[&beam], &ask);
    // 21 % stiffer at every frequency, losing 0.05: 10 % higher, its shapes and shares the same.
    ask.dynamic = vec![vec![[1.0, 1.21, 0.05], [1e6, 1.21, 0.05]]];
    let (stiff, _) = study(&[&beam], &ask);
    for (a, b) in plain.modes.iter().zip(&stiff.modes) {
        assert!((b.frequency / a.frequency - 1.1).abs() < 1e-9 && (b.solved - a.frequency).abs() < 1e-9 * a.frequency);
        assert!((b.loss - 0.05).abs() < 1e-12 && (b.share[2] - a.share[2]).abs() < 1e-12);
    }
    // Stiffer as the 0.1 power of frequency: it rings where f = f₀ √((f / 1 Hz)^0.1).
    ask.dynamic = vec![(0..=12).map(|k| {
        let hz = 10f64.powf(k as f64 / 2.0);
        [hz, hz.powf(0.1), 0.02 + 0.001 * k as f64]
    }).collect()];
    let (rising, _) = study(&[&beam], &ask);
    for (a, b) in plain.modes.iter().zip(&rising.modes) {
        let want = a.frequency.powf(1.0 / 0.95);
        println!("{:.1} Hz as solved rings at {:.1} Hz, {want:.1} Hz in closed form, losing {:.4}", a.frequency, b.frequency, b.loss);
        assert!((b.frequency - want).abs() < 1e-6 * want);
    }
    // Shaken at random, it is as one 21 % stiffer throughout would be, but for the modes above
    // those found, which follow the base as stiff as it is when slow.
    let shake = |material: Material| {
        let mut ask = cantilever(Analysis::Vibration);
        ask.psd = vec![[20.0, 0.01 * G * G], [2000.0, 0.01 * G * G]];
        ask.base.materials = vec![material];
        ask
    };
    let mut shaken = shake(Material { loss: 0.05, ..ALUMINUM });
    let stiffer = shake(Material { e: 1.21 * ALUMINUM.e, loss: 0.05, ..ALUMINUM });
    shaken.dynamic = vec![vec![[1.0, 1.21, 0.05], [1e6, 1.21, 0.05]]];
    let (a, _) = study(&[&beam], &shaken);
    let (b, _) = study(&[&beam], &stiffer);
    let (sa, sb) = (a.bodies[0].rms_stress.unwrap(), b.bodies[0].rms_stress.unwrap());
    println!("shaken: RMS stress {sa:.4e} Pa, {sb:.4e} Pa as one stiffer throughout");
    assert!((a.modes[0].frequency - b.modes[0].frequency).abs() < 1e-6 * b.modes[0].frequency);
    assert!((sa - sb).abs() < 0.03 * sb, "{sa} for {sb}");
}

/// A slender bar dropped onto its end stays on the floor for the time a wave takes to run up
/// it and back, 2L/c, pushed meanwhile by ρcAv, and leaves about as fast as it came.
#[test]
fn a_bar_dropped_on_its_end_bounces_as_waves_say() {
    let bar = slab([0.0, 0.0, 0.0], [50.0, 5.0, 5.0]);
    let speed = (2.0 * G * 1.0f64).sqrt();
    let ask = DynamicAsk {
        base: Ask {
            origin: [0.0, 0.0, 0.0],
            cells: [40, 4, 4],
            spacing: 1.25,
            materials: vec![ALUMINUM],
            fixtures: Vec::new(),
            loads: Vec::new(),
            acceleration: [0.0; 3],
            tolerance: 1e-9,
            iterations: 2000,
            samples: 2,
            contact: Touch::Bonded,
            contacts: Vec::new(),
            temperatures: Vec::new(),
        },
        analysis: Analysis::Drop,
        modes: 0,
        damping: 0.02,
        direction: [0.0, 0.0, 1.0],
        pulse: None,
        spectrum: Vec::new(),
        psd: Vec::new(),
        fall: Some(Fall { speed, down: [-1.0, 0.0, 0.0], duration: 0.0, frames: 40 }),
        temperature: super::heat::ROOM,
        dynamic: Vec::new(),
    };
    let (report, values) = study(&[&bar], &ask);
    let c = (ALUMINUM.e / ALUMINUM.density).sqrt();
    let lasts = 2.0 * 0.05 / c;
    let [began, ended] = report.contact.expect("it touches the floor");
    let area = 25e-6;
    let mass = ALUMINUM.density * area * 0.05;
    let mean = 2.0 * mass * speed / (ended - began).max(1e-12);
    println!(
        "a bar dropped from 1 m: on the floor {:.1} µs (2L/c {:.1} µs), pushed {:.0} N on average (ρcAv {:.0} N), at most {:.0} N; leaves at {:.2} m/s of {:.2}; {} steps of {:.3} µs; stress up to {:.1} MPa (ρcv {:.1} MPa); energy {:.4?} J",
        (ended - began) * 1e6,
        lasts * 1e6,
        mean,
        ALUMINUM.density * c * area * speed,
        report.peak_force,
        report.rebound,
        speed,
        report.steps,
        report.step * 1e6,
        report.max_stress.unwrap_or(0.0),
        ALUMINUM.density * c * speed * 1e-6,
        report.energy,
    );
    assert!((ended - began - lasts).abs() < 0.2 * lasts, "{} for {lasts}", ended - began);
    assert!(report.rebound > 0.75 * speed && report.rebound < 1.05 * speed, "{}", report.rebound);
    let rho_c_v = ALUMINUM.density * c * speed * 1e-6;
    let worst = report.max_stress.unwrap();
    assert!(worst > 0.8 * rho_c_v && worst < 1.6 * rho_c_v, "{worst} for {rho_c_v}");
    assert_eq!(values.len(), (report.fields * PER_NODE + report.extra) * report.used);
    assert!(report.energy[1] + report.energy[2] <= 1.02 * report.energy[0], "{:?}", report.energy);
}

/// The modes a study finds are kept, by all they were found from: a shock of the same parts held
/// the same way takes them, to the last bit, and gives what it gives with modes found anew; one
/// that wants fewer or more, or of a heavier part, finds its own.
#[test]
fn a_shock_takes_the_modes_a_study_of_the_same_parts_found() {
    // A cantilever of a length of its own, whose modes no other test finds.
    let beam = slab([0.0, 0.0, 0.0], [90.0, 10.0, 10.0]);
    let mut ask = cantilever(Analysis::Modes);
    ask.base.cells = [72, 8, 8];
    let (found, _) = study(&[&beam], &ask);
    let hz = |report: &DynamicReport| report.modes.iter().map(|m| m.frequency).collect::<Vec<_>>();
    assert!(found.converged && !found.reused && found.modes.len() == 6, "{found:?}");
    assert_eq!(found.bodies[0].across, 8.0, "eight cells across its side");

    ask.analysis = Analysis::Shock;
    ask.pulse = Some(Pulse { shape: Shape::HalfSine, peak: 100.0 * G, duration: 0.002 });
    let (shock, values) = study(&[&beam], &ask);
    assert!(shock.reused && hz(&shock) == hz(&found) && shock.iterations == found.iterations, "{shock:?}");
    // Found anew, the same to the last bit.
    Kept::forget();
    let (anew, again) = study(&[&beam], &ask);
    assert!(!anew.reused && hz(&anew) == hz(&shock) && again == values && anew.max_stress == shock.max_stress);

    ask.analysis = Analysis::Modes;
    ask.modes = 4;
    let (fewer, _) = study(&[&beam], &ask);
    assert!(!fewer.reused && fewer.modes.len() == 4);
    ask.modes = 8;
    let (more, _) = study(&[&beam], &ask);
    assert!(!more.reused && more.modes.len() == 8);
    ask.modes = 6;
    ask.base.materials[0].density *= 4.0;
    let (heavier, _) = study(&[&beam], &ask);
    assert!(!heavier.reused);
    for (heavy, light) in hz(&heavier).iter().zip(hz(&found)) {
        assert!((heavy * 2.0 / light - 1.0).abs() < 1e-3, "{heavy} for {light}");
    }
}

const GLASS: Material = Material { e: 82e9, nu: 0.206, density: 2510.0, yields: 50e6, conductivity: 1.1, heat: 840.0, expansion: 7.1e-6, ..ALUMINUM };
const PEEK: Material = Material { e: 3.6e9, nu: 0.4, density: 1320.0, yields: 100e6, conductivity: 0.25, heat: 1340.0, expansion: 47e-6, ..ALUMINUM };
const SILICON: Material = Material { e: 130e9, nu: 0.28, density: 2330.0, yields: 7e9, conductivity: 150.0, heat: 700.0, expansion: 2.6e-6, ..ALUMINUM };

/// A glass window 20 × 6 × 0.3 mm held at x = 0, on cells a third of a millimeter over `across`,
/// its underside `offset` of a cell above a plane of nodes; the grid's sides a multiple of 16, as
/// the app makes them.
fn window(across: f64, offset: f64) -> (DMSolid, DynamicAsk) {
    let t = 0.3;
    let h = t / across;
    let z = (2.0 + offset) * h;
    let plate = slab([0.0, 0.0, z], [20.0, 6.0, t]);
    let side = |mm: f64| ((mm / h).ceil() as usize + 4).div_ceil(16) * 16;
    let mut points = Vec::new();
    for j in 0..24 {
        for k in 0..6 {
            points.extend([0.0, (j as f64 + 0.5) * 0.25, z + (k as f64 + 0.5) * t / 6.0]);
        }
    }
    let mut ask = cantilever(Analysis::Modes);
    ask.base.cells = [side(20.0), side(6.0), side(t)];
    ask.base.spacing = h;
    ask.base.materials = vec![GLASS];
    ask.base.fixtures = vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points }];
    ask.modes = 1;
    (plate, ask)
}

/// A plate a cell thick rings as it should where its faces lie on the cells' faces, its bending
/// taken by the cells' incompatible modes; lying across two cells, half in each, it rings twice
/// as fast. Either way it is one cell across, fewer than its results are trusted at.
#[test]
fn a_plate_a_cell_thick_is_measured_as_one_cell_across() {
    // Euler–Bernoulli: f = (1.8751² / 2π) √(E t² / 12 ρ L⁴).
    let exact = 1.8751f64.powi(2) / (2.0 * PI) * (GLASS.e * 0.3e-3f64.powi(2) / (12.0 * GLASS.density * 20e-3f64.powi(4))).sqrt();
    let (plate, ask) = window(1.0, 0.0);
    let (on, _) = study(&[&plate], &ask);
    let (plate, ask) = window(1.0, 0.5);
    let (across, _) = study(&[&plate], &ask);
    let (f_on, f_across) = (on.modes[0].frequency, across.modes[0].frequency);
    println!("a plate a cell thick: {f_on:.0} Hz on the cells, {f_across:.0} Hz across them, {exact:.0} Hz by Euler–Bernoulli");
    assert!((f_on / exact - 1.0).abs() < 0.03, "{f_on} for {exact}");
    assert!(f_across > 1.5 * exact, "{f_across} for {exact}");
    for report in [&on, &across] {
        assert!((report.bodies[0].across - 1.0).abs() < 0.02 && (report.bodies[0].followed - 1.0).abs() < 0.02, "{:?}", report.bodies);
    }
}

/// An optical stack as a window holder is: a PEEK base 30 × 30 × 2 mm held by two screw pads at
/// one edge of its underside, a glass window 0.3 mm thick on it, a silicon die 0.5 mm thick on
/// that, and a PEEK rail along each side; on the grid the app makes for `resolution` cells along
/// the longest side.
fn optical_stack(resolution: usize, analysis: Analysis) -> (Vec<DMSolid>, DynamicAsk) {
    let solids = vec![
        slab([0.0, 0.0, 0.0], [30.0, 30.0, 2.0]),
        slab([5.0, 5.0, 2.0], [20.0, 20.0, 0.3]),
        slab([10.0, 10.0, 2.3], [10.0, 10.0, 0.5]),
        slab([0.0, 0.0, 2.0], [4.0, 30.0, 2.0]),
        slab([26.0, 0.0, 2.0], [4.0, 30.0, 2.0]),
    ];
    let (low, high) = ([0.0, 0.0, 0.0], [30.0, 30.0, 4.0]);
    let spacing = 30.0 / resolution as f64;
    let halvings = ((resolution as f64 + 2.0) / 4.0).log2().floor().clamp(0.0, 5.0) as u32;
    let block = 1usize << halvings;
    let mut cells = [0usize; 3];
    let mut origin = [0.0; 3];
    for a in 0..3 {
        let needed = (((high[a] - low[a]) / spacing - 1e-9).ceil() as usize) + 2;
        cells[a] = needed.max(1).div_ceil(block) * block;
        origin[a] = low[a] - spacing * (((cells[a] - needed) / 2 + 1) as f64);
    }
    let mut points = Vec::new();
    for j in 0..60 {
        for i in 0..60 {
            let (x, y) = ((i as f64 + 0.5) * 0.5, (j as f64 + 0.5) * 0.5);
            if x < 3.0 && ((y - 5.0).abs() < 2.0 || (y - 25.0).abs() < 2.0) {
                points.extend([x, y, 0.0]);
            }
        }
    }
    let mut ask = cantilever(analysis);
    ask.base.origin = origin;
    ask.base.cells = cells;
    ask.base.spacing = spacing;
    ask.base.materials = vec![PEEK, GLASS, SILICON, PEEK, PEEK];
    ask.base.fixtures = vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points }];
    ask.modes = 10;
    ask.pulse = Some(Pulse { shape: Shape::HalfSine, peak: 50.0 * G, duration: 0.001 });
    ask.psd = vec![[20.0, 0.04 * G * G], [2000.0, 0.04 * G * G]];
    (solids, ask)
}

/// How long a study of the modes of the optical stack takes at 96 cells, found and then kept,
/// and how far the share it tells strays from the share of the time taken: `cargo test
/// --release ninety_six -- --ignored --nocapture`; CELLS=… for another resolution, CLAMPED=1 to
/// hold the whole of the base's underside.
#[test]
#[ignore]
fn ninety_six_cells_of_an_optical_stack_ring() {
    let resolution = std::env::var("CELLS").ok().and_then(|s| s.parse().ok()).unwrap_or(96);
    let (solids, mut ask) = optical_stack(resolution, Analysis::Modes);
    if std::env::var("CLAMPED").is_ok() {
        let points = (0..3600).flat_map(|i| [(i % 60) as f64 * 0.5 + 0.25, (i / 60) as f64 * 0.5 + 0.25, 0.0]).collect();
        ask.base.fixtures = vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points }];
    }
    let breps: Vec<&Brep> = solids.iter().map(|s| &s.brep).collect();
    println!("grid {:?} at {:.4} mm", ask.base.cells, ask.base.spacing);
    Kept::forget();
    for round in ["found", "kept"] {
        let began = std::time::Instant::now();
        let told = std::sync::Mutex::new(Vec::new());
        let (report, _) = study_told(&breps, &[], &ask, None, &|share| told.lock().unwrap().push((began.elapsed().as_secs_f64(), share)))
            .expect("it is studied");
        let took = began.elapsed().as_secs_f64();
        let told = told.into_inner().unwrap();
        let stray = told.iter().map(|(t, share)| share - t / took).fold(0.0f64, |m, d| if d.abs() > m.abs() { d } else { m });
        let f: Vec<f64> = report.modes.iter().map(|m| m.frequency).collect();
        println!(
            "{round}: {f:.0?} Hz in {} steps, residual {:.1e}, converged {}, reused {}: {took:.2} s; the share told strays {stray:+.2} from the time",
            report.iterations, report.residual, report.converged, report.reused
        );
        let across: Vec<String> = report.bodies.iter().map(|b| format!("{:.1}", b.across)).collect();
        println!("cells across each part: {across:?}");
        for (t, share) in told.iter().step_by((told.len() / 12).max(1)) {
            print!("{:.0}%@{:.0}% ", share * 100.0, t / took * 100.0);
        }
        println!();
    }
}
