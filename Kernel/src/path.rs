// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! A sketch's profile carried along the lines, arcs and splines of another
//! sketch.
//!
//! The kernel sweeps along legs (straight runs, bends and mitered corners) or
//! along one space curve, and wants the profile drawn at the path's start,
//! square to it. A path sketch is neither: it is loose segments in the order
//! they were drawn, on a plane of its own. This is the step between: the
//! segments are put end to end from the end that lies on the profile's plane,
//! the profile is said again in a frame at that end facing along the path,
//! and each piece of the path is handed to the sweep that takes it.

use std::f64::consts::TAU;

use springrep::{
    ctx,
    geom::{Circle, Curve, Line},
    math::{Frame, Vec3},
    profile::Profile,
    sweep::{self, Leg},
    topo::Brep,
};

use crate::{
    cx,
    sketch::{self, SegmentSpec},
};

/// How far apart two end points may be and still be one corner, and how far
/// off the profile's plane the path may start: what a sketch's solver leaves.
const JOIN: f64 = 1e-4;

/// How far, in radians, two pieces may turn where they meet and still run on
/// smoothly.
const SMOOTH: f64 = 1e-5;

/// How far from square, in radians, the path may leave the profile's plane:
/// one degree. The profile is swept square to the path all the same, turned
/// about where the path starts, which moves a point of it by its distance
/// from there times the sine of this at most: for a wire's round profile
/// drawn by eye, a sliver of its width.
const SQUARE: f64 = 1.0 * std::f64::consts::PI / 180.0;

type Point = [f64; 2];

fn apart(a: Point, b: Point) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

fn on_circle(c: Point, r: f64, angle: f64) -> Point {
    [c[0] + r * angle.cos(), c[1] + r * angle.sin()]
}

/// What one piece of a path is, run the way the sweep takes it.
enum Shape {
    Line { length: f64 },
    /// A bend through `sweep` radians, counter-clockwise in the path's plane
    /// when positive.
    Arc { radius: f64, sweep: f64 },
    /// A spline in the path's sketch (z = 0), run along its parameter.
    Spline { curve: Curve },
}

struct Piece {
    shape: Shape,
    start: Point,
    end: Point,
    /// Unit directions the path has where the piece starts and where it ends.
    heading_in: Point,
    heading_out: Point,
}

fn arc(c: Point, r: f64, start: f64, sweep: f64) -> Piece {
    let side = sweep.signum();
    let heading = |angle: f64| [-side * angle.sin(), side * angle.cos()];
    Piece {
        shape: Shape::Arc { radius: r, sweep },
        start: on_circle(c, r, start),
        end: on_circle(c, r, start + sweep),
        heading_in: heading(start),
        heading_out: heading(start + sweep),
    }
}

/// A spline in the path's sketch as a piece of the path, from where its
/// parameter starts to where it ends.
fn curved(curve: Curve) -> Piece {
    let (t0, t1) = curve.domain();
    let heading = |t: f64| {
        let d = curve.d1(t).1;
        let length = d.x.hypot(d.y);
        [d.x / length, d.y / length]
    };
    let at = |t: f64| {
        let p = curve.d1(t).0;
        [p.x, p.y]
    };
    Piece {
        start: at(t0),
        end: at(t1),
        heading_in: heading(t0),
        heading_out: heading(t1),
        shape: Shape::Spline { curve },
    }
}

/// One segment as a piece of the path, run from its end when `backward`.
fn piece(spec: &SegmentSpec, backward: bool) -> Result<Piece, String> {
    Ok(match spec {
        SegmentSpec::Line { a, b, .. } => {
            let (a, b) = if backward { (*b, *a) } else { (*a, *b) };
            let length = apart(a, b);
            let heading = [(b[0] - a[0]) / length, (b[1] - a[1]) / length];
            Piece { shape: Shape::Line { length }, start: a, end: b, heading_in: heading, heading_out: heading }
        }
        SegmentSpec::Arc { c, r, start, sweep, .. } => {
            if backward { arc(*c, *r, start + sweep, -sweep) } else { arc(*c, *r, *start, *sweep) }
        }
        SegmentSpec::Circle { c, r, .. } => arc(*c, *r, 0.0, TAU),
        SegmentSpec::Ellipse { .. } => return Err("a path cannot run round an ellipse".into()),
        SegmentSpec::Spline { p, closed, .. } => {
            let mut points = p.clone();
            if backward {
                points.reverse();
            }
            let mut made = curved(Curve::BSpline(sketch::spline(&points, *closed)?));
            made.start = points[0];
            made.end = if *closed { points[0] } else { points[points.len() - 1] };
            made
        }
        SegmentSpec::Bspline { .. } => {
            let poles = spec.poles().expect("a B-spline has poles");
            curved(if backward { poles.reversed() } else { poles }.curve()?)
        }
    })
}

/// A segment's two ends, or nothing for one that closes on itself.
fn ends(spec: &SegmentSpec) -> Option<(Point, Point)> {
    match spec {
        SegmentSpec::Line { a, b, .. } => Some((*a, *b)),
        SegmentSpec::Arc { c, r, start, sweep, .. } => {
            Some((on_circle(*c, *r, *start), on_circle(*c, *r, start + sweep)))
        }
        SegmentSpec::Circle { .. } | SegmentSpec::Ellipse { .. } => None,
        SegmentSpec::Spline { p, closed, .. } => (!closed).then(|| (p[0], p[p.len() - 1])),
        SegmentSpec::Bspline { .. } => {
            let poles = spec.poles()?;
            let closed = poles.flat().map(|f| f.is_closed()).unwrap_or(false);
            if closed { None } else { poles.ends().ok() }
        }
    }
}

/// The profile's plane as the line it cuts the path's plane in: the points
/// `q` of the path's sketch with `normal · q = level`, `normal` a unit vector.
struct Crossing {
    normal: Point,
    level: f64,
}

impl Crossing {
    fn off(&self, q: Point) -> f64 {
        self.normal[0] * q[0] + self.normal[1] * q[1] - self.level
    }

    fn holds(&self, q: Point) -> bool {
        self.off(q).abs() <= JOIN
    }
}

const NOT_ON_PLANE: &str = "the path does not start on the profile's plane";

/// The path's segments end to end, from the end on the profile's plane, and
/// where both are, as both ends of an arch over the plane are, from the one
/// nearer `near`, where the profile is. A path that closes on itself starts
/// at whichever of its corners is there.
fn chain(specs: &[SegmentSpec], plane: &Crossing, near: Point) -> Result<Vec<Piece>, String> {
    let specs: Vec<&SegmentSpec> = specs
        .iter()
        .filter(|s| ends(s).is_none_or(|(a, b)| apart(a, b) > JOIN))
        .collect();
    if specs.is_empty() {
        return Err("the path's sketch is empty".into());
    }
    if let Some(closed) = specs.iter().find(|s| ends(s).is_none()) {
        if specs.len() > 1 {
            return Err("a path that closes on itself must be the only thing in its sketch".into());
        }
        return match closed {
            // Where the circle crosses the profile's plane. Either crossing
            // will do: turned a whole turn, the profile sweeps the same ring.
            SegmentSpec::Circle { c, r, .. } => {
                let reach = -plane.off(*c) / r;
                if reach.abs() > 1.0 {
                    return Err(NOT_ON_PLANE.into());
                }
                let start = plane.normal[1].atan2(plane.normal[0]) + reach.acos();
                Ok(vec![arc(*c, *r, start, TAU)])
            }
            // A closed spline goes round through the same points whichever
            // of them it is said to start from.
            SegmentSpec::Spline { p, n, .. } => {
                let first = p.iter().position(|q| plane.holds(*q)).ok_or(NOT_ON_PLANE)?;
                let mut points = p.clone();
                points.rotate_left(first);
                Ok(vec![piece(&SegmentSpec::Spline { p: points, closed: true, n: n.clone() }, false)?])
            }
            // A closed B-spline starts where its parameter does, which must
            // be on the profile's plane.
            SegmentSpec::Bspline { .. } => {
                let made = piece(closed, false)?;
                if !plane.holds(made.start) {
                    return Err(NOT_ON_PLANE.into());
                }
                Ok(vec![made])
            }
            _ => unreachable!("only circles and closed splines have no ends"),
        };
    }

    let tips: Vec<(usize, bool, Point)> = specs
        .iter()
        .enumerate()
        .flat_map(|(i, s)| {
            let (a, b) = ends(s).expect("open segments have ends");
            [(i, false, a), (i, true, b)]
        })
        .collect();
    let loose: Vec<&(usize, bool, Point)> = tips
        .iter()
        .filter(|(i, _, p)| !tips.iter().any(|(j, _, q)| j != i && apart(*p, *q) <= JOIN))
        .collect();
    let candidates: Vec<&(usize, bool, Point)> = match loose.len() {
        0 => tips.iter().collect(),
        2 => loose,
        _ => return Err("the path branches or is in more than one piece".into()),
    };
    let &&(first, backward, _) = candidates
        .iter()
        .filter(|(_, _, p)| plane.holds(*p))
        .min_by(|(_, _, p), (_, _, q)| apart(*p, near).total_cmp(&apart(*q, near)))
        .ok_or(NOT_ON_PLANE)?;

    let mut left: Vec<usize> = (0..specs.len()).filter(|&i| i != first).collect();
    let mut out = vec![piece(specs[first], backward)?];
    loop {
        let at = out.last().expect("the chain has its first piece").end;
        let next = left.iter().position(|&i| {
            let (a, b) = ends(specs[i]).expect("open segments have ends");
            apart(a, at) <= JOIN || apart(b, at) <= JOIN
        });
        let Some(next) = next else { break };
        let i = left.swap_remove(next);
        let (a, _) = ends(specs[i]).expect("open segments have ends");
        out.push(piece(specs[i], apart(a, at) > JOIN)?);
    }
    if !left.is_empty() {
        return Err("the path branches or is in more than one piece".into());
    }
    Ok(out)
}

/// The points that say where a segment is: its ends, its center, its poles.
fn points(spec: &SegmentSpec) -> Vec<Point> {
    match spec {
        SegmentSpec::Line { a, b, .. } => vec![*a, *b],
        SegmentSpec::Arc { c, .. } | SegmentSpec::Circle { c, .. } | SegmentSpec::Ellipse { c, .. } => vec![*c],
        SegmentSpec::Spline { p, .. } => p.clone(),
        SegmentSpec::Bspline { poles, .. } => poles.clone(),
    }
}

/// The profile's segments said again in a sketch whose origin is `origin`
/// and, when `flipped`, whose y axis points the other way: the same outline,
/// seen from the other side of its plane.
fn moved(spec: &SegmentSpec, origin: Point, flipped: bool) -> SegmentSpec {
    let side = if flipped { -1.0 } else { 1.0 };
    let at = |p: &Point| [p[0] - origin[0], side * (p[1] - origin[1])];
    match spec {
        SegmentSpec::Line { a, b, n } => SegmentSpec::Line { a: at(a), b: at(b), n: n.clone() },
        SegmentSpec::Arc { c, r, start, sweep, n } => {
            SegmentSpec::Arc { c: at(c), r: *r, start: side * start, sweep: side * sweep, n: n.clone() }
        }
        SegmentSpec::Circle { c, r, n } => SegmentSpec::Circle { c: at(c), r: *r, n: n.clone() },
        SegmentSpec::Ellipse { c, major, minor, rotation, start, sweep, n } => SegmentSpec::Ellipse {
            c: at(c),
            major: *major,
            minor: *minor,
            rotation: side * rotation,
            start: side * start,
            sweep: sweep.map(|s| side * s),
            n: n.clone(),
        },
        SegmentSpec::Spline { p, closed, n } => {
            SegmentSpec::Spline { p: p.iter().map(at).collect(), closed: *closed, n: n.clone() }
        }
        SegmentSpec::Bspline { degree, poles, weights, knots, mults, periodic, n } => SegmentSpec::Bspline {
            degree: *degree,
            poles: poles.iter().map(at).collect(),
            weights: weights.clone(),
            knots: knots.clone(),
            mults: mults.clone(),
            periodic: *periodic,
            n: n.clone(),
        },
    }
}

/// How far the path turns from heading `a` to heading `b`, counter-clockwise
/// in its plane when positive.
fn turn(a: Point, b: Point) -> f64 {
    (a[0] * b[1] - a[1] * b[0]).atan2(a[0] * b[0] + a[1] * b[1])
}

fn kernel<T>(result: springrep::Result<T>) -> Result<T, String> {
    result.map_err(|e| e.to_string())
}

/// Sweeps the closed outlines of `profile`, a sketch on `sketch`, along
/// `path`, a sketch on `plane`. One solid for each outline.
pub fn sweep(
    profile: &[SegmentSpec],
    sketch: &Frame,
    path: &[SegmentSpec],
    plane: &Frame,
    twist: f64,
    feature: &str,
) -> Result<Vec<Brep>, String> {
    if !twist.is_finite() {
        return Err("a sweep's twist is a number".into());
    }
    // Where the profile's plane cuts the path's.
    let (a, b) = (plane.x.dot(sketch.z), plane.y.dot(sketch.z));
    let steep = a.hypot(b);
    if steep <= SMOOTH {
        return Err("the path's sketch must be on a plane that crosses the profile's".into());
    }
    let crossing = Crossing {
        normal: [a / steep, b / steep],
        level: (sketch.origin - plane.origin).dot(sketch.z) / steep,
    };
    // Where the profile is, in the path's sketch: the middle of its points.
    let center = {
        let points: Vec<Point> = profile.iter().flat_map(points).collect();
        let n = points.len().max(1) as f64;
        let [x, y] = points.iter().fold([0.0, 0.0], |m, p| [m[0] + p[0], m[1] + p[1]]);
        let at = sketch.origin + sketch.x * (x / n) + sketch.y * (y / n) - plane.origin;
        [at.dot(plane.x), at.dot(plane.y)]
    };
    let pieces = chain(path, &crossing, center)?;

    let place = |q: Point| plane.origin + plane.x * q[0] + plane.y * q[1];
    let start = place(pieces[0].start);
    let heading = plane.x * pieces[0].heading_in[0] + plane.y * pieces[0].heading_in[1];
    if heading.cross(sketch.z).norm() > SQUARE.sin() {
        return Err("the path must leave the profile's plane square to it".into());
    }
    // The kernel carries a profile forwards along its frame's normal, so a
    // sketch that faces back along the path is turned over.
    let flipped = heading.dot(sketch.z) < 0.0;
    let first = kernel(Frame::new(start, heading, sketch.x))?;
    let local = sketch.to_local(start);
    let specs: Vec<SegmentSpec> =
        profile.iter().map(|s| moved(s, [local.x, local.y], flipped)).collect();
    let profiles = sketch::profiles(&specs)?;

    // Twisted, the profile is screwed along each piece in turn, the kernel
    // turning it through that piece's share of the twist, by its length.
    // Each piece starts where the one before left the profile: the first
    // frame carried along the plane as the path turns (which turns nothing
    // about the path), then turned about the path by the twist so far.
    if twist.abs() > SMOOTH {
        for pair in pieces.windows(2) {
            if turn(pair[0].heading_out, pair[1].heading_in).abs() > SMOOTH {
                return Err("a twisted sweep's path runs smoothly, without corners".into());
            }
        }
        let curves = pieces.iter().map(|p| whole_curve(p, plane)).collect::<Result<Vec<_>, String>>()?;
        let lengths: Vec<f64> = pieces.iter().zip(&curves).map(|(p, (c, r))| piece_length(p, c, *r)).collect();
        let total: f64 = lengths.iter().sum();
        if total <= JOIN {
            return Err("the path has no length".into());
        }
        let n = plane.z;
        let mut out = Vec::new();
        for profile in &profiles {
            let mut whole: Option<Brep> = None;
            let mut done = 0.0;
            for (i, ((curve, range), length)) in curves.iter().zip(&lengths).enumerate() {
                let angle = turn(pieces[0].heading_in, pieces[i].heading_in);
                let carried = first.x * angle.cos()
                    + n.cross(first.x) * angle.sin()
                    + n * (n.dot(first.x) * (1.0 - angle.cos()));
                let (at, along) = curve.d1(range.0);
                let t = along.unit().ok_or("the path stops dead")?;
                let phi = twist * done / total;
                let x = carried * phi.cos() + t.cross(carried) * phi.sin();
                let frame = kernel(Frame::new(at, t, x))?;
                let part = kernel(ctx::sweep::along_curve(&cx(), profile, &frame, curve, *range, twist * length / total, feature))?;
                whole = Some(match whole {
                    None => part,
                    Some(w) => kernel(ctx::boolean::union(&cx(), &w, &part))?,
                });
                done += length;
            }
            out.push(whole.ok_or("the path's sketch is empty")?);
        }
        return Ok(out);
    }

    // A path of lines and arcs is one run of legs, which the kernel sweeps
    // exactly and miters at its corners.
    let legs = legs(&pieces, plane.z);
    let mut out = Vec::new();
    for profile in &profiles {
        out.push(match &legs {
            Some(legs) => kernel(ctx::sweep::along(&cx(), profile, &first, legs, feature))?,
            None => piecewise(profile, &first, &pieces, plane, feature)?,
        });
    }
    Ok(out)
}

fn leg(shape: &Shape, normal: Vec3) -> Option<Leg> {
    match *shape {
        Shape::Line { length } => Some(Leg::Line { length }),
        Shape::Arc { radius, sweep } => {
            Some(Leg::Arc { radius, angle: sweep.abs(), axis: normal * sweep.signum() })
        }
        Shape::Spline { .. } => None,
    }
}

/// How long a piece of a path is: a line's and an arc's exactly, a
/// spline's as the sum of short chords along it.
fn piece_length(piece: &Piece, curve: &Curve, range: (f64, f64)) -> f64 {
    match piece.shape {
        Shape::Line { length } => length,
        Shape::Arc { radius, sweep } => radius * sweep.abs(),
        Shape::Spline { .. } => {
            const CHORDS: usize = 512;
            let at = |k: usize| curve.d1(range.0 + (range.1 - range.0) * k as f64 / CHORDS as f64).0;
            (0..CHORDS).map(|k| (at(k + 1) - at(k)).norm()).sum()
        }
    }
}

/// `profile`, drawn on `sketch`, screwed about `screw`'s axis through
/// `angle` radians while it moves out from the axis by `growth` each turn
/// (in where negative): a conical spring's coil, or a flat spiral's where
/// the pitch is nothing. The kernel's screw sweep keeps to one radius, so
/// the profile is carried instead along the spiral its middle follows,
/// square to it: turned off the sketch's plane by as little as takes it
/// square to the spiral where it starts.
pub fn spiral(
    profile: &[SegmentSpec],
    sketch: &Frame,
    screw: &sweep::Helix,
    angle: f64,
    growth: f64,
    feature: &str,
) -> Result<Vec<Brep>, String> {
    // The middle of the profile's points, which the spiral is drawn through.
    let center = {
        let points: Vec<Point> = profile.iter().flat_map(points).collect();
        let n = points.len().max(1) as f64;
        let [x, y] = points.iter().fold([0.0, 0.0], |m, p| [m[0] + p[0], m[1] + p[1]]);
        [x / n, y / n]
    };
    let start = sketch.origin + sketch.x * center[0] + sketch.y * center[1];
    let path = kernel(screw.spiral(start, angle, growth / TAU))?;
    let (at, along) = path.d1(0.0);
    let t = along.unit().ok_or("the spiral does not move")?;
    // Facing back along the spiral, the sketch is turned over.
    let flipped = sketch.z.dot(t) < 0.0;
    let z = if flipped { -sketch.z } else { sketch.z };
    // The least turn that takes the sketch's normal onto the spiral's way.
    let x = match z.cross(t).unit() {
        Some(k) => {
            let (c, sn) = (z.dot(t).clamp(-1.0, 1.0), z.cross(t).norm());
            sketch.x * c + k.cross(sketch.x) * sn + k * (k.dot(sketch.x) * (1.0 - c))
        }
        None => sketch.x,
    };
    let frame = kernel(Frame::new(at, t, x))?;
    let specs: Vec<SegmentSpec> = profile.iter().map(|s| moved(s, center, flipped)).collect();
    // The kernel's fit gives out past a few turns, sooner the wider the
    // spiral, so the profile goes two turns at a time, or less where that
    // is too much for it. Each piece starts with the profile at the same
    // angle to the way out from the axis as the first, which is where the
    // piece before it left it: its twist brings it back to that angle.
    let axis = screw.axis.unit().ok_or("a spiral needs an axis")?;
    let out_from = out_from_axis(screw.origin, axis);
    let lean = {
        let m = out_from(at, t)?;
        t.dot(m.cross(frame.x)).atan2(m.dot(frame.x))
    };
    let profiles = sketch::profiles(&specs)?;
    let in_pieces = |count: usize| -> Result<Vec<Brep>, String> {
        let mut pieces = Vec::with_capacity(count);
        for i in 0..count {
            let range = (angle * i as f64 / count as f64, angle * (i + 1) as f64 / count as f64);
            let start = if i == 0 {
                frame
            } else {
                let (p, d) = path.d1(range.0);
                let t = d.unit().ok_or("the spiral stops dead")?;
                let m = out_from(p, t)?;
                kernel(Frame::new(p, t, m * lean.cos() + t.cross(m) * lean.sin()))?
            };
            pieces.push((start, range, spiral_drift(&path, range, screw)?));
        }
        let mut out = Vec::new();
        for profile in &profiles {
            let mut whole: Option<Brep> = None;
            for (start, range, twist) in &pieces {
                let part = kernel(ctx::sweep::along_curve(&cx(), profile, start, &path, *range, *twist, feature))?;
                whole = Some(match whole {
                    None => part,
                    Some(w) => kernel(ctx::boolean::union(&cx(), &w, &part))?,
                });
            }
            out.push(whole.ok_or("the spiral has no turn")?);
        }
        Ok(out)
    };
    let mut count = ((angle / (2.0 * TAU)) - 1e-9).ceil().max(1.0) as usize;
    loop {
        match in_pieces(count) {
            Err(e) if e.contains("fit limit") && count < 256 => count *= 2,
            done => return done,
        }
    }
}

/// The way out from the axis through `origin` along `axis` at `p`, square
/// to `t`.
fn out_from_axis(origin: Vec3, axis: Vec3) -> impl Fn(Vec3, Vec3) -> Result<Vec3, String> {
    move |p, t| {
        let q = p - origin;
        let out = q - axis * q.dot(axis);
        (out - t * out.dot(t)).unit().ok_or_else(|| "the spiral runs into its axis".to_string())
    }
}

/// How far a frame carried along `path` without spinning about it turns
/// against the way out from `screw`'s axis, by the end: on a rising spiral
/// it falls behind, as on a helix by 2π·rise/√(r² + rise²) a turn. Swept
/// with this much twist the profile keeps as it stands to the axis, as a
/// screwed one does: exactly at the ends, and between them as nearly as the
/// twist, even along the length, follows a fall that is faster where the
/// spiral is tighter.
fn spiral_drift(path: &Curve, range: (f64, f64), screw: &sweep::Helix) -> Result<f64, String> {
    const STEPS: usize = 4096;
    let axis = screw.axis.unit().ok_or("a spiral needs an axis")?;
    let tangent = |u: f64| path.d1(u).1.unit().ok_or("the spiral stops dead");
    let out_from_axis = out_from_axis(screw.origin, axis);
    let (mut x, mut t) = (path.d1(range.0).0, tangent(range.0)?);
    let mut r = out_from_axis(x, t)?;
    let mut total = 0.0;
    let mut last = 0.0;
    for k in 1..=STEPS {
        let u = range.0 + (range.1 - range.0) * k as f64 / STEPS as f64;
        let (x1, t1) = (path.d1(u).0, tangent(u)?);
        // Carried by two reflections, as the kernel carries its frames.
        let v1 = x1 - x;
        let c1 = v1.dot(v1);
        let (rl, tl) = if c1 > 0.0 {
            (r - v1 * (2.0 * v1.dot(r) / c1), t - v1 * (2.0 * v1.dot(t) / c1))
        } else {
            (r, t)
        };
        let v2 = t1 - tl;
        let c2 = v2.dot(v2);
        let carried = if c2 > 0.0 { rl - v2 * (2.0 * v2.dot(rl) / c2) } else { rl };
        r = (carried - t1 * carried.dot(t1)).unit().unwrap_or(r);
        (x, t) = (x1, t1);
        let m = out_from_axis(x, t)?;
        let now = t.dot(r.cross(m)).atan2(r.dot(m));
        // Counted round, not wrapped at a half turn.
        let mut step = now - last;
        if step > std::f64::consts::PI {
            step -= TAU;
        } else if step < -std::f64::consts::PI {
            step += TAU;
        }
        total += step;
        last = now;
    }
    Ok(total)
}

/// One piece of a path as a curve where it stands, and the range of the
/// curve's parameter it runs over, from its start.
fn whole_curve(piece: &Piece, plane: &Frame) -> Result<(Curve, (f64, f64)), String> {
    let place = |q: Point| plane.origin + plane.x * q[0] + plane.y * q[1];
    let heading = plane.x * piece.heading_in[0] + plane.y * piece.heading_in[1];
    match &piece.shape {
        Shape::Line { length } => {
            let dir = heading.unit().ok_or("the path's line has no length")?;
            Ok((Curve::Line(Line { origin: place(piece.start), dir }), (0.0, *length)))
        }
        Shape::Arc { radius, sweep } => {
            // The center is to the left of the way the arc starts out when it
            // turns counter-clockwise, and to its right otherwise.
            let side = sweep.signum();
            let left = [-piece.heading_in[1], piece.heading_in[0]];
            let center = [piece.start[0] + side * radius * left[0], piece.start[1] + side * radius * left[1]];
            let x = (place(piece.start) - place(center)).unit().ok_or("the path's arc has no radius")?;
            let frame = kernel(Frame::new(place(center), plane.z * side, x))?;
            Ok((Curve::Circle(Circle { frame, radius: *radius }), (0.0, sweep.abs())))
        }
        Shape::Spline { curve } => {
            let curve = curve.transformed(&plane.to_transform());
            let range = curve.domain();
            Ok((curve, range))
        }
    }
}

/// The path as the kernel's legs, when it has no spline: each line and arc,
/// and at each corner between them a miter where two lines meet and a turn
/// on the spot otherwise.
fn legs(pieces: &[Piece], normal: Vec3) -> Option<Vec<Leg>> {
    let mut out = Vec::new();
    for (i, piece) in pieces.iter().enumerate() {
        out.push(leg(&piece.shape, normal)?);
        // The corner after this piece; after the last, the corner that
        // closes a path which comes back to its start.
        let next = &pieces[(i + 1) % pieces.len()];
        let closes = i + 1 == pieces.len();
        if closes && (pieces.len() < 2 || apart(piece.end, next.start) > JOIN) {
            continue;
        }
        let angle = turn(piece.heading_out, next.heading_in);
        if angle.abs() <= SMOOTH {
            continue;
        }
        let axis = normal * angle.signum();
        let straight = |p: &Piece| matches!(p.shape, Shape::Line { .. });
        out.push(if straight(piece) && straight(next) {
            Leg::Miter { angle: angle.abs(), axis }
        } else {
            Leg::Turn { angle: angle.abs(), axis }
        });
    }
    Some(out)
}

/// A path with a spline in it, swept a piece at a time and joined. The path
/// lies in a plane, so a profile kept square to it without twisting turns
/// about the plane's normal exactly as the path's heading does: the frame
/// each piece starts in is the first one turned that far, which is also
/// where the piece before it left the profile.
fn piecewise(
    profile: &Profile,
    first: &Frame,
    pieces: &[Piece],
    plane: &Frame,
    feature: &str,
) -> Result<Brep, String> {
    let place = |q: Point| plane.origin + plane.x * q[0] + plane.y * q[1];
    let n = plane.z;
    let mut whole: Option<Brep> = None;
    for (i, piece) in pieces.iter().enumerate() {
        if i > 0 && turn(pieces[i - 1].heading_out, piece.heading_in).abs() > SMOOTH {
            return Err("a path with a spline in it must run smoothly, without corners".into());
        }
        let angle = turn(pieces[0].heading_in, piece.heading_in);
        let x = first.x * angle.cos()
            + n.cross(first.x) * angle.sin()
            + n * (n.dot(first.x) * (1.0 - angle.cos()));
        let part = match &piece.shape {
            Shape::Spline { curve } => {
                let curve = curve.transformed(&plane.to_transform());
                let range = curve.domain();
                // The kernel wants the profile exactly at the curve's start
                // and square to it, so the frame is taken from the curve.
                let (at, along) = curve.d1(range.0);
                let frame = kernel(Frame::new(at, along, x))?;
                kernel(ctx::sweep::along_curve(&cx(), profile, &frame, &curve, range, 0.0, feature))?
            }
            shape => {
                let heading = plane.x * piece.heading_in[0] + plane.y * piece.heading_in[1];
                let frame = kernel(Frame::new(place(piece.start), heading, x))?;
                let leg = leg(shape, n).expect("lines and arcs are legs");
                kernel(ctx::sweep::along(&cx(), profile, &frame, &[leg], feature))?
            }
        };
        whole = Some(match whole {
            None => part,
            Some(w) => kernel(ctx::boolean::union(&cx(), &w, &part))?,
        });
    }
    whole.ok_or_else(|| "the path's sketch is empty".into())
}
