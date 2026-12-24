// SPDX-License-Identifier: Apache-2.0

//! The numbers are what `Tests/Fixtures/bsplines.py` prints of
//! `Tests/Fixtures/BSplines.FCStd` under FreeCAD 26.3: the CURVE lines for
//! points and the TRUTH lines for extents, as OpenCascade gives them, and
//! the EXACT lines for volumes. OpenCascade measures a solid bounded by
//! splines only roughly (Bite by 0.05 mm³, PetalPad by 0.7), so the
//! volumes are the ones the script works out itself, by Green's theorem
//! over each knot span.

use super::*;
use crate::{DMSolid, Op, info, mesh, run, sketch::SegmentSpec};

const WORLD: &str = r#"{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]}"#;

fn arch() -> Poles {
    Poles {
        degree: 3,
        poles: vec![[0.0, 0.0], [4.0, 9.0], [12.0, 11.0], [18.0, 6.0], [20.0, 0.0]],
        weights: vec![],
        knots: vec![0.0, 0.4, 1.0],
        mults: vec![4, 1, 4],
        periodic: false,
    }
}

fn arch_json() -> &'static str {
    r#"{"t":"bspline","degree":3,"poles":[[0,0],[4,9],[12,11],[18,6],[20,0]],"knots":[0,0.4,1],"mults":[4,1,4],"n":"e0"}"#
}

fn loop_json() -> &'static str {
    r#"{"t":"bspline","degree":3,"poles":[[0,0],[10,-2],[16,6],[12,14],[3,15],[-4,7]],
        "knots":[0,1,2,3.5,4,5,6],"mults":[1,1,1,1,1,1,1],"periodic":true,"n":"e0"}"#
}

fn bite_json() -> &'static str {
    r#"{"t":"bspline","degree":2,"poles":[[5,5],[9,18],[20,16],[25,5]],"weights":[1,3,0.6,1],
        "knots":[0,0.5,1],"mults":[3,1,3],"n":"e0"}"#
}

fn petal_json() -> &'static str {
    r#"{"t":"bspline","degree":2,"poles":[[0,0],[8,-3],[12,5],[6,12],[-3,6]],"weights":[1,2,1,0.5,1.5],
        "knots":[0,1,2,3,4,5],"mults":[1,1,1,1,1,1],"periodic":true,"n":"e0"}"#
}

fn bowl_json() -> &'static str {
    r#"{"t":"bspline","degree":3,"poles":[[2,0],[9,1],[4,5],[8,9],[2,10]],"knots":[0,0.5,1],"mults":[4,1,4],"n":"e0"}"#
}

fn spec(json: &str) -> SegmentSpec {
    serde_json::from_str(json).expect("the segment parses")
}

fn poles(json: &str) -> Poles {
    spec(json).poles().expect("a B-spline")
}

fn solid(text: &str) -> DMSolid {
    let op: Op = serde_json::from_str(text).expect("the operation parses");
    run(&op, &[]).expect("the operation builds")
}

fn pad(segments: &str, height: f64) -> DMSolid {
    solid(&format!(
        r#"{{"op":"extrude","segments":[{segments}],"frame":{WORLD},"from":0,"to":{height},"name":"pad"}}"#
    ))
}

/// The volume and the box, held to FreeCAD's.
fn measures(s: &DMSolid, volume: f64, min: [f64; 3], max: [f64; 3]) {
    let i = info(s);
    let got = i["volume"].as_f64().expect("a volume");
    assert!((got - volume).abs() < 1e-3, "it measures {got}, not {volume}");
    for axis in 0..3 {
        let (lo, hi) = (i["min"][axis].as_f64().unwrap(), i["max"][axis].as_f64().unwrap());
        assert!((lo - min[axis]).abs() < 1e-3 && (hi - max[axis]).abs() < 1e-3, "it spans {:?} … {:?}", i["min"], i["max"]);
    }
}

fn face_names(s: &DMSolid) -> Vec<String> {
    let drawn = mesh(s, 0.0).expect("it draws");
    let topology: serde_json::Value = serde_json::from_str(drawn.topology.to_str().unwrap()).unwrap();
    topology["faces"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|f| f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()))
        .collect()
}

fn near(a: [f64; 2], b: [f64; 2]) -> bool {
    (a[0] - b[0]).hypot(a[1] - b[1]) < 1e-6
}

/// The points OpenCascade gives, open and periodic, polynomial and
/// rational: the knots are read the way it reads them.
#[test]
fn points_are_where_opencascade_has_them() {
    let cases: [(Poles, [(f64, [f64; 2]); 4]); 5] = [
        (arch(), [(0.0, [0.0, 0.0]), (0.3, [7.8525, 9.399375]), (0.77, [17.044236, 5.604538]), (1.0, [20.0, 0.0])]),
        (
            poles(loop_json()),
            [(0.0, [9.333333, -0.333333]), (1.8, [12.864229, 11.084343]), (4.62, [-1.473562, 3.441339]), (6.0, [9.333333, -0.333333])],
        ),
        (
            poles(bite_json()),
            [(0.0, [5.0, 5.0]), (0.3, [9.243772, 16.978648]), (0.77, [17.904921, 13.349159]), (1.0, [25.0, 5.0])],
        ),
        (poles(bowl_json()), [(0.0, [2.0, 0.0]), (0.3, [6.878, 2.664]), (0.77, [6.199294, 8.082536]), (1.0, [2.0, 10.0])]),
        (
            poles(petal_json()),
            [(0.0, [5.333333, -2.0]), (1.5, [10.705882, 3.529412]), (3.85, [-2.132824, 4.368849]), (5.0, [5.333333, -2.0])],
        ),
    ];
    for (curve, points) in cases {
        let flat = curve.flat().expect("it reads");
        for (t, wanted) in points {
            let got = flat.at(t);
            assert!((got[0] - wanted[0]).abs() < 2e-6 && (got[1] - wanted[1]).abs() < 2e-6, "{got:?} at {t}, not {wanted:?}");
        }
    }
}

/// A polynomial cubic is springrep's own spline; a rational one is its
/// Bézier pieces, a span each, which follow it exactly.
#[test]
fn rational_splines_go_in_as_their_bezier_pieces() {
    assert!(matches!(arch().segments().unwrap()[..], [Segment::Spline { .. }]));
    assert!(matches!(poles(loop_json()).segments().unwrap()[..], [Segment::Spline { .. }]));

    for (json, spans) in [(bite_json(), 2), (petal_json(), 5)] {
        let curve = poles(json);
        let flat = curve.flat().unwrap();
        let pieces = curve.segments().unwrap();
        assert_eq!(pieces.len(), spans);
        let (a, b) = flat.domain();
        let width = (b - a) / spans as f64;
        for (k, piece) in pieces.iter().enumerate() {
            assert!(matches!(piece, Segment::Bezier { .. }));
            for s in [0.0, 0.25, 0.6, 1.0] {
                let p = piece.at(s);
                assert!(near([p.x, p.y], flat.at(a + width * (k as f64 + s))), "piece {k} strays at {s}");
            }
        }
    }
}

#[test]
fn the_other_way_round_is_the_same_curve() {
    for curve in [arch(), poles(petal_json()), poles(loop_json())] {
        let (flat, back) = (curve.flat().unwrap(), curve.reversed().flat().unwrap());
        let (a, b) = flat.domain();
        assert_eq!(back.domain(), (a, b));
        for s in [0.0, 0.2, 0.5, 0.9, 1.0] {
            assert!(near(flat.at(a + (b - a) * s), back.at(b - (b - a) * s)));
        }
    }
}

#[test]
fn what_opencascade_would_refuse_is_refused() {
    let mut wrong = arch();
    wrong.mults = vec![4, 2, 4];
    assert!(wrong.check().unwrap_err().contains("counting"));
    let mut wrong = arch();
    wrong.knots = vec![0.0, 1.0, 1.0];
    assert!(wrong.check().is_err());
    let mut wrong = arch();
    wrong.weights = vec![1.0, -1.0, 1.0, 1.0, 1.0];
    assert!(wrong.check().is_err());
    let mut wrong = poles(loop_json());
    wrong.mults[0] = 2;
    assert!(wrong.check().is_err());
}

/// The open cubic closed by a line, padded: FreeCAD's ArchPad.
#[test]
fn an_open_spline_closed_by_a_line_pads_as_freecads() {
    let line = r#"{"t":"line","a":[20,0],"b":[0,0],"n":"e10"}"#;
    let made = pad(&format!("{},{line}", arch_json()), 5.0);
    measures(&made, 675.0, [0.0, 0.0, 0.0], [20.0, 9.5356, 5.0]);
    let names = face_names(&made);
    assert!(names.iter().any(|n| n == "pad.e0") && names.iter().any(|n| n == "pad.e10"), "{names:?}");
}

/// The periodic cubic on uneven knots, padded: FreeCAD's LoopPad.
#[test]
fn a_periodic_spline_pads_as_freecads() {
    let made = pad(loop_json(), 4.0);
    measures(&made, 772.6994, [-2.4911, -0.801, 0.0], [14.5185, 13.9445, 4.0]);
    assert_eq!(info(&made)["faces"], 3);
}

/// The rational quadratic closed by a line, as what FreeCAD's pocket Bite
/// takes away; and the periodic rational one, FreeCAD's PetalPad.
#[test]
fn rational_splines_pad_as_freecads() {
    let line = r#"{"t":"line","a":[25,5],"b":[5,5],"n":"e9"}"#;
    let bite = pad(&format!("{},{line}", bite_json()), 3.0);
    let i = info(&bite);
    assert!((i["volume"].as_f64().unwrap() - 473.2781).abs() < 1e-3, "{}", i["volume"]);
    assert!(face_names(&bite).iter().filter(|n| *n == "pad.e0").count() >= 2, "a face to each piece");

    let petal = pad(petal_json(), 3.0);
    measures(&petal, 332.0917, [-2.3235, -2.3597, 0.0], [10.8242, 9.0956, 3.0]);
}

/// The open cubic turned about the sketch's Y axis: FreeCAD's Turned.
#[test]
fn a_spline_turns_as_freecads() {
    let line = r#"{"t":"line","a":[2,10],"b":[2,0],"n":"e10"}"#;
    let turned = solid(&format!(
        r#"{{"op":"revolve","segments":[{},{line}],"frame":{WORLD},"origin":[0,0,0],"dir":[0,1,0],"angle":6.283185307179586,"name":"turned"}}"#,
        bowl_json()
    ));
    measures(&turned, 1017.0495, [-6.8864, 0.0, -6.8864], [6.8864, 10.0, 6.8864]);
}

/// One that ends where it starts without being periodic is a loop alone,
/// as its pieces; one that does not close is refused as an open outline.
#[test]
fn a_spline_that_closes_on_itself_is_a_loop() {
    let closed = r#"{"t":"bspline","degree":3,"poles":[[0,0],[10,0],[10,10],[0,10],[0,0]],
        "knots":[0,0.5,1],"mults":[4,1,4],"n":"e0"}"#;
    let made = pad(closed, 2.0);
    assert!(info(&made)["volume"].as_f64().unwrap() > 50.0);
    let open = r#"{"t":"bspline","degree":3,"poles":[[0,0],[10,0],[10,10],[0,10]],"knots":[0,1],"mults":[4,4],"n":"e0"}"#;
    let op: Op = serde_json::from_str(&format!(
        r#"{{"op":"extrude","segments":[{open}],"frame":{WORLD},"from":0,"to":2,"name":"pad"}}"#
    ))
    .unwrap();
    assert!(run(&op, &[]).err().expect("it is open").contains("open at"));
}

/// A high degree goes in as Béziers, polynomial though it is.
#[test]
fn a_quintic_pads_too() {
    let quintic = r#"{"t":"bspline","degree":5,"poles":[[0,0],[2,6],[6,9],[10,9],[14,6],[16,0]],
        "knots":[0,1],"mults":[6,6],"n":"e0"}"#;
    let line = r#"{"t":"line","a":[16,0],"b":[0,0],"n":"e1"}"#;
    assert!(matches!(poles(quintic).segments().unwrap()[..], [Segment::Bezier { .. }]));
    let made = pad(&format!("{quintic},{line}"), 1.0);
    assert!(info(&made)["volume"].as_f64().unwrap() > 60.0);
}

/// A spline as the path a profile is swept along.
#[test]
fn a_profile_sweeps_along_a_spline() {
    let ring = r#"[{"t":"circle","c":[0,0],"r":0.5,"n":"e0"}]"#;
    // The path leaves the origin along +X: the profile stands on YZ.
    let path = r#"[{"t":"bspline","degree":3,"poles":[[0,0],[4,0],[8,4],[12,4]],"knots":[0,1],"mults":[4,4],"n":"e0"}]"#;
    let made = solid(&format!(
        r#"{{"op":"sweep","segments":{ring},"frame":{{"o":[0,0,0],"z":[1,0,0],"x":[0,1,0]}},
            "path":{path},"path_frame":{WORLD},"name":"tube"}}"#
    ));
    // The ring's area along the curve, which is 12.765426 long (by
    // Gauss–Legendre on its speed).
    let volume = info(&made)["volume"].as_f64().unwrap();
    assert!((volume - std::f64::consts::PI * 0.25 * 12.765426).abs() < 1e-4, "{volume}");
}

fn solved(problem: &str) -> serde_json::Value {
    serde_json::from_str(&crate::solve::solve_json(problem).expect("it solves")).unwrap()
}

/// FreeCAD's quadratic (as Arch's, but of degree 2) with a circle on each
/// pole tied to it, and a point on its inner knot.
fn tied(constraints: &str, analyze: bool) -> serde_json::Value {
    solved(&format!(
        r#"{{"geometry":[
            {{"t":"bspline","p":[[0,0],[4,9],[12,11],[20,0]],"w":[1,1,1,1],"degree":2,"knots":[0,0.5,1],"mults":[3,1,3]}},
            {{"t":"circle","c":[0,0],"r":1}},{{"t":"circle","c":[4,9],"r":1}},
            {{"t":"circle","c":[12,11],"r":1}},{{"t":"circle","c":[20,0],"r":1}},
            {{"t":"point","p":[8,10]}}
        ],
        "constraints":[
            {{"kind":"BSplineControlPoint","first":{{"g":1,"p":3}},"second":{{"g":0}},"value":0}},
            {{"kind":"BSplineControlPoint","first":{{"g":2,"p":3}},"second":{{"g":0}},"value":1}},
            {{"kind":"BSplineControlPoint","first":{{"g":3,"p":3}},"second":{{"g":0}},"value":2}},
            {{"kind":"BSplineControlPoint","first":{{"g":4,"p":3}},"second":{{"g":0}},"value":3}},
            {{"kind":"BSplineKnotPoint","first":{{"g":5,"p":1}},"second":{{"g":0}},"value":1}}
            {constraints}
        ],
        "analyze":{analyze}}}"#
    ))
}

#[test]
fn pole_circles_move_their_poles_and_set_their_weights() {
    // Untouched, nothing moves; the four poles are the freedom, and the
    // four radii, which are the weights.
    let still = tied("", true);
    assert_eq!(still["converged"], true);
    assert!(still["unsupported"].as_array().unwrap().is_empty(), "{}", still["unsupported"]);
    assert_eq!(still["dof"], 12);
    assert_eq!(still["geometry"][0]["p"][1], serde_json::json!([4.0, 9.0]));

    // The second pole's circle dimensioned across from the first: the pole
    // goes with it. Its radius set: so is the weight.
    let moved = tied(
        r#",{"kind":"DistanceX","first":{"g":1,"p":3},"second":{"g":2,"p":3},"value":6},
            {"kind":"Weight","first":{"g":3},"value":2.5}"#,
        true,
    );
    assert_eq!(moved["converged"], true);
    assert_eq!(moved["dof"], 10);
    let pole = &moved["geometry"][0]["p"][1];
    assert!((pole[0].as_f64().unwrap() - moved["geometry"][1]["c"][0].as_f64().unwrap() - 6.0).abs() < 1e-6);
    assert!((moved["geometry"][0]["w"][2].as_f64().unwrap() - 2.5).abs() < 1e-6);

    // The point on the inner knot is where the curve now has it.
    let curve = Poles {
        degree: 2,
        poles: (0..4).map(|i| {
            let p = &moved["geometry"][0]["p"][i];
            [p[0].as_f64().unwrap(), p[1].as_f64().unwrap()]
        }).collect(),
        weights: (0..4).map(|i| moved["geometry"][0]["w"][i].as_f64().unwrap()).collect(),
        knots: vec![0.0, 0.5, 1.0],
        mults: vec![3, 1, 3],
        periodic: false,
    };
    let on = curve.flat().unwrap().at(0.5);
    let point = &moved["geometry"][5]["p"];
    assert!(near(on, [point[0].as_f64().unwrap(), point[1].as_f64().unwrap()]), "{point} is not at {on:?}");
}

/// A clamped curve's ends are its end poles, to join a line to; the
/// weights no circle holds stay as they are.
#[test]
fn a_clamped_curve_ends_on_its_end_poles() {
    let result = solved(
        r#"{"geometry":[
            {"t":"bspline","p":[[0,0],[4,9],[12,11],[20,0]],"w":[1,3,1,1],"degree":2,"knots":[0,0.5,1],"mults":[3,1,3]},
            {"t":"line","a":[20,0],"b":[0,0]}
        ],
        "constraints":[
            {"kind":"Coincident","first":{"g":0,"p":2},"second":{"g":1,"p":1}},
            {"kind":"Coincident","first":{"g":1,"p":2},"second":{"g":0,"p":1}},
            {"kind":"DistanceX","first":{"g":1,"p":2},"second":{"g":1,"p":1},"value":24}
        ],
        "analyze":true}"#,
    );
    assert_eq!(result["converged"], true);
    let (end, line) = (&result["geometry"][0]["p"][3], &result["geometry"][1]);
    let xy = |v: &serde_json::Value| [v[0].as_f64().unwrap(), v[1].as_f64().unwrap()];
    assert!((xy(end)[0] - xy(&line["a"])[0]).abs() < 1e-6 && (xy(end)[1] - xy(&line["a"])[1]).abs() < 1e-6);
    assert!((line["a"][0].as_f64().unwrap() - line["b"][0].as_f64().unwrap() - 24.0).abs() < 1e-6);
    assert_eq!(result["geometry"][0]["w"], serde_json::json!([1.0, 3.0, 1.0, 1.0]));
    // Eight for the poles, less the one the dimension takes.
    assert_eq!(result["dof"], 7);
}

/// A cubic's poles and the legs between them, named as points and lines of
/// their own: its start leg square to a line, its end leg level, a pole
/// placed by a dimension, and a join to an arc tangent where they meet.
fn legs(constraints: &str) -> serde_json::Value {
    solved(&format!(
        r#"{{"geometry":[
            {{"t":"bspline","p":[[0,0],[3,7],[10,9],[16,2]],"w":[1,1,1,1],"degree":3,"knots":[0,1],"mults":[4,4]}},
            {{"t":"line","a":[-10,0],"b":[0,0]}},
            {{"t":"arc","c":[16,-4],"r":6,"start":-1.0,"end":1.5707963}}
        ],
        "constraints":[{constraints}],
        "analyze":true}}"#
    ))
}

fn xy(v: &serde_json::Value) -> [f64; 2] {
    [v[0].as_f64().unwrap(), v[1].as_f64().unwrap()]
}

fn dot(a: [f64; 2], b: [f64; 2]) -> f64 {
    a[0] * b[0] + a[1] * b[1]
}

fn cross(a: [f64; 2], b: [f64; 2]) -> f64 {
    a[0] * b[1] - a[1] * b[0]
}

fn minus(a: [f64; 2], b: [f64; 2]) -> [f64; 2] {
    [a[0] - b[0], a[1] - b[1]]
}

#[test]
fn a_leg_is_a_line_and_a_pole_a_point() {
    let result = legs(
        r#"{"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":1,"p":2}},
           {"kind":"Perpendicular","first":{"g":0,"p":5,"i":0},"second":{"g":1}},
           {"kind":"Horizontal","first":{"g":0,"p":5,"i":2}},
           {"kind":"DistanceX","first":{"g":0,"p":4,"i":1},"value":2},
           {"kind":"Distance","first":{"g":0,"p":5,"i":0},"value":5}"#,
    );
    assert_eq!(result["converged"], true);
    assert!(result["unsupported"].as_array().unwrap().is_empty(), "{}", result["unsupported"]);
    let poles: Vec<[f64; 2]> = (0..4).map(|i| xy(&result["geometry"][0]["p"][i])).collect();
    let line = minus(xy(&result["geometry"][1]["b"]), xy(&result["geometry"][1]["a"]));
    // The start leg is square to the line, and so is the curve as it
    // leaves its start.
    assert!(dot(minus(poles[1], poles[0]), line).abs() < 1e-6, "{poles:?}");
    assert!((poles[3][1] - poles[2][1]).abs() < 1e-6, "{poles:?}");
    assert!((poles[1][0] - 2.0).abs() < 1e-6, "{poles:?}");
    let leg = minus(poles[1], poles[0]);
    assert!((dot(leg, leg).sqrt() - 5.0).abs() < 1e-6, "{poles:?}");
}

#[test]
fn a_leg_parallel_to_a_line_and_a_tangent_join_to_an_arc() {
    let result = legs(
        r#"{"kind":"Parallel","first":{"g":1},"second":{"g":0,"p":5,"i":0}},
           {"kind":"Tangent","first":{"g":0,"p":2},"second":{"g":2,"p":2}}"#,
    );
    assert_eq!(result["converged"], true);
    assert!(result["unsupported"].as_array().unwrap().is_empty(), "{}", result["unsupported"]);
    let poles: Vec<[f64; 2]> = (0..4).map(|i| xy(&result["geometry"][0]["p"][i])).collect();
    let line = minus(xy(&result["geometry"][1]["b"]), xy(&result["geometry"][1]["a"]));
    assert!(cross(minus(poles[1], poles[0]), line).abs() < 1e-6, "{poles:?}");
    // The curve's end is on the arc's end, its last leg square to the
    // arc's radius there: one tangent through the join.
    let arc = &result["geometry"][2];
    let (c, r, end) = (xy(&arc["c"]), arc["r"].as_f64().unwrap(), arc["end"].as_f64().unwrap());
    let at = [c[0] + r * end.cos(), c[1] + r * end.sin()];
    assert!(minus(poles[3], at).iter().all(|d| d.abs() < 1e-6), "{poles:?} and {at:?}");
    assert!(dot(minus(poles[3], poles[2]), minus(at, c)).abs() < 1e-6, "{poles:?}");
}

/// A pole dragged goes where the pointer is, as any point does.
#[test]
fn a_pole_is_dragged() {
    let result = solved(
        r#"{"geometry":[
            {"t":"bspline","p":[[0,0],[3,7],[10,9],[16,2]],"w":[1,1,1,1],"degree":3,"knots":[0,1],"mults":[4,4]}
        ],
        "constraints":[{"kind":"Horizontal","first":{"g":0,"p":5,"i":1}}],
        "moves":[{"g":0,"p":4,"i":1,"to":[4,8]}]}"#,
    );
    assert_eq!(result["converged"], true);
    let (one, two) = (xy(&result["geometry"][0]["p"][1]), xy(&result["geometry"][0]["p"][2]));
    assert!((one[0] - 4.0).abs() < 1e-6 && (one[1] - 8.0).abs() < 1e-6, "{one:?}");
    assert!((two[1] - 8.0).abs() < 1e-6, "{two:?}");
}
