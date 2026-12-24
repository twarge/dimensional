// SPDX-License-Identifier: Apache-2.0

//! The C ABI Dimensional reaches springrep through.
//!
//! One entry point builds geometry: [`dm_op`] takes an operation as JSON and
//! the solids it works on, and returns a new solid or an error. The app's
//! document is a list of such operations, so the bridge stays this small
//! however many features the app grows: a new one is a variant of [`Op`].
//!
//! Solids are immutable. Nothing here mutates one after it is returned, so
//! the app may keep every feature's result and hand it to later features from
//! any thread.

mod assembly;
mod brep;
mod equation;
mod extrude;
mod hole;
mod holes;
mod landmarks;
mod measuring;
mod names;
mod occ;
mod optics;
mod path;
mod placement;
mod polyhedron;
mod sheet;
mod sketch;
mod solve;
mod structural;
mod thermal;
mod threads;
mod values;
mod wedge;

use std::{
    collections::HashMap,
    ffi::{CStr, CString, c_char},
    panic::{AssertUnwindSafe, catch_unwind},
    ptr,
    sync::{Arc, Mutex, OnceLock},
};

use serde::Deserialize;
use serde_json::json;
use springrep::{
    blend::EdgeName,
    boolean,
    ctx::{self, Ctx},
    edit::Wall,
    geom::Surface,
    loft::Section,
    math::{Frame, Transform, Vec3},
    measure,
    mesh::display,
    primitive,
    step, sweep,
    topo::{Brep, EdgeId, FaceId, FaceName, SolidId},
};

pub use sketch::{SegmentSpec, profiles};

/// A solid, or several: whatever one operation made.
pub struct DMSolid {
    brep: Brep,
    /// What an import had to say about what it read.
    notes: Vec<String>,
    /// The color a STEP file gives most of the solid's surface, red, green and blue in 0 to 1:
    /// see [`main_color`]. None for a solid not read from STEP, or where the file leaves most
    /// of it uncolored.
    color: Option<[f64; 3]>,
    /// Its own number, never another's, by which what a study made of it is kept (see
    /// [`thermal::kept`]): a solid never changes once made, so the number names its shape.
    id: u64,
}

impl DMSolid {
    fn new(brep: Brep, notes: Vec<String>, color: Option<[f64; 3]>) -> DMSolid {
        static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
        DMSolid { brep, notes, color, id: NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed) }
    }
}

// The app builds and tessellates several solids at once, each on a thread
// of its own, and reads one from many. That is only sound while this holds,
// so it is asked of the compiler and not assumed.
const _: fn() = || {
    fn shared<T: Send + Sync>() {}
    shared::<DMSolid>();
};

/// A solid as drawn, flattened for upload.
pub struct DMMesh {
    positions: Vec<f32>,
    normals: Vec<f32>,
    vertex_faces: Vec<u32>,
    indices: Vec<u32>,
    segment_positions: Vec<f32>,
    segment_edges: Vec<u32>,
    topology: CString,
}

#[derive(Deserialize)]
pub struct FrameSpec {
    /// Origin.
    o: [f64; 3],
    /// Normal.
    z: [f64; 3],
    /// The direction x lies nearest.
    x: [f64; 3],
}

impl FrameSpec {
    fn frame(&self) -> springrep::Result<Frame> {
        Frame::new(v3(self.o), v3(self.z), v3(self.x))
    }
}

/// One section of a loft: a sketch's segments and the plane they are on.
#[derive(Deserialize)]
pub struct SectionSpec {
    segments: Vec<SegmentSpec>,
    frame: FrameSpec,
}

/// A face of a solid: by a name it carries (`feature.face`), which may be
/// on several faces, or by the number [`topology`] gives it, which is one
/// face of that solid and no other.
#[derive(Deserialize)]
#[serde(untagged)]
pub enum FaceSpec {
    Id(usize),
    Name(String),
}

/// Two faces by name, `feature.face`: the edge where they meet.
#[derive(Deserialize)]
pub struct EdgeSpec {
    a: String,
    b: String,
    /// Only where the faces carrying the names meet, rather than wherever
    /// their surfaces do.
    #[serde(default)]
    exact: bool,
    /// The faces themselves, in pairs, by the numbers [`topology`] gives
    /// them: the edge is wherever the two of a pair meet. Where any edge of
    /// a blend says this, every edge of it is found this way and the names
    /// are not looked for.
    #[serde(default)]
    between: Vec<[usize; 2]>,
    /// What the face the blend puts along the edge is called, after
    /// `round_` or `bevel_`: said by whoever asks, from the faces the edge
    /// lies between, so that it is the same whatever else the blend takes.
    /// Without it the face is numbered by the edge's place in the list.
    #[serde(default, rename = "as")]
    called: Option<String>,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Op {
    Block { frame: FrameSpec, size: [f64; 3], name: String },
    Cylinder { frame: FrameSpec, radius: f64, height: f64, name: String },
    Sphere { frame: FrameSpec, radius: f64, name: String },
    Cone { frame: FrameSpec, bottom: f64, top: f64, height: f64, name: String },
    Torus { frame: FrameSpec, major: f64, minor: f64, name: String },
    /// The ellipsoid about the frame's origin, its semi-axes `radii` along the frame's x, y and z.
    Ellipsoid { frame: FrameSpec, radii: [f64; 3], name: String },
    /// The solid between a base across the frame's x and z at `min[1]`, from `min` to `max`, and a
    /// top at `max[1]` from `top_min` to `top_max` (x, z), which may close to a line or a point.
    /// See [`wedge::wedge`].
    Wedge { frame: FrameSpec, min: [f64; 3], max: [f64; 3], top_min: [f64; 2], top_max: [f64; 2], name: String },
    /// The solid with flat faces whose corners are `points`, in the frame's coordinates, each of
    /// `faces` the corners round one face by their place in `points`. See
    /// [`polyhedron::polyhedron`].
    Polyhedron { frame: FrameSpec, points: Vec<[f64; 3]>, faces: Vec<Vec<usize>>, name: String },
    /// A sketch's closed outlines, swept from `from` to `to` along the frame's
    /// normal. Outlines inside outlines are holes; separate ones are separate
    /// solids.
    ///
    /// With `until`, a face by name (`feature.face`) of the first input, the
    /// sweep stops on that face instead of at `to`: it starts `-from` behind
    /// the sketch plane, on the side away from the face. With `up_to` instead,
    /// the face is the first or last of the first input that the line through
    /// the middle of the outlines crosses ahead of the sketch, along the
    /// normal or, `reversed`, against it. Either way `offset` moves the face's
    /// plane that far beneath the face, into the solid it bounds. See
    /// [`extrude::extrude_until`]. A face that is not flat is gone up to as
    /// it is, and `offset` beneath it is its offset surface: see
    /// [`extrude::extrude_to_curved`].
    ///
    /// `taper` leans the sides out from square, in radians: behind the sketch
    /// plane and ahead of it. `slant` runs the sweep along a way of its own
    /// rather than the normal, `from` and `to` still heights along the normal.
    /// Neither goes with a face to go up to, nor the two together.
    ///
    /// `start` is a plane the sweep starts at in place of the sketch's, where
    /// that plane is tilted to the sketch's: `from` and `to` are then heights
    /// above it along the normal, so that both ends are tilted as it is, and a
    /// face to go up to is found ahead of it. It goes with straight sides
    /// square to the sketch. One parallel to the sketch's needs no saying:
    /// the frame is moved to it. See [`extrude::extrude_between`].
    Extrude {
        segments: Vec<SegmentSpec>,
        frame: FrameSpec,
        from: f64,
        to: f64,
        #[serde(default)]
        until: Option<FaceSpec>,
        #[serde(default)]
        up_to: Option<extrude::UpTo>,
        #[serde(default)]
        reversed: bool,
        #[serde(default)]
        offset: f64,
        #[serde(default)]
        taper: [f64; 2],
        #[serde(default)]
        slant: Option<[f64; 3]>,
        #[serde(default)]
        start: Option<extrude::PlaneSpec>,
        /// A plane the first side goes up to, given outright, as a datum
        /// plane is: `offset` is then that far on past it, the way the
        /// sweep runs to reach it.
        #[serde(default)]
        end: Option<extrude::PlaneSpec>,
        /// Where the second side ends, the other way from the sketch,
        /// when it is not `from` (or `to`, `reversed`): a plane given
        /// outright, which is a face the caller found or a plane, moved
        /// `behind_offset` on past where it is; or the first or
        /// last face of input `behind_on` that way, moved `behind_offset`
        /// beneath it. The first side then ends at its own length, or at
        /// its own face or plane.
        #[serde(default)]
        behind: Option<extrude::PlaneSpec>,
        #[serde(default)]
        behind_up_to: Option<extrude::UpTo>,
        #[serde(default)]
        behind_offset: f64,
        #[serde(default)]
        behind_on: usize,
        /// Up to a face both ways: the second side ends at the first
        /// side's face mirrored in the plane it starts at, as FreeCAD's
        /// Symmetric is of an extent that is not a length.
        #[serde(default)]
        mirrored: bool,
        /// Up to the solid itself, the first input, whatever its faces:
        /// until the sweep first crosses its boundary, going into it, or
        /// out of its material when `out_of`. As FreeCAD's "up to shape"
        /// of the body. `from` runs it a length the other way as well.
        #[serde(default)]
        up_to_solid: bool,
        #[serde(default)]
        out_of: bool,
        name: String,
    },
    /// The same outlines turned `angle` radians about the line through
    /// `origin` along `dir`, which lies in the sketch plane.
    ///
    /// Or, in place of the angle, up to a face: `until` names a flat face of
    /// the first input whose plane holds the axis, and the turn goes round to
    /// it; `up_to` turns until the outlines first meet the first input, going
    /// into it, or coming out of it when `out_of`, or until they last come out
    /// of it within a turn. Either way the result is the swept solid alone.
    Revolve {
        segments: Vec<SegmentSpec>,
        frame: FrameSpec,
        origin: [f64; 3],
        dir: [f64; 3],
        #[serde(default)]
        angle: f64,
        #[serde(default)]
        until: Option<FaceSpec>,
        #[serde(default)]
        up_to: Option<extrude::UpTo>,
        #[serde(default)]
        out_of: bool,
        name: String,
    },
    /// Holes drilled into the plane of `frame` at each of `centers`, square
    /// to it, against its normal or along it when `reversed`: `section`, the
    /// outline from the axis out as (distance from the axis, depth), turned
    /// about each. The holes alone; see [`hole::holes`].
    Holes {
        frame: FrameSpec,
        centers: Vec<[f64; 2]>,
        section: Vec<[f64; 2]>,
        #[serde(default)]
        reversed: bool,
        name: String,
    },
    /// The same outlines screwed about the line through `origin` along
    /// `dir`: turned `turns` whole turns about it, right-handed or with
    /// `left` left-handed, while rising `pitch` along it each turn, as a
    /// thread or a spring is. The sketch's plane holds the axis, with the
    /// outlines to one side of it and clear of themselves a turn on; or is
    /// square to it, a twisted extrusion; or the screw carries the whole of
    /// them across it one way. See [`sweep::helix`].
    Helix {
        segments: Vec<SegmentSpec>,
        frame: FrameSpec,
        origin: [f64; 3],
        dir: [f64; 3],
        pitch: f64,
        turns: f64,
        #[serde(default)]
        left: bool,
        /// How far the profile moves out from the axis each turn, in where
        /// negative: a conical spring's or a spiral's.
        #[serde(default)]
        growth: f64,
        name: String,
    },
    /// The same outlines carried along `path`, the lines, arcs and splines
    /// of another sketch on `path_frame`, kept square to it. The path starts
    /// on the profile's plane and leaves it square.
    Sweep {
        segments: Vec<SegmentSpec>,
        frame: FrameSpec,
        path: Vec<SegmentSpec>,
        path_frame: FrameSpec,
        /// Radians the profile turns about the path by its end, right-handed
        /// about the way it runs: along a path without corners.
        #[serde(default)]
        twist: f64,
        name: String,
    },
    /// A solid through `sections` in order, each one closed outline (with
    /// its holes) on a plane of its own; `ruled` runs straight from each
    /// section to the next rather than smoothly through them all.
    Loft {
        sections: Vec<SectionSpec>,
        #[serde(default)]
        ruled: bool,
        /// On past the last section to this point, where every side meets.
        #[serde(default)]
        apex: Option<[f64; 3]>,
        /// Two convex sections on parallel planes, joined by straight
        /// rulings into the hull of the two: sides that unroll flat.
        #[serde(default)]
        developable: bool,
        name: String,
    },
    /// Every input together.
    Union,
    /// The first input less the others.
    Difference,
    /// What every input shares.
    Intersection,
    /// `edges` rounded at `radius`; or each at its own, `radii` in the same
    /// order; or, of one edge, from `radius` at its start to `radius_to` at
    /// its end; or shaped by a conic of `rho` set back `radius`, or by a
    /// curvature-continuous section set back `radius` that bends at
    /// `middle` at its middle.
    Fillet {
        edges: Vec<EdgeSpec>,
        radius: f64,
        #[serde(default)]
        radii: Option<Vec<f64>>,
        #[serde(default)]
        radius_to: Option<f64>,
        #[serde(default)]
        rho: Option<f64>,
        #[serde(default)]
        middle: Option<f64>,
        /// Of the three edges at a corner of three square planes: each
        /// round held whole until this far from the corner, and the corner
        /// between them a patch tangent to them all.
        #[serde(default)]
        setback: Option<f64>,
        name: String,
    },
    /// Set back `distance` on each edge's face `a`, and with `second` that
    /// on its face `b`, or with `angle` (radians) whose bevel leaves face
    /// `a` at that angle to it; with neither, `distance` on both.
    /// Each at its own distance on both faces with `distances`, in the
    /// same order as `edges`; or, of one edge, `distance` at its start
    /// running evenly to `distance_to` at its end (on face `b` too, or
    /// `second` to `second_to` there).
    Chamfer {
        edges: Vec<EdgeSpec>,
        distance: f64,
        #[serde(default)]
        second: Option<f64>,
        #[serde(default)]
        angle: Option<f64>,
        #[serde(default)]
        distances: Option<Vec<f64>>,
        #[serde(default)]
        distance_to: Option<f64>,
        #[serde(default)]
        second_to: Option<f64>,
        name: String,
    },
    /// The input hollowed to a wall `thickness` thick, open through `faces`,
    /// each a name (`feature.face`) or a number. The wall is inside the
    /// solid, or with `outward` outside it.
    /// `faces` taken off, the gap they leave closed by the faces round it,
    /// each run on along its own surface until they meet.
    Defeature { faces: Vec<FaceSpec> },
    /// The whole input grown by `distance` all round, each convex edge
    /// rounded, or shrunk where it is negative, each concave edge rounded.
    Offset { distance: f64, name: String },
    /// The slab `faces` sweep moving `thickness` along their outward
    /// normals (inward where it is negative): a solid of its own.
    Thicken { faces: Vec<FaceSpec>, thickness: f64 },
    /// The input with `faces` moved `distance` along their outward normals,
    /// the faces round them following.
    MoveFaces { faces: Vec<FaceSpec>, distance: f64 },
    /// The middle of three faces, between the other two, replaced by a
    /// round tangent to all three: a rib's end made a half round.
    FullRound { faces: Vec<FaceSpec>, name: String },
    Shell {
        faces: Vec<FaceSpec>,
        thickness: f64,
        #[serde(default)]
        outward: bool,
        /// The wall kept the same thickness all round: round inside each
        /// concave edge of an inward wall, round outside each convex edge
        /// and corner of an outward one.
        #[serde(default)]
        rounded: bool,
        name: String,
    },
    /// `faces` of the input, by name or number, each tilted `angle` radians about the
    /// line where it meets the plane through `origin` square to `pull`:
    /// positive angles narrow the part along `pull`.
    /// With `parted`, the plane is a parting line: each face is split where
    /// it crosses it and each piece tilted away from it, narrowing the part
    /// both ways, as a two-piece mold's part is.
    Draft {
        faces: Vec<FaceSpec>,
        origin: [f64; 3],
        pull: [f64; 3],
        angle: f64,
        #[serde(default)]
        parted: bool,
    },
    /// A rigid motion: `rows` of a rotation, then `t`. With `tag`, a name
    /// (`feature.face`), every named face of the result carries that name
    /// as well: what tells a pattern's copy of a face from the face. With
    /// `called`, a feature, its faces are named after that one instead of
    /// what made them: `Pad.end` is `Instance.Pad_end`, a face of the solid
    /// as an instance shows it and not of the solid it shows.
    Transform {
        rows: [[f64; 3]; 3],
        t: [f64; 3],
        #[serde(default)]
        tag: Option<String>,
        #[serde(default)]
        called: Option<String>,
    },
    /// The solid made `factor` times larger about `origin`, its named
    /// faces carrying `tag` as well where one is given: a scaled pattern's
    /// copy.
    Scale {
        origin: [f64; 3],
        factor: f64,
        #[serde(default)]
        tag: Option<String>,
    },
    /// The mirror image in the plane through `origin` square to `normal`,
    /// its named faces carrying `tag` as well where one is given.
    Mirror {
        origin: [f64; 3],
        normal: [f64; 3],
        #[serde(default)]
        tag: Option<String>,
    },
    /// Every solid of a STEP file, or with `piece` the one it names: see [`step_pieces`].
    Step {
        text: String,
        name: String,
        #[serde(default)]
        piece: Option<String>,
    },
    /// A flange bent up along `edge` of the input, a sheet: `angle` radians
    /// about an inside `radius` (none for a sharp bend), the flat past the
    /// bend `length` long as measured to `length_to`, starting where
    /// `position` says against the edge.
    /// `gap` is how far in from each end of the edge the bend starts and
    /// `extend` how far past each end of the bend the flat runs. See
    /// [`sheet::bend`].
    Bend {
        edge: EdgeSpec,
        angle: f64,
        radius: f64,
        length: f64,
        /// What `length` is measured to.
        #[serde(default)]
        length_to: sheet::LengthTo,
        /// Where the bend starts against the edge, and for an offset how
        /// far past it.
        #[serde(default)]
        position: sheet::Position,
        #[serde(default)]
        offset: f64,
        #[serde(default)]
        gap: [f64; 2],
        #[serde(default)]
        extend: [f64; 2],
        /// The reliefs cut beside the bend, and how far each end of the
        /// flat is mitered, in radians.
        #[serde(default)]
        relief: sheet::Relief,
        #[serde(default)]
        miter: [f64; 2],
        name: String,
    },
    /// The input, a bent sheet, laid flat from `face`, which stays where it
    /// is: each bend as long as its neutral line, `k` of the thickness in
    /// from its inside. See [`sheet::unfold`].
    Unfold { face: FaceSpec, k: f64, name: String },
}

fn v3(a: [f64; 3]) -> Vec3 {
    Vec3::from_array(a)
}

type Outcome<T> = Result<T, String>;

fn kernel<T>(result: springrep::Result<T>) -> Outcome<T> {
    result.map_err(|e| e.to_string())
}

fn input<'a>(inputs: &[&'a Brep], index: usize, what: &str) -> Outcome<&'a Brep> {
    inputs.get(index).copied().ok_or_else(|| format!("{what} is missing"))
}

fn names(edges: &[EdgeSpec]) -> Vec<EdgeName<'_>> {
    edges.iter().map(|e| EdgeName { a: &e.a, b: &e.b, exact: e.exact }).collect()
}

/// Gives every named face of `body` the name `tag` (`feature.face`) as
/// well as its own. A face with no name is left with none: it was made by
/// something that named nothing, and a copy of it is no different.
fn tagged(body: &mut Brep, tag: &Option<String>) -> Outcome<()> {
    let Some(tag) = tag else { return Ok(()) };
    let (feature, face) = tag.split_once('.').ok_or_else(|| format!("'{tag}' is not a face's name"))?;
    let extra = FaceName::new(feature, face);
    body.rename_faces(|name| [name.clone(), extra.clone()]);
    Ok(())
}

/// Several solids made by one feature, as one: joined where they touch.
fn together(mut parts: Vec<Brep>) -> Outcome<Brep> {
    match parts.len() {
        0 => Err("the sketch has no closed outline".into()),
        1 => Ok(parts.remove(0)),
        _ => kernel(ctx::boolean::union_all(&cx(), &parts.iter().collect::<Vec<_>>())),
    }
}

/// The face of `body` numbered `index`, as [`topology`] numbers them.
fn face_numbered(body: &Brep, index: usize) -> Outcome<FaceId> {
    body.face_ids()
        .find(|&id| id.index() == index && body.face(id).shell.is_some())
        .ok_or_else(|| format!("the solid has no face numbered {index}"))
}

/// The faces of `body` that `specs` say: for a name, `feature.face`, every
/// face carrying it. A name can be on several faces, where something since
/// has cut its face in two.
fn faces_named(body: &Brep, specs: &[FaceSpec]) -> Outcome<Vec<FaceId>> {
    let mut out = Vec::new();
    for spec in specs {
        let name = match spec {
            FaceSpec::Name(name) => name,
            FaceSpec::Id(index) => {
                let id = face_numbered(body, *index)?;
                if !out.contains(&id) {
                    out.push(id);
                }
                continue;
            }
        };
        let (feature, face) =
            name.split_once('.').ok_or_else(|| format!("'{name}' is not a face's name"))?;
        let wanted = FaceName::new(feature, face);
        let carrying: Vec<FaceId> = body
            .face_ids()
            .filter(|&id| body.face(id).shell.is_some() && body.face(id).names.contains(&wanted))
            .collect();
        if carrying.is_empty() {
            return Err(format!("the solid has no face named {name}"));
        }
        for id in carrying {
            if !out.contains(&id) {
                out.push(id);
            }
        }
    }
    Ok(out)
}

/// The plane of the flat face of `solid` named `face` (`feature.face`): a
/// point of it and the way the face looks, out of the solid. A face that
/// something has cut into pieces is still one plane, and is given as one.
///
/// A name can also be on a face made from the one it names: the wall of a
/// shell's hollow carries the names of the wall outside it, with one of its
/// own. So the faces meant are those carrying the fewest names besides.
pub fn face_plane(solid: &DMSolid, face: &str) -> Outcome<serde_json::Value> {
    let carrying = faces_named(&solid.brep, &[FaceSpec::Name(face.to_string())])?;
    plane_of(&solid.brep, carrying, face)
}

/// The same of the faces numbered `faces`, which `called` is what to call
/// in a message.
pub fn faces_plane(solid: &DMSolid, faces: &[usize], called: &str) -> Outcome<serde_json::Value> {
    let specs: Vec<FaceSpec> = faces.iter().map(|&index| FaceSpec::Id(index)).collect();
    plane_of(&solid.brep, faces_named(&solid.brep, &specs)?, called)
}

fn plane_of(body: &Brep, carrying: Vec<FaceId>, face: &str) -> Outcome<serde_json::Value> {
    let mut found: Option<(springrep::math::Point3, springrep::math::Vec3)> = None;
    let fewest = carrying.iter().map(|&id| body.face(id).names.len()).min().unwrap_or(0);
    for id in carrying.into_iter().filter(|&id| body.face(id).names.len() == fewest) {
        let Surface::Plane(plane) = &body.face(id).surface else {
            return Err(format!("{face} is not flat, and a sketch lies on a flat face"));
        };
        let normal = if body.face(id).reversed { -plane.frame.z } else { plane.frame.z };
        match found {
            None => found = Some((plane.frame.origin, normal)),
            Some((origin, first)) => {
                if first.dot(normal) < 1.0 - 1e-9 || (plane.frame.origin - origin).dot(first).abs() > 1e-7 {
                    return Err(format!("{face} is now faces in more than one plane"));
                }
            }
        }
    }
    let (origin, normal) = found.ok_or_else(|| format!("the solid has no face named {face}"))?;
    Ok(json!({ "origin": origin.to_array(), "normal": normal.to_array() }))
}

/// What is known of each of `ids`, faces of `body`, for telling them apart:
/// the number it goes by in an operation, the names it carries, and a point
/// by it, the middle of the middles of its edges. The point is nowhere in
/// particular on the face; it is only nearer this face than its neighbors.
fn face_records(body: &Brep, ids: &[FaceId]) -> Vec<serde_json::Value> {
    ids.iter()
        .map(|&id| {
            let face = body.face(id);
            let names: Vec<String> = face.names.iter().map(|n| n.to_string()).collect();
            let (mut sum, mut count) = ([0.0; 3], 0.0);
            for &lp in &face.loops {
                for &c in &body.lp(lp).coedges {
                    let edge = body.edge(body.coedge(c).edge);
                    let Some(curve) = &edge.curve else { continue };
                    let p = curve.eval(0.5 * (edge.range.0 + edge.range.1)).to_array();
                    for k in 0..3 {
                        sum[k] += p[k];
                    }
                    count += 1.0;
                }
            }
            let at = (count > 0.0).then(|| sum.map(|v| v / count));
            json!({ "id": id.index(), "names": names, "at": at })
        })
        .collect()
}

/// The corners of `body`: for each vertex an edge of the faces `ids` ends at,
/// where it is and which of those faces meet there, by their place in `ids`
/// from 1. A corner has no name of its own; the faces that meet at it say
/// which it is.
fn vertex_records(body: &Brep, ids: &[FaceId]) -> Vec<serde_json::Value> {
    let mut places = vec![0; ids.iter().map(|id| id.index() + 1).max().unwrap_or(0)];
    for (at, id) in ids.iter().enumerate() {
        places[id.index()] = at + 1;
    }
    let mut meeting: std::collections::BTreeMap<usize, std::collections::BTreeSet<usize>> = Default::default();
    for e in body.edge_ids() {
        let edge = body.edge(e);
        for &c in body.edge_uses(e) {
            let Some(&place) = places.get(body.coedge_face(c).index()).filter(|&&at| at > 0) else { continue };
            for end in [edge.start, edge.end] {
                meeting.entry(end.index()).or_default().insert(place);
            }
        }
    }
    let at: std::collections::BTreeMap<usize, [f64; 3]> =
        body.vertex_ids().map(|v| (v.index(), body.vertex(v).point.to_array())).collect();
    meeting
        .into_iter()
        .filter_map(|(vertex, faces)| Some(json!({ "at": at.get(&vertex)?, "faces": faces, "id": vertex })))
        .collect()
}

/// The faces of `solid`, which of them meet and the corners they meet at, as
/// the mesh's topology has them but without drawing anything: `{"faces":
/// [{"id", "names", "at"}], "edges": [{"faces": [n, m]}], "vertices": [{"at",
/// "faces": [n, m, k]}]}`, faces by their place in the list, from 1.
pub fn topology(solid: &DMSolid) -> serde_json::Value {
    let body = &solid.brep;
    let ids: Vec<FaceId> = body.face_ids().filter(|&id| body.face(id).shell.is_some()).collect();
    // Each face's place in the list, by its own number.
    let mut places = vec![0; ids.iter().map(|id| id.index() + 1).max().unwrap_or(0)];
    for (at, id) in ids.iter().enumerate() {
        places[id.index()] = at + 1;
    }
    let place = |id: FaceId| places.get(id.index()).copied().filter(|&at| at > 0);
    let edges: Vec<serde_json::Value> =
        edge_list(body, &place).into_iter().map(|(_, joined)| json!({ "faces": joined })).collect();
    json!({ "faces": face_records(body, &ids), "edges": edges, "vertices": vertex_records(body, &ids) })
}

/// The edges [`topology`] lists, in its order: each edge of `body` that is more than a point
/// and lies between two faces, with those faces' places as `place` gives them.
fn edge_list(body: &Brep, place: &dyn Fn(FaceId) -> Option<usize>) -> Vec<(springrep::topo::EdgeId, Vec<usize>)> {
    let mut edges = Vec::new();
    for e in body.edge_ids() {
        if body.edge(e).is_degenerate() {
            continue;
        }
        let joined: Vec<usize> =
            body.edge_uses(e).iter().filter_map(|&c| place(body.coedge_face(c))).collect();
        if joined.len() == 2 {
            edges.push((e, joined));
        }
    }
    edges
}

/// The edges of `solid` that lie where the edges numbered `numbers` of the OpenCascade shape
/// `brep` do, as FreeCAD numbers them from 1 (`Edge17`): for each number, the places in
/// [`topology`]'s list of edges, from 1, of the edges that lie along that one and between them
/// cover it. None where no edge of the solid does, or they cover only part of it, or the number
/// is of no edge of the shape.
///
/// An import asks, to say a fillet's edges on the solid as it is rebuilt here: the numbers
/// count OpenCascade's edges and mean nothing against this kernel's, but the edge is in the
/// same place on both. An edge of this solid lies along one of the shape's if its ends, its
/// middle and the points half way to each are on that edge, so an edge this kernel has in two
/// pieces, or begins somewhere else round a circle, is still found.
///
/// The shape is taken where the file places it as a whole, which is where the object stands:
/// FreeCAD keeps a body's feature placed in the body (the first by its sketch's placement, each
/// after it by the one before's), and anything else by its own Placement, and that is where the
/// solid it is looked for on is built.
pub fn stored_edges_on(solid: &DMSolid, brep: &str, numbers: &[usize]) -> Outcome<serde_json::Value> {
    const NEAR: f64 = 1e-4;
    let stored = brep::edges(brep, true)?;
    let body = &solid.brep;
    let ids: Vec<FaceId> = body.face_ids().filter(|&id| body.face(id).shell.is_some()).collect();
    let mut places = vec![0; ids.iter().map(|id| id.index() + 1).max().unwrap_or(0)];
    for (at, id) in ids.iter().enumerate() {
        places[id.index()] = at + 1;
    }
    let place = |id: FaceId| places.get(id.index()).copied().filter(|&at| at > 0);
    // Each edge here as five points along it, and about how long it is.
    let ours: Vec<([[f64; 3]; 5], f64)> = edge_list(body, &place)
        .into_iter()
        .filter_map(|(e, _)| {
            let edge = body.edge(e);
            let curve = edge.curve.as_ref()?;
            let at = |f: f64| curve.eval(edge.range.0 + (edge.range.1 - edge.range.0) * f).to_array();
            let length = (0..64).map(|i| distance(at(i as f64 / 64.0), at((i + 1) as f64 / 64.0))).sum();
            Some(([at(0.0), at(0.25), at(0.5), at(0.75), at(1.0)], length))
        })
        .collect();
    let found: Vec<Vec<usize>> = numbers
        .iter()
        .map(|&number| {
            let Some(Some(edge)) = number.checked_sub(1).and_then(|i| stored.get(i)) else { return Vec::new() };
            let Some(line) = edge.polyline(256) else { return Vec::new() };
            let whole: f64 = line.windows(2).map(|pair| distance(pair[0], pair[1])).sum();
            let (mut on, mut covered) = (Vec::new(), 0.0);
            for (index, (points, length)) in ours.iter().enumerate() {
                if points.iter().all(|&p| edge.distance(&line, p) < NEAR) {
                    on.push(index + 1);
                    covered += length;
                }
            }
            if (covered - whole).abs() > NEAR + 2e-3 * whole { Vec::new() } else { on }
        })
        .collect();
    Ok(json!(found))
}

/// What each edge numbered in `numbers` of `solid` is, by its place in [`topology`]'s list of
/// edges, from 1: `{"kind": "line", "start", "end"}`, `{"kind": "circle", "start", "end",
/// "center", "axis", "radius"}` for a circle or a piece of one (its ends the same for a whole
/// one, and running counter-clockwise about `axis` from `start` to `end`), or `{"kind":
/// "other", "start", "end", "points"}` with points along it for anything else. Null for a
/// number that is no edge.
///
/// What a sketch projects onto its plane when it takes an edge of the model, each time the
/// model is built.
pub fn edge_curves(solid: &DMSolid, numbers: &[usize]) -> serde_json::Value {
    let body = &solid.brep;
    let ids: Vec<FaceId> = body.face_ids().filter(|&id| body.face(id).shell.is_some()).collect();
    let mut places = vec![0; ids.iter().map(|id| id.index() + 1).max().unwrap_or(0)];
    for (at, id) in ids.iter().enumerate() {
        places[id.index()] = at + 1;
    }
    let place = |id: FaceId| places.get(id.index()).copied().filter(|&at| at > 0);
    let edges = edge_list(body, &place);
    let described: Vec<serde_json::Value> = numbers
        .iter()
        .map(|&number| {
            let Some(&(e, _)) = number.checked_sub(1).and_then(|i| edges.get(i)) else { return json!(null) };
            let edge = body.edge(e);
            let Some(curve) = edge.curve.as_ref() else { return json!(null) };
            let (t0, t1) = edge.range;
            let at = |t: f64| curve.eval(t).to_array();
            match curve {
                springrep::geom::Curve::Line(_) => json!({ "kind": "line", "start": at(t0), "end": at(t1) }),
                springrep::geom::Curve::Circle(circle) => {
                    // The edge runs the way its parameter grows, which is
                    // counter-clockwise about the circle's own axis.
                    let (start, end) = if t1 >= t0 { (at(t0), at(t1)) } else { (at(t1), at(t0)) };
                    json!({
                        "kind": "circle", "start": start, "end": end,
                        "center": circle.frame.origin.to_array(), "axis": circle.frame.z.to_array(),
                        "radius": circle.radius,
                    })
                }
                _ => {
                    let points: Vec<[f64; 3]> = (0..=32).map(|i| at(t0 + (t1 - t0) * i as f64 / 32.0)).collect();
                    json!({ "kind": "other", "start": at(t0), "end": at(t1), "points": points })
                }
            }
        })
        .collect();
    json!(described)
}

fn distance(a: [f64; 3], b: [f64; 3]) -> f64 {
    (0..3).map(|k| (a[k] - b[k]).powi(2)).sum::<f64>().sqrt()
}

/// A fillet or a chamfer of `edges`: by their names, or where any of them
/// gives the faces themselves, of the edges those faces meet at.
fn blended(body: &Brep, edges: &[EdgeSpec], size: f64, feature: &str, round: bool) -> Outcome<Brep> {
    let of_edges = |picked: &[EdgeId]| {
        kernel(if round {
            ctx::blend::fillet_edges(&cx(), body, picked, size, feature)
        } else {
            ctx::blend::chamfer_edges(&cx(), body, picked, size, feature)
        })
    };
    // The kernel numbers each blend face by the place of its edge in what
    // it was given: `owner` is the edge of ours that place stands for.
    let (out, owner): (Brep, Vec<usize>) = if edges.iter().all(|e| e.between.is_empty()) {
        let named = kernel(if round {
            ctx::blend::fillet_named(&cx(), body, &names(edges), size, feature)
        } else {
            ctx::blend::chamfer_named(&cx(), body, &names(edges), size, feature)
        });
        match named {
            Ok(out) => (out, (0..edges.len()).collect()),
            // springrep's blend by name keeps the face each pair names first
            // as the blend's first side all along a chain, and refuses a chain
            // whose pairs name its sides in different orders, as the faces an
            // edge is said from often do. Its blend of the edges themselves
            // turns them to agree. So two or more pairs it will not make by
            // name are made from the edges they name, each where faces
            // carrying its two names meet.
            Err(why) if edges.len() > 1 && edges.iter().all(|e| e.exact) => {
                let pairs = edges
                    .iter()
                    .map(|spec| {
                        let a = faces_named(body, &[FaceSpec::Name(spec.a.clone())])?;
                        let b = faces_named(body, &[FaceSpec::Name(spec.b.clone())])?;
                        Ok(a.iter().flat_map(|&x| b.iter().map(move |&y| (x, y))).collect())
                    })
                    .collect::<Outcome<Vec<_>>>()
                    .map_err(|_| why.clone())?;
                let (picked, owner) = meeting(body, &pairs).map_err(|_| why.clone())?;
                (of_edges(&picked).map_err(|_| why)?, owner)
            }
            Err(why) => return Err(why),
        }
    } else {
        let pairs = edges
            .iter()
            .map(|spec| spec.between.iter().map(|p| Ok((face_numbered(body, p[0])?, face_numbered(body, p[1])?))).collect())
            .collect::<Outcome<Vec<_>>>()?;
        let (picked, owner) = meeting(body, &pairs)?;
        (of_edges(&picked)?, owner)
    };
    Ok(renamed(out, edges, &owner, feature, if round { "round_" } else { "bevel_" }))
}

/// The edges of `body` where the two faces of a pair in `pairs[i]` meet, each once, and for each
/// the `i` that picked it.
fn meeting(body: &Brep, pairs: &[Vec<(FaceId, FaceId)>]) -> Outcome<(Vec<EdgeId>, Vec<usize>)> {
    let (mut picked, mut owner) = (Vec::new(), Vec::new());
    for (index, pairs) in pairs.iter().enumerate() {
        for &(a, b) in pairs {
            for e in body.edge_ids() {
                if body.edge(e).is_degenerate() || picked.contains(&e) {
                    continue;
                }
                let on: Vec<FaceId> = body.edge_uses(e).iter().map(|&c| body.coedge_face(c)).collect();
                if on.len() == 2 && ((on[0] == a && on[1] == b) || (on[0] == b && on[1] == a)) {
                    picked.push(e);
                    owner.push(index);
                }
            }
        }
    }
    if picked.is_empty() {
        return Err("the faces given meet at no edge".into());
    }
    Ok((picked, owner))
}

/// A chamfer of `edges` set back `distance` on each edge's face `a` and, with `second`, that on
/// its face `b`, or with `angle`, whose bevel leaves face `a` at that angle (radians) to it: the
/// chamfers FreeCAD makes of two distances and of a distance and an angle. With neither it is
/// [`blended`], `distance` on both faces.
fn chamfered(
    body: &Brep,
    edges: &[EdgeSpec],
    distance: f64,
    second: Option<f64>,
    angle: Option<f64>,
    feature: &str,
) -> Outcome<Brep> {
    let second = match (second, angle) {
        (None, None) => return blended(body, edges, distance, feature, false),
        (Some(_), Some(_)) => return Err("a chamfer has a second distance or an angle, not both".into()),
        (Some(second), None) => second,
        (None, Some(angle)) => {
            let picked = picked_with_first(body, edges)?;
            if let [(edge, first, owner)] = picked[..] {
                let out = kernel(ctx::blend::chamfer_distance_angle(&cx(), body, edge, first, distance, angle, feature))?;
                return Ok(renamed(out, edges, &[owner], feature, "bevel_"));
            }
            // Springrep's chamfer at an angle takes one edge. Along several it is a chamfer of
            // two distances whose second is how far from the edge the bevel meets the other
            // face, which between flat faces is the same along every edge they meet at one
            // angle at.
            let mut reach: Option<f64> = None;
            for &(edge, _, _) in &picked {
                let here = flat_reach(body, edge, distance, angle)?.ok_or(
                    "a chamfer at an angle along several edges is made only where their faces are flat: \
                     make one chamfer of each edge",
                )?;
                match reach {
                    None => reach = Some(here),
                    Some(there) if (there - here).abs() <= 1e-9 * there.max(1.0) => {}
                    Some(_) => {
                        return Err("a chamfer at an angle along several edges is made only where their \
                                    faces meet at one angle: make one chamfer of each edge"
                            .into());
                    }
                }
            }
            reach.ok_or("the faces given meet at no edge")?
        }
    };
    if edges.iter().all(|e| e.between.is_empty()) {
        let out = kernel(ctx::blend::chamfer_two_named(&cx(), body, &names(edges), distance, second, feature))?;
        let owner: Vec<usize> = (0..edges.len()).collect();
        return Ok(renamed(out, edges, &owner, feature, "bevel_"));
    }
    let picked = picked_with_first(body, edges)?;
    let [(edge, first, owner)] = picked[..] else {
        return Err("a chamfer of two distances along edges found by their faces' numbers takes one edge: \
                    springrep's chamfer of an edge by two distances takes one at a time"
            .into());
    };
    let out = kernel(ctx::blend::chamfer_two_edges(&cx(), body, edge, first, distance, second, feature))?;
    Ok(renamed(out, edges, &[owner], feature, "bevel_"))
}

/// Each edge of `body` that `edges` say, with the face of the two it lies between that its spec
/// names `a` (or gives first of a pair), and the place of that spec in `edges`.
fn picked_with_first(body: &Brep, edges: &[EdgeSpec]) -> Outcome<Vec<(EdgeId, FaceId, usize)>> {
    let carrying = |name: &str| -> Outcome<Vec<FaceId>> {
        let (feature, face) = name.split_once('.').ok_or_else(|| format!("'{name}' is not a face's name"))?;
        let wanted = FaceName::new(feature, face);
        Ok(body
            .face_ids()
            .filter(|&id| body.face(id).shell.is_some() && body.face(id).names.contains(&wanted))
            .collect())
    };
    let mut out: Vec<(EdgeId, FaceId, usize)> = Vec::new();
    for (index, spec) in edges.iter().enumerate() {
        let pairs = if spec.between.is_empty() {
            vec![(carrying(&spec.a)?, carrying(&spec.b)?)]
        } else {
            spec.between
                .iter()
                .map(|pair| Ok((vec![face_numbered(body, pair[0])?], vec![face_numbered(body, pair[1])?])))
                .collect::<Outcome<Vec<_>>>()?
        };
        for (a, b) in pairs {
            for e in body.edge_ids() {
                if body.edge(e).is_degenerate() || out.iter().any(|&(x, _, _)| x == e) {
                    continue;
                }
                let on: Vec<FaceId> = body.edge_uses(e).iter().map(|&c| body.coedge_face(c)).collect();
                let [f, g] = on[..] else { continue };
                if a.contains(&f) && b.contains(&g) {
                    out.push((e, f, index));
                } else if a.contains(&g) && b.contains(&f) {
                    out.push((e, g, index));
                }
            }
        }
    }
    if out.is_empty() {
        return Err("the faces given meet at no edge".into());
    }
    Ok(out)
}

/// How far from `edge` a bevel set back `distance` on one of its faces at `angle` to it meets the
/// other, where both faces are flat; None where either is not. In the section square
/// to the edge the bevel, the edge's point and the faces make a triangle whose angles at the
/// bevel's ends are `angle` and the faces' angle at the edge, which gives the rest.
fn flat_reach(body: &Brep, edge: EdgeId, distance: f64, angle: f64) -> Outcome<Option<f64>> {
    let mut into = Vec::new();
    for &c in body.edge_uses(edge) {
        let face = body.face(body.coedge_face(c));
        let Surface::Plane(plane) = &face.surface else { return Ok(None) };
        let out = if face.reversed { -plane.frame.z } else { plane.frame.z };
        let along = body.vertex(body.coedge_end(c)).point - body.vertex(body.coedge_start(c)).point;
        // A face's loops run so that the face lies to their left, looking from outside.
        let Some(left) = out.cross(along).unit() else { return Ok(None) };
        into.push(left);
    }
    let [m, n] = into[..] else { return Ok(None) };
    let between = m.dot(n).clamp(-1.0, 1.0).acos();
    let opposite = (between + angle).sin();
    if !(between + angle < std::f64::consts::PI - 1e-9) || opposite <= 1e-12 {
        return Err("a chamfer whose bevel does not meet the edge's other face".into());
    }
    Ok(Some(distance * angle.sin() / opposite))
}

/// `out`, a blend by `feature` whose faces springrep calls `<feature>.<word>`
/// whatever their edge, with each such face called as its edge asks
/// (`<prefix><called>`), as [`renamed`] calls the faces of the others: the
/// edge is the one whose two faces it lies beside. A face beside no edge's
/// two, as a corner's patch between rounds, keeps its name.
fn named_along(mut out: Brep, edges: &[EdgeSpec], feature: &str, word: &str, prefix: &str) -> Brep {
    if edges.iter().all(|e| e.called.is_none()) {
        return out;
    }
    let made = FaceName::new(feature, word);
    #[allow(clippy::disallowed_types)]
    let mut beside: std::collections::HashMap<FaceId, Vec<FaceId>> = std::collections::HashMap::new();
    for e in out.edge_ids() {
        let on: Vec<FaceId> = out.edge_uses(e).iter().map(|&c| out.coedge_face(c)).collect();
        for &f in &on {
            for &g in &on {
                if f != g {
                    beside.entry(f).or_default().push(g);
                }
            }
        }
    }
    let carries = |f: FaceId, name: &str| out.face(f).names.iter().any(|n| n.to_string() == name);
    // What each name of each face becomes, in the order `rename_faces`
    // comes to them: face by face, each face's names in order.
    let mut queue = std::collections::VecDeque::new();
    for f in out.face_ids() {
        let called = out.face(f).names.contains(&made).then(|| {
            let near = beside.get(&f).map(Vec::as_slice).unwrap_or(&[]);
            let mut found = edges
                .iter()
                .filter(|spec| near.iter().any(|&g| carries(g, &spec.a)) && near.iter().any(|&g| carries(g, &spec.b)));
            // A corner's patch lies beside the faces of every edge there:
            // it is no one edge's.
            match (found.next(), found.next()) {
                (Some(spec), None) => spec.called.clone(),
                _ => None,
            }
        });
        for name in &out.face(f).names {
            let now = match &called {
                Some(Some(called)) if name == &made => FaceName::new(feature, format!("{prefix}{called}")),
                _ => name.clone(),
            };
            queue.push_back((name.clone(), now));
        }
    }
    out.rename_faces(|name| {
        let now = match queue.pop_front() {
            Some((was, now)) if &was == name => now,
            _ => name.clone(),
        };
        std::iter::once(now)
    });
    out
}

/// `out`, a blend by `feature`, with each face it made called what its
/// edge asks (`called`) and not by the edge's number: `round_<i>` becomes
/// `round_<called>`. A number moves when an edge before it is taken out of
/// the blend, and whatever referred to the face by it then means another.
fn renamed(mut out: Brep, edges: &[EdgeSpec], owner: &[usize], feature: &str, prefix: &str) -> Brep {
    if edges.iter().all(|e| e.called.is_none()) {
        return out;
    }
    out.rename_faces(|name| {
        let called = (name.feature == feature)
            .then(|| name.face.strip_prefix(prefix)?.parse::<usize>().ok())
            .flatten()
            .and_then(|place| edges.get(*owner.get(place)?)?.called.as_ref());
        std::iter::once(match called {
            Some(called) => FaceName::new(feature, format!("{prefix}{called}")),
            None => name.clone(),
        })
    });
    out
}

/// Every flat face of `solid`: the names it carries, a point of it and the
/// way it looks, out of the solid. What an import matches a sketch's plane
/// against, to find the face the sketch was drawn on.
pub fn flat_faces(solid: &DMSolid) -> serde_json::Value {
    let body = &solid.brep;
    let mut out = Vec::new();
    for id in body.face_ids() {
        let face = body.face(id);
        let Surface::Plane(plane) = &face.surface else { continue };
        if face.shell.is_none() || face.names.is_empty() {
            continue;
        }
        let normal = if face.reversed { -plane.frame.z } else { plane.frame.z };
        let names: Vec<String> = face.names.iter().map(|n| n.to_string()).collect();
        out.push(json!({ "names": names, "origin": plane.frame.origin.to_array(), "normal": normal.to_array() }));
    }
    json!(out)
}

pub fn run(op: &Op, inputs: &[&Brep]) -> Outcome<DMSolid> {
    let mut notes = Vec::new();
    let mut color = None;
    let brep = match op {
        Op::Block { frame, size, name } => {
            kernel(primitive::block(&kernel(frame.frame())?, v3(*size), name))?
        }
        Op::Cylinder { frame, radius, height, name } => {
            kernel(primitive::cylinder(&kernel(frame.frame())?, *radius, *height, name))?
        }
        Op::Sphere { frame, radius, name } => {
            kernel(primitive::sphere(&kernel(frame.frame())?, *radius, name))?
        }
        Op::Cone { frame, bottom, top, height, name } => {
            kernel(primitive::cone(&kernel(frame.frame())?, *bottom, *top, *height, name))?
        }
        Op::Torus { frame, major, minor, name } => {
            kernel(primitive::torus(&kernel(frame.frame())?, *major, *minor, name))?
        }
        Op::Ellipsoid { frame, radii, name } => {
            kernel(primitive::ellipsoid(&kernel(frame.frame())?, v3(*radii), name))?
        }
        Op::Wedge { frame, min, max, top_min, top_max, name } => {
            wedge::wedge(&kernel(frame.frame())?, *min, *max, *top_min, *top_max, name)?
        }
        Op::Polyhedron { frame, points, faces, name } => {
            polyhedron::polyhedron(&kernel(frame.frame())?, points, faces, name)?
        }
        Op::Extrude {
            segments,
            frame,
            from,
            to,
            until,
            up_to,
            reversed,
            offset,
            taper,
            slant,
            start,
            end,
            behind,
            behind_up_to,
            behind_offset,
            behind_on,
            mirrored,
            up_to_solid,
            out_of,
            name,
        } => {
            let frame = kernel(frame.frame())?;
            let base = frame.translated(frame.z * *from);
            let outlines = profiles(segments)?;
            let tapered = taper.iter().any(|a| a.abs() > 1e-12);
            let start = start.as_ref().map(extrude::PlaneSpec::plane).transpose()?;
            if start.is_some() && (tapered || slant.is_some()) {
                return Err(
                    "an extrusion that starts at a plane tilted to its sketch runs square to the sketch, with straight sides"
                        .into(),
                );
            }
            // Along a way of its own, it is the square sweep slanted: so a
            // plane it stops at is taken back to where the square one stops,
            // and a face ahead is looked for along the way it runs.
            let lean = slant.map(|along| extrude::lean(&frame, v3(along))).transpose()?;
            let way = lean.and_then(|s| (frame.z + s).unit());
            let square = |plane: (springrep::math::Point3, Vec3)| match lean {
                Some(s) => extrude::unslanted(plane, &frame, s),
                None => Ok(plane),
            };
            // A frame of the square sweep, as high above the sketch, where
            // the slanted one is at that height.
            let slid = |at: Frame| match lean {
                Some(s) => at.translated(s * (at.origin - frame.origin).dot(frame.z)),
                None => at,
            };
            if *up_to_solid {
                if tapered {
                    return Err("an extrusion up to a shape has straight sides".into());
                }
                if start.is_some() {
                    return Err("an extrusion up to a shape starts at its sketch's plane, or at one parallel to it".into());
                }
                if until.is_some()
                    || up_to.is_some()
                    || end.is_some()
                    || behind.is_some()
                    || behind_up_to.is_some()
                    || *mirrored
                {
                    return Err("an extrusion up to a shape goes one way, with at most a length the other way".into());
                }
            }
            let face = match (until, up_to) {
                (None, None) => None,
                _ => {
                    if tapered {
                        return Err("an extrusion up to a face has straight sides".into());
                    }
                    let target = input(inputs, 0, "the solid the face is on")?;
                    // A face found is found ahead of where the sweep starts.
                    let ahead = match start {
                        Some(plane) => extrude::raised(&outlines, &frame, plane)?,
                        None => frame,
                    };
                    extrude::until_face(&outlines, &slid(ahead), *reversed, target, until.as_ref(), *up_to, way)?
                        .map(|(id, called)| (target, id, called))
                }
            };
            // A face that is not flat has no plane for the sweep to end at:
            // it is cut off at the face itself, moved `offset` beneath it.
            let bent = match &face {
                Some((target, id, called)) if !matches!(target.face(*id).surface, Surface::Plane(_)) => {
                    if start.is_some()
                        || lean.is_some()
                        || end.is_some()
                        || behind.is_some()
                        || behind_up_to.is_some()
                        || *mirrored
                    {
                        return Err(format!(
                            "{called} is not flat: an extrusion up to it starts at its sketch's plane and runs square to it, one way, with at most a length the other way"
                        ));
                    }
                    Some(extrude::extrude_to_curved(&outlines, &frame, -from, target, *id, called, *offset, name)?)
                }
                _ => None,
            };
            let flat = bent.is_none();
            // The plane of a face it goes up to, as the square sweep meets it.
            let plane_of = |target: &Brep, id: FaceId, called: &str, offset: f64| {
                square(extrude::face_plane(target, id, called, offset)?)
            };
            // A plane given outright, moved `offset` on past where it is, the
            // way the sweep runs to reach it from where it starts.
            let past = |plane: (springrep::math::Point3, Vec3), offset: f64, called: &str| -> Outcome<_> {
                if offset == 0.0 {
                    return Ok(plane);
                }
                let ahead = match start {
                    Some(at) => extrude::raised(&outlines, &frame, at)?,
                    None => frame,
                };
                let side = extrude::height(&outlines, &ahead, square(plane)?, called)?.signum();
                let travel = lean.map_or(frame.z, |s| frame.z + s) * side;
                let normal = plane.1.unit().ok_or("the plane has no normal")?;
                let onward = if normal.dot(travel) < 0.0 { -normal } else { normal };
                Ok((plane.0 + onward * offset, plane.1))
            };
            // Where the first side ends, where that is a plane: a face's, or
            // one given outright.
            let ended = match (&face, end) {
                (Some((target, id, called)), _) if flat => Some((plane_of(target, *id, called, *offset)?, called.clone())),
                (Some(_), _) => None,
                (None, Some(spec)) => {
                    if tapered {
                        return Err("an extrusion up to a plane has straight sides".into());
                    }
                    Some((square(past(spec.plane()?, *offset, extrude::ENDS)?)?, extrude::ENDS.to_string()))
                }
                (None, None) => None,
            };
            // The second side's far end, where it is a face's plane.
            let second = match (behind, behind_up_to) {
                (None, None) => None,
                _ if tapered => {
                    return Err("an extrusion whose second side goes up to a face has straight sides".into());
                }
                (Some(spec), _) => Some(square(past(spec.plane()?, *behind_offset, extrude::SECOND)?)?),
                (None, Some(which)) => {
                    let target = input(inputs, *behind_on, "the solid its second side goes up to")?;
                    // Found the other way from where the sweep starts: from
                    // the way a face named for the first side lies, which
                    // says the way itself.
                    let ahead = match start {
                        Some(plane) => extrude::raised(&outlines, &frame, plane)?,
                        None => frame,
                    };
                    let backward = match (&ended, until.is_some() || end.is_some()) {
                        (Some((plane, called)), true) => extrude::height(&outlines, &ahead, *plane, called)? > 0.0,
                        _ => !*reversed,
                    };
                    let found = extrude::until_face(&outlines, &slid(ahead), backward, target, None, Some(*which), way)
                        .map_err(|why| format!("its second side: {why}"))?;
                    match found {
                        Some((id, called)) => Some(plane_of(target, id, &called, *behind_offset)?),
                        None => None,
                    }
                }
            };
            // Both ways up to the one face: the second end is the first's,
            // mirrored in the plane the sweep starts at.
            let (second, begun) = match (&ended, *mirrored) {
                (Some((end, _)), true) => {
                    if start.is_some() {
                        return Err(
                            "an extrusion both ways up to a face starts at its sketch's plane, or at one parallel to it".into(),
                        );
                    }
                    (Some(extrude::mirrored(*end, &frame)), extrude::MIRRORED)
                }
                _ => (second, extrude::SECOND),
            };
            let mut parts = bent.unwrap_or_default();
            if *up_to_solid {
                let target = input(inputs, 0, "the solid it goes up to")?;
                // Along a way of its own: up to the solid taken back to where
                // the square sweep meets it.
                let back;
                let target = match lean {
                    Some(s) => {
                        back = extrude::leaned(target, &frame, -s)?;
                        &back
                    }
                    None => target,
                };
                parts = extrude::extrude_to_solid(&outlines, &frame, *reversed, -from, target, *out_of, name)?;
            }
            for profile in outlines.iter().filter(|_| !*up_to_solid && flat) {
                if let Some(begin) = second {
                    // From the second side's face to where the first side
                    // ends: its face, or its length from where it starts.
                    let far = if *reversed { *from } else { *to };
                    let (end, called) = match (&ended, &start) {
                        (Some((plane, called)), _) => (*plane, called.as_str()),
                        (None, Some((origin, normal))) => ((*origin + frame.z * far, *normal), "where it ends"),
                        (None, None) => ((frame.origin + frame.z * far, frame.z), "where it ends"),
                    };
                    parts.push(extrude::extrude_between(profile, &frame, begin, begun, end, 0.0, called, name)?);
                    continue;
                }
                parts.push(match (&start, &ended) {
                    (Some(start), Some((end, called))) => {
                        extrude::extrude_between(profile, &frame, *start, extrude::STARTS, *end, -from, called, name)?
                    }
                    (Some((origin, normal)), None) => extrude::extrude_between(
                        profile,
                        &frame,
                        (*origin + frame.z * *from, *normal),
                        extrude::STARTS,
                        (*origin + frame.z * *to, *normal),
                        0.0,
                        "where it ends",
                        name,
                    )?,
                    (None, Some((end, called))) if lean.is_some() || face.is_none() => {
                        let begin = (frame.origin, frame.z);
                        extrude::extrude_between(profile, &frame, begin, "its sketch's plane", *end, -from, called, name)?
                    }
                    (None, Some(_)) => match &face {
                        Some((target, id, called)) => {
                            extrude::extrude_until(profile, &frame, -from, target, *id, called, *offset, name)?
                        }
                        None => return Err("the face it goes up to is not on a solid".into()),
                    },
                    (None, None) if tapered => extrude::tapered(profile, &frame, *from, *to, *taper, name)?,
                    (None, None) => kernel(ctx::sweep::extrude(&cx(), profile, &base, to - from, name))?,
                });
            }
            let joined = together(parts)?;
            match slant {
                Some(along) => extrude::slanted(&joined, &frame, v3(*along))?,
                None => joined,
            }
        }
        Op::Sweep { segments, frame, path, path_frame, twist, name } => {
            let (frame, path_frame) = (kernel(frame.frame())?, kernel(path_frame.frame())?);
            together(path::sweep(segments, &frame, path, &path_frame, *twist, name)?)?
        }
        Op::Helix { segments, frame, origin, dir, pitch, turns, left, growth, name } => {
            let frame = kernel(frame.frame())?;
            let axis = v3(*dir).unit().ok_or("the axis has no direction")?;
            if !(turns.is_finite() && *turns > 0.0) {
                return Err("a helix turns more than nothing".into());
            }
            if !pitch.is_finite() || *pitch < 0.0 {
                return Err("a helix's pitch is not less than nothing".into());
            }
            let screw = sweep::Helix {
                origin: v3(*origin),
                axis,
                rise: pitch / std::f64::consts::TAU,
                sign: if *left { -1.0 } else { 1.0 },
            };
            let angle = turns * std::f64::consts::TAU;
            if !growth.is_finite() {
                return Err("a helix's growth is a number".into());
            }
            if growth.abs() > 1e-12 {
                together(path::spiral(segments, &frame, &screw, angle, *growth, name)?)?
            } else {
                let mut parts = Vec::new();
                for profile in &profiles(segments)? {
                    parts.push(kernel(ctx::sweep::helix(&cx(), profile, &frame, &screw, angle, name))?);
                }
                together(parts)?
            }
        }
        Op::Loft { sections, ruled, apex, developable, name } => {
            let mut placed = Vec::new();
            for section in sections {
                let mut outlines = profiles(&section.segments)?;
                if outlines.len() != 1 {
                    return Err("each section of a loft is one closed outline".into());
                }
                placed.push(Section::new(outlines.remove(0), kernel(section.frame.frame())?));
            }
            match (apex, developable) {
                (Some(_), true) => return Err("a developable loft joins two sections, and runs on to no point".into()),
                (Some(apex), false) => kernel(ctx::loft::loft_to_point(&cx(), &placed, v3(*apex), *ruled, name))?,
                (None, true) => kernel(ctx::loft::loft_developable(&cx(), &placed, name))?,
                (None, false) => kernel(ctx::loft::loft(&cx(), &placed, *ruled, name))?,
            }
        }
        Op::Revolve { segments, frame, origin, dir, angle, until, up_to, out_of, name } => {
            let frame = kernel(frame.frame())?;
            let (origin, axis) = (v3(*origin), v3(*dir));
            let outlines = profiles(segments)?;
            let mut parts = Vec::new();
            if let Some(which) = up_to {
                let target = input(inputs, 0, "the solid to turn up to")?;
                let axis = axis.unit().ok_or("the axis has no direction")?;
                for profile in &outlines {
                    parts.push(extrude::turned_until(profile, &frame, origin, axis, target, *which, *out_of, name)?);
                }
            } else {
                let full = std::f64::consts::TAU;
                let angle = match until {
                    Some(spec) => {
                        let target = input(inputs, 0, "the solid the face is on")?;
                        let (id, called) = extrude::named(target, spec)?;
                        let axis = axis.unit().ok_or("the axis has no direction")?;
                        extrude::angle_until(&outlines, &frame, origin, axis, target, id, &called)?
                    }
                    None if angle.abs() >= full - 1e-9 => full,
                    None => *angle,
                };
                for profile in &outlines {
                    parts.push(kernel(ctx::sweep::revolve(&cx(), profile, &frame, origin, axis, angle, name))?);
                }
            }
            together(parts)?
        }
        Op::Holes { frame, centers, section, reversed, name } => {
            let frame = kernel(frame.frame())?;
            together(hole::holes(&frame, centers, section, *reversed, name)?)?
        }
        Op::Union => match inputs {
            [] => return Err("a union needs a solid".into()),
            [one] => (*one).clone(),
            many => kernel(ctx::boolean::union_all(&cx(), many))?,
        },
        Op::Difference => {
            let target = input(inputs, 0, "the solid to cut")?;
            if inputs.len() < 2 {
                return Err("a cut needs a tool".into());
            }
            kernel(ctx::boolean::difference_all(&cx(), target, &inputs[1..]))?
        }
        Op::Intersection => {
            let mut out = input(inputs, 0, "the first solid")?.clone();
            if inputs.len() < 2 {
                return Err("an intersection needs two solids".into());
            }
            for other in &inputs[1..] {
                out = kernel(ctx::boolean::intersection(&cx(), &out, other))?;
            }
            out
        }
        Op::Fillet { edges, radius, radii, radius_to, rho, middle, setback, name } => {
            let body = input(inputs, 0, "the solid to fillet")?;
            let shaped = [radii.is_some(), radius_to.is_some(), rho.is_some(), middle.is_some(), setback.is_some()];
            if shaped.iter().filter(|&&on| on).count() > 1 {
                return Err("a fillet has its own radius for each edge, a radius that runs along its edge, \
                            a conic's shape, a smooth section's or a set-back corner, one of them only"
                    .into());
            }
            // Springrep calls every face these make `<name>.round`; each is
            // called after its edge, as a fillet of one radius's are.
            let along = |out: Brep| named_along(out, edges, name, "round", "round_");
            if let Some(radii) = radii {
                if radii.len() != edges.len() {
                    return Err("a fillet gives a radius for each of its edges".into());
                }
                let picked = picked_with_first(body, edges)?;
                let each: Vec<(EdgeId, f64)> = picked.iter().map(|&(e, _, owner)| (e, radii[owner])).collect();
                along(kernel(ctx::blend::fillet_radii(&cx(), body, &each, name))?)
            } else if let Some(to) = radius_to {
                let [(edge, _, _)] = picked_with_first(body, edges)?[..] else {
                    return Err("a fillet whose radius runs along its edge rounds one edge".into());
                };
                let from = body.vertex(body.edge(edge).start).point;
                along(kernel(ctx::blend::fillet_variable_section(&cx(), body, edge, from, *radius, *to, name))?)
            } else if let Some(rho) = rho {
                if !(rho.is_finite() && *rho > 0.0 && *rho < 1.0) {
                    return Err("a conic fillet's rho is between 0 and 1".into());
                }
                let picked: Vec<EdgeId> = picked_with_first(body, edges)?.iter().map(|p| p.0).collect();
                along(kernel(ctx::blend::fillet_conic(&cx(), body, &picked, *radius, *rho, name))?)
            } else if let Some(middle) = middle {
                let picked: Vec<EdgeId> = picked_with_first(body, edges)?.iter().map(|p| p.0).collect();
                along(kernel(ctx::blend::fillet_g2(&cx(), body, &picked, *radius, *middle, name))?)
            } else if let Some(setback) = setback {
                let picked: Vec<EdgeId> = picked_with_first(body, edges)?.iter().map(|p| p.0).collect();
                if picked.len() != 3 {
                    return Err("a set-back fillet rounds the three edges at one corner".into());
                }
                along(kernel(ctx::blend::fillet_setback(&cx(), body, &picked, *radius, *setback, name))?)
            } else {
                blended(body, edges, *radius, name, true)?
            }
        }
        Op::Chamfer { edges, distance, second, angle, distances, distance_to, second_to, name } => {
            let body = input(inputs, 0, "the solid to chamfer")?;
            if let Some(distances) = distances {
                if second.is_some() || angle.is_some() || distance_to.is_some() {
                    return Err("a chamfer with a distance for each edge has the same on both faces".into());
                }
                if distances.len() != edges.len() {
                    return Err("a chamfer gives a distance for each of its edges".into());
                }
                let picked = picked_with_first(body, edges)?;
                let each: Vec<(EdgeId, f64)> = picked.iter().map(|&(e, _, owner)| (e, distances[owner])).collect();
                named_along(kernel(ctx::blend::chamfer_distances(&cx(), body, &each, name))?, edges, name, "bevel", "bevel_")
            } else if let Some(to) = distance_to {
                if angle.is_some() {
                    return Err("a chamfer whose distance runs along its edge has no angle".into());
                }
                let [(edge, first, _)] = picked_with_first(body, edges)?[..] else {
                    return Err("a chamfer whose distance runs along its edge bevels one edge".into());
                };
                let from = body.vertex(body.edge(edge).start).point;
                let on_other = match (second, second_to) {
                    (Some(a), Some(b)) => [*a, *b],
                    (Some(a), None) => [*a, *a],
                    (None, Some(b)) => [*distance, *b],
                    (None, None) => [*distance, *to],
                };
                let out = kernel(ctx::blend::chamfer_variable(&cx(), body, edge, from, first, [*distance, *to], on_other, name))?;
                named_along(out, edges, name, "bevel", "bevel_")
            } else {
                chamfered(body, edges, *distance, *second, *angle, name)?
            }
        }
        Op::Defeature { faces } => {
            let body = input(inputs, 0, "the solid to take faces off")?;
            let gone = faces_named(body, faces)?;
            if gone.is_empty() {
                return Err("taking faces off needs a face".into());
            }
            kernel(ctx::edit::delete_faces(&cx(), body, &gone))?
        }
        Op::FullRound { faces, name } => {
            let body = input(inputs, 0, "the solid to round")?;
            let faces = faces_named(body, faces)?;
            let [a, b, c] = faces[..] else {
                return Err("a full round takes three faces: the middle one and one either side of it".into());
            };
            // The middle is the one that meets both the others.
            let meets = |f: FaceId, g: FaceId| {
                body.edge_ids().any(|e| {
                    let on: Vec<FaceId> = body.edge_uses(e).iter().map(|&u| body.coedge_face(u)).collect();
                    on.contains(&f) && on.contains(&g)
                })
            };
            let middles: Vec<(FaceId, FaceId, FaceId)> = [(a, b, c), (b, a, c), (c, a, b)]
                .into_iter()
                .filter(|&(m, x, y)| meets(m, x) && meets(m, y))
                .collect();
            let (middle, side_a, side_b) = match middles[..] {
                [one] => one,
                _ => (b, a, c),
            };
            kernel(ctx::blend::full_round(&cx(), body, side_a, middle, side_b, name))?
        }
        Op::Offset { distance, name } => {
            let body = input(inputs, 0, "the solid to offset")?;
            if !distance.is_finite() {
                return Err("an offset is a distance".into());
            }
            kernel(ctx::edit::offset(&cx(), body, *distance, name))?
        }
        Op::Thicken { faces, thickness } => {
            let body = input(inputs, 0, "the solid whose faces to thicken")?;
            let faces = faces_named(body, faces)?;
            if faces.is_empty() {
                return Err("thickening needs a face".into());
            }
            kernel(ctx::edit::thicken(&cx(), body, &faces, *thickness))?
        }
        Op::MoveFaces { faces, distance } => {
            let body = input(inputs, 0, "the solid whose faces to move")?;
            let faces = faces_named(body, faces)?;
            if faces.is_empty() {
                return Err("moving faces needs a face".into());
            }
            #[allow(clippy::disallowed_types)]
            let by: std::collections::HashMap<FaceId, f64> = faces.iter().map(|&f| (f, *distance)).collect();
            let out = kernel(ctx::edit::offset_faces(&cx(), body, &by))?;
            if out.solid_ids().next().is_none() {
                return Err("the faces close on the way: moved that far, nothing is left".into());
            }
            out
        }
        Op::Shell { faces, thickness, outward, rounded, name } => {
            let body = input(inputs, 0, "the solid to hollow")?;
            let open = faces_named(body, faces)?;
            let wall = if *outward { Wall::Outward } else { Wall::Inward };
            if *rounded {
                kernel(ctx::edit::shell_rounded(&cx(), body, &open, *thickness, wall, name))?
            } else {
                kernel(ctx::edit::shell(&cx(), body, &open, *thickness, wall, name))?
            }
        }
        Op::Draft { faces, origin, pull, angle, parted } => {
            let body = input(inputs, 0, "the solid to draft")?;
            let faces = faces_named(body, faces)?;
            if faces.is_empty() {
                return Err("a draft needs a face".into());
            }
            let neutral = kernel(Frame::from_axis(v3(*origin), v3(*pull)))?;
            if *parted {
                kernel(ctx::edit::draft_parted(&cx(), body, &faces, &neutral, *angle))?
            } else {
                kernel(ctx::edit::draft(&cx(), body, &faces, &neutral, *angle))?
            }
        }
        Op::Transform { rows, t, tag, called } => {
            let mut out = input(inputs, 0, "the solid to move")?.clone();
            out.transform(&kernel(Transform::rigid(*rows, v3(*t)))?);
            if let Some(called) = called {
                // By what the feature is called, without the number that tells
                // it from another called the same: nothing is named for that.
                out.rename_faces(|name| Some(FaceName::new(called, format!("{}_{}", short_name(&name.feature), name.face))));
            }
            tagged(&mut out, tag)?;
            out
        }
        Op::Scale { origin, factor, tag } => {
            let mut out = input(inputs, 0, "the solid to scale")?.clone();
            if !(factor.is_finite() && *factor > 1e-9) {
                return Err("a solid is made larger or smaller by a factor above zero".into());
            }
            let f = *factor;
            let rows = [[f, 0.0, 0.0], [0.0, f, 0.0], [0.0, 0.0, f]];
            // p ↦ o + f(p − o)
            kernel(out.transform_similar(rows, v3(*origin) * (1.0 - f)))?;
            tagged(&mut out, tag)?;
            out
        }
        Op::Mirror { origin, normal, tag } => {
            let mut out = input(inputs, 0, "the solid to mirror")?.clone();
            let n = v3(*normal).unit().ok_or("the mirror plane's normal is zero")?.to_array();
            // p ↦ p − 2((p − o)·n)n
            let rows: [[f64; 3]; 3] = std::array::from_fn(|i| {
                std::array::from_fn(|j| f64::from(i == j) - 2.0 * n[i] * n[j])
            });
            let t = v3(n) * (2.0 * v3(*origin).dot(v3(n)));
            kernel(out.transform_similar(rows, t))?;
            tagged(&mut out, tag)?;
            out
        }
        Op::Step { text, name, piece } => {
            let read = read_step(text.as_bytes(), name, piece.as_deref(), &mut notes)?;
            color = read.color;
            read.brep
        }
        Op::Bend { edge, angle, radius, length, length_to, position, offset, gap, extend, relief, miter, name } => {
            let body = input(inputs, 0, "the sheet to bend")?;
            let bend = sheet::Bend {
                edge,
                angle: *angle,
                radius: *radius,
                length: *length,
                length_to: *length_to,
                position: *position,
                offset: *offset,
                gap: *gap,
                extend: *extend,
                relief: *relief,
                miter: *miter,
                name,
            };
            sheet::bend(body, &bend)?
        }
        Op::Unfold { face, k, name } => {
            sheet::unfold(input(inputs, 0, "the sheet to lay flat")?, face, *k, name)?
        }
    };
    Ok(DMSolid::new(brep, notes, color))
}

/// What a STEP file read as one feature comes to.
struct ReadStep {
    brep: Brep,
    /// Each name the kernel gave a face and the one that took its place.
    renamed: Vec<(String, String)>,
    /// See [`main_color`].
    color: Option<[f64; 3]>,
}

/// What the kernel calls the faces of a STEP file as it reads it, before they are named for
/// the feature that imports them. No feature's name has a dot, so no face of a document's is
/// called this.
const READ_AS: &str = "step.read";

/// A STEP file lately read, with what came of reading it.
struct Read {
    text: Box<[u8]>,
    import: Arc<OnceLock<Outcome<Arc<step::Import>>>>,
}

/// The STEP files lately read, the last asked for first. The pieces of a file are features of
/// their own, which the app builds at once on threads of their own; this has them read it once
/// between them. The app empties it when a build is done ([`dm_step_forget`]), so that a file
/// of megabytes is not held after.
static READS: Mutex<Vec<Read>> = Mutex::new(Vec::new());

/// How many files [`READS`] keeps.
const KEPT_READS: usize = 4;

/// What the kernel reads of STEP `text`: read the first time it is asked for, and while it is
/// read, waited for by any other thread that asks.
fn import_of(text: &[u8]) -> Outcome<Arc<step::Import>> {
    let cell = {
        let mut reads = READS.lock().unwrap_or_else(|e| e.into_inner());
        let read = match reads.iter().position(|r| *r.text == *text) {
            Some(k) => reads.remove(k),
            None => Read { text: text.into(), import: Arc::default() },
        };
        let cell = read.import.clone();
        reads.insert(0, read);
        reads.truncate(KEPT_READS);
        cell
    };
    cell.get_or_init(|| kernel(step::read(text, READ_AS)).map(Arc::new)).clone()
}

/// What tells each solid of an import from the others, in the import's order: the uses that
/// place it, from the root down, then the file's id of the solid, `Assembly/Plate#37`; and
/// where the same solid is placed under the same names again, or comes apart in several,
/// which of them, `Screw#88:2`. A document keeps its imports byte for byte, so the ids stay
/// what they were, and a solid this kernel rejects, or one day reads, moves no other's key.
fn piece_keys(import: &step::Import) -> Vec<String> {
    let mut seen: HashMap<String, usize> = HashMap::new();
    import
        .bodies
        .iter()
        .map(|b| {
            let key = format!("{}#{}", b.instance.join("/"), b.step_id);
            let count = seen.entry(key.clone()).or_insert(0);
            *count += 1;
            if *count == 1 { key } else { format!("{key}:{count}") }
        })
        .collect()
}

/// The solids of STEP `text`, or with `piece` the one it names, read for the feature `name`,
/// their faces named as `names` says.
fn read_step(text: &[u8], name: &str, piece: Option<&str>, notes: &mut Vec<String>) -> Outcome<ReadStep> {
    let import = import_of(text)?;
    let (mut brep, color) = match piece {
        None => {
            notes.extend(import.rejected.iter().map(|r| format!("not read: {r}")));
            if import.brep.solid_ids().next().is_none() {
                return Err(match notes.first() {
                    Some(first) => format!("the STEP file has no solid this kernel reads ({first})"),
                    None => "the STEP file has no solid".into(),
                });
            }
            (import.brep.clone(), main_color(&import, import.brep.face_ids()))
        }
        Some(piece) => {
            let at = piece_keys(&import)
                .iter()
                .position(|k| k == piece)
                .ok_or_else(|| format!("the STEP file has no piece {piece}"))?;
            let solid = import.bodies[at].solid;
            let faces = import.brep.solid_faces(solid);
            (boolean::solids_of(&import.brep, &[solid]), main_color(&import, faces.into_iter()))
        }
    };
    brep.rename_faces(|n| Some(if n.feature == READ_AS { FaceName::new(name, n.face.clone()) } else { n.clone() }));
    let renamed = names::name_import(&mut brep, name);
    Ok(ReadStep { brep, renamed, color })
}

/// Each solid of STEP `text`, which a feature of its own can import alone, in the order the
/// file places them: JSON `[{"piece", "name", "instance", "color"}, …]`. `piece` is what tells
/// it from the others ([`piece_keys`]), `name` the name of the product whose shape holds it, or
/// null, `instance` the names of the uses that place it, from the root down, and `color` the
/// color that covers most of it ([`main_color`]), or null.
pub fn step_pieces(text: &[u8]) -> Outcome<serde_json::Value> {
    let import = import_of(text)?;
    let keys = piece_keys(&import);
    let pieces: Vec<serde_json::Value> = import
        .bodies
        .iter()
        .zip(keys)
        .map(|(b, key)| {
            let faces = import.brep.solid_faces(b.solid);
            json!({
                "piece": key,
                "name": b.name,
                "instance": b.instance,
                "color": main_color(&import, faces.into_iter()),
            })
        })
        .collect();
    Ok(json!(pieces))
}

/// The color that covers most of `faces` of an import, each face taking the color the file
/// gives it, or else its solid's. The app draws a feature in one color, so a face or a solid
/// of another color is drawn in this one. Faces the file leaves uncolored count too: where
/// they cover more than any one color does, there is none, as where one face of a gray part is
/// picked out in red. Colors that agree to 1/255 are one color.
fn main_color(import: &step::Import, faces: impl Iterator<Item = FaceId>) -> Option<[f64; 3]> {
    let b = &import.brep;
    let of_solid: HashMap<SolidId, [f64; 3]> =
        import.bodies.iter().filter_map(|x| Some((x.solid, x.colour?))).collect();
    let own: HashMap<FaceId, [f64; 3]> = import.face_colours.iter().copied().collect();
    if of_solid.is_empty() && own.is_empty() {
        return None;
    }
    let key = |c: [f64; 3]| c.map(|x| (x.clamp(0.0, 1.0) * 255.0).round() as u8);
    // Each color met, in the order first met, with the first value given for it.
    let mut found: Vec<(Option<[u8; 3]>, Option<[f64; 3]>)> = Vec::new();
    let mut placed: Vec<(FaceId, usize)> = Vec::new();
    for f in faces {
        let solid = b.face(f).shell.and_then(|s| b.shell(s).solid);
        let color = own.get(&f).or_else(|| solid.and_then(|s| of_solid.get(&s))).copied();
        let k = color.map(key);
        let place = found.iter().position(|x| x.0 == k).unwrap_or_else(|| {
            found.push((k, color));
            found.len() - 1
        });
        placed.push((f, place));
    }
    if found.len() <= 1 {
        return found.first().and_then(|x| x.1);
    }
    let mut area = vec![0.0; found.len()];
    for (f, place) in placed {
        area[place] += measure::face_area(b, f);
    }
    // The first met of those that cover the most, so that the same file always gives the same.
    let most = (0..found.len()).fold(0, |best, k| if area[k] > area[best] { k } else { best });
    found[most].1
}

/// What the faces of STEP `text`, imported as the feature `name`, were called when an
/// import's faces were counted (`name.face_3`) or kept the names their file gave
/// (`Pad.e1`), each with what it is called now: `[[old, new], …]` in the file's order. A
/// document saved then names its faces the old way, and is read by this.
pub fn step_face_names(text: &str, name: &str) -> Outcome<serde_json::Value> {
    Ok(json!(read_step(text.as_bytes(), name, None, &mut Vec::new())?.renamed))
}

/// What of a solid is quick to say, and is asked of every solid a history makes: the box round
/// it, how many solids and faces it has, and what its import had to say of it.
pub fn box_and_counts(solid: &DMSolid) -> serde_json::Value {
    let b = &solid.brep;
    let bounds = measure::bbox(b);
    json!({
        "min": bounds.min.to_array(),
        "max": bounds.max.to_array(),
        "solids": b.solid_ids().count(),
        "faces": b.face_count(),
        "notes": solid.notes,
        "color": solid.color,
    })
}

/// What of a solid takes integrating over every face of it, and is asked only of a solid that
/// something reads it of: its area and volume, its center, and its inertia about the center at
/// unit density. On a solid of hundreds of faces these take many times as long as the box.
pub fn mass(solid: &DMSolid) -> serde_json::Value {
    let b = &solid.brep;
    let (area, volume) = measure::area_and_volume(b);
    let props = measure::mass_properties(b);
    json!({
        "volume": volume,
        "area": area,
        "center": props.centre.to_array(),
        "inertia": props.inertia,
    })
}

/// Both together: everything measured of a solid.
pub fn info(solid: &DMSolid) -> serde_json::Value {
    let mut all = box_and_counts(solid);
    if let (Some(all), serde_json::Value::Object(mass)) = (all.as_object_mut(), mass(solid)) {
        all.extend(mass);
    }
    all
}

pub fn mesh(solid: &DMSolid, linear: f64) -> Outcome<DMMesh> {
    let b = &solid.brep;
    let drawn = if linear > 0.0 {
        kernel(display::display_within(b, linear, (linear / 6.0).max(1e-4)))?
    } else {
        kernel(display::display(b))?
    };

    let mut out = DMMesh {
        positions: Vec::new(),
        normals: Vec::new(),
        vertex_faces: Vec::new(),
        indices: Vec::new(),
        segment_positions: Vec::new(),
        segment_edges: Vec::new(),
        topology: CString::default(),
    };
    for (index, face) in drawn.faces.iter().enumerate() {
        let offset = (out.positions.len() / 3) as u32;
        out.positions.extend(face.positions.iter().flatten());
        out.normals.extend(face.normals.iter().flatten());
        out.vertex_faces.extend(std::iter::repeat_n(index as u32 + 1, face.positions.len()));
        out.indices.extend(face.triangles.iter().flatten().map(|i| i + offset));
    }
    let faces = face_records(b, &drawn.ids);
    let mut edges = Vec::new();
    for (index, line) in drawn.edges.iter().enumerate() {
        for pair in line.windows(2) {
            for p in pair {
                out.segment_positions.extend([p.x as f32, p.y as f32, p.z as f32]);
            }
            out.segment_edges.push(index as u32 + 1);
        }
        let joined: Vec<usize> = drawn.edge_faces[index].iter().map(|f| f + 1).collect();
        edges.push(json!({ "faces": joined, "id": drawn.edge_ids.get(index).map(|e| e.index()) }));
    }
    let vertices = vertex_records(b, &drawn.ids);
    out.topology = CString::new(json!({ "faces": faces, "edges": edges, "vertices": vertices }).to_string())
        .map_err(|_| "a face name holds a zero byte".to_string())?;
    Ok(out)
}

// MARK: The C ABI

fn give(text: String) -> *mut c_char {
    CString::new(text.replace('\0', " ")).map_or(ptr::null_mut(), CString::into_raw)
}

/// Runs `work`, turning an error or a panic inside the kernel into a message
/// in `*error` and a null result.
/// What a study unwinds with when whoever asked for it says to go no further: its `told`
/// gave back false. Caught where the study was asked for, as any failure is, and said as
/// [`STOPPED`].
struct Stopped;

/// What a study stopped partway says it failed with.
const STOPPED: &str = "stopped";

/// Tells `told`, if there is one, how far a study has got, and gives the study up if it says
/// to: by unwinding, which leaves nothing behind but what is dropped on the way out, and is
/// not a panic as far as the panic hook is concerned.
fn tell(told: Option<extern "C" fn(f64, *mut std::ffi::c_void) -> bool>, share: f64, context: *mut std::ffi::c_void) {
    if let Some(told) = told
        && !told(share, context)
    {
        std::panic::resume_unwind(Box::new(Stopped));
    }
}

fn guarded<T>(error: *mut *mut c_char, work: impl FnOnce() -> Outcome<T>) -> Option<T> {
    let outcome = catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|panic| {
        if panic.is::<Stopped>() {
            return Err(STOPPED.into());
        }
        let what = panic
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| panic.downcast_ref::<&str>().map(|s| s.to_string()))
            .unwrap_or_else(|| "unknown".into());
        Err(format!("the kernel failed: {what}"))
    });
    match outcome {
        Ok(value) => Some(value),
        Err(message) => {
            if !error.is_null() {
                // SAFETY: the caller passed somewhere to put a message.
                unsafe { *error = give(message) };
            }
            None
        }
    }
}

fn boxed<T>(value: Option<T>) -> *mut T {
    value.map_or(ptr::null_mut(), |v| Box::into_raw(Box::new(v)))
}

unsafe fn text<'a>(pointer: *const c_char, what: &str) -> Outcome<&'a str> {
    if pointer.is_null() {
        return Err(format!("{what} is missing"));
    }
    // SAFETY: the caller passes a C string that outlives the call.
    unsafe { CStr::from_ptr(pointer) }.to_str().map_err(|_| format!("{what} is not UTF-8"))
}

#[unsafe(no_mangle)]
pub extern "C" fn dm_kernel_version() -> *mut c_char {
    give(format!("springrep {} ({})", springrep::VERSION, springrep::SOURCE))
}

/// # Safety
/// `string` came from this library and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_string_free(string: *mut c_char) {
    if !string.is_null() {
        // SAFETY: as the caller promises.
        drop(unsafe { CString::from_raw(string) });
    }
}

/// What whoever asked for a build stops it by: the kernel's own word that the operations run
/// under it are to go no further. A boolean, a blend, a sweep and an edit of faces look for
/// it as they go and fail with "canceled" where they find it; anything else finishes what
/// it is at.
pub struct DMStop {
    ctx: Ctx,
}

thread_local! {
    /// What the operation this thread is running is stopped by: nothing, outside `dm_op`.
    static WATCHED: std::cell::RefCell<Ctx> = const { std::cell::RefCell::new(Ctx::NONE) };
}

/// The context the kernel's operations on this thread run under: the one `dm_op` was handed
/// a stop for, or else one nothing stops.
pub(crate) fn cx() -> Ctx {
    WATCHED.with(|watched| watched.borrow().clone())
}

/// Runs `work` with `ctx` as what this thread's operations are stopped by, and puts back
/// what was there when it is done, or unwinds.
fn watched<T>(ctx: Ctx, work: impl FnOnce() -> T) -> T {
    struct Restore(Option<Ctx>);
    impl Drop for Restore {
        fn drop(&mut self) {
            if let Some(before) = self.0.take() {
                WATCHED.with(|watched| *watched.borrow_mut() = before);
            }
        }
    }
    let _restore = Restore(Some(WATCHED.with(|watched| watched.replace(ctx))));
    work()
}

/// Something to stop a build by: handed to each `dm_op` of the build, and told to stop from
/// any thread. Freed with `dm_stop_free`, after the last operation handed it has returned.
#[unsafe(no_mangle)]
pub extern "C" fn dm_stop_new() -> *mut DMStop {
    Box::into_raw(Box::new(DMStop { ctx: Ctx::new() }))
}

/// Stops every operation handed `stop`, those running and those yet to start.
///
/// # Safety
/// `stop` came from `dm_stop_new` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_stop_now(stop: *const DMStop) {
    if !stop.is_null() {
        // SAFETY: as the caller promises.
        unsafe { &*stop }.ctx.cancel();
    }
}

/// # Safety
/// `stop` came from `dm_stop_new`, has not been freed, and no operation handed it is running.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_stop_free(stop: *mut DMStop) {
    if !stop.is_null() {
        // SAFETY: as the caller promises.
        drop(unsafe { Box::from_raw(stop) });
    }
}

/// # Safety
/// `json` is a C string, `inputs` points at `input_count` live solids, `stop` is null or
/// came from `dm_stop_new` and has not been freed, and `error` is null or somewhere to put
/// a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_op(
    json: *const c_char,
    inputs: *const *const DMSolid,
    input_count: usize,
    stop: *const DMStop,
    error: *mut *mut c_char,
) -> *mut DMSolid {
    // SAFETY: as the caller promises.
    let ctx = if stop.is_null() { Ctx::NONE } else { unsafe { &*stop }.ctx.clone() };
    boxed(guarded(error, || watched(ctx, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the operation") }?;
        let op: Op = serde_json::from_str(json).map_err(|e| format!("bad operation: {e}"))?;
        let inputs: Vec<&Brep> = if input_count == 0 {
            Vec::new()
        } else {
            // SAFETY: as the caller promises.
            unsafe { std::slice::from_raw_parts(inputs, input_count) }
                .iter()
                .map(|&s| unsafe { &(*s).brep })
                .collect()
        };
        run(&op, &inputs)
    })))
}

/// # Safety
/// `solid` came from `dm_op` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_free(solid: *mut DMSolid) {
    if !solid.is_null() {
        // SAFETY: as the caller promises.
        drop(unsafe { Box::from_raw(solid) });
    }
}

/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_info(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(box_and_counts(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_mass(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(mass(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// What one or two picks of `solids` are, and the least distance between two: see
/// [`measuring::measure`]. `json` is `{"picks": [{"solid", "faces", "edges", "vertices", "whole",
/// "rows", "t"}, …]}`.
///
/// # Safety
/// `solids` holds `count` live solids; `json` is a C string; `error` is null or somewhere to put
/// a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_measure(
    solids: *const *const DMSolid,
    count: usize,
    json: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the picks") }?;
        let query: measuring::Query = serde_json::from_str(json).map_err(|e| format!("bad picks: {e}"))?;
        let bodies: Vec<&Brep> = if count == 0 {
            Vec::new()
        } else {
            // SAFETY: as the caller promises.
            unsafe { std::slice::from_raw_parts(solids, count) }.iter().map(|&s| unsafe { &(*s).brep }).collect()
        };
        Ok(measuring::measure(&query, &bodies)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live; `face` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_face_plane(
    solid: *const DMSolid,
    face: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let face = unsafe { CStr::from_ptr(face) }.to_str().map_err(|e| e.to_string())?;
        Ok(face_plane(unsafe { &*solid }, face)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// The plane of the faces of `solid` that `json` numbers: `{"faces": [n, …],
/// "name": what to call them in a message}`.
///
/// # Safety
/// `solid` is live; `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_faces_plane(
    solid: *const DMSolid,
    json: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    #[derive(serde::Deserialize)]
    struct Ask {
        faces: Vec<usize>,
        name: String,
    }
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the faces") }?;
        let ask: Ask = serde_json::from_str(json).map_err(|e| e.to_string())?;
        Ok(faces_plane(unsafe { &*solid }, &ask.faces, &ask.name)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_topology(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(topology(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// The holes in `solid`, found from its faces: see [`holes::hole_stacks`].
///
/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_holes(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(holes::hole_stacks(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// What of `solid` another can be lined up with: see [`landmarks::landmarks`].
///
/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_landmarks(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(landmarks::landmarks(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// The bends of a bent sheet laid flat, for a drawing of its flat pattern:
/// see [`sheet::flat_bends`]. Takes `{"face": …, "k": …}` as an unfold does.
///
/// # Safety
/// `solid` is live, `json` is a C string; `error` is null or somewhere to
/// put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_flat_bends(
    solid: *const DMSolid,
    json: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    #[derive(Deserialize)]
    struct Asked {
        face: FaceSpec,
        k: f64,
    }
    guarded(error, || {
        // SAFETY: as the caller promises.
        let asked: Asked = serde_json::from_str(unsafe { text(json, "the request") }?).map_err(|e| e.to_string())?;
        // SAFETY: as the caller promises.
        Ok(sheet::flat_bends(&unsafe { &*solid }.brep, &asked.face, asked.k)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_flat_faces(solid: *const DMSolid, error: *mut *mut c_char) -> *mut c_char {
    // SAFETY: as the caller promises.
    guarded(error, || Ok(flat_faces(unsafe { &*solid }).to_string())).map_or(ptr::null_mut(), give)
}

/// Solves a sketch: geometry, constraints and drags in, moved geometry and the
/// solver's verdict out, both as JSON.
///
/// # Safety
/// `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_sketch_solve(json: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the sketch") }?;
        solve::solve_json(json)
    })
    .map_or(ptr::null_mut(), give)
}

/// A drag of mated things under way: see assembly.rs.
pub struct DMAssemblyDrag(assembly::Drag);

/// Begins a drag of the things `json` describes (`assembly::Problem`): where
/// each stands, what holds one to another, and which is taken hold of and
/// where. Null, with a message, where that is not something to drag.
///
/// # Safety
/// `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_assembly_drag_begin(json: *const c_char, error: *mut *mut c_char) -> *mut DMAssemblyDrag {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the things to drag") }?;
        assembly::Drag::begin(json)
    })
    .map_or(ptr::null_mut(), |drag| Box::into_raw(Box::new(DMAssemblyDrag(drag))))
}

/// What a move of a drag came to, as the app reads it: 1 where the thing in
/// hand is where it was asked to be, 0 where it is as near as it goes, and -1
/// where the solver came to no answer and the things are where they last
/// were. `short` is told how far short it is, and `poses` where every thing
/// now stands, seven numbers each, as many of them as it has room for.
fn told(drag: &assembly::Drag, frame: assembly::Frame, poses: *mut f64, count: usize, short: *mut f64) -> i32 {
    if !poses.is_null() {
        // SAFETY: the caller gives room for `count` things.
        drag.poses(unsafe { std::slice::from_raw_parts_mut(poses, count * assembly::POSE) });
    }
    if !short.is_null() {
        // SAFETY: the caller gives somewhere to put a number.
        unsafe { *short = frame.short };
    }
    match (frame.solved, frame.reached) {
        (false, _) => -1,
        (true, true) => 1,
        (true, false) => 0,
    }
}

/// The pointer has moved: its line of sight is through the first three of
/// `ray` along the last three. See `told` for what comes back; -1 also where
/// the kernel failed.
///
/// # Safety
/// `drag` came from `dm_assembly_drag_begin` and has not been freed; `ray` is
/// six numbers; `poses` is null or room for `count` things, seven numbers
/// each; `short` is null or somewhere to put a number.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_assembly_drag_pull(
    drag: *mut DMAssemblyDrag, ray: *const f64, poses: *mut f64, count: usize, short: *mut f64,
) -> i32 {
    if drag.is_null() || ray.is_null() {
        return -1;
    }
    guarded(ptr::null_mut(), || {
        // SAFETY: as the caller promises.
        let (drag, ray) = unsafe { (&mut (*drag).0, std::slice::from_raw_parts(ray, 6)) };
        let frame = drag.pull([ray[0], ray[1], ray[2]], [ray[3], ray[4], ray[5]]);
        Ok(told(drag, frame, poses, count, short))
    })
    .unwrap_or(-1)
}

/// The thing in hand is to stand at `pose`, seven numbers: it is brought
/// there, or as near as it goes. What comes back is as for
/// `dm_assembly_drag_pull`.
///
/// # Safety
/// As `dm_assembly_drag_pull`, with `pose` seven numbers.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_assembly_drag_bring(
    drag: *mut DMAssemblyDrag, pose: *const f64, poses: *mut f64, count: usize, short: *mut f64,
) -> i32 {
    if drag.is_null() || pose.is_null() {
        return -1;
    }
    guarded(ptr::null_mut(), || {
        // SAFETY: as the caller promises.
        let (drag, pose) = unsafe { (&mut (*drag).0, std::slice::from_raw_parts(pose, assembly::POSE)) };
        let mut to = [0.0; assembly::POSE];
        to.copy_from_slice(pose);
        let frame = drag.bring(to);
        Ok(told(drag, frame, poses, count, short))
    })
    .unwrap_or(-1)
}

/// # Safety
/// `drag` came from `dm_assembly_drag_begin` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_assembly_drag_free(drag: *mut DMAssemblyDrag) {
    if !drag.is_null() {
        // SAFETY: as the caller promises.
        drop(unsafe { Box::from_raw(drag) });
    }
}

/// Where one thing has to stand to meet what is asked of it (placement.rs).
/// `conditions` is `count` of them, `placement::CONDITION` numbers each;
/// `pose` is where it starts, seven numbers; `anchor` the point of it that
/// stays unless a condition moves it; `pull` null, or a point of it and the
/// line of sight that is to come to, nine numbers. Tells `answer` its
/// `placement::ANSWER` numbers and `states` `placement::STATE` for each
/// condition. 1 where that was done, 0 where a number is not one or the
/// kernel failed, and nothing has been told.
///
/// # Safety
/// Each pointer is to as many numbers as said; `conditions` and `states` may
/// be null where `count` is none.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_placement_solve(
    conditions: *const f64, count: usize, pose: *const f64, anchor: *const f64, pull: *const f64, size: f64,
    answer: *mut f64, states: *mut f64,
) -> i32 {
    if pose.is_null() || anchor.is_null() || answer.is_null() || (count > 0 && (conditions.is_null() || states.is_null())) {
        return 0;
    }
    guarded(ptr::null_mut(), || {
        let read = |from: *const f64, count: usize| {
            // SAFETY: as the caller promises, and none are read of nothing.
            if count == 0 { &[] } else { unsafe { std::slice::from_raw_parts(from, count) } }
        };
        let (pose, anchor) = (read(pose, assembly::POSE), read(anchor, 3));
        let pull = read(pull, if pull.is_null() { 0 } else { 9 });
        let asked: Option<Vec<_>> =
            read(conditions, count * placement::CONDITION).chunks(placement::CONDITION).map(placement::Condition::read).collect();
        let Some(asked) = asked else { return Err("a condition is not one".into()) };
        if pose.iter().chain(anchor).chain(pull).any(|x| !x.is_finite()) {
            return Err("a thing stands nowhere".into());
        }
        let v = |of: &[f64]| glam::DVec3::from_slice(of);
        let pull = (!pull.is_empty()).then(|| placement::Pull { own: v(pull), origin: v(&pull[3..]), direction: v(&pull[6..]) });
        let turn = glam::DQuat::from_slice(&pose[3..]);
        let solution = placement::solve(&asked, v(pose), turn, v(anchor), pull, size);
        // SAFETY: as the caller promises.
        let answer = unsafe { std::slice::from_raw_parts_mut(answer, placement::ANSWER) };
        let states = if count == 0 {
            &mut []
        } else {
            // SAFETY: as the caller promises.
            unsafe { std::slice::from_raw_parts_mut(states, count * placement::STATE) }
        };
        solution.write(answer, states);
        Ok(1)
    })
    .unwrap_or(0)
}

/// Works out what was typed into a number field, with Calcium: arithmetic,
/// functions, constants and units. A bare number is taken to be in the
/// field's own `unit`; anything else has to come to that unit ("2 in" in a
/// field of millimeters is 50.8). An empty `unit` is a field of plain numbers.
pub(crate) fn calculate(expression: &str, unit: &str) -> Outcome<f64> {
    let line = expression.replace(['\n', '\r'], " ").replace("=>", " ");
    let line = line.trim();
    if line.is_empty() {
        return Err("there is nothing to work out".into());
    }
    let ask = |body: &str| -> Outcome<String> {
        // Enough places that what comes back is the number, not a rounding
        // of it for reading: as many as a double has.
        let source = format!("    @precision = 17\n    @group = false\n    {body} =>\n");
        match calcium_core::doc::evaluate(&source).answers.last() {
            Some(answer) if !answer.is_error => Ok(answer.text.trim().replace('\u{2212}', "-")),
            Some(answer) => Err(values::explained(answer.text.trim().to_string(), body)),
            None => Err(values::explained("that is not something to work out".into(), body)),
        }
    };
    let plain = ask(line)?;
    if let Ok(value) = plain.parse::<f64>() {
        return Ok(value);
    }
    if unit.is_empty() {
        return Err(format!("{plain} is not a number"));
    }
    // Converted to the unit, which Calcium refuses where it is not of the
    // same kind, and the unit then divided out: so what comes back is a
    // plain number however Calcium writes the unit, `W/(m^2*K)` as
    // `W/K/m^2`, and a temperature is one on the unit's own scale.
    let converted = ask(&format!("(({line}) in {unit}) / ({unit})"))?;
    converted.parse::<f64>().map_err(|_| format!("{plain} is not a number of {unit}"))
}

/// `calculate`, for a number field: the value as text, or null and a
/// message in `*error` saying why there is none.
///
/// # Safety
/// `expression` and `unit` are C strings; `error` is null or somewhere to
/// put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_calculate(
    expression: *const c_char,
    unit: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let expression = unsafe { text(expression, "the expression") }?;
        // SAFETY: as the caller promises.
        let unit = unsafe { text(unit, "the unit") }?;
        calculate(expression, unit).map(|value| format!("{value:?}"))
    })
    .map_or(ptr::null_mut(), give)
}

/// Reads named values and works out the fields that mention them. Takes
/// `{"scopes": [{"text": "peg diameter = 5 mm\n…", "parent": 0}, …],
/// "formulas": [{"scope": 0, "text": "peg diameter / 2", "unit": "mm"}, …]}`:
/// each scope is Calcium text, inside the scope `parent` names (one earlier
/// in the list) or inside none. Gives, for each scope, the values it
/// defines (`name`, `line`, `value`, `uses`, `shadows`, `plain`, `error`),
/// the answers to its `=>` lines and what is wrong with any line; and for
/// each formula the number it comes to in its unit, or why it comes to none,
/// and with the number how far over and under it may be (`tolerance`), where
/// the values it is worked out from say what they may be out by.
///
/// # Safety
/// `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_values(json: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the values") }?;
        values::values_json(json)
    })
    .map_or(ptr::null_mut(), give)
}

/// Points along the spline through a sketch's points, for drawing it: takes
/// `{"p": [[x, y], …], "closed": bool, "per": n}` and gives `[[x, y], …]`.
///
/// # Safety
/// `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_spline_points(json: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    #[derive(serde::Deserialize)]
    struct Ask {
        p: Vec<[f64; 2]>,
        #[serde(default)]
        closed: bool,
        per: usize,
    }
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "the spline") }?;
        let ask: Ask = serde_json::from_str(json).map_err(|e| e.to_string())?;
        let points = sketch::spline_polyline(&ask.p, ask.closed, ask.per)?;
        serde_json::to_string(&points).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// Reads the equation a sketch curve is to follow, `y = a*x^2 + c`, and
/// gives `{"form": "graph" | "sideways" | "implicit", "params": ["a", "c"]}`:
/// how it holds the curve and its parameters, in the order written. Null,
/// with why in `*error`, when it is not an equation a curve can follow.
///
/// # Safety
/// `text` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_equation_check(text: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let text = unsafe { crate::text(text, "the equation") }?;
        let checked = equation::check(text)?;
        serde_json::to_string(&checked).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// Follows rays of light through `solids`: takes `{"bodies": [{"kind": "glass", "n": 1.5} |
/// {"kind": "mirror"} | {"kind": "stop"}, …], "rays": [[ox, oy, oz, dx, dy, dz], …],
/// "outside": n, "aspheres": [{"o", "z", "along", "curvature", "conic", "terms"}, …],
/// "detector": {"o", "n", "x", "half"}, "bounces": n}` and gives, for each ray,
/// its path, how it ended, how much of it was left and where it crossed the detector.
///
/// # Safety
/// `solids` points at `count` live solids, `json` is a C string, and `error` is null or
/// somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_optics_trace(
    solids: *const *const DMSolid, count: usize, json: *const c_char, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "what to trace") }?;
        let ask: optics::Ask = serde_json::from_str(json).map_err(|e| format!("bad trace: {e}"))?;
        let solids: Vec<&Brep> = if count == 0 {
            Vec::new()
        } else {
            // SAFETY: as the caller promises.
            unsafe { std::slice::from_raw_parts(solids, count) }.iter().map(|&s| unsafe { &(*s).brep }).collect()
        };
        serde_json::to_string(&optics::trace(&solids, &ask)?).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// The solids a study is of, and their ids, by which what it makes of them is kept for the next.
///
/// # Safety
/// `solids` points at `count` live solids, or `count` is 0.
unsafe fn studied<'a>(solids: *const *const DMSolid, count: usize) -> (Vec<&'a Brep>, Vec<u64>) {
    if count == 0 {
        return (Vec::new(), Vec::new());
    }
    // SAFETY: as the caller promises.
    let solids: Vec<&DMSolid> = unsafe { std::slice::from_raw_parts(solids, count) }.iter().map(|&s| unsafe { &*s }).collect();
    (solids.iter().map(|s| &s.brep).collect(), solids.iter().map(|s| s.id).collect())
}

/// The temperatures heat settles to by conduction through `solids` and the medium between
/// them. Takes `{"origin": [x, y, z], "cells": [nx, ny, nz], "spacing": mm, "conductivity":
/// [W/(m·K), …], "power": [W, …], "fixed": [°C | null, …], "contact": m²·K/W, "edge":
/// "convection" | "fixed" | "insulated", "h": W/(m²·K), "ambient": °C}`: a grid of cubes about
/// the solids, and what each solid is, each list by a solid's place among them counted from 1,
/// with the medium's first. Gives, as JSON, what became of each (`cells`, `unsettled`, `min`,
/// `mean`, `max`, `out`, `followed`, `thin`), the `flows` between them, `powerIn`, `powerOut`,
/// `imbalance`, `iterations`, `residual` and `converged`. Writes which solid each cell is
/// counted as into `bodies` and each cell's temperature into `temperatures`, where those are
/// not null: NaN for a cell nothing settles.
///
/// # Safety
/// `solids` points at `count` live solids, `json` is a C string, `bodies` and `temperatures`
/// are each null or room for one number for each cell, and `error` is null or somewhere to put
/// a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_thermal_study(
    solids: *const *const DMSolid, count: usize, json: *const c_char, bodies: *mut u16, temperatures: *mut f32,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "what to study") }?;
        let ask: thermal::Ask = serde_json::from_str(json).map_err(|e| format!("bad study: {e}"))?;
        let len = ask.len().ok_or("the grid is too large")?;
        // SAFETY: as the caller promises.
        let (solids, ids) = unsafe { studied(solids, count) };
        // SAFETY: as the caller promises.
        let bodies = (!bodies.is_null()).then(|| unsafe { std::slice::from_raw_parts_mut(bodies, len) });
        let temperatures =
            (!temperatures.is_null()).then(|| unsafe { std::slice::from_raw_parts_mut(temperatures, len) });
        serde_json::to_string(&thermal::study_of(&solids, &ids, &ask, bodies, temperatures)?).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// How far `solids` bend and how hard they are stressed under what `json` says: the `Ask` in
/// structural.rs. Gives back its `Report` as JSON; writes which solid each cell's element is
/// counted as into `bodies` (one per cell) and, for each node of the grid, its displacement and
/// stress into `nodes` (`structural::PER_NODE` floats each), unless they are null.
///
/// # Safety
/// `solids` points at `count` live solids; `json` is a C string; `bodies` and `nodes` are null or
/// have room for every cell and every node's numbers; `told` is null or may be called with
/// `context` on this thread until this returns, with how far the study has got from zero to
/// one, and gives back whether to go on: false stops the study where it is, and it fails with
/// the message "stopped"; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_structural_study(
    solids: *const *const DMSolid, count: usize, json: *const c_char, bodies: *mut u16, nodes: *mut f32,
    told: Option<extern "C" fn(f64, *mut std::ffi::c_void) -> bool>, context: *mut std::ffi::c_void,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "what to study") }?;
        let ask: structural::Ask = serde_json::from_str(json).map_err(|e| format!("bad study: {e}"))?;
        let len = ask.len().ok_or("the grid is too large")?;
        let node_count = ask.nodes().ok_or("the grid is too large")?;
        // SAFETY: as the caller promises.
        let (solids, ids) = unsafe { studied(solids, count) };
        // SAFETY: as the caller promises.
        let bodies = (!bodies.is_null()).then(|| unsafe { std::slice::from_raw_parts_mut(bodies, len) });
        let nodes = (!nodes.is_null())
            .then(|| unsafe { std::slice::from_raw_parts_mut(nodes, node_count * structural::PER_NODE) });
        let report = structural::study_told(&solids, &ids, &ask, bodies, nodes, &|share| tell(told, share, context))?;
        serde_json::to_string(&report).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// How `solids` ring, take a shock, are shaken or are dropped: the `DynamicAsk` in
/// structural/dynamics.rs. Gives back its `DynamicReport` as JSON; writes which solid each cell's
/// element is counted as into `bodies` (one per cell) unless it is null, and gives the numbers for
/// each node that is an element's in `*values`, `*length` of them, to be released with
/// `dm_values_free`.
///
/// # Safety
/// As `dm_structural_study`; `values` and `length` are somewhere to put the numbers and how many.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_dynamic_study(
    solids: *const *const DMSolid, count: usize, json: *const c_char, bodies: *mut u16, values: *mut *mut f32,
    length: *mut usize, told: Option<extern "C" fn(f64, *mut std::ffi::c_void) -> bool>, context: *mut std::ffi::c_void,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        if values.is_null() || length.is_null() {
            return Err("there is nowhere to put the numbers".into());
        }
        // SAFETY: as the caller promises.
        let json = unsafe { text(json, "what to study") }?;
        let ask: structural::dynamics::DynamicAsk = serde_json::from_str(json).map_err(|e| format!("bad study: {e}"))?;
        let len = ask.base.len().ok_or("the grid is too large")?;
        // SAFETY: as the caller promises.
        let (solids, ids) = unsafe { studied(solids, count) };
        // SAFETY: as the caller promises.
        let bodies = (!bodies.is_null()).then(|| unsafe { std::slice::from_raw_parts_mut(bodies, len) });
        let (report, numbers) = structural::dynamics::study_told(&solids, &ids, &ask, bodies, &|share| tell(told, share, context))?;
        let text = serde_json::to_string(&report).map_err(|e| e.to_string())?;
        let numbers = numbers.into_boxed_slice();
        // SAFETY: as the caller promises.
        unsafe {
            *length = numbers.len();
            *values = Box::into_raw(numbers) as *mut f32;
        }
        Ok(text)
    })
    .map_or(ptr::null_mut(), give)
}

/// Releases the numbers `dm_dynamic_study` gave.
///
/// # Safety
/// `values` and `length` are what `dm_dynamic_study` gave, or null, and are released once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_values_free(values: *mut f32, length: usize) {
    if !values.is_null() {
        // SAFETY: as the caller promises: a boxed slice of this length.
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(values, length)) });
    }
}

/// An OpenCascade BREP file's solids as STEP text, which `dm_op`'s `step` reads; `placed`
/// says whether the shape goes where the file places it as a whole.
///
/// # Safety
/// `brep` and `name` are C strings; `error` is null or somewhere to put a
/// message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_brep_to_step(
    brep: *const c_char, name: *const c_char, placed: bool, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let (brep, name) = unsafe { (text(brep, "the shape")?, text(name, "the name")?) };
        brep::to_step(brep, name, placed)
    })
    .map_or(ptr::null_mut(), give)
}

/// Which edges of `solid` lie where the edges of the OpenCascade shape `brep` that `json`
/// numbers do (`[17, 20]`, as FreeCAD counts them from 1), as JSON `[[place, …], …]`: see
/// `stored_edges_on`.
///
/// # Safety
/// `solid` is a live solid; `brep` and `json` are C strings; `error` is null or somewhere to
/// put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_stored_edges(
    solid: *const DMSolid, brep: *const c_char, json: *const c_char, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let (solid, brep, json) =
            unsafe { (solid.as_ref().ok_or("the solid is missing")?, text(brep, "the shape")?, text(json, "the numbers")?) };
        let numbers: Vec<usize> = serde_json::from_str(json).map_err(|e| format!("the numbers are not a list: {e}"))?;
        Ok(stored_edges_on(solid, brep, &numbers)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// What the edges `json` numbers (`[3, 7]`, by their place in [`topology`]'s list, from 1) of
/// `solid` are, as JSON: see [`edge_curves`].
///
/// # Safety
/// `solid` is live; `json` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_edge_curves(
    solid: *const DMSolid, json: *const c_char, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let (solid, json) = unsafe { (solid.as_ref().ok_or("the solid is missing")?, text(json, "the numbers")?) };
        let numbers: Vec<usize> = serde_json::from_str(json).map_err(|e| format!("the numbers are not a list: {e}"))?;
        Ok(edge_curves(solid, &numbers).to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// The faces each edge of the OpenCascade shape `brep` bounds, as JSON `[[face, …], …]`: for
/// FreeCAD's `Edge4`, at index 3, the numbers of its faces, lowest first. See [`brep::edge_faces`].
///
/// # Safety
/// `brep` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_brep_edge_faces(brep: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let brep = unsafe { text(brep, "the shape")? };
        Ok(json!(brep::edge_faces(brep)?).to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// Where the part of an OpenCascade BREP file that FreeCAD calls `element` (`Edge4`, `Face81`)
/// is, as JSON `[[x, y, z], …]`: an edge's two ends from the one it starts at, or a face's
/// corners. `placed` is as for `dm_brep_to_step`.
///
/// # Safety
/// `brep` and `element` are C strings; `error` is null or somewhere to put a
/// message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_brep_element(
    brep: *const c_char, element: *const c_char, placed: bool, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let (brep, element) = unsafe { (text(brep, "the shape")?, text(element, "the part")?) };
        serde_json::to_string(&brep::element(brep, element, placed)?).map_err(|e| e.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// The names STEP `text`'s faces had before an import's faces were named for what they
/// are, each with its name now, as JSON `[[old, new], …]`: see `step_face_names`.
///
/// # Safety
/// `step` and `name` are C strings; `error` is null or somewhere to put a
/// message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_step_face_names(
    step: *const c_char, name: *const c_char, error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let (step, name) = unsafe { (text(step, "the STEP text")?, text(name, "the name")?) };
        Ok(step_face_names(step, name)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `step` and `name` are C strings, `piece` is one or null, and `error` is null or somewhere
/// to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_step_read(
    step: *const c_char, name: *const c_char, piece: *const c_char, error: *mut *mut c_char,
) -> *mut DMSolid {
    boxed(guarded(error, || {
        if step.is_null() {
            return Err("the STEP text is missing".into());
        }
        // SAFETY: as the caller promises. The text is taken as bytes, as a STEP file is: the
        // kernel reads it as such, and a piece's file is not looked through again here.
        let bytes = unsafe { CStr::from_ptr(step) }.to_bytes();
        let name = unsafe { text(name, "the name") }?;
        let piece = if piece.is_null() { None } else { Some(unsafe { text(piece, "the piece") }?) };
        let mut notes = Vec::new();
        let read = read_step(bytes, name, piece, &mut notes)?;
        Ok(DMSolid::new(read.brep, notes, read.color))
    }))
}

/// The solid with flat faces a file of triangles makes: see [`polyhedron::faceted`]. `points`
/// is `point_count` corners, x, y and z each; `corners` the loops' corners one after another,
/// `loop_sizes` how many corners each loop has, and `face_loops` how many loops each face has,
/// its outline first.
///
/// # Safety
/// Each array is as long as its count says, `name` is a C string, `stop` is null or came
/// from `dm_stop_new` and has not been freed, and `error` is null or somewhere to put a
/// message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_mesh_solid(
    points: *const f64, point_count: usize, corners: *const u32, corner_count: usize,
    loop_sizes: *const u32, loop_count: usize, face_loops: *const u32, face_count: usize,
    name: *const c_char, stop: *const DMStop, error: *mut *mut c_char,
) -> *mut DMSolid {
    // SAFETY: as the caller promises.
    let ctx = if stop.is_null() { Ctx::NONE } else { unsafe { &*stop }.ctx.clone() };
    boxed(guarded(error, || watched(ctx, || {
        if points.is_null() || corners.is_null() || loop_sizes.is_null() || face_loops.is_null() {
            return Err("the mesh is missing".into());
        }
        // SAFETY: as the caller promises.
        let (points, corners, loop_sizes, face_loops) = unsafe {
            (
                std::slice::from_raw_parts(points, point_count * 3),
                std::slice::from_raw_parts(corners, corner_count),
                std::slice::from_raw_parts(loop_sizes, loop_count),
                std::slice::from_raw_parts(face_loops, face_count),
            )
        };
        let name = unsafe { text(name, "the name") }?;
        let points: Vec<[f64; 3]> = points.chunks_exact(3).map(|p| [p[0], p[1], p[2]]).collect();
        let mut loops = Vec::with_capacity(loop_sizes.len());
        let mut next = 0usize;
        for &size in loop_sizes {
            let end = next + size as usize;
            let Some(taken) = corners.get(next..end) else {
                return Err("the mesh's loops name more corners than it gives".into());
            };
            loops.push(taken.iter().map(|&c| c as usize).collect::<Vec<_>>());
            next = end;
        }
        let mut faces = Vec::with_capacity(face_loops.len());
        let mut loops = loops.into_iter();
        for &count in face_loops {
            let face: Vec<Vec<usize>> = loops.by_ref().take(count as usize).collect();
            if face.len() != count as usize {
                return Err("the mesh's faces name more loops than it gives".into());
            }
            faces.push(face);
        }
        Ok(DMSolid::new(polyhedron::faceted(&points, &faces, name)?, Vec::new(), None))
    })))
}

/// Lets go of the STEP files lately read: a piece asked for later reads its file again.
#[unsafe(no_mangle)]
pub extern "C" fn dm_step_forget() {
    READS.lock().unwrap_or_else(|e| e.into_inner()).clear();
}

/// # Safety
/// `step` is a C string; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_step_pieces(step: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    guarded(error, || {
        if step.is_null() {
            return Err("the STEP text is missing".into());
        }
        // SAFETY: as the caller promises.
        let bytes = unsafe { CStr::from_ptr(step) }.to_bytes();
        Ok(step_pieces(bytes)?.to_string())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live, `name` a C string; `error` is null or somewhere to put a
/// message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_step(
    solid: *const DMSolid,
    name: *const c_char,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        // SAFETY: as the caller promises.
        let name = unsafe { text(name, "the name") }?;
        kernel(step::write(unsafe { &(*solid).brep }, name))
    })
    .map_or(ptr::null_mut(), give)
}

/// Twelve numbers as a rigid motion: the three rows of its rotation, each with its shift.
///
/// # Safety
/// `numbers` points at twelve of them.
unsafe fn motion(numbers: *const f64) -> Outcome<Transform> {
    // SAFETY: as the caller promises.
    let m = unsafe { std::slice::from_raw_parts(numbers, 12) };
    let rows = std::array::from_fn(|i| [m[4 * i], m[4 * i + 1], m[4 * i + 2]]);
    kernel(Transform::rigid(rows, Vec3::new(m[3], m[7], m[11])))
}

/// # Safety
/// `solids` points at `count` live solids and `placements` at twelve numbers for each;
/// `location` is null or points at twelve; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solids_brep(
    solids: *const *const DMSolid,
    placements: *const f64,
    count: usize,
    location: *const f64,
    error: *mut *mut c_char,
) -> *mut c_char {
    guarded(error, || {
        let mut pieces = Vec::with_capacity(count);
        for i in 0..count {
            // SAFETY: as the caller promises.
            let (solid, placement) = unsafe { (&**solids.add(i), motion(placements.add(12 * i))?) };
            pieces.push((&solid.brep, placement));
        }
        // SAFETY: as the caller promises.
        let location = if location.is_null() { None } else { Some(unsafe { motion(location) }?) };
        occ::write(&pieces, location.as_ref())
    })
    .map_or(ptr::null_mut(), give)
}

/// # Safety
/// `solid` is live; `error` is null or somewhere to put a message.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_solid_mesh(
    solid: *const DMSolid,
    linear: f64,
    error: *mut *mut c_char,
) -> *mut DMMesh {
    // SAFETY: as the caller promises.
    boxed(guarded(error, || mesh(unsafe { &*solid }, linear)))
}

/// # Safety
/// `mesh` came from `dm_solid_mesh` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn dm_mesh_free(mesh: *mut DMMesh) {
    if !mesh.is_null() {
        // SAFETY: as the caller promises.
        drop(unsafe { Box::from_raw(mesh) });
    }
}

macro_rules! mesh_reader {
    ($name:ident, $result:ty, |$mesh:ident| $body:expr) => {
        /// # Safety
        /// `mesh` is live; what is returned lives as long as it does.
        #[unsafe(no_mangle)]
        pub unsafe extern "C" fn $name(mesh: *const DMMesh) -> $result {
            // SAFETY: as the caller promises.
            let $mesh = unsafe { &*mesh };
            $body
        }
    };
}

mesh_reader!(dm_mesh_vertex_count, usize, |m| m.positions.len() / 3);
mesh_reader!(dm_mesh_positions, *const f32, |m| m.positions.as_ptr());
mesh_reader!(dm_mesh_normals, *const f32, |m| m.normals.as_ptr());
mesh_reader!(dm_mesh_vertex_faces, *const u32, |m| m.vertex_faces.as_ptr());
mesh_reader!(dm_mesh_index_count, usize, |m| m.indices.len());
mesh_reader!(dm_mesh_indices, *const u32, |m| m.indices.as_ptr());
mesh_reader!(dm_mesh_segment_count, usize, |m| m.segment_edges.len());
mesh_reader!(dm_mesh_segment_positions, *const f32, |m| m.segment_positions.as_ptr());
mesh_reader!(dm_mesh_segment_edges, *const u32, |m| m.segment_edges.as_ptr());
mesh_reader!(dm_mesh_topology, *const c_char, |m| m.topology.as_ptr());

#[cfg(test)]
mod tests;

/// What a feature named `name` is called: the name without the mark and
/// the number that tell it from another feature called the same,
/// `Extrude` for `Extrude~2` (NameScopes.swift).
fn short_name(name: &str) -> &str {
    let Some(mark) = name.rfind('~') else { return name };
    let digits = &name[mark + 1..];
    if mark == 0 || digits.is_empty() || digits.starts_with('0') || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return name;
    }
    match digits.parse::<u64>() {
        Ok(number) if number >= 2 => &name[..mark],
        _ => name,
    }
}

#[cfg(test)]
mod short_name_tests {
    use super::short_name;

    #[test]
    fn strips_only_a_mark_and_a_number() {
        assert_eq!(short_name("Extrude~2"), "Extrude");
        assert_eq!(short_name("Extrude 2~13"), "Extrude 2");
        assert_eq!(short_name("Extrude"), "Extrude");
        assert_eq!(short_name("Extrude~1"), "Extrude~1");
        assert_eq!(short_name("Extrude~02"), "Extrude~02");
        assert_eq!(short_name("Extrude~x"), "Extrude~x");
        assert_eq!(short_name("~2"), "~2");
    }
}
