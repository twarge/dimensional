// SPDX-License-Identifier: Apache-2.0

//! The structural study against answers in closed form: a cantilever, a bar in tension, a plate
//! with a hole and a thick-walled cylinder under pressure, each built from real solids and
//! filled by casting rays, as a document's are.

use super::*;
use crate::{DMSolid, Op, run};
use std::f64::consts::PI;

fn solid(text: &str, inputs: &[&DMSolid]) -> DMSolid {
    let op: Op = serde_json::from_str(text).expect("the operation parses");
    let breps: Vec<&Brep> = inputs.iter().map(|s| &s.brep).collect();
    run(&op, &breps).expect("the operation builds")
}

fn slab(at: [f64; 3], size: [f64; 3]) -> DMSolid {
    solid(
        &format!(
            r#"{{"op":"block","frame":{{"o":[{},{},{}],"z":[0,0,1],"x":[1,0,0]}},"size":[{},{},{}],"name":"slab"}}"#,
            at[0], at[1], at[2], size[0], size[1], size[2]
        ),
        &[],
    )
}

fn cylinder(at: [f64; 3], radius: f64, height: f64) -> DMSolid {
    solid(
        &format!(
            r#"{{"op":"cylinder","frame":{{"o":[{},{},{}],"z":[0,0,1],"x":[1,0,0]}},"radius":{radius},"height":{height},"name":"rod"}}"#,
            at[0], at[1], at[2]
        ),
        &[],
    )
}

const ALUMINUM: Material = Material { e: 70e9, nu: 0.3, density: 2700.0, yields: 276e6, loss: 0.0, conductivity: 0.0, heat: 0.0, expansion: 0.0, brittle: false };

/// Points on a flat rectangle square to `axis` at `at`, from `low` to `high` on the other two,
/// `step` apart, each with its share of `total` newtons.
fn rectangle(axis: usize, at: f64, low: [f64; 2], high: [f64; 2], step: f64) -> Vec<f64> {
    let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
    let count = |a: usize| (((high[a] - low[a]) / step).round() as usize).max(1);
    let mut points = Vec::new();
    for j in 0..count(1) {
        for i in 0..count(0) {
            let mut p = [0.0; 3];
            p[axis] = at;
            p[u] = low[0] + (i as f64 + 0.5) * (high[0] - low[0]) / count(0) as f64;
            p[v] = low[1] + (j as f64 + 0.5) * (high[1] - low[1]) / count(1) as f64;
            points.extend(p);
        }
    }
    points
}

/// Each point of `points` with an even share of `total`.
fn spread(points: &[f64], total: [f64; 3]) -> Vec<f64> {
    let count = points.len() / 3;
    (0..count).flat_map(|_| total.map(|t| t / count as f64)).collect()
}

struct Solved {
    report: Report,
    nodes: Vec<f32>,
    ask: Ask,
}

impl Solved {
    fn node(&self, p: [f64; 3]) -> &[f32] {
        let n = self.ask.cells;
        let i: [usize; 3] = std::array::from_fn(|a| ((p[a] - self.ask.origin[a]) / self.ask.spacing).round() as usize);
        let at = i[0] + (n[0] + 1) * (i[1] + (n[1] + 1) * i[2]);
        &self.nodes[PER_NODE * at..PER_NODE * at + PER_NODE]
    }
}

fn solve(solids: &[&DMSolid], ask: Ask) -> Solved {
    let breps: Vec<&Brep> = solids.iter().map(|s| &s.brep).collect();
    let mut nodes = vec![0f32; PER_NODE * ask.nodes().unwrap()];
    // Told how far it has got as it goes: from zero, never back, and all of it at the end.
    let told = std::cell::RefCell::new(Vec::new());
    let report =
        study_told(&breps, &[], &ask, None, Some(&mut nodes), &|share| told.borrow_mut().push(share)).expect("it solves");
    let told = told.into_inner();
    assert!(told.len() > 3 && told[0] == 0.0 && told[told.len() - 1] == 1.0, "{told:?}");
    assert!(told.windows(2).all(|pair| pair[0] <= pair[1]), "{told:?}");
    assert!(report.converged, "{report:?}");
    assert!(report.unheld.is_empty(), "{report:?}");
    assert_eq!(report.missed, 0);
    // What the fixtures push back with is what is put on.
    let total = report.applied.iter().map(|a| a * a).sum::<f64>().sqrt();
    for d in 0..3 {
        assert!((report.applied[d] + report.reaction[d]).abs() < 1e-5 * total, "{report:?}");
    }
    Solved { report, nodes, ask }
}

/// A cube's stiffness moves nothing for moving or turning it whole, and is symmetric.
#[test]
fn a_cube_resists_no_rigid_motion() {
    let cube = Cube::new(0.3);
    for i in 0..24 {
        for j in 0..24 {
            assert!((cube.k[i * 24 + j] - cube.k[j * 24 + i]).abs() < 1e-12);
        }
    }
    let corner = |c: usize| [(c & 1) as f64, (c >> 1 & 1) as f64, (c >> 2 & 1) as f64];
    let motions: Vec<Box<dyn Fn([f64; 3]) -> [f64; 3]>> = vec![
        Box::new(|_| [1.0, 0.0, 0.0]),
        Box::new(|_| [0.0, 1.0, 0.0]),
        Box::new(|_| [0.0, 0.0, 1.0]),
        Box::new(|p| [-p[1], p[0], 0.0]),
        Box::new(|p| [0.0, -p[2], p[1]]),
        Box::new(|p| [p[2], 0.0, -p[0]]),
    ];
    for motion in &motions {
        let u: Vec<f64> = (0..8).flat_map(|c| motion(corner(c))).collect();
        for i in 0..24 {
            let f: f64 = (0..24).map(|j| cube.k[i * 24 + j] * u[j]).sum();
            assert!(f.abs() < 1e-12, "{f}");
        }
    }
    // A stretch along x of strain 1 is a stress of E/(1−ν²)·… in plane strain: check σxx at
    // a corner for u = (x, 0, 0) against D₁₁.
    let u: Vec<f64> = (0..8).flat_map(|c| [corner(c)[0], 0.0, 0.0]).collect();
    let d = elasticity(0.3);
    for c in 0..8 {
        let sxx: f64 = (0..24).map(|j| cube.stress[c][j] * u[j]).sum();
        assert!((sxx - d[0][0]).abs() < 1e-12, "{sxx}");
    }
}

/// A cube bent purely, u = (xz, 0, −x²/2) and the rest, is bent exactly: the incompatible modes
/// take away the shear a plain brick would lock with. Its energy is that of the exact field.
#[test]
fn a_cube_bends_without_locking() {
    let nu = 0.0;
    let cube = Cube::new(nu);
    let corner = |c: usize| [(c & 1) as f64 - 0.5, (c >> 1 & 1) as f64 - 0.5, (c >> 2 & 1) as f64 - 0.5];
    // Curvature 1 about y: ε_xx = z, nothing else, with ν = 0.
    let u: Vec<f64> = (0..8).flat_map(|c| { let p = corner(c); [p[0] * p[2], 0.0, -p[0] * p[0] / 2.0] }).collect();
    let energy: f64 = (0..24).map(|i| u[i] * (0..24).map(|j| cube.k[i * 24 + j] * u[j]).sum::<f64>()).sum::<f64>() / 2.0;
    // ∫ E z²/2 over a unit cube = 1/24.
    assert!((energy - 1.0 / 24.0).abs() < 1e-12, "{energy}");
}

/// A cantilever L = 100, 10 × 10 mm, fixed at one end with 100 N down on the other. The tip
/// moves PL³/3EI + PL/κGA, and the bending stress along the top is M c / I.
#[test]
fn a_cantilever_deflects_by_pl3_over_3ei() {
    let (l, side, p) = (100.0, 10.0, 100.0);
    let beam = slab([0.0, 0.0, 0.0], [l, side, side]);
    let spacing = 1.25;
    let ask = Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [80, 8, 8],
        spacing,
        materials: vec![ALUMINUM],
        fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [side, side], 0.25) }],
        loads: {
            let points = rectangle(0, l, [0.0, 0.0], [side, side], 0.25);
            let forces = spread(&points, [0.0, 0.0, -p]);
            vec![Load { body: 1, points, forces }]
        },
        acceleration: [0.0; 3],
        tolerance: 1e-9,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&beam], ask);
    let e = ALUMINUM.e;
    let i = (side * 1e-3).powi(4) / 12.0;
    let g = e / (2.0 * (1.0 + ALUMINUM.nu));
    let a = (side * 1e-3).powi(2);
    let want = p * (l * 1e-3).powi(3) / (3.0 * e * i) + p * l * 1e-3 / (5.0 / 6.0 * g * a);
    // The tip: the mean of its face's nodes.
    let mut tip = 0.0;
    for j in 0..=8 {
        for k in 0..=8 {
            tip += solved.node([l, j as f64 * spacing, k as f64 * spacing])[2] as f64;
        }
    }
    let tip = -tip / 81.0 * 1e-3;
    println!("cantilever tip {:.4} mm, PL³/3EI + shear {:.4} mm, {} steps, {} levels", tip * 1e3, want * 1e3, solved.report.iterations, solved.report.levels);
    assert!((tip - want).abs() < 0.03 * want, "{tip} for {want}");
    // Bending stress along the top, away from the fixed end.
    for x in [20.0, 50.0, 80.0] {
        let sxx = solved.node([x, side / 2.0, side])[3] as f64;
        let want = p * (l - x) * 1e-3 * (side / 2.0 * 1e-3) / i * 1e-6;
        println!("  σxx at x = {x}: {sxx:.2} MPa, Mc/I {want:.2} MPa");
        assert!((sxx - want).abs() < 0.03 * want, "{sxx} for {want} at {x}");
    }
    // And at the root, where Mc/I is 60 MPa, the fixed face adds a little.
    let root = solved.node([0.0, side / 2.0, side])[3] as f64;
    println!("  σxx at the root: {root:.2} MPa, Mc/I {:.2} MPa", p * l * 1e-3 * 5e-3 / i * 1e-6);
}

/// A bar 50 × 10 × 10 on rollers at one end and its two sides, pulled by 1000 N: 10 MPa
/// everywhere, stretched FL/EA, and thinned by ν of that strain.
#[test]
fn a_bar_in_tension_stretches_by_fl_over_ea() {
    let (l, side, force) = (50.0, 10.0, 1000.0);
    let bar = slab([0.0, 0.0, 0.0], [l, side, side]);
    let face = |axis: usize, low: [f64; 2], high: [f64; 2]| rectangle(axis, 0.0, low, high, 0.5);
    let ask = Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [40, 8, 8],
        spacing: 1.25,
        materials: vec![ALUMINUM],
        fixtures: vec![
            Fixture { kind: Hold::Roller, axis: 0, body: 1, points: face(0, [0.0, 0.0], [side, side]) },
            Fixture { kind: Hold::Roller, axis: 1, body: 1, points: face(1, [0.0, 0.0], [side, l]) },
            Fixture { kind: Hold::Roller, axis: 2, body: 1, points: face(2, [0.0, 0.0], [l, side]) },
        ],
        loads: {
            let points = rectangle(0, l, [0.0, 0.0], [side, side], 0.5);
            let forces = spread(&points, [force, 0.0, 0.0]);
            vec![Load { body: 1, points, forces }]
        },
        acceleration: [0.0; 3],
        tolerance: 1e-10,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&bar], ask);
    let area = (side * 1e-3).powi(2);
    let stretch = force * l * 1e-3 / (ALUMINUM.e * area) * 1e3;
    let end = solved.node([l, 5.0, 5.0])[0] as f64;
    let thin = solved.node([25.0, side, 5.0])[1] as f64;
    let sxx = solved.node([25.0, 5.0, 5.0])[3] as f64;
    let want_thin = -ALUMINUM.nu * force / area / ALUMINUM.e * side;
    println!("bar: stretch {end:.6} mm for {stretch:.6}, thinning {thin:.7} mm for {want_thin:.7}, σ {sxx:.4} MPa for 10");
    assert!((end - stretch).abs() < 0.005 * stretch, "{end} for {stretch}");
    assert!((thin - want_thin).abs() < 0.01 * want_thin.abs(), "{thin} for {want_thin}");
    assert!((sxx - 10.0).abs() < 0.05, "{sxx}");
    // The largest is where the load's points meet the end face, a little lumpy.
    let largest = solved.report.max_stress.unwrap();
    assert!(largest > 9.9 && largest < 11.5, "{largest}");
    assert!((solved.report.bodies[0].min_safety.unwrap() - 276.0 / largest).abs() < 1e-9);
}

/// A plate 80 wide (y) with a hole of 20 in the middle, pulled along x by 10 MPa: the peak at
/// the hole's edge is Heywood's K_t = 2 + (1 − d/W)³ times the net section's stress. A quarter,
/// with planes of symmetry along x = 0 and y = 0.
#[test]
fn a_plate_with_a_hole_concentrates_stress_about_three_times() {
    let (half_length, half_width, radius, thick) = (40.0, 20.0, 5.0, 1.0);
    let plate = slab([0.0, 0.0, 0.0], [half_length, half_width, thick]);
    let hole = cylinder([0.0, 0.0, -1.0], radius, thick + 2.0);
    let quarter = solid(r#"{"op":"difference"}"#, &[&plate, &hole]);
    let spacing = 0.25;
    let stress = 10.0;
    let ask = Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [160, 80, 8],
        spacing,
        materials: vec![ALUMINUM],
        fixtures: vec![
            Fixture { kind: Hold::Roller, axis: 0, body: 1, points: rectangle(0, 0.0, [radius, 0.0], [half_width, thick], 0.1) },
            Fixture { kind: Hold::Roller, axis: 1, body: 1, points: rectangle(1, 0.0, [0.0, radius], [thick, half_length], 0.1) },
            Fixture { kind: Hold::Roller, axis: 2, body: 1, points: rectangle(2, 0.0, [radius, radius], [half_length, half_width], 0.1)
                .chunks(3).filter(|p| p[0].hypot(p[1]) > radius + 0.1).flatten().copied().collect() },
        ],
        loads: {
            let points = rectangle(0, half_length, [0.0, 0.0], [half_width, thick], 0.1);
            let forces = spread(&points, [stress * half_width * thick, 0.0, 0.0]);
            vec![Load { body: 1, points, forces }]
        },
        acceleration: [0.0; 3],
        tolerance: 1e-8,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&quarter], ask);
    let ratio = 2.0 * radius / (2.0 * half_width);
    let kt = 2.0 + (1.0 - ratio).powi(3);
    let want = kt * stress / (1.0 - ratio);
    // The peak: σxx at the top of the hole, x = 0, y = r, through the thickness.
    let peak = (0..=4).map(|k| solved.node([0.0, radius, k as f64 * spacing])[3] as f64).sum::<f64>() / 5.0;
    let largest = solved.report.max_stress.unwrap();
    println!(
        "plate with a hole: σxx at the hole {peak:.2} MPa ({:.3} × net), largest von Mises {largest:.2} MPa, Heywood {want:.2} MPa (K_t {kt:.3}); {} steps, {} levels",
        peak / (stress / (1.0 - ratio)), solved.report.iterations, solved.report.levels
    );
    assert!((peak - want).abs() < 0.1 * want, "{peak} for {want}");
    // Far from the hole, the stress is the stress put on.
    let far = solved.node([half_length - 2.0, half_width / 2.0, 0.5])[3] as f64;
    assert!((far - stress).abs() < 0.05 * stress, "{far}");
}

/// A thick-walled cylinder, bore 10 and outside 20, with 10 MPa in the bore and open ends
/// (Lamé): σθ = p(b² + a²)/(b² − a²) at the bore, and the bore grows by a/E (σθ − ν σr).
/// A quarter, with planes of symmetry along x = 0 and y = 0, sliding on z = 0.
#[test]
fn a_thick_cylinder_under_pressure_follows_lame() {
    let (a, b, height, pressure) = (10.0, 20.0, 2.0, 10.0);
    let outer = cylinder([0.0, 0.0, 0.0], b, height);
    let inner = cylinder([0.0, 0.0, -1.0], a, height + 2.0);
    let ring = solid(r#"{"op":"difference"}"#, &[&outer, &inner]);
    let corner = slab([0.0, 0.0, -1.0], [b + 1.0, b + 1.0, height + 2.0]);
    let quarter = solid(r#"{"op":"intersection"}"#, &[&ring, &corner]);
    let spacing = 0.25;
    // The bore, a little at a time, each point pushed outward by its share of p·dA.
    let (mut points, mut forces) = (Vec::new(), Vec::new());
    let (around, up) = (400, 20);
    for j in 0..up {
        for i in 0..around {
            let theta = (i as f64 + 0.5) / around as f64 * PI / 2.0;
            let z = (j as f64 + 0.5) / up as f64 * height;
            let area = a * PI / 2.0 / around as f64 * height / up as f64;
            points.extend([a * theta.cos(), a * theta.sin(), z]);
            forces.extend([pressure * area * theta.cos(), pressure * area * theta.sin(), 0.0]);
        }
    }
    let ask = Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [80, 80, 8],
        spacing,
        materials: vec![ALUMINUM],
        fixtures: vec![
            Fixture { kind: Hold::Roller, axis: 0, body: 1, points: rectangle(0, 0.0, [a, 0.0], [b, height], 0.1) },
            Fixture { kind: Hold::Roller, axis: 1, body: 1, points: rectangle(1, 0.0, [0.0, a], [height, b], 0.1) },
            Fixture {
                kind: Hold::Roller, axis: 2, body: 1,
                points: rectangle(2, 0.0, [0.0, 0.0], [b, b], 0.1).chunks(3)
                    .filter(|p| { let r = p[0].hypot(p[1]); r > a + 0.05 && r < b - 0.05 }).flatten().copied().collect(),
            },
        ],
        loads: vec![Load { body: 1, points, forces }],
        acceleration: [0.0; 3],
        tolerance: 1e-8,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&quarter], ask);
    let hoop = |r: f64| pressure * a * a / (b * b - a * a) * (1.0 + b * b / (r * r));
    let radial = |r: f64| pressure * a * a / (b * b - a * a) * (1.0 - b * b / (r * r));
    let grows = a / (ALUMINUM.e * 1e-6) * (hoop(a) - ALUMINUM.nu * radial(a));
    // Along x = 0, the bore's point is at y = a, and σθ is σxx there.
    let bore = solved.node([0.0, a, 1.0]);
    let middle = solved.node([0.0, 15.0, 1.0]);
    println!(
        "Lamé: bore grows {:.5} mm for {grows:.5}; σθ at the bore {:.2} MPa for {:.2}, at r = 15 {:.2} MPa for {:.2}; {} steps",
        bore[1], bore[3], hoop(a), middle[3], hoop(15.0), solved.report.iterations
    );
    assert!((bore[1] as f64 - grows).abs() < 0.03 * grows);
    assert!((middle[3] as f64 - hoop(15.0)).abs() < 0.05 * hoop(15.0));
    assert!((bore[3] as f64 - hoop(a)).abs() < 0.1 * hoop(a));
}

/// Two blocks side by side, only one held: the other is bonded to it where they touch, and
/// carries its load through. One block alone in the air is not held, and says so.
#[test]
fn touching_parts_are_bonded_and_a_loose_one_is_not_held() {
    let first = slab([0.0, 0.0, 0.0], [10.0, 10.0, 10.0]);
    let second = slab([10.0, 0.0, 0.0], [10.0, 10.0, 10.0]);
    let loose = slab([30.0, 0.0, 0.0], [5.0, 10.0, 10.0]);
    let ask = |materials: usize| Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [40, 10, 10],
        spacing: 1.0,
        materials: vec![ALUMINUM; materials],
        fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [10.0, 10.0], 0.5) }],
        loads: {
            let points = rectangle(0, 20.0, [0.0, 0.0], [10.0, 10.0], 0.5);
            let forces = spread(&points, [500.0, 0.0, 0.0]);
            vec![Load { body: 2, points, forces }]
        },
        acceleration: [0.0; 3],
        tolerance: 1e-9,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&first, &second], ask(2));
    assert!(solved.report.bodies.iter().all(|b| b.held));
    assert!(solved.node([20.0, 5.0, 5.0])[0] > 0.0);
    let breps = [&first.brep, &second.brep, &loose.brep];
    let report = study(&breps, &ask(3), None, None).expect("it reports");
    assert_eq!(report.unheld, vec![3]);
}

/// Gravity on a cantilever: the uniform load wL⁴/8EI, w = ρgA.
#[test]
fn gravity_bends_a_cantilever_by_wl4_over_8ei() {
    let (l, side) = (100.0, 10.0);
    let beam = slab([0.0, 0.0, 0.0], [l, side, side]);
    let spacing = 1.25;
    let ask = Ask {
        origin: [0.0, 0.0, 0.0],
        cells: [80, 8, 8],
        spacing,
        materials: vec![ALUMINUM],
        fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [side, side], 0.25) }],
        loads: Vec::new(),
        acceleration: [0.0, 0.0, -9.81],
        tolerance: 1e-9,
        iterations: 500,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    };
    let solved = solve(&[&beam], ask);
    let a = (side * 1e-3).powi(2);
    let i = (side * 1e-3).powi(4) / 12.0;
    let w = ALUMINUM.density * 9.81 * a;
    let want = w * (l * 1e-3).powi(4) / (8.0 * ALUMINUM.e * i) * 1e3;
    let tip = -solved.node([l, side / 2.0, side / 2.0])[2] as f64;
    println!("gravity: tip {tip:.6} mm for wL⁴/8EI {want:.6} mm, weight {:.4} N", solved.report.applied[2]);
    assert!((solved.report.applied[2] + w * l * 1e-3).abs() < 0.01 * w * l * 1e-3);
    assert!((tip - want).abs() < 0.04 * want, "{tip} for {want}");
}

/// The bracket of the example: a base bolted through two holes and an upright arm pushed at
/// its top, in a metal and in plastics. The smoother's damping follows Poisson's ratio: fixed
/// at what suits steel, it diverged on aluminum's 0.33 and the solve took 1551 steps, not 20.
#[test]
fn a_bolted_bracket_converges_quickly_whatever_it_is_made_of() {
    let spacing = 1.8;
    let base = slab([0.0, 0.0, 0.0], [60.0, 50.0, 6.0]);
    let arm = slab([24.0, 15.0, 6.0], [12.0, 20.0, 80.0]);
    let joined = solid(r#"{"op":"union"}"#, &[&base, &arm]);
    let one = cylinder([12.0, 25.0, -2.0], 3.3, 10.0);
    let two = cylinder([48.0, 25.0, -2.0], 3.3, 10.0);
    let less = solid(r#"{"op":"difference"}"#, &[&joined, &one]);
    let bracket = solid(r#"{"op":"difference"}"#, &[&less, &two]);
    let mut held = Vec::new();
    for center in [12.0, 48.0] {
        for j in 0..12 {
            for i in 0..40 {
                let theta = (i as f64 + 0.5) / 40.0 * 2.0 * PI;
                held.extend([center + 3.3 * theta.cos(), 25.0 + 3.3 * theta.sin(), (j as f64 + 0.5) / 2.0]);
            }
        }
    }
    let points = rectangle(2, 86.0, [24.0, 15.0], [36.0, 35.0], 0.5);
    let forces = spread(&points, [-200.0, 0.0, 0.0]);
    // As a document's grid is: the parts' low sides a cell in, sides in sixteens of cells.
    let pad = |c: f64| ((c / spacing).ceil() as usize + 2).div_ceil(16) * 16;
    for nu in [0.29, 0.33, 0.40, 0.46] {
        let ask = Ask {
            origin: [-spacing; 3],
            cells: [pad(60.0), pad(50.0), pad(86.0)],
            spacing,
            materials: vec![Material { nu, ..ALUMINUM }],
            fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: held.clone() }],
            loads: vec![Load { body: 1, points: points.clone(), forces: forces.clone() }],
            acceleration: [0.0; 3],
            tolerance: 1e-8,
            iterations: 200,
            samples: 2,
            contact: Touch::Bonded,
            contacts: Vec::new(),
            temperatures: Vec::new(),
        };
        let solved = solve(&[&bracket], ask);
        let tip = -solved.node([30.0, 25.0, 86.0])[0];
        println!("bracket, ν {nu}: {} steps, {} levels, tip {tip:.4} mm", solved.report.iterations, solved.report.levels);
        assert!(solved.report.iterations < 50, "ν {nu}: {} steps", solved.report.iterations);
        // The arm alone, PL³/3EI, is 0.17 mm; the base gives a little more.
        assert!(tip > 0.17 && tip < 0.3, "{tip}");
    }
}

/// A study asked for through the C ABI stops where it is when its `told` says not to go on, and
/// fails with the message "stopped": what a window does with a study whose parts have moved on.
/// One told to go on is solved as ever.
#[test]
fn a_study_told_to_stop_stops() {
    use std::ffi::{CStr, CString, c_char, c_void};
    let beam = slab([0.0, 0.0, 0.0], [100.0, 10.0, 10.0]);
    let held: Vec<f64> = rectangle(0, 0.0, [0.0, 0.0], [10.0, 10.0], 0.25);
    let ask = serde_json::json!({
        "origin": [0.0, 0.0, 0.0], "cells": [80, 8, 8], "spacing": 1.25,
        "materials": [{"e": ALUMINUM.e, "nu": ALUMINUM.nu, "density": ALUMINUM.density}],
        "fixtures": [{"kind": "fixed", "body": 1, "points": held}],
        "acceleration": [0.0, 0.0, -9.81],
    });
    let json = CString::new(ask.to_string()).unwrap();
    /// How many times it has been told, and after how many it says to stop.
    struct Asked {
        told: usize,
        stop_after: usize,
    }
    extern "C" fn told(_share: f64, context: *mut c_void) -> bool {
        // SAFETY: the test passes its `Asked`, which outlives the study.
        let asked = unsafe { &mut *(context as *mut Asked) };
        asked.told += 1;
        asked.told <= asked.stop_after
    }
    let solids = [&beam as *const DMSolid];
    let run = |stop_after: usize| {
        let mut asked = Asked { told: 0, stop_after };
        let mut error: *mut c_char = std::ptr::null_mut();
        // SAFETY: one live solid, a C string, no numbers asked for, and `asked` outlives the call.
        let result = unsafe {
            crate::dm_structural_study(
                solids.as_ptr(), 1, json.as_ptr(), std::ptr::null_mut(), std::ptr::null_mut(), Some(told),
                &mut asked as *mut Asked as *mut c_void, &mut error,
            )
        };
        let said = |text: *mut c_char| {
            (!text.is_null()).then(|| {
                // SAFETY: the kernel gave it, and it is given back.
                let words = unsafe { CStr::from_ptr(text) }.to_string_lossy().into_owned();
                unsafe { crate::dm_string_free(text) };
                words
            })
        };
        (said(result), said(error), asked.told)
    };
    // Stopped once it has begun to solve: no report, and the message says why.
    let (report, error, times) = run(3);
    assert!(report.is_none(), "{report:?}");
    assert_eq!(error.as_deref(), Some("stopped"));
    assert_eq!(times, 4, "it stops at the first time it is told not to go on");
    // Never stopped: solved, told all the way.
    let (report, error, times) = run(usize::MAX);
    assert!(report.is_some() && error.is_none(), "{error:?}");
    assert!(times > 4, "{times}");
}

// MARK: Brittle solids, warmth, and contacts that are not bonded

const GLASS: Material = Material {
    e: 82e9, nu: 0.206, density: 2510.0, yields: 40e6, loss: 0.0, conductivity: 0.0, heat: 0.0, expansion: 7.1e-6, brittle: true,
};
const STEEL: Material = Material {
    e: 205e9, nu: 0.29, density: 7870.0, yields: 370e6, loss: 0.0, conductivity: 0.0, heat: 0.0, expansion: 11.5e-6, brittle: false,
};
const PEEK: Material = Material {
    e: 3.7e9, nu: 0.40, density: 1300.0, yields: 98e6, loss: 0.0, conductivity: 0.0, heat: 0.0, expansion: 47e-6, brittle: false,
};

/// An ask with nothing on it yet: a grid, its materials, and the rest to be said.
fn bare(cells: [usize; 3], spacing: f64, materials: Vec<Material>) -> Ask {
    Ask {
        origin: [0.0, 0.0, 0.0],
        cells,
        spacing,
        materials,
        fixtures: Vec::new(),
        loads: Vec::new(),
        acceleration: [0.0; 3],
        tolerance: 1e-10,
        iterations: 1000,
        samples: 2,
        contact: Touch::Bonded,
        contacts: Vec::new(),
        temperatures: Vec::new(),
    }
}

/// Solved, without what `solve` asks of a study that is loaded: warmth puts no force on.
fn solve_warm(solids: &[&DMSolid], ask: Ask) -> Solved {
    let breps: Vec<&Brep> = solids.iter().map(|s| &s.brep).collect();
    let mut nodes = vec![0f32; PER_NODE * ask.nodes().unwrap()];
    let report = study(&breps, &ask, None, Some(&mut nodes)).expect("it solves");
    assert!(report.converged, "{report:?}");
    assert!(report.unheld.is_empty(), "{report:?}");
    Solved { report, nodes, ask }
}

/// A glass plate 60 long, 20 wide and 4 thick, held at one end and pushed down 20 N at the
/// other. Along its top, σ₁ = σxx = 6P(L − x)/(b t²); glass is judged by that, the largest
/// principal stress, against its strength. Squeezed instead, glass is in no danger at all,
/// where a metal of the same figures would be judged by its von Mises stress.
#[test]
fn glass_in_bending_is_judged_by_its_largest_principal_stress() {
    let (l, b, t, p) = (60.0, 20.0, 4.0, 20.0);
    let plate = slab([0.0, 0.0, 0.0], [l, b, t]);
    let spacing = 0.5;
    let mut ask = bare([120, 40, 8], spacing, vec![GLASS]);
    ask.fixtures = vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [b, t], 0.1) }];
    let points = rectangle(0, l, [0.0, 0.0], [b, t], 0.1);
    let forces = spread(&points, [0.0, 0.0, -p]);
    ask.loads = vec![Load { body: 1, points, forces }];
    let solved = solve(&[&plate], ask);
    for x in [15.0, 30.0, 45.0] {
        let node = solved.node([x, b / 2.0, t]);
        let sigma: Vec<f64> = node[3..9].iter().map(|&v| v as f64).collect();
        let first = largest_principal(&sigma);
        let want = 6.0 * p * (l - x) * 1e-3 / (b * 1e-3 * (t * 1e-3).powi(2)) * 1e-6;
        println!("glass: σ₁ at x = {x} on top {first:.3} MPa, 6P(L−x)/bt² {want:.3} MPa");
        assert!((first - want).abs() < 0.03 * want, "{first} for {want} at {x}");
    }
    let body = &solved.report.bodies[0];
    let (largest, safety) = (body.max_principal.unwrap(), body.min_safety.unwrap());
    assert!((safety - 40.0 / largest).abs() < 1e-9 * safety, "{safety} for 40 / {largest}");

    // Squeezed along its length: no tension anywhere, so nothing to break it.
    let mut squeeze = bare([120, 40, 8], spacing, vec![GLASS]);
    squeeze.fixtures = vec![
        Fixture { kind: Hold::Roller, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [b, t], 0.1) },
        Fixture { kind: Hold::Roller, axis: 1, body: 1, points: rectangle(1, 0.0, [0.0, 0.0], [t, l], 0.25) },
        Fixture { kind: Hold::Roller, axis: 2, body: 1, points: rectangle(2, 0.0, [0.0, 0.0], [l, b], 0.25) },
    ];
    let points = rectangle(0, l, [0.0, 0.0], [b, t], 0.1);
    let forces = spread(&points, [-800.0, 0.0, 0.0]);
    squeeze.loads = vec![Load { body: 1, points, forces }];
    let squeezed = solve(&[&plate], squeeze);
    let body = &squeezed.report.bodies[0];
    println!("glass squeezed: von Mises {:.2} MPa, largest principal {:.3} MPa, safety {:?}", body.max_stress.unwrap(), body.max_principal.unwrap(), body.min_safety);
    assert!(body.max_stress.unwrap() > 9.0);
    assert!(body.max_principal.unwrap() < 0.1 * body.max_stress.unwrap());
    assert!(body.min_safety.unwrap() > 10.0 * 40.0 / body.max_stress.unwrap());
}

/// A bar held at both ends on rollers, free to thin, warmed 100 K: it cannot grow, and is
/// squeezed by E α ΔT. The same bar held at one end only grows by α ΔT L, unstressed.
#[test]
fn a_warmed_bar_held_at_both_ends_is_squeezed_by_e_alpha_dt() {
    let (l, side, warmer) = (40.0, 8.0, 100.0);
    let bar = slab([0.0, 0.0, 0.0], [l, side, side]);
    let rollers = |both: bool| {
        let mut out = vec![
            Fixture { kind: Hold::Roller, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [side, side], 0.5) },
            Fixture { kind: Hold::Roller, axis: 1, body: 1, points: rectangle(1, 0.0, [0.0, 0.0], [side, l], 0.5) },
            Fixture { kind: Hold::Roller, axis: 2, body: 1, points: rectangle(2, 0.0, [0.0, 0.0], [l, side], 0.5) },
        ];
        if both {
            out.push(Fixture { kind: Hold::Roller, axis: 0, body: 1, points: rectangle(0, l, [0.0, 0.0], [side, side], 0.5) });
        }
        out
    };
    let mut ask = bare([40, 8, 8], 1.0, vec![STEEL]);
    ask.fixtures = rollers(true);
    ask.temperatures = vec![warmer as f32; 40 * 8 * 8];
    let held = solve_warm(&[&bar], ask);
    let sxx = held.node([20.0, 4.0, 4.0])[3] as f64;
    let want = -STEEL.e * STEEL.expansion * warmer * 1e-6;
    let syy = held.node([20.0, 4.0, 4.0])[4] as f64;
    println!("warmed bar held: σxx {sxx:.2} MPa for −EαΔT {want:.2}, σyy {syy:.4}");
    assert!((sxx - want).abs() < 0.005 * want.abs(), "{sxx} for {want}");
    assert!(syy.abs() < 0.005 * want.abs());
    // The rollers push back with E α ΔT A, and what is put on is nothing.
    assert!((held.report.reaction[0]).abs() < 1e-6 * want.abs() * side * side);

    let mut ask = bare([40, 8, 8], 1.0, vec![STEEL]);
    ask.fixtures = rollers(false);
    ask.temperatures = vec![warmer as f32; 40 * 8 * 8];
    let free = solve_warm(&[&bar], ask);
    let grown = free.node([l, 4.0, 4.0])[0] as f64;
    let want = STEEL.expansion * warmer * l;
    println!("warmed bar free: grows {grown:.5} mm for αΔTL {want:.5}, largest stress {:.2e} MPa", free.report.max_stress.unwrap());
    assert!((grown - want).abs() < 1e-3 * want, "{grown} for {want}");
    assert!(free.report.max_stress.unwrap() < 1e-3 * STEEL.e * STEEL.expansion * warmer * 1e-6);
}

/// A bimetal strip, steel under aluminum, each a millimeter thick, 2 wide and 60 long, held at
/// one end and warmed 100 K: it curls toward the steel by Timoshenko's curvature
/// κ = 6 (α₂ − α₁) ΔT (1 + m)² / (h [3 (1 + m)² + (1 + m n)(m² + 1/(m n))]), m = t₁/t₂, n = E₁/E₂.
/// The curvature is read from the deflection at three stations clear of the held end.
#[test]
fn a_bimetal_strip_warmed_curls_by_timoshenko() {
    let (l, w, t, warmer) = (60.0, 2.0, 1.0, 100.0);
    let steel = slab([0.0, 0.0, 0.0], [l, w, t]);
    let aluminum = slab([0.0, 0.0, t], [l, w, t]);
    let spacing = 0.25;
    let cells = [240, 8, 8];
    let mut ask = bare(cells, spacing, vec![STEEL, Material { expansion: 23.6e-6, ..ALUMINUM }]);
    ask.fixtures = vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: rectangle(0, 0.0, [0.0, 0.0], [w, 2.0 * t], 0.05) }];
    ask.temperatures = vec![warmer as f32; cells[0] * cells[1] * cells[2]];
    let solved = solve_warm(&[&steel, &aluminum], ask);
    let (e1, e2, a1, a2) = (STEEL.e, ALUMINUM.e, STEEL.expansion, 23.6e-6);
    let (m, n, h) = (1.0, e1 / e2, 2.0 * t * 1e-3);
    let kappa = 6.0 * (a2 - a1) * warmer * (1.0 + m) * (1.0 + m) / (h * (3.0 * (1.0 + m) * (1.0 + m) + (1.0 + m * n) * (m * m + 1.0 / (m * n))));
    let rise = |x: f64| {
        let mut sum = 0.0;
        for j in 0..=8 {
            sum += solved.node([x, j as f64 * spacing, t])[2] as f64;
        }
        sum / 9.0 * 1e-3
    };
    let (x1, x2, x3) = (20.0, 40.0, 60.0);
    let found = (rise(x3) - 2.0 * rise(x2) + rise(x1)) / ((x2 - x1) * 1e-3).powi(2);
    println!("bimetal: κ {found:.4} /m for Timoshenko {kappa:.4} /m; tip rises {:.4} mm", rise(l) * 1e3);
    // Toward the steel, which grows less: down, with the aluminum on top.
    assert!(found < 0.0);
    assert!((-found - kappa).abs() < 0.03 * kappa, "{found} for {kappa}");
}

/// Two blocks 10 mm a side, aluminum under PEEK, pressed together by 1 MPa: a quarter of each
/// on planes of symmetry, the lower one on rollers. Frictionless, each is squeezed alone and
/// spreads by its own Poisson's ratio, ν p x / E, where bonded the stiffer one holds the softer
/// back where they meet. Pulled instead, the PEEK block comes away: nothing else holds it.
#[test]
fn blocks_pressed_together_bear_and_pulled_apart_separate() {
    let lower = slab([0.0, 0.0, 0.0], [10.0, 10.0, 10.0]);
    let upper = slab([0.0, 0.0, 10.0], [10.0, 10.0, 10.0]);
    let al = Material { nu: 0.33, ..ALUMINUM };
    let ask = |touch: Touch, pressure: f64| {
        let mut ask = bare([10, 10, 20], 1.0, vec![al, PEEK]);
        ask.contact = touch;
        ask.fixtures = vec![
            Fixture { kind: Hold::Roller, axis: 2, body: 1, points: rectangle(2, 0.0, [0.0, 0.0], [10.0, 10.0], 0.25) },
        ];
        for body in 1..=2 {
            let z = 10.0 * (body - 1) as f64;
            ask.fixtures.push(Fixture { kind: Hold::Roller, axis: 0, body, points: rectangle(0, 0.0, [0.0, z], [10.0, z + 10.0], 0.25) });
            ask.fixtures.push(Fixture { kind: Hold::Roller, axis: 1, body, points: rectangle(1, 0.0, [z, 0.0], [z + 10.0, 10.0], 0.25) });
        }
        let points = rectangle(2, 20.0, [0.0, 0.0], [10.0, 10.0], 0.25);
        let forces = spread(&points, [0.0, 0.0, -pressure * 100.0]);
        ask.loads = vec![Load { body: 2, points, forces }];
        ask
    };
    // Just above where they meet, a cell into the PEEK.
    let spread_of = |s: &Solved| s.node([10.0, 5.0, 11.0])[0] as f64;
    let want = PEEK.nu * 1e6 * 10.0 / PEEK.e;
    let free = solve(&[&lower, &upper], ask(Touch::Frictionless, 1.0));
    let bonded = solve(&[&lower, &upper], ask(Touch::Bonded, 1.0));
    let szz = free.node([5.0, 5.0, 15.0])[5] as f64;
    let sxx = free.node([5.0, 5.0, 12.0])[3] as f64;
    println!(
        "pressed: PEEK spreads {:.5} mm frictionless, {:.5} bonded, νpx/E {want:.5}; σzz {szz:.3}, σxx {sxx:.4} MPa; {} rounds, {:?}",
        spread_of(&free), spread_of(&bonded), free.report.rounds, free.report.contacts
    );
    assert!((spread_of(&free) - want).abs() < 0.02 * want, "{} for {want}", spread_of(&free));
    assert!(spread_of(&bonded) < 0.9 * want);
    assert!((free.node([5.0, 5.0, 5.0])[5] as f64 + 1.0).abs() < 0.01);
    assert!(sxx.abs() < 0.01, "{sxx}");
    assert_eq!(free.report.contacts.len(), 1);
    assert_eq!(free.report.contacts[0].open, 0);
    assert!(free.report.contacts[0].cells >= 100);

    // Pressed with no tension across, they hold as bonded.
    let stuck = solve(&[&lower, &upper], ask(Touch::NoTension, 1.0));
    assert!((spread_of(&stuck) - spread_of(&bonded)).abs() < 1e-3 * want);

    // Pulled: bonded, the PEEK is stretched by 1 MPa; otherwise it comes away.
    let pulled = solve(&[&lower, &upper], ask(Touch::Bonded, -1.0));
    // Held back where they meet, as pressed: a little over 1 MPa in the middle, and lateral
    // stress beside it.
    assert!((pulled.node([5.0, 5.0, 15.0])[5] as f64 - 1.0).abs() < 0.06);
    assert!((pulled.report.reaction[2] + 100.0).abs() < 1e-3);
    let breps = [&lower.brep, &upper.brep];
    for touch in [Touch::Frictionless, Touch::NoTension] {
        let report = study(&breps, &ask(touch, -1.0), None, None).expect("it reports");
        println!("pulled {touch:?}: separated {:?}, {:?}", report.separated, report.contacts);
        assert_eq!(report.separated, vec![2]);
        assert_eq!(report.unheld, vec![2]);
        assert_eq!(report.contacts[0].open, report.contacts[0].cells);
    }
    // Said for the pair, over a study that bonds the rest.
    let mut pair = ask(Touch::Bonded, -1.0);
    pair.contacts = vec![Contact { a: 2, b: 1, kind: Touch::NoTension }];
    assert_eq!(study(&breps, &pair, None, None).expect("it reports").separated, vec![2]);
}

/// A study solved again with only its load changed takes what the solids fill of the grid and
/// the multigrid from the study before, and finds what a study made from nothing does, to the
/// last bit; with a fixture changed it takes the first and makes the second.
#[test]
fn a_study_with_only_its_loads_changed_takes_its_set_up_from_the_last() {
    // Of a size no other test studies, so that no multigrid kept by another is the same.
    let plate = slab([0.0, 0.0, 0.0], [37.0, 9.0, 5.0]);
    let boss = cylinder([31.0, 4.5, 5.0], 2.7, 6.0);
    let breps = [&plate.brep, &boss.brep];
    let ids = [plate.id, boss.id];
    let held = rectangle(0, 0.0, [0.0, 0.0], [9.0, 5.0], 1.0);
    let top = rectangle(2, 11.0, [29.0, 2.5], [33.0, 6.5], 1.0);
    let ask = |force: [f64; 3], fixture: Vec<f64>| Ask {
        origin: [-1.0, -1.0, -1.0], cells: [40, 12, 16], spacing: 1.0, materials: vec![ALUMINUM, ALUMINUM],
        fixtures: vec![Fixture { kind: Hold::Fixed, axis: 0, body: 1, points: fixture }],
        loads: vec![Load { body: 2, points: top.clone(), forces: spread(&top, force) }],
        acceleration: [0.0; 3], tolerance: 1e-8, iterations: 2000, samples: 2,
        contact: Touch::Bonded, contacts: vec![], temperatures: vec![],
    };
    let node_count = ask([0.0; 3], held.clone()).nodes().unwrap();
    let solved = |ids: &[u64], ask: &Ask| {
        let mut nodes = vec![0f32; node_count * PER_NODE];
        let report = study_told(&breps, ids, ask, None, Some(&mut nodes), &|_| {}).expect("it solves");
        (serde_json::to_string(&report).unwrap(), nodes.iter().map(|x| x.to_bits()).collect::<Vec<u32>>())
    };
    let taken = || (crate::thermal::kept::TAKEN.with(|t| t.get()), GRIDS_TAKEN.with(|t| t.get()));
    let (twist, push) = ([0.0, 40.0, -90.0], [15.0, 0.0, -30.0]);

    // From nothing: no ids, so the cells are cut again, and no multigrid is for these parts.
    let start = taken();
    let cold = solved(&[], &ask(twist, held.clone()));
    assert_eq!(taken(), start);
    // Another load, the parts named: the cells are cut and kept, the multigrid taken.
    let other = solved(&ids, &ask(push, held.clone()));
    assert_ne!(other, cold);
    assert_eq!(taken(), (start.0, start.1 + 1));
    // The first load again: both taken, and the answer the same to the last bit.
    let warm = solved(&ids, &ask(twist, held.clone()));
    assert_eq!(taken(), (start.0 + 1, start.1 + 2));
    assert!(warm == cold, "a study set up from the last differs from one set up anew");

    // Held along a side too (z, then x, on the face y = 0): the cells are taken and the multigrid made; and the same again with
    // the cells cut anew, which takes that multigrid, gives the same answer.
    let more: Vec<f64> = held.iter().copied().chain(rectangle(1, 0.0, [0.0, 10.0], [5.0, 20.0], 1.0)).collect();
    let warm = solved(&ids, &ask(twist, more.clone()));
    assert_eq!(taken(), (start.0 + 2, start.1 + 2));
    assert!(warm != cold);
    let cut = solved(&[], &ask(twist, more));
    assert_eq!(taken(), (start.0 + 2, start.1 + 3));
    assert!(warm == cut, "cells kept give another answer than cells cut anew");
}
