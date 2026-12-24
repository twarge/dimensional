# Sketching

A sketch combines planar geometry with constraints that control its shape and position. The same solver handles sketch constraints and [assembly](assembly.md) mates.

See [Sketches](../cadmium/sketches.md) for the Cadmium syntax.

<!-- figure sketching-profile | The Widget | --sketch "Main Shaft.Sketch" --model --size 900x600 | The half profile of the widget's shaft in its editor: green lines, dimensions, two diameters measured across the centerline, a mark by each constraint, and the model cut open behind it -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketching-profile-dark.avif">
  <img src="figures/sketching-profile.avif" alt="The half profile of the widget's shaft in its editor: green lines, dimensions, two diameters measured across the centerline, a mark by each constraint, and the model cut open behind it">
</picture>
<!-- /figure -->

## Drawing

Start a sketch on an origin plane, a datum plane or a planar face. While you edit, Dimensional clips the model at the sketch plane to keep the geometry visible. See [Canvas](canvas.md#section-view).

| Tool | Key | What it draws |
|---|---|---|
| Line, Polyline | L, P | Click to place each endpoint. Close the outline at the starting point, double-click or press Return or Escape to finish. |
| Rectangle, Center Rectangle | R, E | Four sides and a construction point in the middle. Shift makes a square and keeps it one, by holding two neighboring sides equal. A corner radius set in the inspector rounds all four corners. |
| Circle, Arc | C, A | |
| Polygon | G | A triangle, pentagon, hexagon or octagon, its corners on a construction circle. |
| Ellipse, Slot, Point | | A slot is two lines tangent to two equal half circles. |
| Spline | S | A B-spline: each click is a pole. Ending on the first pole closes it. |
| Dimension | D | See [Dimensions](#dimensions). |
| Fillet, Chamfer | F, M | Cut a corner back. See [Corners](#corners). |
| Trim | T | Cuts the clicked stretch of a line back to whatever crosses it. |
| Eraser | | Deletes the curve, dimension or constraint clicked, or every curve dragged across, as one step. |
| Offset | O | Draws beside a circle, an arc, or the whole outline a clicked line belongs to. |
| Project | | Takes an edge or a corner of the model into the sketch. See [Projections](#projections). |
| Mirror and patterns | | Repeat pieces of the sketch. See [Copies](#copies). |
| Construction | Q | Makes what is selected construction geometry, or part of the profile again. With nothing selected, or a tool in hand, every tool draws construction until it is pressed again. |

A tool is put down once its one thing is drawn, and the select tool is taken up again. The
line tool, which draws runs, and the Dimension tool stay in hand.

### Snapping

A drawing tool's pointer goes to what it comes near, within 8 points on screen. A point comes
before the middle of a line, that before a curve, and a curve before an axis, because the more
particular thing is the more likely intent, and a curve's own end lies on the curve. What the
pointer snaps to, the piece is then constrained to.

- What has caught the pointer keeps it until the pointer is half as far away again, so it does
  not flicker at the edge of its reach. Only something more particular takes over sooner.
- A click lands where the marker was shown, as long as the pointer was last seen near the click.
  A finger's tap elsewhere is taken where it is.

### Dragging

With the select tool, dragging a point or a curve moves it as far as its constraints allow.

- A dragged point is caught as a tool's pointer is. While it is caught the sketch is drawn
  joined, and letting go adds that constraint as one step, Connect.
- A curve carried whole is caught by its points, and only by other points, so that it does not
  stick to every curve it crosses.
- The hand brings its point to the other, never the other to it. The join is tried with the
  other held still before it is shown, and where that cannot be, nothing is caught.
- A point is not caught by what it is joined to already, by the pieces that end at it, or by
  whatever ends where they do, which would fold one of them to nothing.
- Command held, nothing is caught.

### Dimensions

The Dimension tool chooses the measurement from your selection.

| Picked | Dimension |
|---|---|
| a circle; an arc | its diameter; its radius |
| a line, or two points | by where the number goes: above or below, the run across; beside, the rise; between the two or off a corner, the straight length |
| two parallel lines; two others | the gap; the angle |
| a point and a line | the distance square to the line |
| a point and a centerline, the number put past the centerline | the distance across the centerline, to where the point's mirror is |
| a circle with something else | from the circle's center |
| a point alone | from the origin |

Tab while placing, the tile's menu, or a right-click on the number reaches any other kind. A
size the sketch already holds goes on as a reference, which measures and drives nothing.

A **centerline** is a construction line or one of the sketch's axes. A dimension across it is
how a turned part is dimensioned on its half section, and is drawn with `⌀`. The inspector's
Across Centerline switch turns it into the distance from the centerline and back: the number
and any formula are doubled or halved, and nothing moves. On a drawing it is a diameter where
the sketch is turned about that line, and a length across to the mirror anywhere else. The
drawing has no switch of its own, since its dimensions show the sketch's.

### Corners

Fillet and Chamfer take a corner two lines make, by its point or by the two lines, and then a
size, by how far away the next click is. The size is left as a dimension, opened to be typed
over. Corners selected before the tool is taken up are cut alike, their sizes held equal to
the first's.

What was held to the corner still is. A dimension to it, or a point it was on, is held to a
construction point kept where the two lines would meet, and a side that was equal to another
is stood for by a construction line of its whole length.

### Splines

The Spline tool draws a cubic B-spline (of lower degree with fewer than four poles) that starts
on its first pole and ends on its last. Its control polygon and poles are shown as FreeCAD
shows them, each pole in a ring as large as its weight.

- Poles are points and the legs between them are lines, to drag and constrain like any others.
  A curve leaves its end along its last leg, so constraining that leg constrains the tangent.
- The inspector changes a pole's weight, and the degree while the knots are evenly spaced.
- The kernel takes a B-spline exactly. One of degree 3 or less with equal weights, periodic or
  not closed, is springrep's own spline. Any other goes in as its rational Bézier pieces, one
  for each knot span, all under one name.

An interpolating spline, through given points, is a second kind that a document can hold. Only
its ends are unknowns. The points between keep their places relative to the ends, and are
dragged one at a time.

### Shapes

A rectangle or a polygon is remembered as one thing, with its pieces named after it, so that
the document says it in one statement. Moving, sizing, dimensioning or patterning it leaves
it one. Deleting, trimming or cutting one of its pieces, making one side construction, or
removing a constraint that holds it breaks it for good. Its pieces then stand by themselves
under the names they had, so no face named after one changes. Undo makes it whole again.

Nothing is recognized after the fact: four lines that make a rectangle are four lines.

### Copies

A mirror or a pattern in a sketch is kept as what it does. Its copies are pieces that are put
where it says each time the sketch is solved, and the solver holds them there. Tying each copy
to its source by constraints would give the solver every copy's freedom only to take it away
again, and works for lines, circles and points alone.

## The plane

A sketch on a face is attached to it by the [face's name](../cadmium/faces.md), and follows
the face when the solid changes.

- **Its origin is the origin of the part's coordinates dropped onto the face, with X level.**
  Neither depends on the face's outline, so what is drawn does not shift when the face is cut
  or grows.
- **The face is found on what the solid has become by the sketch's place in the history.** Put
  on a face made later, the sketch moves after it, with what is built from it. A face made
  from the sketch itself is refused.
- **A face that is gone, or no longer flat,** is an error on the sketch and on what is built
  from it. A face with no name, as some of an imported solid's have none, only places a sketch.
- **Detach from Face** leaves the sketch on the plane it has.

**Flip Sides** puts the sketch on the other side of what it lies on, as FreeCAD's MapReversed
does. The frame is turned over about its Y, and the sketch's own offset is then in that frame,
so an offset goes into the solid. What is drawn keeps its coordinates. It is therefore
mirrored on the model, and an extrusion of it goes the other way: nothing is made up for. The
canvas turns the sketch over like a page, or at once with Reduce Motion.

### Projections

A projected piece is the shadow of an edge or a corner of the model, as FreeCAD's external
geometry is. Each build finds the edge on what the features before the sketch have made, lays
it flat on the sketch's plane, puts the piece there and solves the sketch again. What is
constrained to the piece so follows the model. The solver holds the piece where it is put. The
Project tool takes the corner at an edge's end when the click is near one. An
edge that is gone leaves the piece where it was, with a warning.

## The constraint solver

The app has one constraint solver, [gcs](https://github.com/cad-rs/gcs) (Rust, MIT or
Apache-2.0). It takes the constraints as equations over a list of unknowns and works towards a
place that meets them by Gauss–Newton steps inside a trust radius, one connected group at a
time. It also says how many ways are left to move and which constraints fight.

It is used in three places:

| For | Unknowns | Asked by |
|---|---|---|
| a sketch, solved or dragged | the coordinates of its points, its radii, its equations' parameters | `Kernel/src/solve.rs` |
| one mated component, settled in a build or tried in a snap | one rigid move | `Kernel/src/placement.rs` |
| mated components dragged together | a rigid move of each | `Kernel/src/assembly.rs` |

The last two are in [Assembly](assembly.md#solving-mates-and-storing-results).

Each of the three files states the problem in the app's terms and hides gcs behind it, so
another solver could take its place without the app noticing. Sketch constraints are in
FreeCAD's vocabulary on the app's side of that line, so a FreeCAD sketch comes in constraint
for constraint.

gcs is vendored unchanged in `Kernel/vendor/gcs`. It is a copy and not a dependency because
the project is young and its interface still moves, and a document has to open the same way
whatever becomes of the repository. `VENDORED.md` there says which commit it is and how to
take a later one.

### What is added for sketches

- **Saved numbers are rounded.** They agree only to the millionth they were saved to, so a
  sketch gcs cannot meet to its own tolerance is tried again at 1e-5 mm.
- **A collapsed or runaway answer is no answer.** A line that must rise by 3 and be level nearly
  does both if it is long enough. A solution in which a piece shrinks to a millionth of its
  size, or the sketch runs off ten thousand times its size, is refused.
- **A drag is followed until the point stops moving,** so one long move of the pointer comes
  out where many short ones would.
- **A solve that does not hold leaves the sketch where it was.** Half-solved geometry is worse
  than what was last seen.
- **A distance across a centerline** is solved as the point's distance from the line at half the
  value, on the side it is on.

A constraint that conflicts with the others is refused rather than added, and so is one that
takes no freedom away, since the sketch already holds it. A fully constrained sketch is offered
no more of them.

### Equations

A spline can follow an equation in the sketch's x and y, or a pair of equations in a t that
runs along the curve. Every other name in it is a parameter, which is an unknown solved with
the points, or held at a value. The equation stands beside the curve: a click picks it, Delete
takes it off, and a double-click opens it to be changed.

- The points between the ends are carried onto the curve and slide along it, taking no freedom
  of their own. Two fixed ends of `y = a*x^2 + c` so fix both parameters.
- For a curve in t, every point held to it has its own t, solved with the rest, so each still
  takes one freedom. A parameter that only stretches t leaves a freedom no point can take, and
  has to be held.
- The equation is written out as an expression gcs evaluates. A function gcs does not have is
  given as its tangent line where it last was, and the sketch solved again until the two agree.
- An equation that is solved for neither x nor y is followed from one end to the other in
  steps of at most 0.2 radians of turn, each brought back onto the curve. Of two ways round, it
  takes the one nearer the spline's points between, or with none, the shorter. Ends on separate
  pieces of the curve, or a cusp between them, are refused with the reason.

The curve that is drawn and swept is a cubic B-spline through the equation's values and slopes.
It is exact for a polynomial of degree 3 or less. Otherwise its pieces are halved until it is
within a millionth of the distance between the ends, in at most 512 pieces.

## Design decisions

| Decision | Reason |
|---|---|
| gcs for sketches, mates and drags | It solves flat sketches and rigid bodies in space, follows a pointer through both, and its license lets it ship in the app. OndselSolver is LGPL C++ and SolveSpace's solver is GPL. |
| FreeCAD's constraint names and point numbers inside | A FreeCAD sketch imports with every constraint it had. |
| Shapes are remembered, never recognized | Guessing that four lines are a rectangle would change a document the user did not touch. |
| The overlay is drawn in SwiftUI over the RealityKit view | It follows every move of the pointer, which is too often to rebuild meshes. |
| Text for a shape is read in a function apart from the sketch's (`ScriptReader.shape`) | In an unoptimized build one statement's reader needs a stack frame of some 390 KB, and a background thread has 512 KB. |

## How it is checked

| What | Where |
|---|---|
| solving, freedom counted, conflicts named, runaway answers refused, drags past what is allowed, equations | the `sketch_…` tests in `Kernel/src/tests.rs`, `Kernel/src/equation.rs`, `SketchSolvingTests`, `SplineTests` |
| B-splines against FreeCAD: five features of `Tests/Fixtures/BSplines.FCStd` have the volumes FreeCAD stored, and those worked out exactly, within 0.001 mm³ | `BSplineTests` |
| catching and joining, corners, shapes, dimensions, the constraints offered | `SketchConnectingTests`, `SketchCornerTests`, `SketchShapeTests`, `SketchSmartDimensionTests.swift`, `SketchConstraintRulesTests.swift` |
| faces, flips and projections, with `Tests/Fixtures/Projections.FCStd` | `SketchAttachmentTests`, `SketchToFaceTests`, `SketchProjectionTests` |

Debug builds also drive the editor through the calls the window makes and print what came of
each step: `DIMENSIONAL_SCENARIO` set to `sketch`, `sketchtools`, `sketchconnect`,
`smartdimension` or `sketchpatterns`, with `DIMENSIONAL_SNAPSHOT` as the start of the pictures'
names.

## Limitations

- Only flat faces take a sketch.
- Fillet and Chamfer cut only a corner between two lines, and only as far as the lines are long.
- Trim cuts only lines.
- An ellipse is drawn and swept but not moved or constrained by the solver.
- Knots cannot be added to a B-spline.
- A point is held to a spline only once the spline follows an equation.
- An edge can be projected only if it is named by faces that features before the sketch made.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/Sketch.swift` | the pieces, points and constraints a sketch is made of |
| `Sources/Core/SketchEditing.swift` | changing and solving a sketch, and why a change is refused |
| `Sources/Core/SketchDrawing.swift`, `SketchTools.swift` | snapping, and what each tool adds or changes |
| `Sources/Core/SketchConnecting.swift` | what catches a dragged point |
| `Sources/Core/SketchConstraintRules.swift`, `SketchSmartDimension.swift`, `SketchDimensions.swift` | what a selection can be held by, which dimension it calls for, where the dimension is drawn |
| `Sources/Core/SketchShape.swift`, `SketchShapeScript.swift` | rectangles and polygons kept as one |
| `Sources/Core/SketchPattern.swift`, `SketchBSpline.swift` | copies; B-splines |
| `Sources/Core/SketchPlane.swift`, `SketchToFace.swift`, `SketchProjection.swift` | the plane, moving a sketch to a face, projections |
| `Sources/App/SketchSession.swift`, `SketchActions.swift`, `SketchDimensionTool.swift` | the editor: tools, clicks, drags |
| `Sources/App/SketchOverlay.swift`, `SketchFlip.swift` | the sketch over the canvas, and turning it over |
| `Kernel/src/solve.rs`, `equation.rs` | the sketch stated to gcs; equations read, fitted and laid out |
| `Kernel/src/sketch/bspline.rs` | B-splines as the kernel's profiles |
| `Kernel/vendor/gcs` | the solver |
