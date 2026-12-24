// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Light followed through the model: rays cast at the solids' exact surfaces, bent where they
//! enter and leave glass, turned back by mirrors, stopped by everything else.
//!
//! Nothing is in sequence. A ray goes to whatever it meets first, which is what makes a mount
//! that clips the beam show up as rays that end on it. Glass against glass, as the two halves
//! of a cemented doublet, is one crossing from the first index straight to the second.
//!
//! Each ray is one path. Where glass both passes and reflects, the ray follows what passes and
//! carries the share that did, by Fresnel's equations for unpolarized light; the reflected share
//! is dropped, so ghosts are not drawn. Past the angle where nothing passes, all of it reflects.

use serde::{Deserialize, Serialize};
use springrep::{
    math::{Point3, Vec3},
    measure,
    rays::Rays,
    topo::Brep,
};

/// How near its start a crossing may be and still be the surface the ray just left.
const LEAVING: f64 = 1e-7;
/// How far past a surface to look for what the ray is in next.
const BEYOND: f64 = 1e-5;

#[derive(Deserialize, Clone, Copy)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Body {
    /// Passes light, bending it by its refractive index.
    Glass { n: f64 },
    /// Turns light back, keeping `reflectance` of it.
    Mirror {
        #[serde(default = "one")]
        reflectance: f64,
    },
    /// Ends whatever reaches it.
    Stop,
}

fn one() -> f64 {
    1.0
}

fn bounces() -> usize {
    64
}

/// A flat rectangle that records what crosses it and ends it there: `o` its middle, `n` square
/// to it, `x` along its width, `half` how far it reaches each way (nothing: without end).
#[derive(Deserialize)]
pub struct Detector {
    o: [f64; 3],
    n: [f64; 3],
    x: [f64; 3],
    #[serde(default)]
    half: Option<[f64; 2]>,
}

/// A lens's face by its equation, z = ch²/(1 + √(1 − (1 + k)c²h²)) + A₄h⁴ + A₆h⁶ + …: its solid
/// has a spline for it, near enough to stand on and not to bend light by, so what is met of it
/// is bent by the equation's own slope. `o` is its vertex, `z` its axis, and for a cylinder
/// lens's `along` the way it does not curve.
#[derive(Deserialize)]
pub struct Asphere {
    o: [f64; 3],
    z: [f64; 3],
    #[serde(default)]
    along: Option<[f64; 3]>,
    curvature: f64,
    conic: f64,
    terms: Vec<f64>,
}

impl Asphere {
    /// Its normal at `p`, on the side `near` is, if `p` is on it.
    fn normal(&self, p: Point3, near: Vec3) -> Option<Vec3> {
        let axis = Vec3::from_array(self.z).unit()?;
        let from = p - Point3::from_array(self.o);
        let z = from.dot(axis);
        let mut across = from - axis * z;
        if let Some(along) = self.along.and_then(|a| Vec3::from_array(a).unit()) {
            across = across - along * across.dot(along);
        }
        let h = across.norm();
        let c = self.curvature;
        let root = (1.0 - (1.0 + self.conic) * c * c * h * h).sqrt();
        let (mut sag, mut slope, mut power) = (c * h * h / (1.0 + root), c * h / root, h * h * h);
        for (i, a) in self.terms.iter().enumerate() {
            sag += a * power * h;
            slope += (2 * i + 4) as f64 * a * power;
            power *= h * h;
        }
        // Past where the curve ends these are not numbers, and it is not on it.
        if !slope.is_finite() || (z - sag).abs() > 1e-4 {
            return None;
        }
        let out = if h > 0.0 { across * (slope / h) } else { Vec3::new(0.0, 0.0, 0.0) };
        let normal = (axis - out).unit()?;
        let lean = normal.dot(near);
        (lean.abs() > 1.0 - 1e-6).then(|| if lean < 0.0 { -normal } else { normal })
    }
}

#[derive(Deserialize)]
pub struct Ask {
    /// What each solid is to light, in the solids' order.
    bodies: Vec<Body>,
    /// Each ray's start and direction.
    rays: Vec<[f64; 6]>,
    /// Faces that are mirrors whatever their solid is, for each solid: each a face's number,
    /// counted from 1, and how much of the light it keeps.
    #[serde(default)]
    mirrors: Vec<Vec<(usize, f64)>>,
    /// The lenses' faces that are neither flat nor round.
    #[serde(default)]
    aspheres: Vec<Asphere>,
    /// The refractive index of what the solids stand in.
    #[serde(default = "one")]
    outside: f64,
    #[serde(default)]
    detector: Option<Detector>,
    #[serde(default = "bounces")]
    bounces: usize,
    /// How far to draw a ray that meets nothing.
    #[serde(default)]
    reach: f64,
}

#[derive(Serialize)]
pub struct Traced {
    /// Where it went: its start, each surface it met, its end.
    path: Vec<[f64; 3]>,
    /// `detector`, `stopped` (on a solid that ends it), `escaped` (met nothing more) or `lost`
    /// (still going after every bounce allowed).
    end: &'static str,
    /// The solid it ended on.
    #[serde(skip_serializing_if = "Option::is_none")]
    body: Option<usize>,
    /// The share of its light that got this far.
    weight: f64,
    /// Where it crossed the detector, along the detector's width and height.
    #[serde(skip_serializing_if = "Option::is_none")]
    at: Option<[f64; 2]>,
    /// Which way it was going at its end.
    dir: [f64; 3],
    /// The optical length of its path: each stretch times the index it ran through.
    length: f64,
}

struct Scene<'a> {
    rays: Vec<Rays<'a>>,
    boxes: Vec<(Point3, Point3)>,
    bodies: &'a [Body],
    outside: f64,
}

impl Scene<'_> {
    /// The glass `p` is inside, if any, trying `first` first.
    fn glass_at(&self, p: Point3, first: Option<usize>) -> Option<usize> {
        let holds = |i: usize| {
            let (min, max) = self.boxes[i];
            matches!(self.bodies[i], Body::Glass { .. })
                && (0..3).all(|k| p.to_array()[k] >= min.to_array()[k] && p.to_array()[k] <= max.to_array()[k])
                && self.rays[i].holds(p) == Some(true)
        };
        first.filter(|&i| holds(i)).or_else(|| (0..self.bodies.len()).find(|&i| Some(i) != first && holds(i)))
    }

    fn index(&self, glass: Option<usize>) -> f64 {
        match glass.map(|i| self.bodies[i]) {
            Some(Body::Glass { n }) => n,
            _ => self.outside,
        }
    }
}

/// Whether the ray from `o` along `d` comes within `reach` of a box.
fn passes((min, max): (Point3, Point3), o: Point3, d: Vec3, reach: f64) -> bool {
    let (mut near, mut far) = (0.0_f64, reach);
    for k in 0..3 {
        let (o, d, min, max) = (o.to_array()[k], d.to_array()[k], min.to_array()[k], max.to_array()[k]);
        if d.abs() < 1e-15 {
            if o < min || o > max {
                return false;
            }
            continue;
        }
        let (a, b) = ((min - o) / d, (max - o) / d);
        near = near.max(a.min(b));
        far = far.min(a.max(b));
    }
    near <= far
}

pub fn trace(solids: &[&Brep], ask: &Ask) -> Result<Vec<Traced>, String> {
    if ask.bodies.len() != solids.len() {
        return Err("each solid needs saying what it is to light".into());
    }
    let mut scene = Scene { rays: Vec::new(), boxes: Vec::new(), bodies: &ask.bodies, outside: ask.outside };
    for solid in solids {
        scene.rays.push(Rays::new(solid).map_err(|e| e.to_string())?);
        let bounds = measure::bbox(solid);
        let pad = Vec3::new(1e-6, 1e-6, 1e-6);
        scene.boxes.push((bounds.min - pad, bounds.max + pad));
    }
    let far = scene.boxes.iter().fold(1.0_f64, |far, (min, max)| {
        far.max(min.to_array().iter().chain(max.to_array().iter()).fold(0.0_f64, |m, c| m.max(c.abs())))
    }) * 8.0
        + ask.rays.iter().flat_map(|r| r[..3].iter()).fold(0.0_f64, |m, c| m.max(c.abs())) * 2.0;
    let detector = match &ask.detector {
        Some(d) => {
            let n = Vec3::from_array(d.n).unit().ok_or("the detector needs a direction to face")?;
            let x = Vec3::from_array(d.x);
            let x = (x - n * x.dot(n)).unit().ok_or("the detector's width runs along the way it faces")?;
            Some((Point3::from_array(d.o), n, x, n.cross(x), d.half))
        }
        None => None,
    };

    let mut out = Vec::with_capacity(ask.rays.len());
    for ray in &ask.rays {
        let mut o = Point3::new(ray[0], ray[1], ray[2]);
        let Some(mut d) = Vec3::new(ray[3], ray[4], ray[5]).unit() else {
            return Err("a ray needs a direction".into());
        };
        let mut glass = scene.glass_at(o, None);
        let mut traced =
            Traced { path: vec![o.to_array()], end: "lost", body: None, weight: 1.0, at: None, dir: d.to_array(), length: 0.0 };
        for _ in 0..ask.bounces {
            // Whatever is met first, of every solid's faces.
            let mut nearest: Option<(usize, springrep::rays::Hit)> = None;
            for (i, rays) in scene.rays.iter().enumerate() {
                let reach = nearest.map_or(far, |(_, hit)| hit.t);
                if !passes(scene.boxes[i], o, d, reach) {
                    continue;
                }
                let hits = rays.cast(o, d, (LEAVING, reach)).map_err(|e| e.to_string())?;
                if let Some(hit) = hits.into_iter().find(|hit| hit.t > LEAVING && hit.t < reach) {
                    nearest = Some((i, hit));
                }
            }
            // The detector, if the ray reaches it before anything else.
            if let Some((middle, n, x, y, half)) = detector {
                let along = d.dot(n);
                let t = if along.abs() > 1e-12 { (middle - o).dot(n) / along } else { -1.0 };
                if t > LEAVING && nearest.is_none_or(|(_, hit)| t < hit.t) {
                    let p = o + d * t;
                    let at = [(p - middle).dot(x), (p - middle).dot(y)];
                    if half.is_none_or(|half| at[0].abs() <= half[0] && at[1].abs() <= half[1]) {
                        traced.length += scene.index(glass) * t;
                        traced.path.push(p.to_array());
                        traced.at = Some(at);
                        traced.end = "detector";
                        break;
                    }
                }
            }
            let Some((body, hit)) = nearest else {
                let reach = if ask.reach > 0.0 { ask.reach } else { far / 8.0 };
                traced.path.push((o + d * reach).to_array());
                traced.end = "escaped";
                break;
            };
            traced.length += scene.index(glass) * hit.t;
            traced.path.push(hit.point.to_array());
            // The face's normal, turned to meet the ray.
            let normal = ask.aspheres.iter().find_map(|face| face.normal(hit.point, hit.normal)).unwrap_or(hit.normal);
            let facing = if d.dot(normal) < 0.0 { normal } else { -normal };
            let mirrored = d - facing * (2.0 * d.dot(facing));
            o = hit.point;
            let coated = ask
                .mirrors
                .get(body)
                .and_then(|faces| faces.iter().find(|(face, _)| *face == hit.face.index() + 1))
                .map(|&(_, reflectance)| Body::Mirror { reflectance });
            match coated.unwrap_or(scene.bodies[body]) {
                Body::Stop => {
                    traced.end = "stopped";
                    traced.body = Some(body);
                    break;
                }
                Body::Mirror { reflectance } => {
                    traced.weight *= reflectance;
                    d = mirrored;
                }
                Body::Glass { .. } => {
                    // What is past the surface: this glass, going in; going out, whatever glass
                    // stands against it, or what is outside.
                    let entering = d.dot(hit.normal) < 0.0;
                    let next = scene.glass_at(o + d * BEYOND, if entering { Some(body) } else { None });
                    let (from, to) = (scene.index(glass), scene.index(next));
                    let ratio = from / to;
                    let cos_in = -d.dot(facing);
                    let under = 1.0 - ratio * ratio * (1.0 - cos_in * cos_in);
                    if under < 0.0 {
                        // Too shallow to get out: all of it turns back.
                        d = mirrored;
                    } else {
                        let cos_out = under.sqrt();
                        let across = (from * cos_in - to * cos_out) / (from * cos_in + to * cos_out);
                        let along = (from * cos_out - to * cos_in) / (from * cos_out + to * cos_in);
                        traced.weight *= 1.0 - (across * across + along * along) / 2.0;
                        d = (d * ratio + facing * (ratio * cos_in - cos_out)).unit().unwrap_or(d);
                        glass = next;
                    }
                }
            }
        }
        traced.dir = d.to_array();
        out.push(traced);
    }
    Ok(out)
}
