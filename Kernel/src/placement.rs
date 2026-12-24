// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Where one thing has to stand to meet what is asked of it, by gcs.
//!
//! This is what an edit settles its mates by, one thing at a time, each after
//! what it is held to, and what a snap and an offered mate are tried with
//! (Sources/Core/MateSolving.swift). A drag of many things at once is
//! assembly.rs.
//!
//! A solver of constraints is asked for a solution, and has no notion of one
//! condition before another, nor of the least change. The app needs both: an
//! earlier mate is never undone for a later one, a mate that cannot be met is
//! told by how much, and a thing is turned no more than it has to be and slid
//! no more than that leaves. So the conditions are put to it in that order:
//! the directions, one after another, with the thing turning about its anchor;
//! then the points, with the turn kept as it is; and then, for a point that
//! could not be met so, the turn let go again. What is left free is what it
//! diagnoses of the conditions that are met.

use gcs::rigid3d::{
    Constraint, ConstraintSolver, ConstraintSystem, Face, PoseSolveOptions, Relation, assembly_freedoms, diagnose_assembly,
};
use gcs::freedom::Motion3;
use glam::{DQuat, DVec3};
use std::f64::consts::{FRAC_PI_2, PI};

/// How near a point has to be to count as on what it is held to, and how
/// near a direction, in radians.
const NEAR: f64 = 1e-6;
const ALONG: f64 = 1e-7;
/// The two bodies: what everything is held to, and the thing.
const GROUND: usize = 0;
const THING: usize = 1;

/// How many numbers say a condition: which it is, three vectors, and the
/// angle or the distance of one that has one.
pub const CONDITION: usize = 11;
/// How many numbers say how one came out: 0 met, 1 redundant or 2 in
/// conflict, by what angle and by what distance.
pub const STATE: usize = 3;
/// How many numbers say the rest: the position and the turn, as a quaternion
/// with its real part last; how many ways it can still move; how many of
/// them are slides, and those; and whether it turns about one axis, and that.
pub const ANSWER: usize = 7 + 1 + 1 + 9 + 1 + 3;

/// One condition on where the thing stands. `own` and, of a plane of the
/// thing, `normal` are in its own coordinates; the rest are in those it moves
/// in.
#[derive(Clone, Copy, Debug)]
pub enum Condition {
    /// A direction of the thing along `onto`, the same way round.
    Direction { own: DVec3, onto: DVec3 },
    /// A point of the thing in a plane, on a line, or at a point.
    PointOnPlane { own: DVec3, at: DVec3, normal: DVec3 },
    PointOnLine { own: DVec3, at: DVec3, way: DVec3 },
    PointOnPoint { own: DVec3, at: DVec3 },
    /// A direction of the thing square to `normal`.
    DirectionAcross { own: DVec3, normal: DVec3 },
    /// The plane of the thing through `own` across `normal` passes through `at`.
    PlaneOnPoint { own: DVec3, normal: DVec3, at: DVec3 },
    /// A direction of the thing at `angle` to `onto`: on the cone about it.
    DirectionAtAngle { own: DVec3, onto: DVec3, angle: f64 },
    /// A point of the thing `far` from `at`, or from the line through `at`
    /// along `way`.
    PointFromPoint { own: DVec3, at: DVec3, far: f64 },
    PointBesideLine { own: DVec3, at: DVec3, way: DVec3, far: f64 },
}

/// Where the pointer asks for a point of the thing to be: on a line of sight.
#[derive(Clone, Copy, Debug)]
pub struct Pull {
    pub own: DVec3,
    pub origin: DVec3,
    pub direction: DVec3,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum State {
    Met,
    /// Met by what those before it already ask.
    Redundant,
    /// By this angle, or this distance.
    Conflict { angle: f64, distance: f64 },
}

#[derive(Clone, Debug)]
pub struct Solution {
    pub at: DVec3,
    pub turn: DQuat,
    pub states: Vec<State>,
    /// How many ways the thing can still move, those in which it slides
    /// without turning, and the axis it turns about if there is just one.
    pub count: usize,
    pub slides: Vec<DVec3>,
    pub axis: Option<DVec3>,
}

/// Where the thing stands.
#[derive(Clone, Copy, Debug)]
struct Pose {
    at: DVec3,
    turn: DQuat,
}

impl Pose {
    fn place(&self, own: DVec3) -> DVec3 {
        self.at + self.turn * own
    }
}

/// The angle between two directions of unit length.
fn angle(a: DVec3, b: DVec3) -> f64 {
    a.cross(b).length().atan2(a.dot(b))
}

/// Two directions square to `d` and to one another.
fn square(d: DVec3) -> [DVec3; 2] {
    let u = d.cross(if d.x.abs() < 0.9 { DVec3::X } else { DVec3::Y }).normalize();
    [u, d.cross(u)]
}

fn unit(v: DVec3) -> DVec3 {
    v.try_normalize().unwrap_or(DVec3::Z)
}

/// A point of the thing is in the plane through `at` across `normal`.
fn in_plane(own: DVec3, at: DVec3, normal: DVec3) -> Constraint {
    Constraint::point_on_plane(GROUND, at, normal, THING, own)
}

impl Condition {
    pub fn read(n: &[f64]) -> Option<Condition> {
        let v = |k: usize| DVec3::new(n[k], n[k + 1], n[k + 2]);
        let (own, second, third) = (v(1), v(4), v(7));
        if n.iter().any(|x| !x.is_finite()) {
            return None;
        }
        Some(match n[0] as i64 {
            0 => Condition::Direction { own: unit(own), onto: unit(second) },
            1 => Condition::PointOnPlane { own, at: second, normal: unit(third) },
            2 => Condition::PointOnLine { own, at: second, way: unit(third) },
            3 => Condition::PointOnPoint { own, at: second },
            4 => Condition::DirectionAcross { own: unit(own), normal: unit(third) },
            5 => Condition::PlaneOnPoint { own, at: second, normal: unit(third) },
            6 => Condition::DirectionAtAngle { own: unit(own), onto: unit(second), angle: n[10] },
            7 => Condition::PointFromPoint { own, at: second, far: n[10].abs() },
            8 => Condition::PointBesideLine { own, at: second, way: unit(third), far: n[10].abs() },
            _ => return None,
        })
    }

    /// Whether it is of how the thing is turned, and nothing else.
    fn is_turn(&self) -> bool {
        matches!(self, Condition::Direction { .. } | Condition::DirectionAcross { .. } | Condition::DirectionAtAngle { .. })
    }

    /// Whether it is of a point a set way off: nothing to slide onto, but
    /// something to come as near to as what is asked before it leaves.
    fn is_far(&self) -> bool {
        matches!(self, Condition::PointFromPoint { .. } | Condition::PointBesideLine { .. })
    }

    /// The same with the thing's own origin at `anchor`, the other's at
    /// `held`, and lengths `size` times as short.
    fn about(self, anchor: DVec3, held: DVec3, size: f64) -> Condition {
        let mine = |p: DVec3| (p - anchor) / size;
        let theirs = |p: DVec3| (p - held) / size;
        match self {
            Condition::PointOnPlane { own, at, normal } => Condition::PointOnPlane { own: mine(own), at: theirs(at), normal },
            Condition::PointOnLine { own, at, way } => Condition::PointOnLine { own: mine(own), at: theirs(at), way },
            Condition::PointOnPoint { own, at } => Condition::PointOnPoint { own: mine(own), at: theirs(at) },
            Condition::PlaneOnPoint { own, normal, at } => Condition::PlaneOnPoint { own: mine(own), normal, at: theirs(at) },
            Condition::PointFromPoint { own, at, far } => Condition::PointFromPoint { own: mine(own), at: theirs(at), far: far / size },
            Condition::PointBesideLine { own, at, way, far } => {
                Condition::PointBesideLine { own: mine(own), at: theirs(at), way, far: far / size }
            }
            turn => turn,
        }
    }

    /// It, as the solver has it. A point on a line is in two planes and one
    /// at a point in three, so that as much of it can be met as can.
    fn stated(&self) -> Vec<Constraint> {
        match *self {
            Condition::Direction { own, onto } => vec![Constraint::parallel(GROUND, onto, THING, own)],
            Condition::DirectionAcross { own, normal } => vec![Constraint::perpendicular(GROUND, normal, THING, own)],
            Condition::PointOnPlane { own, at, normal } => vec![in_plane(own, at, normal)],
            Condition::PointOnLine { own, at, way } => square(way).map(|n| in_plane(own, at, n)).to_vec(),
            Condition::PointOnPoint { own, at } => DVec3::AXES.map(|n| in_plane(own, at, n)).to_vec(),
            Condition::PlaneOnPoint { own, normal, at } => vec![Constraint::point_on_plane(THING, own, normal, GROUND, at)],
            Condition::DirectionAtAngle { own, onto, angle } => vec![Constraint::angle(GROUND, onto, THING, own, angle)],
            Condition::PointFromPoint { own, at, far } => vec![Constraint::distance(GROUND, at, THING, own, far)],
            // A point and a line, of no radius: the gap is how far apart.
            Condition::PointBesideLine { own, at, way, far } => vec![Constraint::mate(
                GROUND,
                Face::Cylinder { origin: at, axis: way, radius: 0.0 },
                THING,
                Face::Sphere { center: own, radius: 0.0 },
                Relation::Touch { gap: far },
            )],
        }
    }

    /// The ways a slide is kept from by it, with the thing turned as it is:
    /// as many as it states, in that order. None of one a set way off, which
    /// keeps it from none until it is there.
    fn fixes(&self, turn: DQuat) -> Vec<DVec3> {
        match *self {
            Condition::PointOnPlane { normal, .. } => vec![normal],
            Condition::PointOnLine { way, .. } => square(way).to_vec(),
            Condition::PointOnPoint { .. } => DVec3::AXES.to_vec(),
            Condition::PlaneOnPoint { normal, .. } => vec![turn * normal],
            _ => vec![],
        }
    }

    /// Of one a set way off: by what the thing's point is off what it is
    /// that far from, counting all of it from a point and from a line what
    /// is across the line; and how far it is to be.
    fn off(&self, pose: &Pose) -> Option<(DVec3, f64)> {
        match *self {
            Condition::PointFromPoint { own, at, far } => Some((pose.place(own) - at, far)),
            Condition::PointBesideLine { own, at, way, far } => Some(((pose.place(own) - at).reject_from_normalized(way), far)),
            _ => None,
        }
    }

    /// By how much the thing misses it: an angle, or a distance.
    fn miss(&self, pose: &Pose) -> f64 {
        match *self {
            Condition::Direction { own, onto } => angle(pose.turn * own, onto),
            Condition::DirectionAcross { own, normal } => (pose.turn * own).dot(normal).clamp(-1.0, 1.0).asin().abs(),
            Condition::PointOnPlane { own, at, normal } => (pose.place(own) - at).dot(normal).abs(),
            Condition::PointOnLine { own, at, way } => (pose.place(own) - at).reject_from_normalized(way).length(),
            Condition::PointOnPoint { own, at } => (pose.place(own) - at).length(),
            Condition::PlaneOnPoint { own, normal, at } => (at - pose.place(own)).dot(pose.turn * normal).abs(),
            Condition::DirectionAtAngle { own, onto, angle: asked } => (angle(pose.turn * own, onto) - asked).abs(),
            Condition::PointFromPoint { .. } | Condition::PointBesideLine { .. } => {
                self.off(pose).map_or(0.0, |(off, far)| (off.length() - far).abs())
            }
        }
    }
}

/// The conditions, in the coordinates they are solved in: about the anchor,
/// where a turn moves nothing and is a turn alone, and the thing about one
/// across, where a turn and a slide weigh alike.
struct Solver {
    conditions: Vec<Condition>,
    /// How near is near, there.
    near: f64,
    solver: ConstraintSolver,
}

/// Keeps the thing turned as it is.
fn still(turn: DQuat) -> [Constraint; 2] {
    [DVec3::X, DVec3::Y].map(|own| Constraint::parallel(GROUND, turn * own, THING, own))
}

impl Solver {
    fn system(&self, constraints: impl IntoIterator<Item = Constraint>) -> ConstraintSystem {
        let mut system = ConstraintSystem::with_components(2);
        system.add_constraint(Constraint::fixed_with_orientation(GROUND, DVec3::ZERO, DQuat::IDENTITY));
        for constraint in constraints {
            // Of numbers that are finite and directions of unit length.
            let _ = system.try_add_constraint(constraint);
        }
        system
    }

    fn stated(&self, which: &[usize]) -> Vec<Constraint> {
        which.iter().flat_map(|&k| self.conditions[k].stated()).collect()
    }

    fn met(&self, k: usize, pose: &Pose) -> bool {
        self.conditions[k].miss(pose) <= if self.conditions[k].is_turn() { ALONG } else { self.near }
    }

    fn solve(&self, constraints: impl IntoIterator<Item = Constraint>, from: Pose) -> Option<Pose> {
        let solved =
            self.solver.solve_from(&self.system(constraints), vec![DVec3::ZERO, from.at], vec![DQuat::IDENTITY, from.turn]);
        let pose = Pose { at: solved.positions[THING], turn: solved.rotations[THING].normalize() };
        (solved.converged && pose.at.is_finite() && pose.turn.is_finite()).then_some(pose)
    }

    /// The thing where all of `which` are met, the least turned from `from`
    /// of the ways there are. The solver finds the one its start leads to,
    /// and none from where a turn either way is no better, so it is started
    /// a quarter and a half turn round as well, about whatever `about` says
    /// it can turn about.
    fn turned(&self, which: &[usize], from: Pose, about: &[(DVec3, DVec3)]) -> Option<Pose> {
        let mut best: Option<(f64, Pose)> = None;
        let rounds = about.iter().flat_map(|&(axis, through)| {
            [FRAC_PI_2, -FRAC_PI_2, PI].map(|by| {
                let round = DQuat::from_axis_angle(axis, by);
                Pose { at: through + round * (from.at - through), turn: (round * from.turn).normalize() }
            })
        });
        for start in std::iter::once(from).chain(rounds) {
            let Some(pose) = self.solve(self.stated(which), start) else { continue };
            if !which.iter().all(|&k| self.met(k, &pose)) {
                continue;
            }
            let by = pose.turn.angle_between(from.turn);
            if best.is_none_or(|(least, _)| by < least - 1e-9) {
                best = Some((by, pose));
            }
        }
        best.map(|(_, pose)| pose)
    }

    /// The turn from the directions, in order, those that say which way one
    /// goes before those that say only what it is square to.
    fn turn(&self, from: DQuat) -> (DQuat, Vec<usize>) {
        let mut pose = Pose { at: DVec3::ZERO, turn: from };
        let mut held: Vec<usize> = Vec::new();
        let outright = |k: &usize| matches!(self.conditions[*k], Condition::Direction { .. });
        let turns: Vec<usize> = (0..self.conditions.len()).filter(|&k| self.conditions[k].is_turn()).collect();
        for k in turns.iter().copied().filter(outright).chain(turns.iter().copied().filter(|k| !outright(k))) {
            let mut which = held.clone();
            which.push(k);
            if held.is_empty() {
                // Started from the least turn there is, the solver cannot
                // come out half a turn round, nor further than it need.
                let (now, to) = match self.conditions[k] {
                    Condition::Direction { own, onto } => (pose.turn * own, onto),
                    Condition::DirectionAcross { own, normal } => {
                        let now = pose.turn * own;
                        (now, now.reject_from_normalized(normal).try_normalize().unwrap_or(square(normal)[0]))
                    }
                    Condition::DirectionAtAngle { own, onto, angle } => {
                        // The least turn onto the cone: leaning as far, on
                        // the side it is on.
                        let now = pose.turn * own;
                        let side = now.reject_from_normalized(onto).try_normalize().unwrap_or(square(onto)[0]);
                        (now, onto * angle.cos() + side * angle.sin().abs())
                    }
                    _ => continue,
                };
                pose.turn = (DQuat::from_rotation_arc(now, to) * pose.turn).normalize();
            }
            if self.met(k, &pose) {
                // To the last place, so that the next along it is not told
                // that it cannot be.
                if let Some(better) = self.solve(self.stated(&which), pose).filter(|p| which.iter().all(|&k| self.met(k, p))) {
                    pose.turn = better.turn;
                }
                held.push(k);
                continue;
            }
            let about: Vec<(DVec3, DVec3)> = match held.first().map(|&k| self.conditions[k]) {
                Some(Condition::Direction { onto, .. }) => vec![(onto, DVec3::ZERO)],
                Some(Condition::DirectionAcross { own, normal }) | Some(Condition::DirectionAtAngle { own, onto: normal, .. }) => {
                    vec![(normal, DVec3::ZERO), (pose.turn * own, DVec3::ZERO)]
                }
                _ => vec![],
            };
            if let Some(found) = self.turned(&which, pose, &about) {
                pose.turn = found.turn;
                held.push(k);
            }
        }
        (pose.turn, held)
    }

    /// With the turn kept, the least slide from `from` that meets the
    /// points, in order; of one that cannot be met, as much as can. What is
    /// to be on something goes first, and what is to be a set way off after
    /// it, as near as that leaves it free to come.
    fn slide(&self, from: Pose) -> (Pose, Vec<usize>) {
        let (mut pose, mut held, fixed) = self.on(from);
        // The ways it is kept from sliding, square to one another.
        let mut basis: Vec<DVec3> = Vec::new();
        let free = |mut v: DVec3, basis: &[DVec3]| {
            for fixed in basis {
                v -= *fixed * v.dot(*fixed);
            }
            v
        };
        for way in fixed {
            if let Some(way) = free(way, &basis).try_normalize().filter(|_| free(way, &basis).length() > 1e-7) {
                basis.push(way);
            }
        }
        for k in (0..self.conditions.len()).filter(|&k| self.conditions[k].is_far()) {
            let condition = self.conditions[k];
            let Some((from, far)) = condition.off(&pose) else { continue };
            // What counts of a step: all of it from a point, and from a
            // line what is across the line.
            let counted = |v: DVec3| match condition {
                Condition::PointBesideLine { way, .. } => v.reject_from_normalized(way),
                _ => v,
            };
            // Along the way it is off by, as far as that is left free, and
            // where that is no way at all, along one that is: the same one
            // every time.
            let mut go = free(from, &basis);
            if counted(go).length() < 1e-9 {
                go = DVec3::AXES.map(|axis| free(axis, &basis)).into_iter().find(|g| counted(*g).length() > 1e-7).unwrap_or(DVec3::ZERO);
            }
            let step = counted(go);
            if step.length() > 1e-9 {
                // |from + t · step| is to be `far`: the nearer of the two
                // ways there, or as near as it comes.
                let (a, b, c) = (step.length_squared(), 2.0 * from.dot(step), from.length_squared() - far * far);
                let inside = b * b - 4.0 * a * c;
                let t = if inside >= 0.0 {
                    let (one, other) = ((-b + inside.sqrt()) / (2.0 * a), (-b - inside.sqrt()) / (2.0 * a));
                    if one.abs() < other.abs() { one } else { other }
                } else {
                    -b / (2.0 * a)
                };
                pose.at += go * t;
                // From there it is kept along the way it is then off by.
                if let Some((out, _)) = condition.off(&pose) {
                    let out = free(out, &basis);
                    if out.length() > 1e-7 {
                        basis.push(out.normalize());
                    }
                }
            }
            if self.met(k, &pose) {
                held.push(k);
            }
        }
        held.sort_unstable();
        (pose, held)
    }

    /// The slide that meets what is to be on something: where the thing
    /// comes to, which of them are met, and the ways it is then kept from
    /// sliding.
    fn on(&self, from: Pose) -> (Pose, Vec<usize>, Vec<DVec3>) {
        let points: Vec<usize> =
            (0..self.conditions.len()).filter(|&k| !self.conditions[k].is_turn() && !self.conditions[k].is_far()).collect();
        let fixes = |which: &[usize]| which.iter().flat_map(|&k| self.conditions[k].fixes(from.turn)).collect::<Vec<_>>();
        let slid = |rows: &[Constraint], from: Pose| {
            self.solve(still(from.turn).into_iter().chain(rows.iter().cloned()), from).map(|p| Pose { at: p.at, turn: from.turn })
        };
        // All at once, which is nearly always how it goes.
        if points.iter().all(|&k| self.met(k, &from)) {
            let fixed = fixes(&points);
            return (from, points, fixed);
        }
        if let Some(pose) = slid(&self.stated(&points), from).filter(|p| points.iter().all(|&k| self.met(k, p))) {
            let fixed = fixes(&points);
            return (pose, points, fixed);
        }
        let (mut pose, mut rows, mut held, mut fixed) = (from, Vec::<Constraint>::new(), Vec::new(), Vec::<DVec3>::new());
        for k in points {
            let asked = self.conditions[k].stated();
            let ways = self.conditions[k].fixes(from.turn);
            let mut with = rows.clone();
            with.extend(asked.iter().cloned());
            let fits = |p: &Pose, held: &[usize]| held.iter().all(|&h| self.met(h, p));
            if self.met(k, &pose) {
                (rows, held) = (with, [held, vec![k]].concat());
                fixed.extend(ways);
            } else if let Some(next) = slid(&with, pose).filter(|p| self.met(k, p) && fits(p, &held)) {
                pose = next;
                rows = with;
                held.push(k);
                fixed.extend(ways);
            } else if asked.len() > 1 {
                for (row, way) in asked.into_iter().zip(ways) {
                    let mut with = rows.clone();
                    with.push(row);
                    if let Some(next) = slid(&with, pose).filter(|p| fits(p, &held)) {
                        pose = next;
                        rows = with;
                        fixed.push(way);
                    }
                }
            }
        }
        (pose, held, fixed)
    }

    /// How the thing can still move with `which` met: how many ways, and
    /// those, as the solver tells them.
    fn left(&self, constraints: impl IntoIterator<Item = Constraint>, pose: &Pose) -> Vec<Motion3> {
        let system = self.system(constraints);
        let mut each = assembly_freedoms(&system, &[DVec3::ZERO, pose.at], &[DQuat::IDENTITY, pose.turn]);
        each.pop().flatten().map(|f| f.motions).unwrap_or_default()
    }

    /// How many ways it can still move, and whether each of them takes some
    /// away that no other does.
    fn count(&self, constraints: impl IntoIterator<Item = Constraint>, pose: &Pose) -> (usize, bool) {
        let system = self.system(constraints);
        let found = diagnose_assembly(&system, &[DVec3::ZERO, pose.at], &[DQuat::IDENTITY, pose.turn]);
        (found.dof.max(0) as usize, found.dependency_groups.is_empty())
    }
}

/// Of ways to slide, as many square to one another that span the same, the
/// same for the same: what is nearest X of them, then Y, then Z.
fn squared(ways: &[DVec3]) -> Vec<DVec3> {
    let clear = |mut v: DVec3, of: &[DVec3]| {
        for w in of {
            v -= *w * v.dot(*w);
        }
        v
    };
    let mut span: Vec<DVec3> = Vec::new();
    for way in ways {
        let rest = clear(*way, &span);
        if rest.length() > 1e-6 {
            span.push(rest.normalize());
        }
    }
    let mut out: Vec<DVec3> = Vec::new();
    for axis in DVec3::AXES {
        let within: DVec3 = span.iter().map(|w| *w * axis.dot(*w)).sum();
        let rest = clear(within, &out);
        if out.len() < span.len() && rest.length() > 1e-6 {
            out.push(rest.normalize());
        }
    }
    out
}

/// The least change from `at` and `turn` that meets `conditions`, those
/// before going before those after: the least turn, about `anchor` (a point of
/// the thing, which stays unless a condition moves it), and then the least
/// slide. With a `pull`, what is left free to slide brings its point to the
/// line of sight. `size` is about how big the thing is.
pub fn solve(conditions: &[Condition], at: DVec3, turn: DQuat, anchor: DVec3, pull: Option<Pull>, size: f64) -> Solution {
    let size = if size.is_finite() && size > 1e-9 { size } else { 100.0 };
    let turn = turn.normalize();
    let held = at + turn * anchor;
    let solver = Solver {
        conditions: conditions.iter().map(|c| c.about(anchor, held, size)).collect(),
        near: NEAR / size,
        solver: ConstraintSolver::with_options(PoseSolveOptions { tolerance: 1e-13, ..PoseSolveOptions::default() }),
    };

    let (turn, turns) = solver.turn(turn);
    let (mut pose, mut points) = solver.slide(Pose { at: DVec3::ZERO, turn });

    // What a slide could not meet, a turn may that what is met leaves: an arm
    // pinned at its middle swings until its end is on the line of a slot, and
    // two bolt holes clock a cover about the first.
    let all = conditions.len();
    for k in 0..all {
        if solver.conditions[k].is_turn() || solver.conditions[k].is_far() || points.contains(&k) {
            continue;
        }
        let mut which = [turns.as_slice(), points.as_slice()].concat();
        let mut about: Vec<(DVec3, DVec3)> = solver
            .left(solver.stated(&which), &pose)
            .iter()
            .filter_map(|motion| match *motion {
                Motion3::Rotate { axis, point } | Motion3::Screw { axis, point, .. } => Some((axis, point)),
                _ => None,
            })
            .collect();
        if about.is_empty() {
            // Nor any turn left, but there may be another way round that
            // meets as much: the end of the arm on the slot's other side.
            let onto = turns.iter().find_map(|&t| match solver.conditions[t] {
                Condition::Direction { onto, .. } => Some(onto),
                _ => None,
            });
            let pin = points.iter().find_map(|&p| match solver.conditions[p] {
                Condition::PointOnLine { own, .. } | Condition::PointOnPoint { own, .. } => Some(pose.place(own)),
                _ => None,
            });
            let Some(pin) = pin else { continue };
            match onto {
                Some(onto) => about.push((onto, pin)),
                None => about.extend(DVec3::AXES.map(|axis| (axis, pin))),
            }
        }
        which.push(k);
        let Some(found) = solver.turned(&which, pose, &about) else { continue };
        let (slid, met) = solver.slide(found);
        // Kept only if it undoes nothing.
        if met.contains(&k) && points.iter().all(|p| met.contains(p)) {
            (pose, points) = (slid, met);
        }
    }

    // How each came out: one that takes away no way of moving is met by those
    // before it.
    let holds = |k: usize| turns.contains(&k) || points.contains(&k);
    let met: Vec<usize> = (0..all).filter(|&k| holds(k)).collect();
    let (mut kept, mut count) = (Vec::new(), 6);
    // Nearly always each does its part, which one look tells.
    let alone = if met.is_empty() { None } else { Some(solver.count(solver.stated(&met), &pose)).filter(|(_, alone)| *alone) };
    let mut states = Vec::with_capacity(all);
    for k in 0..all {
        if !holds(k) {
            let miss = solver.conditions[k].miss(&pose);
            states.push(match solver.conditions[k] {
                Condition::Direction { own, onto } => {
                    // By how much it cannot be, whichever way the thing is
                    // turned: the two are not as far apart on it as asked.
                    let apart = turns.iter().filter_map(|&t| match solver.conditions[t] {
                        Condition::Direction { own: a, onto: b } => Some((angle(own, a) - angle(onto, b)).abs()),
                        _ => None,
                    });
                    let apart = apart.fold(0.0, f64::max);
                    State::Conflict { angle: if apart > ALONG { apart } else { miss }, distance: 0.0 }
                }
                Condition::DirectionAcross { .. } | Condition::DirectionAtAngle { .. } => State::Conflict { angle: miss, distance: 0.0 },
                _ => State::Conflict { angle: 0.0, distance: miss * size },
            });
            continue;
        }
        if alone.is_some() {
            states.push(State::Met);
            continue;
        }
        let mut with = kept.clone();
        with.extend(solver.conditions[k].stated());
        let left = if count == 0 { 0 } else { solver.count(with.iter().cloned(), &pose).0 };
        if left < count {
            (kept, count) = (with, left);
            states.push(State::Met);
        } else {
            states.push(State::Redundant);
        }
    }

    if let Some((left, _)) = alone {
        (kept, count) = (solver.stated(&met), left);
    }

    // What is left free.
    let ways = if count == 0 || met.is_empty() { vec![] } else { solver.left(kept.iter().cloned(), &pose) };
    let sliding = match count {
        0 => vec![],
        6 => DVec3::AXES.map(|direction| Motion3::Translate { direction }).to_vec(),
        _ => solver.left(still(pose.turn).into_iter().chain(kept.iter().cloned()), &pose),
    };
    let slides = squared(
        &sliding.iter().filter_map(|m| if let Motion3::Translate { direction } = m { Some(*direction) } else { None }).collect::<Vec<_>>(),
    );
    let axis = (count == slides.len() + 1)
        .then(|| {
            ways.iter().find_map(|m| match *m {
                Motion3::Rotate { axis, .. } | Motion3::Screw { axis, .. } => Some(axis),
                _ => None,
            })
        })
        .flatten()
        .map(|axis| {
            // The way the direction it is held along goes.
            let along = conditions.iter().find_map(|c| match c {
                Condition::Direction { onto, .. } if onto.cross(axis).length() < 1e-6 => Some(*onto),
                _ => None,
            });
            along.unwrap_or(if axis.dot(DVec3::new(1.0, 1e-3, 1e-6)) < 0.0 { -axis } else { axis })
        });

    let mut to = held + pose.at * size - pose.turn * anchor;
    if let Some(pull) = pull {
        to += drawn(&slides, to + pose.turn * pull.own - pull.origin, pull.direction);
    }
    Solution { at: to, turn: pose.turn, states, count, slides, axis }
}

/// The slide, along one or two ways, that brings what is `off` a point of the
/// line of sight along `sight` nearest to the line; none where that is seen
/// end-on, or edge-on.
fn drawn(slides: &[DVec3], off: DVec3, sight: DVec3) -> DVec3 {
    let across = |v: DVec3| v - sight * v.dot(sight);
    let off = across(off);
    match *slides {
        [way] => {
            let seen = across(way);
            let much = seen.length_squared();
            if much > 1e-4 { way * (-seen.dot(off) / much) } else { DVec3::ZERO }
        }
        [one, other] => {
            let (a, b) = (across(one), across(other));
            let (aa, ab, bb) = (a.dot(a), a.dot(b), b.dot(b));
            let much = aa * bb - ab * ab;
            if much <= 0.0025 {
                return DVec3::ZERO;
            }
            let (x, y) = (-a.dot(off), -b.dot(off));
            one * ((x * bb - y * ab) / much) + other * ((y * aa - x * ab) / much)
        }
        _ => DVec3::ZERO,
    }
}

impl Solution {
    /// As the app reads it: `ANSWER` numbers, and `STATE` for each condition.
    pub fn write(&self, answer: &mut [f64], states: &mut [f64]) {
        answer.fill(0.0);
        self.at.write_to_slice(&mut answer[0..3]);
        answer[3..7].copy_from_slice(&self.turn.to_array());
        answer[7] = self.count as f64;
        answer[8] = self.slides.len() as f64;
        for (k, slide) in self.slides.iter().enumerate() {
            slide.write_to_slice(&mut answer[9 + 3 * k..12 + 3 * k]);
        }
        if let Some(axis) = self.axis {
            answer[18] = 1.0;
            axis.write_to_slice(&mut answer[19..22]);
        }
        for (state, into) in self.states.iter().zip(states.chunks_mut(STATE)) {
            into.copy_from_slice(&match *state {
                State::Met => [0.0; 3],
                State::Redundant => [1.0, 0.0, 0.0],
                State::Conflict { angle, distance } => [2.0, angle, distance],
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const X: DVec3 = DVec3::X;
    const Y: DVec3 = DVec3::Y;
    const Z: DVec3 = DVec3::Z;

    fn at(x: f64, y: f64, z: f64) -> DVec3 {
        DVec3::new(x, y, z)
    }

    fn still_at(conditions: &[Condition], size: f64) -> Solution {
        solve(conditions, DVec3::ZERO, DQuat::IDENTITY, DVec3::ZERO, None, size)
    }

    fn holds(solution: &Solution) -> bool {
        !solution.states.iter().any(|s| matches!(s, State::Conflict { .. }))
    }

    #[test]
    fn a_face_is_laid_on_another_by_the_least_turn_and_slide() {
        let tilt = DQuat::from_rotation_x(0.2);
        let down = tilt * -Z;
        let anchor = at(10.0, 20.0, 30.0);
        let asked = [Condition::Direction { own: down, onto: -Z }, Condition::PointOnPlane { own: anchor, at: 7.0 * Z, normal: Z }];
        let solved = solve(&asked, DVec3::ZERO, DQuat::IDENTITY, anchor, None, 100.0);
        assert_eq!(solved.states, [State::Met, State::Met]);
        assert!((solved.turn.angle_between(DQuat::IDENTITY) - 0.2).abs() < 1e-9);
        assert!((solved.at + solved.turn * anchor - at(10.0, 20.0, 7.0)).length() < 1e-9);
        assert_eq!((solved.count, solved.slides.len()), (3, 2));
        assert!((solved.axis.unwrap() + Z).length() < 1e-9);
    }

    #[test]
    fn the_wrong_way_round_is_turned_right_round() {
        let solved = still_at(&[Condition::Direction { own: X, onto: -X }, Condition::Direction { own: Y, onto: Y }], 10.0);
        assert!(holds(&solved) && solved.count == 3 && solved.axis.is_none());
        assert!((solved.turn * X + X).length() < 1e-9 && (solved.turn * Y - Y).length() < 1e-9);
    }

    #[test]
    fn the_second_of_two_holes_clocks_it_about_the_first() {
        for (to, holds_too) in [(at(30.0, 60.0, 0.0), true), (at(-10.0, 20.0, 0.0), true), (at(30.0, 63.0, 0.0), false)] {
            let asked = [
                Condition::Direction { own: -Z, onto: -Z },
                Condition::PointOnPlane { own: DVec3::ZERO, at: 10.0 * Z, normal: Z },
                Condition::PointOnLine { own: at(5.0, 5.0, 0.0), at: at(30.0, 20.0, 0.0), way: Z },
                Condition::PointOnLine { own: at(45.0, 5.0, 0.0), at: to, way: Z },
            ];
            let solved = still_at(&asked, 50.0);
            assert_eq!(holds(&solved), holds_too, "{to}: {:?}", solved.states);
            assert!((solved.at + solved.turn * at(5.0, 5.0, 0.0) - at(30.0, 20.0, 10.0)).length() < 1e-7);
            assert_eq!(solved.count, usize::from(!holds_too));
        }
    }

    /// Two balls in two seats, with no direction asked at all.
    #[test]
    fn two_points_turn_a_thing_that_nothing_else_turns() {
        let asked =
            [Condition::PointOnPoint { own: DVec3::ZERO, at: at(1.0, 2.0, 3.0) }, Condition::PointOnPoint { own: 40.0 * X, at: at(1.0, 2.0, 43.0) }];
        let solved = still_at(&asked, 40.0);
        assert!(holds(&solved), "{:?}", solved.states);
        assert!((solved.turn * X - Z).length() < 1e-7);
        assert!(solved.count == 1 && solved.slides.is_empty() && solved.axis.unwrap().cross(Z).length() < 1e-6);
    }

    /// What is met is not undone for what comes after, which is told by how
    /// much it misses, and what repeats it is said to.
    #[test]
    fn an_angle_and_a_distance_are_met_the_nearest_way() {
        let flat = [Condition::Direction { own: Z, onto: Z }, Condition::PointOnPlane { own: DVec3::ZERO, at: DVec3::ZERO, normal: Z }];
        let third = PI / 6.0;
        let leaning = Condition::DirectionAtAngle { own: X, onto: X, angle: third };
        // Flat on a table, its X at 30 degrees to the table's: it turns on
        // the table, from 80 degrees round to 30 the same side, and from
        // the other side to 30 that side.
        for (start, sign) in [(80.0_f64, 1.0), (-50.0, -1.0)] {
            let from = DQuat::from_axis_angle(Z, start.to_radians());
            let solved = solve(&[flat[0], flat[1], leaning], at(5.0, 6.0, 7.0), from, DVec3::ZERO, None, 50.0);
            assert_eq!(solved.states, vec![State::Met; 3], "{start}");
            assert!((solved.turn * X - at(third.cos(), sign * third.sin(), 0.0)).length() < 1e-7, "{start}: {:?}", solved.turn * X);
            assert_eq!(solved.count, 2);
        }
        // By itself it is the least turn onto the cone, and leaves five.
        let square = Condition::DirectionAtAngle { own: X, onto: X, angle: FRAC_PI_2 };
        let solved = solve(&[square], DVec3::ZERO, DQuat::from_axis_angle(Z, 20.0_f64.to_radians()), DVec3::ZERO, None, 50.0);
        assert!((solved.turn * X - Y).length() < 1e-7 && solved.count == 5, "{solved:?}");
        // Held along it, it cannot be at 30 degrees to it.
        let solved = still_at(&[Condition::Direction { own: X, onto: X }, Condition::Direction { own: Z, onto: Z }, leaning], 50.0);
        assert!(matches!(solved.states[2], State::Conflict { angle, .. } if (angle - third).abs() < 1e-7), "{:?}", solved.states);

        // A corner 10 from a point: straight to or from it, from wherever.
        let apart = Condition::PointFromPoint { own: DVec3::ZERO, at: DVec3::ZERO, far: 10.0 };
        let solved = solve(&[apart], at(0.0, 30.0, 40.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        assert!((solved.at - at(0.0, 6.0, 8.0)).length() < 1e-7 && holds(&solved) && solved.count == 5, "{solved:?}");
        // On a table as well, it goes over the table to the circle there.
        let table = Condition::PointOnPlane { own: DVec3::ZERO, at: at(0.0, 0.0, 6.0), normal: Z };
        let solved = solve(&[table, apart], at(3.0, 0.0, 0.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        assert!((solved.at - at(8.0, 0.0, 6.0)).length() < 1e-7 && holds(&solved) && solved.count == 4, "{solved:?}");
        // Kept on a line that passes 12 off, it comes as near as that.
        let rail = Condition::PointOnLine { own: DVec3::ZERO, at: at(12.0, 0.0, 0.0), way: Y };
        let solved = solve(&[rail, apart], at(12.0, 5.0, 0.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        assert!((solved.at - at(12.0, 0.0, 0.0)).length() < 1e-7, "{solved:?}");
        assert!(matches!(solved.states[1], State::Conflict { distance, .. } if (distance - 2.0).abs() < 1e-7), "{:?}", solved.states);

        // A pin 4 from an axis and along it: sideways to it, no way up it.
        let beside = Condition::PointBesideLine { own: DVec3::ZERO, at: DVec3::ZERO, way: Z, far: 4.0 };
        let solved = solve(&[Condition::Direction { own: Z, onto: Z }, beside], at(0.0, 9.0, 7.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        assert!((solved.at - at(0.0, 4.0, 7.0)).length() < 1e-7 && holds(&solved) && solved.count == 3, "{solved:?}");
        // On the axis itself any way off is as near: it goes one, the same
        // every time.
        let one = solve(&[beside], at(0.0, 0.0, 7.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        let again = solve(&[beside], at(0.0, 0.0, 7.0), DQuat::IDENTITY, DVec3::ZERO, None, 50.0);
        assert!((one.at.truncate().length() - 4.0).abs() < 1e-7 && one.at == again.at, "{one:?}");
    }

    #[test]
    fn the_first_asked_wins() {
        let plane = |z: f64| Condition::PointOnPlane { own: DVec3::ZERO, at: z * Z, normal: Z };
        let solved = still_at(&[plane(10.0), plane(10.0), plane(13.0)], 10.0);
        assert_eq!(solved.states[..2], [State::Met, State::Redundant]);
        let State::Conflict { distance, .. } = solved.states[2] else { panic!("{:?}", solved.states) };
        assert!((distance - 3.0).abs() < 1e-9 && (solved.at - 10.0 * Z).length() < 1e-9);
    }

    #[test]
    fn what_is_pulled_goes_as_far_as_it_is_free_to() {
        let grip = at(2.0, 3.0, 0.0);
        let table = [Condition::Direction { own: -Z, onto: -Z }, Condition::PointOnPlane { own: DVec3::ZERO, at: 10.0 * Z, normal: Z }];
        let pull = Pull { own: grip, origin: at(25.0, 35.0, 100.0), direction: -Z };
        let solved = solve(&table, DVec3::ZERO, DQuat::IDENTITY, grip, Some(pull), 10.0);
        assert!((solved.at + grip - at(25.0, 35.0, 10.0)).length() < 1e-9);
        let hole = [Condition::Direction { own: Z, onto: Z }, Condition::PointOnLine { own: grip, at: at(30.0, 20.0, 0.0), way: Z }];
        let pull = Pull { own: grip, origin: at(-100.0, 0.0, 42.0), direction: X };
        let solved = solve(&hole, DVec3::ZERO, DQuat::IDENTITY, grip, Some(pull), 10.0);
        assert!((solved.at + grip - at(30.0, 20.0, 42.0)).length() < 1e-9);
    }
}
