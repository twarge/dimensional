# Assemblies

[Cadmium](../Cadmium.md) › Assemblies

An assembly is a part whose components are connected by mates. The order of the references matters. Dimensional moves the first component into position relative to the second.

```cadmium figure=assemblies-pin from=1,-1,0.7
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Fixture = part() {
  Base = body(material = "aluminum") {
    Plate = box(length = 40, width = 40, height = 10)
    Spot = sketch(on = Plate.end) {
      e0 = point(at = [var 0, var 0])
    }
    Bore = hole(Spot, diameter = 6, extent = throughAll)
  }

  Pin = body(position = [60, 0, 0], material = "steel") {
    Foot = sketch(on = XY) {
      e0 = circle(center = [var 0, var 0], radius = var 3)
    }
    Rod = extrude(Foot, length = 25)
  }

  Anchored = anchored(Base)
  Axis = mateCoaxial([Pin.Rod.e0, Base.Bore.e1])
  Seat = mateFlush([Pin.Rod.start, Base.Plate.start])
}
```
<!-- figure assemblies-pin A steel pin standing in a hole through an aluminum plate, its foot level with the plate's underside -->
<img src="figures/assemblies-pin.avif" alt="A steel pin standing in a hole through an aluminum plate, its foot level with the plate's underside">
<!-- /figure -->

The pin starts at `position = [60, 0, 0]`, away from the plate. The coaxial mate aligns the pin with the bore. The flush mate brings the bottom of the pin level with the underside of the plate.

For a mated component, `position` is an initial estimate. Dimensional saves the position calculated by the solver.

Place mates inside the part's braces, after the components they reference. Dimensional writes them at the end of the part.

## Mate types

| Mate | Constraint | Optional arguments |
| --- | --- | --- |
| `mateTouching([a, b])` | two flat faces face to face | `gap = 1` |
| `mateFlush([a, b])` | two flat faces level, facing the same way | `offset = 1` |
| `mateCoaxial([a, b])` | two axes in line: round faces, round edges or straight edges | `flipped` |
| `mateInserted([a, b])` | two round edges, their axes in line and their planes together: a screw in a hole | `gap`, `flipped` |
| `mateTangent([a, b])` | a round face or edge against a flat one: a pin in a slot, a roller on a table | `flipped` |
| `matePoint([a, b])` | a point on a point, an axis or a plane: a corner, a round edge's center | |
| `mateParallel([a, b])` | two directions the same | `flipped` |
| `mateDistance([a, b])` | two faces, axes or points so far apart | `distance = 5`, `flipped` |
| `mateAngle([a, b])` | two faces, or two edges or axes, at an angle | `angle = 30deg`, `flipped` |
| `mateWidth([[a, b], [c, d]])` | one component centered between two faces of another: a tab in a slot | `offset`, `flipped` |
| `mateSymmetric([a, b], about = YZ)` | two components the mirror image of each other in a plane | `flipped` |
| `mateLocked([Lid, Base])` | two components as one, kept as they stand to each other | `position`, `axis`, `angle` |

`flipped = true` turns the first component round, end for end, and
`flipped = false` keeps it the way it is, where either would do. The app writes
`flipped` wherever the mate has been settled one way or the other.

## What a mate holds

Each end of a mate is one of:

| Written | Is |
| --- | --- |
| `Pin.Rod.e0` | a face (see [Faces](faces.md)) |
| `edge(a, b)` | an edge |
| `vertex(a, b, c)` | a corner |
| `Mid` | a datum |
| `XY`, `XZ`, `YZ`, `X`, `Y`, `Z`, `ORIGIN` | the part's origin planes, axes and point |
| `origin(Lid, XZ)` | a component's own origin plane, axis or point: a part's, or a body's by its first feature, `origin(Lid.Extrude, XZ)` |
| `through(Copy, Base.Plate.end)` | something an instance shows, through the instance |

[The Widget](../../Examples/The%20Widget.dimensional) holds most of its parts
by their own origins, `mateCoaxial([origin(Main Shaft.Revolution, Z), Z], flipped = false)`, which
keeps working however the parts' faces are later changed.

## Anchoring

`Anchored = anchored(Base)` keeps one component where it stands: no mate moves it
and no hand drags it, and what is mated to it goes to it. Anchor the first
component of an assembly, so that the rest has something to be held to.

A part's bodies may also be placed with no mates, each by its `position`,
`axis` and `angle` (see [Bodies](bodies.md)), and parts may be placed in parts
the same way.
