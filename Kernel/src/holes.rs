// SPDX-License-Identifier: Apache-2.0

//! The holes in a solid, found from its faces alone: each run of round faces
//! about one axis with the material outside them, read from the mouth down
//! as a drawing calls a hole out. See [`hole_stacks`].
//!
//! Whatever made the hole — a Hole feature, a pocket of a circle, a revolved
//! cut, a cylinder taken away, an import — its walls are cylinders and cones
//! about one line, and its floors flat faces square to it. The faces are put
//! together by their axis, not by which meets which, so a hole broken by a
//! cross hole or cut into pieces at a seam is still one hole.

use serde_json::json;
use springrep::{
    geom::Surface,
    math::Vec3,
    topo::{Brep, FaceId},
};

use crate::DMSolid;

/// A wall of a hole: part of a cylinder or a cone about an axis, with the
/// material outside it.
struct Wall {
    /// The face, and its place in [`crate::topology`]'s list, from 1.
    place: usize,
    names: Vec<String>,
    /// Points round its edges, to measure it by.
    points: Vec<Vec3>,
    origin: Vec3,
    /// The axis, turned to point the one way of the two (`canonical`).
    dir: Vec3,
    /// Its surface: a cylinder's radius, or a cone's radius at `origin`
    /// and how fast it widens along `cone_z`.
    radius: f64,
    cone: Option<(Vec3, f64)>,
}

impl Wall {
    /// Its radius at the place along the axis that `p` is level with.
    fn radius_at(&self, p: Vec3) -> f64 {
        match self.cone {
            None => self.radius,
            Some((z, slope)) => self.radius + (p - self.origin).dot(z) * slope,
        }
    }
}

/// A flat face square to some axis.
struct Flat {
    place: usize,
    names: Vec<String>,
    points: Vec<Vec3>,
    /// How many loops it has.
    loops: usize,
    origin: Vec3,
    normal: Vec3,
}

/// The way of the two along a line that every axis of it is turned to.
fn canonical(dir: Vec3) -> Vec3 {
    let a = dir.to_array();
    let first = a.iter().copied().find(|c| c.abs() > 1e-9).unwrap_or(1.0);
    if first < 0.0 { -dir } else { dir }
}

/// Points along each edge of a face, `count + 1` to an edge, ends and all.
fn edge_points(body: &Brep, id: FaceId, count: usize) -> Vec<Vec3> {
    let mut out = Vec::new();
    for &lp in &body.face(id).loops {
        for &c in &body.lp(lp).coedges {
            let edge = body.edge(body.coedge(c).edge);
            let Some(curve) = &edge.curve else { continue };
            let (t0, t1) = edge.range;
            // Its ends too, which reach a cone's apex along a seam.
            for i in 0..=count {
                out.push(curve.eval(t0 + (t1 - t0) * i as f64 / count as f64));
            }
        }
    }
    out
}

/// The face's own normal, out of the material, at a point near it.
fn normal_at(surface: &Surface, reversed: bool, p: Vec3) -> Vec3 {
    let uv = surface.project(p);
    let n = surface.normal(uv.x, uv.y);
    if reversed { -n } else { n }
}

/// One level of a hole: the walls at one stretch along the axis, a cylinder
/// or a cone, perhaps in pieces.
struct Level {
    /// From and to along the axis, `t0 < t1`, and the radius at each.
    t0: f64,
    t1: f64,
    r0: f64,
    r1: f64,
    walls: Vec<usize>,
    /// The angles round the axis its edges reach, to tell a whole turn.
    angles: Vec<f64>,
}

/// The holes in `solid`, as JSON: `[{"origin": [x, y, z], "dir": [x, y, z],
/// "section": [[r, depth], ...], "end": "through" | "flat" | "point",
/// "flatMouth": bool, "whole": bool, "faces": [n, ...], "names": [...]}]`.
///
/// `origin` is where the axis meets the mouth and `dir` points from it into
/// the part. `section` is the hole's half-section as `Feature.Hole.section`
/// has one: from the axis at the mouth round its outline and back to the
/// axis, each corner its distance from the axis and its depth below the
/// mouth. A hole open at both ends has its mouth at the wider end. `whole`
/// is false where some level of it is not a whole turn round (a hole broken
/// out through the side of the part).
pub fn hole_stacks(solid: &DMSolid) -> serde_json::Value {
    let body = &solid.brep;
    let ids: Vec<FaceId> = body.face_ids().filter(|&id| body.face(id).shell.is_some()).collect();
    // A size for what counts as the same place.
    let mut low = [f64::INFINITY; 3];
    let mut high = [f64::NEG_INFINITY; 3];
    let mut walls = Vec::new();
    let mut flats = Vec::new();
    for (index, &id) in ids.iter().enumerate() {
        let face = body.face(id);
        let names: Vec<String> = face.names.iter().map(|n| n.to_string()).collect();
        let points = edge_points(body, id, 24);
        for p in &points {
            let a = p.to_array();
            for k in 0..3 {
                low[k] = low[k].min(a[k]);
                high[k] = high[k].max(a[k]);
            }
        }
        let (origin, dir, radius, cone) = match &face.surface {
            Surface::Cylinder(c) => (c.frame.origin, c.frame.z, c.radius, None),
            Surface::Cone(c) => {
                // Along a generator `v` it is `radius + v·sin a` out and `v·cos a` along.
                let Some(z) = c.frame.z.unit() else { continue };
                (c.frame.origin, c.frame.z, c.radius, Some((z, c.half_angle.tan())))
            }
            Surface::Plane(plane) => {
                let normal = if face.reversed { -plane.frame.z } else { plane.frame.z };
                flats.push(Flat { place: index + 1, names, points, loops: face.loops.len(), origin: plane.frame.origin, normal });
                continue;
            }
            _ => continue,
        };
        let Some(dir) = dir.unit() else { continue };
        // The material is outside it where its normal points in to the axis.
        let mut inward = 0;
        let mut outward = 0;
        for p in points.iter().step_by(5) {
            let off = *p - origin;
            let radial = off - dir * off.dot(dir);
            if radial.norm() < 1e-9 {
                continue;
            }
            if normal_at(&face.surface, face.reversed, *p).dot(radial) < 0.0 { inward += 1 } else { outward += 1 }
        }
        if inward == 0 || inward < outward {
            continue;
        }
        walls.push(Wall { place: index + 1, names, points, origin, dir: canonical(dir), radius, cone });
    }
    let size = (0..3).map(|k| high[k] - low[k]).fold(0.0_f64, f64::max).max(1.0);
    let close = 1e-6 * size;

    // The walls by their axis line.
    struct Axis {
        origin: Vec3,
        dir: Vec3,
        walls: Vec<usize>,
    }
    let mut axes: Vec<Axis> = Vec::new();
    for (index, wall) in walls.iter().enumerate() {
        let found = axes.iter_mut().find(|axis| {
            if axis.dir.cross(wall.dir).norm() > 1e-7 {
                return false;
            }
            let off = wall.origin - axis.origin;
            (off - axis.dir * off.dot(axis.dir)).norm() <= close * 10.0
        });
        match found {
            Some(axis) => axis.walls.push(index),
            None => axes.push(Axis { origin: wall.origin, dir: wall.dir, walls: vec![index] }),
        }
    }

    let mut out = Vec::new();
    for axis in &axes {
        let (o, d) = (axis.origin, axis.dir);
        // Any two directions square to the axis, to tell angles round it by.
        let x = (if d.to_array()[0].abs() < 0.9 { Vec3::new(1.0, 0.0, 0.0) } else { Vec3::new(0.0, 1.0, 0.0) })
            .cross(d)
            .unit()
            .unwrap_or(Vec3::new(1.0, 0.0, 0.0));
        let y = d.cross(x);
        let along = |p: Vec3| (p - o).dot(d);
        let radius = |p: Vec3| {
            let off = p - o;
            (off - d * off.dot(d)).norm()
        };
        // Each wall as a level: how far along the axis it reaches, and its
        // radius at each end.
        let mut levels: Vec<Level> = Vec::new();
        for &w in &axis.walls {
            let wall = &walls[w];
            let ts: Vec<f64> = wall.points.iter().map(|&p| along(p)).collect();
            let mut t0 = ts.iter().copied().fold(f64::INFINITY, f64::min);
            let mut t1 = ts.iter().copied().fold(f64::NEG_INFINITY, f64::max);
            if t1 - t0 <= close {
                // A cone whose edge is one circle runs from it to its apex,
                // where it has no edge: a drill's point.
                let Some((z, slope)) = wall.cone else { continue };
                let rate = slope * z.dot(o + d - o);
                if rate.abs() < 1e-12 {
                    continue;
                }
                let at = o + d * t0;
                let apex = t0 - wall.radius_at(at) / rate;
                if apex < t0 { t0 = apex } else { t1 = apex }
                if t1 - t0 <= close {
                    continue;
                }
            }
            let r0 = wall.radius_at(o + d * t0).max(0.0);
            let r1 = wall.radius_at(o + d * t1).max(0.0);
            let angles: Vec<f64> = wall
                .points
                .iter()
                .filter(|&&p| radius(p) > close * 10.0)
                .map(|&p| {
                    let off = p - o;
                    off.dot(y).atan2(off.dot(x))
                })
                .collect();
            // Pieces of one level, halves at a seam, are one.
            if let Some(level) = levels.iter_mut().find(|l| {
                (l.t0 - t0).abs() <= close * 10.0
                    && (l.t1 - t1).abs() <= close * 10.0
                    && (l.r0 - r0).abs() <= close * 10.0
                    && (l.r1 - r1).abs() <= close * 10.0
            }) {
                level.walls.push(w);
                level.angles.extend(angles);
                continue;
            }
            levels.push(Level { t0, t1, r0, r1, walls: vec![w], angles });
        }
        levels.sort_by(|a, b| a.t0.total_cmp(&b.t0));
        // Runs of levels that meet end to end, each a hole.
        let mut runs: Vec<Vec<Level>> = Vec::new();
        for level in levels {
            match runs.last_mut() {
                Some(run) if (level.t0 - run.last().map_or(f64::NEG_INFINITY, |l| l.t1)).abs() <= close * 10.0 => run.push(level),
                _ => runs.push(vec![level]),
            }
        }
        for run in runs {
            if let Some(hole) = describe(&run, o, d, close, &walls, &flats, &along, &radius) {
                out.push(hole);
            }
        }
    }
    json!(out)
}

/// Whether angles round an axis go all the way round: no gap wider than a
/// twelfth of a turn.
fn whole_turn(angles: &[f64]) -> bool {
    if angles.len() < 8 {
        return false;
    }
    let mut sorted = angles.to_vec();
    sorted.sort_by(f64::total_cmp);
    let mut gap = sorted[0] + std::f64::consts::TAU - sorted[sorted.len() - 1];
    for pair in sorted.windows(2) {
        gap = gap.max(pair[1] - pair[0]);
    }
    gap < std::f64::consts::TAU / 12.0
}

/// One run of levels as a hole, or nothing where it is not one: its mouth,
/// its section and how it ends.
#[allow(clippy::too_many_arguments)]
fn describe(
    run: &[Level], o: Vec3, d: Vec3, close: f64, walls: &[Wall], flats: &[Flat], along: &dyn Fn(Vec3) -> f64,
    radius: &dyn Fn(Vec3) -> f64,
) -> Option<serde_json::Value> {
    let first = run.first()?;
    let last = run.last()?;
    let tiny = close * 10.0;
    // How each end of the run is closed: at the axis already (a drill's
    // point), by a flat disc square to the axis, or not at all.
    let closed_by_disc = |t: f64, r: f64| {
        flats.iter().find(|flat| {
            flat.normal.cross(d).norm() < 1e-7
                && (flat.origin - o).dot(d).sub_abs(t) <= tiny
                && flat.loops == 1
                && !flat.points.is_empty()
                && flat.points.iter().all(|&p| (radius(p) - r).abs() <= tiny * 10.0 && (along(p) - t).abs() <= tiny)
        })
    };
    #[derive(PartialEq, Clone, Copy)]
    enum End {
        Open,
        Flat,
        Point,
    }
    let end_at = |t: f64, r: f64| -> (End, Option<usize>) {
        if r <= tiny {
            return (End::Point, None);
        }
        match closed_by_disc(t, r) {
            Some(flat) => (End::Flat, Some(flat.place)),
            None => (End::Open, None),
        }
    };
    let (low_end, low_disc) = end_at(first.t0, first.r0);
    let (high_end, high_disc) = end_at(last.t1, last.r1);
    // The mouth is the open end; of two, the wider.
    let from_low = match (low_end, high_end) {
        (End::Open, End::Open) => first.r0 >= last.r1 - tiny,
        (End::Open, _) => true,
        (_, End::Open) => false,
        // Closed at both ends is a hollow, not a hole.
        _ => return None,
    };
    let (mouth_t, sign) = if from_low { (first.t0, 1.0) } else { (last.t1, -1.0) };
    let end = if from_low { high_end } else { low_end };
    let disc = if from_low { high_disc } else { low_disc };
    // The section, from the axis at the mouth round and back to the axis.
    let mut corners: Vec<[f64; 2]> = vec![[0.0, 0.0]];
    let ordered: Vec<&Level> = if from_low { run.iter().collect() } else { run.iter().rev().collect() };
    for level in &ordered {
        let (ra, ta, rb, tb) =
            if from_low { (level.r0, level.t0, level.r1, level.t1) } else { (level.r1, level.t1, level.r0, level.t0) };
        for (r, t) in [(ra, ta), (rb, tb)] {
            let corner = [r, (t - mouth_t) * sign];
            let last = *corners.last()?;
            if (last[0] - corner[0]).abs() > tiny || (last[1] - corner[1]).abs() > tiny {
                corners.push(corner);
            }
        }
    }
    let bottom = corners.last()?[1];
    if end != End::Point {
        corners.push([0.0, bottom]);
    }
    // Whether the mouth is flat: the edge where the hole starts lies all at
    // one place along the axis, round the whole turn.
    let top = ordered.first()?;
    let rim: Vec<f64> = top
        .walls
        .iter()
        .flat_map(|&w| walls[w].points.iter())
        .filter(|&&p| (along(p) - mouth_t).abs() <= tiny)
        .map(|&p| {
            let off = p - o;
            let x = (if d.to_array()[0].abs() < 0.9 { Vec3::new(1.0, 0.0, 0.0) } else { Vec3::new(0.0, 1.0, 0.0) })
                .cross(d)
                .unit()
                .unwrap_or(Vec3::new(1.0, 0.0, 0.0));
            off.dot(d.cross(x)).atan2(off.dot(x))
        })
        .collect();
    let flat_mouth = whole_turn(&rim);
    let whole = run.iter().all(|level| whole_turn(&level.angles));
    let mut faces: Vec<usize> = run.iter().flat_map(|l| l.walls.iter().map(|&w| walls[w].place)).collect();
    let mut names: Vec<String> = run.iter().flat_map(|l| l.walls.iter().flat_map(|&w| walls[w].names.iter().cloned())).collect();
    if let Some(place) = disc {
        faces.push(place);
        if let Some(flat) = flats.iter().find(|f| f.place == place) {
            names.extend(flat.names.iter().cloned());
        }
    }
    names.sort();
    names.dedup();
    let origin = o + d * mouth_t;
    let dir = d * sign;
    Some(json!({
        "origin": origin.to_array(),
        "dir": dir.to_array(),
        "section": corners,
        "end": match end { End::Open => "through", End::Flat => "flat", End::Point => "point" },
        "flatMouth": flat_mouth,
        "whole": whole,
        "faces": faces,
        "names": names,
    }))
}

trait SubAbs {
    fn sub_abs(self, other: f64) -> f64;
}

impl SubAbs for f64 {
    fn sub_abs(self, other: f64) -> f64 {
        (self - other).abs()
    }
}
