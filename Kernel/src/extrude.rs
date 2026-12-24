// SPDX-License-Identifier: Apache-2.0

//! The ways a sketch is extruded beyond a straight sweep of a length: up to a
//! face, chosen or found; from a plane tilted to its own; with its sides
//! leaning out or in; and along a way other than square to the sketch. See
//! [`crate::Op::Extrude`].

use serde::Deserialize;
use springrep::{
    boolean, ctx,
    edit::Affine,
    geom::Surface,
    math::{Frame, Point3, Vec2, Vec3},
    measure,
    profile::Profile,
    rays::Rays,
    sweep,
    topo::{Brep, FaceId, FaceName},
};

use crate::{FaceSpec, Outcome, cx, faces_named, kernel};

/// A plane a sweep starts at in place of its sketch's: a point of it and its
/// normal, in the model's coordinates.
#[derive(Clone, Copy, Debug, Deserialize)]
pub struct PlaneSpec {
    pub o: [f64; 3],
    pub n: [f64; 3],
}

impl PlaneSpec {
    /// The point, and the normal made a unit.
    pub fn plane(&self) -> Outcome<(Point3, Vec3)> {
        let normal = Vec3::from_array(self.n).unit().ok_or("the plane it starts at has no normal")?;
        Ok((Vec3::from_array(self.o), normal))
    }
}

/// What a sweep that starts at a plane of its own calls that plane in a
/// message.
pub const STARTS: &str = "the plane it starts at";

/// What a plane the first side goes up to is called in a message.
pub const ENDS: &str = "the plane it goes up to";

/// What the far end of a second side is called in a message.
pub const SECOND: &str = "the face its second side goes up to";

/// What the second end of a sweep both ways up to a face is called.
pub const MIRRORED: &str = "the face it goes up to, mirrored in where it starts";

/// How far along the frame's normal the line through the middle of
/// `profiles` meets `plane`: ahead of the sketch, or behind when negative.
pub fn height(profiles: &[Profile], frame: &Frame, plane: (Point3, Vec3), called: &str) -> Outcome<f64> {
    let center = middle(profiles).ok_or("the sketch's outline has no area")?;
    let at = frame.origin + frame.x * center.x + frame.y * center.y;
    let facing = plane.1.dot(frame.z);
    if facing.abs() < 1e-6 {
        return Err(format!("{called} is square to the sketch's plane, so the sketch never reaches it"));
    }
    Ok((plane.0 - at).dot(plane.1) / facing)
}

/// How a sweep that runs along `along`, and not square to `frame`, leans:
/// what a point of it is moved by, across the sketch's plane, for each unit
/// of its height above that plane. See [`slanted`].
pub fn lean(frame: &Frame, along: Vec3) -> Outcome<Vec3> {
    let rise = along.dot(frame.z);
    if rise.abs() < 1e-9 {
        return Err("an extrusion cannot run along the plane of its sketch".into());
    }
    Ok(along * (1.0 / rise) - frame.z)
}

/// The plane a sweep square to `frame` is cut at so that, slanted by `lean`,
/// it is cut at `plane`: a sweep along a way of its own up to a plane is the
/// square one up to this plane, slanted afterwards.
pub fn unslanted(plane: (Point3, Vec3), frame: &Frame, lean: Vec3) -> Outcome<(Point3, Vec3)> {
    let n = frame.z;
    let origin = plane.0 - lean * (plane.0 - frame.origin).dot(n);
    let normal = (plane.1 + n * lean.dot(plane.1)).unit().ok_or("the plane has no normal")?;
    Ok((origin, normal))
}

/// `plane` mirrored in the plane of `frame`.
pub fn mirrored(plane: (Point3, Vec3), frame: &Frame) -> (Point3, Vec3) {
    let flip = |v: Vec3| v - frame.z * (2.0 * v.dot(frame.z));
    (frame.origin + flip(plane.0 - frame.origin), flip(plane.1))
}

/// Which face of the solid an extrusion goes up to, where it does not name
/// one: of those the line through the middle of its outline crosses ahead of
/// the sketch, the nearest or the farthest.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum UpTo {
    First,
    Last,
}

/// The face of `target` an extrusion goes up to: the one `spec` names, or the
/// one `up_to` finds, with what to call it in a message.
pub fn until_face(
    profiles: &[Profile],
    frame: &Frame,
    backward: bool,
    target: &Brep,
    spec: Option<&FaceSpec>,
    up_to: Option<UpTo>,
    way: Option<Vec3>,
) -> Outcome<Option<(FaceId, String)>> {
    if let Some(spec) = spec {
        return named(target, spec).map(Some);
    }
    let Some(which) = up_to else { return Ok(None) };
    Ok(Some((crossed(profiles, frame, backward, target, which, way)?, match which {
        UpTo::First => "the first face".to_string(),
        UpTo::Last => "the last face".to_string(),
    })))
}

/// The face of `target` that `spec` names, with what to call it in a
/// message.
pub fn named(target: &Brep, spec: &FaceSpec) -> Outcome<(FaceId, String)> {
    let id = faces_named(target, std::slice::from_ref(spec))?[0];
    let called = match spec {
        FaceSpec::Name(name) => name.clone(),
        FaceSpec::Id(_) => "the face".to_string(),
    };
    Ok((id, called))
}

/// The middle of `profiles` on their plane: the center of their area, holes
/// taken out, from the polygons their loops are drawn as.
fn middle(profiles: &[Profile]) -> Option<Vec2> {
    let (mut area, mut cx, mut cy) = (0.0, 0.0, 0.0);
    for profile in profiles {
        for lp in &profile.loops {
            let points = lp.polygon();
            for (i, a) in points.iter().enumerate() {
                let b = points[(i + 1) % points.len()];
                let cross = a.x * b.y - b.x * a.y;
                area += cross;
                cx += (a.x + b.x) * cross;
                cy += (a.y + b.y) * cross;
            }
        }
    }
    // Holes run the other way round, so their area is already taken out.
    (area.abs() > 1e-12).then(|| Vec2::new(cx / (3.0 * area), cy / (3.0 * area)))
}

/// The face of `target` that the line through the middle of `profiles`, along
/// the frame's normal (against it when `backward`), crosses nearest the
/// sketch or farthest from it, ahead of the sketch. As FreeCAD's "up to
/// first" and "up to last" find their face. With `way`, the line runs along
/// that instead, the way a sweep with a direction of its own does.
fn crossed(
    profiles: &[Profile],
    frame: &Frame,
    backward: bool,
    target: &Brep,
    which: UpTo,
    way: Option<Vec3>,
) -> Outcome<FaceId> {
    let center = middle(profiles).ok_or("the sketch's outline has no area")?;
    let from = frame.origin + frame.x * center.x + frame.y * center.y;
    let ahead = way.unwrap_or(frame.z);
    let along = if backward { -ahead } else { ahead };
    let rays = kernel(Rays::new(target))?;
    let hits = kernel(rays.cast(from, along, (0.0, f64::INFINITY)))?;
    // A crossing in the sketch's own plane is where it starts, not a face ahead.
    let ahead = hits.into_iter().filter(|hit| hit.t > 1e-6);
    let hit = match which {
        UpTo::First => ahead.min_by(|a, b| a.t.total_cmp(&b.t)),
        UpTo::Last => ahead.max_by(|a, b| a.t.total_cmp(&b.t)),
    };
    hit.map(|h| h.face).ok_or_else(|| "no face of the solid lies ahead of the sketch to go up to".to_string())
}

/// The plane of the flat face `id` of `target`, which `face` is what to call,
/// moved `offset` beneath the face, into the solid it bounds (out of it when
/// negative): a point of it, and the face's normal.
pub fn face_plane(target: &Brep, id: FaceId, face: &str, offset: f64) -> Outcome<(Point3, Vec3)> {
    let Surface::Plane(plane) = &target.face(id).surface else {
        return Err(format!("{face} is not flat, and a sketch is only extruded up to a flat face"));
    };
    let normal = plane.frame.z;
    let outward = if target.face(id).reversed { -normal } else { normal };
    Ok((plane.frame.origin - outward * offset, normal))
}

/// `frame` moved along its normal to where the line through the middle of
/// `profiles` meets `plane`: where a sweep that starts at the plane looks
/// ahead from for a face to go up to.
pub fn raised(profiles: &[Profile], frame: &Frame, plane: (Point3, Vec3)) -> Outcome<Frame> {
    Ok(frame.translated(frame.z * height(profiles, frame, plane, STARTS)?))
}

/// `profile`, on `frame`, swept square to its plane from the plane `start`
/// to the plane `end`, each a point and a normal and either tilted to the
/// sketch's: what a sweep is that starts at a plane of its own, or whose
/// second side goes up to a face. `behind` starts it that much further from
/// `end`. `begun` and `ended` are what to call `start` and `end` in a
/// message.
///
/// The kernel sweeps from a flat base square to the sweep, so this sweeps
/// past both planes and cuts off at each, as [`extrude_until`] does at a
/// tilted face. The cuts are the sweep's `start` and `end`.
pub fn extrude_between(
    profile: &Profile,
    frame: &Frame,
    start: (Point3, Vec3),
    begun: &str,
    end: (Point3, Vec3),
    behind: f64,
    ended: &str,
    feature: &str,
) -> Outcome<Brep> {
    for (plane, called) in [(start, begun), (end, ended)] {
        if plane.1.dot(frame.z).abs() < 1e-6 {
            return Err(format!("{called} is square to the sketch's plane, so the sketch never reaches it"));
        }
    }
    // How far along the sketch's normal each point of the outline is from
    // each plane, and from the one to the other.
    let height = |at: Point3, plane: (Point3, Vec3)| (plane.0 - at).dot(plane.1) / plane.1.dot(frame.z);
    let mut span = (f64::INFINITY, f64::NEG_INFINITY);
    let mut gap = (f64::INFINITY, f64::NEG_INFINITY);
    for point in profile.loops.iter().flat_map(|l| l.polygon()) {
        let at = frame.origin + frame.x * point.x + frame.y * point.y;
        let (a, b) = (height(at, start), height(at, end));
        span = (span.0.min(a.min(b)), span.1.max(a.max(b)));
        gap = (gap.0.min(b - a), gap.1.max(b - a));
    }
    if gap.0 * gap.1 < -1e-9 {
        return Err(format!("{ended} crosses {begun} within the sketch"));
    }
    let side = if gap.0.abs() > gap.1.abs() { gap.0.signum() } else { gap.1.signum() };
    if gap.0.abs().max(gap.1.abs()) + behind <= 1e-9 {
        return Err("its length is zero".into());
    }
    let toward = frame.z * side;
    let start = (start.0 - toward * behind, start.1);
    // Past both by as much again as they span, since the outline's curves
    // bulge a little beyond the points sampled above.
    let margin = (span.1 - span.0) + behind + 1.0;
    let base = frame.translated(frame.z * (span.0 - margin));
    // Under a name no face of a cut carries, whatever the feature is called.
    let working = format!("{feature}\u{1}");
    let swept = kernel(ctx::sweep::extrude(&cx(), profile, &base, span.1 - span.0 + 2.0 * margin, &working))?;
    let cut = |solid: &Brep, plane: (Point3, Vec3), ahead: Vec3, called: &str| -> Outcome<Brep> {
        let (with, against) = kernel(ctx::boolean::split(&cx(), solid, plane.0, plane.1))?;
        let mut kept = if plane.1.dot(ahead) > 0.0 { with } else { against };
        kept.rename_faces(|name| {
            Some(if name.feature == working { name.clone() } else { FaceName::new(working.as_str(), called) })
        });
        Ok(kept)
    };
    let begun = cut(&swept, start, toward, "start")?;
    let mut ended = cut(&begun, end, -toward, "end")?;
    ended.rename_faces(|name| Some(FaceName::new(feature, name.face.clone())));
    Ok(ended)
}

/// Each of `profiles`, on `frame`, swept along the frame's normal (against
/// it when `backward`) until it first crosses the boundary of `target`:
/// into it from outside, to be joined to it, or with `out_of` out of its
/// material, to be cut from it. The far end lies on whatever faces `target`
/// has there, flat or not, one or several: FreeCAD's "up to shape" of the
/// body. `behind` runs it that much the other way from the sketch as well.
pub fn extrude_to_solid(
    profiles: &[Profile],
    frame: &Frame,
    backward: bool,
    behind: f64,
    target: &Brep,
    out_of: bool,
    feature: &str,
) -> Outcome<Vec<Brep>> {
    let meet = if out_of { sweep::Meet::OutOf } else { sweep::Meet::Into };
    let mut parts = Vec::new();
    for profile in profiles {
        let mut part = kernel(ctx::sweep::extrude_to_next(&cx(), profile, frame, backward, target, meet, feature))?;
        if behind > 1e-9 {
            let back = kernel(ctx::sweep::extrude(&cx(), profile, frame, if backward { behind } else { -behind }, feature))?;
            part = kernel(ctx::boolean::union(&cx(), &part, &back))?;
        }
        parts.push(part);
    }
    Ok(parts)
}

/// `profile`, on `frame`, swept from `behind` the far side of its plane up to
/// face `id` of `target`, which `face` is what to call; or, with `offset`,
/// up to that face's plane moved `offset` beneath the face, into the solid it
/// bounds (out of it when negative).
///
/// The kernel has no sweep up to a chosen face (its `extrude_to_next` stops
/// at whichever face comes first), so this works for flat faces only, from
/// the face's plane: where that is parallel to the sketch's the sweep is as
/// long as the two are apart, and where it is tilted the sweep is run past
/// the plane and cut off at it.
#[allow(clippy::too_many_arguments)]
pub fn extrude_until(
    profile: &Profile,
    frame: &Frame,
    behind: f64,
    target: &Brep,
    id: FaceId,
    face: &str,
    offset: f64,
    feature: &str,
) -> Outcome<Brep> {
    let (origin, normal) = face_plane(target, id, face, offset)?;
    let facing = normal.dot(frame.z);
    if facing.abs() < 1e-6 {
        return Err(format!("{face} is square to the sketch's plane, so the sketch never reaches it"));
    }
    // How far along the sketch's normal each point of the outline is from
    // the face's plane.
    let mut reach = (f64::INFINITY, f64::NEG_INFINITY);
    for point in profile.loops.iter().flat_map(|l| l.polygon()) {
        let at = frame.origin + frame.x * point.x + frame.y * point.y;
        let distance = (origin - at).dot(normal) / facing;
        reach = (reach.0.min(distance), reach.1.max(distance));
    }
    let (near, far) = if reach.0.abs() <= reach.1.abs() { reach } else { (reach.1, reach.0) };
    if far.abs() <= 1e-9 {
        return Err(format!("{face} lies in the sketch's plane"));
    }
    if near * far < -1e-9 {
        return Err(format!("the plane of {face} crosses the sketch"));
    }
    let side = far.signum();
    let base = frame.translated(frame.z * (-side * behind));
    if (far - near).abs() <= 1e-9 {
        return kernel(ctx::sweep::extrude(&cx(), profile, &base, far + side * behind, feature));
    }
    // Tilted: past the plane by as much again as the outline spans, since
    // its curves bulge a little beyond the points sampled above.
    let long = far + side * (behind + (far - near).abs() + 1.0);
    let swept = kernel(ctx::sweep::extrude(&cx(), profile, &base, long, feature))?;
    let (above, below) = kernel(ctx::boolean::split(&cx(), &swept, origin, normal))?;
    Ok(if (frame.origin + frame.z * near - origin).dot(normal) * side < 0.0 { below } else { above })
}

/// Each of `profiles`, on `frame`, swept square to its plane up to face `id`
/// of `target`, which `face` is what to call and which is not flat: a
/// cylinder's side, a dish, any surface. With `offset` it stops that far
/// beneath the face, into the solid the face bounds (out of it when
/// negative), on the face's own offset surface, so that what is left between
/// is as thick everywhere. `behind` runs it that much the other way from the
/// sketch as well.
///
/// The sweep is run right past the solid and cut off by a thin slab of the
/// solid's own making: what the face sweeps moving a little on from where
/// the sweep is to stop, the way the sweep is going. What the sketch's end
/// of the sweep still reaches is kept. An outline that is not wholly over the
/// face passes the slab by, and is refused.
#[allow(clippy::too_many_arguments)]
pub fn extrude_to_curved(
    profiles: &[Profile],
    frame: &Frame,
    behind: f64,
    target: &Brep,
    id: FaceId,
    face: &str,
    offset: f64,
    feature: &str,
) -> Outcome<Vec<Brep>> {
    // Which way the face lies, and whether the sweep meets it coming out of
    // the solid or going into it: from the middle of the outlines, or where
    // that looks past the face, from the middle of each, then from each
    // corner.
    let mut from: Vec<Vec2> = middle(profiles).into_iter().collect();
    from.extend(profiles.iter().filter_map(|profile| middle(std::slice::from_ref(profile))));
    from.extend(profiles.iter().flat_map(|profile| profile.loops.iter().flat_map(|l| l.polygon())));
    // The face is every face that carries its names: a face turned the
    // whole way round is two or more of them, each a part of the one
    // surface, and the sketch may lie over any.
    let whole: Vec<FaceId> = target
        .face_ids()
        .filter(|&other| target.face(other).shell.is_some() && target.face(other).names == target.face(id).names)
        .collect();
    let rays = kernel(Rays::new(target))?;
    // As far as the solid reaches from the sketch: a ray with no end finds
    // the faces that are planes, cylinders and the like, and not a spline's.
    let bounds = measure::bbox(target);
    let length = bounds.diagonal() + bounds.center().dist(frame.origin) + 1.0;
    let reach = length + from.iter().map(|at| at.x.hypot(at.y)).fold(0.0, f64::max);
    let mut met: Option<(f64, Vec3, Vec3)> = None;
    for at in from {
        let at = frame.origin + frame.x * at.x + frame.y * at.y;
        for along in [frame.z, -frame.z] {
            for hit in kernel(rays.cast(at, along, (0.0, reach)))? {
                if whole.contains(&hit.face) && met.is_none_or(|nearest| hit.t < nearest.0) {
                    met = Some((hit.t, along, hit.normal));
                }
            }
        }
        if met.is_some() {
            break;
        }
    }
    let (_, along, outward) = met.ok_or_else(|| format!("no part of the sketch lies over {face}"))?;
    let leaving = outward.dot(along) > 0.0;
    // The slab: thin beside the solid, and thick enough to be a solid.
    let thick = (bounds.diagonal() * 0.01).clamp(0.1, 1.0);
    let moved = |by: f64| -> Outcome<Brep> {
        if by.abs() < 1e-12 {
            return Ok(target.clone());
        }
        #[allow(clippy::disallowed_types)]
        let faces: std::collections::HashMap<FaceId, f64> = whole.iter().map(|&part| (part, by)).collect();
        let out = kernel(ctx::edit::offset_faces(&cx(), target, &faces)).map_err(|why| format!("{face} cannot be offset that far: {why}"))?;
        if out.solid_ids().next().is_none() {
            return Err(format!("{face} closes before it is offset that far"));
        }
        Ok(out)
    };
    // Beneath the face is against its outward normal.
    let stop = -offset;
    let (outer, inner) = if leaving { (moved(stop + thick)?, moved(stop)?) } else { (moved(stop)?, moved(stop - thick)?) };
    let slab = kernel(ctx::boolean::difference(&cx(), &outer, &inner))?;
    let backward = along.dot(frame.z) < 0.0;
    // Under a name no face of the slab carries, whatever the feature is called.
    let working = format!("{feature}\u{1}");
    let mut parts = Vec::new();
    for profile in profiles {
        let long = kernel(ctx::sweep::extrude(&cx(), profile, frame, if backward { -length } else { length }, &working))?;
        let pieces = kernel(ctx::boolean::difference(&cx(), &long, &slab))?;
        let carries = |solid, cap: &str| {
            let name = FaceName::new(working.as_str(), cap);
            pieces.solid_faces(solid).iter().any(|&f| pieces.face(f).names.contains(&name))
        };
        let touching: Vec<_> = pieces.solid_ids().filter(|&solid| carries(solid, FaceName::START)).collect();
        if touching.is_empty() {
            return Err(format!("{face}, moved that far, lies in the sketch's plane or behind it"));
        }
        if touching.iter().any(|&solid| carries(solid, FaceName::END)) {
            return Err(format!("the sketch's outline is not wholly over {face}: part of it passes the face by"));
        }
        let mut part = boolean::solids_of(&pieces, &touching);
        // Where the slab cut it is its end.
        part.rename_faces(|name| {
            Some(if name.feature == working {
                FaceName::new(feature, name.face.clone())
            } else {
                FaceName::new(feature, FaceName::END)
            })
        });
        if behind > 1e-9 {
            let back = kernel(ctx::sweep::extrude(&cx(), profile, frame, if backward { behind } else { -behind }, feature))?;
            part = kernel(ctx::boolean::union(&cx(), &part, &back))?;
        }
        parts.push(part);
    }
    Ok(parts)
}

/// `profile`, on `frame`, swept from `from` to `to` along the frame's normal
/// with its sides leaning out from square by `taper` radians: the first for
/// what lies behind the sketch plane, the second for what lies ahead of it,
/// each measured from the plane. A positive angle widens the solid away from
/// the plane, and its holes with it, as FreeCAD tapers a pad.
///
/// Each part is swept straight and its sides then drafted about the sketch
/// plane, which tilts a flat side and turns a round one into a cone. A part
/// either side of the plane is drafted on its own and the two are joined.
pub fn tapered(profile: &Profile, frame: &Frame, from: f64, to: f64, taper: [f64; 2], feature: &str) -> Outcome<Brep> {
    let mut parts = Vec::new();
    // Ahead of the plane, then behind it: where each runs, its angle, and the
    // way away from the plane.
    for (low, high, angle, away) in [(from.max(0.0), to, taper[1], frame.z), (from, to.min(0.0), taper[0], -frame.z)] {
        if high - low <= 1e-9 {
            continue;
        }
        let base = frame.translated(frame.z * low);
        let mut part = kernel(ctx::sweep::extrude(&cx(), profile, &base, high - low, feature))?;
        if angle.abs() > 1e-12 {
            let neutral = kernel(Frame::from_axis(frame.origin, away))?;
            // A draft's positive angle narrows the solid along its pull. The
            // outline's walls lean out, and a hole's walls, whose outside is
            // the hole, lean the other way so that the hole widens as well.
            for (loops, lean) in [(&profile.loops[..1], -angle), (&profile.loops[1..], angle)] {
                let names: Vec<FaceName> = loops
                    .iter()
                    .flat_map(|lp| lp.segments.iter())
                    .flat_map(|s| s.names.iter().map(|n| FaceName::new(feature, n)))
                    .collect();
                let walls: Vec<FaceId> = part
                    .face_ids()
                    .filter(|&id| part.face(id).shell.is_some())
                    .filter(|&id| part.face(id).names.iter().any(|n| names.contains(n)))
                    .collect();
                if !walls.is_empty() {
                    part = kernel(ctx::edit::draft(&cx(), &part, &walls, &neutral, lean))?;
                }
            }
        }
        parts.push(part);
    }
    match parts.len() {
        0 => Err("its length is zero".into()),
        1 => Ok(parts.remove(0)),
        _ => kernel(ctx::boolean::union(&cx(), &parts[0], &parts[1])),
    }
}

/// `body`, swept square to `frame`, slanted to run along `along` instead: each
/// point moved across the sketch's plane in proportion to its height above
/// it, so that the sketch's plane stays where it is and every plane parallel
/// to it keeps its height. A line stays a line and a circle becomes an
/// ellipse, exactly.
pub fn slanted(body: &Brep, frame: &Frame, along: Vec3) -> Outcome<Brep> {
    leaned(body, frame, lean(frame, along)?)
}

/// `body` with each point moved by `s` for each unit of its height above the
/// plane of `frame`, where `s` lies in that plane: what [`slanted`] does with
/// a sweep's lean, and with the lean turned round undoes, as a solid a
/// slanted sweep is to stop at is taken back to where a square one meets it.
pub fn leaned(body: &Brep, frame: &Frame, s: Vec3) -> Outcome<Brep> {
    let n = frame.z;
    // p ↦ p + ((p − o)·n) s, where s takes the normal to the way it runs.
    let (sa, na) = (s.to_array(), n.to_array());
    let m: [[f64; 3]; 3] = std::array::from_fn(|i| std::array::from_fn(|j| f64::from(i == j) + sa[i] * na[j]));
    let o: Point3 = frame.origin;
    let t = s * -(o.dot(n));
    kernel(ctx::edit::affine(&cx(), body, &Affine { m, t }))
}

/// The angle, in radians, `profile` on `frame` turns right-handed about the
/// line through `origin` along the unit `axis` before it reaches face `id`
/// of `target`, which `face` is what to call: a flat face whose plane holds
/// the axis, so that the whole outline reaches it at once, as a revolution up
/// to a face does. The face is on one side of the axis; the angle is to that
/// side, from the middle of the outline.
pub fn angle_until(
    profiles: &[Profile],
    frame: &Frame,
    origin: Point3,
    axis: Vec3,
    target: &Brep,
    id: FaceId,
    face: &str,
) -> Outcome<f64> {
    let Surface::Plane(plane) = &target.face(id).surface else {
        return Err(format!("{face} is not flat, and a revolution here goes up to a flat face through its axis"));
    };
    let m = plane.frame.z;
    if m.dot(axis).abs() > 1e-9 || (origin - plane.frame.origin).dot(m).abs() > 1e-7 {
        return Err(format!("{face} does not hold the axis, and a revolution here goes up to a face through it"));
    }
    let center = middle(profiles).ok_or("the sketch's outline has no area")?;
    let from = radial(frame.origin + frame.x * center.x + frame.y * center.y, origin, axis)
        .ok_or("the middle of the outline is on the axis")?;
    // Which side of the axis the face is on: its points, away from the axis.
    let mut to = Vec3::new(0.0, 0.0, 0.0);
    for &lp in &target.face(id).loops {
        for &c in &target.lp(lp).coedges {
            let edge = target.edge(target.coedge(c).edge);
            for end in [edge.start, edge.end] {
                let p = target.vertex(end).point;
                let off = p - origin - axis * (p - origin).dot(axis);
                to = to + off;
            }
        }
    }
    let to = to.unit().ok_or_else(|| format!("{face} lies on both sides of the axis"))?;
    let angle = from.cross(to).dot(axis).atan2(from.dot(to));
    let angle = if angle <= 1e-9 { angle + std::f64::consts::TAU } else { angle };
    if angle >= std::f64::consts::TAU - 1e-9 {
        return Err(format!("{face} lies in the sketch's plane"));
    }
    Ok(angle)
}

/// The unit vector from the axis through `origin` along the unit `axis` out
/// to `p`, square to the axis; none where `p` is on it.
fn radial(p: Point3, origin: Point3, axis: Vec3) -> Option<Vec3> {
    let off = p - origin;
    (off - axis * off.dot(axis)).unit()
}

/// `profile` on `frame` turned right-handed about the line through `origin`
/// along `axis` up to where it first meets `target`, or last: for `First`,
/// until it first goes into the solid, or when `out_of`, until it first comes
/// out of it, as a groove that starts in the material does; for `Last`, until
/// it comes out of the solid for the last time within a turn, which joined to
/// the solid is the same as up to where it last goes in. The swept solid
/// alone, to be joined to `target` or cut from it.
pub fn turned_until(
    profile: &Profile,
    frame: &Frame,
    origin: Point3,
    axis: Vec3,
    target: &Brep,
    which: UpTo,
    out_of: bool,
    feature: &str,
) -> Outcome<Brep> {
    if which == UpTo::First {
        let meet = if out_of { sweep::Meet::OutOf } else { sweep::Meet::Into };
        return kernel(ctx::sweep::revolve_to_next(&cx(), profile, frame, origin, axis, target, meet, feature));
    }
    // Most of a turn, less what follows its last time out of the solid: the
    // piece outside it that carries the far end and not the start.
    let long = kernel(ctx::sweep::revolve(&cx(), profile, frame, origin, axis, std::f64::consts::TAU * 359.0 / 360.0, feature))?;
    let outside = kernel(ctx::boolean::difference(&cx(), &long, target))?;
    let carries = |s, cap: &str| {
        let name = FaceName::new(feature, cap);
        outside.solid_faces(s).iter().any(|&f| outside.face(f).names.contains(&name))
    };
    let solids: Vec<_> = outside.solid_ids().collect();
    if solids.iter().any(|&s| carries(s, FaceName::START) && carries(s, FaceName::END)) {
        return Err("the turn goes all the way round without meeting the solid".into());
    }
    let trailing: Vec<_> = solids.into_iter().filter(|&s| carries(s, FaceName::END)).collect();
    if trailing.is_empty() {
        return Err("the turn is still in the solid when it comes round to its start".into());
    }
    kernel(ctx::boolean::difference(&cx(), &long, &boolean::solids_of(&outside, &trailing)))
}
