// SPDX-License-Identifier: Apache-2.0

//! A wedge, as FreeCAD's: the solid between two rectangles across a frame's x and z, the base at
//! `y = min.y` and the top at `y = max.y`, each corner of one joined straight to the same corner of
//! the other. The top may close to a line or a point. Every face is flat: the base and the top,
//! and four sides whose edges at the base and at the top run the same way.

use springrep::{
    math::{Frame, Point3, Vec3},
    sew::{self, Piece, Span},
    topo::Brep,
};

use crate::{Outcome, kernel};

/// The wedge on `frame` from `min` to `max` (x, y, z), its top at `y = max.y` running from
/// `top_min` to `top_max` (x, z). Its faces are `yMin` (the base), `yMax` (the top, where it has
/// one), `xMin`, `xMax`, `zMin` and `zMax`.
pub fn wedge(frame: &Frame, min: [f64; 3], max: [f64; 3], top_min: [f64; 2], top_max: [f64; 2], name: &str) -> Outcome<Brep> {
    let [x0, y0, z0] = min;
    let [x1, y1, z1] = max;
    let ([u0, w0], [u1, w1]) = (top_min, top_max);
    if !(x1 > x0 && y1 > y0 && z1 > z0) {
        return Err("a wedge's base runs from its least x, y and z to more of each".into());
    }
    if !(u1 >= u0 && w1 >= w0) {
        return Err("a wedge's top runs from its least x and z to no less of each".into());
    }
    let at = |x: f64, y: f64, z: f64| -> Point3 { frame.to_world(Vec3::new(x, y, z)) };
    // Corners of the base, then of the top, each going round from the least x and z.
    let base = [at(x0, y0, z0), at(x1, y0, z0), at(x1, y0, z1), at(x0, y0, z1)];
    let top = [at(u0, y1, w0), at(u1, y1, w0), at(u1, y1, w1), at(u0, y1, w1)];
    let faces: [(&str, [Point3; 4]); 6] = [
        ("yMin", base),
        ("yMax", top),
        ("zMin", [base[0], base[1], top[1], top[0]]),
        ("xMax", [base[1], base[2], top[2], top[1]]),
        ("zMax", [base[2], base[3], top[3], top[2]]),
        ("xMin", [base[3], base[0], top[0], top[3]]),
    ];
    let mut pieces = Vec::new();
    for (called, corners) in faces {
        // A side whose top edge has closed to a point is a triangle, and a top closed to a line or
        // a point is no face at all.
        let mut ring: Vec<Point3> = Vec::new();
        for p in corners {
            if ring.last().is_none_or(|q| q.dist(p) > 1e-9) {
                ring.push(p);
            }
        }
        if ring.len() > 1 && ring[0].dist(ring[ring.len() - 1]) <= 1e-9 {
            ring.pop();
        }
        if ring.len() < 3 {
            continue;
        }
        let spans = (0..ring.len())
            .map(|i| kernel(Span::line(ring[i], ring[(i + 1) % ring.len()])))
            .collect::<Outcome<Vec<_>>>()?;
        pieces.push(kernel(Piece::planar(vec![spans], called))?);
    }
    kernel(sew::sew(&pieces, 0.0, name))
}
