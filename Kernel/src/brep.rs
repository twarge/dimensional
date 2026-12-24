// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! OpenCascade's BREP text, the form FreeCAD stores each object's shape in, turned into STEP.
//!
//! The kernel reads STEP and nothing of OpenCascade's, and the two say the same things: faces
//! on surfaces, bounded by loops of edges on curves, between vertices. So a stored shape is read
//! here only as far as its exact geometry and how it is joined, and written out again as the
//! STEP the kernel's reader already takes. What a BREP file carries besides — curves in each
//! surface's own parameters, the mesh it was last drawn with — is passed over.
//!
//! The format, as `BRepTools_ShapeSet` writes it, in versions 1 to 3: locations, 2D curves, 3D
//! curves, polygons, surfaces, triangulations, then every shape from the vertices up, each
//! listing the shapes it is made of by how far back from the end of the list they stand.

use std::collections::HashMap;

type Result<T> = std::result::Result<T, String>;
type V = [f64; 3];
/// A placement as three rows of four: a rotation and, in the last column, a move.
type M = [[f64; 4]; 3];

const IDENTITY: M = [[1.0, 0.0, 0.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0]];

fn compose(a: &M, b: &M) -> M {
    let mut out = [[0.0; 4]; 3];
    for i in 0..3 {
        for j in 0..4 {
            out[i][j] = (0..3).map(|k| a[i][k] * b[k][j]).sum::<f64>() + if j == 3 { a[i][3] } else { 0.0 };
        }
    }
    out
}

fn turned(m: &M, d: V) -> V {
    std::array::from_fn(|i| m[i][0] * d[0] + m[i][1] * d[1] + m[i][2] * d[2])
}

fn placed(m: &M, p: V) -> V {
    let d = turned(m, p);
    [d[0] + m[0][3], d[1] + m[1][3], d[2] + m[2][3]]
}

fn cross(a: V, b: V) -> V {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}

fn dot(a: V, b: V) -> f64 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn determinant(m: &M) -> f64 {
    dot([m[0][0], m[1][0], m[2][0]], cross([m[0][1], m[1][1], m[2][1]], [m[0][2], m[1][2], m[2][2]]))
}

/// The inverse of a placement that turns and moves without stretching.
fn inverse(m: &M) -> M {
    let mut out = [[0.0; 4]; 3];
    for i in 0..3 {
        for j in 0..3 {
            out[i][j] = m[j][i];
        }
    }
    let back = turned(&out, [m[0][3], m[1][3], m[2][3]]);
    for i in 0..3 {
        out[i][3] = -back[i];
    }
    out
}

/// A placement as something to look shapes up by: two uses of a shape are one shape where they
/// stand in the same place.
fn key(m: &M) -> [i64; 12] {
    std::array::from_fn(|i| (m[i / 4][i % 4] * 1e6).round() as i64)
}

/// A spline's knots, each with how many times it counts.
type Knots = Vec<(f64, usize)>;

#[derive(Clone)]
enum Curve {
    Line { p: V, d: V },
    /// A circle (2), ellipse (3), parabola (4) or hyperbola (5) in the plane of `x` and `y`.
    Conic { kind: u32, p: V, x: V, y: V, a: f64, b: f64 },
    Spline { degree: usize, rational: bool, periodic: bool, poles: Vec<[f64; 4]>, knots: Knots },
    Unread(&'static str),
}

/// A curve drawn in a surface's own two parameters: where an edge runs on a face, which is
/// what tells the two sides of a seam apart.
enum Flat {
    Line { p: [f64; 2], d: [f64; 2] },
    Conic { kind: u32, p: [f64; 2], x: [f64; 2], y: [f64; 2], a: f64, b: f64 },
    Spline { degree: usize, periodic: bool, poles: Vec<[f64; 3]>, knots: Knots },
    Unread,
}

impl Flat {
    fn at(&self, t: f64) -> Option<[f64; 2]> {
        let on = |p: &[f64; 2], x: &[f64; 2], y: &[f64; 2], a: f64, b: f64| [p[0] + a * x[0] + b * y[0], p[1] + a * x[1] + b * y[1]];
        Some(match self {
            Flat::Line { p, d } => [p[0] + t * d[0], p[1] + t * d[1]],
            Flat::Conic { kind, p, x, y, a, b } => match kind {
                2 => on(p, x, y, a * t.cos(), a * t.sin()),
                3 => on(p, x, y, a * t.cos(), b * t.sin()),
                4 => on(p, x, y, t * t / (4.0 * a), t),
                _ => on(p, x, y, a * t.cosh(), b * t.sinh()),
            },
            Flat::Spline { degree, periodic, poles, knots } => {
                let (knots, order) = if *periodic {
                    unwound(*degree, knots, poles.len()).ok()?
                } else {
                    (knots.clone(), (0..poles.len()).collect())
                };
                let flat: Vec<f64> = knots.iter().flat_map(|k| std::iter::repeat_n(k.0, k.1)).collect();
                let (degree, count) = (*degree, order.len());
                if flat.len() != count + degree + 1 || count <= degree {
                    return None;
                }
                let (low, high) = (flat[degree], flat[count]);
                let t = if *periodic && high > low { low + (t - low).rem_euclid(high - low) } else { t.clamp(low, high) };
                let span = (degree..count).rev().find(|&k| flat[k] <= t && flat[k] < flat[k + 1]).unwrap_or(degree);
                let mut d: Vec<[f64; 3]> = (0..=degree)
                    .map(|j| {
                        let pole = poles[order[span - degree + j]];
                        [pole[0] * pole[2], pole[1] * pole[2], pole[2]]
                    })
                    .collect();
                for r in 1..=degree {
                    for j in (r..=degree).rev() {
                        let i = span - degree + j;
                        let width = flat[i + degree - r + 1] - flat[i];
                        let share = if width > 0.0 { (t - flat[i]) / width } else { 0.0 };
                        d[j] = std::array::from_fn(|c| (1.0 - share) * d[j - 1][c] + share * d[j][c]);
                    }
                }
                [d[degree][0] / d[degree][2], d[degree][1] / d[degree][2]]
            }
            Flat::Unread => return None,
        })
    }
}

/// An edge as one face has it: the curve in that face's surface, the curve its other side
/// runs along where the surface closes on it, and the parameters it runs between.
#[derive(Clone, Copy)]
struct OnSurface {
    surface: usize,
    curve: usize,
    other: Option<usize>,
    first: f64,
    last: f64,
}

#[derive(Clone)]
enum Surface {
    /// A plane (1), cylinder (2), cone (3), sphere (4) or torus (5).
    Simple { kind: u32, p: V, n: V, x: V, y: V, a: f64, b: f64 },
    Extrusion { d: V, curve: Curve },
    Revolution { p: V, d: V, curve: Curve },
    Spline {
        degrees: [usize; 2],
        rational: bool,
        periodic: [bool; 2],
        /// How many poles each way; they are stored a row along v at a time.
        counts: [usize; 2],
        poles: Vec<[f64; 4]>,
        knots: [Knots; 2],
    },
    Offset { distance: f64, basis: Box<Surface> },
}

/// A use of one shape by another: which way round, which shape, and where.
#[derive(Clone, Copy)]
struct Sub {
    way: u8,
    shape: usize,
    location: usize,
}

enum Kind {
    Vertex(V),
    /// The curve it runs along, where that is, and whether it is a point drawn out for the
    /// sake of a surface's parameters: the pole of a sphere, the tip of a cone.
    /// `span` is the stretch of the curve's own parameter the edge runs over.
    Edge { curve: Option<(usize, usize)>, span: [f64; 2], degenerate: bool, flat: Vec<OnSurface> },
    Wire,
    Face { surface: usize, location: usize },
    Shell,
    Solid,
    Group,
}

struct Shape {
    kind: Kind,
    subs: Vec<Sub>,
}

struct Reader<'a> {
    tokens: Vec<&'a str>,
    at: usize,
}

impl<'a> Reader<'a> {
    fn next(&mut self) -> Result<&'a str> {
        let token = self.tokens.get(self.at).copied().ok_or("the shape file ends early")?;
        self.at += 1;
        Ok(token)
    }

    fn peek(&self) -> Option<&'a str> {
        self.tokens.get(self.at).copied()
    }

    fn real(&mut self) -> Result<f64> {
        let token = self.next()?;
        token.parse::<f64>().map_err(|_| format!("the shape file has `{token}` where a number belongs"))
    }

    fn count(&mut self) -> Result<usize> {
        let token = self.next()?;
        token.parse::<usize>().map_err(|_| format!("the shape file has `{token}` where a count belongs"))
    }

    fn flag(&mut self) -> Result<bool> {
        Ok(self.count()? != 0)
    }

    /// A count that may have a continuity written after it, as `4CN` or `4 CN`.
    fn count_then_continuity(&mut self) -> Result<usize> {
        let token = self.next()?;
        let digits = token.find(|c: char| !c.is_ascii_digit()).unwrap_or(token.len());
        if digits == token.len() && self.peek().is_some_and(|next| next.starts_with(['C', 'G'])) {
            self.next()?;
        }
        token[..digits].parse::<usize>().map_err(|_| format!("the shape file has `{token}` where a count belongs"))
    }

    fn vector(&mut self) -> Result<V> {
        Ok([self.real()?, self.real()?, self.real()?])
    }

    /// The section headed `name`, wherever it starts from here, and how many things it holds.
    fn section(&mut self, name: &str) -> Result<usize> {
        while self.next()? != name {}
        self.count()
    }

    fn knots(&mut self, count: usize) -> Result<Knots> {
        (0..count).map(|_| Ok((self.real()?, self.count()?))).collect()
    }

    fn pole(&mut self, rational: bool) -> Result<[f64; 4]> {
        let p = self.vector()?;
        let weight = if rational { self.real()? } else { 1.0 };
        Ok([p[0], p[1], p[2], weight])
    }

    fn pair(&mut self) -> Result<[f64; 2]> {
        Ok([self.real()?, self.real()?])
    }

    fn flat(&mut self) -> Result<Flat> {
        let kind = self.count()? as u32;
        let pole = |reader: &mut Self, rational: bool| -> Result<[f64; 3]> {
            let p = reader.pair()?;
            Ok([p[0], p[1], if rational { reader.real()? } else { 1.0 }])
        };
        Ok(match kind {
            1 => Flat::Line { p: self.pair()?, d: self.pair()? },
            2..=5 => {
                let (p, x, y) = (self.pair()?, self.pair()?, self.pair()?);
                let a = self.real()?;
                let b = if kind == 3 || kind == 5 { self.real()? } else { 0.0 };
                Flat::Conic { kind, p, x, y, a, b }
            }
            6 => {
                let rational = self.flag()?;
                let degree = self.count()?;
                let poles = (0..=degree).map(|_| pole(self, rational)).collect::<Result<_>>()?;
                Flat::Spline { degree, periodic: false, poles, knots: vec![(0.0, degree + 1), (1.0, degree + 1)] }
            }
            7 => {
                let (rational, periodic) = (self.flag()?, self.flag()?);
                let (degree, poles, knots) = (self.count()?, self.count()?, self.count()?);
                let poles = (0..poles).map(|_| pole(self, rational)).collect::<Result<_>>()?;
                Flat::Spline { degree, periodic, poles, knots: self.knots(knots)? }
            }
            8 => {
                self.pair()?;
                self.flat()?
            }
            9 => {
                self.real()?;
                self.flat()?;
                Flat::Unread
            }
            other => return Err(format!("the shape file has a flat curve of a kind ({other}) this does not know")),
        })
    }

    fn curve(&mut self) -> Result<Curve> {
        let kind = self.count()? as u32;
        Ok(match kind {
            1 => Curve::Line { p: self.vector()?, d: self.vector()? },
            2..=5 => {
                let p = self.vector()?;
                let _normal = self.vector()?;
                let (x, y) = (self.vector()?, self.vector()?);
                let a = self.real()?;
                let b = if kind == 3 || kind == 5 { self.real()? } else { 0.0 };
                Curve::Conic { kind, p, x, y, a, b }
            }
            6 => {
                let rational = self.flag()?;
                let degree = self.count()?;
                let poles = (0..=degree).map(|_| self.pole(rational)).collect::<Result<_>>()?;
                let knots = vec![(0.0, degree + 1), (1.0, degree + 1)];
                Curve::Spline { degree, rational, periodic: false, poles, knots }
            }
            7 => {
                let (rational, periodic) = (self.flag()?, self.flag()?);
                let (degree, poles, knots) = (self.count()?, self.count()?, self.count()?);
                let poles = (0..poles).map(|_| self.pole(rational)).collect::<Result<_>>()?;
                Curve::Spline { degree, rational, periodic, poles, knots: self.knots(knots)? }
            }
            8 => {
                self.real()?;
                self.real()?;
                self.curve()?
            }
            9 => {
                self.real()?;
                self.vector()?;
                self.curve()?;
                Curve::Unread("a curve set off from another")
            }
            other => return Err(format!("the shape file has a curve of a kind ({other}) this does not know")),
        })
    }

    fn surface(&mut self) -> Result<Surface> {
        let kind = self.count()? as u32;
        Ok(match kind {
            1..=5 => {
                let p = self.vector()?;
                let (n, x, y) = (self.vector()?, self.vector()?, self.vector()?);
                let a = if kind == 1 { 0.0 } else { self.real()? };
                let b = if kind == 3 || kind == 5 { self.real()? } else { 0.0 };
                Surface::Simple { kind, p, n, x, y, a, b }
            }
            6 => Surface::Extrusion { d: self.vector()?, curve: self.curve()? },
            7 => Surface::Revolution { p: self.vector()?, d: self.vector()?, curve: self.curve()? },
            8 => {
                let rational = [self.flag()?, self.flag()?];
                let degrees = [self.count()?, self.count()?];
                let rational = rational[0] || rational[1];
                let counts = [degrees[0] + 1, degrees[1] + 1];
                let poles = (0..counts[0] * counts[1]).map(|_| self.pole(rational)).collect::<Result<_>>()?;
                let knots = degrees.map(|d| vec![(0.0, d + 1), (1.0, d + 1)]);
                Surface::Spline { degrees, rational, periodic: [false; 2], counts, poles, knots }
            }
            9 => {
                let rational = [self.flag()?, self.flag()?];
                let periodic = [self.flag()?, self.flag()?];
                let degrees = [self.count()?, self.count()?];
                let counts = [self.count()?, self.count()?];
                let knots = [self.count()?, self.count()?];
                let rational = rational[0] || rational[1];
                let poles = (0..counts[0] * counts[1]).map(|_| self.pole(rational)).collect::<Result<_>>()?;
                let knots = [self.knots(knots[0])?, self.knots(knots[1])?];
                Surface::Spline { degrees, rational, periodic, counts, poles, knots }
            }
            10 => {
                for _ in 0..4 {
                    self.real()?;
                }
                self.surface()?
            }
            11 => Surface::Offset { distance: self.real()?, basis: Box::new(self.surface()?) },
            other => return Err(format!("the shape file has a surface of a kind ({other}) this does not know")),
        })
    }

    fn locations(&mut self) -> Result<Vec<M>> {
        let count = self.section("Locations")?;
        // Location 0 is no move at all; the file counts its own from 1.
        let mut all = vec![IDENTITY];
        for _ in 0..count {
            let made = match self.count()? {
                1 => {
                    let mut m = [[0.0; 4]; 3];
                    for row in &mut m {
                        for value in row.iter_mut() {
                            *value = self.real()?;
                        }
                    }
                    m
                }
                2 => {
                    // Others, each some number of times over (or back). The one applied first
                    // to a point is written first: OpenCascade reads `a b` as b∘a, each new
                    // one going outside what is already there.
                    let mut m = IDENTITY;
                    loop {
                        let index = self.count()?;
                        if index == 0 {
                            break;
                        }
                        let power: i64 = self.next()?.parse().map_err(|_| "a location's power is not a number")?;
                        let step = *all.get(index).ok_or("a location names one that is not there")?;
                        let step = if power < 0 { inverse(&step) } else { step };
                        for _ in 0..power.unsigned_abs() {
                            m = compose(&step, &m);
                        }
                    }
                    m
                }
                other => return Err(format!("the shape file has a location of a kind ({other}) this does not know")),
            };
            all.push(made);
        }
        Ok(all)
    }

    fn shape(&mut self, version: u32) -> Result<Shape> {
        let kind = match self.next()? {
            "Ve" => {
                self.real()?;
                let point = self.vector()?;
                // Where it sits on curves and surfaces, which the point already says.
                loop {
                    self.real()?;
                    let form = self.count()?;
                    match form {
                        0 => break,
                        1 => {
                            self.count()?;
                        }
                        2 => {
                            self.count()?;
                            self.count()?;
                        }
                        3 => {
                            self.real()?;
                            self.count()?;
                        }
                        other => return Err(format!("a vertex is placed in a way ({other}) this does not know")),
                    }
                    self.count()?;
                }
                Kind::Vertex(point)
            }
            "Ed" => {
                self.real()?;
                self.flag()?;
                self.flag()?;
                let degenerate = self.flag()?;
                let mut curve = None;
                let mut span = [0.0, 0.0];
                let mut flat = Vec::new();
                loop {
                    match self.count()? {
                        0 => break,
                        1 => {
                            let (index, location) = (self.count()?, self.count()?);
                            let (first, last) = (self.real()?, self.real()?);
                            // Curve 0 is none: an edge that knows only its surfaces.
                            if index > 0 && curve.is_none() {
                                curve = Some((index - 1, location));
                                span = [first, last];
                            }
                        }
                        form @ (2 | 3) => {
                            let on = self.count()?;
                            let other = if form == 3 { Some(self.count_then_continuity()?) } else { None };
                            let surface = self.count()?;
                            self.count()?;
                            let (first, last) = (self.real()?, self.real()?);
                            if on > 0 && surface > 0 && other != Some(0) {
                                flat.push(OnSurface {
                                    surface: surface - 1,
                                    curve: on - 1,
                                    other: other.map(|o| o - 1),
                                    first,
                                    last,
                                });
                            }
                            if version == 2 {
                                for _ in 0..4 {
                                    self.real()?;
                                }
                            }
                        }
                        4 => {
                            // A continuity, then two surfaces and where each is.
                            let token = self.next()?;
                            if token.len() > 2 {
                                self.at -= 1;
                                self.tokens[self.at] = &token[2..];
                            }
                            for _ in 0..4 {
                                self.count()?;
                            }
                        }
                        5 => {
                            self.count()?;
                            self.count()?;
                        }
                        form @ (6 | 7) => {
                            self.count()?;
                            if form == 7 {
                                self.count_then_continuity()?;
                            }
                            self.count()?;
                            self.count()?;
                        }
                        other => return Err(format!("an edge is drawn in a way ({other}) this does not know")),
                    }
                }
                Kind::Edge { curve, span, degenerate, flat }
            }
            "Wi" => Kind::Wire,
            "Fa" => {
                self.flag()?;
                self.real()?;
                let (surface, location) = (self.count()?, self.count()?);
                if self.peek() == Some("2") {
                    self.next()?;
                    self.count()?;
                }
                if surface == 0 {
                    return Err("a face has no surface".into());
                }
                Kind::Face { surface: surface - 1, location }
            }
            "Sh" => Kind::Shell,
            "So" => Kind::Solid,
            "CS" | "Co" => Kind::Group,
            other => return Err(format!("the shape file has `{other}` where a shape begins")),
        };
        // What is true of it (closed, checked, …), then what it is made of.
        self.next()?;
        let mut subs = Vec::new();
        loop {
            let token = self.next()?;
            if token == "*" {
                break;
            }
            let way = token.as_bytes()[0];
            let shape = token[1..].parse::<usize>().map_err(|_| format!("the shape file has `{token}` where a part of a shape belongs"))?;
            subs.push(Sub { way, shape, location: self.count()? });
        }
        Ok(Shape { kind, subs })
    }
}

/// A periodic spline as one that is not: its knots carried on past each end and its poles
/// round again, which draws the same curve between the same two parameters.
fn unwound(degree: usize, knots: &Knots, count: usize) -> Result<(Knots, Vec<usize>)> {
    let (Some(first), Some(last)) = (knots.first(), knots.last()) else {
        return Err("a spline has no knots".into());
    };
    let period = last.0 - first.0;
    let flat: Vec<f64> = knots[..knots.len() - 1].iter().flat_map(|k| std::iter::repeat_n(k.0, k.1)).collect();
    if flat.len() != count || first.1 > degree + 1 {
        return Err("a periodic spline's knots do not match its poles".into());
    }
    let n = count as i64;
    let extra = (degree + 1 - first.1) as i64;
    let mut out: Knots = Vec::new();
    for j in -extra..n + first.1 as i64 + extra {
        let value = flat[j.rem_euclid(n) as usize] + period * j.div_euclid(n) as f64;
        match out.last_mut() {
            Some(last) if (last.0 - value).abs() <= 1e-12 * period.abs().max(1.0) => last.1 += 1,
            _ => out.push((value, 1)),
        }
    }
    let poles = count + degree + 1 - first.1;
    Ok((out, (0..poles).map(|i| i % count).collect()))
}

/// The STEP being written: each line is an instance, numbered from 1 in the order made.
struct Step<'a> {
    lines: Vec<String>,
    locations: &'a [M],
    curves: &'a [Curve],
    flats: &'a [Flat],
    surfaces: &'a [Surface],
    shapes: &'a [Shape],
    made_surfaces: HashMap<(usize, [i64; 12]), (usize, bool)>,
    made_edges: HashMap<(usize, [i64; 12]), Edge>,
    made_vertices: HashMap<(usize, [i64; 12]), usize>,
}

#[derive(Clone, Copy)]
struct Edge {
    id: usize,
    start: usize,
    end: usize,
}

fn real(x: f64) -> String {
    if x == x.trunc() && x.abs() < 1e15 {
        return format!("{x:.1}");
    }
    let text = format!("{x:?}");
    match text.split_once('e') {
        Some((mantissa, exponent)) if mantissa.contains('.') => format!("{mantissa}E{exponent}"),
        Some((mantissa, exponent)) => format!("{mantissa}.0E{exponent}"),
        None => text,
    }
}

fn list<T>(items: impl IntoIterator<Item = T>, each: impl Fn(T) -> String) -> String {
    format!("({})", items.into_iter().map(each).collect::<Vec<_>>().join(","))
}

fn reference(id: usize) -> String {
    format!("#{id}")
}

impl Step<'_> {
    fn add(&mut self, body: String) -> usize {
        self.lines.push(body);
        self.lines.len()
    }

    fn location(&self, index: usize) -> Result<&M> {
        self.locations.get(index).ok_or_else(|| "a shape is placed by a location that is not there".into())
    }

    fn point(&mut self, p: V) -> usize {
        self.add(format!("CARTESIAN_POINT('',({},{},{}))", real(p[0]), real(p[1]), real(p[2])))
    }

    fn direction(&mut self, d: V) -> usize {
        let length = dot(d, d).sqrt();
        let d = if length > 0.0 { d.map(|c| c / length) } else { [0.0, 0.0, 1.0] };
        self.add(format!("DIRECTION('',({},{},{}))", real(d[0]), real(d[1]), real(d[2])))
    }

    fn vector(&mut self, d: V) -> usize {
        let d = self.direction(d);
        self.add(format!("VECTOR('',#{d},1.0)"))
    }

    fn frame(&mut self, p: V, axis: V, along: V) -> usize {
        let (p, axis, along) = (self.point(p), self.direction(axis), self.direction(along));
        self.add(format!("AXIS2_PLACEMENT_3D('',#{p},#{axis},#{along})"))
    }

    fn knots(knots: &Knots) -> String {
        format!("{},{}", list(knots, |k| k.1.to_string()), list(knots, |k| real(k.0)))
    }

    fn curve(&mut self, curve: &Curve, m: &M) -> Result<usize> {
        Ok(match curve {
            Curve::Line { p, d } => {
                let (p, d) = (self.point(placed(m, *p)), self.vector(turned(m, *d)));
                self.add(format!("LINE('',#{p},#{d})"))
            }
            Curve::Conic { kind, p, x, y, a, b } => {
                // Its own two axes say which way round it runs, wherever it was turned to.
                let (x, y) = (turned(m, *x), turned(m, *y));
                let frame = self.frame(placed(m, *p), cross(x, y), x);
                match kind {
                    2 => self.add(format!("CIRCLE('',#{frame},{})", real(*a))),
                    3 => self.add(format!("ELLIPSE('',#{frame},{},{})", real(*a), real(*b))),
                    4 => self.add(format!("PARABOLA('',#{frame},{})", real(*a))),
                    _ => self.add(format!("HYPERBOLA('',#{frame},{},{})", real(*a), real(*b))),
                }
            }
            Curve::Spline { degree, rational, periodic, poles, knots } => {
                let (knots, order) = if *periodic {
                    unwound(*degree, knots, poles.len())?
                } else {
                    (knots.clone(), (0..poles.len()).collect())
                };
                let points: Vec<usize> = order.iter().map(|&i| self.point(placed(m, [poles[i][0], poles[i][1], poles[i][2]]))).collect();
                let points = list(&points, |p| reference(*p));
                let knots = Self::knots(&knots);
                if *rational {
                    let weights = list(&order, |&i| real(poles[i][3]));
                    self.add(format!(
                        "( BOUNDED_CURVE() B_SPLINE_CURVE({degree},{points},.UNSPECIFIED.,.F.,.F.) \
                         B_SPLINE_CURVE_WITH_KNOTS({knots},.UNSPECIFIED.) CURVE() GEOMETRIC_REPRESENTATION_ITEM() \
                         RATIONAL_B_SPLINE_CURVE({weights}) REPRESENTATION_ITEM('') )"
                    ))
                } else {
                    self.add(format!(
                        "B_SPLINE_CURVE_WITH_KNOTS('',{degree},{points},.UNSPECIFIED.,.F.,.F.,{knots},.UNSPECIFIED.)"
                    ))
                }
            }
            Curve::Unread(what) => return Err(format!("the shape has {what}, which is not read")),
        })
    }

    /// The surface as STEP has it, and whether STEP's side of it is the other one from
    /// OpenCascade's: a cylinder's outside is always outwards in STEP, and in OpenCascade it
    /// is whichever its three axes make it.
    fn surface(&mut self, surface: &Surface, m: &M) -> Result<(usize, bool)> {
        Ok(match surface {
            Surface::Simple { kind, p, n, x, y, a, b } => {
                let (p, n, x, y) = (placed(m, *p), turned(m, *n), turned(m, *x), turned(m, *y));
                let left = dot(n, cross(x, y)) < 0.0;
                match kind {
                    1 => {
                        let frame = self.frame(p, cross(x, y), x);
                        (self.add(format!("PLANE('',#{frame})")), false)
                    }
                    3 => {
                        // One that narrows along its axis is one that widens along the other way.
                        let frame = if *b < 0.0 { self.frame(p, n.map(|c| -c), x) } else { self.frame(p, n, x) };
                        (self.add(format!("CONICAL_SURFACE('',#{frame},{},{})", real(*a), real(b.abs()))), left)
                    }
                    _ => {
                        let frame = self.frame(p, n, x);
                        let id = match kind {
                            2 => self.add(format!("CYLINDRICAL_SURFACE('',#{frame},{})", real(*a))),
                            4 => self.add(format!("SPHERICAL_SURFACE('',#{frame},{})", real(*a))),
                            _ => self.add(format!("TOROIDAL_SURFACE('',#{frame},{},{})", real(*a), real(*b))),
                        };
                        (id, left)
                    }
                }
            }
            Surface::Extrusion { d, curve } => {
                let (curve, d) = (self.curve(curve, m)?, self.vector(turned(m, *d)));
                (self.add(format!("SURFACE_OF_LINEAR_EXTRUSION('',#{curve},#{d})")), false)
            }
            Surface::Revolution { p, d, curve } => {
                let curve = self.curve(curve, m)?;
                let (p, d) = (self.point(placed(m, *p)), self.direction(turned(m, *d)));
                let axis = self.add(format!("AXIS1_PLACEMENT('',#{p},#{d})"));
                (self.add(format!("SURFACE_OF_REVOLUTION('',#{curve},#{axis})")), false)
            }
            Surface::Spline { degrees, rational, periodic, counts, poles, knots } => {
                let mut wound = Vec::new();
                for way in 0..2 {
                    wound.push(if periodic[way] {
                        unwound(degrees[way], &knots[way], counts[way])?
                    } else {
                        (knots[way].clone(), (0..counts[way]).collect())
                    });
                }
                let mut rows = Vec::new();
                let mut weights = Vec::new();
                for &i in &wound[0].1 {
                    let mut row = Vec::new();
                    let mut weight = Vec::new();
                    for &j in &wound[1].1 {
                        let pole = poles[i * counts[1] + j];
                        row.push(self.point(placed(m, [pole[0], pole[1], pole[2]])));
                        weight.push(pole[3]);
                    }
                    rows.push(list(&row, |p| reference(*p)));
                    weights.push(list(&weight, |w| real(*w)));
                }
                let points = format!("({})", rows.join(","));
                let knots = format!(
                    "{},{},{},{}",
                    list(&wound[0].0, |k| k.1.to_string()),
                    list(&wound[1].0, |k| k.1.to_string()),
                    list(&wound[0].0, |k| real(k.0)),
                    list(&wound[1].0, |k| real(k.0)),
                );
                let (u, v) = (degrees[0], degrees[1]);
                let id = if *rational {
                    self.add(format!(
                        "( BOUNDED_SURFACE() B_SPLINE_SURFACE({u},{v},{points},.UNSPECIFIED.,.F.,.F.,.F.) \
                         B_SPLINE_SURFACE_WITH_KNOTS({knots},.UNSPECIFIED.) GEOMETRIC_REPRESENTATION_ITEM() \
                         RATIONAL_B_SPLINE_SURFACE(({})) REPRESENTATION_ITEM('') SURFACE() )",
                        weights.join(",")
                    ))
                } else {
                    self.add(format!(
                        "B_SPLINE_SURFACE_WITH_KNOTS('',{u},{v},{points},.UNSPECIFIED.,.F.,.F.,.F.,{knots},.UNSPECIFIED.)"
                    ))
                };
                (id, false)
            }
            Surface::Offset { distance, basis } => {
                let (basis, other) = self.surface(basis, m)?;
                let distance = if other != (determinant(m) < 0.0) { -distance } else { *distance };
                (self.add(format!("OFFSET_SURFACE('',#{basis},{},.F.)", real(distance))), other)
            }
        })
    }

    fn vertex(&mut self, shape: usize, m: &M) -> Result<usize> {
        if let Some(&made) = self.made_vertices.get(&(shape, key(m))) {
            return Ok(made);
        }
        let Kind::Vertex(point) = self.shapes[shape].kind else {
            return Err("an edge ends on something that is not a vertex".into());
        };
        let point = self.point(placed(m, point));
        let id = self.add(format!("VERTEX_POINT('',#{point})"));
        self.made_vertices.insert((shape, key(m)), id);
        Ok(id)
    }

    /// The edge, or nothing for one that is only a point.
    fn edge(&mut self, shape: usize, m: &M) -> Result<Option<Edge>> {
        if let Some(&made) = self.made_edges.get(&(shape, key(m))) {
            return Ok(Some(made));
        }
        let Kind::Edge { curve, degenerate, .. } = self.shapes[shape].kind else {
            return Err("a wire is made of something that is not an edge".into());
        };
        let Some((curve, location)) = curve.filter(|_| !degenerate) else {
            return Ok(None);
        };
        let (mut start, mut end) = (None, None);
        for sub in self.shapes[shape].subs.clone() {
            let at = compose(m, self.location(sub.location)?);
            match sub.way {
                b'+' => start = Some(self.vertex(sub.shape, &at)?),
                b'-' => end = Some(self.vertex(sub.shape, &at)?),
                _ => {}
            }
        }
        let (Some(start), Some(end)) = (start, end) else {
            return Err("an edge has no end, which is not read".into());
        };
        let at = compose(m, self.location(location)?);
        let curve = self.curves.get(curve).ok_or("an edge runs along a curve that is not there")?.clone();
        let curve = self.curve(&curve, &at)?;
        let made = Edge { id: self.add(format!("EDGE_CURVE('',#{start},#{end},#{curve},.T.)")), start, end };
        self.made_edges.insert((shape, key(m)), made);
        Ok(Some(made))
    }

    /// One bound of a face: the wire's edges in the order they join up.
    /// Where a use of an edge starts and ends in its face's own parameters.
    fn span(&self, edge: usize, surface: usize, along: bool) -> Option<[[f64; 2]; 2]> {
        let Kind::Edge { flat, .. } = &self.shapes[edge].kind else { return None };
        let on = flat.iter().find(|on| on.surface == surface)?;
        // Where the surface closes on the edge, each way along it has its own side.
        let curve = self.flats.get(if along { on.curve } else { on.other.unwrap_or(on.curve) })?;
        let (first, last) = (curve.at(on.first)?, curve.at(on.last)?);
        Some(if along { [first, last] } else { [last, first] })
    }

    fn bound(
        &mut self, wire: usize, m: &M, backwards: bool, surface: usize, facing: bool,
    ) -> Result<Option<usize>> {
        let sphere = matches!(self.surfaces[surface], Surface::Simple { kind: 4, .. });
        // Each use as the edge, whether it runs its own way, and where it starts and ends.
        let mut uses: Vec<(usize, bool, usize, usize)> = Vec::new();
        let mut spans: Vec<Option<[[f64; 2]; 2]>> = Vec::new();
        for sub in self.shapes[wire].subs.clone() {
            if sub.way != b'+' && sub.way != b'-' {
                continue;
            }
            let at = compose(m, self.location(sub.location)?);
            let Some(edge) = self.edge(sub.shape, &at)? else { continue };
            let along = (sub.way == b'+') != backwards;
            uses.push(if along { (edge.id, true, edge.start, edge.end) } else { (edge.id, false, edge.end, edge.start) });
            spans.push(self.span(sub.shape, surface, along));
        }
        if uses.is_empty() {
            return Ok(None);
        }
        let flag = if facing { ".T." } else { ".F." };
        // A whole sphere is bounded by its one seam there and back, which closes on a pole.
        if sphere && uses.len() == 2 && uses[0].0 == uses[1].0 {
            let pole = uses[0].2;
            let lap = self.add(format!("VERTEX_LOOP('',#{pole})"));
            return Ok(Some(self.add(format!("FACE_BOUND('',#{lap},{flag})"))));
        }
        let mut order = vec![0];
        let mut used = vec![false; uses.len()];
        used[0] = true;
        while order.len() < uses.len() {
            let last = *order.last().unwrap();
            // What comes next starts where this ended: at its vertex and, where two do, as a
            // seam's two sides do, the one nearest in the surface's parameters.
            let far = |i: usize| match (spans[last], spans[i]) {
                (Some(a), Some(b)) => (a[1][0] - b[0][0]).hypot(a[1][1] - b[0][1]),
                _ => f64::from(uses[i].0 == uses[last].0),
            };
            let next = (1..uses.len())
                .map(|step| (last + step) % uses.len())
                .filter(|&i| !used[i] && uses[i].2 == uses[last].3)
                .min_by(|&a, &b| far(a).total_cmp(&far(b)))
                .or_else(|| (0..uses.len()).find(|&i| !used[i]))
                .unwrap();
            used[next] = true;
            order.push(next);
        }
        let mut oriented = Vec::new();
        for i in order {
            let (edge, along, ..) = uses[i];
            oriented.push(self.add(format!("ORIENTED_EDGE('',*,*,#{edge},{})", if along { ".T." } else { ".F." })));
        }
        let lap = self.add(format!("EDGE_LOOP('',{})", list(&oriented, |e| reference(*e))));
        Ok(Some(self.add(format!("FACE_BOUND('',#{lap},{flag})"))))
    }

    fn face(&mut self, shape: usize, m: &M, reversed: bool) -> Result<usize> {
        let Kind::Face { surface, location } = self.shapes[shape].kind else {
            return Err("a shell is made of something that is not a face".into());
        };
        let at = compose(m, self.location(location)?);
        let (id, other) = match self.made_surfaces.get(&(surface, key(&at))) {
            Some(&made) => made,
            None => {
                let read = self.surfaces.get(surface).ok_or("a face lies on a surface that is not there")?.clone();
                let made = self.surface(&read, &at)?;
                self.made_surfaces.insert((surface, key(&at)), made);
                made
            }
        };
        let mut bounds = Vec::new();
        for sub in self.shapes[shape].subs.clone() {
            if !matches!(self.shapes[sub.shape].kind, Kind::Wire) || (sub.way != b'+' && sub.way != b'-') {
                continue;
            }
            let at = compose(m, self.location(sub.location)?);
            // The wires go round the surface's own side; STEP's go round the face's.
            if let Some(bound) = self.bound(sub.shape, &at, sub.way == b'-', surface, !reversed)? {
                bounds.push(bound);
            }
        }
        if bounds.is_empty() {
            return Err("a face has no edges, which is not read".into());
        }
        let same = if reversed == other { ".T." } else { ".F." };
        Ok(self.add(format!("ADVANCED_FACE('',{},#{id},{same})", list(&bounds, |b| reference(*b)))))
    }

    fn solid(&mut self, shape: usize, m: &M) -> Result<Option<usize>> {
        let mut shells = Vec::new();
        for sub in self.shapes[shape].subs.clone() {
            if !matches!(self.shapes[sub.shape].kind, Kind::Shell) {
                continue;
            }
            let at = compose(m, self.location(sub.location)?);
            let mut faces = Vec::new();
            for face in self.shapes[sub.shape].subs.clone() {
                if face.way != b'+' && face.way != b'-' {
                    continue;
                }
                let at = compose(&at, self.location(face.location)?);
                faces.push(self.face(face.shape, &at, (face.way == b'-') != (sub.way == b'-'))?);
            }
            if !faces.is_empty() {
                shells.push(self.add(format!("CLOSED_SHELL('',{})", list(&faces, |f| reference(*f)))));
            }
        }
        let Some((&outer, voids)) = shells.split_first() else {
            return Ok(None);
        };
        if voids.is_empty() {
            return Ok(Some(self.add(format!("MANIFOLD_SOLID_BREP('',#{outer})"))));
        }
        let voids: Vec<usize> =
            voids.iter().map(|&shell| self.add(format!("ORIENTED_CLOSED_SHELL('',*,#{shell},.F.)"))).collect();
        Ok(Some(self.add(format!("BREP_WITH_VOIDS('',#{outer},{})", list(&voids, |v| reference(*v))))))
    }

    /// Every solid under `shape`, each where the groups it is in put it.
    fn solids(&mut self, shape: usize, m: &M, into: &mut Vec<usize>, depth: usize) -> Result<()> {
        if depth > 64 {
            return Err("the shape is nested too deep to be one".into());
        }
        match self.shapes[shape].kind {
            Kind::Solid => into.extend(self.solid(shape, m)?),
            Kind::Group => {
                for sub in self.shapes[shape].subs.clone() {
                    let at = compose(m, self.location(sub.location)?);
                    self.solids(sub.shape, &at, into, depth + 1)?;
                }
            }
            _ => {}
        }
        Ok(())
    }
}

/// A shape file as read: everything it lists, and which shape is the whole.
struct File {
    locations: Vec<M>,
    flats: Vec<Flat>,
    curves: Vec<Curve>,
    surfaces: Vec<Surface>,
    shapes: Vec<Shape>,
    root: usize,
    root_location: usize,
}

impl File {
    fn read(text: &str) -> Result<File> {
        let tokens: Vec<&str> = text.split_ascii_whitespace().collect();
        let start = tokens
            .windows(2)
            .position(|pair| pair == ["CASCADE", "Topology"])
            .ok_or("this is not an OpenCascade shape file")?;
        let version = tokens
            .get(start + 2)
            .and_then(|token| token.trim_start_matches('V').trim_end_matches(',').parse::<u32>().ok())
            .filter(|version| (1..=3).contains(version))
            .ok_or("the shape file is of a version this does not read")?;
        let mut reader = Reader { tokens, at: start + 3 };

        let locations = reader.locations()?;
        let count = reader.section("Curve2ds")?;
        let flats = (0..count).map(|_| reader.flat()).collect::<Result<Vec<_>>>()?;
        let count = reader.section("Curves")?;
        let curves = (0..count).map(|_| reader.curve()).collect::<Result<Vec<_>>>()?;
        reader.section("Polygon3D")?;
        reader.section("PolygonOnTriangulations")?;
        let count = reader.section("Surfaces")?;
        let surfaces = (0..count).map(|_| reader.surface()).collect::<Result<Vec<_>>>()?;
        reader.section("Triangulations")?;
        let count = reader.section("TShapes")?;
        let mut shapes = (0..count).map(|_| reader.shape(version)).collect::<Result<Vec<_>>>()?;
        // A shape names its parts by how far back from the end of the list they stand.
        for shape in &mut shapes {
            for sub in &mut shape.subs {
                sub.shape = count.checked_sub(sub.shape).filter(|_| sub.shape > 0).ok_or("a shape names a part that is not there")?;
            }
        }
        let root = reader.next()?;
        let root = root[1..].parse::<usize>().ok().and_then(|i| count.checked_sub(i)).ok_or("the shape file names no shape")?;
        let root_location = reader.count()?;
        Ok(File { locations, flats, curves, surfaces, shapes, root, root_location })
    }
}

/// Where the part of a stored shape that FreeCAD calls `element` is: for `Edge4` the two points
/// the edge runs between, from the one it starts at; for `Face4` every corner of the face; for
/// `Vertex4` the corner itself.
///
/// FreeCAD counts a shape's corners, its edges and its faces from 1 in the order OpenCascade comes to them
/// going down through the shape, each counted once however many times it is used, and that is
/// the order they stand in here. `whole` is [`to_step`]'s `placed`.
pub fn element(text: &str, element: &str, whole: bool) -> Result<Vec<V>> {
    let digits = element.find(|c: char| c.is_ascii_digit()).unwrap_or(element.len());
    let (what, number) = element.split_at(digits);
    let wanted = number.parse::<usize>().ok().filter(|&n| n > 0).ok_or_else(|| format!("`{element}` names no part of a shape"))?;
    let (edge, vertex) = match what {
        "Edge" => (true, false),
        "Face" => (false, false),
        "Vertex" => (false, true),
        _ => return Err(format!("`{element}` is not a corner, an edge or a face")),
    };
    let file = File::read(text)?;
    let location = |index: usize| file.locations.get(index).ok_or("a shape is placed by a location that is not there");
    let at = if whole { *location(file.root_location)? } else { IDENTITY };

    // Down through the shape, each part before the next, stopping at what is counted.
    let mut seen = std::collections::HashSet::new();
    let mut found = None;
    let mut left = vec![(file.root, at)];
    while let Some((shape, m)) = left.pop() {
        let is = match file.shapes[shape].kind {
            Kind::Vertex(_) => vertex,
            Kind::Edge { .. } => edge,
            Kind::Face { .. } => !edge && !vertex,
            _ => false,
        };
        if is {
            if seen.insert((shape, key(&m))) && seen.len() == wanted {
                found = Some((shape, m));
                break;
            }
            continue;
        }
        if left.len() > 1 << 20 {
            return Err("the shape is nested too deep to be one".into());
        }
        for sub in file.shapes[shape].subs.iter().rev() {
            left.push((sub.shape, compose(&m, location(sub.location)?)));
        }
    }
    let (shape, m) = found.ok_or_else(|| format!("the shape has no {element}"))?;

    // Its corners: for an edge the one it leaves first.
    let mut points: Vec<V> = Vec::new();
    let mut left = vec![(shape, m, b'+')];
    while let Some((shape, m, way)) = left.pop() {
        if let Kind::Vertex(point) = file.shapes[shape].kind {
            let point = placed(&m, point);
            let known = points.iter().any(|p| (0..3).all(|k| (p[k] - point[k]).abs() < 1e-7));
            if edge && way == b'-' {
                points.push(point);
            } else if edge {
                points.insert(0, point);
            } else if !known {
                points.push(point);
            }
            continue;
        }
        for sub in file.shapes[shape].subs.iter().rev() {
            left.push((sub.shape, compose(&m, location(sub.location)?), sub.way));
        }
    }
    Ok(points)
}

/// The solids of an OpenCascade BREP file as a STEP file, in millimeters as FreeCAD keeps them.
///
/// A shape may be placed as a whole, apart from where its parts are placed within it; FreeCAD
/// keeps an object's own Placement there. `placed` says whether to put the solids where that
/// says or leave them where they were made.
pub fn to_step(text: &str, name: &str, placed: bool) -> Result<String> {
    let File { locations, flats, curves, surfaces, shapes, root, root_location } = File::read(text)?;

    let mut step = Step {
        lines: Vec::new(),
        locations: &locations,
        curves: &curves,
        flats: &flats,
        surfaces: &surfaces,
        shapes: &shapes,
        made_surfaces: HashMap::new(),
        made_edges: HashMap::new(),
        made_vertices: HashMap::new(),
    };
    let mut solids = Vec::new();
    let at = if placed { *step.location(root_location)? } else { IDENTITY };
    step.solids(root, &at, &mut solids, 0)?;
    if solids.is_empty() {
        return Err("the shape has no solid".into());
    }

    let length = step.add("( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) )".into());
    let angle = step.add("( NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.) )".into());
    let solid_angle = step.add("( NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT() )".into());
    let closeness = step.add(format!(
        "UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.0E-7),#{length},'distance_accuracy_value','')"
    ));
    let context = step.add(format!(
        "( GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#{closeness})) \
         GLOBAL_UNIT_ASSIGNED_CONTEXT((#{length},#{angle},#{solid_angle})) REPRESENTATION_CONTEXT('','') )"
    ));
    step.add(format!("ADVANCED_BREP_SHAPE_REPRESENTATION('',{},#{context})", list(&solids, |s| reference(*s))));

    let name: String = name.chars().filter(|c| c.is_ascii() && !c.is_ascii_control() && *c != '\'' && *c != '\\').collect();
    let mut out = format!(
        "ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION((''),'2;1');\nFILE_NAME('{name}','',(''),(''),'','Dimensional','');\n\
         FILE_SCHEMA(('AUTOMOTIVE_DESIGN'));\nENDSEC;\nDATA;\n"
    );
    for (index, line) in step.lines.iter().enumerate() {
        out.push_str(&format!("#{} = {line};\n", index + 1));
    }
    out.push_str("ENDSEC;\nEND-ISO-10303-21;\n");
    Ok(out)
}

/// An edge of a stored shape, as far as finding it again on another solid needs: the curve it
/// runs along, where that is one this evaluates, and the stretch of the curve it covers.
pub struct StoredEdge {
    span: [f64; 2],
    curve: Option<Curve>,
    at: M,
}

/// A point of a spline that is not periodic, by de Boor's steps.
fn spline_point(degree: usize, poles: &[[f64; 4]], knots: &Knots, t: f64) -> Option<V> {
    let flat: Vec<f64> = knots.iter().flat_map(|&(k, times)| std::iter::repeat_n(k, times)).collect();
    if poles.is_empty() || flat.len() != poles.len() + degree + 1 {
        return None;
    }
    let t = t.clamp(flat[degree], flat[poles.len()]);
    let mut span = degree;
    while span + 1 < poles.len() && flat[span + 1] <= t {
        span += 1;
    }
    // In four coordinates, so that a weighted pole counts by its weight.
    let mut d: Vec<[f64; 4]> = (0..=degree)
        .map(|j| {
            let p = poles[span - degree + j];
            [p[0] * p[3], p[1] * p[3], p[2] * p[3], p[3]]
        })
        .collect();
    for r in 1..=degree {
        for j in (r..=degree).rev() {
            let i = span - degree + j;
            let width = flat[i + degree + 1 - r] - flat[i];
            let a = if width.abs() < 1e-300 { 0.0 } else { (t - flat[i]) / width };
            for k in 0..4 {
                d[j][k] = (1.0 - a) * d[j - 1][k] + a * d[j][k];
            }
        }
    }
    let p = d[degree];
    (p[3].abs() > 1e-300).then(|| [p[0] / p[3], p[1] / p[3], p[2] / p[3]])
}

impl StoredEdge {
    /// Where the edge's curve is at `t`, for the curves this evaluates: a line, a circle, an
    /// ellipse and a spline.
    fn point(&self, t: f64) -> Option<V> {
        let p = match self.curve.as_ref()? {
            Curve::Line { p, d } => [p[0] + t * d[0], p[1] + t * d[1], p[2] + t * d[2]],
            Curve::Conic { kind: kind @ (2 | 3), p, x, y, a, b } => {
                let b = if *kind == 2 { *a } else { *b };
                let (c, s) = (a * t.cos(), b * t.sin());
                [p[0] + c * x[0] + s * y[0], p[1] + c * x[1] + s * y[1], p[2] + c * x[2] + s * y[2]]
            }
            Curve::Spline { degree, periodic, poles, knots, .. } => {
                if *periodic {
                    let (knots, order) = unwound(*degree, knots, poles.len()).ok()?;
                    let poles: Vec<[f64; 4]> = order.iter().map(|&i| poles[i]).collect();
                    spline_point(*degree, &poles, &knots, t)?
                } else {
                    spline_point(*degree, poles, knots, t)?
                }
            }
            _ => return None,
        };
        Some(placed(&self.at, p))
    }

    /// How far `p` is from the edge, whose points along it are `line`: from the nearest of
    /// those, the nearest point of the curve between its neighbors is closed in on.
    pub fn distance(&self, line: &[V], p: V) -> f64 {
        let apart = |q: V| (0..3).map(|k| (q[k] - p[k]).powi(2)).sum::<f64>().sqrt();
        let Some((nearest, _)) = line.iter().map(|&q| apart(q)).enumerate().min_by(|a, b| a.1.total_cmp(&b.1)) else {
            return f64::INFINITY;
        };
        let pieces = (line.len() - 1).max(1) as f64;
        let t = |i: usize| self.span[0] + (self.span[1] - self.span[0]) * i as f64 / pieces;
        let (mut low, mut high) = (t(nearest.saturating_sub(1)), t((nearest + 1).min(line.len() - 1)));
        let at = |t: f64| self.point(t).map_or(f64::INFINITY, apart);
        for _ in 0..60 {
            let (a, b) = (low + (high - low) / 3.0, high - (high - low) / 3.0);
            if at(a) < at(b) {
                high = b;
            } else {
                low = a;
            }
        }
        at(0.5 * (low + high))
    }

    /// The edge as points along it, `pieces` chords from end to end, or nothing where its curve
    /// is not one this evaluates.
    pub fn polyline(&self, pieces: usize) -> Option<Vec<V>> {
        (0..=pieces)
            .map(|i| self.point(self.span[0] + (self.span[1] - self.span[0]) * i as f64 / pieces as f64))
            .collect()
    }
}

/// The edges of an OpenCascade BREP file's shape in the order OpenCascade counts them, which is
/// what FreeCAD's `Edge17` means: each edge once, where going through the shape and everything
/// in it, depth first, first comes to it. An edge that is only a point is counted and comes back
/// as nothing. `whole` is [`to_step`]'s `placed`: whether they are where the shape is put as a
/// whole, or where it was made.
pub fn edges(text: &str, whole: bool) -> Result<Vec<Option<StoredEdge>>> {
    let file = File::read(text)?;
    let mut seen = HashMap::new();
    let mut out = Vec::new();
    let at = if whole {
        *file.locations.get(file.root_location).ok_or("a shape is placed by a location that is not there")?
    } else {
        IDENTITY
    };
    // Each shape still to go through, with where it is; the last pushed is gone through first.
    let mut pending = vec![(file.root, at, 0usize)];
    while let Some((shape, m, depth)) = pending.pop() {
        if depth > 64 {
            return Err("the shape is nested too deep to be one".into());
        }
        let this = file.shapes.get(shape).ok_or("a shape names a part that is not there")?;
        let Kind::Edge { curve, span, degenerate, .. } = &this.kind else {
            if !matches!(this.kind, Kind::Vertex(_)) {
                for sub in this.subs.iter().rev() {
                    let at = file.locations.get(sub.location).ok_or("a shape is placed by a location that is not there")?;
                    pending.push((sub.shape, compose(&m, at), depth + 1));
                }
            }
            continue;
        };
        if seen.insert((shape, key(&m)), ()).is_some() {
            continue;
        }
        out.push(match curve.filter(|_| !degenerate) {
            Some((curve, location)) => Some(StoredEdge {
                span: *span,
                curve: file.curves.get(curve).cloned(),
                at: compose(&m, file.locations.get(location).ok_or("an edge's curve is placed by a location that is not there")?),
            }),
            None => None,
        });
    }
    Ok(out)
}

/// The faces each edge of a stored shape bounds, by FreeCAD's numbers: at index 3, for `Edge4`,
/// the numbers of the faces it lies on, lowest first. OpenCascade's first face of an edge, which
/// FreeCAD measures a chamfer's first distance on, is the lowest.
///
/// Edges and faces are counted as [`element`] and [`edges`] count them: going down through the
/// shape, each once however many times it is used.
pub fn edge_faces(text: &str) -> Result<Vec<Vec<usize>>> {
    let file = File::read(text)?;
    let location = |index: usize| file.locations.get(index).ok_or("a shape is placed by a location that is not there");
    let mut numbered = HashMap::new();
    let mut faces = std::collections::HashSet::new();
    let mut out: Vec<Vec<usize>> = Vec::new();
    // Each shape still to go through, with where it is and the face it is on (0 for none); the
    // last pushed is gone through first.
    let mut pending = vec![(file.root, IDENTITY, 0usize, 0usize)];
    while let Some((shape, m, depth, face)) = pending.pop() {
        if depth > 64 {
            return Err("the shape is nested too deep to be one".into());
        }
        let this = file.shapes.get(shape).ok_or("a shape names a part that is not there")?;
        let face = match this.kind {
            Kind::Vertex(_) => continue,
            Kind::Edge { .. } => {
                let number = *numbered.entry((shape, key(&m))).or_insert_with(|| {
                    out.push(Vec::new());
                    out.len() - 1
                });
                if face > 0 && !out[number].contains(&face) {
                    out[number].push(face);
                }
                continue;
            }
            Kind::Face { .. } => {
                if !faces.insert((shape, key(&m))) {
                    continue;
                }
                faces.len()
            }
            _ => face,
        };
        for sub in this.subs.iter().rev() {
            pending.push((sub.shape, compose(&m, location(sub.location)?), depth + 1, face));
        }
    }
    for list in &mut out {
        list.sort_unstable();
    }
    Ok(out)
}
