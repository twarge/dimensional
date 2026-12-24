# Faces, edges and vertices

[Cadmium](../Cadmium.md) › Faces, edges and vertices

Each feature names the faces it creates. For example, `Block.end` identifies the end face of `Block`. Adding a hole earlier in the history or changing a dimension leaves that reference intact.

## Faces

A face's name is the feature's name, a full stop, and what the feature calls
the face:

| Feature | Its faces |
| --- | --- |
| An extrusion | `start` and `end`, its two ends; its sides each by the name of the sketch piece it was swept from |
| A box | `start` and `end` (below and above), `u_min` and `u_max` (its ends along X), `v_min` and `v_max` (along Y) |
| A hole | Faces follow the profile from the opening down. In a plain hole, `e1` is the wall. In a counterbore, `e1` is the counterbore wall, `e2` its floor and `e3` the bore wall. The drill point comes last. |
| A fillet | each round after the two faces it joins: `Round.round_Block_end_Block_u_min` |
| A shell | `inner`, the walls it leaves inside |
| A bend | `face` and `back`, the two sides of the new wall; `end`, its far edge, which the next bend is made along; `side1` and `side2`, its ends; `bendFace`, `bendBack`, `bendSide1` and `bendSide2`, the bend's own; `shoulder`, `notchSide1`, `stripFace`, `relief1End` and the like where the wall is wider than the bend, set back, set out or relieved |
| A `bind` of a solid | each face by its own name and by the bind's, `Top.bound` |
| A tetrahedron, octahedron, dodecahedron or icosahedron | `f1`, `f2` and on, from the top down and then round from X |
| A mesh | `f1`, `f2` and on |
| A STEP file | a name from the face's own shape and place, `Screw.face_3f9a01c2e47b`, with `_2`, `_3` for faces that are the same; in a file Dimensional wrote, the name the face had, `Bracket.Pad.e1` |

For other features, [look up the face name](#finding-a-name) in Dimensional.

An extrusion's side face is named after the sketch piece it was swept from,
whatever that piece is called and wherever it stands in the sketch: a piece
the app drew, `e5`, sweeps `Block.e5`, and one written `right` sweeps
`Block.right`. The app keeps the name when it saves.

```cadmium body
Profile = sketch(on = XY) {
  bottom = line(start = [var 0, var 0], end = [var 30, var 0])
  right = line(start = [var 30, var 0], end = [var 30, var 20])
  top = line(start = [var 30, var 20], end = [var 0, var 20])
  left = line(start = [var 0, var 20], end = [var 0, var 0])
  coincident([bottom.end, right.start])
  coincident([right.end, top.start])
  coincident([top.end, left.start])
  coincident([left.end, bottom.start])
}
Block = extrude(Profile, length = 10)
Edge = fillet(radius = 2, edges = [edge(Block.right, Block.top)])
```

The fillet rounds the edge between the faces swept from `right` and `top`. A
rectangle's or a polygon's sides sweep faces named after its pieces,
`Block.rect_side0` and `Block.hex_side2`.

A face that later features changed may carry several names. Where its first
name alone no longer says which face it is, it is written with all of them,
`face(Pad.e3, Shell.inner)`, and where that is still more than one face, with
what tells it from the others: `original = true` for the one that was there
first, `beside = [Slot.e2]` for the one beside another, or
`near = [x, y, z]` for the one nearest a point.

From outside the body, a face is named through the body, as any name is:
`Base.Block.end` (see [Names and scopes](syntax.md#names-and-scopes)).

## Edges

An edge is the two faces it lies between:

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Edge = chamfer(length = 1, edges = [edge(Block.end, Block.v_min)])
```

`edge(a, b, exact = false)` is wherever the two faces'
surfaces meet, though the faces themselves no longer do, as when a later
feature has taken one of them away from the edge.

## Vertices

A corner is three or more faces that meet at it:

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Corner = datumPoint([vertex(Block.end, Block.u_max, Block.v_max)])
```

`vertex(a, b, c, near = [x, y, z])` is the one nearest that point where the
faces meet at more than one.

## The origin

`XY`, `XZ` and `YZ` are the origin planes, `X`, `Y` and `Z` its axes, and
`ORIGIN` its point. A body's or a part's own origin planes and axes are
`origin(Bracket, XY)`, which mates use (see [Assemblies](assemblies.md)).

## Finding a name

The app shows each face's name when you select it. Without a window, the MCP
server's `inspect` tool lists every face, edge and corner of a solid with the
exact text that names each (see [Editing Cadmium files](working.md#the-mcp-server)):

```
Plate.start, Plate.end, Plate.u_min, Plate.u_max, Plate.v_min, Plate.v_max
edge(Plate.end, Plate.v_min)
vertex(Plate.end, Plate.v_min, Plate.u_min)
```

Copy a name from there rather than working it out.

A name is not given twice while a document is open: delete `Pocket`, make
another, and it is `Pocket 2`.
