// SPDX-License-Identifier: Apache-2.0

//! What of a solid another solid can be lined up with: every face said as the plane, cylinder,
//! cone, sphere or torus it is, every edge as the line or circle it is, and every corner, all at
//! once and with nothing drawn.
//!
//! Faces, edges and corners are in the order [`crate::topology`] lists them, which is the order
//! the drawn mesh numbers them in from 1: the face under the pointer is the face here at that
//! place. Dragging a solid onto another asks this of each of them once and does the rest in
//! arithmetic, so it says only what that arithmetic needs: where each is and which way it
//! faces, in the solid's own coordinates.

use serde_json::json;
use springrep::{
    geom::{Curve, Surface},
    math::{Point3, Vec3},
    topo::{Brep, FaceId},
};

use crate::{DMSolid, edge_list, vertex_records};

/// A point of the face, on one of its edges: the middle of the first that is a curve.
fn point_on(body: &Brep, id: FaceId) -> Option<Point3> {
    for &lp in &body.face(id).loops {
        for &c in &body.lp(lp).coedges {
            let edge = body.edge(body.coedge(c).edge);
            if let Some(curve) = &edge.curve {
                return Some(curve.eval(0.5 * (edge.range.0 + edge.range.1)));
            }
        }
    }
    None
}

/// Whether the material is outside a round face, as it is outside a hole, and not inside it as
/// it is inside a shaft: whether, at a point of the face away from `axis` through `origin` (or
/// from the point `origin` itself, with no axis), the way out of the solid is in toward it.
fn is_inner(body: &Brep, id: FaceId, origin: Point3, axis: Option<Vec3>) -> bool {
    let face = body.face(id);
    let Some(p) = point_on(body, id) else { return face.reversed };
    let off = p - origin;
    let radial = match axis.and_then(|a| a.unit()) {
        Some(z) => off - z * off.dot(z),
        None => off,
    };
    if radial.norm() < 1e-9 {
        return face.reversed;
    }
    let uv = face.surface.project(p);
    let n = face.surface.normal(uv.x, uv.y);
    let out = if face.reversed { -n } else { n };
    out.dot(radial) < 0.0
}

/// The landmarks of `solid`, as JSON:
///
/// ```text
/// {"faces": [{"is": "plane", "at": [x, y, z], "way": [x, y, z]}
///          | {"is": "cylinder", "at", "way", "radius", "inner": bool}
///          | {"is": "cone", "at", "way", "inner"}
///          | {"is": "sphere", "at", "radius", "inner"}
///          | {"is": "torus", "at", "way"}
///          | {"is": "other"}, …],
///  "edges": [{"is": "line", "from", "to"}
///          | {"is": "circle", "at", "way", "radius", "full": bool, "from", "to"}
///          | {"is": "other"}, …],
///  "corners": [[x, y, z], …]}
/// ```
///
/// A plane's `way` is its normal out of the solid; a round face's or a circle's is its axis,
/// through `at`. `inner` is true of the wall of a hole and false of the side of a shaft.
pub fn landmarks(solid: &DMSolid) -> serde_json::Value {
    let body = &solid.brep;
    let ids: Vec<FaceId> = body.face_ids().filter(|&id| body.face(id).shell.is_some()).collect();
    let mut places = vec![0; ids.iter().map(|id| id.index() + 1).max().unwrap_or(0)];
    for (at, id) in ids.iter().enumerate() {
        places[id.index()] = at + 1;
    }
    let place = |id: FaceId| places.get(id.index()).copied().filter(|&at| at > 0);

    let faces: Vec<serde_json::Value> = ids
        .iter()
        .map(|&id| {
            let face = body.face(id);
            match &face.surface {
                Surface::Plane(p) => {
                    let normal = if face.reversed { -p.frame.z } else { p.frame.z };
                    json!({ "is": "plane", "at": p.frame.origin.to_array(), "way": normal.to_array() })
                }
                Surface::Cylinder(c) => json!({
                    "is": "cylinder", "at": c.frame.origin.to_array(), "way": c.frame.z.to_array(),
                    "radius": c.radius, "inner": is_inner(body, id, c.frame.origin, Some(c.frame.z)),
                }),
                Surface::Cone(c) => json!({
                    "is": "cone", "at": c.frame.origin.to_array(), "way": c.frame.z.to_array(),
                    "inner": is_inner(body, id, c.frame.origin, Some(c.frame.z)),
                }),
                Surface::Sphere(s) => json!({
                    "is": "sphere", "at": s.frame.origin.to_array(), "radius": s.radius,
                    "inner": is_inner(body, id, s.frame.origin, None),
                }),
                Surface::Torus(t) => {
                    json!({ "is": "torus", "at": t.frame.origin.to_array(), "way": t.frame.z.to_array() })
                }
                _ => json!({ "is": "other" }),
            }
        })
        .collect();

    let edges: Vec<serde_json::Value> = edge_list(body, &place)
        .into_iter()
        .map(|(id, _)| {
            let edge = body.edge(id);
            let Some(curve) = edge.curve.as_ref() else { return json!({ "is": "other" }) };
            let (t0, t1) = edge.range;
            let from = curve.eval(t0).to_array();
            let to = curve.eval(t1).to_array();
            match curve {
                Curve::Line(_) => json!({ "is": "line", "from": from, "to": to }),
                Curve::Circle(c) => json!({
                    "is": "circle", "at": c.frame.origin.to_array(), "way": c.frame.z.to_array(),
                    "radius": c.radius, "full": (t1 - t0).abs() >= std::f64::consts::TAU - 1e-9,
                    "from": from, "to": to,
                }),
                _ => json!({ "is": "other" }),
            }
        })
        .collect();

    let corners: Vec<serde_json::Value> =
        vertex_records(body, &ids).into_iter().map(|record| record["at"].clone()).collect();
    json!({ "faces": faces, "edges": edges, "corners": corners })
}
