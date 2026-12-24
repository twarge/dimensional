// SPDX-License-Identifier: Apache-2.0

//! A drilled hole: its half-section turned a whole turn about an axis at each
//! place it is drilled. See [`crate::Op::Holes`].

use springrep::{
    ctx,
    math::{Frame, Vec2},
    profile::Profile,
    topo::Brep,
};

use crate::{Outcome, cx, kernel};

/// The holes drilled into the sketch `frame` at each of `centers`, square to
/// it, against its normal or along it when `reversed`: `section` turned
/// about each one's axis. `section` is the outline from the axis out, each
/// corner its distance from the axis and its depth below the sketch's plane,
/// starting and ending on the axis. Each side of the section gives its faces
/// a name, `e0` on, where it is off the axis. The holes alone, joined, to be
/// cut from the solid.
pub fn holes(frame: &Frame, centers: &[[f64; 2]], section: &[[f64; 2]], reversed: bool, feature: &str) -> Outcome<Vec<Brep>> {
    if section.len() < 3 {
        return Err("a hole's section needs three corners at least".into());
    }
    if section.iter().any(|p| p[0] < -1e-9) {
        return Err("a hole's section lies on one side of its axis".into());
    }
    let down = if reversed { frame.z } else { -frame.z };
    let points: Vec<Vec2> = section.iter().map(|p| Vec2::new(p[0].max(0.0), p[1])).collect();
    let names: Vec<String> = (0..points.len()).map(|i| format!("e{i}")).collect();
    let names: Vec<&str> = names.iter().map(String::as_str).collect();
    let outline = Profile::polygon(&points, &names);
    let mut parts = Vec::new();
    for c in centers {
        let at = frame.origin + frame.x * c[0] + frame.y * c[1];
        // The section's plane holds the axis: out from it along the
        // sketch's x, and down it.
        let plane = Frame { origin: at, x: frame.x, y: down, z: frame.x.cross(down) };
        parts.push(kernel(ctx::sweep::revolve(&cx(), &outline, &plane, at, down, std::f64::consts::TAU, feature))?);
    }
    Ok(parts)
}
