// SPDX-License-Identifier: Apache-2.0

use super::*;

fn op(text: &str) -> Op {
    serde_json::from_str(text).expect("the operation parses")
}

fn solid(text: &str, inputs: &[&DMSolid]) -> DMSolid {
    let breps: Vec<&Brep> = inputs.iter().map(|s| &s.brep).collect();
    run(&op(text), &breps).expect("the operation builds")
}

fn volume(s: &DMSolid) -> f64 {
    info(s)["volume"].as_f64().expect("a volume")
}

const WORLD: &str = r#"{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]}"#;

#[test]
fn block_measures() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,20,30],"name":"box"}}"#), &[]);
    assert!((volume(&b) - 6000.0).abs() < 1e-6);
    let i = info(&b);
    assert_eq!(i["faces"], 6);
    assert_eq!(i["max"][2], 30.0);
}

/// What is quick to say of a solid and what takes integrating over its faces are asked for
/// apart: neither says the other's, and between them they say all of it.
#[test]
fn what_is_measured_comes_in_two_parts() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,20,30],"name":"box"}}"#), &[]);
    let (quick, slow) = (box_and_counts(&b), mass(&b));
    assert_eq!(quick["faces"], 6);
    assert_eq!(quick["max"][2], 30.0);
    assert!(quick.get("volume").is_none() && quick.get("center").is_none());
    assert!((slow["volume"].as_f64().unwrap() - 6000.0).abs() < 1e-6);
    assert!((slow["area"].as_f64().unwrap() - 2200.0).abs() < 1e-6);
    assert!((slow["center"][2].as_f64().unwrap() - 15.0).abs() < 1e-6);
    assert!(slow.get("min").is_none() && slow.get("faces").is_none());
    let all = info(&b);
    assert_eq!(all["faces"], quick["faces"]);
    assert_eq!(all["volume"], slow["volume"]);
    assert_eq!(all["inertia"], slow["inertia"]);
}

/// Two outlines that touch at one corner, mirrored across a line through it:
/// four lines meet there, and the chain went on round the second outline
/// from the first, one loop crossing itself whose halves turn opposite ways
/// and enclose no area. They are two outlines, two regions, each padded.
#[test]
fn outlines_that_touch_at_a_corner_are_two() {
    let segments = r#"[
        {"t":"line","a":[0,0],"b":[-4,1],"n":"e0"},
        {"t":"line","a":[-4,1],"b":[-4,5],"n":"e1"},
        {"t":"line","a":[-4,5],"b":[0,5],"n":"e2"},
        {"t":"line","a":[0,5],"b":[0,0],"n":"e3"},
        {"t":"line","a":[0,0],"b":[-4,-1],"n":"e4"},
        {"t":"line","a":[-4,-1],"b":[-4,-5],"n":"e5"},
        {"t":"line","a":[-4,-5],"b":[0,-5],"n":"e6"},
        {"t":"line","a":[0,-5],"b":[0,0],"n":"e7"}
    ]"#;
    let specs: Vec<SegmentSpec> = serde_json::from_str(segments).expect("the segments parse");
    let outlines = profiles(&specs).expect("the outlines are found");
    assert_eq!(outlines.len(), 2);
    // Each a trapezoid with sides of 5 and 4, 4 wide: 18 mm².
    for outline in &outlines {
        assert_eq!(outline.loops.len(), 1);
        assert!((outline.loops[0].signed_area2() / 2.0 - 18.0).abs() < 1e-9);
    }
    let pad = solid(
        &format!(r#"{{"op":"extrude","segments":{segments},"frame":{WORLD},"from":0,"to":2,"name":"pad"}}"#),
        &[],
    );
    assert!((volume(&pad) - 72.0).abs() < 1e-6, "{}", volume(&pad));
}

/// A rectangle drawn out of order and backwards, with a circle inside: one
/// region with a hole, whatever the order the sketch stores them in.
#[test]
fn extrude_joins_loose_segments_and_nests_holes() {
    let segments = r#"[
        {"t":"circle","c":[5,5],"r":2,"n":"e4"},
        {"t":"line","a":[10,0],"b":[10,10],"n":"e1"},
        {"t":"line","a":[0,0],"b":[10,0],"n":"e0"},
        {"t":"line","a":[0,10],"b":[10,10.00001],"n":"e2"},
        {"t":"line","a":[0,10],"b":[0,0],"n":"e3"}
    ]"#;
    let pad = solid(
        &format!(r#"{{"op":"extrude","segments":{segments},"frame":{WORLD},"from":0,"to":5,"name":"pad"}}"#),
        &[],
    );
    let expected = (100.0 - std::f64::consts::PI * 4.0) * 5.0;
    assert!((volume(&pad) - expected).abs() < 1e-3, "{}", volume(&pad));

    let drawn = mesh(&pad, 0.0).expect("it draws");
    let topology: serde_json::Value =
        serde_json::from_str(drawn.topology.to_str().unwrap()).unwrap();
    let names: Vec<&str> = topology["faces"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|f| f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap()))
        .collect();
    assert!(names.contains(&"pad.e4") && names.contains(&"pad.start") && names.contains(&"pad.end"));
    assert_eq!(drawn.vertex_faces.len() * 3, drawn.positions.len());
    assert_eq!(drawn.segment_edges.len() * 6, drawn.segment_positions.len());
}

#[test]
fn an_open_sketch_says_where() {
    let segments = r#"[{"t":"line","a":[0,0],"b":[10,0],"n":"e0"},{"t":"line","a":[10,0],"b":[10,10],"n":"e1"}]"#;
    let text = format!(r#"{{"op":"extrude","segments":{segments},"frame":{WORLD},"from":0,"to":5,"name":"pad"}}"#);
    let error = run(&op(&text), &[]).err().expect("an open outline is refused");
    assert!(error.contains("open at"), "{error}");
}

#[test]
fn cut_then_fillet_by_name_then_step_round_trip() {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[60,40,8],"name":"plate"}}"#), &[]);
    let bore = solid(
        r#"{"op":"cylinder","frame":{"o":[30,20,-1],"z":[0,0,1],"x":[1,0,0]},"radius":6,"height":10,"name":"bore"}"#,
        &[],
    );
    let cut = solid(r#"{"op":"difference"}"#, &[&plate, &bore]);
    let expected = 60.0 * 40.0 * 8.0 - std::f64::consts::PI * 36.0 * 8.0;
    assert!((volume(&cut) - expected).abs() < 1e-3);

    let round = solid(
        r#"{"op":"fillet","edges":[{"a":"plate.end","b":"bore.side"}],"radius":1.5,"name":"round"}"#,
        &[&cut],
    );
    // The rim of the bore is a convex edge of the plate: rounding it removes material.
    assert!(volume(&round) < volume(&cut) && volume(&round) > volume(&cut) - 50.0);

    let text = springrep::step::write(&round.brep, "part").expect("it writes");
    let back = run(&Op::Step { text, name: "in".into(), piece: None }, &[]).expect("it reads back");
    assert!((volume(&back) - volume(&round)).abs() < 1e-3);
}

/// A pocket whose two walls that meet at one corner bulge out as cubics. Its rim along them is
/// rounded with the corner left sharp, and then the corner is rounded: the round runs up the
/// crease between the walls, on between the rim's rounds where they cross behind the corner, and
/// dies out where those rounds touch. springrep refused this corner until 2.2.1 (its #317); it is
/// the shape of its own `a_round_up_a_wall_crease_runs_on_between_the_rim_s_rounds_and_dies_out`,
/// made here through the operations the app sends, the creases picked by face numbers as an
/// imported fillet picks them.
#[test]
fn a_corner_round_runs_on_between_the_rounds_of_the_rim() {
    let block = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[20,20,5],"name":"block"}}"#), &[]);
    let third = 10.0 / 3.0;
    let cubic = |poles: [[f64; 2]; 4], n: &str| {
        format!(r#"{{"t":"bspline","degree":3,"poles":{poles:?},"knots":[0,1],"mults":[4,4],"n":"{n}"}}"#)
    };
    let segments = format!(
        r#"[{{"t":"line","a":[5,5],"b":[15,5],"n":"south"}},{},{},{{"t":"line","a":[5,15],"b":[5,5],"n":"west"}}]"#,
        cubic([[15.0, 5.0], [15.4, 5.0 + third], [15.4, 15.0 - third], [15.0, 15.0]], "east"),
        cubic([[15.0, 15.0], [15.0 - third, 15.2], [5.0 + third, 15.2], [5.0, 15.0]], "north"),
    );
    let pocket = solid(
        &format!(
            r#"{{"op":"extrude","segments":{segments},"frame":{{"o":[0,0,-1],"z":[0,0,1],"x":[1,0,0]}},"from":0,"to":7,"name":"pocket"}}"#
        ),
        &[],
    );
    let pocketed = solid(r#"{"op":"difference"}"#, &[&block, &pocket]);
    let rimmed = solid(
        r#"{"op":"fillet","edges":[{"a":"block.end","b":"pocket.east"},{"a":"block.end","b":"pocket.north"}],"radius":0.2,"name":"rim"}"#,
        &[&pocketed],
    );

    // The creases among the curved walls and the rim's rounds: each edge between two of them
    // where they meet at an angle, not tangent.
    let b = &rimmed.brep;
    let side = |f: FaceId| {
        b.face(f).names.iter().any(|n| n.feature == "rim" || (n.feature == "pocket" && (n.face == "east" || n.face == "north")))
    };
    let normal = |f: FaceId, p: springrep::math::Point3| {
        let s = &b.face(f).surface;
        let uv = s.project(p);
        s.normal(uv.x, uv.y) * if b.face(f).reversed { -1.0 } else { 1.0 }
    };
    let mut creases = Vec::new();
    for e in b.edge_ids() {
        let on: Vec<FaceId> = b.edge_uses(e).iter().map(|&c| b.coedge_face(c)).collect();
        let edge = b.edge(e);
        let Some(curve) = &edge.curve else { continue };
        let middle = curve.eval(0.5 * (edge.range.0 + edge.range.1));
        if on.len() == 2 && on.iter().all(|&f| side(f)) && normal(on[0], middle).cross(normal(on[1], middle)).norm() > 1e-3 {
            creases.push([on[0].index(), on[1].index()]);
        }
    }
    assert!(creases.len() >= 2, "{creases:?}");
    let cornered = run(
        &op(&format!(r#"{{"op":"fillet","edges":[{{"a":"","b":"","between":{creases:?}}}],"radius":0.5,"name":"corner"}}"#)),
        &[&rimmed.brep],
    )
    .expect("the corner is rounded");
    assert!(springrep::check::check(&cornered.brep).is_empty(), "{:?}", springrep::check::check(&cornered.brep).first());
    // Rounding an inside corner fills it in, here to the volume springrep's own test of this
    // shape comes to, with one face for each pair of faces a round touches.
    assert!(volume(&cornered) > volume(&rimmed), "{} after {}", volume(&cornered), volume(&rimmed));
    assert!((volume(&cornered) - 1485.002728).abs() < 1e-6, "{}", volume(&cornered));
    assert_eq!(info(&cornered)["faces"], 14);

    // The same two creases by the names of the faces they lie between, the walls' said east side
    // first and the rounds' north side first, as an imported fillet happens to say them.
    // springrep's blend by name refuses sides named in different orders along one chain; the
    // edges those names meet at are then rounded themselves, which comes to the same.
    let round_on = |wall: &str| {
        let wanted = springrep::topo::FaceName::new("pocket", wall);
        let face = b.face_ids().find(|&f| b.face(f).names.contains(&wanted)).expect("the wall");
        let touching = |f: FaceId| b.face(f).names.iter().any(|n| n.feature == "rim");
        let beside: Vec<FaceId> = b
            .edge_ids()
            .map(|e| b.edge_uses(e).iter().map(|&c| b.coedge_face(c)).collect::<Vec<_>>())
            .filter(|on| on.len() == 2 && on.contains(&face))
            .flat_map(|on| on.into_iter().filter(|&f| touching(f)))
            .collect();
        let names = &b.face(beside[0]).names;
        let n = names.iter().find(|n| n.feature == "rim").expect("a round");
        format!("{}.{}", n.feature, n.face)
    };
    let by_name = solid(
        &format!(
            r#"{{"op":"fillet","edges":[{{"a":"{}","b":"{}","exact":true}},{{"a":"pocket.east","b":"pocket.north","exact":true}}],"radius":0.5,"name":"corner"}}"#,
            round_on("north"),
            round_on("east"),
        ),
        &[&rimmed],
    );
    assert!((volume(&by_name) - volume(&cornered)).abs() < 1e-6, "{}", volume(&by_name));
}

#[test]
fn transform_moves_without_changing() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[1,2,3],"name":"box"}}"#), &[]);
    let moved = solid(r#"{"op":"transform","rows":[[0,-1,0],[1,0,0],[0,0,1]],"t":[10,0,0]}"#, &[&b]);
    let i = info(&moved);
    assert!((volume(&moved) - 6.0).abs() < 1e-9);
    assert!((i["min"][0].as_f64().unwrap() - 8.0).abs() < 1e-9);
    assert!((i["max"][1].as_f64().unwrap() - 1.0).abs() < 1e-9);
}

/// A binder of a solid is the solid moved, every face carrying the
/// binder's name as well as its own: what tells a face of it is looked for
/// on it.
#[test]
fn transform_with_a_tag_names_every_face_after_the_binder_too() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[1,2,3],"name":"box"}}"#), &[]);
    let bound = solid(
        r#"{"op":"transform","rows":[[1,0,0],[0,1,0],[0,0,1]],"t":[0,20,0],"tag":"Binder.bound"}"#,
        &[&b],
    );
    assert!((volume(&bound) - 6.0).abs() < 1e-9);
    assert!(near(&info(&bound)["min"][1], 20.0));
    for id in bound.brep.face_ids() {
        let names: Vec<String> = bound.brep.face(id).names.iter().map(|n| n.to_string()).collect();
        assert!(names.len() == 2 && names.iter().any(|n| n == "Binder.bound"), "{names:?}");
        assert!(names.iter().any(|n| n.starts_with("box.")), "{names:?}");
    }
}

/// What an instance hands a boolean: the solid where the instance shows it,
/// its faces the instance's and no longer the original's.
#[test]
fn transform_called_after_an_instance_names_its_faces_so() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[1,2,3],"name":"box"}}"#), &[]);
    let shown = solid(
        r#"{"op":"transform","rows":[[1,0,0],[0,1,0],[0,0,1]],"t":[0,20,0],"called":"Instance"}"#,
        &[&b],
    );
    for id in shown.brep.face_ids() {
        let names: Vec<String> = shown.brep.face(id).names.iter().map(|n| n.to_string()).collect();
        assert!(names.len() == 1 && names[0].starts_with("Instance.box_"), "{names:?}");
    }
}

/// A scaled pattern's copy: the solid larger about a point, its curved
/// faces too, every face carrying the copy's name as well.
#[test]
fn scale_makes_a_solid_larger_about_a_point() {
    let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[4,3,2],"name":"box"}}"#), &[]);
    let grown = solid(r#"{"op":"scale","origin":[2,1.5,1],"factor":1.5,"tag":"Grown.copy1"}"#, &[&b]);
    assert!((volume(&grown) - 24.0 * 3.375).abs() < 1e-9);
    let i = info(&grown);
    for (k, (lo, hi)) in [(-1.0, 5.0), (-0.75, 3.75), (-0.5, 2.5)].into_iter().enumerate() {
        assert!(near(&i["min"][k], lo) && near(&i["max"][k], hi), "{i}");
    }
    for id in grown.brep.face_ids() {
        let names: Vec<String> = grown.brep.face(id).names.iter().map(|n| n.to_string()).collect();
        assert!(names.iter().any(|n| n == "Grown.copy1"), "{names:?}");
    }

    let rod = solid(
        r#"{"op":"cylinder","frame":{"o":[10,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":2,"height":4,"name":"rod"}"#,
        &[],
    );
    let small = solid(r#"{"op":"scale","origin":[10,0,2],"factor":0.5}"#, &[&rod]);
    assert!(springrep::check::check(&small.brep).is_empty());
    assert!((volume(&small) - std::f64::consts::PI * 4.0 * 4.0 / 8.0).abs() < 1e-6);
    assert!(near(&info(&small)["min"][2], 1.0) && near(&info(&small)["max"][0], 11.0));

    assert!(run(&op(r#"{"op":"scale","origin":[0,0,0],"factor":0}"#), &[&b.brep]).is_err());
}

#[test]
fn mirror_is_a_valid_solid_on_the_other_side() {
    let b = solid(
        r#"{"op":"cone","frame":{"o":[5,0,0],"z":[0,0,1],"x":[1,0,0]},"bottom":2,"top":1,"height":4,"name":"c"}"#,
        &[],
    );
    let m = solid(r#"{"op":"mirror","origin":[1,0,0],"normal":[2,0,0]}"#, &[&b]);
    assert!((volume(&m) - volume(&b)).abs() < 1e-9);
    let i = info(&m);
    assert!((i["center"][0].as_f64().unwrap() + 3.0).abs() < 1e-9);
    assert!(springrep::check::check(&m.brep).is_empty());
}

// MARK: - Sketch solving

fn sketch(json: &str) -> serde_json::Value {
    serde_json::from_str(&crate::solve::solve_json(json).expect("it solves")).expect("json")
}

fn near(value: &serde_json::Value, expected: f64) -> bool {
    (value.as_f64().unwrap() - expected).abs() < 1e-5
}

/// A line square to an upright one that has also to rise by 3 does so, near
/// enough for any tolerance, when it is long enough. That is no answer.
#[test]
fn a_sketch_that_runs_off_is_not_solved() {
    let s = sketch(
        r#"{"geometry":[{"t":"line","a":[-15,52],"b":[-15,0]},{"t":"line","a":[-12,55],"b":[-15,52]}],
            "constraints":[{"kind":"Block","first":{"g":0,"p":0}},
                {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":1,"p":2}},
                {"kind":"Angle","first":{"g":0,"p":1},"second":{"g":1,"p":2},"value":4.71238898038469},
                {"kind":"DistanceY","first":{"g":1,"p":2},"second":{"g":1,"p":1},"value":3}]}"#,
    );
    assert_eq!(s["converged"], false, "{s}");
    assert!(s["geometry"][1]["a"][0].as_f64().unwrap().abs() < 1e3, "{s}");
}

/// Two sizes that say the same but for what a saved number loses agree.
#[test]
fn what_is_said_twice_agrees_but_for_rounding() {
    let twice = |other: f64| {
        let distance = |value: f64| format!(r#"{{"kind":"Distance","first":{{"g":0,"p":0}},"value":{value}}}"#);
        sketch(&format!(
            r#"{{"geometry":[{{"t":"line","a":[0,0],"b":[40,0]}}],"constraints":[{},{}]}}"#,
            distance(40.0),
            distance(other)
        ))["converged"]
            .clone()
    };
    assert_eq!(twice(40.000002), true);
    assert_eq!(twice(40.01), false);
}

/// A rough quadrilateral pulled into a 30 x 20 rectangle at the origin.
const RECTANGLE: &str = r#"
  "geometry":[
    {"t":"line","a":[0.3,0.2],"b":[28,1]},
    {"t":"line","a":[28,1],"b":[29,22]},
    {"t":"line","a":[29,22],"b":[-1,19]},
    {"t":"line","a":[-1,19],"b":[0.3,0.2]}],
  "constraints":[
    {"kind":"Coincident","first":{"g":0,"p":2},"second":{"g":1,"p":1}},
    {"kind":"Coincident","first":{"g":1,"p":2},"second":{"g":2,"p":1}},
    {"kind":"Coincident","first":{"g":2,"p":2},"second":{"g":3,"p":1}},
    {"kind":"Coincident","first":{"g":3,"p":2},"second":{"g":0,"p":1}},
    {"kind":"Horizontal","first":{"g":0}},
    {"kind":"Horizontal","first":{"g":2}},
    {"kind":"Vertical","first":{"g":1}},
    {"kind":"Vertical","first":{"g":3}}"#;

#[test]
fn sketch_rectangle_solves_and_counts_freedom() {
    let loose = sketch(&format!("{{{RECTANGLE}],\"analyze\":true}}"));
    assert_eq!(loose["converged"], true);
    // Where it is and how big: two each.
    assert_eq!(loose["dof"], 4);

    let pinned = sketch(&format!(
        r#"{{{RECTANGLE},
        {{"kind":"Coincident","first":{{"g":0,"p":1}},"second":{{"g":-1,"p":1}}}},
        {{"kind":"DistanceX","first":{{"g":0,"p":1}},"second":{{"g":0,"p":2}},"value":30}},
        {{"kind":"Distance","first":{{"g":1}},"value":20}}],"analyze":true}}"#
    ));
    assert_eq!(pinned["converged"], true, "{pinned}");
    assert_eq!(pinned["dof"], 0);
    assert!(pinned["free"].as_array().unwrap().is_empty());
    let g = &pinned["geometry"];
    assert!(near(&g[0]["a"][0], 0.0) && near(&g[0]["a"][1], 0.0));
    assert!(near(&g[1]["b"][0], 30.0) && near(&g[1]["b"][1], 20.0), "{g}");
    assert!(near(&g[3]["a"][0], 0.0) && near(&g[3]["a"][1], 20.0));
}

/// A spline from near the origin to near (10, 25) through a point between,
/// held to `y = a*x^2 + c`, its start on the origin; `more` adds
/// constraints after the equation, which is constraint 1.
fn parabola(more: &str) -> serde_json::Value {
    sketch(&format!(
        r#"{{"geometry":[
            {{"t":"spline","p":[[0.1,0.2],[5,6],[10.3,24]]}},
            {{"t":"point","p":[4,4.5]}}],
          "constraints":[
            {{"kind":"Coincident","first":{{"g":0,"p":1}},"second":{{"g":-1,"p":1}}}},
            {{"kind":"Equation","first":{{"g":0}},
              "equation":{{"text":"y = a*x^2 + c","params":[{{"name":"a","value":1}},{{"name":"c","value":0}}]}}}}
            {more}],"analyze":true}}"#
    ))
}

const END_AT_10_25: &str = r#",
    {"kind":"DistanceX","first":{"g":0,"p":2},"value":10},
    {"kind":"DistanceY","first":{"g":0,"p":2},"value":25}"#;

#[test]
fn sketch_equation_two_points_fix_its_parameters() {
    let s = parabola(END_AT_10_25);
    assert_eq!(s["converged"], true, "{s}");
    // The loose point is all that is left.
    assert_eq!(s["dof"], 2, "{s}");
    let fitted = &s["equations"][0];
    assert_eq!(fitted["constraint"], 1);
    assert!(near(&fitted["values"][0], 0.25) && near(&fitted["values"][1], 0.0), "{fitted}");
    // The point between is on the parabola, as far along as it was.
    let p = &s["geometry"][0]["p"];
    let (x, y) = (p[1][0].as_f64().unwrap(), p[1][1].as_f64().unwrap());
    assert!((x - 10.0 * 4.9 / 10.2).abs() < 1e-6, "{p}");
    assert!((y - 0.25 * x * x).abs() < 1e-6, "{p}");
    // The curve laid out is the parabola itself between the ends.
    let shape = &fitted["shape"];
    let poles: crate::sketch::Poles = serde_json::from_value(serde_json::json!({
        "degree": shape["degree"], "poles": shape["poles"], "knots": shape["knots"], "mults": shape["mults"]
    }))
    .unwrap();
    let flat = poles.flat().unwrap();
    for i in 0..=100 {
        let at = flat.at(10.0 * i as f64 / 100.0);
        assert!((at[1] - 0.25 * at[0] * at[0]).abs() < 1e-6, "{at:?}");
    }
    assert!(near(&shape["poles"][0][0], 0.0) && near(&shape["poles"].as_array().unwrap().last().unwrap()[1], 25.0));

    // With only one point given the curve can still swing about it.
    let loose = parabola("");
    assert_eq!(loose["converged"], true);
    assert_eq!(loose["dof"], 2 + 2, "{loose}");
}

#[test]
fn sketch_equation_third_point_holds_only_on_the_curve() {
    // (4, 4.5) is off y = x^2/4: held there and put on the curve, it fights.
    let off = parabola(&format!(
        r#"{END_AT_10_25},
        {{"kind":"Block","first":{{"g":1}}}},
        {{"kind":"PointOnObject","first":{{"g":1,"p":1}},"second":{{"g":0}}}}"#
    ));
    assert_eq!(off["converged"], false, "{off}");
    assert!(off["conflicting"].as_array().unwrap().iter().any(|c| c == 4 || c == 5), "{off}");

    // Free, it goes onto the curve, and slides along it.
    let on = parabola(&format!(
        r#"{END_AT_10_25},
        {{"kind":"PointOnObject","first":{{"g":1,"p":1}},"second":{{"g":0}}}}"#
    ));
    assert_eq!(on["converged"], true, "{on}");
    assert_eq!(on["dof"], 1, "{on}");
    let p = &on["geometry"][1]["p"];
    assert!(near(&p[1], 0.25 * p[0].as_f64().unwrap().powi(2)), "{p}");

    // Held where the curve is anyway, it holds, and adds nothing.
    let s = sketch(
        r#"{"geometry":[
            {"t":"spline","p":[[0,0],[5,6],[10,25]]},
            {"t":"point","p":[4,4]}],
          "constraints":[
            {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
            {"kind":"Equation","first":{"g":0},"equation":{"text":"y = a*x^2 + c","params":[{"name":"a","value":0.2},{"name":"c","value":0.1}]}},
            {"kind":"DistanceX","first":{"g":0,"p":2},"value":10},
            {"kind":"DistanceY","first":{"g":0,"p":2},"value":25},
            {"kind":"Block","first":{"g":1}},
            {"kind":"PointOnObject","first":{"g":1,"p":1},"second":{"g":0}}],"analyze":true}"#,
    );
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["dof"], 0, "{s}");
}

#[test]
fn sketch_equation_through_a_function_settles_on_it() {
    // y = a*sin(x/8) from the origin to (10, 3): only a is free.
    let s = sketch(
        r#"{"geometry":[{"t":"spline","p":[[0,0],[10,2]]}],
          "constraints":[
            {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
            {"kind":"Equation","first":{"g":0},"equation":{"text":"y = a*sin(x/8)","params":[{"name":"a","value":1}]}},
            {"kind":"DistanceX","first":{"g":0,"p":2},"value":10},
            {"kind":"DistanceY","first":{"g":0,"p":2},"value":3}],"analyze":true}"#,
    );
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["dof"], 0, "{s}");
    let a = s["equations"][0]["values"][0].as_f64().unwrap();
    assert!((a - 3.0 / (1.25f64).sin()).abs() < 1e-6, "{a}");

    // A held parameter is not worked out: with a held, the end's height
    // is the equation's.
    let held = sketch(
        r#"{"geometry":[{"t":"spline","p":[[0,0],[10,2]]}],
          "constraints":[
            {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
            {"kind":"Equation","first":{"g":0},"equation":{"text":"y = a*sin(x/8)","params":[{"name":"a","value":4,"held":true}]}},
            {"kind":"DistanceX","first":{"g":0,"p":2},"value":10}],"analyze":true}"#,
    );
    assert_eq!(held["converged"], true, "{held}");
    assert_eq!(held["dof"], 0, "{held}");
    assert!(near(&held["geometry"][0]["p"][1][1], 4.0 * (1.25f64).sin()), "{held}");
}

/// A spline from near (20, 0) to near (0, 10) through a point between,
/// held to the ellipse `x = a*cos(t), y = b*sin(t)` (constraint 0), with
/// `ends` added to the equation and `more` after it; and a loose point.
fn quarter(ends: &str, more: &str) -> serde_json::Value {
    sketch(&format!(
        r#"{{"geometry":[
            {{"t":"spline","p":[[19.5,0.3],[14,7],[0.2,9.6]]}},
            {{"t":"point","p":[10,10]}}],
          "constraints":[
            {{"kind":"Equation","first":{{"g":0}},
              "equation":{{"text":"x = a*cos(t), y = b*sin(t)",
                "params":[{{"name":"a","value":19}},{{"name":"b","value":9}}]{ends}}}}}
            {more}],"analyze":true}}"#
    ))
}

const ENDS_ON_THE_AXES: &str = r#",
    {"kind":"DistanceX","first":{"g":0,"p":1},"value":20},
    {"kind":"DistanceY","first":{"g":0,"p":1},"value":0},
    {"kind":"DistanceX","first":{"g":0,"p":2},"value":0},
    {"kind":"DistanceY","first":{"g":0,"p":2},"value":10}"#;

fn on_the_ellipse(p: &serde_json::Value) -> bool {
    let (x, y) = (p[0].as_f64().unwrap(), p[1].as_f64().unwrap());
    ((x / 20.0).powi(2) + (y / 10.0).powi(2) - 1.0).abs() < 1e-7
}

#[test]
fn sketch_equation_in_t_two_points_fix_its_parameters_and_its_ends() {
    let half_pi = std::f64::consts::FRAC_PI_2;
    // The ends' t given, or found from the points: the same.
    for ends in [r#","ends":[{"name":"start","value":0.05},{"name":"end","value":1.5}]"#, ""] {
        let s = quarter(ends, ENDS_ON_THE_AXES);
        assert_eq!(s["converged"], true, "{s}");
        // The loose point is all that is left.
        assert_eq!(s["dof"], 2, "{s}");
        let fitted = &s["equations"][0];
        assert!(near(&fitted["values"][0], 20.0) && near(&fitted["values"][1], 10.0), "{fitted}");
        assert!(near(&fitted["ends"][0], 0.0) && near(&fitted["ends"][1], half_pi), "{fitted}");
        // The point between is on the ellipse, and the curve laid out is
        // the ellipse between the ends.
        assert!(on_the_ellipse(&s["geometry"][0]["p"][1]), "{s}");
        let shape = &fitted["shape"];
        let poles: crate::sketch::Poles = serde_json::from_value(serde_json::json!({
            "degree": shape["degree"], "poles": shape["poles"], "knots": shape["knots"], "mults": shape["mults"]
        }))
        .unwrap();
        let flat = poles.flat().unwrap();
        for i in 0..=100 {
            let at = flat.at(half_pi * i as f64 / 100.0);
            assert!(((at[0] / 20.0).powi(2) + (at[1] / 10.0).powi(2) - 1.0).abs() < 1e-5, "{at:?}");
        }
    }
    // Ends left free: each can slide, and a and b and the ends' t move.
    let loose = quarter("", "");
    assert_eq!(loose["converged"], true, "{loose}");
    assert_eq!(loose["dof"], 4 + 2, "{loose}");
}

#[test]
fn sketch_equation_in_t_third_point_holds_only_on_the_curve() {
    // Free, it goes onto the curve, and slides along it.
    let on = quarter(
        "",
        &format!(r#"{ENDS_ON_THE_AXES}, {{"kind":"PointOnObject","first":{{"g":1,"p":1}},"second":{{"g":0}}}}"#),
    );
    assert_eq!(on["converged"], true, "{on}");
    assert_eq!(on["dof"], 1, "{on}");
    assert!(on_the_ellipse(&on["geometry"][1]["p"]), "{on}");

    // (10, 10) is off the ellipse: held there and put on it, it fights.
    let off = quarter(
        "",
        &format!(
            r#"{ENDS_ON_THE_AXES}, {{"kind":"Block","first":{{"g":1}}}},
            {{"kind":"PointOnObject","first":{{"g":1,"p":1}},"second":{{"g":0}}}}"#
        ),
    );
    assert_eq!(off["converged"], false, "{off}");

    // Held where the ellipse is anyway, it holds and adds nothing.
    let (x, y) = (20.0 * 1f64.cos(), 10.0 * 1f64.sin());
    let s = sketch(&format!(
        r#"{{"geometry":[
            {{"t":"spline","p":[[20,0],[14,7],[0,10]]}},
            {{"t":"point","p":[{x},{y}]}}],
          "constraints":[
            {{"kind":"Equation","first":{{"g":0}},"equation":{{"text":"x = a*cos(t), y = b*sin(t)",
              "params":[{{"name":"a","value":20}},{{"name":"b","value":10}}]}}}}
            {ENDS_ON_THE_AXES},
            {{"kind":"Block","first":{{"g":1}}}},
            {{"kind":"PointOnObject","first":{{"g":1,"p":1}},"second":{{"g":0}}}}],"analyze":true}}"#
    ));
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["dof"], 0, "{s}");
}

#[test]
fn sketch_equation_in_t_with_its_ends_held_places_them() {
    // A quarter circle of radius 10 from t = 0 to t = π/2: nothing else is
    // needed to say where its ends are.
    let half_pi = std::f64::consts::FRAC_PI_2;
    let s = sketch(&format!(
        r#"{{"geometry":[{{"t":"spline","p":[[9,1],[7,6],[1,9]]}}],
          "constraints":[
            {{"kind":"Equation","first":{{"g":0}},"equation":{{"text":"x = r*cos(t), y = r*sin(t)",
              "params":[{{"name":"r","value":10,"held":true}}],
              "ends":[{{"name":"start","value":0,"held":true}},{{"name":"end","value":{half_pi},"held":true}}]}}}}],
          "analyze":true}}"#
    ));
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["dof"], 0, "{s}");
    let p = &s["geometry"][0]["p"];
    assert!(near(&p[0][0], 10.0) && near(&p[0][1], 0.0), "{p}");
    assert!(near(&p[2][0], 0.0) && near(&p[2][1], 10.0), "{p}");
    assert!((p[1][0].as_f64().unwrap().hypot(p[1][1].as_f64().unwrap()) - 10.0).abs() < 1e-7, "{p}");

    // Laid out from where they are, solving nothing.
    let shapes = sketch(&format!(
        r#"{{"geometry":[{{"t":"spline","p":[[10,0],[0,10]]}}],
          "constraints":[
            {{"kind":"Equation","first":{{"g":0}},"equation":{{"text":"x = r*cos(t), y = r*sin(t)",
              "params":[{{"name":"r","value":10}}],
              "ends":[{{"name":"start","value":0}},{{"name":"end","value":{half_pi}}}]}}}}],
          "shapes_only":true}}"#
    ));
    let fitted = &shapes["equations"][0];
    assert!(fitted["problem"].is_null(), "{shapes}");
    assert!(near(&fitted["ends"][1], half_pi), "{shapes}");
}

/// A spline from near (20, 0) to near the y axis through a point between,
/// held to `2x^2 + y^2 = a` (constraint 0), its start at (20, 0) and its
/// end on the y axis; `more` after, and a loose point.
fn ellipse_in_x_and_y(more: &str) -> serde_json::Value {
    sketch(&format!(
        r#"{{"geometry":[
            {{"t":"spline","p":[[19.5,0.3],[14,12],[0.2,27]]}},
            {{"t":"point","p":[10,10]}}],
          "constraints":[
            {{"kind":"Equation","first":{{"g":0}},
              "equation":{{"text":"2x^2 + y^2 = a","params":[{{"name":"a","value":700}}]}}}},
            {{"kind":"DistanceX","first":{{"g":0,"p":1}},"value":20}},
            {{"kind":"DistanceY","first":{{"g":0,"p":1}},"value":0}},
            {{"kind":"DistanceX","first":{{"g":0,"p":2}},"value":0}}
            {more}],"analyze":true}}"#
    ))
}

fn on_2x2_y2_800(p: &serde_json::Value) -> bool {
    let (x, y) = (p[0].as_f64().unwrap(), p[1].as_f64().unwrap());
    (2.0 * x * x + y * y - 800.0).abs() < 1e-6 && x > -1e-9 && y > -1e-9
}

#[test]
fn sketch_equation_in_x_and_y_one_end_fixes_an_ellipse_of_one_shape() {
    let s = ellipse_in_x_and_y("");
    assert_eq!(s["converged"], true, "{s}");
    // The loose point is all that is left: a is the family's one freedom.
    assert_eq!(s["dof"], 2, "{s}");
    let fitted = &s["equations"][0];
    assert!(fitted["problem"].is_null(), "{fitted}");
    assert!(near(&fitted["values"][0], 800.0), "{fitted}");
    let p = &s["geometry"][0]["p"];
    assert!(near(&p[2][0], 0.0) && near(&p[2][1], 800f64.sqrt()), "{p}");
    // The point between is on the quarter, and so is the curve laid out.
    assert!(on_2x2_y2_800(&p[1]), "{p}");
    let shape = &fitted["shape"];
    let poles: crate::sketch::Poles = serde_json::from_value(serde_json::json!({
        "degree": shape["degree"], "poles": shape["poles"], "knots": shape["knots"], "mults": shape["mults"]
    }))
    .unwrap();
    let (flat, span) = (poles.flat().unwrap(), shape["knots"].as_array().unwrap().last().unwrap().as_f64().unwrap());
    for i in 0..=100 {
        let at = flat.at(span * i as f64 / 100.0);
        assert!((2.0 * at[0] * at[0] + at[1] * at[1] - 800.0).abs() / (4.0 * at[0]).hypot(2.0 * at[1]) < 1e-4, "{at:?}");
        assert!(at[0] > -1e-9 && at[1] > -1e-9, "{at:?}");
    }

    // Its end held at a height too, the ellipse cannot be both.
    let over = ellipse_in_x_and_y(r#", {"kind":"DistanceY","first":{"g":0,"p":2},"value":10}"#);
    assert_eq!(over["converged"], false, "{over}");

    // A point put on it slides along it.
    let on = ellipse_in_x_and_y(r#", {"kind":"PointOnObject","first":{"g":1,"p":1},"second":{"g":0}}"#);
    assert_eq!(on["converged"], true, "{on}");
    assert_eq!(on["dof"], 1, "{on}");
    let q = &on["geometry"][1]["p"];
    let (x, y) = (q[0].as_f64().unwrap(), q[1].as_f64().unwrap());
    assert!((2.0 * x * x + y * y - 800.0).abs() < 1e-6, "{q}");
}

#[test]
fn sketch_equation_that_cannot_be_read_is_left_out_and_says_why() {
    let s = sketch(
        r#"{"geometry":[{"t":"spline","p":[[0,0],[10,2]]}],
          "constraints":[
            {"kind":"Equation","first":{"g":0},"equation":{"text":"y = frob(x)"}}],"analyze":true}"#,
    );
    assert_eq!(s["unsupported"], serde_json::json!([0]));
    assert!(s["equations"][0]["problem"].as_str().unwrap().contains("frob"), "{s}");

    let shapes = sketch(
        r#"{"geometry":[{"t":"spline","p":[[0,1],[10,101]]}],
          "constraints":[
            {"kind":"Equation","first":{"g":0},"equation":{"text":"y = x^2 + c","params":[{"name":"c","value":1}]}}],
          "shapes_only":true}"#,
    );
    assert!(near(&shapes["equations"][0]["shape"]["poles"][1][1], 1.0 + 0.0), "{shapes}");
}

#[test]
fn sketch_conflict_is_named_and_leaves_the_sketch_alone() {
    let s = sketch(
        r#"{"geometry":[{"t":"line","a":[0,0],"b":[10,0]}],
            "constraints":[
              {"kind":"Distance","first":{"g":0},"value":10},
              {"kind":"Distance","first":{"g":0},"value":15},
              {"kind":"Bogus","first":{"g":0}}],"analyze":true}"#,
    );
    assert_eq!(s["converged"], false);
    assert!(!s["conflicting"].as_array().unwrap().is_empty());
    assert_eq!(s["unsupported"], serde_json::json!([2]));
    assert!(near(&s["geometry"][0]["b"][0], 10.0));
}

#[test]
fn sketch_arc_tangent_radius_and_angle() {
    // A line running into an arc, tangent where they meet; a second line at
    // 30 degrees to the first.
    let s = sketch(
        r#"{"geometry":[
              {"t":"line","a":[0,0.4],"b":[10.2,0.1]},
              {"t":"arc","c":[10,5.3],"r":5.2,"start":-1.5,"end":0.1},
              {"t":"line","a":[0,0],"b":[8,5]},
              {"t":"circle","c":[3,9],"r":2},
              {"t":"point","p":[3.2,8.8]}],
            "constraints":[
              {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
              {"kind":"Horizontal","first":{"g":0}},
              {"kind":"Tangent","first":{"g":0,"p":2},"second":{"g":1,"p":1}},
              {"kind":"Radius","first":{"g":1},"value":5},
              {"kind":"Distance","first":{"g":0},"value":10},
              {"kind":"Angle","first":{"g":1},"value":1.5707963267948966},
              {"kind":"Coincident","first":{"g":2,"p":1},"second":{"g":-1,"p":1}},
              {"kind":"Angle","first":{"g":0,"p":1},"second":{"g":2,"p":1},"value":0.5235987755982988},
              {"kind":"Distance","first":{"g":2},"value":8},
              {"kind":"Equal","first":{"g":3},"second":{"g":1}},
              {"kind":"Coincident","first":{"g":4,"p":1},"second":{"g":3,"p":3}},
              {"kind":"DistanceX","first":{"g":4,"p":1},"value":3},
              {"kind":"Distance","first":{"g":4,"p":1},"second":{"g":0},"value":9}],
            "analyze":true}"#,
    );
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["dof"], 0, "{s}");
    let g = &s["geometry"];
    assert!(near(&g[0]["b"][0], 10.0) && near(&g[0]["b"][1], 0.0), "{g}");
    assert!(near(&g[1]["c"][0], 10.0) && near(&g[1]["c"][1], 5.0) && near(&g[1]["r"], 5.0), "{g}");
    assert!(near(&g[1]["end"], 0.0), "{g}");
    assert!(near(&g[2]["b"][0], 8.0 * 0.5235987755982988f64.cos()), "{g}");
    assert!(near(&g[2]["b"][1], 4.0), "{g}");
    assert!(near(&g[3]["r"], 5.0) && near(&g[3]["c"][0], 3.0) && near(&g[3]["c"][1], 9.0), "{g}");
}

/// A distance across a centerline holds a point half the value off the
/// line, on the side it was on, whether the line is the sketch's own or an
/// axis.
#[test]
fn sketch_distance_across_a_centerline() {
    let s = sketch(
        r#"{"geometry":[
              {"t":"line","a":[-5,1],"b":[30,1]},
              {"t":"point","p":[4,-7]},
              {"t":"point","p":[2,9]}],
            "constraints":[
              {"kind":"Horizontal","first":{"g":0}},
              {"kind":"Distance","first":{"g":1,"p":1},"second":{"g":0},"value":20,"centerline":true},
              {"kind":"Distance","first":{"g":2,"p":1},"second":{"g":-2},"value":12,"centerline":true}],
            "analyze":true}"#,
    );
    assert_eq!(s["converged"], true, "{s}");
    assert_eq!(s["unsupported"], serde_json::json!([]), "{s}");
    let g = &s["geometry"];
    let line = g[0]["a"][1].as_f64().unwrap();
    assert!(near(&g[1]["p"][1], line - 10.0), "{g}");
    assert!(near(&g[2]["p"][0], 6.0), "{g}");
}

#[test]
fn sketch_drag_starts_from_where_the_pointer_is() {
    let s = sketch(
        r#"{"geometry":[{"t":"line","a":[0,0],"b":[10,0]}],
            "constraints":[
              {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
              {"kind":"Distance","first":{"g":0},"value":10}],
            "moves":[{"g":0,"p":2,"to":[0,20]}]}"#,
    );
    assert_eq!(s["converged"], true);
    assert!(near(&s["geometry"][0]["b"][0], 0.0) && near(&s["geometry"][0]["b"][1], 10.0), "{s}");
}

#[test]
fn sketch_drag_carries_a_rigid_shape_with_the_corner() {
    // Dragging one corner of a sized rectangle moves the whole rectangle.
    let s = sketch(&format!(
        r#"{{{RECTANGLE},
        {{"kind":"Distance","first":{{"g":0}},"value":28}},
        {{"kind":"Distance","first":{{"g":1}},"value":20}}],
        "moves":[{{"g":0,"p":1,"to":[5,7]}}]}}"#
    ));
    assert_eq!(s["converged"], true, "{s}");
    let g = &s["geometry"];
    assert!(near(&g[0]["a"][0], 5.0) && near(&g[0]["a"][1], 7.0), "{g}");
    assert!(near(&g[1]["b"][0], 33.0) && near(&g[1]["b"][1], 27.0), "{g}");
}

#[test]
fn sketch_drag_past_what_constraints_allow_goes_as_far_as_it_can() {
    let s = sketch(
        r#"{"geometry":[{"t":"line","a":[0,0],"b":[10,0]}],
            "constraints":[
              {"kind":"Coincident","first":{"g":0,"p":1},"second":{"g":-1,"p":1}},
              {"kind":"Distance","first":{"g":0},"value":10}],
            "moves":[{"g":0,"p":2,"to":[0,30]}]}"#,
    );
    assert_eq!(s["converged"], true, "{s}");
    assert!(near(&s["geometry"][0]["b"][0], 0.0) && near(&s["geometry"][0]["b"][1], 10.0), "{s}");
}

// MARK: Shell, draft, sweep, loft and extruding up to a face

fn square(side: f64) -> String {
    format!(
        r#"[{{"t":"line","a":[0,0],"b":[{side},0],"n":"e0"}},{{"t":"line","a":[{side},0],"b":[{side},{side}],"n":"e1"}},
        {{"t":"line","a":[{side},{side}],"b":[0,{side}],"n":"e2"}},{{"t":"line","a":[0,{side}],"b":[0,0],"n":"e3"}}]"#
    )
}

fn block() -> DMSolid {
    solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[20,20,10],"name":"box"}}"#), &[])
}

/// Taking a pocket's faces off fills it, and a boss's takes it away: the
/// faces round each run on and close the gap.
#[test]
fn defeature_fills_a_pocket_and_takes_a_boss_away() {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[20,20,4],"name":"plate"}}"#), &[]);
    let dent = solid(r#"{"op":"block","frame":{"o":[5,5,2],"z":[0,0,1],"x":[1,0,0]},"size":[4,4,3],"name":"dent"}"#, &[]);
    let pocketed = solid(r#"{"op":"difference"}"#, &[&plate, &dent]);
    assert!((volume(&pocketed) - 1568.0).abs() < 1e-9);
    let pocket: Vec<String> = pocketed
        .brep
        .face_ids()
        .flat_map(|id| pocketed.brep.face(id).names.iter().map(|n| n.to_string()).collect::<Vec<_>>())
        .filter(|n| n.starts_with("dent."))
        .collect();
    assert_eq!(pocket.len(), 5, "{pocket:?}");
    let filled = solid(&format!(r#"{{"op":"defeature","faces":{}}}"#, serde_json::to_string(&pocket).unwrap()), &[&pocketed]);
    assert!(springrep::check::check(&filled.brep).is_empty());
    assert!((volume(&filled) - 1600.0).abs() < 1e-6, "{}", volume(&filled));
    assert_eq!(info(&filled)["faces"], 6);

    let boss = solid(
        r#"{"op":"cylinder","frame":{"o":[10,10,4],"z":[0,0,1],"x":[1,0,0]},"radius":3,"height":2,"name":"boss"}"#,
        &[],
    );
    let bossed = solid(r#"{"op":"union"}"#, &[&plate, &boss]);
    let gone = solid(r#"{"op":"defeature","faces":["boss.side","boss.end"]}"#, &[&bossed]);
    assert!((volume(&gone) - 1600.0).abs() < 1e-6, "{}", volume(&gone));

    assert!(run(&op(r#"{"op":"defeature","faces":[]}"#), &[&plate.brep]).is_err());
}

#[test]
fn shell_hollows_and_opens_a_face() {
    let open = solid(r#"{"op":"shell","faces":["box.end"],"thickness":2,"name":"shell"}"#, &[&block()]);
    assert!((volume(&open) - (4000.0 - 16.0 * 16.0 * 8.0)).abs() < 1e-6, "{}", volume(&open));
    let closed = solid(r#"{"op":"shell","faces":[],"thickness":2,"name":"shell"}"#, &[&block()]);
    assert!((volume(&closed) - (4000.0 - 16.0 * 16.0 * 6.0)).abs() < 1e-6, "{}", volume(&closed));
    let outward =
        solid(r#"{"op":"shell","faces":["box.end"],"thickness":1,"outward":true,"name":"shell"}"#, &[&block()]);
    assert!((volume(&outward) - (22.0 * 22.0 * 11.0 - 4000.0)).abs() < 1e-6, "{}", volume(&outward));

    let error = run(&op(r#"{"op":"shell","faces":["box.lid"],"thickness":2,"name":"shell"}"#), &[&block().brep])
        .err()
        .expect("a face that is not there is refused");
    assert!(error.contains("no face named box.lid"), "{error}");
}

#[test]
fn draft_tilts_the_sides_about_the_neutral_plane() {
    let angle = 5f64.to_radians();
    let drafted = solid(
        &format!(
            r#"{{"op":"draft","faces":["box.u_min","box.u_max","box.v_min","box.v_max"],"origin":[0,0,0],"pull":[0,0,1],"angle":{angle}}}"#
        ),
        &[&block()],
    );
    // A frustum of a pyramid: the base stays, the top is narrower all round.
    let top = 20.0 - 2.0 * 10.0 * angle.tan();
    let expected = 10.0 / 3.0 * (400.0 + top * top + 20.0 * top);
    assert!((volume(&drafted) - expected).abs() < 1e-6, "{} {expected}", volume(&drafted));
}

#[test]
fn extrude_stops_at_a_named_face() {
    let block = block();
    // Parallel: from a plane 25 above the origin down to the top of the box.
    let pad = solid(
        &format!(
            r#"{{"op":"extrude","segments":{},"frame":{{"o":[0,0,25],"z":[0,0,1],"x":[1,0,0]}},"from":0,"to":0,"until":"box.end","name":"pad"}}"#,
            square(4.0)
        ),
        &[&block],
    );
    assert!((volume(&pad) - 16.0 * 15.0).abs() < 1e-6, "{}", volume(&pad));

    // Tilted: up to a face drafted 45 degrees, where the sweep ends in a wedge.
    let leaning = solid(
        &format!(
            r#"{{"op":"draft","faces":["box.u_max"],"origin":[0,0,0],"pull":[0,0,1],"angle":{}}}"#,
            45f64.to_radians()
        ),
        &[&block],
    );
    // The leaning face is the plane x + z = 20. A 4 by 4 square in the YZ
    // plane, from z = 2 to 6, reaches it between x = 14 and x = 18.
    let wedge = solid(
        &format!(
            r#"{{"op":"extrude","segments":{},"frame":{{"o":[0,0,2],"z":[1,0,0],"x":[0,1,0]}},"from":0,"to":0,"until":"box.u_max","name":"pad"}}"#,
            square(4.0)
        ),
        &[&leaning],
    );
    assert!((volume(&wedge) - 16.0 * 16.0).abs() < 1e-6, "{}", volume(&wedge));
}

/// Up to a face that is not flat the sweep ends on the face itself, and with
/// an offset on the face's offset surface: a square swept from inside a rod
/// out to its side, to a smaller cylinder inside it, to a larger one outside
/// it, and from outside the rod in to beneath its side.
#[test]
fn extrude_stops_at_a_face_that_is_not_flat() {
    let rod = solid(r#"{"op":"cylinder","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":10,"height":20,"name":"rod"}"#, &[]);
    // A strip of a disc of radius r, 2 either side of the middle, 4 deep.
    let strip = |r: f64| 4.0 * 2.0 * ((r * r - 4.0).sqrt() + r * r / 2.0 * (2.0 / r).asin());
    let inside = r#"{"o":[0,-2,8],"z":[1,0,0],"x":[0,1,0]}"#;
    for (offset, radius) in [(0.0, 10.0), (2.0, 8.0), (-1.0, 11.0)] {
        let pad = extrude_with(&square(4.0), inside, &format!(r#""from":0,"to":0,"until":"rod.side","offset":{offset}"#), &[&rod]);
        assert!((volume(&pad) - strip(radius)).abs() < 1e-4, "{offset}: {} {}", volume(&pad), strip(radius));
    }
    let outside = r#"{"o":[-15,-2,8],"z":[1,0,0],"x":[0,1,0]}"#;
    let pocket = extrude_with(&square(4.0), outside, r#""from":0,"to":0,"until":"rod.side","offset":2"#, &[&rod]);
    let expected = 4.0 * 4.0 * 15.0 - strip(8.0);
    assert!((volume(&pocket) - expected).abs() < 1e-4, "{} {expected}", volume(&pocket));
    // Its far end is its end, whatever the rod calls the face.
    assert!(face_names(&pocket).contains(&"pad.end".to_string()), "{:?}", face_names(&pocket));

    // An outline that reaches past the rod's top is not wholly over its side.
    let high = r#"{"o":[0,-2,18],"z":[1,0,0],"x":[0,1,0]}"#;
    let text = format!(r#"{{"op":"extrude","segments":{},"frame":{high},"from":0,"to":0,"until":"rod.side","name":"pad"}}"#, square(4.0));
    let why = run(&op(&text), &[&rod.brep]).map(|_| ()).unwrap_err();
    assert!(why.contains("not wholly over"), "{why}");
}

/// Pockets from the flat back of a dish up to its hollow face, a parabola
/// turned about the axis, each stopping 4 beneath it: their floors follow
/// the dish.
#[test]
fn extrude_stops_beneath_a_dished_face() {
    // z = 25 + r²/3200 out to r = 100, on a blank 25 thick at its middle.
    let dish = solid(
        r#"{"op":"revolve","segments":[{"t":"line","a":[0,0],"b":[0,25],"n":"e0"},
        {"t":"bspline","degree":2,"poles":[[0,25],[50,25],[100,28.125]],"knots":[0,1],"mults":[3,3],"n":"e1"},
        {"t":"line","a":[100,28.125],"b":[100,0],"n":"e2"},{"t":"line","a":[100,0],"b":[0,0],"n":"e3"}],
        "frame":{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]},"origin":[0,0,0],"dir":[0,0,1],"angle":360,"name":"dish"}"#,
        &[],
    );
    assert!(face_names(&dish).contains(&"dish.e1".to_string()), "{:?}", face_names(&dish));
    // The mean of r² over a square of side 10 with its corner at (x, y).
    let mean = |x: f64, y: f64| ((x + 10.0).powi(3) - x.powi(3)) / 30.0 + ((y + 10.0).powi(3) - y.powi(3)) / 30.0;
    for (x, y) in [(40.0, 20.0), (-5.0, -5.0), (-70.0, 30.0)] {
        let frame = format!(r#"{{"o":[{x},{y},0],"z":[0,0,1],"x":[1,0,0]}}"#);
        let pocket = extrude_with(&square(10.0), &frame, r#""from":0,"to":0,"until":"dish.e1","offset":4"#, &[&dish]);
        // The face moved 4 along its normals is within a few microns of the
        // one 4 lower, as flat as the dish is.
        let slope = mean(x, y).sqrt() / 1600.0;
        let expected = 100.0 * (25.0 + mean(x, y) / 3200.0 - 4.0 * (1.0 + slope * slope).sqrt());
        assert!((volume(&pocket) - expected).abs() < 0.02, "{x} {y}: {} {expected}", volume(&pocket));
    }
}

/// A sweep that starts at a plane tilted to its sketch's: both its ends are
/// tilted as the plane is, a length apart along the sketch's normal; or it
/// runs from the plane up to a face.
#[test]
fn extrude_second_side_goes_up_to_a_face() {
    // A 4 by 4 square on the ground, between a box above it (z 20 to 30) and
    // one below (z -30 to -12).
    let block = |z: f64, height: f64, name: &str| {
        solid(
            &format!(
                r#"{{"op":"block","frame":{{"o":[-20,-20,{z}],"z":[0,0,1],"x":[1,0,0]}},"size":[40,40,{height}],"name":"{name}"}}"#
            ),
            &[],
        )
    };
    let (above, below) = (block(20.0, 10.0, "top"), block(-30.0, 18.0, "low"));
    // 5 up, and the other way down to the first face of the box below, its
    // top at -12: 17 in all.
    let down = extrude_with(&square(4.0), WORLD, r#""from":0,"to":5,"behind_up_to":"first""#, &[&below]);
    assert!((volume(&down) - 16.0 * 17.0).abs() < 1e-6, "{}", volume(&down));
    assert!((extent(&down)[2] + 12.0).abs() < 1e-9 && (extent(&down)[5] - 5.0).abs() < 1e-9, "{:?}", extent(&down));
    // To its last face, the underside at -30, and 2 beneath that into it.
    let last = extrude_with(&square(4.0), WORLD, r#""from":0,"to":5,"behind_up_to":"last","behind_offset":2"#, &[&below]);
    assert!((extent(&last)[2] + 28.0).abs() < 1e-9, "{:?}", extent(&last));
    // Reversed, the first side goes down 5 and the second up to the box above.
    let up = extrude_with(&square(4.0), WORLD, r#""from":-5,"to":0,"reversed":true,"behind_up_to":"first""#, &[&above]);
    assert!((extent(&up)[2] + 5.0).abs() < 1e-9 && (extent(&up)[5] - 20.0).abs() < 1e-9, "{:?}", extent(&up));
    // Each side up to a face of its own: the first found on the first
    // input, the second on the one it says.
    let both = extrude_with(
        &square(4.0),
        WORLD,
        r#""from":0,"to":0,"up_to":"first","behind_up_to":"first","behind_on":1"#,
        &[&above, &below],
    );
    assert!((volume(&both) - 16.0 * 32.0).abs() < 1e-6, "{}", volume(&both));
    // A plane given outright, tilted: 5 up from the sketch, and down to
    // x + z = -10, which is 12 below the middle of the outline.
    let tilted = extrude_with(&square(4.0), WORLD, r#""from":0,"to":5,"behind":{"o":[0,0,-10],"n":[1,0,1]}"#, &[]);
    assert!((volume(&tilted) - 16.0 * 17.0).abs() < 1e-6, "{}", volume(&tilted));
    assert!((extent(&tilted)[5] - 5.0).abs() < 1e-9, "{:?}", extent(&tilted));

    // A face named for the first side says the way: up to the underside of
    // the box above, and the second side to the first face the other way,
    // whatever `reversed` says.
    let named = extrude_with(
        &square(4.0),
        WORLD,
        r#""from":0,"to":0,"until":"top.start","reversed":true,"behind_up_to":"first","behind_on":1"#,
        &[&above, &below],
    );
    assert!((volume(&named) - 16.0 * 32.0).abs() < 1e-6, "{}", volume(&named));

    // Both ways up to the one face, as FreeCAD's Symmetric: to the underside
    // of the box above at 20, and as far below.
    let both_ways = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"up_to":"first","mirrored":true"#, &[&above]);
    assert!((volume(&both_ways) - 16.0 * 40.0).abs() < 1e-6, "{}", volume(&both_ways));
    assert!((extent(&both_ways)[2] + 20.0).abs() < 1e-9 && (extent(&both_ways)[5] - 20.0).abs() < 1e-9);
}

#[test]
fn extrude_goes_up_to_the_solid() {
    // A 4 by 4 square on the ground under a box whose underside leans: its
    // frame's normal is tilted, so the underside is the plane x + z = 20.
    let leaning = solid(
        r#"{"op":"block","frame":{"o":[-10,-20,30],"z":[1,0,1],"x":[1,0,-1]},"size":[40,40,10],"name":"box"}"#,
        &[],
    );
    // Up to it, whatever face is there: the top of the sweep lies on the
    // leaning underside, at 20 - x over the square, 18 on average.
    let pad = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"up_to_solid":true"#, &[&leaning]);
    assert!((volume(&pad) - 16.0 * 18.0).abs() < 1e-6, "{}", volume(&pad));
    assert!((extent(&pad)[5] - 20.0).abs() < 1e-6, "{:?}", extent(&pad));
    // And 3 the other way as well.
    let both = extrude_with(&square(4.0), WORLD, r#""from":-3,"to":0,"up_to_solid":true"#, &[&leaning]);
    assert!((volume(&both) - 16.0 * 21.0).abs() < 1e-6, "{}", volume(&both));
    assert!((extent(&both)[2] + 3.0).abs() < 1e-9, "{:?}", extent(&both));

    // Out of a solid's material, for a cut: from inside a box that stands
    // from 20 to 30, up and out through its top.
    let block = solid(
        r#"{"op":"block","frame":{"o":[-20,-20,20],"z":[0,0,1],"x":[1,0,0]},"size":[40,40,10],"name":"box"}"#,
        &[],
    );
    let inside = r#"{"o":[0,0,24],"z":[0,0,1],"x":[1,0,0]}"#;
    let hole = extrude_with(&square(4.0), inside, r#""from":0,"to":0,"up_to_solid":true,"out_of":true"#, &[&block]);
    assert!((volume(&hole) - 16.0 * 6.0).abs() < 1e-6, "{}", volume(&hole));
    // Reversed, down and out through its underside.
    let down =
        extrude_with(&square(4.0), inside, r#""from":0,"to":0,"up_to_solid":true,"out_of":true,"reversed":true"#, &[&block]);
    assert!((volume(&down) - 16.0 * 4.0).abs() < 1e-6, "{}", volume(&down));
}

#[test]
fn extrude_goes_up_to_a_plane() {
    // A 4 by 4 square on the ground up to a plane 7 above it, and 2 on past.
    let level = r#""end":{"o":[0,0,7],"n":[0,0,1]}"#;
    let pad = extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,{level}"#), &[]);
    assert!((volume(&pad) - 16.0 * 7.0).abs() < 1e-6, "{}", volume(&pad));
    let on = extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,"offset":2,{level}"#), &[]);
    assert!((volume(&on) - 16.0 * 9.0).abs() < 1e-6, "{}", volume(&on));
    // One beneath is gone down to, whichever way its normal points, and an
    // offset is on past it that way: down.
    let down = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"offset":1,"end":{"o":[0,0,-5],"n":[0,0,1]}"#, &[]);
    assert!((volume(&down) - 16.0 * 6.0).abs() < 1e-6, "{}", volume(&down));
    assert!((extent(&down)[2] + 6.0).abs() < 1e-9, "{:?}", extent(&down));
    // A tilted one, x + z = 10: 10 - x high over the square, 8 on average.
    let tilted = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"end":{"o":[0,0,10],"n":[1,0,1]}"#, &[]);
    assert!((volume(&tilted) - 16.0 * 8.0).abs() < 1e-6, "{}", volume(&tilted));
    // A second side to a plane 4 beneath and 1 on past it, with 3 ahead.
    let both = extrude_with(
        &square(4.0), WORLD, r#""from":0,"to":3,"behind":{"o":[0,0,-4],"n":[0,0,1]},"behind_offset":1"#, &[],
    );
    assert!((volume(&both) - 16.0 * 8.0).abs() < 1e-6, "{}", volume(&both));
    assert!((extent(&both)[2] + 5.0).abs() < 1e-9, "{:?}", extent(&both));
    // Both ways up to the one plane, and along a way of its own.
    let mirror = extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,"mirrored":true,{level}"#), &[]);
    assert!((volume(&mirror) - 16.0 * 14.0).abs() < 1e-6, "{}", volume(&mirror));
    let leaned = extrude_with(
        &square(4.0), WORLD, &format!(r#""from":0,"to":0,"slant":[0.7071067811865476,0,0.7071067811865476],{level}"#), &[],
    );
    assert!((volume(&leaned) - 16.0 * 7.0).abs() < 1e-6, "{}", volume(&leaned));
    assert!((extent(&leaned)[3] - 11.0).abs() < 1e-6, "{:?}", extent(&leaned));
}

#[test]
fn extrude_tapers_along_a_way_of_its_own() {
    // A 4 by 4 square swept 4 up along (1, 0, 1) with sides that lean out
    // by 0.25 for each unit of height: at the top it is 6 by 6, and 4 along.
    let lean = 0.25_f64.atan();
    let flared = extrude_with(
        &square(4.0), WORLD,
        &format!(r#""from":0,"to":4,"taper":[0,{lean}],"slant":[0.7071067811865476,0,0.7071067811865476]"#), &[],
    );
    // A frustum: (16 + 36 + 4 * 25) * 4 / 6.
    assert!((volume(&flared) - 152.0 * 4.0 / 6.0).abs() < 1e-6, "{}", volume(&flared));
    let reach = extent(&flared);
    assert!((reach[3] - 9.0).abs() < 1e-6 && reach[0].abs() < 1e-6 && (reach[4] - 5.0).abs() < 1e-6, "{reach:?}");
}

#[test]
fn extrude_goes_up_to_a_face_along_a_way_of_its_own() {
    // A 4 by 4 square on the ground under a box from 20 to 30, swept along
    // (1, 0, 1): up to the underside it is 20 high and has moved 20 along x,
    // from 0 to 4 at the foot to 20 to 24 at the top.
    let block = solid(
        r#"{"op":"block","frame":{"o":[-40,-40,20],"z":[0,0,1],"x":[1,0,0]},"size":[80,80,10],"name":"box"}"#,
        &[],
    );
    let slant = r#""slant":[0.7071067811865476,0,0.7071067811865476]"#;
    let first = extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,"up_to":"first",{slant}"#), &[&block]);
    assert!((volume(&first) - 16.0 * 20.0).abs() < 1e-6, "{}", volume(&first));
    let reach = extent(&first);
    assert!((reach[5] - 20.0).abs() < 1e-6 && (reach[3] - 24.0).abs() < 1e-6 && reach[0].abs() < 1e-6, "{reach:?}");
    // Up to the last face, its top, and 2 short of it.
    let last =
        extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,"up_to":"last","offset":2,{slant}"#), &[&block]);
    assert!((volume(&last) - 16.0 * 28.0).abs() < 1e-6, "{}", volume(&last));
    // A second side up to the first face the other way, with a length ahead:
    // from the top of a box beneath, 10 below the sketch, to 5 above it.
    let beneath = solid(
        r#"{"op":"block","frame":{"o":[-40,-40,-20],"z":[0,0,1],"x":[1,0,0]},"size":[80,80,10],"name":"low"}"#,
        &[],
    );
    let both =
        extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":5,"behind_up_to":"first",{slant}"#), &[&beneath]);
    assert!((volume(&both) - 16.0 * 15.0).abs() < 1e-6, "{}", volume(&both));
    let reach = extent(&both);
    assert!((reach[2] + 10.0).abs() < 1e-6 && (reach[0] + 10.0).abs() < 1e-6 && (reach[3] - 9.0).abs() < 1e-6, "{reach:?}");
    // Both ways up to the one face: as far the other way along the same way.
    let mirror = extrude_with(
        &square(4.0), WORLD, &format!(r#""from":0,"to":0,"up_to":"first","mirrored":true,{slant}"#), &[&block],
    );
    assert!((volume(&mirror) - 16.0 * 40.0).abs() < 1e-6, "{}", volume(&mirror));
    let reach = extent(&mirror);
    assert!((reach[0] + 20.0).abs() < 1e-6 && (reach[3] - 24.0).abs() < 1e-6, "{reach:?}");
    // Up to the shape, whatever is there: the leaning underside x + z = 20,
    // which the line from a point (x, 0) meets at height 10 - x / 2: 9 on
    // average over the square, and 10 at most.
    let leaning = solid(
        r#"{"op":"block","frame":{"o":[-10,-20,30],"z":[1,0,1],"x":[1,0,-1]},"size":[40,40,10],"name":"box"}"#,
        &[],
    );
    let pad = extrude_with(&square(4.0), WORLD, &format!(r#""from":0,"to":0,"up_to_solid":true,{slant}"#), &[&leaning]);
    assert!((volume(&pad) - 16.0 * 9.0).abs() < 1e-6, "{}", volume(&pad));
    assert!((extent(&pad)[5] - 10.0).abs() < 1e-6, "{:?}", extent(&pad));
}

#[test]
fn extrude_starts_at_a_tilted_plane() {
    let names = |s: &DMSolid| -> Vec<String> {
        let drawn = mesh(s, 0.0).expect("it draws");
        let topology: serde_json::Value = serde_json::from_str(drawn.topology.to_str().unwrap()).unwrap();
        topology["faces"]
            .as_array()
            .unwrap()
            .iter()
            .flat_map(|f| f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()))
            .collect()
    };
    // A 4 by 4 square on the ground, begun at the plane x + z = 10 and run 5
    // up from it: a slab sheared along x, as big as one that is not.
    let slab = extrude_with(&square(4.0), WORLD, r#""from":0,"to":5,"start":{"o":[0,0,10],"n":[1,0,1]}"#, &[]);
    assert!((volume(&slab) - 80.0).abs() < 1e-6, "{}", volume(&slab));
    let reach = extent(&slab);
    let (low, high) = (reach[2], reach[5]);
    assert!((high - low - (5.0 + (reach[3] - reach[0]))).abs() < 1e-6, "{reach:?}");
    let called = names(&slab);
    assert!(called.contains(&"pad.start".to_string()) && called.contains(&"pad.end".to_string()), "{called:?}");
    assert!(called.iter().all(|n| n.starts_with("pad.")), "{called:?}");

    // The other way, and from behind the plane: as much of it either side.
    let under = extrude_with(&square(4.0), WORLD, r#""from":-5,"to":0,"start":{"o":[0,0,10],"n":[1,0,1]}"#, &[]);
    assert!((volume(&under) - 80.0).abs() < 1e-6, "{}", volume(&under));
    assert!((extent(&under)[5] - (high - 5.0)).abs() < 1e-6, "{:?}", extent(&under));

    // From the same plane up to the top of a box whose top is at z = 30:
    // the outline is 20 below it on average.
    let block = solid(
        &format!(r#"{{"op":"block","frame":{{"o":[-20,-20,20],"z":[0,0,1],"x":[1,0,0]}},"size":[40,40,10],"name":"box"}}"#),
        &[],
    );
    let middle = (reach[0] + reach[3]) / 2.0;
    let to_top = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"until":"box.end","start":{"o":[0,0,10],"n":[1,0,1]}"#, &[&block]);
    let expected = 16.0 * (30.0 - (10.0 - middle));
    assert!((volume(&to_top) - expected).abs() < 1e-6, "{} {expected}", volume(&to_top));
    assert!((extent(&to_top)[5] - 30.0).abs() < 1e-9, "{:?}", extent(&to_top));
    // And up to the first face ahead of the plane, the box's underside.
    let to_first = extrude_with(&square(4.0), WORLD, r#""from":0,"to":0,"up_to":"first","start":{"o":[0,0,10],"n":[1,0,1]}"#, &[&block]);
    assert!((volume(&to_first) - 16.0 * (20.0 - (10.0 - middle))).abs() < 1e-6, "{}", volume(&to_first));

    // Refused: square to the sketch, with a taper, and a face that crosses it.
    let refused = |extra: &str, inputs: &[&DMSolid]| -> String {
        let text = format!(r#"{{"op":"extrude","segments":{},"frame":{WORLD},{extra},"name":"pad"}}"#, square(4.0));
        let breps: Vec<&Brep> = inputs.iter().map(|s| &s.brep).collect();
        run(&op(&text), &breps).err().expect("it is refused")
    };
    assert!(refused(r#""from":0,"to":5,"start":{"o":[0,0,10],"n":[1,0,0]}"#, &[]).contains("square to the sketch"));
    assert!(refused(r#""from":0,"to":5,"taper":[0,0.1],"start":{"o":[0,0,10],"n":[1,0,1]}"#, &[]).contains("straight sides"));
    let crossing = refused(r#""from":0,"to":0,"until":"box.end","start":{"o":[0,0,32],"n":[1,0,1]}"#, &[&block]);
    assert!(crossing.contains("crosses the plane it starts at"), "{crossing}");
}

fn rect(x0: f64, y0: f64, x1: f64, y1: f64) -> String {
    format!(
        r#"[{{"t":"line","a":[{x0},{y0}],"b":[{x1},{y0}],"n":"e0"}},{{"t":"line","a":[{x1},{y0}],"b":[{x1},{y1}],"n":"e1"}},
        {{"t":"line","a":[{x1},{y1}],"b":[{x0},{y1}],"n":"e2"}},{{"t":"line","a":[{x0},{y1}],"b":[{x0},{y0}],"n":"e3"}}]"#
    )
}

fn extrude_with(segments: &str, frame: &str, extra: &str, inputs: &[&DMSolid]) -> DMSolid {
    solid(&format!(r#"{{"op":"extrude","segments":{segments},"frame":{frame},{extra},"name":"pad"}}"#), inputs)
}

fn extent(s: &DMSolid) -> [f64; 6] {
    let i = info(s);
    let at = |k: &str, n: usize| i[k][n].as_f64().unwrap();
    [at("min", 0), at("min", 1), at("min", 2), at("max", 0), at("max", 1), at("max", 2)]
}

/// Tapered as FreeCAD tapers a pad, whose measures these are: the sides
/// lean out from the sketch plane, and a hole's with them, so that it
/// widens too; each side of the plane at its own angle.
#[test]
fn a_tapered_extrusion_leans_its_sides_out_from_the_sketch_plane() {
    let ten = 10f64.to_radians();
    let pad = extrude_with(&rect(0.0, 0.0, 10.0, 6.0), WORLD, &format!(r#""from":0,"to":4,"taper":[0,{ten}]"#), &[]);
    assert!((volume(&pad) - 287.7928).abs() < 1e-3, "{}", volume(&pad));
    assert!((extent(&pad)[0] + 0.7053).abs() < 1e-4 && (extent(&pad)[5] - 4.0).abs() < 1e-9, "{:?}", extent(&pad));
    let narrowed = extrude_with(&rect(0.0, 0.0, 10.0, 6.0), WORLD, &format!(r#""from":0,"to":4,"taper":[0,{}]"#, -ten), &[]);
    assert!((volume(&narrowed) - 197.5134).abs() < 1e-3, "{}", volume(&narrowed));

    let holed = format!(
        "{},{}",
        rect(0.0, 0.0, 10.0, 10.0).trim_end_matches(']'),
        rect(3.0, 3.0, 7.0, 7.0).replace("e0", "h0").replace("e1", "h1").replace("e2", "h2").replace("e3", "h3").trim_start_matches('[')
    );
    let ring = extrude_with(&holed, WORLD, &format!(r#""from":0,"to":4,"taper":[0,{ten}]"#), &[]);
    assert!((volume(&ring) - 369.8548).abs() < 1e-3, "{}", volume(&ring));
    let disc = r#"[{"t":"circle","c":[0,0],"r":5,"n":"e0"}]"#;
    let cone = extrude_with(disc, WORLD, &format!(r#""from":0,"to":4,"taper":[0,{ten}]"#), &[]);
    assert!((volume(&cone) - 360.5588).abs() < 1e-3, "{}", volume(&cone));

    // Both ways: symmetric, and two sides at their own lengths and angles.
    let both = extrude_with(&rect(0.0, 0.0, 10.0, 6.0), WORLD, &format!(r#""from":-2,"to":2,"taper":[{ten},{ten}]"#), &[]);
    assert!((volume(&both) - 263.2331).abs() < 1e-3, "{}", volume(&both));
    let two = extrude_with(
        &rect(0.0, 0.0, 10.0, 6.0), WORLD, &format!(r#""from":-2,"to":4,"taper":[{},{ten}]"#, 5f64.to_radians()), &[],
    );
    assert!((volume(&two) - 413.4737).abs() < 1e-3, "{}", volume(&two));
    assert!((extent(&two)[2] + 2.0).abs() < 1e-9, "{:?}", extent(&two));
}

/// Slanted: the outline stays in its plane and each plane parallel to it
/// keeps its height, so the volume is the area times the height.
#[test]
fn a_slanted_extrusion_keeps_its_height() {
    let pad = extrude_with(&rect(0.0, 0.0, 10.0, 6.0), WORLD, r#""from":0,"to":4,"slant":[1,0,1]"#, &[]);
    assert!((volume(&pad) - 240.0).abs() < 1e-6, "{}", volume(&pad));
    assert_eq!(extent(&pad).map(|x| (x * 1e6).round() / 1e6), [0.0, 0.0, 0.0, 14.0, 6.0, 4.0]);
    let disc = r#"[{"t":"circle","c":[0,0],"r":2,"n":"e0"}]"#;
    let rod = extrude_with(disc, WORLD, r#""from":-1,"to":3,"slant":[0,1,2]"#, &[]);
    assert!((volume(&rod) - std::f64::consts::PI * 16.0).abs() < 1e-3, "{}", volume(&rod));
    assert!(info(&rod)["faces"].as_u64().unwrap() >= 3);
}

/// Up to the first or the last face the line through the middle of the
/// outline crosses, as FreeCAD's pad goes up to first and to last: a block
/// below and a lid above, the sketch between them.
#[test]
fn extrude_up_to_the_first_or_last_face_ahead() {
    let block = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[20,10,4],"name":"box"}}"#), &[]);
    let lid = solid(
        r#"{"op":"block","frame":{"o":[0,0,10],"z":[0,0,1],"x":[1,0,0]},"size":[20,10,2],"name":"lid"}"#,
        &[],
    );
    let both = solid(r#"{"op":"union"}"#, &[&block, &lid]);
    let between = r#"{"o":[0,0,6],"z":[0,0,1],"x":[1,0,0]}"#;
    let first = extrude_with(&rect(2.0, 2.0, 8.0, 8.0), between, r#""from":0,"to":0,"up_to":"first""#, &[&both]);
    assert!((volume(&first) - 144.0).abs() < 1e-6, "{}", volume(&first));
    let last = extrude_with(&rect(2.0, 2.0, 8.0, 8.0), between, r#""from":0,"to":0,"up_to":"last""#, &[&both]);
    assert!((volume(&last) - 216.0).abs() < 1e-6, "{}", volume(&last));
    // Back down, the first face is the block's top.
    let down = extrude_with(
        &rect(2.0, 2.0, 8.0, 8.0), between, r#""from":0,"to":0,"up_to":"first","reversed":true"#, &[&both],
    );
    assert!((volume(&down) - 72.0).abs() < 1e-6, "{}", volume(&down));
    // Offset beneath the face: into the lid, past the face it meets.
    let into = extrude_with(&rect(2.0, 2.0, 8.0, 8.0), between, r#""from":0,"to":0,"up_to":"first","offset":1"#, &[&both]);
    assert!((volume(&into) - 180.0).abs() < 1e-6, "{}", volume(&into));
    // And short of a named face the sketch comes at from inside its solid's side.
    let short = extrude_with(&rect(2.0, 2.0, 8.0, 8.0), between, r#""from":0,"to":0,"until":"lid.end","offset":1"#, &[&both]);
    assert!((volume(&short) - 180.0).abs() < 1e-6, "{}", volume(&short));
    // Nothing ahead to go up to.
    let breps = [&both.brep];
    let lone = op(&format!(
        r#"{{"op":"extrude","segments":{},"frame":{{"o":[0,0,20],"z":[0,0,1],"x":[1,0,0]}},"from":0,"to":0,"up_to":"first","name":"pad"}}"#,
        rect(2.0, 2.0, 8.0, 8.0)
    ));
    assert!(run(&lone, &breps).is_err());
}

/// A plate 20 square and 1 thick about the Z axis, with walls 3 high on it
/// running out from the axis at each of `angles` degrees: FreeCAD's measures
/// of revolutions up to them are what these are held to.
fn walled(angles: &[f64], thick: f64) -> DMSolid {
    let mut solid_ = solid(
        &format!(r#"{{"op":"block","frame":{{"o":[-10,-10,0],"z":[0,0,1],"x":[1,0,0]}},"size":[20,20,{thick}],"name":"plate"}}"#),
        &[],
    );
    for a in angles {
        let (c, s) = (a.to_radians().cos(), a.to_radians().sin());
        let wall = extrude_with(&rect(2.0, 0.0, 12.0, 2.0), &format!(r#"{{"o":[0,0,1],"z":[0,0,1],"x":[{c},{s},0]}}"#), r#""from":0,"to":3"#, &[]);
        solid_ = solid(r#"{"op":"union"}"#, &[&solid_, &wall]);
    }
    solid_
}

/// A square 3 on a side, 5 to 8 out from the Z axis and from 1 to 4 up,
/// turned about the axis as `extra` says.
fn turned(extra: &str, inputs: &[&DMSolid]) -> Result<DMSolid, String> {
    let breps: Vec<&Brep> = inputs.iter().map(|s| &s.brep).collect();
    run(
        &op(&format!(
            r#"{{"op":"revolve","segments":{},"frame":{{"o":[0,0,1],"z":[0,-1,0],"x":[1,0,0]}},"origin":[0,0,1],"dir":[0,0,1],{extra},"name":"turn"}}"#,
            rect(5.0, 0.0, 8.0, 3.0)
        )),
        &breps,
    )
}

/// Up to the first or last of the solid it meets as it turns, as FreeCAD's
/// revolution goes: 117π is a whole turn.
#[test]
fn a_revolution_turns_up_to_the_solid_it_meets() {
    let turn = 117.0 * std::f64::consts::PI;
    let one = walled(&[60.0], 1.0);
    let first = turned(r#""up_to":"first""#, &[&one]).unwrap();
    assert!((volume(&first) - turn / 6.0).abs() < 1e-6, "{}", volume(&first));
    // The other way round, up to the wall's far side.
    let back = run(
        &op(&format!(
            r#"{{"op":"revolve","segments":{},"frame":{{"o":[0,0,1],"z":[0,-1,0],"x":[1,0,0]}},"origin":[0,0,1],"dir":[0,0,-1],"up_to":"first","name":"turn"}}"#,
            rect(5.0, 0.0, 8.0, 3.0)
        )),
        &[&one.brep],
    )
    .unwrap();
    assert!((volume(&back) - 287.9897).abs() < 1e-3, "{}", volume(&back));
    // Past the wall at 60 to the one at 120: joined to them, FreeCAD's adds
    // 104.2065.
    let two = walled(&[60.0, 120.0], 1.0);
    let last = turned(r#""up_to":"last""#, &[&two]).unwrap();
    let joined = solid(r#"{"op":"union"}"#, &[&two, &last]);
    assert!((volume(&joined) - volume(&two) - 104.2065).abs() < 1e-3, "{}", volume(&joined) - volume(&two));
    // Up to a face through the axis, by name: the near side of the wall.
    let wall = extrude_with(
        &rect(2.0, 0.0, 12.0, 2.0),
        &format!(r#"{{"o":[0,0,1],"z":[0,0,1],"x":[{},{},0]}}"#, 0.5, 3f64.sqrt() / 2.0),
        r#""from":0,"to":3"#,
        &[],
    );
    let named = turned(r#""until":"pad.e0""#, &[&wall]).unwrap();
    assert!((volume(&named) - turn / 6.0).abs() < 1e-6, "{}", volume(&named));
    let far = turned(r#""until":"pad.e2""#, &[&wall]).err().expect("refused");
    assert!(far.contains("does not hold the axis"), "{far}");
    // A groove from inside the material, up to where it first comes out:
    // the slot at 60.
    let thick = walled(&[], 5.0);
    let slot = extrude_with(
        &rect(2.0, 0.0, 12.0, 2.0),
        &format!(r#"{{"o":[0,0,0],"z":[0,0,1],"x":[{},{},0]}}"#, 0.5, 3f64.sqrt() / 2.0),
        r#""from":0,"to":5"#,
        &[],
    );
    let slotted = solid(r#"{"op":"difference"}"#, &[&thick, &slot]);
    let groove = turned(r#""up_to":"first","out_of":true"#, &[&slotted]).unwrap();
    assert!((volume(&groove) - turn / 6.0).abs() < 1e-6, "{}", volume(&groove));
    // Nothing in the way: no face to go up to.
    let bare = walled(&[], 1.0);
    let round = turned(r#""up_to":"last""#, &[&bare]).err().expect("refused");
    assert!(round.contains("all the way round"), "{round}");
    assert!(turned(r#""up_to":"first""#, &[&bare]).is_err());
}

/// Holes drilled 5 deep with a diameter of 4 into the top of a block 20
/// square and 10 high, their sections as FreeCAD's Hole makes them, which
/// measures what each takes away.
#[test]
fn a_hole_is_its_section_turned_about_each_center() {
    let block = solid(r#"{"op":"block","frame":{"o":[-10,-10,0],"z":[0,0,1],"x":[1,0,0]},"size":[20,20,10],"name":"box"}"#, &[]);
    let tip = 5.0 + 2.0 / 59f64.to_radians().tan();
    let taken = |section: &str, centers: &str| {
        let holes = solid(
            &format!(r#"{{"op":"holes","frame":{{"o":[0,0,10],"z":[0,0,1],"x":[1,0,0]}},"centers":{centers},"section":{section},"name":"hole"}}"#),
            &[],
        );
        4000.0 - volume(&solid(r#"{"op":"difference"}"#, &[&block, &holes]))
    };
    let pointed = format!("[[0,0],[2,0],[2,5],[0,{tip}]]");
    assert!((taken(&pointed, "[[0,0]]") - 67.8656).abs() < 1e-3, "{}", taken(&pointed, "[[0,0]]"));
    assert!((taken(&pointed, "[[0,0],[5,5]]") - 2.0 * 67.8656).abs() < 1e-3);
    assert!((taken("[[0,0],[2,0],[2,5],[0,5]]", "[[0,0]]") - 62.8319).abs() < 1e-3);
    let counterbore = format!("[[0,0],[3.5,0],[3.5,2],[2,2],[2,5],[0,{tip}]]");
    assert!((taken(&counterbore, "[[0,0]]") - 119.7019).abs() < 1e-3, "{}", taken(&counterbore, "[[0,0]]"));
    let countersink = format!("[[0,0],[3.5,0],[2,1.5],[2,5],[0,{tip}]]");
    assert!((taken(&countersink, "[[0,0]]") - 85.5371).abs() < 1e-3, "{}", taken(&countersink, "[[0,0]]"));
    let counterdrill = format!("[[0,0],[3.5,0],[3.5,2],[2,3.5],[2,5],[0,{tip}]]");
    assert!((taken(&counterdrill, "[[0,0]]") - 137.3733).abs() < 1e-3, "{}", taken(&counterdrill, "[[0,0]]"));
    let narrow = 2.0 - 5.0 * 10f64.to_radians().tan();
    let tapered = format!("[[0,0],[2,0],[{narrow},5],[0,{tip}]]");
    assert!((taken(&tapered, "[[0,0]]") - 40.7783).abs() < 1e-3, "{}", taken(&tapered, "[[0,0]]"));
}

/// A chamfer of two distances sets the first back on each edge's face `a`; one of a distance and
/// an angle leaves face `a` at that angle, along one edge or along several whose flat faces meet
/// at one angle.
#[test]
fn a_chamfer_takes_two_distances_or_a_distance_and_an_angle() {
    let block = block();
    let chamfer = |edges: &str, rest: &str| {
        solid(&format!(r#"{{"op":"chamfer","edges":{edges},"distance":1,{rest}"name":"c"}}"#), &[&block])
    };
    let side = r#"[{"a":"box.u_max","b":"box.end","exact":true}]"#;
    let two = chamfer(side, r#""second":2,"#);
    assert!((4000.0 - volume(&two) - 20.0).abs() < 1e-6, "{}", volume(&two));
    // One back down the side, two in across the top.
    let bevel = face_plane(&two, "c.bevel_0").unwrap();
    let n = [bevel["normal"][0].as_f64().unwrap(), bevel["normal"][2].as_f64().unwrap()];
    assert!((n[0] - 1.0 / 5f64.sqrt()).abs() < 1e-9 && (n[1] - 2.0 / 5f64.sqrt()).abs() < 1e-9, "{bevel}");

    let angled = chamfer(side, &format!(r#""angle":{},"#, 60f64.to_radians()));
    let reach = 60f64.to_radians().tan();
    assert!((4000.0 - volume(&angled) - 10.0 * reach).abs() < 1e-6, "{}", volume(&angled));
    let round = r#"[{"a":"box.u_max","b":"box.end","exact":true},{"a":"box.u_min","b":"box.end","exact":true},
        {"a":"box.v_max","b":"box.end","exact":true},{"a":"box.v_min","b":"box.end","exact":true}]"#;
    let all = chamfer(round, &format!(r#""angle":{},"#, 60f64.to_radians()));
    let top = 20.0 - 2.0 * reach;
    let kept = (400.0 + top * top + 20.0 * top) / 3.0;
    assert!((4000.0 - volume(&all) - (400.0 - kept)).abs() < 1e-6, "{}", volume(&all));

    let both = op(&format!(r#"{{"op":"chamfer","edges":{side},"distance":1,"second":2,"angle":1,"name":"c"}}"#));
    assert!(run(&both, &[&block.brep]).err().expect("refused").contains("not both"));
}

#[test]
fn a_flat_face_gives_its_plane_by_name() {
    let block = block();
    let top = face_plane(&block, "box.end").unwrap();
    assert_eq!(top["normal"], json!([0.0, 0.0, 1.0]));
    assert!(near(&top["origin"][2], 10.0), "{top}");
    // Out of the solid, whichever way the face's own plane is written.
    let bottom = face_plane(&block, "box.start").unwrap();
    assert_eq!(bottom["normal"][2], -1.0);
    assert!(near(&bottom["origin"][2], 0.0), "{bottom}");

    assert!(face_plane(&block, "box.lid").unwrap_err().contains("no face named"));
    // The floor of a shell's hollow carries the bottom's name too: the
    // bottom is still the one outside.
    let open = solid(r#"{"op":"shell","faces":["box.end"],"thickness":2,"name":"shell"}"#, &[&block]);
    let under = face_plane(&open, "box.start").unwrap();
    assert!(near(&under["origin"][2], 0.0), "{under}");
    assert_eq!(flat_faces(&block).as_array().unwrap().len(), 6);
    let round = solid(r#"{"op":"cylinder","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":5,"height":10,"name":"rod"}"#, &[]);
    assert!(face_plane(&round, "rod.side").unwrap_err().contains("not flat"));
}

#[test]
fn sweep_follows_lines_arcs_and_splines() {
    use std::f64::consts::PI;
    // A 2 by 2 square on the XY plane about the origin, carried up the Z
    // axis by a path drawn on the XZ plane (x along X, y along Z).
    let profile = r#"[{"t":"line","a":[-1,-1],"b":[1,-1],"n":"e0"},{"t":"line","a":[1,-1],"b":[1,1],"n":"e1"},
        {"t":"line","a":[1,1],"b":[-1,1],"n":"e2"},{"t":"line","a":[-1,1],"b":[-1,-1],"n":"e3"}]"#;
    let xz = r#"{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]}"#;
    let sweep = |path: &str| {
        solid(
            &format!(
                r#"{{"op":"sweep","segments":{profile},"frame":{WORLD},"path":{path},"path_frame":{xz},"name":"sweep"}}"#
            ),
            &[],
        )
    };

    // Up 10, round a quarter turn of radius 5, and on 10: drawn out of order
    // and with the first line backwards.
    let bent = sweep(
        r#"[{"t":"line","a":[5,15],"b":[15,15],"n":"e2"},{"t":"line","a":[0,10],"b":[0,0],"n":"e0"},
        {"t":"arc","c":[5,10],"r":5,"start":3.141592653589793,"sweep":-1.5707963267948966,"n":"e1"}]"#,
    );
    let expected = 4.0 * (10.0 + 5.0 * PI / 2.0 + 10.0);
    assert!((volume(&bent) - expected).abs() < 1e-6, "{} {expected}", volume(&bent));

    // A sharp corner is mitered: the center line's length times the section.
    let cornered = sweep(
        r#"[{"t":"line","a":[0,0],"b":[0,10],"n":"e0"},{"t":"line","a":[0,10],"b":[10,10],"n":"e1"}]"#,
    );
    assert!((volume(&cornered) - 80.0).abs() < 1e-6, "{}", volume(&cornered));

    // A spline, with the profile on the plane square to where it starts,
    // and a line running on from where it ends: about the path's length
    // times the section.
    let points = [[0.0, 0.0], [1.0, 5.0], [4.0, 10.0], [9.0, 13.0], [15.0, 14.0]];
    let curve = sketch::spline(&points, false).expect("a spline");
    let (t0, t1) = curve.domain();
    let (leaves, arrives) = (curve.eval_ders(t0, 1)[1], curve.eval_ders(t1, 1)[1]);
    let on = arrives.unit().expect("the spline is moving where it ends") * 5.0;
    let curved = solid(
        &format!(
            r#"{{"op":"sweep","segments":{profile},"frame":{{"o":[0,0,0],"z":[{},0,{}],"x":[0,1,0]}},
            "path":[{{"t":"line","a":[15,14],"b":[{},{}],"n":"e1"}},{{"t":"spline","p":{points:?},"n":"e0"}}],
            "path_frame":{xz},"name":"sweep"}}"#,
            leaves.x,
            leaves.y,
            15.0 + on.x,
            14.0 + on.y
        ),
        &[],
    );
    let length: f64 = (1..=1000)
        .map(|i| {
            let at = |k: usize| curve.eval(t0 + (t1 - t0) * k as f64 / 1000.0);
            at(i).dist(at(i - 1))
        })
        .sum();
    let expected = 4.0 * (length + 5.0);
    assert!((volume(&curved) - expected).abs() < 0.02 * expected, "{} {expected}", volume(&curved));

    let error = run(
        &op(&format!(
            r#"{{"op":"sweep","segments":{profile},"frame":{WORLD},"path":[{{"t":"line","a":[0,3],"b":[0,10],"n":"e0"}}],"path_frame":{xz},"name":"sweep"}}"#
        )),
        &[],
    )
    .err()
    .expect("a path off the profile's plane is refused");
    assert!(error.contains("does not start on the profile's plane"), "{error}");
}

#[test]
fn sweep_starts_at_the_profile_and_squares_it_up_by_a_degree() {
    use std::f64::consts::PI;
    let xz = r#"{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]}"#;
    let circle = r#"[{"t":"circle","c":[0,0],"r":0.5,"n":"e0"}]"#;
    let sweep = |frame: &str, path: &str| {
        run(
            &op(&format!(
                r#"{{"op":"sweep","segments":{circle},"frame":{frame},"path":{path},"path_frame":{xz},"name":"sweep"}}"#
            )),
            &[],
        )
    };
    // An arch, both ends on the profile's plane, drawn from the far end,
    // which leaves the plane at 45°: it is swept from the near end, where
    // the profile is, straight up from it.
    let arch = r#"[{"t":"line","a":[10,0],"b":[5,5],"n":"e0"},{"t":"line","a":[5,5],"b":[0,5],"n":"e1"},
        {"t":"line","a":[0,5],"b":[0,0],"n":"e2"}]"#;
    let made = sweep(WORLD, arch).expect("the arch is swept from the end at the profile");
    let expected = PI * 0.25 * (5.0 + 5.0 + 50f64.sqrt());
    assert!((volume(&made) - expected).abs() < 1e-6, "{} {expected}", volume(&made));

    // A profile half a degree from square to its path is squared up; two
    // degrees is refused.
    let up = r#"[{"t":"line","a":[0,0],"b":[0,10],"n":"e0"}]"#;
    let tilted = |degrees: f64| {
        let a = degrees * PI / 180.0;
        format!(r#"{{"o":[0,0,0],"z":[{},0,{}],"x":[{},0,{}]}}"#, a.sin(), a.cos(), a.cos(), -a.sin())
    };
    let made = sweep(&tilted(0.5), up).expect("half a degree off square is near enough");
    assert!((volume(&made) - PI * 0.25 * 10.0).abs() < 1e-6, "{}", volume(&made));
    let error = sweep(&tilted(2.0), up).err().expect("two degrees off square is refused");
    assert!(error.contains("square to it"), "{error}");
}

#[test]
fn sweep_round_a_circle_is_a_ring() {
    // A circle of radius 1 on the XZ plane at x = 10, carried round a circle
    // of radius 10 on the XY plane: a torus.
    let ring = solid(
        r#"{"op":"sweep","segments":[{"t":"circle","c":[10,0],"r":1,"n":"e0"}],
        "frame":{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]},
        "path":[{"t":"circle","c":[0,0],"r":10,"n":"e0"}],"path_frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"name":"ring"}"#,
        &[],
    );
    let expected = 2.0 * std::f64::consts::PI.powi(2) * 10.0;
    assert!((volume(&ring) - expected).abs() < 1e-6, "{} {expected}", volume(&ring));
}

#[test]
fn loft_runs_through_its_sections() {
    let section = |side: f64, z: f64| {
        format!(r#"{{"segments":{},"frame":{{"o":[0,0,{z}],"z":[0,0,1],"x":[1,0,0]}}}}"#, square(side))
    };
    let ruled = solid(
        &format!(r#"{{"op":"loft","sections":[{},{}],"ruled":true,"name":"loft"}}"#, section(10.0, 0.0), section(4.0, 12.0)),
        &[],
    );
    let expected = 12.0 / 3.0 * (100.0 + 16.0 + 40.0);
    assert!((volume(&ruled) - expected).abs() < 1e-6, "{} {expected}", volume(&ruled));

    let smooth = solid(
        &format!(
            r#"{{"op":"loft","sections":[{},{},{}],"name":"loft"}}"#,
            section(10.0, 0.0),
            section(4.0, 12.0),
            section(10.0, 24.0)
        ),
        &[],
    );
    // Smooth through three sections, a side runs along a parabola: 4 at the
    // waist and 6 more at each end, whose square integrates to this.
    assert!((volume(&smooth) - 940.8).abs() < 1e-6, "{}", volume(&smooth));
}

#[test]
fn a_number_field_works_out_what_is_typed() {
    let near = |text: &str, unit: &str, want: f64| {
        let got = crate::calculate(text, unit).unwrap_or_else(|why| panic!("{text}: {why}"));
        assert!((got - want).abs() < 1e-9, "{text} came to {got}, not {want}");
    };
    near("1+2", "mm", 3.0);
    near("-4.5", "mm", -4.5);
    near("sqrt(2)*10", "", 14.142135623731);
    near("25.4/2", "mm", 12.7);
    near("2 in", "mm", 50.8);
    near("2 in + 1 mm", "mm", 51.8);
    near("1 cm", "mm", 10.0);
    near("1 mm", "mm", 1.0);
    near("(pi/2) rad", "deg", 90.0);
    near("90", "deg", 90.0);
    near("1e-7", "mm", 1e-7);
    near("12345678.5", "mm", 12345678.5);
    // Units with a slash, and a unit Calcium writes in another order.
    near("7.85 g/cm^3", "kg/m^3", 7850.0);
    near("2 kW/(m*K)", "W/(m*K)", 2000.0);
    near("1e-4 m^2*K/W", "m^2*K/W", 1e-4);
    near("3e-6 m^2*K/W", "m^2*K/W", 3e-6);
    // A temperature on the unit's own scale.
    near("300 K", "degC", 26.85);
    near("70 degF", "degC", 190.0 / 9.0);
    // To the last place a double has.
    assert_eq!(crate::calculate("0.5 rad", "deg").unwrap(), 0.5 * 180.0 / std::f64::consts::PI);
    assert_eq!(crate::calculate("0.4375 in", "mm").unwrap(), 11.1125);
    assert!(crate::calculate("1 kN", "MPa").is_err());
    assert!(crate::calculate("1 kg", "W/(m*K)").is_err());
    assert!(crate::calculate("3 *", "mm").is_err());
    assert!(crate::calculate("foo + 1", "mm").is_err());
    assert!(crate::calculate("2 kg", "mm").is_err());
    assert!(crate::calculate("2 in", "").is_err());
    assert!(crate::calculate("  ", "mm").is_err());
}

/// What `dm_values` says of `ask`.
fn values(ask: serde_json::Value) -> serde_json::Value {
    let told = crate::values::values_json(&ask.to_string()).expect("the values are read");
    serde_json::from_str(&told).expect("the reply is JSON")
}

fn values_error(ask: serde_json::Value) -> String {
    crate::values::values_json(&ask.to_string()).expect_err("the values are refused")
}

/// `in^3` is a line Calcium cannot read, and it says why, where the line
/// is in the values and where a field asks for it: written `inch^3`, it is
/// read.
#[test]
fn a_power_of_inches_is_explained() {
    let text = "screw = 2 inch^3\nsmall = screw in in^3\nsmaller = screw in inch^3\nscrew in in^3 =>\n";
    let told = values(json!({
        "scopes": [{ "text": text }],
        "formulas": [{ "scope": 0, "text": "screw in in^3", "unit": "" }],
    }));
    let explained = "Calcium cannot read in^3, a power of inches: write inch^3.";
    let scope = &told["scopes"][0];
    let names: Vec<&str> = scope["names"].as_array().unwrap().iter().map(|n| n["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["screw", "smaller"], "{scope}");
    let said: Vec<(u64, &str)> = scope["problems"]
        .as_array()
        .unwrap()
        .iter()
        .chain(scope["answers"].as_array().unwrap().iter().filter(|a| a["error"] == true))
        .map(|p| (p["line"].as_u64().unwrap(), p["message"].as_str().or(p["text"].as_str()).unwrap()))
        .collect();
    assert!(said.contains(&(1, explained)), "{scope}");
    assert!(said.iter().all(|(_, message)| *message == explained), "{scope}");
    assert_eq!(told["formulas"][0]["error"], explained);
    assert_eq!(crate::calculate("2 in^2", "mm^2").unwrap_err(), "Calcium cannot read in^2, a power of inches: write inch^2.");
    assert!((crate::calculate("2 inch^2", "mm^2").unwrap() - 2.0 * 645.16).abs() < 1e-9);
}

/// A sentence with a hyphen in it is prose, though Calcium by itself takes
/// the hyphen for a minus: nothing is said of it, the values under it are
/// still defined, and it is written back as it was.
#[test]
fn a_hyphen_in_a_sentence_is_not_a_minus() {
    let sentences = [
        "A broad-area diode at the origin shines along Z, its fast axis along Y",
        "A broad-area diode",
        "Glass and/or plastic, as it comes",
        "The lens (N-BK7, a 3-way cut) is at the stop, along X",
        "What `gap => 3` says of the broad-area one, again",
        "`wall` is the broad-area one, too",
    ];
    for sentence in sentences {
        let text = format!("# Laser\n\n{sentence}\n    wall = 3 mm\n    2 wall =>\n\n{sentence}\n");
        let told = values(json!({ "scopes": [{ "text": text }], "colors": true, "rewrite": true }));
        let scope = &told["scopes"][0];
        assert_eq!(scope["problems"], json!([]), "{sentence}");
        assert_eq!(scope["names"][0]["name"], "wall", "{sentence}: {scope}");
        assert_eq!(scope["names"][0]["line"], 3, "{sentence}");
        assert_eq!(scope["answers"][0]["text"], "6 mm", "{sentence}");
        let kinds: Vec<&str> = scope["lines"].as_array().unwrap().iter().map(|l| l["kind"].as_str().unwrap()).collect();
        assert_eq!(kinds, ["heading", "prose", "prose", "code", "code", "prose", "prose"], "{sentence}");
        assert_eq!(scope["tokens"][2], json!([]), "{sentence}");
        let answered = text.replace("2 wall =>", "2 wall => 6 mm");
        assert_eq!(scope["rewritten"], answered.as_str());
        assert_eq!(values(json!({ "strip": answered }))["text"], text.as_str());
    }

    // A word of the sentence is not the value of that name.
    let text = "A broad-area diode\n    area = 3 mm^2\n    twice = 2 area\n";
    let told = values(json!({ "rename": { "from": "area", "to": "face", "texts": [text], "formulas": ["area / 2"] } }));
    assert_eq!(told["texts"][0], "A broad-area diode\n    face = 3 mm^2\n    twice = 2 face\n");
    assert_eq!(told["formulas"][0], "face / 2");

    // What is a calculation still is one, and what cannot be read is said.
    for line in ["wall - gap", "wall-gap =>", "sqrt(4)", "2-1", "@fr-FR", "a-b = 3"] {
        let told = values(json!({ "scopes": [{ "text": line }], "colors": true }));
        assert_eq!(told["scopes"][0]["lines"][0]["kind"], "code", "{line}");
    }
    let told = values(json!({ "scopes": [{ "text": "wall = 3 mm, broad-area\n" }] }));
    assert_eq!(told["scopes"][0]["problems"][0]["line"], 0, "{told}");
}

#[test]
fn a_field_is_told_what_its_values_may_be_out_by() {
    let text = "wall = 5 ± 0.1 mm\nbore = 6 ±[+0.012, -0.0] mm\nturn = 30 ± 0.5 deg\ngap = 2 mm\n";
    let told = values(json!({
        "scopes": [{ "text": text }],
        "formulas": [
            { "scope": 0, "text": "2 wall + gap", "unit": "mm" },
            { "scope": 0, "text": "bore", "unit": "mm" },
            { "scope": 0, "text": "20 mm - bore", "unit": "mm" },
            { "scope": 0, "text": "turn", "unit": "deg" },
            { "scope": 0, "text": "gap", "unit": "mm" },
        ],
    }));
    let near = |index: usize, want: f64, out: Option<[f64; 2]>| {
        let said = &told["formulas"][index];
        let got = said["value"].as_f64().unwrap_or_else(|| panic!("{said}"));
        assert!((got - want).abs() < 1e-9, "formula {index} came to {got}, not {want}");
        match out {
            None => assert!(said.get("tolerance").is_none(), "formula {index} has {}", said["tolerance"]),
            Some(sides) => {
                for (side, want) in sides.iter().enumerate() {
                    let got = said["tolerance"][side].as_f64().unwrap_or_else(|| panic!("{said}"));
                    assert!((got - want).abs() < 1e-9, "formula {index} may be out by {got}, not {want}");
                }
            }
        }
    };
    near(0, 12.0, Some([0.2, 0.2]));
    near(1, 6.0, Some([0.012, 0.0]));
    // What the bore is over by, a size that falls with it is under by.
    near(2, 14.0, Some([0.0, 0.012]));
    near(3, 30.0, Some([0.5, 0.5]));
    near(4, 2.0, None);
    // A value that says what it may be out by is still a number a drag can write to.
    let names = told["scopes"][0]["names"].as_array().unwrap();
    assert_eq!(names[0]["plain"], json!(true));
    assert_eq!(names[0]["value"], json!("(5 ± 0.1) mm"));
    assert_eq!(names[1]["value"], json!("(6 ±[+0.012, -0]) mm"));
}

#[test]
fn a_field_follows_the_values_it_names() {
    let text = "# Fit\n\nThe peg slides in the plate.\n\n    peg diameter = 5 mm\n    clearance = 0.1 mm\n    hole diameter = peg diameter + 2 clearance => \n";
    let told = values(json!({
        "scopes": [{ "text": text }],
        "formulas": [
            { "scope": 0, "text": "hole diameter", "unit": "mm" },
            { "scope": 0, "text": "peg diameter / 2", "unit": "mm" },
            { "scope": 0, "text": "2 in + clearance", "unit": "mm" },
            { "scope": 0, "text": "hole diameter / peg diameter", "unit": "" },
            { "scope": 0, "text": "25.4/2", "unit": "mm" },
        ],
    }));
    let near = |index: usize, want: f64| {
        let got = told["formulas"][index]["value"].as_f64().unwrap_or_else(|| panic!("{}", told["formulas"][index]));
        assert!((got - want).abs() < 1e-9, "formula {index} came to {got}, not {want}");
    };
    near(0, 5.2);
    near(1, 2.5);
    near(2, 50.9);
    near(3, 1.04);
    near(4, 12.7);
    assert_eq!(told["formulas"][0]["uses"], json!(["hole diameter"]));
    let names = told["scopes"][0]["names"].as_array().unwrap();
    assert_eq!(names.len(), 3);
    assert_eq!(names[2]["name"], "hole diameter");
    assert_eq!(names[2]["line"], 6);
    assert_eq!(names[2]["value"], "5.2 mm");
    assert_eq!(names[2]["uses"], json!(["peg diameter", "clearance"]));
    assert_eq!(names[2]["plain"], false);
    assert_eq!(names[0]["plain"], true);
    assert_eq!(told["scopes"][0]["answers"][0]["text"], "5.2 mm");
}

#[test]
fn an_answer_says_where_it_is_written() {
    // Where an editor writes it, and takes it out again: past the arrow,
    // over whatever answer was there, in UTF-16.
    let told = values(json!({ "scopes": [{ "text": "a = 2\nb = 3\na + b => 99\nx = a + b =>\n\"⌀\" ; a =>" }] }));
    let answers = &told["scopes"][0]["answers"];
    assert_eq!(answers[0], json!({ "line": 2, "text": "5", "error": false, "start": 8, "end": 11 }));
    assert_eq!(answers[1], json!({ "line": 3, "text": "5", "error": false, "start": 12, "end": 12 }));
    // `⌀` is one unit of UTF-16 and three bytes: 10, not 12.
    assert_eq!(answers[2]["start"], 10);
    // Colors only when asked for.
    assert!(told["scopes"][0].get("tokens").is_none());
}

#[test]
fn a_conversion_asked_for_is_not_a_name_with_in_in_it() {
    let told = values(json!({ "scopes": [{ "text": "hole = 5 mm\nhole in inch =>\nplug in depth = 4 mm\nwide = hole in inch =>\n" }] }));
    let problems = told["scopes"][0]["problems"].as_array().unwrap();
    assert_eq!(problems.len(), 1, "{problems:?}");
    assert_eq!(problems[0]["line"], 2);
    assert_eq!(told["scopes"][0]["answers"][0]["text"], "0.1969 inch");
}

#[test]
fn the_colors_of_the_lines_come_when_asked() {
    let told = values(json!({ "colors": true, "scopes": [{ "text": "# Fit\nwall = 2 mm # thin\nwall * 2 => 4 mm\n" }] }));
    let scope = &told["scopes"][0];
    assert_eq!(scope["lines"], json!([{ "kind": "heading" }, { "kind": "code", "comment": 12 }, { "kind": "code" }]));
    assert_eq!(scope["tokens"][0], json!([]));
    assert_eq!(scope["tokens"][1][0], json!([0, 4, "def"]));
    assert_eq!(scope["tokens"][1][2], json!([7, 1, "num"]));
    // Up to the arrow, and not the answer after it.
    assert_eq!(scope["tokens"][2].as_array().unwrap().last().unwrap(), &json!([9, 2, "op"]));
}

#[test]
fn a_parts_values_override_the_documents() {
    let told = values(json!({
        "scopes": [
            { "text": "peg diameter = 5 mm\nclearance = 0.1 mm\nhole diameter = peg diameter + 2 clearance\n" },
            { "text": "peg diameter = 8 mm\n", "parent": 0 },
        ],
        "formulas": [
            { "scope": 0, "text": "hole diameter", "unit": "mm" },
            { "scope": 1, "text": "hole diameter", "unit": "mm" },
        ],
    }));
    assert_eq!(told["formulas"][0]["value"], 5.2);
    assert_eq!(told["formulas"][1]["value"], 8.2);
    assert_eq!(told["scopes"][1]["names"][0]["shadows"], "outer");
    // What the part sees of the document's: the clearance as it is, and
    // the hole as it comes out with the part's peg.
    assert_eq!(
        told["scopes"][1]["inherited"],
        json!([{ "name": "clearance", "value": "0.1 mm" }, { "name": "hole diameter", "value": "8.2 mm" }])
    );
    assert_eq!(told["scopes"][0]["inherited"], json!([]));
}

#[test]
fn what_calcium_lets_pass_is_caught() {
    let text = "peg diameter = 5 mm\na = b + 1 mm\nb = a + 1 mm\nwide = peg diamter * 2\nm = 3\nplug in depth = 4 mm\nturn = 30 deg\n";
    let told = values(json!({
        "scopes": [{ "text": text }],
        "formulas": [
            { "scope": 0, "text": "peg diamter", "unit": "mm" },
            { "scope": 0, "text": "a", "unit": "mm" },
            { "scope": 0, "text": "turn", "unit": "mm" },
            { "scope": 0, "text": "turn", "unit": "deg" },
            { "scope": 0, "text": "peg diameter +", "unit": "mm" },
            { "scope": 0, "text": "peg diameter = 6 mm", "unit": "mm" },
            { "scope": 0, "text": "round(peg diameter / 3 mm) + sqrt(4)", "unit": "" },
            { "scope": 0, "text": "1/0", "unit": "" },
            { "scope": 0, "text": "peg diameter", "unit": "" },
        ],
    }));
    let why = |index: usize| told["formulas"][index]["error"].as_str().unwrap_or("").to_string();
    assert_eq!(why(0), "There is no value named peg diamter.");
    assert!(why(1).ends_with("is worked out from itself."), "{}", why(1));
    assert!(why(2).starts_with("cannot convert"), "{}", why(2));
    assert_eq!(told["formulas"][3]["value"], 30.0);
    assert!(!why(4).is_empty());
    assert!(why(5).starts_with("that would define peg diameter"), "{}", why(5));
    assert_eq!(told["formulas"][6]["value"], 4.0, "{}", told["formulas"][6]);
    assert!(!why(7).is_empty());
    assert!(!why(8).is_empty());

    let names = told["scopes"][0]["names"].as_array().unwrap();
    let named = |name: &str| names.iter().find(|n| n["name"] == name).unwrap_or_else(|| panic!("no {name}"));
    assert!(named("a")["error"].as_str().unwrap().ends_with("is worked out from itself."));
    assert_eq!(named("wide")["error"], "There is no value named peg diamter.");
    assert_eq!(named("m")["shadows"], "unit");
    assert!(named("peg diameter")["error"].is_null());
    let problems = told["scopes"][0]["problems"].as_array().unwrap();
    assert!(problems.iter().any(|p| p["line"] == 5), "{problems:?}");
}

/// Shapes OpenCascade wrote come back the solids it measured: the same volume, the same number
/// of faces, in the same place.
#[test]
fn stored_shapes_read_as_what_opencascade_made() {
    let read = |text: &str| {
        let step = crate::brep::to_step(text, "sample", true).expect("it translates");
        run(&Op::Step { text: step, name: "sample".into(), piece: None }, &[]).expect("it reads")
    };
    macro_rules! sample {
        ($name:literal) => {
            ($name, include_str!(concat!("../fixtures/brep/", $name, ".brp")))
        };
    }
    // Each with the volume OpenCascade gave, how near that is known, its faces and its solids.
    let samples = [
        (sample!("box"), 6000.0, 1e-6, 6, 1),
        (sample!("cylinder"), 942.477796, 1e-5, 3, 1),
        (sample!("sphere"), 1436.755040, 1e-5, 1, 1),
        (sample!("cone"), 490.088454, 1e-5, 3, 1),
        (sample!("torus"), 1776.528792, 1e-5, 1, 1),
        (sample!("filleted"), 5804.696111, 1e-5, 26, 1),
        (sample!("drilled"), 5151.769984, 1e-5, 7, 1),
        (sample!("bossed"), 6753.982237, 1e-5, 8, 1),
        (sample!("elliptic"), 753.982237, 1e-5, 3, 1),
        // OpenCascade measures what is bounded by splines only roughly.
        (sample!("lofted"), 2438.939406, 0.01, 3, 1),
        (sample!("vase"), 1152.449487, 1e-4, 3, 1),
        (sample!("periodic"), 433.866106, 0.2, 3, 1),
        (sample!("placed"), 7210.560369, 1e-5, 10, 3),
        (sample!("movedbox"), 6000.0, 1e-6, 6, 1),
        (sample!("chained"), 12000.0, 1e-6, 12, 2),
        (sample!("mirroredbox"), 490.088454, 1e-5, 3, 1),
        (sample!("hollow"), 5731.917427, 1e-5, 7, 1),
        (sample!("meshed"), 942.477796, 1e-5, 3, 1),
        (sample!("meshedtri1"), 942.477796, 1e-5, 3, 1),
        (sample!("meshedtri2"), 942.477796, 1e-5, 3, 1),
    ];
    for ((name, text), wanted, within, faces, solids) in samples {
        let solid = read(text);
        let i = info(&solid);
        assert!((volume(&solid) - wanted).abs() < within, "{name} measures {}, not {wanted}", volume(&solid));
        assert_eq!(i["faces"], faces, "{name}'s faces");
        assert_eq!(i["solids"], solids, "{name}'s solids");
        assert!(solid.notes.is_empty(), "{name}: {:?}", solid.notes);
    }

    // Where things are: a box turned and moved, parts placed inside groups inside groups, and
    // a spline that closes on itself.
    let bounds = |text: &str| {
        let i = info(&read(text));
        let at = |key: &str, axis: usize| i[key][axis].as_f64().unwrap();
        [at("min", 0), at("min", 1), at("min", 2), at("max", 0), at("max", 1), at("max", 2)]
    };
    let near = |name: &str, got: [f64; 6], want: [f64; 6]| {
        for (g, w) in got.iter().zip(want) {
            assert!((g - w).abs() < 1e-3, "{name} reaches {got:?}, not {want:?}");
        }
    };
    near("movedbox", bounds(sample!("movedbox").1), [3.0, -14.3712, -1.1237, 33.8712, 21.5, 32.2474]);
    near("placed", bounds(sample!("placed").1), [-3.5355, -17.3712, -14.0, 61.2765, 53.5355, 33.0518]);
    near("periodic", bounds(sample!("periodic").1), [-5.6964, -6.3206, 0.0, 6.0046, 5.2179, 4.0]);
    // Two boxes, each turned and moved more than once: where they end up depends on the order
    // the moves are taken in.
    near("chained", bounds(sample!("chained").1), [-70.0, -19.0480, -2.3874, 81.0480, 17.1652, 30.0]);

    // Left where it was made, the moved box is the box.
    let step = crate::brep::to_step(sample!("movedbox").1, "sample", false).expect("it translates");
    let i = info(&run(&Op::Step { text: step, name: "sample".into(), piece: None }, &[]).expect("it reads"));
    assert_eq!(i["max"][2], 30.0);

    assert!(crate::brep::to_step("not a shape", "x", true).is_err());
    let cut = &sample!("box").1[..900];
    assert!(crate::brep::to_step(cut, "x", true).is_err());
}

fn light(solids: &[&DMSolid], ask: &str) -> serde_json::Value {
    let breps: Vec<&Brep> = solids.iter().map(|s| &s.brep).collect();
    let ask: crate::optics::Ask = serde_json::from_str(ask).expect("the trace parses");
    serde_json::to_value(crate::optics::trace(&breps, &ask).expect("it traces")).unwrap()
}

fn slab(x: f64, y: f64, z: f64, size: [f64; 3]) -> DMSolid {
    solid(
        &format!(
            r#"{{"op":"block","frame":{{"o":[{x},{y},{z}],"z":[0,0,1],"x":[1,0,0]}},"size":[{},{},{}],"name":"slab"}}"#,
            size[0], size[1], size[2]
        ),
        &[],
    )
}

/// A window passes a ray straight on, shifted sideways by what Snell's law says, less what
/// each face reflects.
#[test]
fn light_through_a_window_is_shifted_and_dimmed() {
    let window = slab(-50.0, -50.0, 0.0, [100.0, 100.0, 10.0]);
    let (n, tilt) = (1.5_f64, 30.0_f64.to_radians());
    let ask = format!(
        r#"{{"bodies":[{{"kind":"glass","n":{n}}}],"rays":[[0,0,-20,0,0,1],[0,0,-20,{},0,{}]],
            "detector":{{"o":[0,0,40],"n":[0,0,1],"x":[1,0,0]}}}}"#,
        tilt.sin(),
        tilt.cos()
    );
    let rays = light(&[&window], &ask);
    let straight = &rays[0];
    assert_eq!(straight["end"], "detector");
    let lost = ((n - 1.0) / (n + 1.0)).powi(2);
    assert!((straight["weight"].as_f64().unwrap() - (1.0 - lost).powi(2)).abs() < 1e-12);
    assert!((straight["length"].as_f64().unwrap() - (50.0 + 10.0 * n)).abs() < 1e-9);
    // Leaning: out parallel to how it went in, and to one side by t·sin(a − b)/cos(b).
    let leaning = &rays[1];
    let inside = (tilt.sin() / n).asin();
    let shift = 10.0 * (tilt - inside).sin() / inside.cos();
    let unshifted = 60.0 * tilt.tan();
    assert!((leaning["at"][0].as_f64().unwrap() - (unshifted - shift / tilt.cos())).abs() < 1e-9);
    assert!((leaning["dir"][0].as_f64().unwrap() - tilt.sin()).abs() < 1e-12);
    assert_eq!(leaning["path"].as_array().unwrap().len(), 4);
}

/// A lens flat on one side brings light from far away to a point its radius over n − 1 past
/// its curved face, and what comes in further out crosses short of that.
#[test]
fn a_lens_focuses_where_its_curve_says() {
    let (radius, thick, n) = (50.0, 4.0, 1.5);
    let ball = solid(
        &format!(r#"{{"op":"sphere","frame":{{"o":[0,0,{}],"z":[0,0,1],"x":[1,0,0]}},"radius":{radius},"name":"ball"}}"#, thick - radius),
        &[],
    );
    let lens = solid(r#"{"op":"intersection"}"#, &[&ball, &slab(-30.0, -30.0, 0.0, [60.0, 60.0, thick])]);
    let focus = thick + radius / (n - 1.0);
    let ask = format!(
        r#"{{"bodies":[{{"kind":"glass","n":{n}}}],"rays":[[0.05,0,-10,0,0,1],[8,0,-10,0,0,1],[0,-8,-10,0,0,1]],
            "detector":{{"o":[0,0,{focus}],"n":[0,0,1],"x":[1,0,0]}}}}"#
    );
    let rays = light(&[&lens], &ask);
    assert_eq!(rays[0]["end"], "detector");
    assert!(rays[0]["at"][0].as_f64().unwrap().abs() < 1e-6, "{}", rays[0]["at"]);
    // Out at 8 the lens is stronger: the ray has crossed the axis and is on the far side.
    let outer = rays[1]["at"][0].as_f64().unwrap();
    assert!(outer < -0.01 && outer > -1.0, "{outer}");
    assert!((rays[2]["at"][1].as_f64().unwrap() + outer).abs() < 1e-9);
}

/// Told a face's equation, a ray is bent by that and not by the solid's own face, where the two
/// are together; where they are not, by the face as it is.
#[test]
fn an_asphere_bends_light_by_its_equation() {
    let plate = slab(-10.0, -10.0, 0.0, [20.0, 20.0, 5.0]);
    // Flat to 1e-4 out at 1, and leaning 2e-4 there.
    let ask = |o: f64| {
        format!(
            r#"{{"bodies":[{{"kind":"glass","n":1.5}}],"rays":[[0,0,-1,0,0,1],[0.9,0,-1,0,0,1]],
                "aspheres":[{{"o":[0,0,{o}],"z":[0,0,1],"curvature":2e-4,"conic":0,"terms":[]}}]}}"#
        )
    };
    let bent = light(&[&plate], &ask(5.0));
    assert_eq!(bent[0]["dir"][0].as_f64().unwrap(), 0.0);
    // Snell's law at so small a slope: (n - 1) times it, toward the axis or away as it leans.
    let lean = bent[1]["dir"][0].as_f64().unwrap();
    assert!((lean.abs() - 0.5 * 0.9 * 2e-4).abs() < 1e-10, "{lean}");
    let straight = light(&[&plate], &ask(4.0));
    assert!(straight[1]["dir"][0].as_f64().unwrap().abs() < 1e-12);
}

/// A mirror turns light back at the angle it came, a stop ends it, and glass keeps in what
/// meets its side too shallowly to leave.
#[test]
fn mirrors_stops_and_light_kept_inside_glass() {
    let plate = slab(-50.0, -50.0, 0.0, [100.0, 100.0, 5.0]);
    let wall = slab(30.0, -50.0, -60.0, [5.0, 100.0, 50.0]);
    let lean = 0.5_f64;
    let ask = format!(
        r#"{{"bodies":[{{"kind":"mirror","reflectance":0.9}},{{"kind":"stop"}}],
            "rays":[[0,0,-20,0,0,1],[0,0,-20,{},0,{}]]}}"#,
        lean.sin(),
        lean.cos()
    );
    let rays = light(&[&plate, &wall], &ask);
    assert_eq!(rays[0]["end"], "escaped");
    assert_eq!(rays[0]["dir"][2], -1.0);
    assert!((rays[0]["weight"].as_f64().unwrap() - 0.9).abs() < 1e-12);
    // Leaning, it comes back down onto the wall.
    assert_eq!(rays[1]["end"], "stopped");
    assert_eq!(rays[1]["body"], 1);
    assert!((rays[1]["path"][2][0].as_f64().unwrap() - 30.0).abs() < 1e-9);

    // One face of a block of glass silvered: light comes back off it and nothing goes in.
    let block = slab(-10.0, -10.0, 0.0, [20.0, 20.0, 5.0]);
    let bottom = (1..=6)
        .find(|&face| {
            let ask = format!(
                r#"{{"bodies":[{{"kind":"glass","n":1.5}}],"mirrors":[[[{face},0.95]]],"rays":[[0,0,-20,0,0,1]]}}"#
            );
            light(&[&block], &ask)[0]["dir"][2] == -1.0
        })
        .expect("one face faces the light");
    let ask = format!(r#"{{"bodies":[{{"kind":"glass","n":1.5}}],"mirrors":[[[{bottom},0.95]]],"rays":[[0,0,-20,0,0,1]]}}"#);
    let back = &light(&[&block], &ask)[0];
    assert!((back["weight"].as_f64().unwrap() - 0.95).abs() < 1e-12);
    assert_eq!(back["path"].as_array().unwrap().len(), 3);

    // A rod of glass, lit from inside at 30° to its length: 60° to its sides, past the 41.8°
    // where glass of 1.5 lets nothing out, so it reaches the far end having lost nothing.
    let rod = slab(-5.0, -5.0, 0.0, [10.0, 10.0, 100.0]);
    let ask = format!(
        r#"{{"bodies":[{{"kind":"glass","n":1.5}}],"rays":[[0,0,1,{},0,{}]],
            "detector":{{"o":[0,0,99],"n":[0,0,1],"x":[1,0,0]}}}}"#,
        30.0_f64.to_radians().sin(),
        30.0_f64.to_radians().cos()
    );
    let rays = light(&[&rod], &ask);
    assert_eq!(rays[0]["end"], "detector");
    assert_eq!(rays[0]["weight"], 1.0);
    assert!(rays[0]["path"].as_array().unwrap().len() > 5);
    assert!((rays[0]["length"].as_f64().unwrap() - 1.5 * 98.0 / 30.0_f64.to_radians().cos()).abs() < 1e-6);
}

/// A biconvex lens made as the app makes one, a cylinder met with a sphere for each face, each
/// sphere turned so that its poles and seam are off the lens. A point on the axis twice the
/// focal length in front is imaged near twice the focal length behind, as the thick-lens
/// equations say: rays close to the axis cross it there, and rays further out cross short of
/// it (spherical aberration).
#[test]
fn a_biconvex_lens_images_a_point_where_first_order_optics_says() {
    let (radius, thick, diameter, n) = (51.5_f64, 5.3_f64, 25.4_f64, 1.5168_f64);
    let rim = diameter / 2.0;
    let sag = radius - (radius * radius - rim * rim).sqrt();
    let cylinder = solid(
        &format!(
            r#"{{"op":"cylinder","frame":{{"o":[0,0,-1],"z":[0,0,1],"x":[1,0,0]}},"radius":{rim},"height":{},"name":"lens"}}"#,
            thick + 2.0
        ),
        &[],
    );
    let ball = |center: f64, seam: f64| {
        solid(
            &format!(
                r#"{{"op":"sphere","frame":{{"o":[0,0,{center}],"z":[1,0,0],"x":[0,0,{seam}]}},"radius":{radius},"name":"lens"}}"#
            ),
            &[],
        )
    };
    let front = solid(r#"{"op":"intersection"}"#, &[&cylinder, &ball(radius, 1.0)]);
    let lens = solid(r#"{"op":"intersection"}"#, &[&front, &ball(thick - radius, -1.0)]);
    assert!((info(&lens)["min"][2].as_f64().unwrap()).abs() < 1e-6);
    assert!((info(&lens)["max"][2].as_f64().unwrap() - thick).abs() < 1e-6);
    // Its rim as thick as the two sags leave it: the faces are the spheres asked for.
    let volume_cap = |h: f64| std::f64::consts::PI * h * h * (3.0 * radius - h) / 3.0;
    let expected = std::f64::consts::PI * rim * rim * (thick - 2.0 * sag) + 2.0 * volume_cap(sag);
    assert!((volume(&lens) - expected).abs() < 1e-3 * expected, "{} against {expected}", volume(&lens));

    // Thick lens: power, then the principal planes measured from each vertex.
    let power = (n - 1.0) * (2.0 / radius - (n - 1.0) * thick / (n * radius * radius));
    let focal = 1.0 / power;
    // h′ = −f(n−1)d/(nR₁) and h = −f(n−1)d/(nR₂), with R₂ = −R₁: both inside the glass.
    let behind = -focal * (n - 1.0) * thick / (n * radius); // the rear principal plane, from the back vertex
    let ahead = -focal * (n - 1.0) * thick / (n * -radius); // the front one, from the front vertex
    let object = 2.0 * focal - ahead; // from the front vertex
    // 1/s′ = 1/f − 1/s, both from their principal planes.
    let image = 1.0 / (1.0 / focal - 1.0 / (object + ahead)) + behind;
    let source = -object;
    let near = 0.0005_f64;
    let ask = format!(
        r#"{{"bodies":[{{"kind":"glass","n":{n}}}],"rays":[[0,0,{source},{},0,{}],[0,0,{source},{},0,{}]],
            "detector":{{"o":[0,0,{}],"n":[0,0,1],"x":[1,0,0]}}}}"#,
        near.sin(),
        near.cos(),
        0.1_f64.sin(),
        0.1_f64.cos(),
        thick + image
    );
    let rays = light(&[&lens], &ask);
    for ray in rays.as_array().unwrap() {
        assert_eq!(ray["end"], "detector", "{ray}");
        assert_eq!(ray["path"].as_array().unwrap().len(), 4, "{ray}");
    }
    // Near the axis the ray crosses it at the image, to within a micrometer at this
    // height: where it lands over how steeply it arrives.
    let (at, slope) = (rays[0]["at"][0].as_f64().unwrap(), rays[0]["dir"][0].as_f64().unwrap() / rays[0]["dir"][2].as_f64().unwrap());
    assert!((at / slope).abs() < 1e-3, "crosses {} from the image", at / slope);
    // Further out it crosses before the image: undercorrected spherical aberration.
    let (at, slope) = (rays[1]["at"][0].as_f64().unwrap(), rays[1]["dir"][0].as_f64().unwrap() / rays[1]["dir"][2].as_f64().unwrap());
    assert!(at < 0.0 && at / slope > 0.1, "crosses {} from the image", at / slope);
}

/// Two glasses against each other are one crossing between their two indices: nothing is
/// lost to a gap that is not there.
#[test]
fn cemented_glass_is_one_surface() {
    let (first, second) = (slab(-20.0, -20.0, 0.0, [40.0, 40.0, 5.0]), slab(-20.0, -20.0, 5.0, [40.0, 40.0, 5.0]));
    let ask = r#"{"bodies":[{"kind":"glass","n":1.5},{"kind":"glass","n":1.7}],"rays":[[0,0,-5,0.3,0,1]],
        "detector":{"o":[0,0,30],"n":[0,0,1],"x":[1,0,0]}}"#;
    let rays = light(&[&first, &second], ask);
    let ray = &rays[0];
    assert_eq!(ray["end"], "detector");
    // In, across the join, out: three surfaces and the two ends.
    assert_eq!(ray["path"].as_array().unwrap().len(), 5, "{}", ray["path"]);
    let unit = (0.3_f64 * 0.3 + 1.0).sqrt();
    assert!((ray["dir"][0].as_f64().unwrap() - 0.3 / unit).abs() < 1e-12);
    // Each crossing keeps 1 − R, by Fresnel for the two indices it lies between.
    let kept = |from: f64, to: f64, sine: f64| {
        let (a, b) = ((sine / from).asin(), (sine / to).asin());
        let s = (from * a.cos() - to * b.cos()) / (from * a.cos() + to * b.cos());
        let p = (from * b.cos() - to * a.cos()) / (from * b.cos() + to * a.cos());
        1.0 - (s * s + p * p) / 2.0
    };
    let sine = 0.3 / unit;
    let want = kept(1.0, 1.5, sine) * kept(1.5, 1.7, sine) * kept(1.7, 1.0, sine);
    assert!((ray["weight"].as_f64().unwrap() - want).abs() < 1e-12);
}

/// Every `.brp` in `BRP_DIR`, measured, with the STEP each became written to `BRP_OUT`: for
/// looking at a shape the reader gets wrong. `cargo test --release brep_files -- --ignored
/// --nocapture`.
#[test]
#[ignore]
fn brep_files_measure() {
    let dir = std::env::var("BRP_DIR").expect("BRP_DIR");
    let mut names: Vec<_> = std::fs::read_dir(&dir).unwrap().flatten().map(|e| e.path()).collect();
    names.sort();
    for path in names {
        if path.extension().and_then(|e| e.to_str()) != Some("brp") {
            continue;
        }
        let text = std::fs::read_to_string(&path).unwrap();
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        let step = match crate::brep::to_step(&text, "s", true) {
            Ok(step) => step,
            Err(why) => {
                println!("{name}: NOT TRANSLATED {why}");
                continue;
            }
        };
        if let Ok(out) = std::env::var("BRP_OUT") {
            std::fs::write(format!("{out}/{name}.step"), &step).unwrap();
        }
        match run(&Op::Step { text: step, name: "s".into(), piece: None }, &[]) {
            Ok(s) => {
                let i = info(&s);
                let drawn = mesh(&s, 0.0).map(|m| m.indices.len() / 3).map_err(|e| e.to_string());
                println!(
                    "{name}: volume {:.4} faces {} solids {} min {} max {} notes {} drawn {drawn:?}",
                    volume(&s), i["faces"], i["solids"], i["min"], i["max"], i["notes"]
                );
            }
            Err(why) => println!("{name}: NOT READ {why}"),
        }
    }
}

/// The pipe FreeCAD stored for `Leaned` in `Tests/Fixtures/PartDesign3.FCStd`: a square along a
/// line and an arc with its binormal kept, which stands in as this shape because the sweep here
/// has no such frame. springrep reads it whole but cannot draw it: on one of its faces, at the
/// deflection the app draws a solid this size at (`Evaluator.deflection`), the boundary runs
/// through a point of another part of it, so the app says it could not be drawn. This holds that
/// as it is. When a springrep update draws it, this fails, and should then hold that it draws.
/// Since 2.2.1 the mesher takes about four times as long to give up on it (its #319), and at
/// d51af0b, past 2.5.0, about ten times as long again: some 45 s where it was 5 s.
#[test]
fn the_binormal_pipe_freecad_stored_reads_but_does_not_draw() {
    let text = crate::brep::to_step(include_str!("../fixtures/brep/leaned.brp"), "Leaned", false).expect("it is STEP");
    let leaned = run(&Op::Step { text, name: "Leaned".into(), piece: None }, &[]).expect("it reads");
    assert!((volume(&leaned) - 60.0).abs() < 1e-3, "{}", volume(&leaned));
    let error = mesh(&leaned, 0.005).err().expect("springrep cannot draw it yet");
    assert!(error.contains("a face boundary runs through another boundary point"), "{error}");
}

use crate::thermal::{self, Edge, Problem};

/// A row of `n` one-millimeter cells along x, insulated all round unless `edges` says otherwise.
fn row<'a>(k: &'a [f64], q: &'a [f64], fixed: &'a [f64], edges: [Edge; 6], h: f64) -> thermal::Field {
    thermal::solve(&Problem {
        n: [k.len(), 1, 1],
        d: 1e-3,
        k: [[k, k]; 3],
        q,
        fixed,
        bodies: None,
        contact: 0.0,
        edges,
        h,
        ambient: 20.0,
        tolerance: 1e-10,
        iterations: 10_000,
        sink: &[],
        links: &[],
        start: None,
    })
    .expect("it solves")
}

/// Between two ends held at different temperatures a slab's temperature is a straight line, and
/// what crosses it is k·A·ΔT/L.
#[test]
fn a_slab_between_two_temperatures_is_a_straight_line() {
    let n = 20;
    let k = vec![15.0; n];
    let mut fixed = vec![f64::NAN; n];
    (fixed[0], fixed[n - 1]) = (100.0, 0.0);
    let field = row(&k, &vec![0.0; n], &fixed, [Edge::Insulated; 6], 0.0);
    assert!(field.converged);
    for (i, t) in field.t.iter().enumerate() {
        let want = 100.0 * (1.0 - i as f64 / (n - 1) as f64);
        assert!((t - want).abs() < 1e-6, "cell {i}: {t} for {want}");
    }
    let want = 15.0 * 1e-6 * 100.0 / ((n - 1) as f64 * 1e-3);
    assert!((field.power_in - want).abs() < 1e-9 * want.max(1.0), "{} for {want}", field.power_in);
    assert!(field.imbalance() < 1e-6);
}

/// Two layers are two resistances one after the other: the same heat crosses both, and each
/// drops the temperature in proportion to its own.
#[test]
fn two_layers_are_resistances_in_series() {
    let (k1, k2) = (2.0, 0.5);
    // Eleven cells of each; the layers meet at the face between cells 10 and 11, 10.5 mm from
    // the middle of either end cell, which is where the ends are held.
    let k: Vec<f64> = (0..22).map(|i| if i < 11 { k1 } else { k2 }).collect();
    let mut fixed = vec![f64::NAN; 22];
    (fixed[0], fixed[21]) = (100.0, 0.0);
    let field = row(&k, &vec![0.0; 22], &fixed, [Edge::Insulated; 6], 0.0);
    let flux = 100.0 / (10.5e-3 / k1 + 10.5e-3 / k2);
    assert!((field.power_in - flux * 1e-6).abs() < 1e-9, "{} for {}", field.power_in, flux * 1e-6);
    let interface = 100.0 - flux * 10.5e-3 / k1;
    assert!((interface - 80.0).abs() < 1e-9);
    assert!((field.t[10] - (100.0 - flux * 10e-3 / k1)).abs() < 1e-6, "{}", field.t[10]);
    assert!((field.t[11] - flux * 10e-3 / k2).abs() < 1e-6, "{}", field.t[11]);
    // A contact resistance between them is a third.
    let bodies: Vec<u16> = (0..22).map(|i| if i < 11 { 1 } else { 2 }).collect();
    let touching = thermal::solve(&Problem {
        n: [22, 1, 1], d: 1e-3, k: [[&k[..], &k[..]]; 3], q: &vec![0.0; 22], fixed: &fixed, bodies: Some(&bodies), contact: 1e-2,
        edges: [Edge::Insulated; 6], h: 0.0, ambient: 20.0, tolerance: 1e-10, iterations: 10_000,
        sink: &[], links: &[], start: None,
    })
    .expect("it solves");
    let want = 100.0 / (10.5e-3 / k1 + 10.5e-3 / k2 + 1e-2) * 1e-6;
    assert!((touching.power_in - want).abs() < 1e-9, "{} for {want}", touching.power_in);
}

/// A slab heated evenly through, insulated at the back and cooled by a film at the front: all
/// of the heat leaves by the front, whose surface stands q″/h above the surroundings, and the
/// back is q″L/2k hotter than that.
#[test]
fn a_heated_slab_stands_above_its_surroundings_by_flux_over_h() {
    let n = 50;
    let (k, h, power) = (0.4, 25.0, 2e-3);
    let mut edges = [Edge::Insulated; 6];
    edges[1] = Edge::Convection;
    let field = row(&vec![k; n], &vec![power / n as f64; n], &vec![f64::NAN; n], edges, h);
    assert!(field.converged && field.imbalance() < 1e-6);
    assert!((field.power_out - power).abs() < 1e-9);
    let flux = power / 1e-6;
    // The front cell's middle is half a cell behind the surface, and all but half its own heat
    // crosses that half.
    let surface = field.t[n - 1] - flux * 0.5e-3 / k;
    assert!((surface - (20.0 + flux / h)).abs() < 0.01 * flux / h, "{surface}");
    let rise = field.t[0] - surface;
    let want = flux * (n as f64 * 1e-3) / (2.0 * k);
    assert!((rise - want).abs() < 0.01 * want, "{rise} for {want}");
}

/// Heat made where nothing leads away has no temperature to settle to.
#[test]
fn an_island_nothing_touches_is_not_settled() {
    // A cell that carries heat, one that carries none, and three that reach a cooled edge.
    let k = [10.0, 0.0, 10.0, 10.0, 10.0];
    let q = [1.0, 0.0, 0.0, 0.0, 0.0];
    let mut edges = [Edge::Insulated; 6];
    edges[1] = Edge::Fixed;
    let field = row(&k, &q, &[f64::NAN; 5], edges, 0.0);
    assert!(field.t[0].is_nan() && field.t[1].is_nan());
    assert!((field.t[4] - 20.0).abs() < 1e-9);
}

/// Cells are a solid's where their middles are inside it.
#[test]
fn cells_are_filled_between_a_rows_crossings() {
    let block = slab(2.0, 3.0, 1.0, [4.0, 5.0, 6.0]);
    let ball = solid(r#"{"op":"sphere","frame":{"o":[20,10,10],"z":[0,0,1],"x":[1,0,0]},"radius":6,"name":"ball"}"#, &[]);
    let cells = thermal::voxelize(&[&block.brep, &ball.brep], [0.0, 0.0, 0.0], 0.5, [60, 40, 40]).expect("it fills");
    let count = |body: u16| cells.iter().filter(|&&c| c == body).count() as f64 * 0.125;
    assert_eq!(count(1), 120.0);
    let sphere = 4.0 / 3.0 * std::f64::consts::PI * 216.0;
    assert!((count(2) - sphere).abs() < 0.02 * sphere, "{} for {sphere}", count(2));
    // The block's own cells, and no others.
    let at = |x: usize, y: usize, z: usize| cells[x + 60 * (y + 40 * z)];
    assert_eq!((at(4, 6, 2), at(11, 15, 13), at(3, 6, 2), at(12, 15, 13)), (1, 1, 0, 0));
}

/// A heated ball in the middle of a hollow held at one temperature, with a poor conductor
/// between: ΔT = P/(4πk) · (1/R − 1/R₀), the second term being what a hollow of finite size
/// takes off the rise of a ball alone.
#[test]
fn a_heated_ball_in_a_hollow_rises_by_p_over_4_pi_k_r() {
    let at = r#"{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]}"#;
    let ball = solid(&format!(r#"{{"op":"sphere","frame":{at},"radius":6,"name":"ball"}}"#), &[]);
    let hollow = solid(&format!(r#"{{"op":"sphere","frame":{at},"radius":20,"name":"hollow"}}"#), &[]);
    let block = slab(-22.0, -22.0, -22.0, [44.0, 44.0, 44.0]);
    let shell = solid(r#"{"op":"difference"}"#, &[&block, &hollow]);
    let n = [88, 88, 88];
    let (k, power) = (0.026, 0.05);
    let ask: thermal::Ask = serde_json::from_value(json!({
        "origin": [-22, -22, -22], "cells": n, "spacing": 0.5, "conductivity": [k, 167.0, 167.0],
        "power": [0.0, power, 0.0], "fixed": [null, null, 25.0], "edge": "insulated", "ambient": 25.0,
    }))
    .unwrap();
    let mut temperatures = vec![0f32; 88 * 88 * 88];
    let report = serde_json::to_value(
        thermal::study(&[&ball.brep, &shell.brep], &ask, None, Some(&mut temperatures)).expect("it solves"),
    )
    .unwrap();
    assert_eq!(report["converged"], true, "{report}");
    assert!(report["imbalance"].as_f64().unwrap() < 1e-3, "{report}");
    assert!((report["powerIn"].as_f64().unwrap() - power).abs() < 1e-9);
    let rise = report["bodies"][1]["mean"].as_f64().unwrap() - 25.0;
    let want = power / (4.0 * std::f64::consts::PI * k) * (1.0 / 6e-3 - 1.0 / 20e-3);
    assert!((rise - want).abs() < 0.02 * want, "{rise} for {want}: {report}");
    // Aluminum in air is all at one temperature, near enough.
    let spread = report["bodies"][1]["max"].as_f64().unwrap() - report["bodies"][1]["min"].as_f64().unwrap();
    assert!(spread < 0.01 * rise, "{spread}");
    // All of it crosses the air to the shell.
    let flows = report["flows"].as_array().unwrap();
    let to = |a: u64, b: u64| flows.iter().find(|f| f[0] == a && f[1] == b).map_or(0.0, |f| f[2].as_f64().unwrap());
    assert!((-to(0, 1) - power).abs() < 1e-3 * power && (to(0, 2) - power).abs() < 1e-3 * power, "{flows:?}");
    assert!((temperatures[44 + 88 * (44 + 88 * 44)] as f64 - 25.0 - rise).abs() < 0.01 * rise);
}

/// A heat study solved again with only its power changed takes what the solids fill of the grid
/// from the study before, and finds what one that casts its rays anew does, to the last bit.
#[test]
fn a_heat_study_with_only_its_power_changed_takes_its_cells_from_the_last() {
    let base = slab(0.0, 0.0, 0.0, [23.0, 14.0, 4.0]);
    let chip = slab(8.0, 4.0, 4.0, [6.0, 5.0, 2.0]);
    let solids = [&base.brep, &chip.brep];
    let ids = [base.id, chip.id];
    let ask = |power: f64| -> thermal::Ask {
        serde_json::from_value(json!({
            "origin": [-3, -3, -3], "cells": [29, 20, 13], "spacing": 1.0, "conductivity": [0.026, 167.0, 150.0],
            "power": [0.0, 0.0, power], "edge": "surfaces", "h": 10.0, "ambient": 25.0, "radiation": true,
            "emissivity": [0.0, 0.8, 0.9],
        }))
        .unwrap()
    };
    let solved = |ids: &[u64], power: f64| {
        let mut temperatures = vec![0f32; 29 * 20 * 13];
        let report = thermal::study_of(&solids, ids, &ask(power), None, Some(&mut temperatures)).expect("it solves");
        (serde_json::to_string(&report).unwrap(), temperatures.iter().map(|t| t.to_bits()).collect::<Vec<u32>>())
    };
    let taken = || thermal::kept::TAKEN.with(|t| t.get());
    let start = taken();
    let cold = solved(&[], 3.0);
    assert_eq!(taken(), start);
    let other = solved(&ids, 1.0);
    assert_eq!(taken(), start);
    assert_ne!(other, cold);
    let warm = solved(&ids, 3.0);
    assert_eq!(taken(), start + 1);
    assert!(warm == cold, "a heat study from the cells kept differs from one that cuts them anew");
}

/// Two blocks held at 100 and 0, ten apart along x, with `link` between them and nothing else
/// that carries heat: the watts that cross, on a grid of `spacing` from `origin`.
fn bridged(link: &DMSolid, conductivity: f64, origin: [f64; 3], spacing: f64, cells: [usize; 3]) -> serde_json::Value {
    let hot = slab(0.0, 0.0, 0.0, [4.0, 6.0, 5.0]);
    let cold = slab(14.0, 0.0, 0.0, [4.0, 6.0, 5.0]);
    let ask: thermal::Ask = serde_json::from_value(json!({
        "origin": origin, "cells": cells, "spacing": spacing, "conductivity": [0.0, 167.0, 167.0, conductivity],
        "fixed": [null, 100.0, 0.0, null], "edge": "insulated", "ambient": 20.0, "tolerance": 1e-9,
    }))
    .unwrap();
    serde_json::to_value(thermal::study(&[&hot.brep, &cold.brep, &link.brep], &ask, None, None).expect("it solves")).unwrap()
}

/// A sheet a tenth of a cell thick carries k·t·w·ΔT/L along itself: what its real thickness
/// does, and neither nothing nor what a whole cell of it would.
#[test]
fn a_sheet_thinner_than_a_cell_conducts_by_its_thickness() {
    let want = 167.0 * 0.1e-3 * 6e-3 * 100.0 / 10e-3;
    // Lying in a layer of cells, wherever in it; and with the grid set off from every face.
    let sheet = slab(4.0, 0.0, 2.3, [10.0, 6.0, 0.1]);
    for (origin, cells) in [([0.0, 0.0, 0.0], [18, 6, 5]), ([-0.37, -0.61, -0.43], [19, 8, 6])] {
        let report = bridged(&sheet, 167.0, origin, 1.0, cells);
        let got = report["powerIn"].as_f64().unwrap();
        assert!((got - want).abs() < 0.03 * want, "{got} for {want} from {origin:?}: {report}");
        assert_eq!(report["bodies"][3]["thin"], true);
        assert!((report["bodies"][3]["followed"].as_f64().unwrap() - 1.0).abs() < 1e-3, "{report}");
        // It is half way between the two, to within the cell at an end that is a block's.
        let mean = report["bodies"][3]["mean"].as_f64().unwrap();
        assert!((mean - 50.0).abs() < 4.0, "{mean}");
    }
    // On edge, it is thin the other way and carries the same.
    let on_edge = slab(4.0, 2.75, 0.0, [10.0, 0.1, 5.0]);
    let got = bridged(&on_edge, 167.0, [0.0; 3], 1.0, [18, 6, 5])["powerIn"].as_f64().unwrap();
    let want = 167.0 * 0.1e-3 * 5e-3 * 100.0 / 10e-3;
    assert!((got - want).abs() < 0.03 * want, "{got} for {want}");
}

/// A wire far thinner than a cell carries k·πr²·ΔT/L, whatever the rays made of its roundness.
#[test]
fn a_wire_thinner_than_a_cell_conducts_by_its_section() {
    let wire = solid(
        r#"{"op":"cylinder","frame":{"o":[4,3.2,2.6],"z":[1,0,0],"x":[0,1,0]},"radius":0.15,"height":10,"name":"wire"}"#,
        &[],
    );
    let want = 391.0 * std::f64::consts::PI * 0.15e-3 * 0.15e-3 * 100.0 / 10e-3;
    for (origin, cells) in [([0.0, 0.0, 0.0], [18, 6, 5]), ([-0.37, -0.61, -0.43], [19, 8, 6])] {
        let report = bridged(&wire, 391.0, origin, 1.0, cells);
        let got = report["powerIn"].as_f64().unwrap();
        assert!((got - want).abs() < 0.05 * want, "{got} for {want} from {origin:?}: {report}");
    }
}

/// A sheet on a slant still joins what it runs between: cut into cells it is a staircase, which
/// carries somewhat less than the sheet, and not nothing.
#[test]
fn a_slanted_sheet_still_carries_heat() {
    // From the top of one block's face to the bottom of the other's: 10 along and 3 down.
    let length = (100.0f64 + 9.0).sqrt();
    let (c, sn) = (10.0 / length, -3.0 / length);
    let sheet = solid(
        &format!(
            r#"{{"op":"block","frame":{{"o":[3.9,0,4],"z":[{},0,{c}],"x":[{c},0,{sn}]}},"size":[{},6,0.1],"name":"sheet"}}"#,
            -sn,
            length + 0.2
        ),
        &[],
    );
    let want = 167.0 * 0.1e-3 * 6e-3 * 100.0 / (length * 1e-3);
    for (origin, cells) in [([0.0, 0.0, 0.0], [18, 6, 5]), ([-0.37, -0.61, -0.43], [19, 8, 6])] {
        let got = bridged(&sheet, 167.0, origin, 1.0, cells)["powerIn"].as_f64().unwrap();
        assert!(got > 0.5 * want && got < 1.2 * want, "{got} for {want} from {origin:?}");
    }
}

/// A film between two blocks is a resistance of its real thickness over its conductivity, in
/// series with theirs, wherever in a cell it lies.
#[test]
fn a_film_thinner_than_a_cell_resists_by_its_thickness() {
    let (film, thickness) = (0.35, 0.05e-3);
    for at in [9.0, 9.3, 9.95] {
        let hot = slab(0.0, 0.0, 0.0, [at, 4.0, 4.0]);
        let sheet = slab(at, 0.0, 0.0, [0.05, 4.0, 4.0]);
        let cold = slab(at + 0.05, 0.0, 0.0, [20.0 - at - 0.05, 4.0, 4.0]);
        let ask: thermal::Ask = serde_json::from_value(json!({
            "origin": [0, 0, 0], "cells": [20, 4, 4], "spacing": 1.0, "conductivity": [0.0, 167.0, film, 167.0],
            "power": [0.0, 1.0, 0.0, 0.0], "fixed": [null, null, null, 0.0], "edge": "insulated", "tolerance": 1e-9,
        }))
        .unwrap();
        let report = serde_json::to_value(
            thermal::study(&[&hot.brep, &sheet.brep, &cold.brep], &ask, None, None).expect("it solves"),
        )
        .unwrap();
        // A watt made through the first block crosses the film into the second, which is cold:
        // the first stands above it by the film's resistance, and a little for the blocks' own.
        let across = thickness / (film * 16e-6);
        let rise = report["bodies"][1]["min"].as_f64().unwrap();
        // 0.8 K is the blocks' own: half a cell of the first, and the second to where it is held.
        assert!(rise > across && rise < across * 1.01 + 0.8, "{rise} for {across} at {at}: {report}");
    }
}

/// A heated ball alone in a vacuum settles where it radiates what is made in it:
/// P = εσA(T⁴ − T₀⁴), with A the ball's own surface and not that of the cells it is cut into.
#[test]
fn a_heated_ball_in_a_vacuum_radiates_what_it_makes() {
    let ball = solid(r#"{"op":"sphere","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":6,"name":"ball"}"#, &[]);
    for (power, emissivity) in [(0.05, 0.8), (5.0, 0.3)] {
        let ask: thermal::Ask = serde_json::from_value(json!({
            "origin": [-10, -10, -10], "cells": [40, 40, 40], "spacing": 0.5, "conductivity": [0.0, 167.0],
            "power": [0.0, power], "edge": "insulated", "ambient": 25.0,
            "radiation": true, "emissivity": [0.0, emissivity],
        }))
        .unwrap();
        let report = serde_json::to_value(thermal::study(&[&ball.brep], &ask, None, None).expect("it solves")).unwrap();
        assert_eq!(report["converged"], true, "{report}");
        let area = 4.0 * std::f64::consts::PI * 36e-6;
        let want = (power / (emissivity * 5.670374419e-8 * area) + 298.15f64.powi(4)).powf(0.25) - 273.15;
        let got = report["bodies"][1]["mean"].as_f64().unwrap();
        assert!((got - want).abs() < 0.01 * (want - 25.0), "{got} for {want}: {report}");
        assert!((report["powerIn"].as_f64().unwrap() - power).abs() < 1e-6 * power, "{report}");
        assert!((report["bodies"][1]["radiated"].as_f64().unwrap() - power).abs() < 1e-3 * power, "{report}");
        assert!(report["imbalance"].as_f64().unwrap() < 1e-3, "{report}");
    }
}

/// A heated ball in open air whose surface convects settles at P = hA(T − T₀), with A the
/// ball's own surface: the air between it and the edge of the grid carries nothing.
#[test]
fn a_heated_ball_whose_surface_convects_loses_h_a_delta_t() {
    let ball = solid(r#"{"op":"sphere","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":6,"name":"ball"}"#, &[]);
    for (power, h, film) in [(0.05, 10.0, None), (0.2, 5.0, Some(25.0))] {
        let ask: thermal::Ask = serde_json::from_value(json!({
            "origin": [-7.5, -7.5, -7.5], "cells": [30, 30, 30], "spacing": 0.5, "conductivity": [0.026, 167.0],
            "power": [0.0, power], "edge": "surfaces", "h": h, "ambient": 25.0,
            "films": film.map_or(json!([]), |film| json!([0.0, film])),
        }))
        .unwrap();
        let mut temperatures = vec![0f32; 30 * 30 * 30];
        let report = serde_json::to_value(thermal::study(&[&ball.brep], &ask, None, Some(&mut temperatures)).expect("it solves")).unwrap();
        assert_eq!(report["converged"], true, "{report}");
        let area = 4.0 * std::f64::consts::PI * 36e-6;
        let want = 25.0 + power / (film.unwrap_or(h) * area);
        let got = report["bodies"][1]["mean"].as_f64().unwrap();
        assert!((got - want).abs() < 0.01 * (want - 25.0), "{got} for {want}: {report}");
        assert!((report["bodies"][1]["out"].as_f64().unwrap() - power).abs() < 1e-3 * power, "{report}");
        assert!(report["imbalance"].as_f64().unwrap() < 1e-3, "{report}");
        // The open air is the surroundings, and is not told of.
        assert_eq!(report["bodies"][0]["cells"], 0, "{report}");
        assert_eq!(temperatures[0], 25.0);
    }
}

/// A block held hot inside a closed box heats the air shut in with it, which heats the box,
/// which the room cools: θ/(1/hA_block + 1/hA_inside + 1/hA_outside) in all, and the air inside
/// at one temperature between the block's and the box's.
#[test]
fn a_hot_block_in_a_closed_box_heats_it_through_the_air_inside() {
    let outer = slab(0.0, 0.0, 0.0, [40.0, 30.0, 20.0]);
    let inner = slab(2.0, 2.0, 2.0, [36.0, 26.0, 16.0]);
    let shell = solid(r#"{"op":"difference"}"#, &[&outer, &inner]);
    let block = slab(15.0, 10.0, 6.0, [10.0, 10.0, 8.0]);
    let h = 8.0;
    let ask: thermal::Ask = serde_json::from_value(json!({
        "origin": [-1.0, -1.0, -1.0], "cells": [84, 64, 44], "spacing": 0.5, "conductivity": [0.026, 167.0, 167.0],
        "fixed": [null, 150.0, null], "edge": "surfaces", "h": h, "ambient": 25.0,
    }))
    .unwrap();
    let report = serde_json::to_value(thermal::study(&[&block.brep, &shell.brep], &ask, None, None).expect("it solves")).unwrap();
    assert_eq!(report["converged"], true, "{report}");
    assert!(report["imbalance"].as_f64().unwrap() < 1e-3, "{report}");
    let (a_block, a_inside, a_outside) = (2.0 * (100.0 + 80.0 + 80.0) * 1e-6, 2.0 * (36.0 * 26.0 + 36.0 * 16.0 + 26.0 * 16.0) * 1e-6, 2.0 * (1200.0 + 800.0 + 600.0) * 1e-6);
    let watts = 125.0 / (1.0 / (h * a_block) + 1.0 / (h * a_inside) + 1.0 / (h * a_outside));
    let got = report["powerIn"].as_f64().unwrap();
    assert!((got - watts).abs() < 0.02 * watts, "{got} for {watts}: {report}");
    let box_rise = watts / (h * a_outside);
    let got_box = report["bodies"][2]["mean"].as_f64().unwrap() - 25.0;
    assert!((got_box - box_rise).abs() < 0.02 * box_rise, "{got_box} for {box_rise}: {report}");
    let air = report["bodies"][0]["mean"].as_f64().unwrap();
    let want_air = 25.0 + box_rise + watts / (h * a_inside);
    assert!((air - want_air).abs() < 0.02 * (want_air - 25.0), "{air} for {want_air}: {report}");
    assert!(report["bodies"][0]["min"] == report["bodies"][0]["max"], "{report}");
    // From the block into the air, and from the air into the box.
    let flows = report["flows"].as_array().unwrap();
    let to = |a: u64, b: u64| flows.iter().find(|f| f[0] == a && f[1] == b).map_or(0.0, |f| f[2].as_f64().unwrap());
    assert!((-to(0, 1) - watts).abs() < 0.02 * watts && (to(0, 2) - watts).abs() < 0.02 * watts, "{flows:?}");
}

/// The kernel's number of the face of `solid` whose middle is at `z` (and the only one there).
fn face_at_z(solid: &DMSolid, z: f64) -> u64 {
    let topology = crate::topology(solid);
    let found: Vec<u64> = topology["faces"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|face| (face["at"][2].as_f64().unwrap() - z).abs() < 1e-9)
        .map(|face| face["id"].as_u64().unwrap())
        .collect();
    assert_eq!(found.len(), 1, "{topology}");
    found[0]
}

/// A bar whose two ends are held at 100 and 0 and whose sides pass nothing carries kAΔT/L,
/// L being between the middles of the cells its end faces are on: half a cell in from each.
#[test]
fn a_bar_held_at_its_two_end_faces_carries_k_a_delta_t_over_l() {
    let bar = slab(0.0, 0.0, 0.0, [4.0, 4.0, 30.0]);
    let (bottom, top) = (face_at_z(&bar, 0.0), face_at_z(&bar, 30.0));
    let d = 0.5;
    let ask: thermal::Ask = serde_json::from_value(json!({
        "origin": [-1.0, -1.0, -1.0], "cells": [12, 12, 64], "spacing": d, "conductivity": [0.026, 16.2],
        "edge": "surfaces", "h": 0.0, "ambient": 25.0,
        "faceLoads": [{"body": 1, "faces": [bottom], "temperature": 100.0}, {"body": 1, "faces": [top], "temperature": 0.0}],
    }))
    .unwrap();
    let report = serde_json::to_value(thermal::study(&[&bar.brep], &ask, None, None).expect("it solves")).unwrap();
    assert_eq!(report["converged"], true, "{report}");
    let want = 16.2 * 16e-6 * 100.0 / ((30.0 - d) * 1e-3);
    let faces = report["faces"].as_array().unwrap();
    // A 4 × 4 end is 64 sides of half-millimeter cells.
    assert_eq!((faces[0]["sides"].as_u64(), faces[1]["sides"].as_u64()), (Some(64), Some(64)), "{report}");
    assert!((faces[0]["area"].as_f64().unwrap() - 16e-6).abs() < 1e-9, "{report}");
    let (into, out) = (faces[0]["watts"].as_f64().unwrap(), faces[1]["watts"].as_f64().unwrap());
    assert!((into - want).abs() < 0.01 * want && (out + want).abs() < 0.01 * want, "{into}, {out} for {want}: {report}");
    assert!((report["bodies"][1]["mean"].as_f64().unwrap() - 50.0).abs() < 0.5, "{report}");
}

/// Power put into one face of a block whose other faces convect, and only its own top face
/// convecting: the block rises by P/(hA) of that face alone, as a film of 0 on the rest says.
#[test]
fn a_face_heated_and_a_face_with_its_own_film_balance() {
    let block = slab(0.0, 0.0, 0.0, [20.0, 20.0, 5.0]);
    let (bottom, top) = (face_at_z(&block, 0.0), face_at_z(&block, 5.0));
    let ask: thermal::Ask = serde_json::from_value(json!({
        "origin": [-1.0, -1.0, -1.0], "cells": [44, 44, 14], "spacing": 0.5, "conductivity": [0.026, 167.0],
        "edge": "surfaces", "h": 0.0, "ambient": 20.0,
        "faceLoads": [{"body": 1, "faces": [bottom], "power": 2.0}, {"body": 1, "faces": [top], "film": 25.0}],
    }))
    .unwrap();
    let report = serde_json::to_value(thermal::study(&[&block.brep], &ask, None, None).expect("it solves")).unwrap();
    assert_eq!(report["converged"], true, "{report}");
    assert!(report["imbalance"].as_f64().unwrap() < 1e-3, "{report}");
    let want = 20.0 + 2.0 / (25.0 * 400e-6);
    let got = report["bodies"][1]["mean"].as_f64().unwrap();
    assert!((got - want).abs() < 0.01 * (want - 20.0), "{got} for {want}: {report}");
    let faces = report["faces"].as_array().unwrap();
    assert!((faces[0]["watts"].as_f64().unwrap() - 2.0).abs() < 1e-9);
    assert!((faces[1]["watts"].as_f64().unwrap() - 2.0).abs() < 0.01 * 2.0, "{report}");
}

/// Two plates that face each other exchange σA(T₁⁴ − T₂⁴)/(1/ε₁ + 1/ε₂ − 1); and a thin sheet
/// hung between them, touching nothing, settles between the two.
#[test]
fn facing_plates_exchange_as_two_plates_do() {
    let hot = slab(0.0, 0.0, 0.0, [30.0, 30.0, 2.0]);
    let cold = slab(0.0, 0.0, 12.0, [30.0, 30.0, 2.0]);
    let ask = |solids: usize| -> thermal::Ask {
        let mut emissivity = vec![0.0, 0.8, 0.4];
        let mut conductivity = vec![0.0, 167.0, 167.0];
        let mut fixed = vec![None, Some(100.0), Some(0.0)];
        if solids == 3 {
            emissivity.push(0.8);
            conductivity.push(391.0);
            fixed.push(None);
        }
        serde_json::from_value(json!({
            "origin": [-3, -3, -3], "cells": [36, 36, 20], "spacing": 1.0, "conductivity": conductivity,
            "fixed": fixed, "edge": "insulated", "ambient": 20.0, "radiation": true, "emissivity": emissivity,
        }))
        .unwrap()
    };
    let report = serde_json::to_value(thermal::study(&[&hot.brep, &cold.brep], &ask(2), None, None).expect("it solves")).unwrap();
    let flows = report["flows"].as_array().unwrap();
    let between = flows.iter().find(|f| f[0] == 1 && f[1] == 2).expect("they see each other")[2].as_f64().unwrap();
    let want = 5.670374419e-8 * 900e-6 * (373.15f64.powi(4) - 273.15f64.powi(4)) / (1.0 / 0.8 + 1.0 / 0.4 - 1.0);
    assert!((between - want).abs() < 0.03 * want, "{between} for {want}: {report}");
    // The backs and edges of both radiate to the room besides.
    assert!(report["bodies"][1]["radiated"].as_f64().unwrap() > 0.0 && report["bodies"][2]["radiated"].as_f64().unwrap() < 0.0);

    let shield = slab(0.0, 0.0, 6.9, [30.0, 30.0, 0.2]);
    let report =
        serde_json::to_value(thermal::study(&[&hot.brep, &cold.brep, &shield.brep], &ask(3), None, None).expect("it solves")).unwrap();
    assert_eq!(report["converged"], true, "{report}");
    assert_eq!((report["bodies"][3]["thin"].as_bool(), report["bodies"][3]["unsettled"].as_u64()), (Some(true), Some(0)), "{report}");
    // With the hot plate's 0.8 on one side and 0.4 on the other it sits nearer the hot one:
    // (T⁴ − T₂⁴)·F₂ = (T₁⁴ − T⁴)·F₁, less a little for what its edge gives the room.
    let (f1, f2) = (1.0 / (1.0 / 0.8 + 1.0 / 0.8 - 1.0), 1.0 / (1.0 / 0.8 + 1.0 / 0.4 - 1.0));
    let want = ((f1 * 373.15f64.powi(4) + f2 * 273.15f64.powi(4)) / (f1 + f2)).powf(0.25) - 273.15;
    let got = report["bodies"][3]["mean"].as_f64().unwrap();
    assert!((got - want).abs() < 4.0, "{got} for {want}: {report}");
    // And it halves, or better, what crosses.
    let flows = report["flows"].as_array().unwrap();
    let through = flows.iter().find(|f| f[0] == 2 && f[1] == 3).expect("the sheet sees the cold plate")[2].as_f64().unwrap();
    assert!(-through < 0.7 * between && -through > 0.2 * between, "{through} for {between}");
}

#[test]
fn a_definition_cut_short_is_a_mistake() {
    let told = values(json!({
        "scopes": [{ "text": "depth = 4 mm +\ntwice = 2 depth\nwhole = 4 mm\n" }],
        "formulas": [{ "scope": 0, "text": "twice", "unit": "mm" }, { "scope": 0, "text": "whole", "unit": "mm" }],
    }));
    let names = &told["scopes"][0]["names"];
    assert!(names[0]["error"].is_string(), "{}", names[0]);
    assert!(names[1]["error"].is_string(), "{}", names[1]);
    assert!(names[2]["error"].is_null(), "{}", names[2]);
    assert!(told["formulas"][0]["error"].is_string(), "{}", told["formulas"][0]);
    assert_eq!(told["formulas"][1]["value"], 4.0);
}

#[test]
fn exactly_one_of_a_unit_says_so() {
    let told = values(json!({
        "scopes": [{ "text": "clearance = 1 mm\n" }, { "text": "peg = 2 mm\n", "parent": 0 }],
        "formulas": [],
    }));
    assert_eq!(told["scopes"][0]["names"][0]["value"], "1 mm");
    assert_eq!(told["scopes"][1]["inherited"], json!([{ "name": "clearance", "value": "1 mm" }]));
}

#[test]
fn a_name_is_changed_wherever_it_is_a_name() {
    let text = "# The peg diameter is what it is\npeg diameter = 5 mm\nbig peg diameter = 9 mm\nhole = peg diameter + 2 clearance => 5.2 mm\nnote = \"peg diameter\"\ntwice = 2 peg diameter # of the peg diameter\n";
    let told = values(json!({ "rename": {
        "from": "peg diameter", "to": "pin size", "texts": [text],
        "formulas": ["peg diameter / 2", "2 peg diameter + big peg diameter", "sqrt(peg diameter/1 mm)", "clearance"],
    }}));
    assert_eq!(
        told["texts"][0],
        "# The peg diameter is what it is\npin size = 5 mm\nbig peg diameter = 9 mm\nhole = pin size + 2 clearance => 5.2 mm\nnote = \"peg diameter\"\ntwice = 2 pin size # of the peg diameter\n"
    );
    assert_eq!(
        told["formulas"],
        json!(["pin size / 2", "2 pin size + big peg diameter", "sqrt(pin size/1 mm)", "clearance"])
    );

    // A column of names keeps its column, where the new name fits.
    let column = values(json!({ "rename": {
        "from": "peg diameter", "to": "stud", "texts": ["peg diameter  = 5 mm\nclearance     = 1 mm\n"],
    }}));
    assert_eq!(column["texts"][0], "stud          = 5 mm\nclearance     = 1 mm\n");
    let long = values(json!({ "rename": {
        "from": "clearance", "to": "the clearance all round", "texts": ["clearance     = 1 mm\n"],
    }}));
    assert_eq!(long["texts"][0], "the clearance all round = 1 mm\n");

    let refused = |to: &str| values_error(json!({ "rename": { "from": "peg diameter", "to": to, "texts": [text] } }));
    assert_eq!(refused("mm"), "mm is a unit or a constant of Calcium's.");
    assert_eq!(refused("plug in depth"), "plug in depth cannot be the name of a value.");
    assert_eq!(refused("2 wide"), "2 wide cannot be the name of a value.");
    assert_eq!(refused(""), "Nothing cannot be the name of a value.");
}

#[test]
fn a_number_is_written_into_a_definition_in_its_own_unit() {
    let text = "peg diameter   = 5 mm   # across\nthick = 0.2 in\nturn = -30 deg\ncount = 4\nhole = peg diameter + 1 mm\n";
    let set = |line: usize, value: f64, unit: &str| {
        values(json!({ "set": { "text": text, "line": line, "value": value, "unit": unit } }))["text"]
            .as_str()
            .unwrap()
            .split('\n')
            .nth(line)
            .unwrap()
            .to_string()
    };
    assert_eq!(set(0, 7.5, "mm"), "peg diameter   = 7.5 mm   # across");
    assert_eq!(set(1, 7.62, "mm"), "thick = 0.3 in");
    assert_eq!(set(2, 45.0, "deg"), "turn = 45 deg");
    assert_eq!(set(2, -15.0, "deg"), "turn = -15 deg");
    assert_eq!(set(3, 6.0, ""), "count = 6");
    let refused = values_error(json!({ "set": { "text": text, "line": 4, "value": 6.0, "unit": "mm" } }));
    assert_eq!(refused, "The value is not a plain number.");
    assert!(!values_error(json!({ "set": { "text": text, "line": 0, "value": 6.0, "unit": "deg" } })).is_empty());
}

#[test]
fn a_calculation_is_written_out_as_its_answer() {
    let told = values(json!({
        "scopes": [
            { "text": "peg diameter = 5 mm\nclearance = 1 mm\nhole = peg diameter + 2 clearance\ncount = 4\n" },
            { "text": "peg diameter = 25.4 mm\n", "parent": 0 },
        ],
        "shows": [
            { "scope": 0, "text": "hole" },
            { "scope": 1, "text": "hole" },
            { "scope": 1, "text": "peg diameter in inch" },
            { "scope": 0, "text": "clearance" },
            { "scope": 0, "text": "count" },
            { "scope": 0, "text": "2 hole + 1 mm" },
            { "scope": 0, "text": "peg diamter" },
            { "scope": 0, "text": "hole +" },
            { "scope": 5, "text": "hole" },
        ],
    }));
    let shows = &told["shows"];
    assert_eq!(shows[0]["text"], "7 mm");
    assert_eq!(shows[1]["text"], "27.4 mm");
    assert_eq!(shows[2]["text"], "1 inch");
    assert_eq!(shows[3]["text"], "1 mm");
    assert_eq!(shows[4]["text"], "4");
    assert_eq!(shows[5]["text"], "15 mm");
    assert_eq!(shows[6]["error"], "There is no value named peg diamter.");
    assert!(shows[7]["error"].is_string());
    assert_eq!(shows[8]["error"], "It is in no scope.");
}

#[test]
fn what_the_model_measures_is_read_and_sets_nothing() {
    let told = values(json!({
        "measured": [
            { "names": ["volume of Peg"], "text": "1963.5 mm^3" },
            { "names": ["mass of Peg"], "text": "5.3 g" },
            { "names": ["height of Plug in", "height of PlugIn"], "text": "25 mm" },
            { "names": ["mass of Plate"], "why": "Plate has no material." },
            { "names": ["volume of Peg"], "text": "1 mm^3" },
            { "names": ["mm"], "text": "1 mm" },
        ],
        "scopes": [
            { "text": "weight = mass of Peg * 9.81 m/s^2 in mN =>\ntall = 2 height of PlugIn\nheavy = mass of Plate + 1 g\nwall = 2 mm\n" },
            { "text": "volume of Peg = 7 mm^3\n", "parent": 0 },
        ],
        "formulas": [
            { "scope": 0, "text": "height of PlugIn", "unit": "mm" },
            { "scope": 0, "text": "tall + wall", "unit": "mm" },
            { "scope": 0, "text": "wall", "unit": "mm" },
            { "scope": 0, "text": "mass of Plate", "unit": "" },
            { "scope": 1, "text": "volume of Peg / 1 mm^2", "unit": "mm" },
        ],
        "shows": [
            { "scope": 0, "text": "volume of Peg in cm^3" },
            { "scope": 0, "text": "mass of Plate" },
            { "scope": 0, "text": "tall" },
            { "scope": 1, "text": "volume of Peg" },
        ],
    }));
    assert_eq!(
        told["measured"],
        json!([
            { "name": "volume of Peg", "value": "1,963.5 mm^3" },
            { "name": "mass of Peg", "value": "5.3 g" },
            { "name": "height of PlugIn", "value": "25 mm" },
            { "name": "mass of Plate", "error": "Plate has no material." },
        ])
    );
    let names = &told["scopes"][0]["names"];
    assert!(told["scopes"][0]["answers"][0]["text"].as_str().unwrap().contains("mN"), "{}", told["scopes"][0]["answers"]);
    assert_eq!(names[1]["value"], "50 mm");
    assert_eq!(names[1]["uses"], json!(["height of PlugIn"]));
    assert_eq!(names[2]["error"], "Plate has no material.");
    assert!(names[3]["error"].is_null());
    // They are not the document's, and not what a part is offered from around it.
    assert_eq!(told["scopes"][0]["inherited"], json!([]));
    assert!(!told["scopes"][1]["inherited"].as_array().unwrap().iter().any(|v| v["name"] == "mass of Peg"));

    let why = |index: usize| told["formulas"][index]["error"].as_str().unwrap_or("").to_string();
    assert_eq!(why(0), "height of PlugIn is measured from the model, and the model cannot be set by it.");
    assert_eq!(why(1), "height of PlugIn is measured from the model, and the model cannot be set by it.");
    assert_eq!(told["formulas"][2]["value"], 2.0);
    assert_eq!(why(3), "mass of Plate is measured from the model, and the model cannot be set by it.");
    // A part that says the name again has a value of its own, which may.
    assert_eq!(told["formulas"][4]["value"], 7.0);
    assert_eq!(told["scopes"][1]["names"][0]["shadows"], "measured");

    assert_eq!(told["shows"][0]["text"], "1.9635 cm^3");
    assert_eq!(told["shows"][1]["error"], "Plate has no material.");
    assert_eq!(told["shows"][2]["text"], "50 mm");
    assert_eq!(told["shows"][3]["text"], "7 mm^3");
}

/// A plate with a bore through it, as STEP another system might have written: nothing in
/// it says what its faces are called.
fn foreign_step() -> String {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[60,40,8],"name":"plate"}}"#), &[]);
    let bore = solid(
        r#"{"op":"cylinder","frame":{"o":[30,20,-1],"z":[0,0,1],"x":[1,0,0]},"radius":6,"height":10,"name":"bore"}"#,
        &[],
    );
    let cut = solid(r#"{"op":"difference"}"#, &[&plate, &bore]);
    foreign(&springrep::step::write(&cut.brep, "part").expect("it writes"))
}

/// STEP this kernel wrote, as if another had: the kernel reads its own names back from a
/// file that says the kernel wrote it.
fn foreign(text: &str) -> String {
    assert!(text.contains("'springrep'"));
    text.replacen("'springrep'", "'another'", 1)
}

/// The same file with the faces of its shell listed the other way round.
fn faces_reversed(text: &str) -> String {
    let start = text.find("CLOSED_SHELL('',(").expect("a shell") + "CLOSED_SHELL('',(".len();
    let end = start + text[start..].find(')').expect("the end of its faces");
    let mut faces: Vec<&str> = text[start..end].split(',').collect();
    assert!(faces.len() > 2);
    faces.reverse();
    format!("{}{}{}", &text[..start], faces.join(","), &text[end..])
}

/// Each face's one name, with where the face is.
fn faces_by_name(s: &DMSolid) -> std::collections::BTreeMap<String, [i64; 3]> {
    let b = &s.brep;
    b.face_ids()
        .map(|id| {
            let names = &b.face(id).names;
            assert_eq!(names.len(), 1, "{names:?}");
            let at = measure::face_centroid(b, id).to_array().map(|x| (x * 1e3).round() as i64);
            (names.first().unwrap().to_string(), at)
        })
        .collect()
}

#[test]
fn an_imports_faces_are_named_for_what_they_are_and_not_their_order() {
    let text = foreign_step();
    let read = |text: &str| run(&Op::Step { text: text.into(), name: "in".into(), piece: None }, &[]).expect("it reads");
    let (one, other) = (read(&text), read(&faces_reversed(&text)));
    let names = faces_by_name(&one);
    // Every face has a name of its own, a hash and no count.
    assert_eq!(names.len(), one.brep.face_count());
    for name in names.keys() {
        let hash = name.strip_prefix("in.face_").unwrap_or_else(|| panic!("{name}"));
        assert!(hash.len() == 12 && hash.bytes().all(|b| b.is_ascii_hexdigit()), "{name}");
    }
    // The same names, on the same faces, whichever way round the file lists them.
    assert_eq!(names, faces_by_name(&other));

    // What the faces used to be called was their place in the file, which the other file
    // gives to other faces: each old name leads to the face that had it.
    let old = |text: &str| -> Vec<(String, String)> {
        serde_json::from_value(step_face_names(text, "in").expect("it reads")).expect("pairs")
    };
    let (first, second) = (old(&text), old(&faces_reversed(&text)));
    assert_eq!(first.len(), names.len());
    for (index, (was, now)) in first.iter().enumerate() {
        assert_eq!(was, &format!("in.face_{index}"));
        assert!(names.contains_key(now));
    }
    assert_ne!(first, second);
    let mut sorted = (first.clone(), second);
    sorted.0.sort_by(|a, b| a.1.cmp(&b.1));
    sorted.1.sort_by(|a, b| a.1.cmp(&b.1));
    assert_eq!(
        sorted.0.iter().map(|pair| &pair.1).collect::<Vec<_>>(),
        sorted.1.iter().map(|pair| &pair.1).collect::<Vec<_>>()
    );

    // A face is found by its new name, and by its old one not at all: the old name is
    // never some other face's.
    let (was, now) = &first[0];
    assert_eq!(faces_named(&one.brep, &[FaceSpec::Name(now.clone())]).expect("it is there").len(), 1);
    assert!(faces_named(&one.brep, &[FaceSpec::Name(was.clone())]).is_err());
    // The same part moved is other faces.
    let moved = solid(r#"{"op":"transform","rows":[[1,0,0],[0,1,0],[0,0,1]],"t":[0,0,0.01]}"#, &[&one]);
    let written = foreign(&springrep::step::write(&moved.brep, "part").expect("it writes"));
    assert!(faces_by_name(&read(&written)).keys().all(|name| !names.contains_key(name)));
}

#[test]
fn a_writers_last_digits_do_not_change_an_imports_names() {
    // The same plate a hair off: less than any writer's rounding, far less than a micron.
    let read = |size: &str| {
        let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":{size},"name":"plate"}}"#), &[]);
        let text = foreign(&springrep::step::write(&plate.brep, "part").expect("it writes"));
        faces_by_name(&run(&Op::Step { text, name: "in".into(), piece: None }, &[]).expect("it reads"))
    };
    let (exact, off) = (read("[60,40,8]"), read("[60.00000001,39.99999999,8.00000002]"));
    assert_eq!(exact.keys().collect::<Vec<_>>(), off.keys().collect::<Vec<_>>());
}

#[test]
fn faces_alike_in_one_file_are_told_apart() {
    // One block twice in one place: every face has a twin that is the same face.
    let block = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,20,30],"name":"b"}}"#), &[]);
    let mut twice = block.brep.clone();
    twice.append(&block.brep);
    let text = foreign(&springrep::step::write(&twice, "part").expect("it writes"));
    let read = run(&Op::Step { text, name: "in".into(), piece: None }, &[]).expect("it reads");
    let names = faces_by_name(&read);
    assert_eq!(names.len(), 12);
    assert_eq!(names.keys().filter(|name| name.ends_with("_2")).count(), 6);
    for name in names.keys().filter(|name| !name.ends_with("_2")) {
        assert!(names.contains_key(&format!("{name}_2")), "{name}");
    }
}

#[test]
fn names_read_back_from_this_kernels_step_are_the_imports_own() {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[60,40,8],"name":"plate"}}"#), &[]);
    let text = springrep::step::write(&plate.brep, "part").expect("it writes");
    let back = run(&Op::Step { text: text.clone(), name: "in".into(), piece: None }, &[]).expect("it reads back");
    let before: Vec<String> = plate.brep.face_ids().map(|id| plate.brep.face(id).names.first().unwrap().to_string()).collect();
    // `plate.end` is a name of the document the file came from; here it is `in.plate.end`,
    // which a `plate` of this document's cannot be taken for.
    let names = faces_by_name(&back);
    assert_eq!(names.len(), 6);
    for name in &before {
        assert!(names.contains_key(&format!("in.{name}")), "{name} in {names:?}");
        assert_eq!(faces_named(&back.brep, &[FaceSpec::Name(format!("in.{name}"))]).expect("it is there").len(), 1);
        assert!(faces_named(&back.brep, &[FaceSpec::Name(name.clone())]).is_err());
    }
    let pairs: Vec<(String, String)> = serde_json::from_value(step_face_names(&text, "in").expect("it reads")).expect("pairs");
    assert_eq!(pairs.len(), 6);
    assert!(pairs.iter().all(|(was, now)| before.contains(was) && now == &format!("in.{was}")));
}

/// The shapes FreeCAD stores come in with a name to every face, and no two alike.
#[test]
fn stored_shapes_faces_each_have_a_name() {
    for (name, text) in [
        ("box", include_str!("../fixtures/brep/box.brp")),
        ("drilled", include_str!("../fixtures/brep/drilled.brp")),
        ("filleted", include_str!("../fixtures/brep/filleted.brp")),
        ("torus", include_str!("../fixtures/brep/torus.brp")),
        ("vase", include_str!("../fixtures/brep/vase.brp")),
    ] {
        let step = crate::brep::to_step(text, name, true).expect("it translates");
        let read = run(&Op::Step { text: step, name: name.into(), piece: None }, &[]).expect("it reads");
        let names = faces_by_name(&read);
        assert_eq!(names.len(), read.brep.face_count(), "{name}");
        assert!(names.keys().all(|n| n.len() == name.len() + ".face_".len() + 12), "{name}: {names:?}");
    }
}

/// FreeCAD's `Edge17` counts OpenCascade's edges; the same edge is found here by where it is.
#[test]
fn stored_edges_are_found_again_by_where_they_are() {
    macro_rules! sample {
        ($name:literal) => {
            include_str!(concat!("../fixtures/brep/", $name, ".brp"))
        };
    }
    // The numbers FreeCAD gave, and where it said the middle of each edge is.
    let stepped = crate::brep::edges(sample!("stepped"), true).expect("it reads");
    for (number, middle) in [(31, [4.0, 1.5, 3.0]), (33, [5.0, 2.5, 3.0]), (35, [4.0, 3.5, 3.0]), (36, [3.0, 2.5, 3.0])] {
        let line = stepped[number - 1].as_ref().expect("an edge").polyline(2).expect("a curve it evaluates");
        assert!(distance(line[1], middle) < 1e-9, "Edge{number} is at {:?}", line[1]);
    }

    // The faces of each edge of a box, as OpenCascade numbers both: Edge1 is upright between
    // the box's two near sides (Face1 at x = 0, Face3 at y = 0), Edge2 along the top (Face6) of
    // the first, Edge12 along the top at the far side (Face4).
    let faces = crate::brep::edge_faces(sample!("box")).expect("it reads");
    assert_eq!(faces.len(), 12);
    for (edge, on) in [(1, [1, 3]), (2, [1, 6]), (4, [1, 5]), (9, [3, 5]), (12, [4, 6])] {
        assert_eq!(faces[edge - 1], on, "Edge{edge}");
    }

    // A block as this kernel makes it: the four upright edges of FreeCAD's pad are four of its
    // own, each between two of its sides, and an edge the shape has not is none.
    let block = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[8,5,2],"name":"box"}}"#), &[]);
    let found = stored_edges_on(&block, sample!("slab"), &[1, 2, 5, 8, 99, 0]).expect("it looks");
    let found: Vec<Vec<usize>> = serde_json::from_value(found).unwrap();
    assert!(found[..4].iter().all(|places| places.len() == 1), "{found:?}");
    let mut places: Vec<usize> = found[..4].iter().map(|p| p[0]).collect();
    places.sort();
    places.dedup();
    assert_eq!(places.len(), 4);
    assert!(found[4].is_empty() && found[5].is_empty());
    let blended = {
        let t = topology(&block);
        let between: Vec<serde_json::Value> = places
            .iter()
            .map(|&p| {
                let faces = &t["edges"][p - 1]["faces"];
                let id = |k: usize| t["faces"][faces[k].as_u64().unwrap() as usize - 1]["id"].clone();
                json!({ "a": "", "b": "", "between": [[id(0), id(1)]] })
            })
            .collect();
        solid(&json!({ "op": "fillet", "edges": between, "radius": 1.0, "name": "round" }).to_string(), &[&block])
    };
    // What FreeCAD measures its own fillet of them at.
    assert!((volume(&blended) - 78.2832).abs() < 1e-3, "{}", volume(&blended));
    assert_eq!(info(&blended)["faces"], 10);

    // A block of another size has its edges elsewhere, and an edge found in part is not found.
    let longer = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[8,5,3],"name":"box"}}"#), &[]);
    let found: Vec<Vec<usize>> =
        serde_json::from_value(stored_edges_on(&longer, sample!("slab"), &[1, 2]).unwrap()).unwrap();
    assert!(found.iter().all(Vec::is_empty), "{found:?}");

    // A circle is one edge closed on itself, begun wherever each kernel begins it.
    let post = solid(&format!(r#"{{"op":"cylinder","frame":{WORLD},"radius":3,"height":4,"name":"post"}}"#), &[]);
    let found: Vec<Vec<usize>> =
        serde_json::from_value(stored_edges_on(&post, sample!("post"), &[3]).unwrap()).unwrap();
    assert!(!found[0].is_empty(), "the top edge of the post");
    let t = topology(&post);
    for &place in &found[0] {
        let faces = &t["edges"][place - 1]["faces"];
        let high = (0..2).any(|k| {
            t["faces"][faces[k].as_u64().unwrap() as usize - 1]["at"][2].as_f64().unwrap() > 3.99
        });
        assert!(high, "an edge of the top");
    }
}

// MARK: Sheet metal

/// An 8 × 5 plate 0.125 thick standing in the plane x = −1.075…−0.95, as
/// the flex it is taken from stands.
fn plate() -> DMSolid {
    solid(
        r#"{"op":"block","frame":{"o":[-1.075,-4,-2.5],"z":[0,0,1],"x":[1,0,0]},"size":[0.125,8,5],"name":"base"}"#,
        &[],
    )
}

fn bent(of: &DMSolid, edge: &str, rest: &str, name: &str) -> DMSolid {
    solid(&format!(r#"{{"op":"bend","edge":{edge},{rest},"name":"{name}"}}"#), &[of])
}

#[test]
fn a_flange_is_bent_round_and_back_along_the_sheet() {
    let base = plate();
    // The top edge of the outer face, turned half round away from it.
    let first = bent(
        &base,
        r#"{"a":"base.end","b":"base.u_min"}"#,
        r#""angle":-3.141592653589793,"radius":0.95,"length":5,"gap":[2.5,2.5],"extend":[2.5,2.5]"#,
        "bend",
    );
    let i = info(&first);
    let turn = std::f64::consts::PI * (1.075f64.powi(2) - 0.95f64.powi(2)) / 2.0 * 3.0;
    assert!((volume(&first) - (10.0 + turn)).abs() < 1e-6, "{}", volume(&first));
    assert_eq!(i["solids"], 1);
    for (k, (low, high)) in [(-1.075, 1.075), (-4.0, 4.0), (-2.5, 3.575)].into_iter().enumerate() {
        assert!((i["min"][k].as_f64().unwrap() - low).abs() < 1e-6, "{i}");
        assert!((i["max"][k].as_f64().unwrap() - high).abs() < 1e-6, "{i}");
    }
    assert_eq!(i["faces"], 18);

    // The next is along the end of the first's flat.
    let second = bent(
        &first,
        r#"{"a":"bend.end","b":"bend.back"}"#,
        r#""angle":-1.5707963267948966,"radius":1,"length":2,"gap":[2.5,2.5]"#,
        "tab",
    );
    let quarter = std::f64::consts::PI * (1.125f64.powi(2) - 1.0) / 4.0 * 3.0;
    assert!((volume(&second) - (10.0 + turn + quarter + 3.0 * 2.0 * 0.125)).abs() < 1e-6);

    let flat = solid(r#"{"op":"unfold","face":"bend.face","k":0.4,"name":"flat"}"#, &[&second]);
    let f = info(&flat);
    let lengths = 5.0 * 8.0 * 2.0 + 3.0 * (std::f64::consts::PI * (0.95 + 0.05) + std::f64::consts::FRAC_PI_2 * 1.05 + 2.0);
    assert!((volume(&flat) - lengths * 0.125).abs() < 1e-6, "{}", volume(&flat));
    assert_eq!(f["solids"], 1);
}

/// The message a recipe fails with.
fn refusal(recipe: &str, inputs: &[&DMSolid]) -> String {
    let breps: Vec<&Brep> = inputs.iter().map(|s| &s.brep).collect();
    match run(&op(recipe), &breps) {
        Ok(_) => panic!("{recipe} was made"),
        Err(why) => why.to_string(),
    }
}

#[test]
fn a_bend_turns_up_or_down_and_is_as_wide_as_it_is_told() {
    // A sheet 40 by 20 and 2 thick, its upper face `end`, and a wall off the
    // end of it at x = 40: a sixth of a turn up, 3 inside, 12 long.
    let sheet = solid(r#"{"op":"block","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"size":[40,20,2],"name":"base"}"#, &[]);
    let edge = r#"{"a":"base.end","b":"base.u_max"}"#;
    let ring = |width: f64, inside: f64, angle: f64| width * angle / 2.0 * ((inside + 2.0).powi(2) - inside * inside);
    let third = std::f64::consts::FRAC_PI_3;

    let up = bent(&sheet, edge, &format!(r#""angle":{third},"radius":3,"length":12"#), "wall");
    assert!((volume(&up) - (1600.0 + ring(20.0, 3.0, third) + 20.0 * 12.0 * 2.0)).abs() < 1e-6);
    let i = info(&up);
    // Up: nothing of it is below the sheet, and its top is above.
    assert!(i["min"][2].as_f64().unwrap().abs() < 1e-9 && i["max"][2].as_f64().unwrap() > 10.0, "{i}");

    // The same turned down hangs below, about a line under the sheet.
    let down = bent(&sheet, edge, &format!(r#""angle":{},"radius":3,"length":12"#, -third), "wall");
    assert!((volume(&down) - volume(&up)).abs() < 1e-6);
    let i = info(&down);
    assert!(i["min"][2].as_f64().unwrap() < -8.0 && (i["max"][2].as_f64().unwrap() - 2.0).abs() < 1e-9, "{i}");

    // A gap narrows bend and wall at that end; an extension widens the wall
    // alone, so the two ends can be told apart.
    let narrow = bent(&sheet, edge, &format!(r#""angle":{third},"radius":3,"length":12,"gap":[4,1],"extend":[0,3]"#), "wall");
    assert!((volume(&narrow) - (1600.0 + ring(15.0, 3.0, third) + 18.0 * 12.0 * 2.0)).abs() < 1e-6);
    let i = info(&narrow);
    let (low, high) = (i["min"][1].as_f64().unwrap(), i["max"][1].as_f64().unwrap());
    assert!((low.abs() < 1e-9 && (high - 22.0).abs() < 1e-9) || ((low + 2.0).abs() < 1e-9 && (high - 20.0).abs() < 1e-9), "{i}");

    // Laid flat from the sheet's upper face it is as long as the sheet, the
    // bend's arc at the K-factor's depth, and the wall.
    for (of, k) in [(&up, 0.5), (&down, 0.3)] {
        let flat = solid(&format!(r#"{{"op":"unfold","face":"base.end","k":{k},"name":"flat"}}"#), &[of]);
        let length = 40.0 + (3.0 + k * 2.0) * third + 12.0;
        assert!((volume(&flat) - length * 20.0 * 2.0).abs() < 1e-6, "{}", volume(&flat));
        let f = info(&flat);
        assert_eq!(f["faces"], 6, "{f}");
        assert!((f["max"][0].as_f64().unwrap() - length).abs() < 1e-9, "{f}");
        assert!(f["min"][2].as_f64().unwrap().abs() < 1e-9 && (f["max"][2].as_f64().unwrap() - 2.0).abs() < 1e-9, "{f}");
    }
}

#[test]
fn walls_on_two_edges_that_meet_are_each_as_thick_as_the_sheet() {
    // A wall up off the end at x = 40, and then one off the side at y = 0.
    // The first's side is flush with that side of the sheet, and joined to
    // it is one face, which reaches as far up as the wall does; the second
    // is still as thick as the sheet, not as tall as the first.
    let sheet = solid(r#"{"op":"block","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"size":[40,20,2],"name":"base"}"#, &[]);
    let rest = r#""angle":1.5707963267948966,"radius":3,"length":12"#;
    let end = bent(&sheet, r#"{"a":"base.end","b":"base.u_max"}"#, rest, "end");
    let side = bent(&end, r#"{"a":"base.end","b":"base.v_min"}"#, rest, "side");
    let wall = |width: f64| width * std::f64::consts::FRAC_PI_4 * (5.0f64.powi(2) - 3.0f64.powi(2)) + width * 12.0 * 2.0;
    assert!((volume(&end) - (1600.0 + wall(20.0))).abs() < 1e-6, "{}", volume(&end));
    assert!((volume(&side) - (1600.0 + wall(20.0) + wall(40.0))).abs() < 1e-6, "{}", volume(&side));
    let i = info(&side);
    assert!((i["min"][1].as_f64().unwrap() + 5.0).abs() < 1e-9 && (i["max"][2].as_f64().unwrap() - 17.0).abs() < 1e-9, "{i}");
}

#[test]
fn what_is_not_a_sheets_edge_or_face_is_refused() {
    let sheet = solid(r#"{"op":"block","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"size":[40,20,2],"name":"base"}"#, &[]);
    let rest = r#""angle":1,"radius":3,"length":12"#;
    // No such edge: the two faces are opposite.
    let none = refusal(&format!(r#"{{"op":"bend","edge":{{"a":"base.end","b":"base.start"}},{rest},"name":"w"}}"#), &[&sheet]);
    assert!(!none.is_empty());
    // A bend whose inside is less than nothing.
    let inverted = refusal(
        r#"{"op":"bend","edge":{"a":"base.end","b":"base.u_max"},"angle":1,"radius":-1,"length":12,"name":"w"}"#,
        &[&sheet],
    );
    assert!(inverted.contains("radius"), "{inverted}");
    // A wall measured to a sharp it has none of, or shorter than its bend.
    let folded = refusal(
        r#"{"op":"bend","edge":{"a":"base.end","b":"base.u_max"},"angle":3.141592653589793,"radius":1,"length":12,"length_to":"outer_sharp","name":"w"}"#,
        &[&sheet],
    );
    assert!(folded.contains("sharp"), "{folded}");
    let short = refusal(
        r#"{"op":"bend","edge":{"a":"base.end","b":"base.u_max"},"angle":1.5707963267948966,"radius":3,"length":4,"length_to":"tangent","name":"w"}"#,
        &[&sheet],
    );
    assert!(short.contains("shorter"), "{short}");
    // Gaps that leave nothing of the edge.
    let gone = refusal(
        &format!(r#"{{"op":"bend","edge":{{"a":"base.end","b":"base.u_max"}},{rest},"gap":[12,9],"name":"w"}}"#),
        &[&sheet],
    );
    assert!(!gone.is_empty());
    // A round face is not one to lay a sheet flat from.
    let wall = bent(&sheet, r#"{"a":"base.end","b":"base.u_max"}"#, rest, "w");
    let round = refusal(r#"{"op":"unfold","face":"w.bendFace","k":0.4,"name":"flat"}"#, &[&wall]);
    assert!(!round.is_empty());
    // Nor is a ball a sheet.
    let ball = solid(r#"{"op":"sphere","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"radius":5,"name":"ball"}"#, &[]);
    assert!(!refusal(r#"{"op":"unfold","face":"ball.face","k":0.4,"name":"flat"}"#, &[&ball]).is_empty());
}

/// The sheet the tests of where a wall stands bend: 40 by 20 and 2 thick,
/// its upper face `end`, and the edge off the end of it at x = 40.
fn sheet_40_by_20() -> DMSolid {
    solid(r#"{"op":"block","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"size":[40,20,2],"name":"base"}"#, &[])
}

const SLAB_END: &str = r#"{"a":"base.end","b":"base.u_max"}"#;

/// Of a bend `width` wide of the slab's sheet: a part of a ring turned
/// through `angle` about a line `inside` from its inner face.
fn ring(width: f64, inside: f64, angle: f64) -> f64 {
    width * angle / 2.0 * ((inside + 2.0).powi(2) - inside * inside)
}

fn bounds(of: &DMSolid) -> [[f64; 3]; 2] {
    let i = info(of);
    let at = |k: &str, j: usize| i[k][j].as_f64().unwrap();
    [[at("min", 0), at("min", 1), at("min", 2)], [at("max", 0), at("max", 1), at("max", 2)]]
}

#[test]
fn a_wall_is_set_back_from_its_edge_or_out_past_it() {
    let sheet = sheet_40_by_20();
    let right = std::f64::consts::FRAC_PI_2;
    let wall = |rest: &str| bent(&sheet, SLAB_END, &format!(r#""angle":{right},"radius":3,"length":12,{rest}"#), "wall");
    let outside = 1600.0 + ring(20.0, 3.0, right) + 20.0 * 12.0 * 2.0;

    // Set in by the thickness and the radius, the sheet is that much
    // shorter and the wall's outer face is where the edge was.
    let inside = wall(r#""position":"inside""#);
    assert!((volume(&inside) - (outside - 20.0 * 2.0 * 5.0)).abs() < 1e-6, "{}", volume(&inside));
    let [low, high] = bounds(&inside);
    assert!(low[0].abs() < 1e-9 && (high[0] - 40.0).abs() < 1e-9 && (high[2] - 17.0).abs() < 1e-9, "{low:?} {high:?}");

    // Set in by the radius, its inner face is.
    let thickness = wall(r#""position":"thickness_outside""#);
    assert!((volume(&thickness) - (outside - 20.0 * 2.0 * 3.0)).abs() < 1e-6);
    assert!((bounds(&thickness)[1][0] - 42.0).abs() < 1e-9);

    // Set out, a strip as wide as the bend is added first; set back by
    // an offset, as much is cut away beside the gaps.
    let ahead = wall(r#""position":"offset","offset":2,"gap":[4,1]"#);
    let narrow = 1600.0 + ring(15.0, 3.0, right) + 15.0 * 12.0 * 2.0;
    assert!((volume(&ahead) - (narrow + 15.0 * 2.0 * 2.0)).abs() < 1e-6, "{}", volume(&ahead));
    assert!((bounds(&ahead)[1][0] - 47.0).abs() < 1e-9);
    let back = wall(r#""position":"offset","offset":-2,"gap":[4,1]"#);
    assert!((volume(&back) - (narrow - 15.0 * 2.0 * 2.0)).abs() < 1e-6, "{}", volume(&back));
    let [low, high] = bounds(&back);
    assert!((high[0] - 43.0).abs() < 1e-9 && low[1].abs() < 1e-9 && (high[1] - 20.0).abs() < 1e-9, "{low:?} {high:?}");
    // The cut leaves sides beside the bend, and the end is still `end`.
    let faces = topology(&back)["faces"].as_array().unwrap().iter().flat_map(|f| {
        f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()).collect::<Vec<_>>()
    }).collect::<Vec<_>>();
    for name in ["wall.notchSide1", "wall.notchSide2", "wall.end", "wall.bendFace"] {
        assert!(faces.iter().any(|f| f == name), "{name} in {faces:?}");
    }

    // Laid flat, each is as long as the sheet that is left, the bend and the wall.
    for (of, sheet_length) in [(&inside, 35.0), (&thickness, 37.0)] {
        let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[of]);
        let length = sheet_length + (3.0 + 1.0) * right + 12.0;
        assert!((volume(&flat) - length * 20.0 * 2.0).abs() < 1e-6, "{}", volume(&flat));
    }
    let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[&ahead]);
    let laid = 1600.0 + 15.0 * (2.0 + 4.0 * right + 12.0) * 2.0;
    assert!((volume(&flat) - laid).abs() < 1e-6, "{}", volume(&flat));
    let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[&back]);
    let laid = 1600.0 + 15.0 * (-2.0 + 4.0 * right + 12.0) * 2.0;
    assert!((volume(&flat) - laid).abs() < 1e-6, "{}", volume(&flat));
}

#[test]
fn a_walls_length_is_measured_to_what_it_is_told() {
    let sheet = sheet_40_by_20();
    let (r, t) = (3.0, 2.0);
    // The length of the flat of a wall turned through `angle`, its length
    // 12 measured to `to`.
    let flat = |angle: f64, to: &str| {
        let made = bent(&sheet, SLAB_END, &format!(r#""angle":{angle},"radius":{r},"length":12,"length_to":"{to}""#), "wall");
        (volume(&made) - 1600.0 - ring(20.0, r, angle)) / 20.0 / t
    };
    let third = std::f64::consts::FRAC_PI_3;
    let right = std::f64::consts::FRAC_PI_2;
    let half = |a: f64| (a / 2.0).tan();
    for (angle, to, leg) in [
        (third, "leg", 12.0),
        (third, "outer_sharp", 12.0 - (r + t) * half(third)),
        (third, "inner_sharp", 12.0 - r * half(third)),
        // Under a right angle the tangent is the outer sharp; from one on,
        // the radius and the thickness.
        (third, "tangent", 12.0 - (r + t) * half(third)),
        (right, "tangent", 12.0 - (r + t)),
        (2.0 * third, "tangent", 12.0 - (r + t)),
        (right, "outer_sharp", 12.0 - (r + t)),
        (2.0 * third, "inner_sharp", 12.0 - r * half(2.0 * third)),
    ] {
        assert!((flat(angle, to) - leg).abs() < 1e-6, "{to} at {angle}: {} for {leg}", flat(angle, to));
    }
}

#[test]
fn a_bend_with_no_radius_is_a_wedge_as_round_as_the_sheet_is_thick() {
    let sheet = sheet_40_by_20();
    let right = std::f64::consts::FRAC_PI_2;
    // Up: the wall's inner face is flush with the sheet's end, and the
    // outside of the bend is a quarter round the thickness's radius.
    let up = bent(&sheet, SLAB_END, &format!(r#""angle":{right},"radius":0,"length":12"#), "wall");
    let wedge = |angle: f64| 20.0 * angle / 2.0 * 4.0;
    assert!((volume(&up) - (1600.0 + wedge(right) + 20.0 * 12.0 * 2.0)).abs() < 1e-6, "{}", volume(&up));
    let [low, high] = bounds(&up);
    assert!(low[2].abs() < 1e-9 && (high[0] - 42.0).abs() < 1e-9 && (high[2] - 14.0).abs() < 1e-9, "{low:?} {high:?}");
    let t = topology(&up);
    let names = |t: &serde_json::Value| -> Vec<String> {
        t["faces"].as_array().unwrap().iter()
            .flat_map(|f| f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()).collect::<Vec<_>>())
            .collect()
    };
    for name in ["wall.bendBack", "wall.bendSide1", "wall.bendSide2", "wall.face", "wall.end"] {
        assert!(names(&t).iter().any(|f| f == name), "{name} in {:?}", names(&t));
    }
    assert!(!names(&t).iter().any(|f| f == "wall.bendFace"));

    // Down, the point is on the face behind.
    let down = bent(&sheet, SLAB_END, &format!(r#""angle":{},"radius":0,"length":12"#, -right), "wall");
    assert!((volume(&down) - volume(&up)).abs() < 1e-6);
    let [low, high] = bounds(&down);
    assert!((low[2] + 12.0).abs() < 1e-9 && (high[0] - 42.0).abs() < 1e-9 && (high[2] - 2.0).abs() < 1e-9, "{low:?} {high:?}");

    // Set in by the thickness, the outside of a right-angled wall is
    // where the edge was. A sharp bend of another angle is a sector.
    let inside = bent(&sheet, SLAB_END, &format!(r#""angle":{right},"radius":0,"length":12,"position":"inside""#), "wall");
    assert!((volume(&inside) - (1600.0 - 80.0 + wedge(right) + 20.0 * 12.0 * 2.0)).abs() < 1e-6, "{} {:?}", volume(&inside), bounds(&inside));
    assert!((bounds(&inside)[1][0] - 40.0).abs() < 1e-9);
    let third = std::f64::consts::FRAC_PI_3;
    let slant = bent(&sheet, SLAB_END, &format!(r#""angle":{third},"radius":0,"length":12"#), "wall");
    assert!((volume(&slant) - (1600.0 + wedge(third) + 20.0 * 12.0 * 2.0)).abs() < 1e-6, "{}", volume(&slant));

    // Laid flat from the inside the walk turns the sharp corner, and from
    // the outside the round: either way the bend is as long as its neutral
    // line, k of the thickness from the inside's line.
    for (of, face, angle, sheet_length) in [
        (&up, "base.end", right, 40.0),
        (&up, "base.start", right, 40.0),
        (&down, "base.end", right, 40.0),
        (&down, "base.start", right, 40.0),
        (&slant, "base.end", third, 40.0),
        (&inside, "base.end", right, 38.0),
    ] {
        for k in [0.0, 0.4] {
            let flat = solid(&format!(r#"{{"op":"unfold","face":"{face}","k":{k},"name":"flat"}}"#), &[of]);
            let length = sheet_length + k * 2.0 * angle + 12.0;
            assert!((volume(&flat) - length * 20.0 * 2.0).abs() < 1e-6, "{face} k {k}: {} for {}", volume(&flat), length * 40.0);
            let f = info(&flat);
            assert_eq!(f["solids"], 1, "{f}");
            assert!((f["max"][0].as_f64().unwrap() - f["min"][0].as_f64().unwrap() - length).abs() < 1e-9, "{f}");
        }
    }
}

/// The names of the faces of `of`.
fn face_names(of: &DMSolid) -> Vec<String> {
    topology(of)["faces"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|f| f["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()).collect::<Vec<_>>())
        .collect()
}

#[test]
fn a_relief_is_cut_beside_each_end_of_a_bend_whose_gap_is_wide_enough() {
    let sheet = sheet_40_by_20();
    let right = std::f64::consts::FRAC_PI_2;
    let wall = |rest: &str| bent(&sheet, SLAB_END, &format!(r#""angle":{right},"radius":3,"length":12,"gap":[4,1],{rest}"#), "wall");
    // The bend and the wall are 15 wide: end 1, at y = 20, is 4 in and
    // end 2 is 1 in.
    let plain = 1600.0 + ring(15.0, 3.0, right) + 15.0 * 12.0 * 2.0;

    // Square, 1.5 wide and 2.5 deep, cut only where the gap is more than 2:
    // beside end 1, from y = 16 to 17.5, back from the edge to x = 37.5.
    let square = wall(r#""relief":{"width":1.5,"depth":2.5,"least_gap":2}"#);
    assert!((volume(&square) - (plain - 1.5 * 2.5 * 2.0)).abs() < 1e-6, "{}", volume(&square));
    let names = face_names(&square);
    for name in ["wall.relief1Side1", "wall.relief1Side2", "wall.relief1End"] {
        assert!(names.iter().any(|f| f == name), "{name} in {names:?}");
    }
    assert!(!names.iter().any(|f| f.starts_with("wall.relief2")), "{names:?}");
    // With a least gap under 1, at both ends; at end 2 it is wider than
    // the gap, and cuts the sheet only as far as the sheet goes.
    let both = wall(r#""relief":{"width":1.5,"depth":2.5,"least_gap":0.5}"#);
    assert!((volume(&both) - (plain - (1.5 + 1.0) * 2.5 * 2.0)).abs() < 1e-6, "{}", volume(&both));
    // None where it has no width, or the gaps are no wider than the least.
    for rest in [r#""relief":{"width":0,"depth":2.5,"least_gap":0.5}"#, r#""relief":{"width":1.5,"depth":2.5,"least_gap":4}"#] {
        assert!((volume(&wall(rest)) - plain).abs() < 1e-6, "{rest}");
    }

    // Round and deep enough, its end is a half circle as wide as it is.
    let round = wall(r#""relief":{"shape":"round","width":2,"depth":3,"least_gap":2}"#);
    let deep = 2.0 * 2.0 + std::f64::consts::PI / 2.0;
    assert!((volume(&round) - (plain - deep * 2.0)).abs() < 1e-6, "{}", volume(&round));
    // Too shallow for one, it is the arc through its corners and as deep.
    let shallow = wall(r#""relief":{"shape":"round","width":2,"depth":0.5,"least_gap":2}"#);
    let (r, h): (f64, f64) = ((1.0 + 0.25) / (2.0 * 0.5), 0.5);
    let segment = r * r * ((r - h) / r).acos() - (r - h) * (2.0 * r * h - h * h).sqrt();
    assert!((volume(&shallow) - (plain - segment * 2.0)).abs() < 1e-6, "{}", volume(&shallow));
    // Sized by a factor, it is that many times the thickness each way.
    let factored = wall(r#""relief":{"width":9,"depth":9,"factor":0.7,"least_gap":2}"#);
    assert!((volume(&factored) - (plain - 1.4 * 1.4 * 2.0)).abs() < 1e-6, "{}", volume(&factored));

    // Set in by the thickness and the radius, the sheet is cut back past
    // each end of the bend by the relief's width, never further than the
    // gap (to y = 17.5 and to the corner at y = 0), and the relief runs on
    // from where the bend starts.
    let inside = wall(r#""position":"inside","relief":{"width":1.5,"depth":2.5,"least_gap":2}"#);
    let inside_plain = 1600.0 + ring(15.0, 3.0, right) + 15.0 * 12.0 * 2.0;
    let wanted = inside_plain - 17.5 * 5.0 * 2.0 - 1.5 * 2.5 * 2.0;
    assert!((volume(&inside) - wanted).abs() < 1e-6, "{} for {wanted}", volume(&inside));
    // Extended at end 1, the cut reaches the end of the edge there.
    let extended = wall(r#""position":"inside","extend":[2,0],"relief":{"width":1.5,"depth":2.5,"least_gap":2}"#);
    let wanted = inside_plain + 2.0 * 12.0 * 2.0 - 20.0 * 5.0 * 2.0 - 1.5 * 2.5 * 2.0;
    assert!((volume(&extended) - wanted).abs() < 1e-6, "{} for {wanted}", volume(&extended));
    // With no relief to be wide, it is cut over the bend alone, as before.
    let bare = wall(r#""position":"inside""#);
    assert!((volume(&bare) - (inside_plain - 15.0 * 5.0 * 2.0)).abs() < 1e-6, "{}", volume(&bare));

    // Laid flat, what was cut for a relief is cut from the flat sheet.
    for (of, cut) in [(&square, 1.5 * 2.5), (&both, (1.5 + 1.0) * 2.5), (&round, deep), (&shallow, segment)] {
        let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[of]);
        let laid = 1600.0 + 15.0 * (4.0 * right + 12.0) * 2.0 - cut * 2.0;
        assert!((volume(&flat) - laid).abs() < 1e-6, "{} for {laid}", volume(&flat));
        assert_eq!(info(&flat)["solids"], 1);
    }
    let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[&inside]);
    let laid = 1600.0 - 17.5 * 5.0 * 2.0 - 1.5 * 2.5 * 2.0 + 15.0 * (4.0 * right + 12.0) * 2.0;
    assert!((volume(&flat) - laid).abs() < 1e-6, "{} for {laid}", volume(&flat));
}

#[test]
fn a_walls_ends_are_mitered_and_its_bend_left_square() {
    let sheet = sheet_40_by_20();
    let right = std::f64::consts::FRAC_PI_2;
    let degrees = |d: f64| d.to_radians();
    let wall = |rest: &str| bent(&sheet, SLAB_END, &format!(r#""angle":{right},"radius":3,"length":12,{rest}"#), "wall");
    let bend = ring(20.0, 3.0, right);

    // Turned in 30° at end 1 (y = 20), the flat narrows from 20 at the bend
    // to 20 − 12 tan 30° at its end; it still stands as wide as the bend.
    let one = wall(&format!(r#""miter":[{},0]"#, degrees(30.0)));
    let flat_one = 20.0 * 12.0 - 12.0 * 12.0 * degrees(30.0).tan() / 2.0;
    assert!((volume(&one) - (1600.0 + bend + flat_one * 2.0)).abs() < 1e-6, "{}", volume(&one));
    let [low, high] = bounds(&one);
    assert!(low[1].abs() < 1e-9 && (high[1] - 20.0).abs() < 1e-9 && (high[2] - 17.0).abs() < 1e-9, "{low:?} {high:?}");
    let names = face_names(&one);
    for name in ["wall.end", "wall.side1", "wall.side2", "wall.face", "wall.back", "wall.bendFace"] {
        assert!(names.iter().any(|f| f == name), "{name} in {names:?}");
    }
    // Turned out at end 1, it widens past y = 20: the ends are numbered as
    // the gaps are.
    let out = wall(&format!(r#""miter":[{},0]"#, degrees(-20.0)));
    assert!((bounds(&out)[1][1] - (20.0 + 12.0 * degrees(20.0).tan())).abs() < 1e-9, "{:?}", bounds(&out));
    // Mitered at both ends and extended, each from its own corner.
    let two = wall(&format!(r#""miter":[{},{}],"extend":[1,1]"#, degrees(30.0), degrees(10.0)));
    let flat_two = 22.0 * 12.0 - 12.0 * 12.0 * (degrees(30.0).tan() + degrees(10.0).tan()) / 2.0;
    assert!((volume(&two) - (1600.0 + bend + flat_two * 2.0)).abs() < 1e-6, "{}", volume(&two));
    // So far in that its ends meet, it is the triangle they make, and has
    // no end to bend from.
    let point = wall(&format!(r#""miter":[{0},{0}]"#, degrees(60.0)));
    let height = 20.0 / (2.0 * degrees(60.0).tan());
    assert!((volume(&point) - (1600.0 + bend + 20.0 * height)).abs() < 1e-6, "{}", volume(&point));
    assert!((bounds(&point)[1][2] - (5.0 + height)).abs() < 1e-9, "{:?}", bounds(&point));
    assert!(!face_names(&point).iter().any(|f| f == "wall.end"));
    // Not past 80° from square.
    let much = refusal(
        &format!(r#"{{"op":"bend","edge":{SLAB_END},"angle":{right},"radius":3,"length":12,"miter":[{},0],"name":"w"}}"#, degrees(85.0)),
        &[&sheet],
    );
    assert!(much.contains("80"), "{much}");

    // A wall goes on from a mitered wall's end.
    let lip = bent(&one, r#"{"a":"wall.end","b":"wall.back"}"#, r#""angle":-1.5707963267948966,"radius":1,"length":3"#, "lip");
    let top = 20.0 - 12.0 * degrees(30.0).tan();
    let lip_volume = top * std::f64::consts::FRAC_PI_4 * (3.0f64.powi(2) - 1.0) + top * 3.0 * 2.0;
    assert!((volume(&lip) - volume(&one) - lip_volume).abs() < 1e-6, "{}", volume(&lip) - volume(&one));

    // Laid flat, the flat of the wall is mitered as it was.
    for (of, flat_area, reach) in [(&one, flat_one, 12.0), (&two, flat_two, 12.0), (&point, 20.0 * height / 2.0, height)] {
        let flat = solid(r#"{"op":"unfold","face":"base.end","k":0.5,"name":"flat"}"#, &[of]);
        let laid = 1600.0 + 20.0 * 4.0 * right * 2.0 + flat_area * 2.0;
        assert!((volume(&flat) - laid).abs() < 1e-6, "{} for {laid}", volume(&flat));
        let f = info(&flat);
        assert_eq!(f["solids"], 1, "{f}");
        assert!((f["max"][0].as_f64().unwrap() - (40.0 + 4.0 * right + reach)).abs() < 1e-9, "{f}");
    }
}

#[test]
fn freecads_numbered_corners_edges_and_faces_are_found_in_a_shape_file() {
    let close = |a: [f64; 3], b: [f64; 3]| (0..3).all(|k| (a[k] - b[k]).abs() < 1e-4);
    // Whether `found` is the points `wanted`, in any order.
    let same = |found: &[[f64; 3]], wanted: &[[f64; 3]]| {
        found.len() == wanted.len() && wanted.iter().all(|w| found.iter().any(|f| close(*f, *w)))
    };
    let at = |text: &str, element: &str| -> Vec<[f64; 3]> {
        crate::brep::element(text, element, true).expect(element)
    };
    // Where FreeCAD has each of these, in the same files.
    let boxed = include_str!("../fixtures/brep/box.brp");
    assert!(same(&at(boxed, "Edge1"), &[[0.0, 0.0, 0.0], [0.0, 0.0, 30.0]]));
    assert!(same(&at(boxed, "Edge7"), &[[10.0, 20.0, 0.0], [10.0, 20.0, 30.0]]));
    assert!(same(&at(boxed, "Edge12"), &[[0.0, 20.0, 30.0], [10.0, 20.0, 30.0]]));
    assert!(same(&at(boxed, "Face1"), &[[0.0, 0.0, 0.0], [0.0, 0.0, 30.0], [0.0, 20.0, 0.0], [0.0, 20.0, 30.0]]));
    assert!(same(&at(boxed, "Face6"), &[[0.0, 0.0, 30.0], [0.0, 20.0, 30.0], [10.0, 0.0, 30.0], [10.0, 20.0, 30.0]]));
    assert!(crate::brep::element(boxed, "Edge13", true).is_err());
    assert!(crate::brep::element(boxed, "Face7", true).is_err());
    // Corners too, which a sketch's external geometry can name.
    assert!(same(&at(boxed, "Vertex1"), &[[0.0, 0.0, 30.0]]));
    assert!(same(&at(boxed, "Vertex2"), &[[0.0, 0.0, 0.0]]));
    assert!(same(&at(boxed, "Vertex7"), &[[10.0, 20.0, 30.0]]));
    assert!(same(&at(boxed, "Vertex8"), &[[10.0, 20.0, 0.0]]));
    assert!(crate::brep::element(boxed, "Vertex9", true).is_err());
    assert!(crate::brep::element(boxed, "Wire1", true).is_err());

    // A box with a hole through it counts its edges in another order.
    let drilled = include_str!("../fixtures/brep/drilled.brp");
    assert!(same(&at(drilled, "Edge7"), &[[10.0, 0.0, 30.0], [0.0, 0.0, 30.0]]));
    assert!(same(&at(drilled, "Edge12"), &[[10.0, 20.0, 30.0], [10.0, 20.0, 0.0]]));
    assert!(same(&at(drilled, "Face6"), &[[10.0, 0.0, 0.0], [10.0, 0.0, 30.0], [10.0, 20.0, 0.0], [10.0, 20.0, 30.0]]));

    // And one that has been moved is found where it was moved to.
    let moved = include_str!("../fixtures/brep/movedbox.brp");
    assert!(same(&at(moved, "Edge1"), &[[3.0, 4.0, 5.0], [21.3712, -14.3712, 20.0]]));
    assert!(same(&at(moved, "Edge12"), &[[26.3712, 0.6288, 32.2474], [33.8712, 3.1288, 26.1237]]));
}

/// Looks in a shape file outside the repository for where FreeCAD's numbered
/// edges and faces are: `BREP_FILE=… BREP_ELEMENTS=Edge4,Face2 cargo test
/// --release brep_elements -- --ignored --nocapture`.
#[test]
#[ignore]
fn brep_elements_are_where() {
    let text = std::fs::read_to_string(std::env::var("BREP_FILE").expect("BREP_FILE")).expect("it reads");
    for element in std::env::var("BREP_ELEMENTS").expect("BREP_ELEMENTS").split(',') {
        println!("{element} {:?}", crate::brep::element(&text, element, true));
    }
}

/// `brep` written as one part of `color`, as another system might write it.
fn colored_step(brep: &Brep, color: Option<[f64; 3]>) -> String {
    let parts = [step::Part::new("part", brep, color)];
    let uses = [step::Instance::new("part", 0, Transform::IDENTITY)];
    foreign(&springrep::step::write_assembly("part", &parts, &uses).expect("it writes"))
}

/// `text` with the faces whose ids `faces` gives colored `color` each, as STEP gives a face a
/// color of its own.
fn faces_colored(text: &str, faces: &[u64], color: [f64; 3]) -> String {
    let next = text
        .match_indices('#')
        .filter_map(|(at, _)| text[at + 1..].split(|c: char| !c.is_ascii_digit()).next()?.parse::<u64>().ok())
        .max()
        .expect("entities")
        + 1;
    let [r, g, b] = color;
    let mut added = vec![
        format!("#{next}=COLOUR_RGB('',{r:?},{g:?},{b:?});"),
        format!("#{}=FILL_AREA_STYLE_COLOUR('',#{next});", next + 1),
        format!("#{}=FILL_AREA_STYLE('',(#{}));", next + 2, next + 1),
        format!("#{}=SURFACE_STYLE_FILL_AREA(#{});", next + 3, next + 2),
        format!("#{}=SURFACE_SIDE_STYLE('',(#{}));", next + 4, next + 3),
        format!("#{}=SURFACE_STYLE_USAGE(.BOTH.,#{});", next + 5, next + 4),
        format!("#{}=PRESENTATION_STYLE_ASSIGNMENT((#{}));", next + 6, next + 5),
    ];
    for (k, face) in faces.iter().enumerate() {
        added.push(format!("#{}=STYLED_ITEM('',(#{}),#{face});", next + 7 + k as u64, next + 6));
    }
    let end = text.rfind("ENDSEC;").expect("a data section");
    format!("{}{}\n{}", &text[..end], added.join("\n"), &text[end..])
}

/// The ids of the faces of `text` that lie on the plane through `z` square to Z.
fn faces_at(text: &str, z: f64) -> Vec<u64> {
    let entity = |id: u64| -> &str {
        let at = text.find(&format!("\n#{id}=")).expect("the entity") + 1;
        let body = &text[at..];
        &body[..body.find(";\n").expect("its end")]
    };
    let refs = |body: &str| -> Vec<u64> {
        body.split('#').skip(1).filter_map(|r| r.split(|c: char| !c.is_ascii_digit()).next()?.parse().ok()).collect()
    };
    let mut out = Vec::new();
    for line in text.lines().filter(|l| l.contains("=ADVANCED_FACE(")) {
        let id: u64 = line[1..line.find('=').unwrap()].parse().unwrap();
        let surface = entity(*refs(line).last().unwrap());
        if !surface.contains("=PLANE(") {
            continue;
        }
        let axis = entity(refs(surface)[1]);
        let origin = entity(refs(axis)[1]);
        let normal = entity(refs(axis)[2]);
        let numbers = |body: &str| -> Vec<f64> {
            let inner = &body[body.rfind('(').unwrap() + 1..body.find(')').unwrap()];
            inner.split(',').map(|x| x.trim().parse().unwrap()).collect()
        };
        let (p, n) = (numbers(origin), numbers(normal));
        if (p[2] - z).abs() < 1e-9 && n[0].abs() < 1e-9 && n[1].abs() < 1e-9 {
            out.push(id);
        }
    }
    out
}

fn color_of(s: &DMSolid) -> Option<[f64; 3]> {
    serde_json::from_value(info(s)["color"].clone()).expect("a color or null")
}

fn read(text: &str) -> DMSolid {
    run(&Op::Step { text: text.into(), name: "in".into(), piece: None }, &[]).expect("it reads")
}

const BLUE: [f64; 3] = [0.2, 0.4, 0.8];
const RED: [f64; 3] = [0.9, 0.1, 0.1];

#[test]
fn a_step_solid_comes_in_its_color() {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[40,30,5],"name":"plate"}}"#), &[]);
    assert_eq!(color_of(&read(&colored_step(&plate.brep, Some(BLUE)))), Some(BLUE));
    assert_eq!(info(&read(&colored_step(&plate.brep, None)))["color"], serde_json::Value::Null);
    // Only a STEP file has a color to give.
    assert_eq!(info(&plate)["color"], serde_json::Value::Null);
}

#[test]
fn a_step_solid_whose_faces_are_all_one_color_is_that_color() {
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[40,30,5],"name":"plate"}}"#), &[]);
    let text = colored_step(&plate.brep, None);
    let faces: Vec<u64> = text
        .lines()
        .filter(|l| l.contains("=ADVANCED_FACE("))
        .map(|l| l[1..l.find('=').unwrap()].parse().unwrap())
        .collect();
    assert_eq!(faces.len(), 6);
    assert_eq!(color_of(&read(&faces_colored(&text, &faces, RED))), Some(RED));
}

#[test]
fn a_step_solid_is_the_color_that_covers_most_of_it() {
    // Top 1200 mm², the rest 1900.
    let plate = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[40,30,5],"name":"plate"}}"#), &[]);
    let blue = colored_step(&plate.brep, Some(BLUE));
    let top = faces_at(&blue, 5.0);
    assert_eq!(top.len(), 1);
    assert_eq!(color_of(&read(&faces_colored(&blue, &top, RED))), Some(BLUE));
    // Top and bottom 2400 mm² between them: the faces' own color covers more than the solid's.
    let both = [top.clone(), faces_at(&blue, 0.0)].concat();
    assert_eq!(color_of(&read(&faces_colored(&blue, &both, RED))), Some(RED));
    // One face picked out on a part the file leaves uncolored: most of it has no color.
    let plain = colored_step(&plate.brep, None);
    assert_eq!(color_of(&read(&faces_colored(&plain, &faces_at(&plain, 5.0), RED))), None);
}

#[test]
fn several_step_solids_are_the_color_of_most_of_them() {
    let big = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[40,30,5],"name":"big"}}"#), &[]);
    let small = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[5,5,5],"name":"small"}}"#), &[]);
    let parts = [step::Part::new("small", &small.brep, Some(RED)), step::Part::new("big", &big.brep, Some(BLUE))];
    let apart = |x: f64| step::Instance::new("use", 0, Transform::translation(Vec3::new(x, 0.0, 0.0)));
    let uses = [apart(50.0), apart(60.0), step::Instance::new("big", 1, Transform::IDENTITY)];
    let text = foreign(&springrep::step::write_assembly("pair", &parts, &uses).expect("it writes"));
    let both = read(&text);
    assert_eq!(info(&both)["solids"], 3);
    // Two small blocks, 300 mm², and a big one, 3100.
    assert_eq!(color_of(&both), Some(BLUE));
}

#[test]
fn colors_freecad_writes_are_read() {
    // A plate 3100 mm², blue as a solid with a red top of 1200, and a yellow peg of 471, its
    // edges drawn near black: see Tests/Fixtures/colours.py.
    let text = include_str!("../../Tests/Fixtures/Colours.step");
    let both = read(text);
    assert_eq!(info(&both)["solids"], 2);
    assert_eq!(color_of(&both), Some(BLUE));
    // What springrep reads of it: the plate's color as a solid and not its edges', and the
    // faces given colors of their own.
    let import = springrep::step::read(text.as_bytes(), "in").expect("it reads");
    let solids: Vec<Option<[f64; 3]>> = import.bodies.iter().map(|b| b.colour).collect();
    assert_eq!(solids, [Some(BLUE), None]);
    let mut faces: Vec<[f64; 3]> = import.face_colours.iter().map(|x| x.1).collect();
    faces.sort_by(|a, b| a.partial_cmp(b).unwrap());
    assert_eq!(faces, [[0.9, 0.1, 0.1], [0.95, 0.8, 0.1], [0.95, 0.8, 0.1], [0.95, 0.8, 0.1]]);
}

fn piece(text: &str, name: &str, piece: &str) -> Outcome<DMSolid> {
    run(&Op::Step { text: text.into(), name: name.into(), piece: Some(piece.into()) }, &[])
}

#[test]
fn a_step_files_pieces_are_listed_with_their_names_and_colors() {
    let text = include_str!("../../Tests/Fixtures/Colours.step");
    let pieces = step_pieces(text.as_bytes()).expect("it reads");
    let pieces = pieces.as_array().expect("a list");
    assert_eq!(pieces.len(), 2);
    let (plate, peg) = (&pieces[0], &pieces[1]);
    assert_eq!((plate["piece"].as_str(), plate["name"].as_str()), (Some("Plate#37"), Some("Plate")));
    assert_eq!(plate["instance"], json!(["Plate"]));
    assert_eq!((peg["piece"].as_str(), peg["name"].as_str()), (Some("Peg#206"), Some("Peg")));
    // The plate's top is red, but most of it is blue; every face of the peg is yellow.
    let color = |x: &serde_json::Value| serde_json::from_value::<Option<[f64; 3]>>(x["color"].clone()).unwrap();
    assert_eq!(color(plate), Some(BLUE));
    assert_eq!(color(peg), Some([0.95, 0.8, 0.1]));
}

#[test]
fn a_piece_of_a_step_file_is_its_solid_alone_in_its_color() {
    let text = include_str!("../../Tests/Fixtures/Colours.step");
    let plate = piece(text, "Plate", "Plate#37").expect("it reads");
    let peg = piece(text, "Peg", "Peg#206").expect("it reads");
    assert_eq!((info(&plate)["solids"].as_u64(), info(&plate)["faces"].as_u64()), (Some(1), Some(6)));
    assert!((volume(&plate) - 6000.0).abs() < 1e-6);
    assert_eq!(info(&plate)["max"], json!([40.0, 30.0, 5.0]));
    assert!((volume(&peg) - 250.0 * std::f64::consts::PI).abs() < 1e-3);
    assert_eq!(color_of(&plate), Some(BLUE));
    assert_eq!(color_of(&peg), Some([0.95, 0.8, 0.1]));
    // Its faces are named for it, as a whole file's are for its feature, and the same each time.
    let names = faces_by_name(&plate);
    assert!(names.keys().all(|n| n.starts_with("Plate.face_")), "{names:?}");
    assert_eq!(names, faces_by_name(&piece(text, "Plate", "Plate#37").expect("it reads")));
    // A piece the file does not have is said to be missing.
    let missing = piece(text, "Gone", "Gone#1").err().expect("no such piece");
    assert!(missing.contains("no piece Gone#1"), "{missing}");
}

#[test]
fn a_solid_placed_twice_under_one_name_is_two_pieces() {
    let block = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,10,10],"name":"b"}}"#), &[]);
    let parts = [step::Part::new("block", &block.brep, Some(RED))];
    let at = |x: f64| step::Instance::new("Block", 0, Transform::translation(Vec3::new(x, 0.0, 0.0)));
    let text = foreign(&springrep::step::write_assembly("pair", &parts, &[at(0.0), at(50.0)]).expect("it writes"));
    let listed = step_pieces(text.as_bytes()).expect("it reads");
    let keys: Vec<&str> = listed.as_array().unwrap().iter().map(|x| x["piece"].as_str().unwrap()).collect();
    assert_eq!(keys.len(), 2);
    assert!(keys[0].starts_with("Block#") && keys[1] == format!("{}:2", keys[0]), "{keys:?}");
    let low = |key: &str| info(&piece(&text, "B", key).expect("it reads"))["min"][0].as_f64().unwrap();
    let mut lows = [low(keys[0]), low(keys[1])];
    lows.sort_by(f64::total_cmp);
    assert_eq!(lows, [0.0, 50.0]);
}

/// A square beside the Z axis, on the XZ plane, screwed about the axis: the
/// volume of a screw of a profile whose plane holds the axis is its area
/// times the way its center goes round, and a quarter turn right-handed
/// goes towards +Y, left-handed towards −Y, rising a quarter of the pitch.
#[test]
fn helix_screws_a_profile_about_its_axis() {
    let square = r#"[
        {"t":"line","a":[5,0],"b":[6,0],"n":"e0"},
        {"t":"line","a":[6,0],"b":[6,1],"n":"e1"},
        {"t":"line","a":[6,1],"b":[5,1],"n":"e2"},
        {"t":"line","a":[5,1],"b":[5,0],"n":"e3"}
    ]"#;
    let screwed = |turns: f64, left: bool| {
        solid(
            &format!(
                r#"{{"op":"helix","segments":{square},"frame":{{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]}},"origin":[0,0,0],"dir":[0,0,1],"pitch":4,"turns":{turns},"left":{left},"name":"coil"}}"#
            ),
            &[],
        )
    };
    let right = screwed(0.25, false);
    let quarter = 5.5 * std::f64::consts::FRAC_PI_2;
    assert!((volume(&right) - quarter).abs() < 1e-4, "{}", volume(&right));
    let i = info(&right);
    assert!(near(&i["min"][1], 0.0) && near(&i["max"][1], 6.0) && near(&i["max"][2], 2.0), "{i}");
    let left = info(&screwed(0.25, true));
    assert!(near(&left["min"][1], -6.0) && near(&left["max"][1], 0.0), "{left}");
    // Three whole turns, and the faces named after the sketch's lines.
    let coil = screwed(3.0, false);
    assert!((volume(&coil) - 5.5 * std::f64::consts::TAU * 3.0).abs() < 1e-3, "{}", volume(&coil));
    assert!(near(&info(&coil)["max"][2], 13.0));
    let names: Vec<String> =
        coil.brep.face_ids().flat_map(|id| coil.brep.face(id).names.iter().map(|n| n.to_string())).collect();
    assert!(["coil.e0", "coil.e1", "coil.start", "coil.end"].iter().all(|n| names.iter().any(|m| m == n)), "{names:?}");
}

/// FreeCAD's default wedge, 10 on a side with a top 6 square, measures as a prismatoid does; one
/// whose top closes to a line, and one to a point, are a wedge and a pyramid of five faces. The
/// frame places it.
#[test]
fn wedge_is_the_solid_between_its_base_and_its_top() {
    let wedge = |frame: &str, min: [f64; 3], max: [f64; 3], top_min: [f64; 2], top_max: [f64; 2]| {
        let text = format!(
            r#"{{"op":"wedge","frame":{frame},"min":{min:?},"max":{max:?},"top_min":{top_min:?},"top_max":{top_max:?},"name":"w"}}"#
        );
        solid(&text, &[])
    };
    let whole = wedge(WORLD, [0.0, 0.0, 0.0], [10.0, 10.0, 10.0], [2.0, 2.0], [8.0, 8.0]);
    assert!((volume(&whole) - 10.0 / 6.0 * (100.0 + 4.0 * 64.0 + 36.0)).abs() < 1e-6, "{}", volume(&whole));
    assert_eq!(info(&whole)["faces"], 6);
    let names = faces_by_name(&whole);
    assert!(["w.xMin", "w.xMax", "w.yMin", "w.yMax", "w.zMin", "w.zMax"].iter().all(|n| names.contains_key(*n)), "{names:?}");
    let ridge = wedge(WORLD, [0.0, 0.0, 0.0], [10.0, 6.0, 4.0], [3.0, 0.0], [3.0, 4.0]);
    assert!((volume(&ridge) - 120.0).abs() < 1e-6 && info(&ridge)["faces"] == 5);
    let pyramid = wedge(WORLD, [0.0, 0.0, 0.0], [10.0, 6.0, 4.0], [5.0, 2.0], [5.0, 2.0]);
    assert!((volume(&pyramid) - 80.0).abs() < 1e-6 && info(&pyramid)["faces"] == 5);
    // Turned a quarter about Z and moved: its y runs along −X.
    let placed = wedge(r#"{"o":[100,0,0],"z":[0,0,1],"x":[0,1,0]}"#, [0.0, 0.0, 0.0], [10.0, 6.0, 4.0], [3.0, 0.0], [3.0, 4.0]);
    let i = info(&placed);
    assert!(near(&i["min"][0], 94.0) && near(&i["max"][1], 10.0) && near(&i["max"][2], 4.0), "{i}");
    // A base with no depth is no wedge.
    let flat = run(&op(&format!(r#"{{"op":"wedge","frame":{WORLD},"min":[0,0,0],"max":[10,0,4],"top_min":[0,0],"top_max":[1,1],"name":"w"}}"#)), &[]);
    assert!(flat.is_err());
}

/// An octahedron from its six corners and the three round each of its eight faces measures
/// 4/3 r³, reaches each corner and names its faces in the order given. The frame places it.
#[test]
fn polyhedron_is_the_solid_its_faces_close() {
    let octahedron = |frame: &str, faces: &str| {
        format!(
            r#"{{"op":"polyhedron","frame":{frame},"points":[[3,0,0],[-3,0,0],[0,3,0],[0,-3,0],[0,0,3],[0,0,-3]],"faces":{faces},"name":"o"}}"#
        )
    };
    let faces = "[[0,2,4],[2,1,4],[1,3,4],[3,0,4],[2,0,5],[1,2,5],[3,1,5],[0,3,5]]";
    let whole = solid(&octahedron(WORLD, faces), &[]);
    assert!((volume(&whole) - 36.0).abs() < 1e-6, "{}", volume(&whole));
    assert_eq!(info(&whole)["faces"], 8);
    let names = faces_by_name(&whole);
    assert!((1..=8).all(|n| names.contains_key(&format!("o.f{n}"))), "{names:?}");
    let i = info(&whole);
    assert!(near(&i["min"][0], -3.0) && near(&i["max"][1], 3.0) && near(&i["max"][2], 3.0), "{i}");
    let placed = solid(&octahedron(r#"{"o":[10,0,0],"z":[0,0,1],"x":[0,1,0]}"#, faces), &[]);
    assert!(near(&info(&placed)["min"][0], 7.0) && (volume(&placed) - 36.0).abs() < 1e-6);
    // A face of two corners is none, and nor is one that names a corner there is not.
    assert!(run(&op(&octahedron(WORLD, "[[0,2],[2,1,4],[1,3,4],[3,0,4]]")), &[]).is_err());
    assert!(run(&op(&octahedron(WORLD, "[[0,2,9],[2,1,4],[1,3,4],[3,0,4]]")), &[]).is_err());
}

/// An ellipsoid of semi-axes 4, 6 and 2 along x, y and z measures 4/3 π · 48 and reaches each.
#[test]
fn ellipsoid_has_its_semi_axes() {
    let e = solid(&format!(r#"{{"op":"ellipsoid","frame":{WORLD},"radii":[4,6,2],"name":"egg"}}"#), &[]);
    assert!((volume(&e) - 4.0 / 3.0 * std::f64::consts::PI * 48.0).abs() < 1e-3, "{}", volume(&e));
    let i = info(&e);
    assert!(near(&i["max"][0], 4.0) && near(&i["max"][1], 6.0) && near(&i["min"][2], -2.0), "{i}");
}

#[test]
fn a_scope_is_written_with_its_answers_and_taken_apart_again() {
    let told = values(json!({
        "scopes": [
            { "text": "    peg diameter = 5 mm\n    clearance = 0.1 mm\n    hole = peg diameter + 2 clearance => 99 mm\n" },
            { "text": "    peg diameter = 8 mm\n    hole =>\n", "parent": 0 },
        ],
        "rewrite": true,
    }));
    assert_eq!(
        told["scopes"][0]["rewritten"],
        "    peg diameter = 5 mm\n    clearance = 0.1 mm\n    hole = peg diameter + 2 clearance => 5.2 mm\n"
    );
    assert_eq!(told["scopes"][1]["rewritten"], "    peg diameter = 8 mm\n    hole => 8.2 mm\n");
    let stripped = values(json!({ "strip": "    hole => 8.2 mm\n# Fit => not an answer\n" }));
    assert_eq!(stripped["text"], "    hole =>\n# Fit => not an answer\n");
    assert!(values(json!({ "scopes": [{ "text": "    a = 1\n" }] }))["scopes"][0].get("rewritten").is_none());
}

#[test]
fn the_name_under_the_pointer_is_the_whole_name() {
    let at = |line: &str, offset: usize| values(json!({ "name_at": { "line": line, "offset": offset } }))["name"].clone();
    assert_eq!(at("    hole diameter = 2 peg diameter => 10 mm", 6), "hole diameter");
    assert_eq!(at("    hole diameter = 2 peg diameter => 10 mm", 24), "peg diameter");
    assert!(at("    hole diameter = 2 peg diameter => 10 mm", 40).is_null());
}

#[test]
fn completions_in_a_part_know_its_values_and_the_documents() {
    let told = values(json!({
        "scopes": [
            { "text": "    peg diameter = 5 mm\n" },
            { "text": "    pin = 2 mm\n    p\n", "parent": 0 },
        ],
        "measured": [{ "names": ["volume of Peg"], "text": "2 mm^3" }],
        "completions": [{ "scope": 1, "line": 1, "prefix": "p" }],
    }));
    let offered: Vec<(String, String, bool)> = told["completions"][0]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| (c["name"].as_str().unwrap().into(), c["value"].as_str().unwrap().into(), c["builtin"].as_bool().unwrap()))
        .collect();
    assert_eq!(offered[..3], [
        ("pin".into(), "2 mm".into(), false),
        ("peg diameter".into(), "5 mm".into(), false),
        ("volume of Peg".into(), "2 mm^3".into(), false),
    ]);
    assert!(offered.iter().any(|(name, _, builtin)| name == "pi" && *builtin));
}

/// Holes found from the faces of a block alone give back the sections they
/// were drilled with, whatever is at the mouth and however they end; a pin
/// standing on the block is no hole; a cylinder taken away is one.
#[test]
fn holes_are_found_from_their_faces() {
    let block = solid(r#"{"op":"block","frame":{"o":[-10,-10,0],"z":[0,0,1],"x":[1,0,0]},"size":[20,20,10],"name":"box"}"#, &[]);
    let drilled = |section: &str, centers: &str| {
        let holes = solid(
            &format!(r#"{{"op":"holes","frame":{{"o":[0,0,10],"z":[0,0,1],"x":[1,0,0]}},"centers":{centers},"section":{section},"name":"hole"}}"#),
            &[],
        );
        solid(r#"{"op":"difference"}"#, &[&block, &holes])
    };
    let found = |s: &DMSolid| -> Vec<serde_json::Value> { holes::hole_stacks(s).as_array().unwrap().clone() };
    let corners = |hole: &serde_json::Value| -> Vec<[f64; 2]> {
        hole["section"].as_array().unwrap().iter().map(|p| [p[0].as_f64().unwrap(), p[1].as_f64().unwrap()]).collect()
    };
    let same = |hole: &serde_json::Value, want: &[[f64; 2]]| {
        let got = corners(hole);
        assert_eq!(got.len(), want.len(), "{got:?} vs {want:?}");
        for (a, b) in got.iter().zip(want) {
            assert!((a[0] - b[0]).abs() < 1e-6 && (a[1] - b[1]).abs() < 1e-6, "{got:?} vs {want:?}");
        }
    };
    let tip = 5.0 + 2.0 / 59f64.to_radians().tan();

    let pointed = drilled(&format!("[[0,0],[2,0],[2,5],[0,{tip}]]"), "[[0,0],[5,5]]");
    let holes = found(&pointed);
    assert_eq!(holes.len(), 2, "{holes:?}");
    for hole in &holes {
        same(hole, &[[0.0, 0.0], [2.0, 0.0], [2.0, 5.0], [0.0, tip]]);
        assert_eq!(hole["end"], "point");
        assert_eq!(hole["flatMouth"], true);
        assert_eq!(hole["whole"], true);
        assert!((hole["dir"][2].as_f64().unwrap() + 1.0).abs() < 1e-9, "{hole}");
        assert!((hole["origin"][2].as_f64().unwrap() - 10.0).abs() < 1e-9, "{hole}");
        assert!(hole["names"].as_array().unwrap().iter().any(|n| n == "hole.e2"), "{hole}");
    }

    let flat = drilled("[[0,0],[2,0],[2,5],[0,5]]", "[[0,0]]");
    let hole = &found(&flat)[0];
    same(hole, &[[0.0, 0.0], [2.0, 0.0], [2.0, 5.0], [0.0, 5.0]]);
    assert_eq!(hole["end"], "flat");

    let counterbore = drilled(&format!("[[0,0],[3.5,0],[3.5,2],[2,2],[2,5],[0,{tip}]]"), "[[0,0]]");
    same(&found(&counterbore)[0], &[[0.0, 0.0], [3.5, 0.0], [3.5, 2.0], [2.0, 2.0], [2.0, 5.0], [0.0, tip]]);

    let countersink = drilled(&format!("[[0,0],[3.5,0],[2,1.5],[2,5],[0,{tip}]]"), "[[0,0]]");
    same(&found(&countersink)[0], &[[0.0, 0.0], [3.5, 0.0], [2.0, 1.5], [2.0, 5.0], [0.0, tip]]);

    let counterdrill = drilled(&format!("[[0,0],[3.5,0],[3.5,2],[2,3.5],[2,5],[0,{tip}]]"), "[[0,0]]");
    same(&found(&counterdrill)[0], &[[0.0, 0.0], [3.5, 0.0], [3.5, 2.0], [2.0, 3.5], [2.0, 5.0], [0.0, tip]]);

    // Right through, with a counterbore: open at both ends, its mouth the wider.
    let through = drilled("[[0,0],[3.5,0],[3.5,2],[2,2],[2,12],[0,12]]", "[[0,0]]");
    let hole = &found(&through)[0];
    same(hole, &[[0.0, 0.0], [3.5, 0.0], [3.5, 2.0], [2.0, 2.0], [2.0, 10.0], [0.0, 10.0]]);
    assert_eq!(hole["end"], "through");
    assert!((hole["origin"][2].as_f64().unwrap() - 10.0).abs() < 1e-9, "{hole}");

    let narrow = 2.0 - 5.0 * 10f64.to_radians().tan();
    let tapered = drilled(&format!("[[0,0],[2,0],[{narrow},5],[0,5]]"), "[[0,0]]");
    same(&found(&tapered)[0], &[[0.0, 0.0], [2.0, 0.0], [narrow, 5.0], [0.0, 5.0]]);

    // A pin is round with the material inside it.
    let pin = solid(r#"{"op":"cylinder","frame":{"o":[0,0,10],"z":[0,0,1],"x":[1,0,0]},"radius":2,"height":5,"name":"pin"}"#, &[]);
    let pinned = solid(r#"{"op":"union"}"#, &[&block, &pin]);
    assert!(found(&pinned).is_empty(), "{:?}", found(&pinned));
    // A cylinder taken away from the side, half in the block, is a hole
    // that is not a whole turn round.
    let bar = solid(r#"{"op":"cylinder","frame":{"o":[10,0,-1],"z":[0,0,1],"x":[1,0,0]},"radius":3,"height":12,"name":"bar"}"#, &[]);
    let notched = solid(r#"{"op":"difference"}"#, &[&block, &bar]);
    let hole = &found(&notched)[0];
    assert_eq!(hole["whole"], false);
    assert_eq!(hole["end"], "through");
    // And one taken away right through the middle is a plain hole.
    let rod = solid(r#"{"op":"cylinder","frame":{"o":[0,0,-1],"z":[0,0,1],"x":[1,0,0]},"radius":3,"height":12,"name":"rod"}"#, &[]);
    let bored = solid(r#"{"op":"difference"}"#, &[&block, &rod]);
    let hole = &found(&bored)[0];
    same(hole, &[[0.0, 0.0], [3.0, 0.0], [3.0, 10.0], [0.0, 10.0]]);
    assert_eq!(hole["whole"], true);
    // A hole across another is two, each broken where they cross but whole.
    let cross = solid(r#"{"op":"cylinder","frame":{"o":[-11,0,5],"z":[1,0,0],"x":[0,1,0]},"radius":1,"height":22,"name":"cross"}"#, &[]);
    let crossed = solid(r#"{"op":"difference"}"#, &[&bored, &cross]);
    let holes = found(&crossed);
    assert!(holes.iter().any(|h| (h["section"][1][0].as_f64().unwrap() - 3.0).abs() < 1e-9), "{holes:?}");
}

/// A strip growing out from the axis as it turns is carried along the
/// spiral its middle follows, a piece at a time, twisted so that it keeps
/// as it stands to the axis: hardly growing, its top rises as a screwed
/// strip's does, and growing 2 a turn its outer edge reaches 7 + 2.
#[test]
fn spiral_carries_a_profile_out_from_its_axis() {
    let strip = r#"[
        {"t":"line","a":[5,0],"b":[7,0],"n":"e0"},
        {"t":"line","a":[7,0],"b":[7,0.4],"n":"e1"},
        {"t":"line","a":[7,0.4],"b":[5,0.4],"n":"e2"},
        {"t":"line","a":[5,0.4],"b":[5,0],"n":"e3"}
    ]"#;
    let spiral = |turns: f64, growth: f64| {
        solid(
            &format!(
                r#"{{"op":"helix","segments":{strip},"frame":{{"o":[0,0,0],"z":[0,-1,0],"x":[1,0,0]}},"origin":[0,0,0],"dir":[0,0,1],"pitch":4,"turns":{turns},"growth":{growth},"name":"coil"}}"#
            ),
            &[],
        )
    };
    let slow = info(&spiral(3.0, 0.001));
    assert!((slow["max"][2].as_f64().unwrap() - 12.4).abs() < 0.01, "{slow}");
    assert_eq!(slow["solids"], 1, "{slow}");
    let fast = info(&spiral(1.0, 2.0));
    assert!((fast["max"][0].as_f64().unwrap() - 9.0).abs() < 0.01, "{fast}");
}

/// A solid's landmarks say what each face and edge is, in the order its topology lists them: a
/// block's six flat faces, each looking out of it, its twelve straight edges and eight corners;
/// the wall of a hole drilled through it as inner, and the side of a pin as not.
#[test]
fn landmarks_say_what_each_face_and_edge_is() {
    let block = solid(r#"{"op":"block","frame":{"o":[-10,-10,0],"z":[0,0,1],"x":[1,0,0]},"size":[20,20,10],"name":"box"}"#, &[]);
    let marks = landmarks::landmarks(&block);
    let faces = marks["faces"].as_array().unwrap();
    let edges = marks["edges"].as_array().unwrap();
    assert_eq!(faces.len(), 6, "{marks}");
    assert_eq!(edges.len(), 12, "{marks}");
    assert_eq!(marks["corners"].as_array().unwrap().len(), 8, "{marks}");
    let vec = |v: &serde_json::Value| -> [f64; 3] { [0, 1, 2].map(|k| v[k].as_f64().unwrap()) };
    for face in faces {
        assert_eq!(face["is"], "plane", "{face}");
        // Out of the block: away from its middle, (0, 0, 5).
        let (at, way) = (vec(&face["at"]), vec(&face["way"]));
        let out = (0..3).map(|k| (at[k] - [0.0, 0.0, 5.0][k]) * way[k]).sum::<f64>();
        assert!(out > 0.0, "{face}");
        assert!(((0..3).map(|k| way[k] * way[k]).sum::<f64>() - 1.0).abs() < 1e-9, "{face}");
    }
    assert!(edges.iter().all(|e| e["is"] == "line"), "{marks}");
    // In the order, and of the number, the topology has them.
    let listed = topology(&block);
    assert_eq!(listed["faces"].as_array().unwrap().len(), faces.len());
    assert_eq!(listed["edges"].as_array().unwrap().len(), edges.len());
    assert_eq!(listed["vertices"][0]["at"], marks["corners"][0]);

    let pin = solid(r#"{"op":"cylinder","frame":{"o":[3,2,0],"z":[0,0,1],"x":[1,0,0]},"radius":2.5,"height":10,"name":"pin"}"#, &[]);
    let round = |s: &DMSolid| -> Vec<serde_json::Value> {
        landmarks::landmarks(s)["faces"].as_array().unwrap().iter().filter(|f| f["is"] == "cylinder").cloned().collect()
    };
    let side = round(&pin);
    assert!(!side.is_empty(), "{:?}", landmarks::landmarks(&pin));
    for wall in &side {
        assert_eq!(wall["inner"], false, "{wall}");
        assert!((wall["radius"].as_f64().unwrap() - 2.5).abs() < 1e-9, "{wall}");
        assert!((vec(&wall["at"])[0] - 3.0).abs() < 1e-9 && (vec(&wall["way"])[2].abs() - 1.0).abs() < 1e-9, "{wall}");
    }
    let pin_marks = landmarks::landmarks(&pin);
    let rims: Vec<&serde_json::Value> =
        pin_marks["edges"].as_array().unwrap().iter().filter(|e| e["is"] == "circle").collect();
    assert!(!rims.is_empty(), "{pin_marks}");
    for rim in rims {
        assert!((rim["radius"].as_f64().unwrap() - 2.5).abs() < 1e-9, "{rim}");
        assert!((vec(&rim["at"])[0] - 3.0).abs() < 1e-9 && (vec(&rim["at"])[1] - 2.0).abs() < 1e-9, "{rim}");
    }

    let drilled = solid(r#"{"op":"difference"}"#, &[&block, &pin]);
    let walls = round(&drilled);
    assert!(!walls.is_empty(), "{:?}", landmarks::landmarks(&drilled));
    for wall in &walls {
        assert_eq!(wall["inner"], true, "{wall}");
        assert!((wall["radius"].as_f64().unwrap() - 2.5).abs() < 1e-9, "{wall}");
    }
    assert_eq!(landmarks::landmarks(&drilled)["faces"].as_array().unwrap().iter().filter(|f| f["is"] == "plane").count(), 6);
}

/// Corners and faces of a box from `low` to `high`, each face a loop of four, facing out.
fn box_faces(low: [f64; 3], high: [f64; 3], first: usize) -> (Vec<[f64; 3]>, Vec<Vec<Vec<usize>>>) {
    let p = |x: usize, y: usize, z: usize| {
        [if x == 0 { low[0] } else { high[0] }, if y == 0 { low[1] } else { high[1] }, if z == 0 { low[2] } else { high[2] }]
    };
    let points = vec![p(0, 0, 0), p(1, 0, 0), p(1, 1, 0), p(0, 1, 0), p(0, 0, 1), p(1, 0, 1), p(1, 1, 1), p(0, 1, 1)];
    let quads = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]];
    let faces = quads.iter().map(|q| vec![q.iter().map(|&i| i + first).collect()]).collect();
    (points, faces)
}

/// A solid sewn from a file's flat faces: triangles, faces of several triangles with holes in
/// them, two solids apart in one file, and solids set into each other each measure what they are.
#[test]
fn faceted_solids_are_what_their_faces_close() {
    // A cube of triangles.
    let (points, quads) = box_faces([0.0; 3], [10.0; 3], 0);
    let triangles: Vec<Vec<Vec<usize>>> = quads
        .iter()
        .flat_map(|f| {
            let q = &f[0];
            [vec![vec![q[0], q[1], q[2]]], vec![vec![q[0], q[2], q[3]]]]
        })
        .collect();
    let cube = polyhedron::faceted(&points, &triangles, "mesh").expect("a cube of triangles");
    let cube = DMSolid::new(cube, Vec::new(), None);
    assert!((volume(&cube) - 1000.0).abs() < 1e-6, "{}", volume(&cube));
    assert_eq!(info(&cube)["faces"], 12);

    // A plate 10 × 10 × 2 with a square hole 4 × 4 through it: its top and bottom are each one
    // face, an outline and a hole.
    let mut points = Vec::new();
    for z in [0.0, 2.0] {
        for (x, y) in [(0.0, 0.0), (10.0, 0.0), (10.0, 10.0), (0.0, 10.0)] {
            points.push([x, y, z]);
        }
        for (x, y) in [(3.0, 3.0), (7.0, 3.0), (7.0, 7.0), (3.0, 7.0)] {
            points.push([x, y, z]);
        }
    }
    let (o, h, t) = (0usize, 4usize, 8usize);
    let mut faces = vec![
        vec![vec![o + 3, o + 2, o + 1, o], vec![h, h + 1, h + 2, h + 3]],
        vec![vec![t + o, t + o + 1, t + o + 2, t + o + 3], vec![t + h + 3, t + h + 2, t + h + 1, t + h]],
    ];
    for i in 0..4 {
        let j = (i + 1) % 4;
        faces.push(vec![vec![o + i, o + j, t + o + j, t + o + i]]);
        faces.push(vec![vec![h + j, h + i, t + h + i, t + h + j]]);
    }
    let plate = DMSolid::new(polyhedron::faceted(&points, &faces, "mesh").expect("a plate with a hole"), Vec::new(), None);
    assert!((volume(&plate) - 168.0).abs() < 1e-6, "{}", volume(&plate));
    assert_eq!(info(&plate)["faces"], 10);

    // Two cubes apart.
    let (mut points, mut faces) = box_faces([0.0; 3], [10.0; 3], 0);
    let (more, others) = box_faces([20.0, 0.0, 0.0], [25.0, 5.0, 5.0], 8);
    points.extend(more);
    faces.extend(others);
    let two = polyhedron::faceted(&points, &faces, "mesh").map(|b| DMSolid::new(b, Vec::new(), None));
    match two {
        Ok(two) => assert!((volume(&two) - 1125.0).abs() < 1e-6, "{}", volume(&two)),
        Err(e) => panic!("two cubes apart: {e}"),
    }

    // Two cubes set into each other, and a third standing on the first: one solid, as a file of
    // parts that overlap and touch makes, its volume counted once where they overlap.
    let (mut points, mut faces) = box_faces([0.0; 3], [10.0; 3], 0);
    for (low, high) in [([5.0, 5.0, 5.0], [15.0, 15.0, 15.0]), ([0.0, 0.0, -4.0], [2.0, 2.0, 0.0])] {
        let (more, others) = box_faces(low, high, points.len());
        points.extend(more);
        faces.extend(others);
    }
    let joined = polyhedron::faceted(&points, &faces, "mesh").map(|b| DMSolid::new(b, Vec::new(), None));
    match joined {
        Ok(joined) => assert!((volume(&joined) - (2000.0 - 125.0 + 16.0)).abs() < 1e-6, "{}", volume(&joined)),
        Err(e) => panic!("cubes set into each other: {e}"),
    }
}

/// A boolean run under a stop that has been told to stop fails as canceled and makes nothing;
/// the same one after, under none, is built: what stops an operation is of that operation
/// alone, and is not left on the thread.
#[test]
fn an_operation_told_to_stop_is_canceled_and_the_next_is_not() {
    let a = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,10,10],"name":"a"}}"#), &[]);
    let frame = r#"{"o":[5,5,5],"z":[0,0,1],"x":[1,0,0]}"#;
    let b = solid(&format!(r#"{{"op":"block","frame":{frame},"size":[10,10,10],"name":"b"}}"#), &[]);
    let union = op(r#"{"op":"union"}"#);

    let stop = Ctx::new();
    stop.cancel();
    let stopped = watched(stop, || run(&union, &[&a.brep, &b.brep]));
    assert_eq!(stopped.err().as_deref(), Some("canceled"));
    assert!(!cx().is_canceled());

    let built = run(&union, &[&a.brep, &b.brep]).expect("the union builds");
    assert!((volume(&built) - 1875.0).abs() < 1e-6);
}

#[test]
fn a_sheet_laid_flat_says_where_each_bend_is_and_which_way_it_goes() {
    // A strip 40 by 20 and 2 thick, its upper face `end`: a wall up off its
    // end at x = 40, a quarter turn about 3 inside, 12 long; and off the end
    // of that a lip turned down the other way, about 1 inside, 5 long.
    let sheet = solid(r#"{"op":"block","frame":{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]},"size":[40,20,2],"name":"base"}"#, &[]);
    let quarter = std::f64::consts::FRAC_PI_2;
    let up = bent(&sheet, r#"{"a":"base.end","b":"base.u_max"}"#, &format!(r#""angle":{quarter},"radius":3,"length":12"#), "wall");
    let both = bent(&up, r#"{"a":"wall.end","b":"wall.face"}"#, &format!(r#""angle":{},"radius":1,"length":5"#, -quarter), "lip");
    let k = 0.4;
    let laid = sheet::flat_bends(&both.brep, &FaceSpec::Name("base.end".into()), k).unwrap();
    assert!((laid["thickness"].as_f64().unwrap() - 2.0).abs() < 1e-9, "{laid}");
    let bends = laid["bends"].as_array().unwrap();
    assert_eq!(bends.len(), 2, "{laid}");
    let named = |feature: &str| bends.iter().find(|b| b["feature"] == feature).unwrap_or_else(|| panic!("{laid}"));
    let (wall, lip) = (named("wall"), named("lip"));
    assert_eq!(wall["up"], true, "{laid}");
    assert_eq!(lip["up"], false, "{laid}");
    for (bend, radius) in [(wall, 3.0), (lip, 1.0)] {
        assert!((bend["angle"].as_f64().unwrap() - quarter).abs() < 1e-9, "{laid}");
        assert!((bend["radius"].as_f64().unwrap() - radius).abs() < 1e-9, "{laid}");
    }
    // Across the strip, along y as laid out in the plane of the kept face:
    // the wall's bend from the sheet's end to its arc at the K-factor's
    // depth further on, and the lip's after the wall's flat.
    let along = |bend: &serde_json::Value, which: &str| {
        let line = &bend[which];
        let (a, b) = ((line[0][0].as_f64().unwrap(), line[0][1].as_f64().unwrap()), (line[1][0].as_f64().unwrap(), line[1][1].as_f64().unwrap()));
        assert!((a.0 - b.0).abs() < 1e-9 && ((a.1 - b.1).abs() - 20.0).abs() < 1e-9, "{laid}");
        a.0
    };
    let origin = laid["origin"][0].as_f64().unwrap();
    let x = laid["x"][0].as_f64().unwrap();
    let at = |bend: &serde_json::Value, which: &str| origin + x * along(bend, which);
    let wall_arc = (3.0 + k * 2.0) * quarter;
    assert!((at(wall, "near") - 40.0).abs() < 1e-9, "{laid}");
    assert!((at(wall, "far") - (40.0 + wall_arc)).abs() < 1e-9, "{laid}");
    // The wall is 12 long to its end, from where its bend ends.
    assert!((at(lip, "near") - (40.0 + wall_arc + 12.0)).abs() < 1e-9, "{laid}");
    assert!((at(lip, "far") - (40.0 + wall_arc + 12.0 + (1.0 + k * 2.0) * quarter)).abs() < 1e-9, "{laid}");
}
