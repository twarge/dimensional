# Features

[Cadmium](../Cadmium.md) › Features

Each feature is one step in a body's history. Inside the braces, features operate on the current body. Don't name it: a feature that changes the body, such as `fillet`, is refused if you do. See the [reference](reference.md) for the full argument list.

Every feature also takes these:

| Argument | Meaning |
| --- | --- |
| `hidden = true` | build the feature and hide it from view |
| `suppressed = true` | skip the feature when evaluating the history |
| `union = false` | keep the new solid separate for a later `union`, `cut` or `intersect` |

A standalone feature without braces also accepts the [body appearance arguments](bodies.md#bodies) `material`, `color`, `opacity`, `emissivity` and `film`. Inside a body, set these once on the body. The reader rejects them on individual features.

## Solids from sketches

### Extrude

`extrude` pushes a sketch's regions out along its normal; `extrudeCut` takes
them out of the body.

```cadmium body figure=features-extrude from=1,-1,0.8
Profile = sketch(on = XY) {
  e0 = line(start = [var 0, var 0], end = [var 40, var 0])
  e1 = line(start = [var 40, var 0], end = [var 40, var 20])
  e2 = line(start = [var 40, var 20], end = [var 0, var 20])
  e3 = line(start = [var 0, var 20], end = [var 0, var 0])
  coincident([e0.end, e1.start])
  coincident([e1.end, e2.start])
  coincident([e2.end, e3.start])
  coincident([e3.end, e0.start])
}
Block = extrude(Profile, length = 15)
Slot = sketch(on = Block.end) {
  e0 = circle(center = [var 12, var 10], radius = var 4)
  e1 = circle(center = [var 28, var 10], radius = var 4)
}
Pockets = extrudeCut(Slot, length = 6)
```
<!-- figure features-extrude A rectangular block with two round pockets in its top -->
<img src="figures/features-extrude.avif" alt="A rectangular block with two round pockets in its top">
<!-- /figure -->

How far it goes is one of:

| Written | Goes |
| --- | --- |
| `length = 15` | that far |
| `extent = throughAll` | through everything (what a cut does when it says nothing) |
| `to = Block.end` | up to a face; `offset = 2` stops short of it, into the solid it bounds |
| `extent = toFirst`, `extent = toLast` | to the first or the last face in its way |
| `to = Mid` | up to a datum plane, or `to = { origin = […], normal = […] }` |
| `extent = toShape` | to the shape it runs into |

`symmetric = true` goes half its length each way. In its place a second side may
go its own way: `lengthBehind = 10`, `extentBehind = throughAll`,
`toBehind = Block.start`, `extentBehind = toFirst`, `extentBehind = toLast`, each
with `offsetBehind`. `start = Block.end` or `startOffset = 2` starts it
somewhere other than its sketch's plane. `taper = 3deg` and `taperBehind`
slope its sides. `direction = [0, 1, 1]` extrudes along that rather than the
normal, the length measured along the normal unless `alongDirection = true`.
`reversed = true` turns it the other way, and `regions = […]` takes only some
of the sketch's regions (see [Regions](sketches.md#regions)).

### Revolve

`revolve` turns a sketch about an axis; `revolveCut` takes what it sweeps out of
the body.

```cadmium body figure=features-revolve from=1,-1,0.5
Profile = sketch(on = XZ) {
  e0 = line(start = [var 0, var 0], end = [var 12, var 0])
  e1 = line(start = [var 12, var 0], end = [var 12, var 4])
  e2 = line(start = [var 12, var 4], end = [var 5, var 4])
  e3 = line(start = [var 5, var 4], end = [var 5, var 20])
  e4 = line(start = [var 5, var 20], end = [var 0, var 20])
  e5 = line(start = [var 0, var 20], end = [var 0, var 0])
  coincident([e0.end, e1.start])
  coincident([e1.end, e2.start])
  coincident([e2.end, e3.start])
  coincident([e3.end, e4.start])
  coincident([e4.end, e5.start])
  coincident([e5.end, e0.start])
}
Spindle = revolve(Profile, axis = Y, angle = 360deg)
```
<!-- figure features-revolve A turned spindle: a flange with a narrower shaft above it -->
<img src="figures/features-revolve.avif" alt="A turned spindle: a flange with a narrower shaft above it">
<!-- /figure -->

The axis is the sketch's `X` or `Y`, a datum axis by its name, or
`{ origin = [x, y, z], direction = [x, y, z] }`. It turns `angle`, or up to a
face (`to = …`, `extent = toFirst`, `extent = toLast`), with `angleBehind`,
`symmetric = true` and `reversed = true` as an extrusion has them.

### Helix

`helix` sweeps a sketch round an axis and along it, as a thread or a spring;
`helixCut` cuts it.

```cadmium body figure=features-helix from=1,-1,0.4
Wire = sketch(on = XZ) {
  e0 = circle(center = [var 10, var 0], radius = var 1)
}
Spring = helix(Wire, axis = Y, pitch = 4, turns = 5)
```
<!-- figure features-helix A coil spring of five turns -->
<img src="figures/features-helix.avif" alt="A coil spring of five turns">
<!-- /figure -->

It takes `turns`, `leftHanded = true`, `reversed = true` and `growth`, how
much its radius grows each turn.

### Sweep and loft

`sweep(Profile, path = Route)` sweeps a profile along a path sketch, with
`twist = 90deg` from one end to the other. `loft([Bottom, Middle, Top])` makes
a solid through a list of sketches in turn, `ruled = true` with flat faces
between them, `apex = [x, y, z]` to a point, `developable = true` for faces
that unroll flat. Each has a `…Cut` form.

```cadmium body figure=features-loft from=1,-1,0.6
Bottom = sketch(on = XY) {
  e0 = circle(center = [var 0, var 0], radius = var 15)
}
Top = sketch(on = offsetPlane(XY, offset = 30)) {
  e0 = circle(center = [var 0, var 0], radius = var 6)
}
Nozzle = loft([Bottom, Top])
```
<!-- figure features-loft A cone-like nozzle lofted between a large circle and a small one above it -->
<img src="figures/features-loft.avif" alt="A cone-like nozzle lofted between a large circle and a small one above it">
<!-- /figure -->

## Primitives

A primitive is a solid with no sketch:

| Written | Makes |
| --- | --- |
| `box(length = 40, width = 20, height = 5)` | a box along X, Y and Z |
| `cylinder(radius = 3, height = 10)` | a cylinder along Z |
| `sphere(radius = 5)` | a sphere |
| `cone(bottomRadius = 5, topRadius = 2, height = 8)` | a cone, or a frustum |
| `torus(majorRadius = 10, minorRadius = 2)` | a ring |
| `wedge(xMin = 0, …, z2Max = 1)` | a wedge, by the bounds of its two ends |
| `ellipsoid(xRadius = 4, yRadius = 6, zRadius = 2)` | an ellipsoid |
| `tetrahedron(edge = 10)`, `octahedron`, `dodecahedron`, `icosahedron` | a regular solid, by its edge |

Each takes `position`, `axis` and `angle` to place it, and stands with its
middle at its position: a box reaches half its length, width and height either
side of it, and a cylinder or a cone half its height above and below. A
primitive may begin a
body; after the body has a solid, it must say `union = false` and is joined,
cut or intersected by a statement of its own (see
[More solids in one body](bodies.md#more-solids-in-one-body)):

| Written | Does |
| --- | --- |
| `union(Boss)` | joins `Boss` to the body |
| `cut(Bore)` | takes `Bore` out of it |
| `intersect(Lens)` | keeps only what is in both |

Each takes one solid or a list of them.

## Edges and faces

### Fillet and chamfer

```cadmium body figure=features-blends from=1,-1,0.8
Block = box(length = 40, width = 30, height = 12)
Round = fillet(radius = 3, edges = [
  edge(Block.end, Block.u_min),
  edge(Block.end, Block.v_min),
])
Bevel = chamfer(length = 2, faces = [Block.u_max])
```
<!-- figure features-blends A block with two rounded top edges and a beveled end -->
<img src="figures/features-blends.avif" alt="A block with two rounded top edges and a beveled end">
<!-- /figure -->

`fillet(radius = 3, edges = […])` rounds edges, and
`chamfer(length = 2, edges = […])` bevels them, each edge `edge(a, b)`. Either
takes `faces = [a face]` for every edge round the face, with or without
`edges`.
A chamfer may be uneven, `secondLength = 3` or `angle = 30deg`. A blend may
also vary along the edge: `radii = [2, 4]` (`lengths` for a chamfer),
`endRadius` (`endLength`, `endSecondLength`), and a fillet takes `rho`,
`middleRadius` and `setback`.

An edge is named by the two faces it lies between (see
[Faces](faces.md#edges)).

### Shell, offset and thicken

`shell(thickness = 2, faces = [Box.end])` hollows the body to walls of that
thickness, opening the faces listed; `outward = true` puts the walls outside,
`rounded = true` rounds their outside corners. `offset(distance = 1)` grows the
whole body by that much (shrinks it by less than nothing).
`thicken(thickness = 2, faces = […])` thickens faces into a solid.

```cadmium body figure=features-shell from=1,-1,1
Tray = box(length = 50, width = 30, height = 15)
Hollow = shell(thickness = 2, faces = [Tray.end])
```
<!-- figure features-shell An open-topped tray with thin walls -->
<img src="figures/features-shell.avif" alt="An open-topped tray with thin walls">
<!-- /figure -->

### Changing faces

| Written | Does |
| --- | --- |
| `moveFaces(distance = 2, faces = […])` | moves faces along their normals, and the body with them |
| `draft(angle = 3deg, faces = […], origin = [x, y, z], pull = [0, 0, 1])` | slopes faces for a mold, about a neutral plane through `origin`; `parted = true` slopes them both ways from it |
| `fullRound(faces = [a, b, c])` | rounds a wall between two faces right across, taking out the middle face |
| `defeature(faces = […])` | takes faces away, as a hole or a fillet, and heals the solid |

### Surface finish

`surface(faces = […], texture = beadBlasted, ra = 0.8)` says how faces are
finished: `texture` is one of `asMachined`, `ground`, `lapped`, `polished`,
`beadBlasted` or `anodized`, and `ra` the roughness in µm. An optical surface
may say `scratchDig`, `flatness`, `coating` (`antiReflection`,
`highReflection`, `mirror`, `beamsplitter` or `protective`), `wavelength`,
`angle`, `reflectance` and `spec`, and any may say `note`. With no `faces` it
is every face of the body.

## Holes and threads

```cadmium body figure=features-holes from=1,-1,1.1
Plate = box(length = 60, width = 30, height = 10)
Spots = sketch(on = Plate.end) {
  e0 = point(at = [var -20, var 0])
  e1 = point(at = [var 0, var 0])
  e2 = point(at = [var 20, var 0])
}
Clear = hole(Spots, extent = throughAll, counterbore = { diameter = 11, depth = 6 }, clearance = { size = "M6x1" }, diameter = var 6.6)
```
<!-- figure features-holes A plate with three counterbored clearance holes in a row -->
<img src="figures/features-holes.avif" alt="A plate with three counterbored clearance holes in a row">
<!-- /figure -->

`hole` drills at each circle and point of its sketch, `depth = 8` deep or
`extent = throughAll`. `point = 118deg` gives it a drill point, and
`depthToTip = true` measures the depth to the point's tip. Its mouth may be
`counterbore = { diameter = 11, depth = 6 }`,
`countersink = { diameter = 12, angle = 90deg }`, or
`counterdrill = { diameter = 8, depth = 2, angle = 90deg }`. `taper = 2deg`
tapers it and `reversed = true` drills it the other way.

The sketch may be another body's: `hole(Cover.Spots, depth = 8, start = entry)`
drills this body under the holes in `Cover`. `start = entry` measures each hole
from where it goes into this body instead of from the sketch.

Give a hole a `thread`, `clearance` or `takes`, and Dimensional works out its diameter:

- `thread = { size = "M6x1" }` is tapped: drilled at the tap drill, threaded as
  deep as the hole unless it says `depth = 9`, or `depth = tapped` for the
  depth a tap reaches. The thread may say `class = "6H"`,
  `leftHanded = true` and `modeled = true`, for a thread cut into the solid
  rather than drawn.
- `clearance = { size = "M6x1", fit = fine }` is a clearance hole for that
  screw. The fit is `fine`, `medium` or `coarse` (ISO 273's words), medium
  unless it says. ASME B18.2.8's words for the same three, `close`, `normal` and
  `loose`, are read too; the app writes ISO 273's, and an inch screw's as
  its standard calls them.
- `takes = { standard = "…", size = "…" }` is a hole made for a pin, an insert,
  a shoulder or a wood screw. For a wood screw, a blind hole is its pilot, in
  what it is screwed into, and a hole right through is the clearance for its
  shank, in what it holds down.

The diameter such a hole comes to is written last, after `var`, for whoever
reads it: it is worked out again when the document is read.

`thread(face = Shaft.e0, size = "M8x1.25", length = 12)` threads a round face:
outside on a shaft, inside in a bore. It takes `class`, `offset` (from the open
end), `leftHanded = true`, `modeled = true` and `reversed = true` (from the
other end).

## Moving and copying

| Written | Does |
| --- | --- |
| `move(by = [10, 0, 5])` | moves the body |
| `move(axis = Z, angle = 30deg, by = [10, 0, 0])` | turns it, about the origin or `about = [x, y, z]`, and then moves it |
| `move(from = [0, 0, 0], to = [10, 0, 5])` | moves it so that the one point is where the other was |
| `mirror(origin = [0, 0, 0], normal = [1, 0, 0])` | the body's mirror image in its place; `plane = Mid` for a datum plane |
| `bind(Sketch, by = […])` | a copy of a sketch or solid from elsewhere, kept up to date with it, placed as `move` places |

A turn says both its `axis` and its `angle`; `from` and `to` are said without
`by` or `about`.

### Patterns

A pattern repeats a list of the body's features:

```cadmium body figure=features-pattern from=1,-1,1.2
Plate = box(length = 80, width = 30, height = 5)
Spot = sketch(on = Plate.end) {
  e0 = circle(center = [var -30, var 0], radius = var 3)
}
Bore = extrudeCut(Spot)
Row = linearPattern([Bore], instances = 4, spacing = 20, axis = [1, 0, 0])
```
<!-- figure features-pattern A long plate with a row of four evenly spaced holes -->
<img src="figures/features-pattern.avif" alt="A long plate with a row of four evenly spaced holes">
<!-- /figure -->

| Written | Repeats |
| --- | --- |
| `linearPattern([Bore], instances = 4, spacing = 20, axis = [1, 0, 0])` | in a line; `spacings = [15, 25, 20]` for each gap; `instances2`, `spacing2`, `axis2` for a grid |
| `circularPattern([Bore], instances = 6, axis = [0, 0, 1], center = [0, 0, 0])` | round an axis, a whole turn shared out among them; `angle = 90deg` for less; `angles = […]` for each copy's step |
| `scaledPattern([Bore], instances = 3, factor = 2)` | larger each time |
| `mirrorFeatures([Bore], origin = [0, 0, 0], normal = [1, 0, 0])` | mirrored; `plane = Mid` for a datum plane |

A circular pattern's axis may also be a round face or an edge
(`axis = Shaft.e0`, `axis = edge(a, b)`), a piece of a sketch by its name
(`axis = Sketch.rim`) or a datum axis, each with `reversed = true`. Given a
body rather than a list, each pattern repeats the whole body (see
[Patterns of bodies](bodies.md#patterns-of-bodies)).

A circular pattern's `angle` is the whole arc its copies are shared out over,
as a sketch's `circularPattern` takes it: with none said they go round a whole
turn, the last one step short of the original, and over less than a whole
turn there is a copy at each end of the arc. A pattern of features and a
sketch's pattern share their names: inside a sketch's braces `linearPattern`
and `circularPattern` are the sketch's, and outside them they repeat features
or bodies.

## Datums

A datum is reference geometry: a plane, an axis or a point made from the
model, which sketches, extrusions, patterns and mates can use.

```cadmium body figure=features-datum from=1,-1,0.8
Block = box(length = 40, width = 20, height = 20)
Mid = datumPlane([Block.u_min, Block.u_max], method = midplane)
Rib = sketch(on = Mid) {
  e0 = circle(center = [var 0, var 0], radius = var 5)
}
Pin = extrude(Rib, length = 60, symmetric = true)
```
<!-- figure features-datum A block with a round pin through its middle, sketched on a datum plane midway between two faces -->
<img src="figures/features-datum.avif" alt="A block with a round pin through its middle, sketched on a datum plane midway between two faces">
<!-- /figure -->

`datumPlane`, `datumAxis` and `datumPoint` each take a list of what they are
made from (faces, edges, corners, other datums, or `XY`, `XZ`, `YZ`, `X`, `Y`,
`Z` and `ORIGIN`) and how they are made from them, `method = …`, where that is
not the one the references suggest:

`offset`, `angle`, `threePoints`, `normal`, `midplane`, `tangent`,
`lineAndPoint`, `parallel`, `twoPoints`, `edge`, `circleAxis`, `cylinderAxis`,
`intersection`, `normalAxis`, `vertex`, `midpoint`, `center`, `crossing`,
`nearest`, `projection`.

`offset = 5` moves a plane along its normal, `angle = 30deg` turns it about
the axis among its references, `flipped = true` turns it over, and
`size = 40` is how large it is drawn.

## Imports

`importStep("Imports/Bracket.step")` reads a solid from a STEP file kept in the
package. The file is kept byte for byte as its vendor shipped it, so a version
control system stores it once and the history stays something to read.

A STEP file of several solids is read a piece at a time:
`importStep("Imports/Kit.step", piece = "Bracket")`. In an assembly a piece is
named by the way to it from the top, with the file's own number for it,
`"Plate#37"`, and `:2`, `:3` for the same one placed again; the app writes
these when it opens the file. The same file imported
again is `importStep(sameFileAs = Bracket)`. `replacing = true` and
`madeFrom = [Base, Arm]` say that it stands for bodies modeled in the
document, which it replaces. In a document that is one file, the STEP text is
written in the statement itself, `importStep(text = "…")`.

A mesh, a file of triangles, is read by `importMesh("Imports/Cover.stl")`, or
an `.obj` or `.3mf` file, as a solid of flat faces named `f1`, `f2` and on,
the triangles that lie in one plane one face. `unit = in` says what unit the
file's numbers are in; otherwise an STL's or an OBJ's are the document's, and
a 3MF's are its own. A mesh that is not closed is refused. In a document that
is one file the bytes are written in the statement,
`importMesh(data = "…", format = stl)` (or `obj`, `threemf`).

An import after a body's first solid says `union = false`, as a primitive does.

## Sheet metal

A sheet-metal body starts from a sketch of its outline, made a sheet of a
thickness, and is bent along its edges:

```cadmium body figure=features-sheet from=1,-1,0.8
Outline = sketch(on = XY) {
  e0 = line(start = [var 0, var 0], end = [var 60, var 0])
  e1 = line(start = [var 60, var 0], end = [var 60, var 40])
  e2 = line(start = [var 60, var 40], end = [var 0, var 40])
  e3 = line(start = [var 0, var 40], end = [var 0, var 0])
  coincident([e0.end, e1.start])
  coincident([e1.end, e2.start])
  coincident([e2.end, e3.start])
  coincident([e3.end, e0.start])
}
Blank = sheet(Outline, thickness = 1.5)
Flange = bend(edge = edge(Blank.end, Blank.e1), angle = 90deg, radius = 1, length = 20)
```
<!-- figure features-sheet A flat sheet-metal plate with one edge bent up at a right angle -->
<img src="figures/features-sheet.avif" alt="A flat sheet-metal plate with one edge bent up at a right angle">
<!-- /figure -->

`sheet(Outline, thickness = 1.5)` takes `symmetric = true` and
`reversed = true`. `bend` turns up a flange from an edge of the sheet's face:

| Argument | Meaning |
| --- | --- |
| `edge` | the edge it is bent along |
| `angle`, `radius`, `length` | how far, round how tight a bend, and how long a flange |
| `lengthTo = outerSharp` | what the length is measured to: `leg`, `outerSharp`, `innerSharp` or `tangent` |
| `position = inside` | where the bend is: `outside` the edge, `inside` it, `thicknessOutside`, or `offset = 2` from it |
| `gap = [start, end]`, `extend = [start, end]` | the flange cut back or carried on at its ends |
| `relief = [width, depth]`, `reliefFactor`, `reliefShape = round`, `reliefLeastGap` | the relief cut beside the bend, `rectangle` or `round` |
| `miter = [start, end]` | its ends mitered, as angles |

`Flat = unfold(face = Blank.end, kFactor = 0.44, union = false)` lays the
bent sheet flat from that face, with the neutral line `kFactor` of the way
through the thickness. The flat blank is a solid of its own, beside the bent
body, and so says `union = false`. A drawing lays a bent body flat with no
`unfold`, with a line at each bend (see
[Flat patterns](drawings.md#flat-patterns)); where there is an `unfold`, the
drawing takes its face and K-factor.

## Decals

A decal is a picture on a face: a logo or a label. It changes nothing of the
solid.

```cadmium picture=Decals/Logo.png figure=features-decal from=0.3,-1,1.3
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Plate = body() {
  Slab = box(length = 60, width = 40, height = 4)
  Logo = decal(face = Slab.end, image = "Decals/Logo.png", width = 20, offset = [5, -2], rotation = 15deg, opacity = 0.8)
}
```
<!-- figure features-decal A flat plate with a small picture laid on its top face, turned a little -->
<img src="figures/features-decal.avif" alt="A flat plate with a small picture laid on its top face, turned a little">
<!-- /figure -->

The picture is a PNG or a JPEG in the package's `Decals/` folder, or in a
document that is one file, `data = "…"`, its bytes in base64. Its middle is
`offset` from the middle of the face, across and up; it is `width` wide and as
high as the picture's shape makes it, turned `rotation` counterclockwise,
with `opacity` from 0 to 1. A decal goes on a flat face or a round one: on a
cylinder up is along the axis and across is round it, so a label wraps.

## Notes

A note is text kept in the history. It builds nothing and changes nothing.

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Read me = note("Print this in PETG, flat side down.")

Plate = body() {
  Slab = box(length = 60, width = 40, height = 6)
  Stock = note("From 6 mm stock.")
  Rounds = fillet(radius = 2, faces = [Slab.end])
}
```

A note can go anywhere: in the document, a part or a body, before or after any
other statement. It belongs to the body or part whose braces it is in, and is
copied, moved and deleted along with the rest of it. For a note about one feature, put it next to the
feature.

`caveat("…")` is a note that warns. A FreeCAD import adds one after each feature
it could not carry over exactly. It starts with the feature's name and says what
is different.

In the app, choose **Add Note** from a row's shortcut menu, then write it in the
inspector. On a part, the note goes in the part. On anything else, it goes just
after it.

## Fasteners

`fasten` puts screws in a hole feature's holes, one for each, and keeps them
there as the holes move:

```cadmium figure=features-fasten from=1,-1,0.9
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Base = body(material = "aluminum") {
  Plate = box(length = 50, width = 30, height = 8)
  Spots = sketch(on = Plate.end) {
    e0 = point(at = [var -15, var 0])
    e1 = point(at = [var 15, var 0])
  }
  Tapped = hole(Spots, depth = 8, thread = { size = "M5x0.8" }, diameter = var 4.2)
}
Screws = fasten(Base.Tapped, length = 12)
```
<!-- figure features-fasten A plate with two socket-head screws in tapped holes -->
<img src="figures/features-fasten.avif" alt="A plate with two socket-head screws in tapped holes">
<!-- /figure -->

It is written beside the bodies, not in their braces. The screw's size comes
from the hole's thread; `length` is the screw's. A screw is a socket head cap
screw unless it says `head = button`, or another head, or
`standard = "DIN96"`; `drive` gives a drive other than the head's usual one.
`washer = true`, `lockWasher = true` and `nut = true` add what goes with it. A
washer or a nut other than the usual one is its standard,
`washer = "ISO7093-1"` or `nut = "ISO7040"`, and a nut with more to say has
braces: `nut = { standard = "…", washer = true, lockWasher = true, depth = 2 }`; `offset` moves the screws along their holes;
`modeledThread = true` models the screw's thread and `leftHanded = true` makes
it left-handed. `material` is the screws'. An inch screw's length is written in
inches, `length = 0.4375in`. What the screws weigh
and take up is measured by the `fasten`'s name, for all of them:
`mass of Screws` (see [Measured values](values.md#measured-values)).

A single screw, nut or washer standing anywhere is `fastener`:
`fastener("ISO4762", size = "M6", length = 20, position = […])`.

## Optics

An optical bench in the model is made of `lightSource`, `lens`, `cylinderLens` and `detector`,
each placed with `position`, `axis` and `angle`:

| Written | Is |
| --- | --- |
| `lightSource(shape = beam, radius = 2, rays = 32, wavelength = 633)` | a beam, or `shape = point` with `halfAngle = 10deg` (or `fill`, to fill the lens), wavelength in nm or a list of them; `surroundingIndex` where it is not air; `pattern = even` or `random` for rays in no rings |
| `lightSource(shape = bar, fastAngle = 30deg, slowAngle = 8deg, stripe = 0.1, rays = 500, wavelength = 976)` | the bar of a laser diode, by the full widths at half maximum of its far field across its X and its Y, and the width of its stripe; `slowOrder = 2` for a single mode, and `emitters = 19, pitch = 0.5` for a row of stripes |
| `lens(front = 50, back = -50, thickness = 5, diameter = 25)` | a lens by the radii of its two faces; `frontConic`, `frontAspheric`, `backConic` and `backAspheric` for an asphere |
| `cylinderLens(back = -20, thickness = 4, height = 10, length = 12)` | a lens curved across its X alone, or with `along = X` across its Y; a face with no radius is flat, and one can be aspheric as a `lens`'s can |
| `detector(width = 10, height = 10)` | where rays are caught; `focus = follow` to stand at the focus |

They are traced by the Optics panel; see [Optics](../design/optics.md).
