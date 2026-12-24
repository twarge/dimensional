// SPDX-License-Identifier: Apache-2.0

//! From a sketch's loose segments to the kernel's profiles.
//!
//! A sketch stores its lines and arcs in the order they were drawn, each with
//! its own end points, and says nothing about which outline a segment belongs
//! to or which outline is a hole in which. The kernel wants the opposite:
//! closed loops, end to end, the outer one first. This is the step between.

mod bspline;

pub use bspline::Poles;
use serde::Deserialize;
use springrep::{
    geom::BSpline,
    math::{Vec2, Vec3},
    profile::{NamedSegment, Profile, ProfileLoop, Segment},
};

/// One piece of a sketch, in the sketch's own coordinates.
#[derive(Deserialize, Clone, Debug)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum SegmentSpec {
    Line { a: [f64; 2], b: [f64; 2], n: String },
    /// From angle `start`, counter-clockwise through `sweep` when positive.
    Arc { c: [f64; 2], r: f64, start: f64, sweep: f64, n: String },
    Circle { c: [f64; 2], r: f64, n: String },
    /// An ellipse, its long axis turned `rotation` from X: whole, or from
    /// parameter `start` through `sweep` where a piece of one bounds a
    /// region of the sketch.
    Ellipse {
        c: [f64; 2],
        major: f64,
        minor: f64,
        rotation: f64,
        #[serde(default)]
        start: f64,
        #[serde(default)]
        sweep: Option<f64>,
        n: String,
    },
    /// The smooth curve through `p` in order; `closed` runs it on from the
    /// last point round to the first.
    Spline {
        p: Vec<[f64; 2]>,
        #[serde(default)]
        closed: bool,
        n: String,
    },
    /// A B-spline by its poles, as FreeCAD says one (see `Poles`).
    Bspline {
        degree: usize,
        poles: Vec<[f64; 2]>,
        #[serde(default)]
        weights: Vec<f64>,
        knots: Vec<f64>,
        mults: Vec<usize>,
        #[serde(default)]
        periodic: bool,
        n: String,
    },
}

impl SegmentSpec {
    /// A B-spline's poles and knots, or nothing for any other piece.
    pub fn poles(&self) -> Option<Poles> {
        match self {
            SegmentSpec::Bspline { degree, poles, weights, knots, mults, periodic, .. } => Some(Poles {
                degree: *degree,
                poles: poles.clone(),
                weights: weights.clone(),
                knots: knots.clone(),
                mults: mults.clone(),
                periodic: *periodic,
            }),
            _ => None,
        }
    }

    /// The name the faces swept from it carry.
    pub fn name(&self) -> &str {
        match self {
            SegmentSpec::Line { n, .. }
            | SegmentSpec::Arc { n, .. }
            | SegmentSpec::Circle { n, .. }
            | SegmentSpec::Ellipse { n, .. }
            | SegmentSpec::Spline { n, .. }
            | SegmentSpec::Bspline { n, .. } => n,
        }
    }
}

/// The curve through a spline's points: the one the profile is cut from and
/// the one the sketch is drawn with.
pub fn spline(points: &[[f64; 2]], closed: bool) -> Result<BSpline, String> {
    let points: Vec<Vec3> = points.iter().map(|p| Vec3::new(p[0], p[1], 0.0)).collect();
    if closed { BSpline::interpolate_periodic(&points) } else { BSpline::interpolate(&points) }
        .map_err(|e| e.to_string())
}

/// Points along a spline close enough together to draw: `per` to each span
/// between two of the points it goes through.
pub fn spline_polyline(points: &[[f64; 2]], closed: bool, per: usize) -> Result<Vec<[f64; 2]>, String> {
    let curve = spline(points, closed)?;
    let (t0, t1) = curve.domain();
    let spans = if closed { points.len() } else { points.len() - 1 };
    let steps = (spans * per.max(1)).max(1);
    Ok((0..=steps)
        .map(|i| {
            let at = curve.eval(t0 + (t1 - t0) * i as f64 / steps as f64);
            [at.x, at.y]
        })
        .collect())
}

/// How far apart two end points may be and still be one corner. Sketches come
/// from solvers that stop within about a micron; the kernel closes loops to a
/// tenth of that of a micron, so lines are moved onto the corners they share.
const JOIN: f64 = 1e-4;

fn v2(a: [f64; 2]) -> Vec2 {
    Vec2::new(a[0], a[1])
}

fn named(spec: &SegmentSpec) -> Result<NamedSegment, String> {
    Ok(match spec {
        SegmentSpec::Line { a, b, n } => NamedSegment::new(Segment::Line { a: v2(*a), b: v2(*b) }, n),
        SegmentSpec::Arc { c, r, start, sweep, n } => NamedSegment::new(
            Segment::Arc { center: v2(*c), radius: *r, start: *start, sweep: *sweep },
            n,
        ),
        SegmentSpec::Circle { c, r, n } => {
            NamedSegment::new(Segment::Circle { center: v2(*c), radius: *r, ccw: true }, n)
        }
        SegmentSpec::Ellipse { c, major, minor, rotation, start, sweep, n } => NamedSegment::new(
            Segment::Ellipse {
                center: v2(*c),
                rotation: *rotation,
                major: *major,
                minor: *minor,
                start: *start,
                sweep: sweep.unwrap_or(std::f64::consts::TAU),
            },
            n,
        ),
        SegmentSpec::Spline { p, closed, n } => {
            NamedSegment::new(Segment::Spline { curve: spline(p, *closed)?, reversed: false }, n)
        }
        SegmentSpec::Bspline { .. } => unreachable!("a B-spline is taken apart in `loops`"),
    })
}

/// The sketch's segments joined into closed loops.
fn loops(specs: &[SegmentSpec]) -> Result<Vec<ProfileLoop>, String> {
    let mut out = Vec::new();
    let mut open = Vec::new();
    for spec in specs {
        // A B-spline may be several pieces under one name; closed, they
        // are a loop of their own.
        if let Some(curve) = spec.poles() {
            let flat = curve.flat()?;
            let pieces = curve.segments()?.into_iter().map(|s| NamedSegment::new(s, spec.name()));
            if flat.is_closed() {
                out.push(ProfileLoop { segments: pieces.collect() });
            } else {
                open.extend(pieces);
            }
            continue;
        }
        let segment = named(spec)?;
        // A whole ellipse comes back to where it began, but the kernel takes
        // no single segment as a loop unless it is a circle or a closed
        // spline: so it goes in as its two halves, under one name.
        if let Segment::Ellipse { center, rotation, major, minor, start, sweep } = segment.segment {
            if sweep.abs() >= std::f64::consts::TAU - 1e-9 {
                let half = |from: f64| NamedSegment {
                    segment: Segment::Ellipse { center, rotation, major, minor, start: from, sweep: sweep / 2.0 },
                    names: segment.names.clone(),
                };
                out.push(ProfileLoop { segments: vec![half(start), half(start + sweep / 2.0)] });
                continue;
            }
        }
        if segment.segment.is_closed() {
            out.push(ProfileLoop { segments: vec![segment] });
        } else if segment.segment.start().dist(segment.segment.end()) > JOIN {
            open.push(segment);
        }
    }

    while let Some(first) = open.pop() {
        let start = first.segment.start();
        let mut chain = vec![first];
        loop {
            let end = chain.last().expect("a chain has its first segment").segment.end();
            if chain.len() > 1 && end.dist(start) <= JOIN {
                break;
            }
            let next = open.iter().position(|s| {
                s.segment.start().dist(end) <= JOIN || s.segment.end().dist(end) <= JOIN
            });
            let Some(next) = next else {
                if end.dist(start) <= JOIN {
                    break;
                }
                return Err(format!(
                    "the sketch's outline is open at ({:.4}, {:.4})",
                    end.x, end.y
                ));
            };
            let mut segment = open.swap_remove(next);
            if segment.segment.start().dist(end) > JOIN {
                segment.segment.reverse();
            }
            chain.push(segment);
            // Back at a corner the chain went through on its way, where
            // two outlines touch, as two shapes meeting at a point do:
            // what it went round since is an outline of its own, and the
            // chain goes on from that corner. Kept as one, the two would
            // be one loop crossing itself there, and two that turn
            // opposite ways would enclose no area between them.
            let end = chain.last().expect("a segment was just added").segment.end();
            if let Some(k) = (1..chain.len()).find(|&k| chain[k].segment.start().dist(end) <= JOIN) {
                let mut round: Vec<NamedSegment> = chain.drain(k..).collect();
                weld(&mut round);
                out.push(ProfileLoop { segments: round });
            }
        }
        weld(&mut chain);
        out.push(ProfileLoop { segments: chain });
    }
    Ok(out)
}

/// Moves each line's ends onto the corners it shares with its neighbors. An
/// arc's ends follow from its center, radius and angles, so where a line meets
/// an arc the line gives way; where two lines meet, the second does.
fn weld(chain: &mut [NamedSegment]) {
    let n = chain.len();
    for i in 0..n {
        let j = (i + 1) % n;
        if i == j {
            continue;
        }
        let (end, start) = (chain[i].segment.end(), chain[j].segment.start());
        if end == start {
            continue;
        }
        if let Segment::Line { a, .. } = &mut chain[j].segment {
            *a = end;
        } else if let Segment::Line { b, .. } = &mut chain[i].segment {
            *b = start;
        }
    }
}

fn contains(polygon: &[Vec2], p: Vec2) -> bool {
    let mut inside = false;
    for i in 0..polygon.len() {
        let (a, b) = (polygon[i], polygon[(i + 1) % polygon.len()]);
        if (a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) {
            inside = !inside;
        }
    }
    inside
}

/// The regions a sketch encloses, one profile each: an outline, and the
/// outlines directly inside it as its holes. An outline inside a hole is a
/// region of its own again, as an island in a pocket is.
pub fn profiles(specs: &[SegmentSpec]) -> Result<Vec<Profile>, String> {
    let loops = loops(specs)?;
    let polygons: Vec<Vec<Vec2>> = loops.iter().map(ProfileLoop::polygon).collect();
    // The loops each one lies inside. Loops of one sketch do not cross, so a
    // single point of a loop says where all of it is: halfway along its
    // first side, not a corner, which it may share with another it touches.
    let probe = |p: &[Vec2]| if p.len() > 1 { p[0].lerp(p[1], 0.5) } else { p[0] };
    let around: Vec<Vec<usize>> = (0..loops.len())
        .map(|i| {
            (0..loops.len())
                .filter(|&j| j != i && contains(&polygons[j], probe(&polygons[i])))
                .collect()
        })
        .collect();

    let mut out = Vec::new();
    for (i, outer) in loops.iter().enumerate() {
        if around[i].len() % 2 != 0 {
            continue;
        }
        let holes = (0..loops.len())
            .filter(|&h| around[h].len() == around[i].len() + 1 && around[h].contains(&i))
            .map(|h| loops[h].clone());
        let profile = Profile { loops: vec![outer.clone()] }.with_holes(holes);
        out.push(profile.normalized().map_err(|e| e.to_string())?);
    }
    Ok(out)
}
