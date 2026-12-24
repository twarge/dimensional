# Sheet metal

Start with a sketch and a sheet thickness. Bend walls along the edges, then unfold the part to check the size of the flat blank alongside the formed part. See [Sheet metal](../cadmium/features.md#sheet-metal) for the Cadmium syntax.

<img src="../cadmium/figures/features-sheet.avif" alt="A flat sheet-metal plate with one edge bent up at a right angle">

## What it does

| Tool | Selection and command | Default result |
|---|---|---|
| Sheet | Select a sketch, then right-click or hold Extrude | A 1 mm thick sheet matching the outline |
| Bend | Select one or more sheet edges | A 10 mm wall on each edge, built in sequence. Each bend is 90° with an inside radius equal to the sheet thickness. |
| Unfold | Select a planar face on the sheet | A flat blank based on that face, with a K-factor of 0.5 |

You can also choose all three commands from the Model menu. Adjust their settings in the Inspector.

### Walls

- A bend uses up the sheet it is given: sheet and wall are one body.
- A positive angle turns the wall toward the side that the edge's named face looks out on,
  and a negative one toward the other. The same edge named with the sheet's other face,
  with the angle's sign changed, is the same wall.
- A gap narrows bend and wall at one end of the edge. An extension widens the wall alone,
  past the bend.
- A radius of 0 is a sharp bend: a wedge with its point on the inside line and an outside
  as round as the sheet is thick.
- A miter turns an end of the wall's flat in from square, or out, by up to 80°. The bend
  stays square. A wall mitered so far that its ends meet is a triangle, with no end to
  bend from.

**Where the wall stands** against the edge:

| Position | The bend starts | At a right angle |
|---|---|---|
| Outside | at the edge | nothing of the sheet is taken back |
| Inside | back by the thickness and the radius | the wall's outer face is where the edge was |
| Thickness outside | back by the radius | the wall's inner face is where the edge was |
| Offset | past the edge by the offset, over a strip as wide as the bend, or back from it where negative | |

**What the length is measured to**, with inside radius *r*, thickness *t* and angle *a*:

| Measured to | More than the flat of the wall by |
|---|---|
| Leg | 0 |
| Outer sharp, where the outer faces would meet | (r + t) · tan(a/2) |
| Inner sharp, where the inner faces would meet | r · tan(a/2) |
| Tangent, the outside of the bend | r + t from a right angle on, and as the outer sharp below one |

### Reliefs

A relief is a slot beside an end of the bend, so that the sheet does not tear there. It
runs from the end of the bend out into the gap, and into the sheet from where the bend
starts.

- It is cut only where the gap is more than the least gap, 1 mm unless set.
- It is sized by a width and a depth, or by a factor of the thickness for both.
- It ends square, or in a half circle as wide as it is. One too shallow for a half circle
  ends in the arc through its corners.
- A wall set back from its edge also has the sheet cut back past each end of its bend, by
  the relief's width and never more than the gap. Where the wall is extended at that end,
  the cut takes the whole gap.

### Laying flat

The flat is a solid of its own, and the bent sheet stays beside it. The face picked does
not move. Each bend comes out as long as its neutral line:

    length = (r + k · t) · a        a in radians

The K-factor *k* is the ANSI one, measured from the inside of the bend: 0.5 is the middle
of the thickness. A sharp bend is the same with *r* = 0. Reliefs and miters come out in
the blank as they were cut. The flat follows the face, so a changed length, radius or
sketch makes it again.

A drawing can show the blank without an unfolding in the document: see [Flat
patterns](drawings.md#flat-patterns). Where the document has one, the drawing takes its
face and K-factor from it, so that the two agree.

## How it works

The kernel has no notion of a sheet. It sees a solid whose two large faces are a thickness
apart, and reads the thickness from the solid at the edge or face it is given. The kernel
can therefore bend a wall from an extrusion or an import, and the sheet can be cut between
its bends. The rail's tools and a drawing's flat pattern are offered only on a body that
began as a sheet.

**Which face is the sheet's.** Two faces meet at the edge. The solid's depth is measured
behind each at the middle of the edge. The shallower depth is the thickness.

**A bend** is a strip revolved about the bend's axis, or an extruded sector for a sharp
one, and an extruded wall. The sheet is first cut for reliefs, and cut back or added to
for a wall set off its edge. Then the pieces are united.

**An unfolding** walks from the kept face across each cylinder tangent to the last face,
or across the inside corner of a sharp bend. It lays out what it finds as an outline and
extrudes that. The same walk gives a drawing each bend's tangent lines, angle, inside
radius and direction.

## How it is checked

Kernel tests in `Kernel/src/tests.rs` bend a 40 × 20 × 2 sheet and compare each solid with
a volume worked out by hand, to 1e-6 mm³. They cover both directions, every position and
length measure, sharp bends, reliefs square, round and shallow, miters to a point and
walls on two edges that meet. Each kind is laid flat again, and the length of the blank is
compared to 1e-9 mm.

`SheetMetalReliefTests` builds the same from a document, and holds the walls imported from
`Tests/Fixtures/SheetMetal.FCStd` to the shapes stored in it. What comes across from
FreeCAD's SheetMetal add-on is in [Import and export](import-export.md#sheet-metal).

## Limitations

A bend that cannot be made says why in the history. Not made yet:

- a strip from an open outline
- miters worked out where walls meet, and the reliefs cut at a corner between them
- one feature that bends walls along several edges
- a wall drawn by a sketch or set by another face
- laying flat a sheet whose bends have been cut into, or whose outline has curves other
  than arcs
- a K-factor from a material's table

## Source files

| File | What is in it |
|---|---|
| `Kernel/src/sheet.rs` | bends, reliefs, miters, unfolding, the bends of a flat |
| `Sources/Core/FeatureTree.swift` | adding a sheet, walls and an unfolding, with their first settings |
| `Sources/App/Workbench.swift` | the rail's Sheet, Bend and Unfold |
| `Sources/App/Inspector.swift` | their settings |
| `Sources/Core/Drawing/DrawingFlat.swift` | the flat pattern on a drawing |
| `Tests/CoreTests/SheetMetalReliefTests.swift` | reliefs and miters, and those imported |
