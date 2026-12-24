// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Sketch constraint solving, by gcs.
//!
//! The sketch arrives as the app keeps it — pieces of geometry addressed by
//! position, and constraints in FreeCAD's vocabulary naming a piece and one
//! of its points — and leaves the same way, moved to where the constraints
//! hold. Nothing of gcs's own shows through: its entities, its constraint
//! kinds and its drags stay in this file, so another solver could stand
//! here without the app noticing.

use std::collections::HashMap;

use gcs::constraint::Constraint as Rule;
use gcs::expression::Function;
use gcs::{EntityId, Expr, PointRef, Sketch, SolveOptions, Spline};
use serde::{Deserialize, Serialize};

use crate::equation::{self, Equation, Form, Func, Node, Shape, share_of};
use crate::sketch::Poles;

type Outcome<T> = Result<T, String>;

/// One piece of sketch geometry. An arc runs counter-clockwise from `start`
/// to `end`, both angles in radians.
#[derive(Deserialize, Serialize, Clone, Debug)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Piece {
    Line { a: [f64; 2], b: [f64; 2] },
    Circle { c: [f64; 2], r: f64 },
    Arc { c: [f64; 2], r: f64, start: f64, end: f64 },
    Point { p: [f64; 2] },
    /// The smooth curve through `p`. Its two ends are points like any
    /// other; the points between keep their places relative to them.
    Spline {
        p: Vec<[f64; 2]>,
        #[serde(default)]
        closed: bool,
    },
    /// A B-spline by its poles `p` and their weights `w`, as FreeCAD says
    /// one (see `sketch::Poles`). Its poles are points like any other and
    /// its weights numbers: a weight is held where it is unless a circle's
    /// radius is tied to it. Its knots stay as they are.
    Bspline {
        p: Vec<[f64; 2]>,
        w: Vec<f64>,
        degree: usize,
        knots: Vec<f64>,
        mults: Vec<usize>,
        #[serde(default)]
        periodic: bool,
    },
    /// Something the solver does not move: kept so positions stay aligned.
    Other,
}

impl Piece {
    /// A B-spline's poles and knots, as the kernel reads them.
    fn poles(&self) -> Option<Poles> {
        match self {
            Piece::Bspline { p, w, degree, knots, mults, periodic } => Some(Poles {
                degree: *degree,
                poles: p.clone(),
                weights: w.clone(),
                knots: knots.clone(),
                mults: mults.clone(),
                periodic: *periodic,
            }),
            _ => None,
        }
    }
}

/// A piece, or one of its points. `g` is -1 for the X axis and -2 for the Y
/// axis, whose start is the origin; `p` is 0 for the curve itself, then
/// start, end, center, and on a B-spline its pole `i` and the leg from pole
/// `i` to the next.
#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Element {
    pub g: i64,
    #[serde(default)]
    pub p: u8,
    #[serde(default)]
    pub i: usize,
}

#[derive(Deserialize, Clone, Debug)]
pub struct ConstraintSpec {
    /// FreeCAD's name for the kind: "Coincident", "Distance".
    pub kind: String,
    pub first: Element,
    #[serde(default)]
    pub second: Option<Element>,
    #[serde(default)]
    pub third: Option<Element>,
    /// Millimeters, or radians for an angle.
    #[serde(default)]
    pub value: Option<f64>,
    /// A reference dimension measures and constrains nothing.
    #[serde(default = "yes")]
    pub driving: bool,
    /// What an "Equation" holds its curve to.
    #[serde(default)]
    pub equation: Option<EquationSpec>,
    /// A "Distance" from a point to a line measured across the line, as a
    /// centerline: from the point to its mirror, twice as far as from the
    /// line. Dimensional's own.
    #[serde(default)]
    pub centerline: bool,
}

/// An equation a curve is held to: `y = a*x^2 + c`, and its parameters'
/// values, which the solve starts from and gives back.
#[derive(Deserialize, Clone, Debug)]
pub struct EquationSpec {
    pub text: String,
    #[serde(default)]
    pub params: Vec<ParamSpec>,
    /// Start the parameters from those that bring the equation nearest the
    /// curve's points as they are, rather than from their values.
    #[serde(default)]
    pub fit: bool,
    /// For a curve in t, where along t its start and its end are: worked
    /// out like the parameters, or held. Their names say nothing. Left
    /// out, they are found from the curve's points, as `fit` finds the
    /// parameters.
    #[serde(default)]
    pub ends: Vec<ParamSpec>,
}

#[derive(Deserialize, Clone, Debug)]
pub struct ParamSpec {
    pub name: String,
    pub value: f64,
    /// Held at `value` rather than worked out.
    #[serde(default)]
    pub held: bool,
}

fn yes() -> bool {
    true
}

/// A point the user is dragging: where it should start the solve from.
#[derive(Deserialize, Clone, Copy, Debug)]
pub struct Move {
    pub g: i64,
    pub p: u8,
    /// Which pole, for one.
    #[serde(default)]
    pub i: usize,
    pub to: [f64; 2],
}

#[derive(Deserialize, Debug)]
pub struct Problem {
    pub geometry: Vec<Piece>,
    #[serde(default)]
    pub constraints: Vec<ConstraintSpec>,
    #[serde(default)]
    pub moves: Vec<Move>,
    /// Count the freedom left. Dearer than the solve itself, so a drag leaves
    /// it out.
    #[serde(default)]
    pub analyze: bool,
    /// Solve nothing: only lay out the curves equations hold, from where
    /// their ends and parameters already are.
    #[serde(default)]
    pub shapes_only: bool,
}

#[derive(Serialize, Debug, Default)]
pub struct Solution {
    pub geometry: Vec<Piece>,
    pub converged: bool,
    /// Degrees of freedom left, when asked for and countable.
    pub dof: Option<usize>,
    /// Constraints that could not all hold together, by position.
    pub conflicting: Vec<usize>,
    /// Constraints this solver has no equivalent for, or that name something
    /// they cannot constrain. They were left out of the solve.
    pub unsupported: Vec<usize>,
    /// Pieces with freedom left, by position.
    pub free: Vec<usize>,
    /// Each equation's parameters as solved, and the curve it holds.
    pub equations: Vec<Fitted>,
}

/// An "Equation" constraint after the solve.
#[derive(Serialize, Debug, Default)]
pub struct Fitted {
    /// Its position among the constraints.
    pub constraint: usize,
    /// Its parameters' values, in the order they were given.
    pub values: Vec<f64>,
    /// The curve between its ends, where it can be laid out.
    pub shape: Option<Shape>,
    /// Why there is none, or why the equation could not be read.
    pub problem: Option<String>,
    /// For a curve in t, where along t its start and its end are.
    pub ends: Option<[f64; 2]>,
}

/// What stands for one piece in the solver.
#[derive(Clone)]
enum Ent {
    Line(EntityId),
    Circle(EntityId),
    Arc(EntityId),
    Point(EntityId),
    /// An open spline's two ends.
    Spline(EntityId, EntityId),
    /// A B-spline's poles, and its curve where it has one that can be laid
    /// out. Its weights are the curve's own and not the solver's to find,
    /// but for one that a circle's radius is tied to, which is a variable
    /// (see "BSplineControlPoint"). A clamped one starts on its first pole
    /// and ends on its last.
    Bspline { poles: Vec<PointRef>, curve: Option<EntityId>, weights: Vec<Option<EntityId>>, clamped: bool, periodic: bool },
    Other,
}

struct Builder<'a> {
    sketch: Sketch,
    ents: Vec<Ent>,
    /// For each entity, the piece it belongs to; none for the ones that only
    /// hold the sketch together.
    owner: Vec<Option<usize>>,
    /// For each rule, the constraint it came from.
    source: Vec<Option<usize>>,
    origin: EntityId,
    x_axis: EntityId,
    y_axis: EntityId,
    /// The legs of B-splines that something names, as lines between poles.
    legs: HashMap<(i64, usize), EntityId>,
    /// Points on a B-spline's inner knots, by piece: the curve's piece and
    /// the knot. The solver keeps such a point on the curve by the weights
    /// the curve came with; where a circle has changed one, it is put back
    /// on its knot after (see `read`).
    on_knots: Vec<(usize, usize, f64)>,
    /// The pieces as they came.
    geometry: &'a [Piece],
    /// The equations curves are held to.
    held: Vec<Held>,
    /// Functions of an unknown, each held to its tangent and moved on.
    tangents: Vec<Tangent>,
}

/// An equation a curve is held to, as the solve has it.
struct Held {
    /// The "Equation" constraint's position.
    constraint: usize,
    /// The curve's position.
    curve: usize,
    equation: Equation,
    /// Its parameters' variables, in `equation.params`' order.
    params: Vec<EntityId>,
    /// For a curve in t, its start's and its end's t variables.
    ends: Option<[EntityId; 2]>,
    /// Where the solve started them.
    start: Numbers,
}

/// An equation's numbers: its parameters, and for a curve in t where along
/// t its ends are. Those the solve started from say where the curve was,
/// for the points between its ends to stay as far along it.
#[derive(Clone)]
struct Numbers {
    params: Vec<f64>,
    ends: Option<[f64; 2]>,
}

/// A function of one unknown that the solver's own expressions do not have:
/// `exp(u)`, `u^1.5`. It is held to its tangent where `u` is, and the sketch
/// solved again from where that left it, with the tangent moved there, until
/// the two agree (see `settle`).
struct Tangent {
    curve: OneWay,
    input: Expr,
    output: EntityId,
    /// The rule that holds `output` to the tangent.
    rule: usize,
}

/// A function of one number.
#[derive(Clone, Copy, Debug)]
enum OneWay {
    Func(Func),
    Power(f64),
}

impl OneWay {
    fn at(self, u: f64) -> (f64, f64) {
        match self {
            OneWay::Func(f) => f.at(u),
            OneWay::Power(e) => (u.powf(e), e * u.powf(e - 1.0)),
        }
    }
}

/// `f` as the solver's expressions have it, where they do.
fn function(f: Func) -> Option<Function> {
    Some(match f {
        Func::Sin => Function::Sin,
        Func::Cos => Function::Cos,
        Func::Tan => Function::Tan,
        Func::Asin => Function::Asin,
        Func::Acos => Function::Acos,
        Func::Atan => Function::Atan,
        Func::Sqrt => Function::Sqrt,
        _ => return None,
    })
}

/// A pole or a knot by its number, which a constraint carries as its value.
fn numbered(value: f64) -> Option<usize> {
    (value >= 0.0 && value.fract() == 0.0).then_some(value as usize)
}

const START: u8 = 1;
const END: u8 = 2;
const CENTER: u8 = 3;
const POLE: u8 = 4;
const LEG: u8 = 5;

impl Element {
    /// Whether it names a point rather than a curve: a leg is a line.
    fn is_point(&self) -> bool {
        self.p != 0 && self.p != LEG
    }

    /// The curve a point belongs to, as an element naming the curve.
    fn curve(self) -> Element {
        if self.p == LEG { self } else { Element { g: self.g, p: 0, i: 0 } }
    }
}

impl<'a> Builder<'a> {
    /// Notes the piece `id` stands for, or stands for a part of.
    fn own(&mut self, id: EntityId, piece: Option<usize>) -> EntityId {
        if self.owner.len() <= id {
            self.owner.resize(id + 1, None);
        }
        self.owner[id] = piece;
        id
    }

    /// Adds a rule, from the constraint `source`. None where the solver
    /// cannot take it.
    fn require(&mut self, rule: Rule, source: Option<usize>) -> Option<usize> {
        let slot = self.sketch.try_add_constraint(rule).ok()?;
        if self.source.len() <= slot {
            self.source.resize(slot + 1, None);
        }
        self.source[slot] = source;
        Some(slot)
    }

    /// Adds a rule whose value is what `value` comes to.
    fn require_equal(&mut self, rule: Rule, value: Expr, source: Option<usize>) -> bool {
        self.require(rule, source).is_some_and(|slot| self.sketch.set_constraint_expression(slot, Some(value)))
    }

    fn variable(&mut self, value: f64, owner: Option<usize>) -> EntityId {
        let id = self.sketch.add_variable(value);
        self.own(id, owner)
    }

    fn value(&self, variable: EntityId) -> f64 {
        self.sketch.entity_params(variable)[0]
    }

    fn at(&self, point: PointRef) -> [f64; 2] {
        self.sketch.point_coords(point).to_array()
    }

    fn new(geometry: &'a [Piece]) -> Self {
        let mut sketch = Sketch::new();
        let origin = sketch.add_point(0.0, 0.0);
        let x_axis = sketch.add_line(0.0, 0.0, 1.0, 0.0);
        let y_axis = sketch.add_line(0.0, 0.0, 0.0, 1.0);
        for id in [origin, x_axis, y_axis] {
            sketch.fix_entity(id);
        }
        let mut b = Builder {
            sketch,
            ents: Vec::new(),
            owner: vec![None; 3],
            source: Vec::new(),
            origin,
            x_axis,
            y_axis,
            legs: HashMap::new(),
            on_knots: Vec::new(),
            geometry,
            held: Vec::new(),
            tangents: Vec::new(),
        };
        for (index, piece) in geometry.iter().enumerate() {
            let own = Some(index);
            let ent = match piece {
                Piece::Line { a, b: end } => {
                    let id = b.sketch.add_line(a[0], a[1], end[0], end[1]);
                    Ent::Line(b.own(id, own))
                }
                Piece::Circle { c, r } => {
                    let id = b.sketch.add_circle(c[0], c[1], *r);
                    Ent::Circle(b.own(id, own))
                }
                Piece::Arc { c, r, start, end } => {
                    let id = b.sketch.add_arc(c[0], c[1], *r, *start, *end);
                    Ent::Arc(b.own(id, own))
                }
                Piece::Point { p } => Ent::Point(b.point(*p, own)),
                Piece::Spline { p, closed: false } if p.len() >= 2 => {
                    Ent::Spline(b.point(p[0], own), b.point(p[p.len() - 1], own))
                }
                Piece::Spline { .. } | Piece::Other => Ent::Other,
                Piece::Bspline { .. } => b.bspline(index, piece),
            };
            b.ents.push(ent);
        }
        b
    }

    fn point(&mut self, at: [f64; 2], owner: Option<usize>) -> EntityId {
        let id = self.sketch.add_point(at[0], at[1]);
        self.own(id, owner)
    }

    fn bspline(&mut self, index: usize, piece: &Piece) -> Ent {
        let Piece::Bspline { p, degree, mults, periodic, .. } = piece else { return Ent::Other };
        let own = Some(index);
        let clamped = !periodic && mults.first() == Some(&(degree + 1)) && mults.last() == Some(&(degree + 1));
        let flat = piece.poles().and_then(|p| p.flat().ok()).filter(|f| f.weights.iter().all(|w| *w > 0.0));
        let (poles, curve) = match flat {
            Some(flat) => {
                let spline = Spline { degree: flat.degree, knots: flat.knots, weights: flat.weights };
                let points: Vec<glam::DVec2> = flat.poles.iter().map(|p| glam::DVec2::from_array(*p)).collect();
                let id = self.sketch.add_nurbs(spline, &points);
                self.own(id, own);
                let at = |index| PointRef::Control { spline: id, index };
                // A closed one's first poles come round again as its last.
                for i in p.len()..points.len() {
                    self.require(Rule::Coincident(at(i % p.len()), at(i)), None);
                }
                ((0..p.len()).map(at).collect(), Some(id))
            }
            // One that lays out no curve still has poles to hold.
            None => (p.iter().map(|p| PointRef::Point(self.point(*p, own))).collect(), None),
        };
        Ent::Bspline { poles, curve, weights: vec![None; p.len()], clamped, periodic: *periodic }
    }

    fn piece(&self, g: i64) -> Option<&Ent> {
        usize::try_from(g).ok().and_then(|g| self.ents.get(g))
    }

    /// The point an element names.
    fn point_of(&self, e: Element) -> Option<PointRef> {
        match (e.g, e.p) {
            (-1 | -2, START) => return Some(PointRef::Point(self.origin)),
            (-1, END) => return Some(PointRef::LineEnd(self.x_axis)),
            (-2, END) => return Some(PointRef::LineEnd(self.y_axis)),
            _ => {}
        }
        Some(match (self.piece(e.g)?, e.p) {
            (Ent::Line(l), START) => PointRef::LineStart(*l),
            (Ent::Line(l), END) => PointRef::LineEnd(*l),
            (Ent::Point(p) | Ent::Spline(p, _), START) | (Ent::Spline(_, p), END) => PointRef::Point(*p),
            (Ent::Arc(a), START) => PointRef::ArcStart(*a),
            (Ent::Arc(a), END) => PointRef::ArcEnd(*a),
            (Ent::Arc(a) | Ent::Circle(a), CENTER) => PointRef::Center(*a),
            (Ent::Bspline { poles, clamped: true, .. }, START) => *poles.first()?,
            (Ent::Bspline { poles, clamped: true, .. }, END) => *poles.last()?,
            (Ent::Bspline { poles, .. }, POLE) => *poles.get(e.i)?,
            _ => return None,
        })
    }

    /// The line an element names: a line of the sketch, one of its axes,
    /// or a leg of a B-spline's control polygon.
    fn line_of(&mut self, e: Element) -> Option<EntityId> {
        match (e.g, e.p) {
            (_, LEG) => self.leg(e.g, e.i),
            (-1, 0) => Some(self.x_axis),
            (-2, 0) => Some(self.y_axis),
            (g, 0) => match self.piece(g)? {
                Ent::Line(l) => Some(*l),
                _ => None,
            },
            _ => None,
        }
    }

    /// Leg `i` of the B-spline at `g`, from its pole to the next; on a
    /// periodic one the last runs back to the first. A line of its own, its
    /// ends on the poles.
    fn leg(&mut self, g: i64, i: usize) -> Option<EntityId> {
        if let Some(&leg) = self.legs.get(&(g, i)) {
            return Some(leg);
        }
        let Ent::Bspline { poles, periodic, .. } = self.piece(g)? else { return None };
        let n = poles.len();
        if n < 2 || i >= if *periodic { n } else { n - 1 } {
            return None;
        }
        let (a, b) = (poles[i], poles[(i + 1) % n]);
        let (from, to) = (self.at(a), self.at(b));
        let leg = self.sketch.add_line(from[0], from[1], to[0], to[1]);
        self.own(leg, usize::try_from(g).ok());
        self.require(Rule::Coincident(PointRef::LineStart(leg), a), None)?;
        self.require(Rule::Coincident(PointRef::LineEnd(leg), b), None)?;
        self.legs.insert((g, i), leg);
        Some(leg)
    }

    /// The circle an element names, an arc counting as the circle it is on.
    fn round_of(&self, e: Element) -> Option<EntityId> {
        match (self.piece(e.g)?, e.p) {
            (Ent::Circle(c) | Ent::Arc(c), 0) => Some(*c),
            _ => None,
        }
    }

    /// The end of a curve `e` names, as a point at which the curve has a
    /// direction: of a clamped B-spline the end of the leg there, which is
    /// the curve's tangent.
    fn end_of(&mut self, e: Element) -> Option<PointRef> {
        match (self.piece(e.g)?, e.p) {
            (Ent::Bspline { clamped: true, .. }, START) => self.leg(e.g, 0).map(PointRef::LineStart),
            (Ent::Bspline { clamped: true, poles, .. }, END) => {
                let last = poles.len().checked_sub(2)?;
                self.leg(e.g, last).map(PointRef::LineEnd)
            }
            (Ent::Line(_) | Ent::Arc(_), START | END) => self.point_of(e),
            _ => None,
        }
    }

    /// Which side of a line a point starts on, as gcs signs the distance:
    /// positive to the left.
    fn side(&self, point: PointRef, line: EntityId) -> f64 {
        let (a, b, p) = (self.at(PointRef::LineStart(line)), self.at(PointRef::LineEnd(line)), self.at(point));
        let cross = (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]);
        if cross >= 0.0 { 1.0 } else { -1.0 }
    }

    /// Translates one constraint. False where the solver has no equivalent,
    /// or it names something it cannot constrain.
    fn constrain(&mut self, index: usize, spec: &ConstraintSpec) -> bool {
        self.translate(index, spec).is_some()
    }

    fn translate(&mut self, index: usize, spec: &ConstraintSpec) -> Option<()> {
        let src = Some(index);
        let (first, second, third) = (spec.first, spec.second, spec.third);
        let value = spec.value.unwrap_or(0.0);
        let rule = match spec.kind.as_str() {
            "Coincident" => Rule::Coincident(self.point_of(first)?, self.point_of(second?)?),
            "PointOnObject" => {
                let point = self.point_of(first)?;
                return self.point_on(point, second?, src);
            }
            "Horizontal" | "Vertical" => match (second, spec.kind == "Horizontal") {
                (None, true) => Rule::Horizontal(self.line_of(first)?),
                (None, false) => Rule::Vertical(self.line_of(first)?),
                (Some(second), true) => Rule::HorizontalPoints(self.point_of(first)?, self.point_of(second)?),
                (Some(second), false) => Rule::VerticalPoints(self.point_of(first)?, self.point_of(second)?),
            },
            "Perpendicular" if first.is_point() || second.is_some_and(|s| s.is_point()) => {
                // Named by a point, the curves also meet there.
                let second = second?;
                if third.is_some() {
                    return None;
                }
                let at = self.point_of(if first.is_point() { first } else { second })?;
                let (a, b) = (first.curve(), second.curve());
                let square = match (self.line_of(a), self.round_of(a), self.line_of(b), self.round_of(b)) {
                    (Some(one), _, Some(other), _) => Rule::Perpendicular(one, other),
                    // A line square to a circle runs through its center.
                    (Some(line), _, _, Some(round)) | (_, Some(round), Some(line), _) => {
                        Rule::PointOnLine { point: PointRef::Center(round), line }
                    }
                    _ => return None,
                };
                self.require(square, src)?;
                match (first.is_point(), second.is_point()) {
                    (true, true) => Rule::Coincident(at, self.point_of(second)?),
                    (true, false) => return self.point_on(at, second, src),
                    _ => return self.point_on(at, first, src),
                }
            }
            "Parallel" => Rule::Parallel(self.line_of(first)?, self.line_of(second?)?),
            "Perpendicular" => Rule::Perpendicular(self.line_of(first)?, self.line_of(second?)?),
            "Tangent" => {
                let second = second?;
                if third.is_some() {
                    return None;
                }
                // Named by their ends, two curves meet there as well as
                // touching; named by one point, that point is on the other.
                match (first.is_point(), second.is_point()) {
                    (true, true) => {
                        let meet = Rule::Coincident(self.point_of(first)?, self.point_of(second)?);
                        let (a, b) = (self.end_of(first)?, self.end_of(second)?);
                        self.require(meet, src)?;
                        Rule::TangentAt { a, b }
                    }
                    (true, false) => return self.tangent_at(first, second, src),
                    (false, true) => return self.tangent_at(second, first, src),
                    (false, false) => self.tangent(first, second)?,
                }
            }
            "Equal" => {
                let second = second?;
                match (self.line_of(first), self.line_of(second)) {
                    (Some(a), Some(b)) => Rule::EqualLength(a, b),
                    _ => Rule::EqualRadius(self.round_of(first)?, self.round_of(second)?),
                }
            }
            "Symmetric" => {
                let (p1, p2, about) = (self.point_of(first)?, self.point_of(second?)?, third?);
                match self.line_of(about) {
                    Some(line) => Rule::Symmetric { p1, p2, line },
                    None => Rule::SymmetricPoint { p1, p2, about: self.point_of(about)? },
                }
            }
            "Block" => {
                match self.piece(first.g)?.clone() {
                    Ent::Line(id) | Ent::Circle(id) | Ent::Arc(id) | Ent::Point(id) => {
                        self.sketch.fix_entity(id);
                    }
                    Ent::Bspline { poles, .. } => {
                        for pole in poles {
                            self.sketch.fix_entity(pole.entity());
                        }
                    }
                    _ => return None,
                }
                return Some(());
            }
            "Distance" => match second {
                None => Rule::LineLength { line: self.line_of(first)?, length: value },
                Some(second) => {
                    let point = self.point_of(first)?;
                    match (self.point_of(second), self.line_of(second)) {
                        // No distance apart is no direction to go in.
                        (Some(other), _) if value == 0.0 => Rule::Coincident(point, other),
                        (Some(other), _) => Rule::point_distance(point, other, value),
                        // Across a centerline, from the point to its mirror:
                        // on its own side of the line at half that.
                        (_, Some(line)) => {
                            let gap = if spec.centerline { value / 2.0 } else { value };
                            Rule::PointLineDistance { point, line, distance: gap.abs() * self.side(point, line) }
                        }
                        _ => return None,
                    }
                }
            },
            "DistanceX" | "DistanceY" => {
                // FreeCAD measures from the first to the second; one point
                // alone is measured from the origin.
                let (from, to) = match (second, self.line_of(first)) {
                    (Some(second), _) => (self.point_of(first)?, self.point_of(second)?),
                    (None, Some(line)) => (PointRef::LineStart(line), PointRef::LineEnd(line)),
                    (None, None) => (PointRef::Point(self.origin), self.point_of(first)?),
                };
                if spec.kind == "DistanceX" {
                    Rule::distance_x(to, from, value)
                } else {
                    Rule::distance_y(to, from, value)
                }
            }
            "Angle" => match second {
                None => match (self.line_of(first), self.piece(first.g)) {
                    (Some(line), _) => Rule::LineAngle { line, angle_rad: value },
                    (None, Some(Ent::Arc(arc))) => Rule::ArcAngle { arc: *arc, angle_rad: value },
                    _ => return None,
                },
                Some(second) => {
                    if third.is_some() {
                        return None;
                    }
                    let (l1, l2) = (self.line_of(first.curve())?, self.line_of(second.curve())?);
                    // Measured between the lines as they leave the named
                    // ends: one that leaves its end runs the other way.
                    let turned = f64::from(first.p == END) - f64::from(second.p == END);
                    Rule::Angle { l1, l2, angle_rad: value + turned * std::f64::consts::PI }
                }
            },
            "Diameter" => Rule::Diameter { circle: self.round_of(first)?, diameter: value },
            // A pole's circle has its weight for a radius (see
            // "BSplineControlPoint"), so FreeCAD's Weight is its radius.
            "Radius" | "Weight" => Rule::Radius { circle: self.round_of(first)?, radius: value },
            // FreeCAD's InternalAlignment of a circle to a B-spline's pole,
            // `value` the pole: the circle's center on the pole, and its
            // radius the pole's weight, as FreeCAD's solver has them.
            "BSplineControlPoint" => {
                let (second, i) = (second?, numbered(value)?);
                let pole = self.point_of(Element { g: second.g, p: POLE, i })?;
                let circle = self.round_of(first.curve())?;
                let weight = self.weight(usize::try_from(second.g).ok()?, i)?;
                self.require(Rule::Coincident(PointRef::Center(circle), pole), src)?;
                let tied = Rule::Radius { circle, radius: self.value(weight) };
                return self.require_equal(tied, Expr::var(weight), src).then_some(());
            }
            // FreeCAD's InternalAlignment of a point to a B-spline's knot,
            // `value` the knot among the distinct ones. A clamped curve's
            // end knots are its end poles; at an inner one the point is on
            // the curve, at a place along it that is held.
            "BSplineKnotPoint" => {
                let second = second?;
                let (point, k) = (self.point_of(first)?, numbered(value)?);
                let on = usize::try_from(second.g).ok()?;
                let Piece::Bspline { knots, .. } = self.geometry.get(on)? else { return None };
                let (&knot, last) = (knots.get(k)?, knots.len() - 1);
                let Ent::Bspline { poles, curve, clamped, .. } = self.piece(second.g)?.clone() else { return None };
                if clamped && k == 0 {
                    Rule::Coincident(point, *poles.first()?)
                } else if clamped && k == last {
                    Rule::Coincident(point, *poles.last()?)
                } else {
                    let place = self.place_on(curve?, self.at(point));
                    let at = self.sketch.entity_param_range(place).start;
                    let mut params = self.sketch.params_snapshot();
                    params[at] = knot;
                    self.sketch.set_params(params);
                    self.sketch.fix_entity(place);
                    if let Some(Ent::Point(_)) = self.piece(first.g) {
                        self.on_knots.push((first.g as usize, on, knot));
                    }
                    Rule::Coincident(PointRef::OnCurve(place), point)
                }
            }
            // Its ends on the equation; where the curve runs between them
            // is the equation's, laid out after the solve.
            "Equation" => {
                let h = self.held.iter().position(|h| h.constraint == index)?;
                let Ent::Spline(a, b) = *self.piece(first.g)? else { return None };
                let ends = self.held[h].ends;
                self.on_equation(h, PointRef::Point(a), ends.map(|e| e[0]), src)?;
                return self.on_equation(h, PointRef::Point(b), ends.map(|e| e[1]), src);
            }
            _ => return None,
        };
        self.require(rule, src).map(|_| ())
    }

    /// The variable for the weight of pole `i` of the B-spline at `g`.
    fn weight(&mut self, g: usize, i: usize) -> Option<EntityId> {
        let Some(Ent::Bspline { weights, .. }) = self.ents.get(g) else { return None };
        if let Some(id) = weights.get(i)? {
            return Some(*id);
        }
        let Some(Piece::Bspline { w, .. }) = self.geometry.get(g) else { return None };
        let id = self.variable(w.get(i).copied().unwrap_or(1.0), Some(g));
        if let Some(Ent::Bspline { weights, .. }) = self.ents.get_mut(g) {
            weights[i] = Some(id);
        }
        Some(id)
    }

    /// A place along `curve`, near `at`, that is the solver's to find.
    fn place_on(&mut self, curve: EntityId, at: [f64; 2]) -> EntityId {
        let id = self.sketch.add_contact(curve, (at[0], at[1]));
        self.own(id, None)
    }

    fn point_on(&mut self, point: PointRef, on: Element, src: Option<usize>) -> Option<()> {
        let held = self.held_on(on);
        if !held.is_empty() {
            return held.into_iter().try_for_each(|h| self.on_equation(h, point, None, src));
        }
        let rule = match self.line_of(on) {
            Some(line) => Rule::PointOnLine { point, line },
            None => Rule::PointOnCircle { point, circle: self.round_of(on)? },
        };
        self.require(rule, src).map(|_| ())
    }

    fn tangent(&mut self, a: Element, b: Element) -> Option<Rule> {
        Some(match (self.line_of(a), self.round_of(a), self.line_of(b), self.round_of(b)) {
            (Some(line), _, _, Some(circle)) | (_, Some(circle), Some(line), _) => Rule::Tangent { circle, line },
            (_, Some(c1), _, Some(c2)) => {
                // One beside the other or inside it, whichever they are
                // nearer to.
                let (p, q) = (self.sketch.entity_params(c1), self.sketch.entity_params(c2));
                let apart = (p[0] - q[0]).hypot(p[1] - q[1]);
                let external = (p[2] + q[2] - apart).abs() <= ((p[2] - q[2]).abs() - apart).abs();
                Rule::CircleCircleTangent { c1, c2, external }
            }
            // Two lines tangent are one line: FreeCAD's collinear.
            (Some(one), _, Some(other), _) => Rule::Collinear(one, other),
            _ => return None,
        })
    }

    /// The curve that `end` is an end of tangent there to the curve `other`,
    /// which runs through it.
    fn tangent_at(&mut self, end: Element, other: Element, src: Option<usize>) -> Option<()> {
        let (point, a) = (self.point_of(end)?, self.end_of(end)?);
        let b = match (self.line_of(other), self.round_of(other)) {
            (Some(line), _) => {
                self.require(Rule::PointOnLine { point, line }, src)?;
                PointRef::LineStart(line)
            }
            (_, Some(circle)) => {
                let place = PointRef::OnCurve(self.place_on(circle, self.at(point)));
                self.require(Rule::Coincident(place, point), src)?;
                place
            }
            _ => return None,
        };
        self.require(Rule::TangentAt { a, b }, src).map(|_| ())
    }

    // MARK: Equations

    /// Reads each "Equation" constraint and gives its parameters their
    /// variables, before any constraint is translated: a point put on a
    /// curve may be said before the curve's equation is. Those that cannot
    /// be read are left out, with why.
    fn hold_equations(&mut self, constraints: &[ConstraintSpec]) -> Vec<(usize, String)> {
        let mut problems = Vec::new();
        for (index, spec) in constraints.iter().enumerate() {
            let (true, "Equation", Some(given)) = (spec.driving, spec.kind.as_str(), spec.equation.as_ref()) else {
                continue;
            };
            let Ok(curve) = usize::try_from(spec.first.g) else { continue };
            let equation = match equation::parse(&given.text) {
                Ok(equation) => equation,
                Err(why) => {
                    problems.push((index, why));
                    continue;
                }
            };
            let said: Vec<Option<&ParamSpec>> =
                equation.params.iter().map(|name| given.params.iter().find(|p| &p.name == name)).collect();
            let mut start: Vec<f64> =
                said.iter().map(|p| p.map(|p| p.value).filter(|v| v.is_finite()).unwrap_or(1.0)).collect();
            let held: Vec<bool> = said.iter().map(|p| p.is_some_and(|p| p.held)).collect();
            let points = match self.geometry.get(curve) {
                Some(Piece::Spline { p, .. }) => p.clone(),
                _ => Vec::new(),
            };
            let mut start_ends = None;
            if let Form::Parametric(..) = equation.form {
                // Where along t the ends are: as given, or found from the
                // curve's points with the parameters.
                let given_ends: [Option<(f64, bool)>; 2] = [0, 1]
                    .map(|k| given.ends.get(k).filter(|e| e.value.is_finite()).map(|e| (e.value, e.held)));
                let mut ends = given_ends.map(|e| e.map_or(0.0, |(t, _)| t));
                if (given.fit || given_ends.iter().any(Option::is_none)) && points.len() >= 2 {
                    // Fitted anew, an end's t worked out is found again with
                    // the parameters; one held stays.
                    let kept = if given.fit { given_ends.map(|e| e.filter(|&(_, held)| held)) } else { given_ends };
                    let (fitted, ts) = equation.fit_along(&points, &start, &held, kept);
                    start = fitted;
                    ends = [ts[0], ts[ts.len() - 1]];
                }
                start_ends = Some(ends);
            } else if given.fit && !points.is_empty() {
                start = equation.fit(&points, &start, &held);
            }
            let mut params = Vec::new();
            for (name, &value) in equation.params.iter().zip(&start) {
                let said = given.params.iter().find(|p| &p.name == name);
                let id = self.variable(value, Some(curve));
                if said.is_some_and(|p| p.held) {
                    self.sketch.fix_entity(id);
                }
                params.push(id);
            }
            let ends = start_ends.map(|t: [f64; 2]| {
                [0, 1].map(|k| {
                    let id = self.variable(t[k], Some(curve));
                    if given.ends.get(k).is_some_and(|e| e.held) {
                        self.sketch.fix_entity(id);
                    }
                    id
                })
            });
            let start = Numbers { params: start, ends: start_ends };
            self.held.push(Held { constraint: index, curve, equation, params, ends, start });
        }
        problems
    }

    /// The equations the curve `on` names is held to.
    fn held_on(&self, on: Element) -> Vec<usize> {
        if on.p != 0 {
            return Vec::new();
        }
        let Ok(curve) = usize::try_from(on.g) else { return Vec::new() };
        (0..self.held.len()).filter(|&h| self.held[h].curve == curve).collect()
    }

    /// The point `p` on equation `h`; on a curve in t, at the t variable
    /// `t`, or given none at one of its own, which starts where the curve
    /// comes nearest the point and is the point's to move. None where the
    /// equation says what the solver cannot hold.
    fn on_equation(&mut self, h: usize, p: PointRef, t: Option<EntityId>, src: Option<usize>) -> Option<()> {
        let origin = PointRef::Point(self.origin);
        let (across, up) = (Rule::distance_x(p, origin, 0.0), Rule::distance_y(p, origin, 0.0));
        let held = match self.held[h].equation.form.clone() {
            Form::Parametric(f, g) => {
                let t = t.unwrap_or_else(|| {
                    // Near where the curve is drawn, or a little beyond.
                    let Numbers { params, ends } = &self.held[h].start;
                    let (lo, hi) = ends.map_or(equation::WIDE, |[a, b]| {
                        let reach = (b - a).abs().max(1.0);
                        (a.min(b) - reach, a.max(b) + reach)
                    });
                    let guess = self.held[h].equation.nearest_t(self.at(p), params, lo, hi).unwrap_or(0.0);
                    self.variable(guess, None)
                });
                let t = Expr::var(t);
                let (x, y) = (self.expression(&f, &t, &t, h, src)?, self.expression(&g, &t, &t, h, src)?);
                self.require_equal(across, x, src) && self.require_equal(up, y, src)
            }
            Form::Graph(f) => {
                let x = self.coordinate(p, 0, src)?;
                let y = self.expression(&f, &x, &x, h, src)?;
                self.require_equal(up, y, src)
            }
            Form::Sideways(f) => {
                let y = self.coordinate(p, 1, src)?;
                let x = self.expression(&f, &y, &y, h, src)?;
                self.require_equal(across, x, src)
            }
            Form::Implicit(f) => {
                let (x, y) = (self.coordinate(p, 0, src)?, self.coordinate(p, 1, src)?);
                let value = self.expression(&f, &x, &y, h, src)?;
                let zero = self.variable(0.0, None);
                self.sketch.fix_entity(zero);
                self.require_equal(Rule::VariableValue { variable: zero, value: 0.0 }, value, src)
            }
        };
        held.then_some(())
    }

    /// A coordinate of `p`, x or y, as a variable expressions can take.
    fn coordinate(&mut self, p: PointRef, side: usize, src: Option<usize>) -> Option<Expr> {
        let variable = self.variable(self.at(p)[side], None);
        let origin = PointRef::Point(self.origin);
        let rule = if side == 0 { Rule::distance_x(p, origin, 0.0) } else { Rule::distance_y(p, origin, 0.0) };
        self.require_equal(rule, Expr::var(variable), src).then(|| Expr::var(variable))
    }

    /// What an expression comes to where the sketch now is.
    fn number(&self, e: &Expr) -> f64 {
        e.value(&|id| self.value(id))
    }

    /// A function the solver's expressions do not have, of `input`: a
    /// variable held to the function's tangent there.
    fn along_tangent(&mut self, curve: OneWay, input: Expr, src: Option<usize>) -> Option<Expr> {
        let u = self.number(&input);
        let (g, slope) = curve.at(u);
        if !g.is_finite() || !slope.is_finite() {
            return None;
        }
        let output = self.variable(g, None);
        let rule = self.require(Rule::VariableValue { variable: output, value: g }, src)?;
        self.tangents.push(Tangent { curve, input, output, rule });
        self.retangent(self.tangents.len() - 1).then(|| Expr::var(output))
    }

    /// Part of equation `h` as an expression of the solver's, with `x` and
    /// `y` for its own.
    fn expression(&mut self, node: &Node, x: &Expr, y: &Expr, h: usize, src: Option<usize>) -> Option<Expr> {
        let is_number = |e: &Expr| e.variables().is_empty();
        Some(match node {
            Node::Num(v) => Expr::Number(*v),
            Node::X => x.clone(),
            Node::Y => y.clone(),
            Node::Param(i) => Expr::var(*self.held[h].params.get(*i)?),
            Node::Add(items) => {
                let mut sum = Expr::Number(0.0);
                for item in items {
                    sum = sum + self.expression(item, x, y, h, src)?;
                }
                sum
            }
            Node::Mul(items) => {
                let mut product = Expr::Number(1.0);
                for item in items {
                    product = product * self.expression(item, x, y, h, src)?;
                }
                product
            }
            Node::Pow(base, exponent) => {
                let base = self.expression(base, x, y, h, src)?;
                let exponent = self.expression(exponent, x, y, h, src)?;
                if !is_number(&exponent) {
                    // b^e = exp(e ln b).
                    let ln = self.along_tangent(OneWay::Func(Func::Ln), base, src)?;
                    return self.along_tangent(OneWay::Func(Func::Exp), exponent * ln, src);
                }
                let e = self.number(&exponent);
                if is_number(&base) {
                    Expr::Number(self.number(&base).powf(e))
                } else if e.fract() == 0.0 && e.abs() <= 64.0 {
                    base.powi(e as i32)
                } else if e == 0.5 {
                    base.sqrt()
                } else {
                    self.along_tangent(OneWay::Power(e), base, src)?
                }
            }
            Node::Call(f, argument) => {
                let u = self.expression(argument, x, y, h, src)?;
                match function(*f) {
                    _ if is_number(&u) => Expr::Number(f.at(self.number(&u)).0),
                    Some(known) => u.apply(known),
                    None => self.along_tangent(OneWay::Func(*f), u, src)?,
                }
            }
        })
    }

    /// How far the functions held to their tangents are from what they are:
    /// the largest gap, as a share of the function's size.
    fn tangent_gap(&self) -> f64 {
        self.tangents
            .iter()
            .map(|t| {
                let (g, _) = t.curve.at(self.number(&t.input));
                let gap = (self.value(t.output) - g).abs() / (1.0 + g.abs());
                if gap.is_finite() { gap } else { f64::INFINITY }
            })
            .fold(0.0, f64::max)
    }

    /// Moves tangent `k` to where its input now is. False, and left as it
    /// was, where the function has none there.
    fn retangent(&mut self, k: usize) -> bool {
        let Tangent { curve, input, rule, .. } = &self.tangents[k];
        let u = self.number(input);
        let (g, slope) = curve.at(u);
        if !g.is_finite() || !slope.is_finite() {
            return false;
        }
        let along = (g - slope * u) + slope * input.clone();
        self.sketch.set_constraint_expression(*rule, Some(along))
    }

    /// The numbers of equation `h` as the sketch now has them.
    fn numbers(&self, h: usize) -> Numbers {
        let held = &self.held[h];
        Numbers {
            params: held.params.iter().map(|&id| self.value(id)).collect(),
            ends: held.ends.map(|e| e.map(|id| self.value(id))),
        }
    }

    /// The equations' parameters, as `numbers` has them for each, and the
    /// curves they hold between where their ends are in `pieces`.
    fn fitted(&self, numbers: Vec<Numbers>, pieces: &[Piece], problems: &[(usize, String)]) -> Vec<Fitted> {
        let mut out: Vec<Fitted> = problems
            .iter()
            .map(|(constraint, why)| Fitted { constraint: *constraint, problem: Some(why.clone()), ..Fitted::default() })
            .collect();
        for (held, Numbers { params: values, ends }) in self.held.iter().zip(numbers) {
            let mut fitted = Fitted { constraint: held.constraint, ends, ..Fitted::default() };
            match pieces.get(held.curve) {
                Some(Piece::Spline { p, closed: false }) if p.len() >= 2 => {
                    let (from, to) = (p[0], p[p.len() - 1]);
                    let size = (to[0] - from[0]).hypot(to[1] - from[1]).max(1.0);
                    let via = &p[1..p.len() - 1];
                    match held.equation.shape(from, to, &values, 1e-6 * size, ends, via) {
                        Ok(shape) => fitted.shape = Some(shape),
                        Err(why) => fitted.problem = Some(why),
                    }
                }
                _ => fitted.problem = Some("An equation holds an open spline.".into()),
            }
            fitted.values = values;
            out.push(fitted);
        }
        out.sort_by_key(|f| f.constraint);
        out
    }

    /// The points an equation's curve goes through between its ends, put
    /// on the equation: as far along it as they were, along x or y where it
    /// runs over one, along t for a curve in t, and along the curve itself
    /// for any other (and where it cannot be followed, the nearest point).
    fn place_on_equations(&self, numbers: &[Numbers], was: &[Piece], now: &mut [Piece]) {
        for (held, Numbers { params: p, ends }) in self.held.iter().zip(numbers) {
            let (Some(Piece::Spline { p: before, .. }), Some(Piece::Spline { p: points, closed: false })) =
                (was.get(held.curve), now.get_mut(held.curve))
            else {
                continue;
            };
            let n = points.len();
            if n < 3 || before.len() != n {
                continue;
            }
            // On a curve in t, as far along t between the ends as they were
            // along the curve as it was.
            if let (Some([t0, t1]), Some([s0, s1])) = (*ends, held.start.ends) {
                for i in 1..n - 1 {
                    let share = match held.equation.nearest_t(before[i], &held.start.params, s0, s1) {
                        Some(t) if (s1 - s0).abs() > 1e-12 => ((t - s0) / (s1 - s0)).clamp(0.0, 1.0),
                        _ => i as f64 / (n - 1) as f64,
                    };
                    if let Some((at, _)) = held.equation.at(t0 + (t1 - t0) * share, p)
                        && at.iter().all(|v| v.is_finite())
                    {
                        points[i] = at;
                    }
                }
                continue;
            }
            // Any other curve, as far along the way from end to end as they
            // were along the curve as it was (or, where that cannot be
            // followed, along the spline's points), the way passing near them.
            if let Form::Implicit(_) = held.equation.form
                && let Ok(way) = held.equation.way(points[0], points[n - 1], p, &before[1..n - 1])
            {
                let was = held.equation.way(before[0], before[n - 1], &held.start.params, &before[1..n - 1]).ok();
                let mut lengths = vec![0.0];
                for w in before.windows(2) {
                    lengths.push(lengths[lengths.len() - 1] + (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]));
                }
                for i in 1..n - 1 {
                    let share = was.as_ref().and_then(|was| share_of(was, before[i])).unwrap_or(if lengths[n - 1] > 1e-12 {
                        lengths[i] / lengths[n - 1]
                    } else {
                        i as f64 / (n - 1) as f64
                    });
                    if let Some(at) = held.equation.on_way_at(&way, share, p) {
                        points[i] = at;
                    }
                }
                continue;
            }
            let along = match held.equation.form {
                Form::Graph(_) => Some(0),
                Form::Sideways(_) => Some(1),
                Form::Implicit(_) | Form::Parametric(..) => None,
            };
            let (from, to) = (points[0], points[n - 1]);
            for i in 1..n - 1 {
                let at = match along {
                    Some(k) => {
                        let (was_from, was_to) = (before[0][k], before[n - 1][k]);
                        let share = if (was_to - was_from).abs() > 1e-12 {
                            ((before[i][k] - was_from) / (was_to - was_from)).clamp(0.0, 1.0)
                        } else {
                            i as f64 / (n - 1) as f64
                        };
                        let mut at = points[i];
                        at[k] = from[k] + (to[k] - from[k]) * share;
                        at
                    }
                    None => points[i],
                };
                let onto = held.equation.onto(at, p);
                if onto.iter().all(|v| v.is_finite()) {
                    points[i] = onto;
                }
            }
        }
    }

    // MARK: Solving

    /// Solves the sketch, and again with each function's tangent moved to
    /// where that left it until every one is what it is: Newton's steps,
    /// each taken by the solver with all the sketch's other constraints.
    /// Whether everything holds.
    fn settle(&mut self) -> bool {
        for _ in 0..40 {
            if !self.solve() {
                return false;
            }
            if self.tangent_gap() < 1e-12 {
                break;
            }
            for k in 0..self.tangents.len() {
                self.retangent(k);
            }
        }
        // A function held to its tangent holds only where the tangent
        // touches.
        self.tangent_gap() <= 1e-9
    }

    /// One solve, from where the sketch is.
    fn solve(&mut self) -> bool {
        // What is held where it is was saved rounded, and so were the
        // dimensions between: where they agree but for that, they agree.
        self.sketch.solve().converged
            || self.sketch.solve_with(&SolveOptions { tolerance: ROUNDING, ..SolveOptions::default() }).converged
    }

    /// Takes each dragged point as near where the pointer has it as the
    /// constraints allow, the rest of the sketch moving as little as that
    /// asks.
    fn drag(&mut self, moves: &[Move]) {
        let (mut handles, mut cursors) = (Vec::new(), Vec::new());
        for mv in moves.iter().filter(|mv| mv.g >= 0) {
            let Some(point) = self.point_of(Element { g: mv.g, p: mv.p, i: mv.i }) else { continue };
            // An arc has its ends by its angles, and what is dragged has to
            // be a point of its own.
            let handle = if let PointRef::ArcStart(_) | PointRef::ArcEnd(_) = point {
                let own = PointRef::Point(self.point(self.at(point), None));
                self.require(Rule::Coincident(own, point), None);
                own
            } else {
                point
            };
            handles.push(handle);
            cursors.push((mv.to[0], mv.to[1]));
        }
        if handles.is_empty() {
            return;
        }
        // A frame goes only so far round a bend. Where it has not arrived
        // it is asked again until it gets no further, so that one long move
        // comes out where many short ones would.
        for _ in 0..FRAMES {
            let before: Vec<[f64; 2]> = handles.iter().map(|&h| self.at(h)).collect();
            let drag = self.sketch.begin_drag(&handles);
            let mut frame = self.sketch.drag_to(&drag, &cursors);
            for _ in 0..FRAMES {
                if frame.reached {
                    break;
                }
                let was: Vec<[f64; 2]> = handles.iter().map(|&h| self.at(h)).collect();
                frame = self.sketch.drag_to(&drag, &cursors);
                if self.moved(&handles, &was) < STILL {
                    break;
                }
            }
            self.sketch.end_drag(drag);
            if self.tangents.is_empty() || !self.settle() || self.moved(&handles, &before) < STILL {
                break;
            }
        }
    }

    /// How far the furthest of `points` has come from where it `was`.
    fn moved(&self, points: &[PointRef], was: &[[f64; 2]]) -> f64 {
        points.iter().zip(was).map(|(&p, w)| (self.at(p)[0] - w[0]).hypot(self.at(p)[1] - w[1])).fold(0.0, f64::max)
    }

    fn read(&self) -> Vec<Piece> {
        let at = |p: PointRef| self.at(p);
        let mut out: Vec<Piece> = self
            .ents
            .iter()
            .zip(self.geometry)
            .map(|(ent, was)| match (ent, was) {
                (Ent::Line(l), _) => Piece::Line { a: at(PointRef::LineStart(*l)), b: at(PointRef::LineEnd(*l)) },
                (Ent::Circle(id), _) => {
                    let p = self.sketch.entity_params(*id);
                    Piece::Circle { c: [p[0], p[1]], r: p[2].abs() }
                }
                (Ent::Arc(id), _) => {
                    let p = self.sketch.entity_params(*id);
                    let (from, to) = (at(PointRef::ArcStart(*id)), at(PointRef::ArcEnd(*id)));
                    let start = (from[1] - p[1]).atan2(from[0] - p[0]);
                    let mut end = (to[1] - p[1]).atan2(to[0] - p[0]);
                    // Counter-clockwise from start, and a whole turn rather
                    // than none.
                    while end <= start + 1e-12 {
                        end += std::f64::consts::TAU;
                    }
                    Piece::Arc { c: [p[0], p[1]], r: p[2].abs(), start, end }
                }
                (Ent::Point(p), _) => Piece::Point { p: at(PointRef::Point(*p)) },
                (Ent::Spline(a, b), Piece::Spline { p, closed }) => {
                    Piece::Spline { p: carried(p, at(PointRef::Point(*a)), at(PointRef::Point(*b))), closed: *closed }
                }
                (Ent::Bspline { poles, weights, .. }, Piece::Bspline { w, degree, knots, mults, periodic, .. }) => {
                    Piece::Bspline {
                        p: poles.iter().map(|&p| at(p)).collect(),
                        w: w.iter().zip(weights).map(|(w, id)| id.map_or(*w, |id| self.value(id))).collect(),
                        degree: *degree,
                        knots: knots.clone(),
                        mults: mults.clone(),
                        periodic: *periodic,
                    }
                }
                _ => was.clone(),
            })
            .collect();
        // Each point on an inner knot where the curve now has that knot.
        for &(on, curve, knot) in &self.on_knots {
            let Some(at) = out.get(curve).and_then(Piece::poles).and_then(|c| c.flat().ok()).map(|f| f.at(knot)) else {
                continue;
            };
            if let Some(Piece::Point { p }) = out.get_mut(on) {
                *p = at;
            }
        }
        out
    }

    /// The constraints that `rules` came from.
    fn sources(&self, rules: impl IntoIterator<Item = usize>) -> Vec<usize> {
        let mut out: Vec<usize> =
            rules.into_iter().filter_map(|rule| self.source.get(rule).copied().flatten()).collect();
        out.sort_unstable();
        out.dedup();
        out
    }
}

/// How nearly what a sketch says twice has to agree. Numbers are saved to a
/// millionth, and what is worked out from a few of them, the end of an arc
/// by its center and its start, is off by some more.
const ROUNDING: f64 = 1e-5;
/// How many times the size of what was drawn, dimensioned and asked for a
/// sketch may come out before it has run off.
const FAR: f64 = 1e4;
/// How little a dragged point moves in a frame that got it no further.
const STILL: f64 = 1e-7;
/// How many frames a move may take.
const FRAMES: usize = 60;

/// A spline's points after its ends have moved: turned, scaled and slid as
/// one figure, so that the curve keeps its shape between wherever its ends
/// now are.
fn carried(points: &[[f64; 2]], a: [f64; 2], b: [f64; 2]) -> Vec<[f64; 2]> {
    let (Some(&was_a), Some(&was_b)) = (points.first(), points.last()) else { return points.to_vec() };
    let (ox, oy) = (was_b[0] - was_a[0], was_b[1] - was_a[1]);
    let (nx, ny) = (b[0] - a[0], b[1] - a[1]);
    let length = ox * ox + oy * oy;
    let last = points.len() - 1;
    points
        .iter()
        .enumerate()
        .map(|(i, p)| {
            if i == 0 {
                return a;
            }
            if i == last {
                return b;
            }
            let (dx, dy) = (p[0] - was_a[0], p[1] - was_a[1]);
            if length < 1e-18 {
                // Ends that started together say nothing of a turn.
                return [a[0] + dx, a[1] + dy];
            }
            // (dx, dy) in the frame of the old chord, laid out on the new.
            let (u, v) = ((dx * ox + dy * oy) / length, (dy * ox - dx * oy) / length);
            [a[0] + u * nx - v * ny, a[1] + u * ny + v * nx]
        })
        .collect()
}

/// Whether a piece that had a size has lost it.
fn collapsed(was: &Piece, now: &Piece) -> bool {
    let size = |piece: &Piece| match *piece {
        Piece::Line { a, b } => Some((a[0] - b[0]).hypot(a[1] - b[1])),
        Piece::Spline { ref p, closed: false } if p.len() >= 2 => {
            let (a, b) = (p[0], p[p.len() - 1]);
            Some((a[0] - b[0]).hypot(a[1] - b[1]))
        }
        Piece::Circle { r, .. } | Piece::Arc { r, .. } => Some(r),
        _ => None,
    };
    match (size(was), size(now)) {
        (Some(before), Some(after)) => before > 1e-6 && after < before * 1e-6,
        _ => false,
    }
}

/// How far from the origin the furthest point of the sketch is.
fn reach(pieces: &[Piece]) -> f64 {
    let far = |p: &[f64; 2]| p[0].abs().max(p[1].abs());
    pieces
        .iter()
        .map(|piece| match piece {
            Piece::Line { a, b } => far(a).max(far(b)),
            Piece::Circle { c, r } | Piece::Arc { c, r, .. } => far(c) + r,
            Piece::Point { p } => far(p),
            Piece::Spline { p, .. } | Piece::Bspline { p, .. } => p.iter().map(far).fold(0.0, f64::max),
            Piece::Other => 0.0,
        })
        .fold(0.0, f64::max)
}

pub fn solve(problem: &Problem) -> Outcome<Solution> {
    let mut b = Builder::new(&problem.geometry);
    let problems = b.hold_equations(&problem.constraints);
    let started: Vec<Numbers> = b.held.iter().map(|h| h.start.clone()).collect();
    if problem.shapes_only {
        return Ok(Solution {
            geometry: problem.geometry.clone(),
            converged: true,
            equations: b.fitted(started, &problem.geometry, &problems),
            ..Solution::default()
        });
    }
    let mut unsupported = Vec::new();
    for (index, spec) in problem.constraints.iter().enumerate() {
        if !spec.driving {
            continue;
        }
        let (rules, entities) = (b.sketch.constraints_len(), b.owner.len());
        if !b.constrain(index, spec) {
            // Whatever a half-translated constraint left behind goes too.
            for rule in rules..b.sketch.constraints_len() {
                if b.source.get(rule).copied().flatten().is_some() {
                    b.sketch.remove_constraint(rule);
                }
            }
            for id in (entities..b.owner.len()).filter(|id| b.owner[*id].is_none()) {
                b.sketch.fix_entity(id);
            }
            unsupported.push(index);
        }
    }

    let start = b.read();
    let mut holds = b.settle();
    if holds && !problem.moves.is_empty() {
        b.drag(&problem.moves);
        holds = b.settle();
    }
    // Satisfied by collapsing something — a line told to be both level and
    // upright becomes a point — is not satisfied in any way a user means.
    let solved = b.read();
    // Nor by running off: a line that has to rise by 3 and be level does,
    // near enough, when it is long enough.
    let said = problem.constraints.iter().filter_map(|c| c.value).fold(1.0, |most: f64, v| most.max(v.abs()));
    let asked = problem.moves.iter().map(|mv| mv.to[0].abs().max(mv.to[1].abs())).fold(said, f64::max);
    if holds
        && (start.iter().zip(&solved).any(|(was, now)| collapsed(was, now))
            || reach(&solved) > FAR * (reach(&start) + asked))
    {
        holds = false;
    }

    // A solve that did not hold leaves the sketch where it was: half-solved
    // geometry is worse than the geometry the user last saw.
    if !holds {
        let mut conflicting = b.sources(b.sketch.diagnose().conflicting);
        if conflicting.is_empty() {
            conflicting = b.sources(b.tangents.iter().map(|t| t.rule));
        }
        if conflicting.is_empty() {
            // Without knowing which, every constraint is suspect.
            conflicting = (0..problem.constraints.len())
                .filter(|i| problem.constraints[*i].driving && !unsupported.contains(i))
                .collect();
        }
        return Ok(Solution {
            geometry: problem.geometry.clone(),
            conflicting,
            unsupported,
            equations: b.fitted(started, &problem.geometry, &problems),
            ..Solution::default()
        });
    }

    let numbers: Vec<Numbers> = (0..b.held.len()).map(|h| b.numbers(h)).collect();
    let mut geometry = solved;
    b.place_on_equations(&numbers, &problem.geometry, &mut geometry);
    let equations = b.fitted(numbers, &geometry, &problems);

    let mut dof = None;
    let mut free = Vec::new();
    if problem.analyze {
        dof = usize::try_from(b.sketch.diagnose().dof).ok();
        let moves = b.sketch.mobility();
        free = (0..b.owner.len())
            .filter(|&id| b.sketch.entity_param_range(id).any(|p| moves[p]))
            .filter_map(|id| b.owner[id])
            .collect();
        free.sort_unstable();
        free.dedup();
    }

    Ok(Solution { geometry, converged: true, dof, conflicting: Vec::new(), unsupported, free, equations })
}

pub fn solve_json(json: &str) -> Outcome<String> {
    let problem: Problem = serde_json::from_str(json).map_err(|e| format!("not a sketch problem: {e}"))?;
    let solution = solve(&problem)?;
    serde_json::to_string(&solution).map_err(|e| e.to_string())
}
