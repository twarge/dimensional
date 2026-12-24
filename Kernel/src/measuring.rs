// SPDX-License-Identifier: Apache-2.0

//! Measuring what is picked in the model: what each picked face, edge, corner or solid is, and
//! the least distance between two picks, from the exact geometry.
//!
//! The app picks faces, edges and corners by the kernel's own numbers for them (the `id`s the
//! drawn mesh's topology gives), on solids that may stand somewhere else in the document than
//! where they were built: each pick says where, as a rigid transform. What is said back is
//! where it stands. Angles, distances between parallel faces and the like are worked out from
//! what is said back, by the app; the least distance between two picks is not, because only the
//! exact surfaces give it, and is worked out here.

use serde::Deserialize;
use serde_json::json;
use springrep::{
    distance::{self, Selection},
    geom::{Curve, Surface},
    math::{Point3, Transform, Vec3},
    measure,
    topo::{Brep, EdgeId, FaceId, VertexId},
};

use crate::{Outcome, kernel, v3};

/// One pick: of the solid at `solid` in the list the app passes, the faces, edges and corners
/// by their kernel numbers, or with `whole` all of it; standing where `rows` and `t` put it.
#[derive(Deserialize)]
pub struct Pick {
    solid: usize,
    #[serde(default)]
    faces: Vec<usize>,
    #[serde(default)]
    edges: Vec<usize>,
    #[serde(default)]
    vertices: Vec<usize>,
    #[serde(default)]
    whole: bool,
    rows: Option<[[f64; 3]; 3]>,
    t: Option<[f64; 3]>,
}

#[derive(Deserialize)]
pub struct Query {
    picks: Vec<Pick>,
}

fn arr(p: Point3) -> [f64; 3] {
    p.to_array()
}

/// The solid of `pick` where it stands: itself when it stands where it was built.
fn placed(pick: &Pick, solids: &[&Brep]) -> Outcome<Brep> {
    let body = *solids.get(pick.solid).ok_or("a pick names no solid")?;
    let mut out = body.clone();
    if pick.rows.is_some() || pick.t.is_some() {
        let rows = pick.rows.unwrap_or([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]);
        out.transform(&kernel(Transform::rigid(rows, v3(pick.t.unwrap_or([0.0; 3]))))?);
    }
    Ok(out)
}

fn face_id(body: &Brep, index: usize) -> Outcome<FaceId> {
    body.face_ids().find(|f| f.index() == index).ok_or_else(|| format!("the solid has no face {index}"))
}

fn edge_id(body: &Brep, index: usize) -> Outcome<EdgeId> {
    body.edge_ids().find(|e| e.index() == index).ok_or_else(|| format!("the solid has no edge {index}"))
}

fn vertex_id(body: &Brep, index: usize) -> Outcome<VertexId> {
    body.vertex_ids().find(|v| v.index() == index).ok_or_else(|| format!("the solid has no corner {index}"))
}

/// What a face is: its surface where that is one a measurement can use, its area and the middle
/// of it.
fn face(body: &Brep, id: FaceId) -> serde_json::Value {
    let f = body.face(id);
    let area = measure::face_area(body, id);
    let centroid = arr(measure::face_centroid(body, id));
    let out = |n: Vec3| if f.reversed { -n } else { n };
    match &f.surface {
        Surface::Plane(p) => json!({
            "kind": "face", "surface": "plane", "area": area, "centroid": centroid,
            "origin": arr(p.frame.origin), "normal": out(p.frame.z).to_array(),
        }),
        Surface::Cylinder(c) => json!({
            "kind": "face", "surface": "cylinder", "area": area, "centroid": centroid,
            "origin": arr(c.frame.origin), "axis": c.frame.z.to_array(), "radius": c.radius,
        }),
        Surface::Cone(c) => json!({
            "kind": "face", "surface": "cone", "area": area, "centroid": centroid,
            "origin": arr(c.frame.origin), "axis": c.frame.z.to_array(),
        }),
        Surface::Sphere(s) => json!({
            "kind": "face", "surface": "sphere", "area": area, "centroid": centroid,
            "origin": arr(s.frame.origin), "radius": s.radius,
        }),
        Surface::Torus(t) => json!({
            "kind": "face", "surface": "torus", "area": area, "centroid": centroid,
            "origin": arr(t.frame.origin), "axis": t.frame.z.to_array(),
        }),
        _ => json!({ "kind": "face", "surface": "other", "area": area, "centroid": centroid }),
    }
}

/// What an edge is: a line, a circle or a piece of one, or something else, with its ends, its
/// middle and its length.
fn edge(body: &Brep, id: EdgeId) -> serde_json::Value {
    let e = body.edge(id);
    let length = measure::edge_length(body, id);
    let Some(curve) = e.curve.as_ref() else {
        return json!({ "kind": "edge", "curve": "other", "length": length });
    };
    let (t0, t1) = e.range;
    let start = arr(curve.eval(t0));
    let end = arr(curve.eval(t1));
    let middle = arr(curve.eval(0.5 * (t0 + t1)));
    match curve {
        Curve::Line(line) => json!({
            "kind": "edge", "curve": "line", "length": length, "start": start, "end": end, "middle": middle,
            "direction": line.dir.unit().unwrap_or(line.dir).to_array(),
        }),
        Curve::Circle(c) => json!({
            "kind": "edge", "curve": "circle", "length": length, "start": start, "end": end, "middle": middle,
            "center": arr(c.frame.origin), "axis": c.frame.z.to_array(), "radius": c.radius,
            "full": (t1 - t0).abs() >= std::f64::consts::TAU - 1e-9,
        }),
        _ => json!({ "kind": "edge", "curve": "other", "length": length, "start": start, "end": end, "middle": middle }),
    }
}

/// What `pick` is, as a list: each face, edge and corner, or the solid.
fn describe(body: &Brep, pick: &Pick) -> Outcome<Vec<serde_json::Value>> {
    if pick.whole {
        let props = measure::mass_properties(body);
        return Ok(vec![json!({
            "kind": "body", "volume": props.volume, "area": measure::area(body), "center": arr(props.centre),
        })]);
    }
    let mut out = Vec::new();
    for &index in &pick.faces {
        out.push(face(body, face_id(body, index)?));
    }
    for &index in &pick.edges {
        out.push(edge(body, edge_id(body, index)?));
    }
    for &index in &pick.vertices {
        out.push(json!({ "kind": "vertex", "at": arr(body.vertex(vertex_id(body, index)?).point) }));
    }
    Ok(out)
}

fn selection(body: &Brep, pick: &Pick) -> Outcome<Selection> {
    if pick.whole {
        return Ok(Selection::body(body));
    }
    let mut s = Selection::faces(pick.faces.iter().map(|&i| face_id(body, i)).collect::<Outcome<Vec<_>>>()?);
    s.edges = pick.edges.iter().map(|&i| edge_id(body, i)).collect::<Outcome<Vec<_>>>()?;
    s.vertices = pick.vertices.iter().map(|&i| vertex_id(body, i)).collect::<Outcome<Vec<_>>>()?;
    Ok(s)
}

/// What each of one or two picks is, and for two the least distance between them and the point
/// of each at it: `{"picks": [[entity, …], …], "closest": {"distance", "a", "b"}}`.
pub fn measure(query: &Query, solids: &[&Brep]) -> Outcome<serde_json::Value> {
    if query.picks.is_empty() || query.picks.len() > 2 {
        return Err("a measurement is of one pick or between two".into());
    }
    let bodies: Vec<Brep> = query.picks.iter().map(|p| placed(p, solids)).collect::<Outcome<_>>()?;
    let picks: Vec<Vec<serde_json::Value>> =
        query.picks.iter().zip(&bodies).map(|(p, b)| describe(b, p)).collect::<Outcome<_>>()?;
    let mut out = json!({ "picks": picks });
    if let [a, b] = &query.picks[..] {
        let (sa, sb) = (selection(&bodies[0], a)?, selection(&bodies[1], b)?);
        let closest = kernel(distance::closest(&bodies[0], &sa, &bodies[1], &sb))?;
        out["closest"] = json!({ "distance": closest.distance, "a": arr(closest.on_a), "b": arr(closest.on_b) });
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DMSolid, info, run};
    use std::f64::consts::PI;

    const WORLD: &str = r#"{"o":[0,0,0],"z":[0,0,1],"x":[1,0,0]}"#;

    fn solid(text: &str) -> DMSolid {
        run(&serde_json::from_str(text).expect("the operation parses"), &[]).expect("the operation builds")
    }

    fn close(a: f64, b: f64, what: &str) {
        assert!((a - b).abs() <= 1e-6 * b.abs().max(1.0), "{what}: {a} is not {b}");
    }

    /// The center and the inertia about it, at unit density, from what `info` says.
    fn mass(s: &DMSolid) -> (f64, [f64; 3], [[f64; 3]; 3]) {
        let i = info(s);
        let v = i["volume"].as_f64().unwrap();
        let c: [f64; 3] = serde_json::from_value(i["center"].clone()).unwrap();
        let t: [[f64; 3]; 3] = serde_json::from_value(i["inertia"].clone()).unwrap();
        (v, c, t)
    }

    fn diagonal(t: [[f64; 3]; 3], want: [f64; 3]) {
        for i in 0..3 {
            for j in 0..3 {
                let expected = if i == j { want[i] } else { 0.0 };
                assert!(
                    (t[i][j] - expected).abs() <= 1e-6 * want.iter().cloned().fold(1.0, f64::max),
                    "inertia[{i}][{j}] is {} not {expected}",
                    t[i][j]
                );
            }
        }
    }

    #[test]
    fn a_box_has_the_inertia_of_a_box() {
        let b = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,20,30],"name":"box"}}"#));
        let (v, c, t) = mass(&b);
        close(v, 6000.0, "volume");
        for (k, want) in [5.0, 10.0, 15.0].into_iter().enumerate() {
            close(c[k], want, "center");
        }
        diagonal(t, [v * (400.0 + 900.0) / 12.0, v * (100.0 + 900.0) / 12.0, v * (100.0 + 400.0) / 12.0]);
    }

    #[test]
    fn a_cylinder_has_the_inertia_of_a_cylinder() {
        let (r, h) = (5.0, 20.0);
        let s = solid(&format!(r#"{{"op":"cylinder","frame":{WORLD},"radius":{r},"height":{h},"name":"rod"}}"#));
        let (v, c, t) = mass(&s);
        close(v, PI * r * r * h, "volume");
        close(c[2], h / 2.0, "center");
        let across = v * (3.0 * r * r + h * h) / 12.0;
        diagonal(t, [across, across, v * r * r / 2.0]);
    }

    #[test]
    fn a_ball_away_from_the_origin_has_the_inertia_of_a_ball_about_its_center() {
        let r: f64 = 3.0;
        let s = solid(&format!(
            r#"{{"op":"sphere","frame":{{"o":[10,-4,7],"z":[0,0,1],"x":[1,0,0]}},"radius":{r},"name":"ball"}}"#
        ));
        let (v, c, t) = mass(&s);
        close(v, 4.0 / 3.0 * PI * r.powi(3), "volume");
        for (k, want) in [10.0, -4.0, 7.0].into_iter().enumerate() {
            close(c[k], want, "center");
        }
        let about = 0.4 * v * r * r;
        diagonal(t, [about, about, about]);
    }

    #[test]
    fn two_picks_are_as_far_apart_as_their_nearest_points() {
        let a = solid(&format!(r#"{{"op":"block","frame":{WORLD},"size":[10,10,10],"name":"a"}}"#));
        let b = solid(&format!(r#"{{"op":"cylinder","frame":{WORLD},"radius":5,"height":10,"name":"b"}}"#));
        // The cylinder stands at x = 30, so its side is 15 from the block's face at x = 10.
        let query: Query = serde_json::from_str(
            r#"{"picks":[{"solid":0,"whole":true},{"solid":1,"whole":true,"t":[30,5,0]}]}"#,
        )
        .unwrap();
        let out = measure(&query, &[&a.brep, &b.brep]).unwrap();
        close(out["closest"]["distance"].as_f64().unwrap(), 15.0, "distance");
        close(out["closest"]["b"][0].as_f64().unwrap(), 25.0, "nearest point on the cylinder");
        close(out["picks"][1][0]["center"][0].as_f64().unwrap(), 30.0, "the cylinder's center where it stands");
    }

    #[test]
    fn a_picked_face_and_edge_say_what_they_are() {
        let s = solid(&format!(r#"{{"op":"cylinder","frame":{WORLD},"radius":4,"height":10,"name":"rod"}}"#));
        let body = &s.brep;
        let side = body.face_ids().find(|&f| matches!(body.face(f).surface, Surface::Cylinder(_))).unwrap();
        let top = body
            .face_ids()
            .find(|&f| matches!(&body.face(f).surface, Surface::Plane(p) if p.frame.origin.z > 5.0))
            .unwrap();
        let rim = body
            .edge_ids()
            .find(|&e| matches!(body.edge(e).curve, Some(Curve::Circle(_))))
            .unwrap();
        let query: Query = serde_json::from_str(&format!(
            r#"{{"picks":[{{"solid":0,"faces":[{},{}],"edges":[{}]}}]}}"#,
            side.index(),
            top.index(),
            rim.index()
        ))
        .unwrap();
        let out = measure(&query, &[body]).unwrap();
        let picked = &out["picks"][0];
        assert_eq!(picked[0]["surface"], "cylinder");
        close(picked[0]["radius"].as_f64().unwrap(), 4.0, "radius");
        close(picked[0]["area"].as_f64().unwrap(), 2.0 * PI * 4.0 * 10.0, "side's area");
        assert_eq!(picked[1]["surface"], "plane");
        close(picked[1]["normal"][2].as_f64().unwrap(), 1.0, "the top looks up");
        assert_eq!(picked[2]["curve"], "circle");
        close(picked[2]["length"].as_f64().unwrap(), 2.0 * PI * 4.0, "rim's length");
    }
}
