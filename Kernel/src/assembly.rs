// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Mated things moved together while one of them is dragged, by gcs.
//!
//! The app says where each thing stands and what holds it to another, in the
//! terms its own mates come to (Sources/Core/MateSolving.swift): a direction
//! of one thing that is to run as a direction of another does, a point of one
//! on a plane, a line or a point of another. Those are stated to the solver
//! as the mates and constraints it has, and a drag is then a session: begun
//! at the press, asked once for each move of the pointer where every thing
//! now stands, and let go at the release. Each answer starts from the last,
//! so a linkage keeps the way it is put together.
//!
//! Every mate is kept, by all the things together: either end of one may give
//! way. What is not to move is said to be fixed, which the first thing listed
//! always is: it is what the others are in. Things joined to one another and
//! tied to nothing that is fixed are adrift: they are dragged too, and nothing
//! says which of them should rather stay. The solver works under a turn of
//! everything, for the reason `askew` gives.
//! Nothing of gcs shows through, so another solver could stand here without
//! the app noticing.

use gcs::SolveStatus;
use gcs::rigid3d::{Constraint, ConstraintKind, ConstraintSystem, Cursor, Face, Grip, Motion, Relation};
use glam::{DQuat, DVec3};
use serde::Deserialize;

type Outcome<T> = Result<T, String>;

/// How many numbers say where a thing stands: where its origin is, and how it
/// is turned, a quaternion `x, y, z, w`.
pub const POSE: usize = 7;

/// What holds one thing to another. `a` and `b` are places in the list of
/// things; `at` and `way` are of `a`, in its own coordinates, and `onto` and
/// `along` of `b`, in its own.
#[derive(Deserialize, Clone, Debug)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Held {
    /// `a` stays where it is.
    Fixed { a: usize },
    /// The plane of `a` through `at` across `way` lies in that of `b` through
    /// `onto` across `along`: facing it, or facing the same way if `same`.
    Planes { a: usize, b: usize, at: [f64; 3], way: [f64; 3], onto: [f64; 3], along: [f64; 3], same: bool },
    /// The line of `a` through `at` along `way` is that of `b` through `onto`
    /// along `along`: running the same way if `same`, or against it.
    Axes { a: usize, b: usize, at: [f64; 3], way: [f64; 3], onto: [f64; 3], along: [f64; 3], same: bool },
    /// `way` of `a` runs as `along` of `b` does.
    Direction { a: usize, b: usize, way: [f64; 3], along: [f64; 3] },
    /// `at` of `a` is in the plane of `b` through `onto` across `along`.
    PointPlane { a: usize, b: usize, at: [f64; 3], onto: [f64; 3], along: [f64; 3] },
    /// `at` of `a` is on the line of `b` through `onto` along `along`.
    PointLine { a: usize, b: usize, at: [f64; 3], onto: [f64; 3], along: [f64; 3] },
    /// `at` of `a` is `onto` of `b`.
    Points { a: usize, b: usize, at: [f64; 3], onto: [f64; 3] },
    /// `way` of `a` is at `angle`, in radians, to `along` of `b`.
    Angle { a: usize, b: usize, way: [f64; 3], along: [f64; 3], angle: f64 },
    /// `at` of `a` is `far` from `onto` of `b`.
    Apart { a: usize, b: usize, at: [f64; 3], onto: [f64; 3], far: f64 },
    /// `at` of `a` is `far` from the line of `b` through `onto` along `along`.
    Beside { a: usize, b: usize, at: [f64; 3], onto: [f64; 3], along: [f64; 3], far: f64 },
    /// `a` stands to `b` as `at` and `turn` say: where `b` stands, and from
    /// there moved by them, `turn` as x, y, z and w.
    Locked { a: usize, b: usize, at: [f64; 3], turn: [f64; 4] },
    /// What is `a`'s, through `at` and across or along `way`, is the mirror
    /// image of what is `b`'s, through `onto` and across or along `along`, in
    /// the plane of `c` through `about` across `across`. Two points have no
    /// `way` and `along`.
    Mirror {
        a: usize,
        b: usize,
        c: usize,
        what: Mirrored,
        at: [f64; 3],
        #[serde(default)]
        way: [f64; 3],
        onto: [f64; 3],
        #[serde(default)]
        along: [f64; 3],
        about: [f64; 3],
        across: [f64; 3],
    },
}

/// What a mirror shows of one thing in another.
#[derive(Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Mirrored {
    Planes,
    Axes,
    Points,
}

/// The things, what holds them, and the one that is taken hold of.
#[derive(Deserialize, Clone, Debug)]
pub struct Problem {
    /// Where each thing stands. The first is what the others are in.
    pub things: Vec<[f64; POSE]>,
    pub held: Vec<Held>,
    /// The thing in hand, the point of it under the pointer, in its own
    /// coordinates, and about how big it is.
    pub grip: usize,
    pub at: [f64; 3],
    pub size: f64,
}

/// What one move of the pointer came to.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    /// Whether the thing in hand is where the pointer asked. If not, it is as
    /// near as what holds it lets it come.
    pub reached: bool,
    /// How far short of there it is.
    pub short: f64,
    /// Whether the solver came to an answer. Where it did not, the things are
    /// where they last were when it did.
    pub solved: bool,
}

/// A drag under way.
pub struct Drag {
    motion: Motion,
    grip: Grip,
    size: f64,
}

/// A turn of everything, the part with it, that the solver works under and
/// no answer shows.
///
/// A model stands square to its axes far more often than not, and there a
/// mate's equations do not depend at all on some of the ways a thing can
/// move: a face that looks straight up says nothing of a slide along x. The
/// solver follows a drag by how much those dependences change from one step
/// to the next, each measured against itself (`gcs::follow`), so one that is
/// exactly nothing before a step and the least thing after it reads as a
/// change of the whole, however short the step, and the step is refused:
/// two things mated face to face, held by nothing square to them, did not
/// move at all. Turned so that nothing is square to the axes, every such
/// dependence is something to begin with.
fn askew() -> DQuat {
    DQuat::from_axis_angle(DVec3::new(0.37, -0.52, 0.77).normalize(), 0.83)
}

fn v(of: [f64; 3]) -> DVec3 {
    DVec3::from_array(of)
}

fn line(origin: [f64; 3], axis: [f64; 3]) -> Face {
    Face::Cylinder { origin: v(origin), axis: v(axis), radius: 0.0 }
}

fn mate(b: usize, of_b: Face, a: usize, of_a: Face, relation: Relation, flipped: bool) -> Constraint {
    Constraint::new(ConstraintKind::Mate { body1: b, face1: of_b, body2: a, face2: of_a, relation, flipped })
}

impl Drag {
    /// A drag of `problem`, as its JSON.
    pub fn begin(json: &str) -> Outcome<Drag> {
        let problem: Problem = serde_json::from_str(json).map_err(|e| format!("the things to drag could not be read: {e}"))?;
        Self::of(&problem)
    }

    pub fn of(problem: &Problem) -> Outcome<Drag> {
        let count = problem.things.len();
        if count < 2 {
            return Err("there is nothing to drag".into());
        }
        if problem.grip == 0 || problem.grip >= count {
            return Err("what is taken hold of is not one of the things".into());
        }
        let positions: Vec<DVec3> = problem.things.iter().map(|p| DVec3::new(p[0], p[1], p[2])).collect();
        let rotations: Vec<DQuat> = problem.things.iter().map(|p| DQuat::from_xyzw(p[3], p[4], p[5], p[6]).normalize()).collect();
        if positions.iter().any(|p| !p.is_finite()) || rotations.iter().any(|q| !q.is_finite()) {
            return Err("a thing stands nowhere".into());
        }
        // What is held is said in each thing's own coordinates, so only
        // where the things stand is turned.
        let askew = askew();
        let positions: Vec<DVec3> = positions.iter().map(|&p| askew * p).collect();
        let rotations: Vec<DQuat> = rotations.iter().map(|&q| (askew * q).normalize()).collect();
        let mut system = ConstraintSystem::with_components(count);
        system.add_constraint(Constraint::fixed_with_orientation(0, positions[0], rotations[0]));
        let touch = Relation::Touch { gap: 0.0 };
        for held in &problem.held {
            let among = match held {
                Held::Fixed { a } => [*a, *a, *a],
                Held::Planes { a, b, .. }
                | Held::Axes { a, b, .. }
                | Held::Direction { a, b, .. }
                | Held::PointPlane { a, b, .. }
                | Held::PointLine { a, b, .. }
                | Held::Points { a, b, .. }
                | Held::Angle { a, b, .. }
                | Held::Apart { a, b, .. }
                | Held::Beside { a, b, .. }
                | Held::Locked { a, b, .. } => [*a, *b, *b],
                Held::Mirror { a, b, c, .. } => [*a, *b, *c],
            };
            if among.iter().any(|&thing| thing >= count) {
                return Err("something is held to a thing that is not there".into());
            }
            let constraint = match *held {
                Held::Fixed { a } => Constraint::fixed_with_orientation(a, positions[a], rotations[a]),
                Held::Planes { a, b, at, way, onto, along, same } => mate(
                    b,
                    Face::Plane { origin: v(onto), normal: v(along) },
                    a,
                    Face::Plane { origin: v(at), normal: v(way) },
                    touch,
                    same,
                ),
                Held::Axes { a, b, at, way, onto, along, same } => {
                    mate(b, line(onto, along), a, line(at, way), Relation::Concentric, !same)
                }
                Held::Direction { a, b, way, along } => Constraint::parallel(a, v(way), b, v(along)),
                Held::PointPlane { a, b, at, onto, along } => Constraint::point_on_plane(b, v(onto), v(along), a, v(at)),
                Held::PointLine { a, b, at, onto, along } => mate(
                    b,
                    line(onto, along),
                    a,
                    Face::Sphere { center: v(at), radius: 0.0 },
                    Relation::Concentric,
                    false,
                ),
                Held::Points { a, b, at, onto } => Constraint::coincident(a, v(at), b, v(onto)),
                Held::Angle { a, b, way, along, angle } => Constraint::angle(a, v(way), b, v(along), angle),
                Held::Apart { a, b, at, onto, far } => Constraint::distance(a, v(at), b, v(onto), far),
                // A point and a line, of no radius: the gap is how far apart.
                Held::Beside { a, b, at, onto, along, far } => mate(
                    b,
                    line(onto, along),
                    a,
                    Face::Sphere { center: v(at), radius: 0.0 },
                    Relation::Touch { gap: far },
                    false,
                ),
                Held::Locked { a, b, at, turn } => {
                    let turn = DQuat::from_xyzw(turn[0], turn[1], turn[2], turn[3]);
                    if !turn.is_finite() || turn.length_squared() < 1.0e-12 {
                        return Err("a lock has no turn".into());
                    }
                    Constraint::lock(b, a, v(at), turn.normalize())
                }
                Held::Mirror { a, b, c, what, at, way, onto, along, about, across } => {
                    let face = |through: [f64; 3], facing: [f64; 3]| match what {
                        Mirrored::Planes => Face::Plane { origin: v(through), normal: v(facing) },
                        Mirrored::Axes => line(through, facing),
                        Mirrored::Points => Face::Sphere { center: v(through), radius: 0.0 },
                    };
                    Constraint::symmetric(b, face(onto, along), a, face(at, way), c, Face::Plane { origin: v(about), normal: v(across) })
                }
            };
            system
                .try_add_constraint(constraint)
                .map_err(|errors| format!("a mate is not one the solver takes: {errors:?}"))?;
        }
        let motion = Motion::new(&system, positions, rotations);
        let grip = Grip { body: problem.grip, point: v(problem.at) };
        let size = if problem.size.is_finite() && problem.size > 0.0 { problem.size } else { 1.0 };
        Ok(Drag { motion, grip, size })
    }

    /// How many things there are, the first included.
    #[cfg(test)]
    pub fn count(&self) -> usize {
        self.motion.poses().0.len()
    }

    /// Where every thing now stands, `POSE` numbers each.
    pub fn poses(&self, into: &mut [f64]) {
        let (positions, rotations) = self.motion.poses();
        let back = askew().inverse();
        for (k, (p, q)) in positions.iter().zip(&rotations).enumerate() {
            let (p, q) = (back * *p, (back * *q).normalize());
            let Some(pose) = into.get_mut(k * POSE..(k + 1) * POSE) else { return };
            pose.copy_from_slice(&[p.x, p.y, p.z, q.x, q.y, q.z, q.w]);
        }
    }

    fn frame(&mut self, drags: &[(Grip, Cursor)]) -> Frame {
        let frame = self.motion.drag_to(drags);
        Frame {
            reached: frame.reached,
            short: if frame.tracking_error.is_finite() { frame.tracking_error } else { -1.0 },
            solved: matches!(
                frame.status,
                SolveStatus::Converged | SolveStatus::ConvergedToPrecision | SolveStatus::BranchFlip
            ),
        }
    }

    /// The pointer is on the line of sight through `origin` along
    /// `direction`: the point taken hold of comes under it, or as near as
    /// what holds the thing lets it, and the rest go along as far as that
    /// takes.
    pub fn pull(&mut self, origin: [f64; 3], direction: [f64; 3]) -> Frame {
        let askew = askew();
        let cursor = Cursor::On { origin: askew * v(origin), direction: askew * v(direction) };
        self.frame(&[(self.grip, cursor)])
    }

    /// The thing in hand is to stand at `pose`, turned as that says: it is
    /// brought there, or as near as it goes, by three points of it.
    pub fn bring(&mut self, pose: [f64; POSE]) -> Frame {
        let at = DVec3::new(pose[0], pose[1], pose[2]);
        let turned = DQuat::from_xyzw(pose[3], pose[4], pose[5], pose[6]).normalize();
        if !at.is_finite() || !turned.is_finite() {
            return Frame { reached: false, short: -1.0, solved: false };
        }
        let (at, turned) = (askew() * at, (askew() * turned).normalize());
        let points = [self.grip.point, self.grip.point + DVec3::X * self.size, self.grip.point + DVec3::Y * self.size];
        let drags = points.map(|point| (Grip { body: self.grip.body, point }, Cursor::At(at + turned * point)));
        self.frame(&drags)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const O: [f64; 3] = [0.0, 0.0, 0.0];
    const X: [f64; 3] = [1.0, 0.0, 0.0];
    const Y: [f64; 3] = [0.0, 1.0, 0.0];
    const Z: [f64; 3] = [0.0, 0.0, 1.0];
    const DOWN: [f64; 3] = [0.0, 0.0, -1.0];

    fn stood(x: f64, y: f64, z: f64) -> [f64; POSE] {
        [x, y, z, 0.0, 0.0, 0.0, 1.0]
    }

    fn turned(at: [f64; 3], about_z: f64) -> [f64; POSE] {
        let q = DQuat::from_rotation_z(about_z);
        [at[0], at[1], at[2], q.x, q.y, q.z, q.w]
    }

    fn poses(drag: &Drag) -> (Vec<DVec3>, Vec<DQuat>) {
        let mut numbers = vec![0.0; drag.count() * POSE];
        drag.poses(&mut numbers);
        let each = numbers.chunks(POSE);
        (
            each.clone().map(|p| DVec3::new(p[0], p[1], p[2])).collect(),
            each.map(|p| DQuat::from_xyzw(p[3], p[4], p[5], p[6])).collect(),
        )
    }

    fn about_z(q: DQuat) -> f64 {
        let x = q * DVec3::X;
        x.y.atan2(x.x)
    }

    /// A pin in a hole, seated: one axis, and a point of each together.
    fn inserted(a: usize, at: [f64; 3], b: usize, onto: [f64; 3]) -> [Held; 2] {
        [Held::Axes { a, b, at, way: Z, onto, along: Z, same: true }, Held::Points { a, b, at, onto }]
    }

    /// The pointer over `to`, seen along `sight`.
    fn over(to: DVec3, sight: DVec3) -> ([f64; 3], [f64; 3]) {
        ((to - sight * 500.0).to_array(), sight.to_array())
    }

    #[test]
    fn a_lid_slides_on_its_plate_and_does_not_leave_it() {
        // Face to face, the lid 2 above the plate's top.
        let held = vec![Held::Planes { a: 1, b: 0, at: O, way: DOWN, onto: [0.0, 0.0, 2.0], along: Z, same: false }];
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 2.0)], held, grip: 1, at: [0.0, 0.0, 1.0], size: 10.0 };
        let mut drag = Drag::of(&problem).unwrap();
        let sight = DVec3::new(-0.5, 0.6, -0.62).normalize();
        for k in 1..=20 {
            let (origin, direction) = over(DVec3::new(f64::from(k), -0.5 * f64::from(k), 3.0), sight);
            let frame = drag.pull(origin, direction);
            assert!(frame.solved && frame.reached, "{frame:?}");
            let (at, turn) = poses(&drag);
            assert!((at[1].z - 2.0).abs() < 1e-9 && (turn[1] * DVec3::Z - DVec3::Z).length() < 1e-9);
        }
        assert!(poses(&drag).0[1].truncate().length() > 5.0);
        // Straight off it, seen from the side: it stays, and says so.
        let before = poses(&drag).0[1];
        let frame = drag.pull([before.x, -500.0, 40.0], Y);
        assert!(frame.solved && !frame.reached && frame.short > 30.0, "{frame:?}");
        assert!((poses(&drag).0[1] - before).length() < 1e-6);
    }

    #[test]
    fn planes_that_face_the_same_way_stay_level() {
        // Flush, the second 3 above the first's face: both look up.
        let held = vec![Held::Planes { a: 1, b: 0, at: O, way: Z, onto: [0.0, 0.0, 3.0], along: Z, same: true }];
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), stood(4.0, 0.0, 3.0)], held, grip: 1, at: O, size: 10.0 };
        let mut drag = Drag::of(&problem).unwrap();
        let frame = drag.pull([9.0, 2.0, 500.0], DOWN);
        assert!(frame.solved && frame.reached, "{frame:?}");
        let (at, turn) = poses(&drag);
        assert!((at[1] - DVec3::new(9.0, 2.0, 3.0)).length() < 1e-8, "{:?}", at[1]);
        assert!((turn[1] * DVec3::Z - DVec3::Z).length() < 1e-9);
    }

    #[test]
    fn an_axis_keeps_its_way_round() {
        // Coaxial about the ground's X, the thing's own Z along it: against it.
        let against = DQuat::from_rotation_y(-std::f64::consts::FRAC_PI_2);
        let held = vec![Held::Axes { a: 1, b: 0, at: O, way: Z, onto: O, along: X, same: false }];
        let things = vec![stood(0.0, 0.0, 0.0), [5.0, 0.0, 0.0, against.x, against.y, against.z, against.w]];
        let mut drag = Drag::of(&Problem { things, held, grip: 1, at: [1.0, 0.0, 0.0], size: 10.0 }).unwrap();
        for k in 1..=10 {
            let frame = drag.pull([5.0 + f64::from(k), -500.0, 1.0], Y);
            assert!(frame.solved, "{frame:?}");
        }
        let (at, turn) = poses(&drag);
        assert!(at[1].y.abs() < 1e-8 && at[1].z.abs() < 1e-8 && at[1].x > 10.0, "{:?}", at[1]);
        assert!((turn[1] * DVec3::Z + DVec3::X).length() < 1e-8);
    }

    #[test]
    fn a_hinge_is_swung_by_its_free_end() {
        let problem = Problem {
            things: vec![stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 0.0)],
            held: inserted(1, O, 0, O).to_vec(),
            grip: 1,
            at: [100.0, 0.0, 10.0],
            size: 100.0,
        };
        let mut drag = Drag::of(&problem).unwrap();
        let sight = DVec3::new(-0.5, -0.6, -0.62).normalize();
        for k in 1..=90 {
            let angle = f64::from(k).to_radians();
            let (origin, direction) = over(DVec3::new(100.0 * angle.cos(), 100.0 * angle.sin(), 10.0), sight);
            let frame = drag.pull(origin, direction);
            assert!(frame.solved && frame.reached, "{k}: {frame:?}");
            let (at, turn) = poses(&drag);
            assert!(at[1].length() < 1e-8 && (about_z(turn[1]) - angle).abs() < 1e-6);
        }
    }

    /// The shaft of the widget on its cap, a handle through the shaft.
    fn widget(cap_fixed: bool) -> Problem {
        let mut held = vec![
            Held::Planes { a: 2, b: 1, at: O, way: DOWN, onto: [0.0, 0.0, 5.0], along: Z, same: false },
            Held::Axes { a: 3, b: 2, at: O, way: X, onto: [0.0, 0.0, 40.0], along: X, same: true },
        ];
        if cap_fixed {
            held.push(Held::Fixed { a: 1 });
        }
        Problem {
            things: vec![stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 5.0), stood(0.0, 0.0, 45.0)],
            held,
            grip: 2,
            at: [0.0, 0.0, 20.0],
            size: 40.0,
        }
    }

    #[test]
    fn what_is_fixed_stays_and_what_is_not_comes_along() {
        // Up its axis, from the front: the one way its mate forbids.
        let mut drag = Drag::of(&widget(false)).unwrap();
        for k in 1..=30 {
            assert!(drag.pull([0.0, -500.0, 25.0 + f64::from(k)], Y).reached);
        }
        let (at, _) = poses(&drag);
        // (Each to a hundredth: nothing holds the three upright, and they
        // lean by a ten-thousandth of a turn on the way.)
        for (body, z) in [(1, 30.0), (2, 35.0), (3, 75.0)] {
            assert!((at[body] - DVec3::new(0.0, 0.0, z)).length() < 1e-2, "{body}: {:?}", at[body]);
        }

        let mut drag = Drag::of(&widget(true)).unwrap();
        let mut last = None;
        for k in 1..=30 {
            last = Some(drag.pull([0.0, -500.0, 25.0 + f64::from(k)], Y));
        }
        let last = last.unwrap();
        assert!(last.solved && !last.reached && (last.short - 30.0).abs() < 1e-6, "{last:?}");
        let (at, _) = poses(&drag);
        assert!(at[1].length() < 1e-9 && (at[2] - DVec3::new(0.0, 0.0, 5.0)).length() < 1e-6);
        // Across, it slides on the cap, and the handle with it.
        for k in 1..=30 {
            assert!(drag.pull([500.0, f64::from(k), 25.0], [-1.0, 0.0, 0.0]).reached);
        }
        let (at, _) = poses(&drag);
        assert!(at[1].length() < 1e-9 && (at[2].y - 30.0).abs() < 1e-6 && (at[3].y - 30.0).abs() < 1e-6, "{at:?}");
    }

    #[test]
    fn a_thing_is_brought_to_where_it_is_to_stand() {
        let mut drag = Drag::of(&widget(true)).unwrap();
        // On the cap still, turned a quarter and slid: all of that is allowed.
        let frame = drag.bring(turned([12.0, -7.0, 5.0], 0.5));
        assert!(frame.solved && frame.reached, "{frame:?}");
        let (at, turn) = poses(&drag);
        assert!((at[2] - DVec3::new(12.0, -7.0, 5.0)).length() < 1e-6 && (about_z(turn[2]) - 0.5).abs() < 1e-6);
        // The handle is still through the shaft.
        let hole = at[2] + turn[2] * DVec3::new(0.0, 0.0, 40.0);
        let along = turn[2] * DVec3::X;
        assert!(((at[3] - hole).cross(along)).length() < 1e-6 && (turn[3] * DVec3::X - along).length() < 1e-6);
        // Off the cap it does not go.
        let frame = drag.bring(stood(12.0, -7.0, 9.0));
        assert!(!frame.reached && (poses(&drag).0[2].z - 5.0).abs() < 1e-6, "{frame:?}");
    }

    /// Ground, crank, coupler and rocker, each hinge a pin in a hole.
    fn four_bar([ground, crank, coupler, rocker]: [f64; 4], crank_at: f64, coupler_at: f64, rocker_at: f64) -> Problem {
        let mut held = Vec::new();
        held.extend(inserted(1, O, 0, O));
        held.extend(inserted(2, O, 1, [crank, 0.0, 0.0]));
        held.extend(inserted(3, [rocker, 0.0, 0.0], 2, [coupler, 0.0, 0.0]));
        held.extend(inserted(3, O, 0, [ground, 0.0, 0.0]));
        let pin = DQuat::from_rotation_z(crank_at) * DVec3::X * crank;
        Problem {
            things: vec![
                stood(0.0, 0.0, 0.0),
                turned(O, crank_at),
                turned(pin.to_array(), coupler_at),
                turned([ground, 0.0, 0.0], rocker_at),
            ],
            held,
            grip: 1,
            at: [crank, 0.0, 0.0],
            size: crank,
        }
    }

    #[test]
    fn a_four_bar_goes_round_by_its_crank_and_keeps_its_way_up() {
        let lengths = [100.0, 25.0, 87.5, 75.0];
        let mut drag = Drag::of(&four_bar(lengths, 1.0, 0.3, 1.9)).unwrap();
        // The first frame puts it together from that rough start.
        let from = 1.0;
        let side = |drag: &Drag| {
            let (at, turn) = poses(drag);
            let far = at[2] + turn[2] * DVec3::X * lengths[2];
            (far - at[2]).cross(DVec3::X * lengths[0] - at[2]).z.signum()
        };
        let pin = |angle: f64| [25.0 * angle.cos(), 25.0 * angle.sin(), 500.0];
        assert!(drag.pull(pin(from), DOWN).solved);
        let (began, first) = (poses(&drag), side(&drag));
        for step in [1.0_f64, 30.0] {
            let frames = (360.0 / step) as usize;
            for k in 1..=frames {
                let frame = drag.pull(pin(from + (step * k as f64).to_radians()), DOWN);
                assert!(frame.solved && frame.reached, "{step}, {k}: {frame:?}");
                assert_eq!(side(&drag), first, "{step}, {k}");
            }
            let now = poses(&drag);
            for body in 1..=3 {
                assert!((now.0[body] - began.0[body]).length() < 1e-5 && now.1[body].angle_between(began.1[body]) < 1e-6);
            }
        }
    }

    #[test]
    fn a_slider_stops_at_the_end_of_its_stroke_and_comes_back() {
        let (crank, rod) = (25.0, 75.0);
        let mut held = Vec::new();
        held.extend(inserted(1, O, 0, O));
        held.extend(inserted(2, O, 1, [crank, 0.0, 0.0]));
        held.extend(inserted(3, O, 2, [rod, 0.0, 0.0]));
        held.push(Held::Axes { a: 3, b: 0, at: O, way: X, onto: O, along: X, same: true });
        let pin = DQuat::from_rotation_z(1.0) * DVec3::X * crank;
        let reach = (rod * rod - pin.y * pin.y).sqrt();
        let rod_at = (-pin.y).atan2(reach);
        let things = vec![stood(0.0, 0.0, 0.0), turned(O, 1.0), turned(pin.to_array(), rod_at), stood(pin.x + reach, 0.0, 0.0)];
        let mut drag = Drag::of(&Problem { things, held, grip: 3, at: O, size: 10.0 }).unwrap();
        let from = pin.x + reach;
        let mut furthest = 0.0_f64;
        for k in 1..=60 {
            let x = from + (130.0 - from) * f64::from(k) / 60.0;
            let frame = drag.pull([x, 0.0, 500.0], DOWN);
            assert!(frame.solved, "{frame:?}");
            furthest = furthest.max(poses(&drag).0[3].x);
        }
        assert!(furthest <= crank + rod && furthest > 0.99 * (crank + rod), "{furthest}");
        for k in 1..=60 {
            drag.pull([130.0 - 60.0 * f64::from(k) / 60.0, 0.0, 500.0], DOWN);
        }
        let (at, _) = poses(&drag);
        assert!((at[3].x - 70.0).abs() < 1e-6 && at[2].y > 0.0, "{at:?}");
    }

    #[test]
    fn one_mate_more_than_it_takes_does_not_stop_a_drag() {
        // A flange on two bolts, on a table: it cannot move, and nothing fails.
        let held = vec![
            Held::Planes { a: 1, b: 0, at: O, way: DOWN, onto: O, along: Z, same: false },
            Held::Axes { a: 1, b: 0, at: [-20.0, 0.0, 0.0], way: Z, onto: O, along: Z, same: true },
            Held::Axes { a: 1, b: 0, at: [20.0, 0.0, 0.0], way: Z, onto: [40.0, 0.0, 0.0], along: Z, same: true },
        ];
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), stood(20.0, 0.0, 0.0)], held, grip: 1, at: [0.0, 10.0, 5.0], size: 40.0 };
        let mut drag = Drag::of(&problem).unwrap();
        let frame = drag.pull([80.0, 90.0, 500.0], DOWN);
        assert!(frame.solved && !frame.reached, "{frame:?}");
        assert!((poses(&drag).0[1] - DVec3::new(20.0, 0.0, 0.0)).length() < 1e-9);
    }

    #[test]
    fn a_group_tied_to_nothing_is_dragged_too_and_drifts() {
        // A lid on a base, taken hold of off its middle and slid across.
        let pair = |more: Vec<Held>| {
            let mut held = vec![Held::Planes { a: 1, b: 2, at: [0.0, 0.0, 10.0], way: Z, onto: O, along: DOWN, same: false }];
            held.extend(more);
            let things = vec![stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 0.0), stood(80.0, 0.0, 10.0)];
            Drag::of(&Problem { things, held, grip: 2, at: [10.0, 5.0, 5.0], size: 20.0 }).unwrap()
        };
        let across = |drag: &mut Drag| drag.pull([120.0, 5.0, 400.0], DOWN);
        let under = |drag: &Drag| {
            let (at, turn) = poses(drag);
            ((at[2] + turn[2] * DVec3::new(10.0, 5.0, 5.0)).truncate() - glam::DVec2::new(120.0, 5.0)).length()
        };
        // The base on the ground, free to slide over it: the lid goes, and
        // the base, which nothing asks to move, stays.
        let on_ground = Held::Planes { a: 1, b: 0, at: O, way: DOWN, onto: O, along: Z, same: false };
        let mut drag = pair(vec![on_ground]);
        let frame = across(&mut drag);
        let (at, turn) = poses(&drag);
        assert!(frame.solved && frame.reached && under(&drag) < 1e-6, "{frame:?}");
        assert!(at[1].length() < 1e-4 && (at[2].z - 10.0).abs() < 1e-9 && (turn[2] * DVec3::Z - DVec3::Z).length() < 1e-9);
        // The base anchored: the same, and the base not at all.
        let mut drag = pair(vec![Held::Fixed { a: 1 }]);
        assert!(across(&mut drag).reached && poses(&drag).0[1].length() < 1e-12);
        // Tied to nothing, the lid still comes under the pointer and is
        // still on the base. But nothing says the base should stay, and it
        // does not quite: this is the drift that an anchor is for.
        let mut drag = pair(vec![]);
        let frame = across(&mut drag);
        let (at, turn) = poses(&drag);
        assert!(frame.solved && frame.reached && under(&drag) < 1e-6, "{frame:?}");
        let (top, foot) = (at[1] + turn[1] * DVec3::new(0.0, 0.0, 10.0), at[2]);
        assert!((turn[1] * DVec3::Z).dot(foot - top).abs() < 1e-8 && (turn[1] * DVec3::Z - turn[2] * DVec3::Z).length() < 1e-8);
        assert!(at[1].length() > 1e-3, "{:?}", at[1]);
    }

    #[test]
    fn things_square_to_the_axes_are_moved() {
        // A shaft's end on the floor of a cap's pocket, a handle in a hole
        // of the cap, and only the handle held level with the part: all of
        // it square to the axes, as a model is, which the solver cannot
        // follow a step from (see `askew`). Pulled across and pulled up, by
        // the shaft and by the cap, it comes.
        let held = || {
            vec![
                Held::Planes { a: 1, b: 2, at: [0.0, 0.0, 6.0], way: Z, onto: [0.0, 0.0, 12.0], along: DOWN, same: false },
                Held::Axes { a: 3, b: 2, at: O, way: X, onto: [0.0, 0.0, 6.0], along: X, same: true },
                Held::Planes { a: 3, b: 0, at: O, way: Y, onto: O, along: Y, same: true },
            ]
        };
        let things = vec![stood(0.0, 0.0, 0.0), stood(0.0, 0.0, 6.25), stood(0.0, 0.0, 0.25), stood(6.7, 0.0, 6.25)];
        let sight = DVec3::new(-0.5, 0.6, -0.62).normalize();
        for grip in [1, 2] {
            for way in [DVec3::new(3.0, 2.0, 0.0), DVec3::new(0.0, 0.0, 4.0)] {
                let at = [1.0, 0.5, 2.0];
                let mut drag = Drag::of(&Problem { things: things.clone(), held: held(), grip, at, size: 20.0 }).unwrap();
                let start = DVec3::from_array(things[grip][..3].try_into().unwrap()) + DVec3::from_array(at);
                for k in 1..=10 {
                    let (origin, direction) = over(start + way * f64::from(k) * 0.3, sight);
                    let frame = drag.pull(origin, direction);
                    assert!(frame.solved && frame.reached, "{grip} {way:?} {k}: {frame:?}");
                }
                // Still together: the shaft's end in the floor's plane, and
                // the handle level.
                let (at, turn) = poses(&drag);
                let (end, floor) = (at[1] + turn[1] * DVec3::new(0.0, 0.0, 6.0), at[2] + turn[2] * DVec3::new(0.0, 0.0, 12.0));
                assert!((turn[2] * DVec3::Z).dot(end - floor).abs() < 1e-7 && at[3].y.abs() < 1e-7);
                assert!((at[grip] - DVec3::from_array(things[grip][..3].try_into().unwrap())).length() > 1.0);
            }
        }
    }

    #[test]
    fn what_cannot_be_dragged_is_refused() {
        assert!(Drag::begin("{").is_err());
        let mut problem = widget(true);
        problem.grip = 0;
        assert!(Drag::of(&problem).is_err());
        problem.grip = 2;
        problem.held.push(Held::Points { a: 9, b: 1, at: O, onto: O });
        assert!(Drag::of(&problem).is_err());
    }

    #[test]
    fn a_lock_takes_the_other_along() {
        // A slider on the ground's plane, and a rider locked to it, 5 along
        // and a quarter turn round.
        let quarter = DQuat::from_rotation_z(std::f64::consts::FRAC_PI_2);
        let held = vec![
            Held::Planes { a: 1, b: 0, at: O, way: Z, onto: O, along: Z, same: true },
            Held::Locked { a: 2, b: 1, at: [5.0, 0.0, 0.0], turn: [quarter.x, quarter.y, quarter.z, quarter.w] },
        ];
        for grip in [1, 2] {
            let things = vec![stood(0.0, 0.0, 0.0), stood(1.0, 2.0, 0.0), turned([6.0, 2.0, 0.0], std::f64::consts::FRAC_PI_2)];
            let mut drag = Drag::of(&Problem { things, held: held.clone(), grip, at: O, size: 10.0 }).unwrap();
            for k in 1..=10 {
                let frame = drag.pull([1.0 + f64::from(k), 2.0 + 0.5 * f64::from(k), 500.0], DOWN);
                assert!(frame.solved && frame.reached, "{grip} {k}: {frame:?}");
            }
            let (at, turn) = poses(&drag);
            assert!((at[2] - (at[1] + turn[1] * DVec3::new(5.0, 0.0, 0.0))).length() < 1e-7, "{grip}: {at:?}");
            assert!((turn[2] * DVec3::X - turn[1] * DVec3::Y).length() < 1e-7 && at[1].z.abs() < 1e-8);
            assert!((at[grip] - DVec3::new(11.0, 7.0, 0.0)).length() < 1e-6, "{grip}: {at:?}");
        }
    }

    #[test]
    fn a_point_stays_as_far_from_a_point_and_from_a_line() {
        // An arm's end 10 from the ground's origin: pulled away, it comes
        // as near the pointer as 10 off lets it.
        let held = vec![Held::Apart { a: 1, b: 0, at: O, onto: O, far: 10.0 }];
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), stood(10.0, 0.0, 0.0)], held, grip: 1, at: O, size: 10.0 };
        let mut drag = Drag::of(&problem).unwrap();
        for k in 1..=10 {
            let frame = drag.pull([10.0, f64::from(k), 500.0], DOWN);
            assert!(frame.solved, "{k}: {frame:?}");
            assert!((poses(&drag).0[1].length() - 10.0).abs() < 1e-7);
        }
        assert!(poses(&drag).0[1].y > 5.0);

        // And 4 from the ground's Z, any way up it.
        let held = vec![Held::Beside { a: 1, b: 0, at: O, onto: O, along: Z, far: 4.0 }];
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), stood(4.0, 0.0, 1.0)], held, grip: 1, at: O, size: 10.0 };
        let mut drag = Drag::of(&problem).unwrap();
        for k in 1..=10 {
            let frame = drag.pull([4.0, -500.0, 1.0 + f64::from(k)], Y);
            assert!(frame.solved, "{k}: {frame:?}");
            assert!((poses(&drag).0[1].truncate().length() - 4.0).abs() < 1e-7);
        }
        assert!(poses(&drag).0[1].z > 9.0);
    }

    #[test]
    fn a_direction_keeps_its_angle() {
        // Hinged about the ground's Z, and its own X at 30 degrees to the
        // ground's X: it has nowhere to swing to.
        let lean = std::f64::consts::FRAC_PI_6;
        let mut held = inserted(1, O, 0, O).to_vec();
        held.push(Held::Angle { a: 1, b: 0, way: X, along: X, angle: lean });
        let problem = Problem { things: vec![stood(0.0, 0.0, 0.0), turned(O, lean)], held, grip: 1, at: [10.0, 0.0, 0.0], size: 10.0 };
        let mut drag = Drag::of(&problem).unwrap();
        for k in 1..=5 {
            let frame = drag.pull([5.0, 5.0 + f64::from(k), 500.0], DOWN);
            assert!(frame.solved && !frame.reached, "{k}: {frame:?}");
        }
        assert!((about_z(poses(&drag).1[1]) - lean).abs() < 1e-7);
    }

    #[test]
    fn two_things_stay_mirror_images_in_a_plane() {
        // Each slides on the ground, a corner of the one the image of a
        // corner of the other in the ground's plane across X.
        let held = vec![
            Held::Planes { a: 1, b: 0, at: O, way: Z, onto: O, along: Z, same: true },
            Held::Planes { a: 2, b: 0, at: O, way: Z, onto: O, along: Z, same: true },
            Held::Mirror { a: 2, b: 1, c: 0, what: Mirrored::Points, at: O, way: O, onto: O, along: O, about: O, across: X },
        ];
        let things = vec![stood(0.0, 0.0, 0.0), stood(-6.0, 1.0, 0.0), stood(6.0, 1.0, 0.0)];
        let mut drag = Drag::of(&Problem { things, held, grip: 1, at: O, size: 10.0 }).unwrap();
        for k in 1..=10 {
            let frame = drag.pull([-6.0 - f64::from(k), 1.0 + 0.5 * f64::from(k), 500.0], DOWN);
            assert!(frame.solved && frame.reached, "{k}: {frame:?}");
        }
        let (at, _) = poses(&drag);
        assert!((at[1] - DVec3::new(-16.0, 6.0, 0.0)).length() < 1e-6, "{at:?}");
        assert!((at[2] - DVec3::new(16.0, 6.0, 0.0)).length() < 1e-6, "{at:?}");

        // Two faces of them, the one looking the way the other is shown to,
        // and the first kept from turning: the other then cannot either.
        let held = vec![
            Held::Planes { a: 1, b: 0, at: O, way: Z, onto: O, along: Z, same: true },
            Held::Direction { a: 1, b: 0, way: Y, along: Y },
            Held::Planes { a: 2, b: 0, at: O, way: Z, onto: O, along: Z, same: true },
            Held::Mirror {
                a: 2, b: 1, c: 0, what: Mirrored::Planes, at: O, way: [-1.0, 0.0, 0.0], onto: O, along: X, about: O, across: X,
            },
        ];
        let things = vec![stood(0.0, 0.0, 0.0), stood(-6.0, 1.0, 0.0), stood(6.0, 3.0, 0.0)];
        let mut drag = Drag::of(&Problem { things, held, grip: 1, at: O, size: 10.0 }).unwrap();
        for k in 1..=10 {
            let frame = drag.pull([-6.0 - f64::from(k), 1.0, 500.0], DOWN);
            assert!(frame.solved && frame.reached, "{k}: {frame:?}");
        }
        let (at, turn) = poses(&drag);
        assert!((at[2].x - 16.0).abs() < 1e-6 && (at[1].x + 16.0).abs() < 1e-6, "{at:?}");
        assert!((turn[1] * DVec3::X - DVec3::X).length() < 1e-6 && (turn[2] * DVec3::X - DVec3::X).length() < 1e-6);
    }
}
