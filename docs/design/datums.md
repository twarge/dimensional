# Datums

A datum is a plane, axis or point in the feature history. It creates no solid. Use a datum plane to sketch where there's no suitable face or to mirror a feature. A datum axis can define the center of a revolution or circular pattern.

See [Datums](../cadmium/features.md#datums) for the Cadmium syntax.

<img src="../cadmium/figures/features-datum.avif" alt="A block with a round pin through its middle, sketched on a datum plane midway between two faces">

## What it does

Select **references** from faces, edges, vertices, existing datums or the origin's planes, axes and point. Dimensional infers the construction from your selection and previews it in the Inspector. For a point on a circular edge, you can choose between the circle's center and the midpoint of the arc.

Dimensional classifies each reference as a plane, line, circle, cylinder, curve or point. The combination of these types determines the construction method.

### Planes

| References | The plane is | Number |
|---|---|---|
| a flat face, a datum plane or an origin plane | offset from it | offset |
| a plane and a line | at an angle about the line, from the plane | angle |
| a line alone | at an angle about it, from the plane it makes with the nearest origin axis | angle |
| three points | through them | offset |
| a curve and a point | normal to the curve, at the place nearest the point | |
| a curve alone | normal to it, at its middle if straight or else its start | offset along it |
| two planes | halfway between parallel ones, or bisecting two that meet | |
| a round face | tangent to it | angle round it |
| a round face and a point | tangent to it, on the side of the point | |
| a line and a point | through both | |

Any plane can then be offset along its normal.

### Axes

| References | The axis is |
|---|---|
| two points | through them |
| a straight edge | along it |
| a round edge or a round face | its own axis |
| two planes | where they meet |
| a plane and a point | square to the plane, through the point |

### Points

| References | The point is |
|---|---|
| a corner | the corner |
| a straight edge | its midpoint |
| a round edge | its center |
| a round face | the middle of its axis |
| an edge and a plane | where they meet, the first along the edge |
| two lines | the point nearest both |
| a plane and a point | the point projected onto the plane |

Flip turns a plane's normal, and so which side a sketch on it faces, or turns an axis round.

### What takes a datum

A sketch lies on a datum plane. An extrusion goes along a datum axis or a plane's normal. A
revolution, a helix and a polar pattern turn about an axis, a linear pattern runs along one, and a
mirror reflects in a plane. The section view can cut at a datum plane. Any number of features may
use one datum; it is not used up.

A datum plane's X is level where it can be, and its origin is its point nearest the part's origin.
So a sketch on a plane offset from `XY` has the same X and Y as one on `XY`.

### In the app

- Plane, Axis and Point are in the rail's Construct group and the add menu. Each takes what is
  selected, in the order picked. With nothing selected a plane is an offset of `XY`, an axis is Z
  and a point is the origin, to be given other references.
- The Inspector shows the inferred method, the offset or angle where one applies, Flip, and the
  references, with Use Selection to replace them.
- A plane is drawn as a translucent square with a handle at each corner, an axis as a line with a
  tick at each end, a point as a diamond. They are picked and hidden like anything else, and are
  never cut, exported or ray-traced.
- Every body and part lists an **Origin** first under its row, with its three axes, three planes
  and point. These are not features and are not saved, but the tools start from them as they do
  from a datum. Picking the Origin row itself draws its axes and point
  ([The sidebar](window.md#the-sidebar)).

## How it works

A datum refers to the model by **name**, as everything does: a face by the names it carries, an
edge by the two faces that meet there, a corner by the faces that meet at it. Those names survive
an edit upstream ([Faces and names](model.md)). A datum adds nothing to that; it only asks.

It is rebuilt in its place in the history. Its geometry is written into the copy the evaluator
builds from, so what is built on it is rebuilt when the datum moves, and only then. Where a datum
refers to something in another part, the geometry is brought across into its own part's
coordinates.

**When a reference goes away** the datum fails and says which one ("Pad.e3 is no longer on Pad").
What is built on it then fails too, naming the datum. A face cut in two is used if its pieces
share a plane. An edge cut in two gives its first piece, with a warning.

**Deleting a datum** does not delete what is built on it. A sketch stays on the plane it was last
on; a mirror, a revolution or a pattern keeps the plane or axis as numbers. A datum built on the
deleted one goes with it.

## Design decisions

| Decision | Reason |
|---|---|
| The method is inferred, with no types to choose from | The references say what is meant nearly always, and a menu asks for it twice |
| A lost reference is an error, and the datum does not stay where it last was | A plane quietly left behind puts every sketch on it in the wrong place with no sign |
| Only the references are saved, never where the datum is | Nothing derived is saved anywhere in a document |
| The geometry is plain arithmetic on the inferred kinds | It is tested without the kernel |

## How it is checked

`DatumGeometryTests` holds every row of the tables above. `DatumTests` builds on datums, moves what
they refer to, loses references and deletes them. `NameStabilityTests` and `VertexReferenceTests`
hold the names. The `datums` scenario pictures them in the app.

## Limitations

- No plane along a path, tangent to a sphere or a cone, or normal to an edge at a fraction of its
  length; no point at a fraction along an edge or in the middle of an arc; no coordinate systems.
- A point takes no offset.
- A body that stands somewhere of its own has an origin that is not its part's. A sketch can lie
  on it, but a datum cannot name it.
- The origin's planes are picked by their rows, not on the canvas.
- FreeCAD's datum features are not read as datums. A sketch on one comes in on its plane.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/Datum.swift` | references, the inferred methods and their geometry |
| `Sources/App/Datums.swift` | making them, drawing them, and the Origin rows |
| `Tests/CoreTests/DatumTests.swift` | the geometry and the rebuilding |
