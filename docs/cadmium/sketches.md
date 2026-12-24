# Sketches

[Cadmium](../Cadmium.md) › Sketches

A sketch defines geometry on a plane for features such as `extrude`, `revolve` and `hole`. Inside the braces, define the geometry first, then patterns and mirrors, followed by constraints.

```cadmium figure=sketches-plate from=0.6,-1,1.2 sketch-figure=sketches-plate-sketch sketch=Plate.Outline
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Plate = body() {
  Outline = sketch(on = XY) {
    e0 = line(start = [var 0, var 0], end = [var 50, var 0])
    e1 = line(start = [var 50, var 0], end = [var 50, var 30])
    e2 = line(start = [var 50, var 30], end = [var 0, var 30])
    e3 = line(start = [var 0, var 30], end = [var 0, var 0])
    e4 = circle(center = [var 25, var 15], radius = var 6)
    coincident([e0.end, e1.start])
    coincident([e1.end, e2.start])
    coincident([e2.end, e3.start])
    coincident([e3.end, e0.start])
    coincident([e0.start, ORIGIN])
    horizontal(e0)
    horizontal(e2)
    vertical(e1)
    vertical(e3)
    distance(e2, 50)
    distance(e1, 30)
    diameter(e4, 12)
    horizontalDistance([e0.start, e4.center], 25)
    verticalDistance([e0.start, e4.center], 15)
  }
  Slab = extrude(Outline, length = 4)
}
```
<!-- figure sketches-plate A rectangular plate with a round hole in its middle -->
<img src="figures/sketches-plate.avif" alt="A rectangular plate with a round hole in its middle">
<!-- /figure -->

<!-- figure sketches-plate-sketch The sketch of the plate, with its dimensions and constraints -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-plate-sketch-dark.avif">
  <img src="figures/sketches-plate-sketch.avif" alt="The sketch of the plate, with its dimensions and constraints">
</picture>
<!-- /figure -->

<!-- github -->
The second picture is the sketch as its editor shows it, which
`render --sketch` draws from the text (see
[Editing Cadmium files](working.md#pictures)): the outline, the numbers of its
dimensions, and a small mark by each thing a constraint holds (see
[Constraints](#constraints)). It is green because nothing in it is left free.
<!-- /github -->
<!-- web
Choose the sketch in the corner of the view to see it as its editor shows it:
the outline and the numbers of its dimensions. It is green because nothing in
it is left free. `render --sketch` draws the same picture from the text (see
[Editing Cadmium files](working.md#pictures)).
-->

When writing a sketch by hand, start with approximate coordinates. The solver adjusts the numbers marked `var` to satisfy the constraints. Dimensional solves the sketch when it reads the file and saves the resulting coordinates.

Every piece has a name, and keeps it: the faces swept from it are named after
it (see [Faces](faces.md)). A name is letters, digits and `_`; `start`, `end`,
`bound`, `all`, `ORIGIN`, `X` and `Y` are not names of pieces. What the app
draws itself it calls `e` and a number, `e5`, and it never gives a piece the
name a deleted one had while anything still refers to it. Here the pieces
are the app's; a sketch written by hand may call them what it likes,
`rim = circle(…)`.

## Planes

`on =` says where the sketch lies:

| Written | The plane |
| --- | --- |
| `XY`, `XZ`, `YZ` | an origin plane |
| `offsetPlane(XY, offset = 20)` | an origin plane moved along its normal |
| `Slab.end` | a flat face, by its name (see [Faces](faces.md)) |
| `offsetPlane(Slab.end, offset = 2)` | a face's plane moved along its normal |
| `facePlane(Slab.end, position = [5, 0, 0], axis = [0, 0, 1], angle = 30deg)` | somewhere of its own in a face's frame |
| `Mid` | a datum plane, by its name (see [Datums](features.md#datums)) |
| `{ origin = [0, 0, 30], xAxis = [1, 0, 0], yAxis = [0, 0, 1] }` | any plane, by its origin and its two axes |

A sketch on a face moves with the face when what made it changes.
`flipped = true` puts the sketch on the other side of what it lies on, looking
the other way.

```cadmium body sketch-figure=sketches-on-face sketch=Example.Boss sketch-model sketch-zoom=0.3
Slab = box(length = 40, width = 30, height = 5)
Boss = sketch(on = Slab.end) {
  e0 = circle(center = [var 0, var 0], radius = var 5)
}
Post = extrude(Boss, length = 10)
Raised = sketch(on = offsetPlane(XY, offset = 30)) {
  e0 = circle(center = [var 0, var 0], radius = var 3)
}
Tip = extrude(Raised, length = 15, reversed = true)
```
<!-- figure sketches-on-face The sketch Boss, a circle, drawn on the top face of the slab, with the model faded behind it -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-on-face-dark.avif">
  <img src="figures/sketches-on-face.avif" alt="The sketch Boss, a circle, drawn on the top face of the slab, with the model faded behind it">
</picture>
<!-- /figure -->

<!-- github -->
The picture is `Boss` in its editor, looked at square on, with the model
drawn faded behind it: the slab whose top face it lies on, and the post,
cut where it meets the sketch's plane.
<!-- /github -->
<!-- web
This is `Boss` as its editor shows it, looked at square on; the model it is
part of is the other choice in the corner.
-->

A sketch that a feature uses is hidden once the feature is made;
`shown = true` keeps it shown. `hidden = true` hides one that nothing uses.

## Pieces

| Piece | Written |
| --- | --- |
| Line | `line(start = [x, y], end = [x, y])` |
| Arc | `arc(center = [x, y], start = [x, y], end = [x, y])`, counterclockwise from start to end |
| Circle | `circle(center = [x, y], radius = r)` |
| Point | `point(at = [x, y])` |
| Ellipse | `ellipse(center = [x, y], majorRadius = a, minorRadius = b, rotation = 30deg)` |
| Spline | `spline(through = [[x, y], …])`, `closed = true` for a loop |
| B-spline | `bspline(poles = [[x, y], …])`, with `degree` (3), `weights`, `knots` and `multiplicities`, `periodic = true` |

Each takes `construction = true`, for geometry that guides the rest but makes
no outline. A construction piece may also be the projection of something in
the model, which it then follows: `projects = edge(a, b)`
for an edge, or `projects = vertex(a, b, c)` for a corner.

A B-spline's knots are spaced evenly unless it says `knots` and
`multiplicities` (one for each knot); its weights are all 1 unless it says
`weights`.

What a constraint holds is a piece or a point of one:

| Written | What |
| --- | --- |
| `e0` | the piece |
| `e0.start`, `e0.end` | an end of a line, an arc, a spline or a B-spline |
| `e0.center` | the center of a circle, an arc or an ellipse |
| `e5.pole0`, `e5.leg0` | a B-spline's pole, and the line from one pole to the next |
| `ORIGIN`, `X`, `Y` | the sketch's origin and its two axes |

### Rectangles and polygons

A rectangle and a regular polygon are each one statement:

```cadmium sketch sketch-figure=sketches-shapes
rect = rectangle(center = [0, 0], width = 40, height = 20, radius = 3)
hex = polygon(sides = 6, center = [0, 32], radius = 10)
coincident([rect_center, ORIGIN])
```
<!-- figure sketches-shapes A rounded rectangle about the origin and a hexagon above it, each with the marks of the constraints that hold it together -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-shapes-dark.avif">
  <img src="figures/sketches-shapes.avif" alt="A rounded rectangle about the origin and a hexagon above it, each with the marks of the constraints that hold it together">
</picture>
<!-- /figure -->

Neither is held anywhere yet beyond the rectangle's middle, so they are
drawn in black, not green. The marks are the constraints each is made with.

A rectangle is four lines, its bottom and top horizontal, and with `radius` an
arc of that radius at each corner, tangent to the sides either side of it.
Its pieces are named after it: its sides `rect_side0` (the bottom) to
`rect_side3`, counterclockwise; its corners `rect_corner0` (bottom left) to
`rect_corner3`; and `rect_center`, a construction point in its middle. Without
a radius `rect_corner2` is where side 2 starts.

A polygon is its sides, joined and equal, with their corners on a construction
circle: the circle is `hex`, so `hex.center` is its middle, and its sides are
`hex_side0`, `hex_side1` and on. Its first corner is along X from its center,
or `angle = 30deg` round from there, and the rest go counterclockwise.

Each part reads as `rect.side0`, `rect.corner0`, `rect.center` and
`hex.side0` too. What is left to hold is where it is, how big, and how it is
turned. The app writes each back as its one statement until an edit breaks
it: deleting, trimming, filleting or chamfering one of its pieces, making one
side construction, or taking off a constraint that holds it. From then on its
pieces are written one by one, each under the name it had, so nothing that
names a piece of it, or a face swept from one, changes.

## Constraints

A constraint holds what is in its first argument, one thing or a list:

| Constraint | Holds |
| --- | --- |
| `coincident([a, b])` | two points together, or a point on a line or curve |
| `horizontal(e0)`, `vertical(e0)` | a line along X or Y; given two points, they are level or one above the other |
| `parallel([e0, e1])`, `perpendicular([e0, e1])` | two lines |
| `tangent([e0, e1])` | two curves, or a line and a curve, touching without crossing; `at = e0.end` where they meet |
| `equalLength([e0, e1])` | two lines the same length |
| `equalRadius([e0, e1])` | two circles or arcs the same size |
| `symmetric([a, b], about = e4)` | two points mirrored across a line or about a point |
| `fixed(a)` | where it is, fixed |

A dimension is a constraint with a value, written after what it holds:

| Dimension | Measures |
| --- | --- |
| `distance(e0, 40)` | a line's length, or `distance([a, b], 40)` between two things |
| `horizontalDistance([a, b], 25)`, `verticalDistance([a, b], 15)` | along X or along Y |
| `angle([e0, e1], 30deg)` | between two lines |
| `radius(e0, 5)`, `diameter(e0, 10)` | a circle or an arc |

Here a tab is held by most of them: its sides and its round end meet tangent,
a construction line up its middle keeps it symmetric, and three dimensions
say how big it is.

```cadmium sketch sketch-figure=sketches-constraints
base = line(start = [var 0, var 0], end = [var 40, var 0])
right = line(start = [var 40, var 0], end = [var 40, var 12])
cap = arc(center = [var 20, var 12], start = [var 40, var 12], end = [var 0, var 12])
left = line(start = [var 0, var 12], end = [var 0, var 0])
bore = circle(center = [var 20, var 12], radius = var 6)
axis = line(start = [var 20, var 0], end = [var 20, var 32], construction = true)
coincident([base.end, right.start])
coincident([left.end, base.start])
coincident([base.start, ORIGIN])
coincident([bore.center, cap.center])
coincident([axis.start, base])
coincident([axis.end, cap])
tangent([right.end, cap.start])
tangent([cap.end, left.start])
horizontal(base)
vertical(right)
vertical(axis)
equalLength([left, right])
symmetric([base.start, base.end], about = axis)
distance(base, 40)
distance(right, 12)
diameter(bore, 12)
```
<!-- figure sketches-constraints The tab as its sketch's editor draws it: green lines, a dashed construction line up the middle, three dimensions, and a small mark by each thing a constraint holds -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-constraints-dark.avif">
  <img src="figures/sketches-constraints.avif" alt="The tab as its sketch's editor draws it: green lines, a dashed construction line up the middle, three dimensions, and a small mark by each thing a constraint holds">
</picture>
<!-- /figure -->

The picture is the sketch as its editor shows it.
<!-- web
The app marks each constraint as well, which the picture here does not.
-->
Each constraint is a small
mark by what it holds: `H` and `V` for horizontal and vertical, `T` for
tangent, `=` for equal, `⋈` for symmetric, `⊙` where two points are held
together and `∈` where a point is held on a curve. A dimension is its number
on its dimension line. The lines are green because nothing is left free:
while something still is, they are drawn black, or white on a dark canvas.
`tangent` given the two ends that meet, as here, joins them as well.

`distance([p, line], 40, centerline = true)` measures a point across a line to
where its mirror would be, as a turned part's diameter is dimensioned on its
half section. `reference = true` makes a dimension one that measures and does
not drive. `name = "gap"` names a constraint, and `labelOffset = [x, y]` says where
its label is drawn, from where the app would put it.

A dimension's value may follow a named value and carry a tolerance:

```cadmium package=sketch-values
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Block = body() {
  Square = sketch(on = XY) {
    e0 = line(start = [var 0, var 0], end = [var 30, var 0])
    e1 = line(start = [var 30, var 0], end = [var 30, var 30])
    e2 = line(start = [var 30, var 30], end = [var 0, var 30])
    e3 = line(start = [var 0, var 30], end = [var 0, var 0])
    coincident([e0.end, e1.start])
    coincident([e1.end, e2.start])
    coincident([e2.end, e3.start])
    coincident([e3.end, e0.start])
    horizontal(e0)
    horizontal(e2)
    vertical(e1)
    vertical(e3)
    equalLength([e0, e1])
    distance(e0, var 30 ± 0.1 <= side)
  }
  Cube = extrude(Square, length = var 30 <= side)
}
```

```calcium package=sketch-values sketch-figure=sketches-tolerance sketch=Block.Square
side = 30 mm
```
<!-- figure sketches-tolerance The square, one side dimensioned 30 with its tolerance and marked as following a named value -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-tolerance-dark.avif">
  <img src="figures/sketches-tolerance.avif" alt="The square, one side dimensioned 30 with its tolerance and marked as following a named value">
</picture>
<!-- /figure -->

The dimension is written `ƒ` because its number follows a calculation, and
`± 0.1` is what it may be out by.

### Equations

An open spline may follow an equation, with each of its parameters given or
left to the solver (with `var`):

```cadmium sketch sketch-figure=sketches-equation
e0 = spline(through = [[var 0, var 0], [var 5, var 2.5], [var 10, var 10]])
equation(e0, "y = a*x^2 + c", a = 0.1, c = var 0)
```
<!-- figure sketches-equation A curve through three points, with the equation it follows written beside it -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-equation-dark.avif">
  <img src="figures/sketches-equation.avif" alt="A curve through three points, with the equation it follows written beside it">
</picture>
<!-- /figure -->

A parameter given as a plain number is held; one after `var` is worked out to
fit. A curve written in `t` gives both coordinates, `"x = r*cos(t), y = r*sin(t)"`,
and says where along `t` its ends are, `t = [0, 1]`. An equation may also be
solved for x, or for neither: `"2x^2 + y^2 = a"`.

It may use `sqrt`, `cbrt`, `exp`, `ln`, `log10`, `log2`, `abs`, `sin`, `cos`,
`tan`, `asin`, `acos`, `atan`, `sinh`, `cosh` and `tanh`, and the constants
`pi`, `e` and `deg`. Angles are in radians: `sin(30 deg)`.

### Escape hatches

Three forms keep what the app has no other way to write:

- `constraint("Type", [a, b], 10)` is a constraint of a kind that has no
  function of its own, by the solver's name for it;
- `element(3, 1)` names a point of a piece by its index and the number of the
  point, where nothing else names it;
- `other()` is a piece of a kind the sketch cannot draw, kept so that what
  names the pieces by their place still finds them.

They appear in documents brought from FreeCAD. You should not need to write
them.

## Patterns and mirrors

A sketch's pieces can be repeated within it:

```cadmium figure=sketches-pattern from=0.4,-1,1.4
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Panel = body() {
  Outline = sketch(on = XY) {
    rim = circle(center = [var 0, var 0], radius = var 30)
    hole = circle(center = [var 20, var 0], radius = var 3)
    ring = circularPattern([hole], instances = 6)
  }
  Disc = extrude(Outline, length = 3)
}
```
<!-- figure sketches-pattern A round disc with six holes evenly spaced round it -->
<img src="figures/sketches-pattern.avif" alt="A round disc with six holes evenly spaced round it">
<!-- /figure -->

| Written | Makes |
| --- | --- |
| `row = linearPattern([hole], instances = 4, spacing = 10)` | copies in a row along X; `angle = 30deg` for another way |
| `grid = linearPattern([hole], instances = [4, 3], spacing = [10, 8])` | a grid, rows second; `angle = [0deg, 90deg]` |
| `fill = linearPattern([hole], within = [rim], spacing = 6)` | as many copies as fit inside an outline, `margin = 1` in from it |
| `ring = circularPattern([hole], instances = 6)` | copies round the origin, or `center = rim.center`; `angle = 90deg` spreads them over that arc, one at each end |
| `m0 = mirror([hole, slot], axis = Y)` | a mirror image across `X`, `Y` or a line of the sketch |

`all` in place of the list repeats everything in the sketch, and a rectangle's
or a polygon's name stands for all its sides. `skip = [[1, 1]]` leaves out
those copies, each by its step and, in a grid, its row.

Write only the pattern: the app writes the copies as pieces of the sketch,
each saying what it is a copy of, `e19 = circle(…, copy = [ring, hole, 1])` the
first copy of `hole` made by `ring` (and `copy = [grid, hole, 2, 1]` in a
grid). A copy is construction where what it copies is, and says nothing of
it. One deleted from the text is skipped from then on.

## Regions

A sketch's curves fence off regions of the plane, and an extrusion, a
revolution or a helix takes every region unless it says which. Curves that
cross are cut where they cross, so two overlapping circles make three regions;
a loop inside a region, touching nothing of it, is a hole in that region and a
region of its own.

A region is a list of the curves round its outside, by name, each said as
the region lies to it: `rim` where it is on the left of `rim` going the way
the curve runs (a line from its start to its end, an arc the way it sweeps, a
circle or an ellipse counterclockwise), and `right(rim)` where it is on the
right. So the region is the same while its own outline is, whatever other
curves are added or taken away. `regions` is a list of them.

```cadmium body figure=sketches-regions from=1,-1,0.9 sketch-figure=sketches-regions-sketch sketch=Example.Rings
Rings = sketch(on = XY) {
  outer = circle(center = [var 0, var 0], radius = var 20)
  inner = circle(center = [var 0, var 0], radius = var 10)
}
Ring = extrude(Rings, length = 5, regions = [[outer]])
```
<!-- figure sketches-regions A flat ring: the region between two circles, extruded -->
<img src="figures/sketches-regions.avif" alt="A flat ring: the region between two circles, extruded">
<!-- /figure -->

<!-- figure sketches-regions-sketch The sketch of the ring: two circles about the origin, one inside the other -->
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="figures/sketches-regions-sketch-dark.avif">
  <img src="figures/sketches-regions-sketch.avif" alt="The sketch of the ring: two circles about the origin, one inside the other">
</picture>
<!-- /figure -->

The sketch has both circles; the ring is the region between them.

The region inside `outer` has `inner`'s loop as a hole in it, so `[outer]` is
the ring; `[inner]` would be the disc inside the smaller circle. Two regions
with the same outline curves and sides, which is rare, are told apart by a
whole number after them, counted from left to right and then bottom to top:
`[left, right(divider), 2]`. Where no region has the outline written, as
after an edit that moved a curve, the one sharing at least half of it is taken.
