// SPDX-License-Identifier: Apache-2.0

//! Sheet metal: a flange bent up along an edge of a sheet, and a bent sheet
//! laid flat.
//!
//! A sheet here is nothing the kernel knows about. It is a solid whose two
//! large faces are a thickness apart, and both operations read that from the
//! solid they are given: a bend from the edge it is told, an unfolding from
//! the face it is told to keep still. So a sheet may be made by anything (an
//! extrusion, an import) and cut by anything between its bends.

use std::{
    collections::HashSet,
    f64::consts::{FRAC_PI_2, PI, TAU},
};

use serde::Deserialize;
use springrep::{
    ctx,
    geom::{Curve, Surface},
    math::{Frame, Point3, Transform, Vec2, Vec3},
    profile::{
        NamedSegment, Names, Profile,
        region::{Geom, Loop, Op as RegionOp, Region, Seg},
    },
    rays::Rays,
    topo::{Brep, CoedgeId, EdgeId, FaceId, FaceName},
};

use crate::{EdgeSpec, FaceSpec, Outcome, cx, face_numbered, faces_named, kernel, together};

/// How nearly two unit directions must agree to be taken as one.
const ALIGNED: f64 = 1e-7;
/// The shortest length that is a length: thinner sheet, a narrower flange
/// or a shorter edge than this is none.
const LEAST: f64 = 1e-7;

/// Where a wall stands against the edge it is bent along: how far past
/// the edge its bend starts, or how far back from it, as the SheetMetal
/// add-on's `BendType` says.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Position {
    /// At the edge: the whole of the bend is outside the sheet.
    #[default]
    Outside,
    /// Back by the thickness and the radius, so that a wall at a right
    /// angle has its outer face where the edge was.
    Inside,
    /// Back by the radius, so that a wall at a right angle has its inner
    /// face where the edge was and its thickness outside.
    ThicknessOutside,
    /// Past the edge by the bend's `offset`, over a strip of sheet added
    /// for it, or back from it where that is negative.
    Offset,
}

/// What a wall's length is measured to, as the add-on's `LengthSpec`
/// says. Each but the leg is the leg and a little more, which comes off.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum LengthTo {
    /// The flat of the wall alone, from where the bend ends.
    #[default]
    Leg,
    /// From where the outer faces of the sheet and the wall would meet
    /// with no bend between: (radius + thickness) · tan(angle / 2) more.
    OuterSharp,
    /// From where their inner faces would meet: radius · tan(angle / 2)
    /// more.
    InnerSharp,
    /// From the outside of the bend, square to the wall: the radius and
    /// the thickness more for a bend of a right angle or more, and for
    /// less as to the outer sharp.
    Tangent,
}

/// What the end of a relief cut is, deepest into the sheet, as the
/// add-on's `reliefType` says.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum ReliefShape {
    /// Square across.
    #[default]
    Rectangle,
    /// Round: a half circle as wide as the relief where it is deep enough
    /// for one, and where it is not, the arc through its corners as deep
    /// as it is.
    Round,
}

/// The slot cut into the sheet beside each end of a bend, in its gap, so
/// that the bend does not tear the sheet there, as the add-on's `smBend`
/// cuts it: `width` along the edge, from where the bend ends out into the
/// gap, and `depth` into the sheet from where the bend starts, through the
/// thickness. One is cut only at an end whose gap is more than `least_gap`,
/// and only where it has a width and a depth.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
#[serde(default)]
pub struct Relief {
    pub shape: ReliefShape,
    pub width: f64,
    pub depth: f64,
    /// Where it is given, the width and the depth are each this many
    /// times the thickness instead.
    pub factor: Option<f64>,
    pub least_gap: f64,
}

impl Default for Relief {
    /// None: no width and no depth, and the add-on's least gap.
    fn default() -> Self {
        Self { shape: ReliefShape::Rectangle, width: 0.0, depth: 0.0, factor: None, least_gap: 1.0 }
    }
}

/// The furthest a wall's end is mitered from square, as the add-on holds it.
pub const MITER_MOST: f64 = 80.0 * PI / 180.0;

/// A flange along an edge of a sheet.
pub struct Bend<'a> {
    /// The edge: where the sheet's face meets the face that is its
    /// thickness.
    pub edge: &'a EdgeSpec,
    /// Radians. The flange comes up on the side of the sheet's face the
    /// edge is on; with a negative angle it goes down on the other.
    pub angle: f64,
    /// The radius of the inside of the bend. With none the bend is a
    /// wedge of the sheet's thickness about the line its inside comes to.
    pub radius: f64,
    /// How far the flat of the flange runs on past the bend, measured to
    /// what `length_to` says.
    pub length: f64,
    pub length_to: LengthTo,
    /// Where the bend starts against the edge.
    pub position: Position,
    /// How far past the edge the bend starts, for `Position::Offset`.
    pub offset: f64,
    /// How far in from each end of the edge the bend starts.
    pub gap: [f64; 2],
    /// How far past each end of the bend the flat of the flange runs.
    pub extend: [f64; 2],
    /// The reliefs cut beside the bend, where its gaps are wide enough.
    pub relief: Relief,
    /// Radians: how far each end of the flat of the flange is turned in
    /// from square to the edge, about its corner at the bend, so that the
    /// flat narrows as it runs out (or widens, where negative). The bend
    /// itself is square.
    pub miter: [f64; 2],
    pub name: &'a str,
}

/// The way a flat face looks out of its solid.
fn outward(body: &Brep, face: FaceId) -> Option<Vec3> {
    let f = body.face(face);
    let Surface::Plane(plane) = &f.surface else { return None };
    Some(if f.reversed { -plane.frame.z } else { plane.frame.z })
}

fn coedges(body: &Brep, face: FaceId) -> impl Iterator<Item = CoedgeId> + '_ {
    body.face(face).loops.iter().flat_map(|&lp| body.lp(lp).coedges.iter().copied())
}

/// The face on the other side of `edge` from `face`, where there is one.
fn across(body: &Brep, edge: EdgeId, face: FaceId) -> Option<FaceId> {
    let uses = body.edge_uses(edge);
    if uses.len() != 2 {
        return None;
    }
    uses.iter().map(|&c| body.coedge_face(c)).find(|&f| f != face)
}

/// The edges `spec` says: where a face of one name meets a face of the
/// other, or the two of a numbered pair meet.
fn edges_said(body: &Brep, spec: &EdgeSpec) -> Outcome<Vec<EdgeId>> {
    let mut pairs: Vec<(Vec<FaceId>, Vec<FaceId>)> = Vec::new();
    if spec.between.is_empty() {
        pairs.push((
            faces_named(body, &[FaceSpec::Name(spec.a.clone())])?,
            faces_named(body, &[FaceSpec::Name(spec.b.clone())])?,
        ));
    } else {
        for [a, b] in &spec.between {
            pairs.push((vec![face_numbered(body, *a)?], vec![face_numbered(body, *b)?]));
        }
    }
    let mut out = Vec::new();
    for e in body.edge_ids() {
        if body.edge(e).is_degenerate() {
            continue;
        }
        let on: Vec<FaceId> = body.edge_uses(e).iter().map(|&c| body.coedge_face(c)).collect();
        let [x, y] = on[..] else { continue };
        let joins = pairs
            .iter()
            .any(|(a, b)| (a.contains(&x) && b.contains(&y)) || (a.contains(&y) && b.contains(&x)));
        if joins {
            out.push(e);
        }
    }
    Ok(out)
}

/// How deep `body` runs behind its face looking out along `normal`, at a
/// point `at` of its edge with the face looking out along `other`: from
/// just inside the edge, straight in from the face to where the ray leaves
/// the solid.
fn depth(body: &Brep, rays: &Rays, at: Point3, normal: Vec3, other: Vec3) -> Outcome<f64> {
    let step = LEAST.sqrt();
    let start = at - normal * step - other * step;
    let mut far: f64 = 1.0;
    for e in body.edge_ids() {
        let edge = body.edge(e);
        for v in [edge.start, edge.end] {
            far = far.max(2.0 * (body.vertex(v).point - start).norm() + 1.0);
        }
    }
    let hits = rays.cast(start, -normal, (0.0, far)).map_err(|e| e.to_string())?;
    hits.iter()
        .find(|hit| hit.t > step * 1e-3)
        .map(|hit| hit.t + step)
        .ok_or_else(|| "the bend's edge is not on the outside of a solid".into())
}

/// `body` with a flange bent up along one of its edges: the strip of the
/// sheet's thickness along the edge turned about the bend's axis, and past
/// it a flat wall as thick, joined on.
///
/// Set back from the edge, the sheet is first cut back that far between
/// the gaps and bent from where it then ends; set out past it, a strip of
/// sheet as wide is added first and bent from its end. As the add-on cuts
/// it, the cut back reaches on past each end of the bend into the gap by as
/// much as a relief is wide, or the whole of the gap where the wall is
/// extended at that end.
///
/// At an end whose gap is wide enough a relief is cut beside the bend (see
/// [`Relief`]); a wall's ends may be mitered (see [`Bend::miter`]).
///
/// The faces it makes are `face` and `back` (the wall's, carrying on the
/// sheet's face the edge is on and the one behind it), `side1`, `side2`
/// and `end` (the wall's edges; the next bend is along `end`, which a wall
/// mitered to a point has none of), `shoulder` (what shows of the wall's
/// near edge where it is wider than the bend), and `bendFace`,
/// `bendBack`, `bendSide1` and `bendSide2` of the bend itself (with no
/// radius there is no `bendFace` going up, nor `bendBack` going down: the
/// inside is a line). A cut back leaves `notchSide1` and `notchSide2`
/// beside the bend; a strip set out is `stripFace`, `stripBack`,
/// `stripSide1` and `stripSide2`; a relief at end 1 leaves
/// `relief1Side1`, `relief1Side2` and `relief1End`, and at end 2 the
/// same of `relief2`. Ends are numbered along the edge as it runs
/// counterclockwise round the sheet's face, seen from outside.
pub fn bend(body: &Brep, b: &Bend) -> Outcome<Brep> {
    let found = edges_said(body, b.edge)?;
    let edge = match found[..] {
        [one] => one,
        [] => return Err("the faces of the bend's edge do not meet".into()),
        _ => return Err(format!("the bend's edge is {} edges: say which", found.len())),
    };
    let e = body.edge(edge);
    let Some(Curve::Line(_)) = &e.curve else {
        return Err("a bend is along a straight edge".into());
    };
    let (p, q) = (body.vertex(e.start).point, body.vertex(e.end).point);
    let on: Vec<FaceId> = body.edge_uses(edge).iter().map(|&c| body.coedge_face(c)).collect();
    let (Some(n0), Some(n1)) = (outward(body, on[0]), outward(body, on[1])) else {
        return Err("a bend is along an edge between two flat faces".into());
    };
    if n0.dot(n1).abs() > ALIGNED.sqrt() {
        return Err("a bend is along a square edge of a sheet".into());
    }
    // Of the two faces, the sheet's is the one the solid runs less deep
    // behind, at the middle of the edge, and how deep is how thick the
    // sheet is; behind the other is the whole sheet. (How far each face
    // reaches is no guide: a wall already bent flush with a face of the
    // sheet is one face with it.)
    let rays = kernel(Rays::new(body))?;
    let middle = p + (q - p) * 0.5;
    let (d0, d1) = (depth(body, &rays, middle, n0, n1)?, depth(body, &rays, middle, n1, n0)?);
    let (across_normal, sheet_normal, thickness) = if d0 <= d1 { (n1, n0, d0) } else { (n0, n1, d1) };
    if thickness < LEAST {
        return Err("the sheet has no thickness at the bend's edge".into());
    }
    if b.radius.is_nan() || b.radius < 0.0 {
        return Err("a bend's radius is not negative".into());
    }
    let sharp = b.radius < LEAST;
    let along = kernel(across_normal.cross(sheet_normal).unit().ok_or_else(|| {
        springrep::Error::InvalidInput("the bend's edge lies in no plane".into())
    }))?;
    let (start, length) = if (q - p).dot(along) > 0.0 { (p, (q - p).norm()) } else { (q, (p - q).norm()) };
    let (from, to) = (b.gap[0], length - b.gap[1]);
    if b.gap[0] < 0.0 || b.gap[1] < 0.0 || to - from < LEAST {
        return Err("the gaps leave nothing of the edge to bend".into());
    }
    let turn = b.angle.abs();
    if turn >= TAU - 1e-9 {
        return Err("a bend is less than a whole turn".into());
    }
    let wall_length = leg(b, turn, thickness)?;
    let (relief_width, relief_depth) = match b.relief.factor {
        Some(factor) => (factor * thickness, factor * thickness),
        None => (b.relief.width, b.relief.depth),
    };
    if [relief_width, relief_depth].iter().any(|x| x.is_nan() || *x < 0.0) {
        return Err("a relief's width and depth are not negative".into());
    }
    if b.miter.iter().any(|m| m.is_nan() || m.abs() > MITER_MOST + 1e-9) {
        return Err("a wall's end is mitered no more than 80° from square".into());
    }
    let past = match b.position {
        Position::Outside => 0.0,
        Position::Inside => -(thickness + b.radius),
        Position::ThicknessOutside => -b.radius,
        Position::Offset => b.offset,
    };
    // A strip of the sheet's thickness over the bend's width, `x` along
    // the edge and `y` into the thickness, its sides named after `side`,
    // in camel case: `bendFace`, or `face` for none.
    let strip = |from: f64, to: f64, side: &str| {
        let named = |word: &str| if side.is_empty() { word.to_string() } else { format!("{side}{}{}", word[..1].to_uppercase(), &word[1..]) };
        let names = [named("face"), named("side2"), named("back"), named("side1")];
        Profile::polygon(
            &[Vec2::new(from, 0.0), Vec2::new(to, 0.0), Vec2::new(to, thickness), Vec2::new(from, thickness)],
            &names.iter().map(String::as_str).collect::<Vec<_>>(),
        )
    };

    let mut sheet = body.clone();
    let mut parts = Vec::new();
    // Each relief, in the plane of the sheet's face: x along the edge and
    // y out of it, cut down through the thickness. It is as deep as it is
    // told from where the bend starts, and on out from there to the edge
    // where that is set back.
    let face_frame = kernel(Frame::new(start, sheet_normal, along))?;
    for end in 0..2 {
        if b.gap[end] <= b.relief.least_gap || relief_width < LEAST || relief_depth < LEAST || past - relief_depth > -LEAST {
            continue;
        }
        let (x0, x1) = if end == 0 { (from - relief_width, from) } else { (to, to + relief_width) };
        let outline = relief(b.relief.shape, x0, x1, past, relief_depth, past.max(0.0), end + 1);
        let cut = kernel(ctx::sweep::extrude(&cx(), &outline, &face_frame, -thickness, b.name))?;
        sheet = kernel(ctx::boolean::difference(&cx(), &sheet, &cut))?;
    }
    if past.abs() > LEAST {
        // x along the edge, y into the thickness, z out of the sheet's edge.
        let at = kernel(Frame::new(start, across_normal, along))?;
        if past < 0.0 {
            // Past each end of the bend by a relief's width, or to the end
            // of the edge where the wall is extended there; never further
            // than the gap.
            let reach = |end: usize| if b.extend[end] > LEAST { b.gap[end] } else { relief_width.min(b.gap[end]) };
            let mut cut =
                kernel(ctx::sweep::extrude(&cx(), &strip(from - reach(0), to + reach(1), "notch"), &at, past, b.name))?;
            // What is left of the sheet ends at the cut's far end, where
            // the bend starts.
            cut.rename_faces(|name| {
                [if name.face == FaceName::END { FaceName::new(&name.feature, "notchEnd") } else { name.clone() }]
            });
            sheet = kernel(ctx::boolean::difference(&cx(), &sheet, &cut))?;
        } else {
            let mut added = kernel(ctx::sweep::extrude(&cx(), &strip(from, to, "strip"), &at, past, b.name))?;
            // Its ends are inside: one against the sheet, one the bend's.
            added.rename_faces(|name| {
                (name.face != FaceName::START && name.face != FaceName::END).then(|| name.clone())
            });
            parts.push(added);
        }
    }
    let start = start + across_normal * past;
    // x along the edge, y into the thickness, z out of the sheet's edge.
    let frame = kernel(Frame::new(start, across_normal, along))?;
    let (center, axis) = if b.angle >= 0.0 {
        (start + sheet_normal * b.radius, along)
    } else {
        (start - sheet_normal * (b.radius + thickness), -along)
    };

    if turn > 1e-9 {
        let mut bent = if sharp {
            wedge(center, along, sheet_normal, b.angle, thickness, from, to, b.name)?
        } else {
            kernel(ctx::sweep::revolve(&cx(), &strip(from, to, "bend"), &frame, center, axis, turn, b.name))?
        };
        // With no wall past it the bend's far end is the flange's.
        bent.rename_faces(|name| {
            (name.face != FaceName::START).then(|| name.clone())
        });
        parts.push(bent);
    }
    if wall_length > LEAST {
        let (from, to) = (from - b.extend[0], to + b.extend[1]);
        if to - from < LEAST {
            return Err("the flange has no width".into());
        }
        let mut wall = if b.miter == [0.0; 2] {
            let mut wall = kernel(ctx::sweep::extrude(&cx(), &strip(from, to, ""), &frame, wall_length, b.name))?;
            wall.rename_faces(|name| {
                [if name.face == FaceName::START { FaceName::new(&name.feature, "shoulder") } else { name.clone() }]
            });
            wall
        } else {
            mitered(&start, sheet_normal, along, from, to, wall_length, b.miter, thickness, b.name)?
        };
        if turn > 1e-9 {
            wall.transform(&Transform::rotation(center, axis, turn));
        }
        parts.push(wall);
    } else if turn <= 1e-9 {
        return Err("a bend needs an angle or a length".into());
    }
    parts.insert(0, sheet);
    kernel(ctx::boolean::union_all(&cx(), &parts.iter().collect::<Vec<_>>()))
}

/// How long the flat of `b`'s wall is, its length measured to what it is
/// told, for a bend through `turn` of a sheet `thickness` thick.
fn leg(b: &Bend, turn: f64, thickness: f64) -> Outcome<f64> {
    let (r, t) = (b.radius, thickness);
    let to_sharp = |inside: f64| {
        if turn >= PI - 1e-9 {
            return Err("a wall bent through half a turn or more has no sharp to measure to".to_string());
        }
        Ok(inside * (turn / 2.0).tan())
    };
    let more = match b.length_to {
        LengthTo::Leg => 0.0,
        LengthTo::OuterSharp => to_sharp(r + t)?,
        LengthTo::InnerSharp => to_sharp(r)?,
        LengthTo::Tangent if turn >= FRAC_PI_2 - 1e-12 => r + t,
        LengthTo::Tangent => to_sharp(r + t)?,
    };
    let leg = b.length - more;
    if leg < -LEAST {
        return Err(format!(
            "measured as it is told, the wall is {:.4} shorter than the bend takes up",
            -leg
        ));
    }
    Ok(leg.max(0.0))
}

/// The outline of the relief at end `end`, from `x0` to `x1` along the edge,
/// with y out of the sheet's edge: from `top` down to `depth` past `start`,
/// where the bend starts, ending square or round as `shape` says. Round, it
/// is as smBend's `smMakeReliefFace` draws it: square sides down to where a
/// half circle as wide as it ends it as deep as it is told, or where it is
/// too shallow for that, the arc through its corners where the bend starts
/// and through the middle of its end.
fn relief(shape: ReliefShape, x0: f64, x1: f64, start: f64, depth: f64, top: f64, end: usize) -> Profile {
    let name = |what: &str| format!("relief{end}{}{}", what[..1].to_uppercase(), &what[1..]);
    let (half, middle) = ((x1 - x0) / 2.0, (x0 + x1) / 2.0);
    // Where the square sides come down to, and the end between them.
    let (low, bottom) = match shape {
        ReliefShape::Rectangle => {
            let low = start - depth;
            (low, NamedSegment::line(Vec2::new(x0, low), Vec2::new(x1, low), &name("end")))
        }
        ReliefShape::Round if depth - half > 1e-7 => {
            let low = start - (depth - half);
            (low, NamedSegment::arc(Vec2::new(middle, low), half, PI, PI, &name("end")))
        }
        ReliefShape::Round => {
            // The circle through both corners and the middle of the end.
            let radius = (half * half + depth * depth) / (2.0 * depth);
            let center = Vec2::new(middle, start - depth + radius);
            let from = (start - center.y).atan2(x0 - middle);
            let sweep = ((start - center.y).atan2(x1 - middle) - from).rem_euclid(TAU);
            (start, NamedSegment::arc(center, radius, from, sweep, &name("end")))
        }
    };
    let mut segments = Vec::new();
    if top - low > LEAST {
        segments.push(NamedSegment::line(Vec2::new(x0, top), Vec2::new(x0, low), &name("side1")));
    }
    segments.push(bottom);
    if top - low > LEAST {
        segments.push(NamedSegment::line(Vec2::new(x1, low), Vec2::new(x1, top), &name("side2")));
    }
    segments.push(NamedSegment::line(Vec2::new(x1, top), Vec2::new(x0, top), &name("top")));
    Profile::outline(segments)
}

/// The flat of a wall whose ends are mitered: from `from` to `to` along the
/// edge where it meets the bend, at `start`, `length` out, and each end
/// turned in from square by `miter` about its corner there, as smBend's
/// `smMakeFace` draws it; a wall mitered so far that its ends meet is the
/// triangle they make, and has no `end`. It is laid as an unbent wall is,
/// on from the sheet's edge in the plane of its face, and is named as the
/// unmitered one is.
#[allow(clippy::too_many_arguments)]
fn mitered(
    start: &Point3,
    sheet_normal: Vec3,
    along: Vec3,
    from: f64,
    to: f64,
    length: f64,
    miter: [f64; 2],
    thickness: f64,
    name: &str,
) -> Outcome<Brep> {
    // x along the edge, y out of the sheet's edge, z out of its face.
    let frame = kernel(Frame::new(*start, sheet_normal, along))?;
    let (in0, in1) = (miter[0].tan(), miter[1].tan());
    let (far0, far1) = (from + length * in0, to - length * in1);
    let profile = if far1 - far0 > LEAST {
        Profile::polygon(
            &[Vec2::new(from, 0.0), Vec2::new(to, 0.0), Vec2::new(far1, length), Vec2::new(far0, length)],
            &["shoulder", "side2", "wallEnd", "side1"],
        )
    } else {
        let height = (to - from) / (in0 + in1);
        Profile::polygon(
            &[Vec2::new(from, 0.0), Vec2::new(to, 0.0), Vec2::new(from + height * in0, height)],
            &["shoulder", "side2", "side1"],
        )
    };
    // Down through the thickness, so its start is the sheet's face carried on.
    let mut wall = kernel(ctx::sweep::extrude(&cx(), &profile, &frame, -thickness, name))?;
    wall.rename_faces(|n| {
        let face = match n.face.as_str() {
            FaceName::START => "face",
            FaceName::END => "back",
            "wallEnd" => FaceName::END,
            other => other,
        };
        [FaceName::new(&n.feature, face)]
    });
    Ok(wall)
}

/// A bend with no inside radius: a wedge as wide as from `from` to `to`
/// along the edge and as round as the sheet is thick, its point on the
/// line through `center` the bend turns about. It is extruded from a
/// sector rather than revolved, since its profile would touch its axis.
#[allow(clippy::too_many_arguments)]
fn wedge(
    center: Point3,
    along: Vec3,
    sheet_normal: Vec3,
    angle: f64,
    thickness: f64,
    from: f64,
    to: f64,
    name: &str,
) -> Outcome<Brep> {
    // Up, the point is on the sheet's face and the wedge starts down
    // through the thickness, turning about the edge; down, the point is on
    // the face behind, the wedge starts up through the thickness, and it
    // turns the other way. Seen down the edge, up is counterclockwise.
    let (into, sweep, round) =
        if angle >= 0.0 { (-sheet_normal, angle, "bendBack") } else { (sheet_normal, angle, "bendFace") };
    let frame = kernel(Frame::new(center + along * from, along, into))?;
    let (o, t) = (Vec2::new(0.0, 0.0), thickness);
    let tip = Vec2::new(t * sweep.cos(), t * sweep.sin());
    let sector = Profile::outline(vec![
        NamedSegment::line(o, Vec2::new(t, 0.0), "bend_from"),
        NamedSegment::arc(o, t, 0.0, sweep, round),
        NamedSegment::line(tip, o, "bend_to"),
    ]);
    let mut made = kernel(ctx::sweep::extrude(&cx(), &sector, &frame, to - from, name))?;
    // Named as the faces of a revolved bend are: its first face is against
    // the sheet and its last the far end.
    made.rename_faces(|n| {
        let face = match n.face.as_str() {
            FaceName::START => "bendSide1",
            FaceName::END => "bendSide2",
            "bend_from" => FaceName::START,
            "bend_to" => FaceName::END,
            other => other,
        };
        [FaceName::new(&n.feature, face)]
    });
    Ok(made)
}

/// Where a point of the bent sheet lies in the flat one's plane.
struct Lay<'a> {
    frame: &'a Frame,
    to_flat: Transform,
}

impl Lay<'_> {
    fn point(&self, p: Point3) -> Vec2 {
        let local = self.frame.to_local(self.to_flat.point(p));
        Vec2::new(local.x, local.y)
    }

    fn direction(&self, d: Vec3) -> Vec2 {
        let local = self.frame.dir_to_local(self.to_flat.vector(d));
        Vec2::new(local.x, local.y)
    }
}

fn sides() -> Names {
    Names::from([FaceName::SIDE.to_string()])
}

/// The outline of the flat face `face`, as it lies once laid flat.
fn outline(body: &Brep, face: FaceId, lay: &Lay) -> Outcome<Region> {
    let mut loops = Vec::new();
    for &lp in &body.face(face).loops {
        let mut segs = Vec::new();
        for &c in &body.lp(lp).coedges {
            let coedge = body.coedge(c);
            let edge = body.edge(coedge.edge);
            let Some(curve) = &edge.curve else { continue };
            let (t0, t1) = if coedge.reversed { (edge.range.1, edge.range.0) } else { edge.range };
            let (a, b) = (lay.point(curve.eval(t0)), lay.point(curve.eval(t1)));
            let geom = match curve {
                Curve::Line(_) => Geom::Line { a, b },
                Curve::Circle(circle) => {
                    let c = lay.point(circle.frame.origin);
                    // A quarter of the way round says which way it runs,
                    // for a whole circle as for a short arc.
                    let quarter = lay.point(curve.eval(t0 + 0.25 * (t1 - t0)));
                    let ccw = (a - c).cross(quarter - c) > 0.0;
                    let sweep = (t1 - t0).abs() * if ccw { 1.0 } else { -1.0 };
                    Geom::Arc { c, r: circle.radius, a0: (a.y - c.y).atan2(a.x - c.x), sweep }
                }
                _ => return Err("a sheet whose outline is not lines and arcs cannot be laid flat yet".into()),
            };
            segs.push(Seg { geom, names: sides() });
        }
        if !segs.is_empty() {
            loops.push(Loop { segs });
        }
    }
    Ok(Region { loops })
}

/// The four-sided region through `points`, in either order round.
fn quad(points: [Vec2; 4]) -> Region {
    let area2: f64 = (0..4).map(|i| points[i].cross(points[(i + 1) % 4])).sum();
    let mut points = points;
    if area2 < 0.0 {
        points.reverse();
    }
    let segs = (0..4)
        .map(|i| Seg { geom: Geom::Line { a: points[i], b: points[(i + 1) % 4] }, names: sides() })
        .collect();
    Region { loops: vec![Loop { segs }] }
}

/// The middle of an edge, and the way `coedge` runs along it there.
fn middle(body: &Brep, edge: EdgeId) -> Option<Point3> {
    let e = body.edge(edge);
    e.curve.as_ref().map(|curve| curve.eval(0.5 * (e.range.0 + e.range.1)))
}

/// What is left to lay flat: a flat face, or a bend come to across an edge.
enum Next {
    Panel { face: FaceId, to_flat: Transform },
    Bend { face: FaceId, edge: EdgeId, heading: Vec3, to_flat: Transform },
}

/// How thick the sheet is behind its flat face `root`: how far behind it
/// the nearest face looking the other way lies, of those over it.
fn thickness(body: &Brep, root: FaceId, frame: &Frame) -> Outcome<f64> {
    let span = |face: FaceId| {
        let (mut low, mut high) = ([f64::INFINITY; 2], [f64::NEG_INFINITY; 2]);
        for c in coedges(body, face) {
            let edge = body.edge(body.coedge(c).edge);
            for v in [edge.start, edge.end] {
                let local = frame.to_local(body.vertex(v).point);
                for (k, at) in [local.x, local.y].into_iter().enumerate() {
                    low[k] = low[k].min(at);
                    high[k] = high[k].max(at);
                }
            }
        }
        (low, high)
    };
    let (low, high) = span(root);
    let mut nearest = f64::INFINITY;
    for face in body.face_ids().filter(|&f| f != root && body.face(f).shell.is_some()) {
        let Some(normal) = outward(body, face) else { continue };
        if normal.dot(frame.z) > -1.0 + ALIGNED {
            continue;
        }
        let Surface::Plane(plane) = &body.face(face).surface else { continue };
        let behind = (frame.origin - plane.frame.origin).dot(frame.z);
        let (l, h) = span(face);
        let over = (0..2).all(|k| l[k] < high[k] - LEAST && h[k] > low[k] + LEAST);
        if behind > LEAST && over {
            nearest = nearest.min(behind);
        }
    }
    if nearest.is_finite() { Ok(nearest) } else { Err("the face to lay flat from is not a face of a sheet".into()) }
}

/// What lies past a straight edge between two flat faces, the one being
/// laid flat (looking along `up`, left across the edge along `heading`)
/// and `beside` across `edge` from it: another piece of the same face,
/// where the two are in one plane; a bend with no inside radius, where
/// `beside` rises on the side being followed and the bend's outside is
/// round the edge; or nothing to follow (the sheet's edge, or the outside
/// of a sharp bend, which is a cylinder as round as the sheet is thick
/// and is followed as any bend is). A sharp bend is laid flat as a strip
/// `k` of the thickness times its angle long, its neutral line's length.
#[allow(clippy::too_many_arguments)]
fn corner(
    body: &Brep,
    frame: &Frame,
    to_flat: &Transform,
    beside: FaceId,
    edge: EdgeId,
    up: Vec3,
    heading: Vec3,
    thick: f64,
    k: f64,
) -> Outcome<Option<Across>> {
    let Some(rising) = outward(body, beside) else { return Ok(None) };
    if rising.dot(up) > 1.0 - ALIGNED {
        return Ok(Some(Across { strip: None, bend: None, to_flat: *to_flat }));
    }
    // Rising, the face beside looks back over this one; and it is a bend
    // where the outside of one is round the edge, as round as the sheet is
    // thick (not, say, where the side of a bend rises beside the sheet).
    if rising.dot(heading) > -ALIGNED.sqrt() {
        return Ok(None);
    }
    let e = body.edge(edge);
    let (p, q) = (body.vertex(e.start).point, body.vertex(e.end).point);
    let Some(run) = (q - p).unit() else { return Ok(None) };
    let round = body.face_ids().find(|&f| {
        let Surface::Cylinder(cylinder) = &body.face(f).surface else { return false };
        let off = p - cylinder.frame.origin;
        let from_axis = (off - cylinder.frame.z * off.dot(cylinder.frame.z)).norm();
        cylinder.frame.z.dot(run).abs() > 1.0 - ALIGNED
            && from_axis < LEAST.sqrt() * thick.max(1.0)
            && (cylinder.radius - thick).abs() < LEAST.sqrt() * thick.max(1.0)
    });
    let Some(round) = round else {
        return Ok(None);
    };
    let angle = rising.dot(up).clamp(-1.0, 1.0).acos();
    let length = k * thick * angle;
    let lay = Lay { frame, to_flat: *to_flat };
    let (a, b) = (lay.point(p), lay.point(q));
    let step = lay.direction(heading) * length;
    let strip = (length > LEAST).then(|| quad([a, b, b + step, a + step]));
    // Its inside is on the side being followed, so the wall rises toward
    // it: up, seen from there.
    let bend = FlatBend {
        feature: bend_feature(body, round),
        near: [a, b],
        far: [a + step, b + step],
        angle,
        radius: 0.0,
        up: true,
    };
    // The bend goes right-handed round the edge from heading to rising.
    let axis = heading.cross(up);
    let onward = Transform::rotation(p, axis, -angle)
        .then(&Transform::translation(heading * length))
        .then(to_flat);
    Ok(Some(Across { strip, bend: Some(bend), to_flat: onward }))
}

/// A flat face's neighbor across a straight edge, as `corner` finds it:
/// the strip a sharp bend between them lays flat as, where there is one,
/// the bend itself, where it is one, and how the neighbor is laid.
struct Across {
    strip: Option<Region>,
    bend: Option<FlatBend>,
    to_flat: Transform,
}

/// A bend as the sheet laid flat has it: what a drawing of the flat
/// pattern marks and says of it.
#[derive(Debug, Clone)]
pub struct FlatBend {
    /// The feature that made it, from the name its faces carry; empty
    /// where they carry none.
    pub feature: String,
    /// Where the bend leaves the face it was come to from, and where it
    /// reaches the next, as lines in the flat sheet's plane: its tangent
    /// lines, each from the same end of the bend.
    pub near: [Vec2; 2],
    pub far: [Vec2; 2],
    /// Radians, through which the wall is turned.
    pub angle: f64,
    /// Of the inside of the bend; none for a sharp one.
    pub radius: f64,
    /// Whether the wall rises toward the side the kept face looks out on.
    pub up: bool,
}

/// The feature a bend's face was made by: the one its `bend…` name
/// says, or failing that the first it carries.
fn bend_feature(body: &Brep, face: FaceId) -> String {
    let names = &body.face(face).names;
    names
        .iter()
        .find(|n| n.face.starts_with("bend"))
        .or_else(|| names.iter().next())
        .map(|n| n.feature.clone())
        .unwrap_or_default()
}

/// A bent sheet as it lies flat: the outline of each face and of each
/// bend's strip in the kept face's plane, which `frame` is (its `z` out of
/// the sheet, which lies behind it), the sheet's thickness, and its bends.
pub struct Laid {
    pub frame: Frame,
    pub thickness: f64,
    regions: Vec<Region>,
    pub bends: Vec<FlatBend>,
}

/// The sheet `body` laid flat: the flat face `root` kept where it is, and
/// every flat face reached from it through a bend turned back into its
/// plane, each bend become a strip as long as its neutral line, which lies
/// `k` of the thickness in from the inside of the bend.
///
/// The flat faces are followed on the side `root` is on, from each across
/// a straight edge into a cylinder that leaves it smoothly and on across
/// the cylinder's other straight edge, across a sharp inside corner (a
/// bend with no radius) straight into the next flat face, or into another
/// piece of the same face. Their outlines and the strips are
/// joined in the plane and the whole given the sheet's thickness, so what
/// was cut from the sheet (a hole, a notch between flanges) is cut from the
/// flat one. A bend that has itself been cut into is not followed yet.
pub fn unfold(body: &Brep, root: &FaceSpec, k: f64, name: &str) -> Outcome<Brep> {
    let laid = lay_flat(body, root, k)?;
    let mut regions = laid.regions;
    let mut flat = regions.remove(0);
    for region in &regions {
        flat = kernel(flat.combine(region, RegionOp::Add))?;
    }
    let mut parts = Vec::new();
    for profile in kernel(flat.merged().profiles())? {
        parts.push(kernel(ctx::sweep::extrude(&cx(), &profile, &laid.frame, -laid.thickness, name))?);
    }
    together(parts)
}

/// The walk `unfold` lays the sheet flat by, and what it finds: see
/// [`Laid`]. Each bend is found from the bent sheet itself, where it
/// crosses from one face to the next, and not from the flat outline.
pub fn lay_flat(body: &Brep, root: &FaceSpec, k: f64) -> Outcome<Laid> {
    let roots = faces_named(body, std::slice::from_ref(root))?;
    let [root] = roots[..] else {
        return Err(format!("the face to lay flat from is {} faces: say which", roots.len()));
    };
    let (Some(normal), Surface::Plane(plane)) = (outward(body, root), &body.face(root).surface) else {
        return Err("a sheet is laid flat from a flat face".into());
    };
    let frame = kernel(Frame::new(plane.frame.origin, normal, plane.frame.x))?;
    let thick = thickness(body, root, &frame)?;

    let mut regions = Vec::new();
    let mut bends = Vec::new();
    let mut seen = HashSet::new();
    let mut left = vec![Next::Panel { face: root, to_flat: Transform::translation(Vec3::ZERO) }];
    while let Some(next) = left.pop() {
        match next {
            Next::Panel { face, to_flat } => {
                if !seen.insert(face) {
                    continue;
                }
                let Some(up) = outward(body, face) else { continue };
                regions.push(outline(body, face, &Lay { frame: &frame, to_flat: to_flat.clone() })?);
                for c in coedges(body, face) {
                    let coedge = body.coedge(c);
                    let Some(Curve::Line(line)) = &body.edge(coedge.edge).curve else { continue };
                    let Some(beside) = across(body, coedge.edge, face) else { continue };
                    // Material is on a coedge's left, so this is the way out.
                    let run = if coedge.reversed { -line.dir } else { line.dir };
                    let heading = run.cross(up);
                    let cylinder = match &body.face(beside).surface {
                        Surface::Cylinder(cylinder) => cylinder,
                        // A face laid already was come to across this
                        // edge, or the corner was crossed from there.
                        Surface::Plane(_) if seen.contains(&beside) => continue,
                        Surface::Plane(_) => {
                            if let Some(next) = corner(body, &frame, &to_flat, beside, coedge.edge, up, heading, thick, k)? {
                                regions.extend(next.strip);
                                bends.extend(next.bend);
                                left.push(Next::Panel { face: beside, to_flat: next.to_flat });
                            }
                            continue;
                        }
                        _ => continue,
                    };
                    let Some(at) = middle(body, coedge.edge) else { continue };
                    // It is a bend where the cylinder leaves the face
                    // smoothly, along the edge.
                    let from = at - cylinder.frame.origin;
                    let radial = (from - cylinder.frame.z * from.dot(cylinder.frame.z)).unit_or_zero();
                    if radial.dot(up).abs() < 1.0 - ALIGNED || line.dir.dot(cylinder.frame.z).abs() < 1.0 - ALIGNED {
                        continue;
                    }
                    left.push(Next::Bend { face: beside, edge: coedge.edge, heading, to_flat: to_flat.clone() });
                }
            }
            Next::Bend { face, edge, heading, to_flat } => {
                if !seen.insert(face) {
                    continue;
                }
                let f = body.face(face);
                let Surface::Cylinder(cylinder) = &f.surface else { continue };
                let (origin, z) = (cylinder.frame.origin, cylinder.frame.z);
                let radial = |edge: EdgeId| {
                    middle(body, edge).map(|at| {
                        let from = at - origin;
                        (from - z * from.dot(z)).unit_or_zero()
                    })
                };
                // The bend's other straight edge is where it ends.
                let straight: Vec<EdgeId> = coedges(body, face)
                    .map(|c| body.coedge(c).edge)
                    .filter(|&e| matches!(&body.edge(e).curve, Some(Curve::Line(l)) if l.dir.dot(z).abs() > 1.0 - ALIGNED))
                    .collect();
                let whole = f.loops.len() == 1 && coedges(body, face).count() == 4 && straight.len() == 2;
                let Some(&far) = straight.iter().find(|&&e| e != edge).filter(|_| whole) else {
                    return Err("a bend that has been cut into cannot be laid flat yet".into());
                };
                let (Some(r0), Some(r1)) = (radial(edge), radial(far)) else { continue };
                // The axis, turned so the bend goes round it right-handed.
                let axis = if z.cross(r0).dot(heading) >= 0.0 { z } else { -z };
                let angle = r0.cross(r1).dot(axis).atan2(r0.dot(r1)).rem_euclid(TAU);
                if angle < 1e-9 {
                    continue;
                }
                // Seen from the side being followed the cylinder is the
                // outside of the bend where it looks away from its axis.
                let inside = if f.reversed { cylinder.radius } else { cylinder.radius - thick };
                // A sharp bend with its neutral line on its inside's comes
                // to none.
                let length = (inside + k * thick) * angle;
                if length < -LEAST {
                    return Err("a bend comes to less than no length laid flat".into());
                }
                let length = length.max(0.0);
                let lay = Lay { frame: &frame, to_flat: to_flat.clone() };
                let e = body.edge(edge);
                let (a, b) = (lay.point(body.vertex(e.start).point), lay.point(body.vertex(e.end).point));
                let step = lay.direction(heading) * length;
                if length > LEAST {
                    regions.push(quad([a, b, b + step, a + step]));
                }
                // Followed on its inside, the wall rises toward the side
                // being followed: up, seen from there.
                bends.push(FlatBend {
                    feature: bend_feature(body, face),
                    near: [a, b],
                    far: [a + step, b + step],
                    angle,
                    radius: inside.max(0.0),
                    up: f.reversed,
                });

                let onward = Transform::rotation(origin, axis, -angle)
                    .then(&Transform::translation(heading * length))
                    .then(&to_flat);
                let Some(beyond) = across(body, far, face) else { continue };
                match &body.face(beyond).surface {
                    Surface::Plane(_) => left.push(Next::Panel { face: beyond, to_flat: onward }),
                    Surface::Cylinder(_) => left.push(Next::Bend {
                        face: beyond,
                        edge: far,
                        heading: Transform::rotation(origin, axis, angle).vector(heading),
                        to_flat: onward,
                    }),
                    _ => {}
                }
            }
        }
    }

    Ok(Laid { frame, thickness: thick, regions, bends })
}

/// The bends of the sheet `body` laid flat from `root` at `k`, for a
/// drawing of its flat pattern, as JSON: `{"origin", "x", "y", "z",
/// "thickness", "bends": [{"feature", "near": [[x, y], [x, y]], "far": […],
/// "angle", "radius", "up"}, …]}`, the points in the plane of the frame
/// `origin`, `x`, `y` (its `z` out of the kept face).
pub fn flat_bends(body: &Brep, root: &FaceSpec, k: f64) -> Outcome<serde_json::Value> {
    let laid = lay_flat(body, root, k)?;
    let pair = |p: [Vec2; 2]| serde_json::json!([[p[0].x, p[0].y], [p[1].x, p[1].y]]);
    let bends: Vec<serde_json::Value> = laid
        .bends
        .iter()
        .map(|b| {
            serde_json::json!({
                "feature": b.feature, "near": pair(b.near), "far": pair(b.far),
                "angle": b.angle, "radius": b.radius, "up": b.up,
            })
        })
        .collect();
    let f = &laid.frame;
    Ok(serde_json::json!({
        "origin": f.origin.to_array(), "x": f.x.to_array(), "y": f.y.to_array(), "z": f.z.to_array(),
        "thickness": laid.thickness, "bends": bends,
    }))
}
