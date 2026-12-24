# Import and export

Dimensional exchanges models with other CAD tools through STEP, mesh files and FreeCAD documents. The FreeCAD importer distinguishes editable features, fixed geometry and objects it can't translate.

See [Imports](../cadmium/features.md#imports) and [Renders and
exports](../cadmium/outputs.md) for the Cadmium syntax.

| Format | In | Out |
|---|---|---|
| STEP | exact solids, one feature per solid | exact solids, one file |
| FreeCAD `.FCStd` | features, rebuilt here | features, rebuilt by FreeCAD |
| STL | a solid of flat faces | triangles |
| OBJ | a solid of flat faces | |
| 3MF | a solid of flat faces | triangles, each body named and colored |
| USDZ | | triangles with materials |
| PDF, SVG, DXF, PNG, JPEG | | a drawing's sheet; a sketch as DXF or SVG; a render as JPEG |
| CSV | | a [bill of materials](bills-of-materials.md) |

## Bringing files in

Choose **File ▸ Import…** (⇧⌘I) or drop files anywhere in the window. Importing several files together creates one undo step and one report. Drop an image onto the window to apply it as a decal to the selected face.

Opening a file in another format creates an untitled document. Dimensional leaves the original untouched and prompts for a destination when you first save.

A STEP or mesh file is kept in the document byte for byte.

Only the drop target under the pointer is asked whether it takes a file, and one that
takes text alone turns the file away. So everything in the window that takes a dragged row
or material takes files as well, and hands them on. The sidebar's list needs more: SwiftUI
registers the outline view behind a Mac list for whatever its rows take, and that view
turns files away. `FileDropCatcher` lies over the list, takes files itself, and keeps the
outline view registered for nothing. An `onMove` or `onInsert` on the list would register
it again and break this.

## STEP

**In.** A file of one solid is one feature. A file of several is a part named for the file
with a feature for each solid, named by the use that places it or by its product's name.
The document keeps the file once however many pieces it has. A solid placed many times is
as many features, not instances of one.

**Face names.** No feature of the document made the faces of an import, so each is named
for what it is: a hash of its surface's kind and sizes, its area, its bounding box and its
centroid, and which way it looks where it is flat, all to the micron. The same part
written again with its faces in another order keeps the same names. Faces alike in all of
that are numbered after the first. Face names in a file that Dimensional wrote come in
under the import's own name.

**Color.** The file colors each solid and each face, and a feature is drawn in one color.
It takes the color that covers most of its surface, each face counted in its own color or
else its solid's. The color is read from the file each time and not written into the
document. A color the document gives wins.

**Out.** Every solid at the end of the history goes into one file, each a product of its
own. Colors are not written.

## Meshes

**In.** The triangles of an STL (binary or text), an OBJ or a 3MF become a solid.
Triangles that touch and lie in one plane, facing one way, become one face with its
outline and holes, so a box has six faces and not twelve. Each shell is sewn on its own
and the shells are joined, so a 3MF of parts set into one another is one solid. It can be
cut, patterned, sectioned, measured, mated and drawn like any other.

The file never said what was a curve. A round hole stays a ring of flat faces, which no
pin mates to and no drawing dimensions as a diameter.

| Refused | Why |
|---|---|
| A mesh with an edge on one triangle only, or on more than two | It closes no volume. The message says how many |
| More than 30,000 corners in one shell | Sewing time grows as the square of the corners; this many take some ten seconds |
| More than 200,000 triangles, or 128 MB | Refused as the file is read |

STL and OBJ files say no unit and are read in the document's. A 3MF says its own. The
inspector's Unit overrides either.

**Out.** STL, 3MF and USDZ hold the triangles the canvas draws, as fine and no finer. A
3MF is in millimeters and keeps bodies apart, named and colored, with the corners shared
so that a slicer finds each solid closed. A part shown many times is written once and
placed many times. For geometry that is to be worked on further, use STEP.

## FreeCAD documents in

A FreeCAD file is its own engine's state, and Dimensional has a different kernel. So the
file is translated, not opened: the importer reads the design and springrep rebuilds it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-FreeCAD-dark.avif">
  <img src="../screenshots/Dimensional-FreeCAD.avif" alt="A FreeCAD PartDesign example imported, its features in the history and rebuilt by springrep">
</picture>

### The rule

**Every feature that comes across is checked where the file allows it.** FreeCAD stores
beside each object the shape it last computed. A feature that says more than a plain
length or angle is rebuilt here and measured against that shape. If it does not measure
the same, the stored shape takes its place.

| Outcome in the import report | What it means |
|---|---|
| Translated | a feature here, which follows its numbers |
| Approximated | something differs, and the report says what. Often a stored shape stands in: it looks right and no longer follows what it was made from |
| Skipped | nothing came in, and the report says why. Later features build on the solid before it |

A stored shape takes the place of the solid its feature changed, so the two are one body.
The features after it build on it, and its reason is kept in a caveat after it, which starts with its name. A solid that never
had a history, such as a STEP file imported into FreeCAD, comes from its stored shape as
an exact translation. The same shape stored many times is one file in the document.

A stored shape is read exactly: planes, cylinders, cones, spheres, tori, extruded and
revolved surfaces and splines, with the lines, conics and splines that bound them. Not
read are a shape with no solid in it, one in FreeCAD's binary form, and one with a curve
offset from another. Such an object is skipped.

### Finding faces and edges

FreeCAD names a face or an edge by OpenCascade's count, such as `Edge17`. That count means
nothing to another kernel. The importer looks the number up in the stored shape and finds
the face or edge of the solid built here that lies in the same place. From then on it is
known by the names of the features that made it, and follows them.

The solid built here is needed for this, so an import builds the history as far as each
feature that names an edge or a face.

### PartDesign features

| FreeCAD | Comes in as a feature | Stands as its stored shape |
|---|---|---|
| Pad, Pocket | a length, two sides, symmetric, through all, up to the first or last face, a face, a datum plane or the body's own shape; offset, tapered, along a direction of its own; started off the sketch or at a face or plane; a pocket of a length that keeps what it meets, as two features | up to a shape of several faces; a pocket that keeps what it meets through all or up to a face; one both tapered and slanted, unless it measures the same |
| Revolution, Groove | an angle, two angles, symmetric, a groove through all, up to the first or last face, or up to a flat face whose plane holds the axis | up to a shape or a face off the axis; a second side up to a face; both ways up to a face; started off the sketch's plane |
| Hole | depth or through, drill point, counterbore, countersink, counterdrill, taper; threads, cosmetic or modeled, by size, class, depth and hand | one that keeps what it meets |
| Fillet, Chamfer | edges and whole faces; a chamfer of one distance, two, or a distance and an angle | one of every edge; an edge not found; an angled chamfer of several edges whose faces meet at different angles |
| Thickness | made the Skin way, inward, or outward joined Intersection | the Pipe or RectoVerso way; outward joined Arc, which rounds the wall about each edge |
| Draft | about the same neutral plane, pulled the same way | where the plane or pull is not one that is read |
| Defeaturing | where the faces around the gap close it alone | where they do not |
| Loft | through whole sketches | closed on itself, or through part of a sketch or a point |
| Pipe | along a whole sketch, Standard or Frenet; corners mitered between two lines and turned at an arc; along a Part helix in Frenet mode, as a helix | Fixed, Binormal or Auxiliary; more sections; part of a path; other corners; a helix in Standard mode, or with the profile's plane meeting it elsewhere than its start |
| Helix | any two of pitch, height and turns; left-handed; reversed | a radius that grows as it turns |
| Mirrored, LinearPattern, PolarPattern | features or the whole shape; evenly or unevenly spaced; a turn about a sketch or origin axis, a datum, or an edge of the solid | copies whose places do not match |
| Scaled | features, alone or in a MultiTransform | the whole shape; runs longer than one copy in a MultiTransform |
| MultiTransform | its transformations one after another | any that does not measure the same |
| PointPattern, PathPattern | | always |
| Box, Cylinder, Sphere, Cone, Torus, Prism, Wedge, Ellipsoid | whole and upright, joined or cut | part of a turn, or leaning |
| Boolean, base feature | the other bodies, taken from where they stand | |
| ShapeBinder, SubShapeBinder | of one whole sketch or solid | of some edges, of several objects, offset, not Relative, or in another file: the binder is not translated, and a pad of it stands as its shape |

FreeCAD places a box by its corner and a cylinder by its base, and Dimensional places both
by their middles. Where a size follows a calculation, the place follows half of it, so the
corner or the base stays where FreeCAD has it.

### The rest

| FreeCAD | Comes in as | Not carried over |
|---|---|---|
| Part primitives | the same primitive | a partial turn: the whole one is built, and the report says so |
| Part Cut, Fuse, Common, and their multi forms | booleans | |
| Part Extrusion | an extrusion square to its sketch | its taper (the sides are straight); one at an angle stands as its shape |
| Part Mirroring | a mirror | |
| Part Fillet, Chamfer and other Part features | their stored shape | |
| Part Helix | nothing alone: it is a curve | |
| Draft circle, polygon, rectangle | a sketch | other Draft shapes |
| Body, `App::Part`, group, assembly | bodies and parts where they stand; a hidden container hides what is in it | |
| `App::Link` | the thing again, where the link puts it | a link into another document; an array shows one |
| Fasteners workbench screw, nut, washer | a fastener, seated on the edge it was put on | a size not in the tables here stands as its shape |
| Spreadsheet cells with an alias | the document's values | cells without an alias |
| Colors, transparency, visibility | each shape's own | a color or transparency for one face |
| Datum planes, lines and points | where they place what uses them | the datums themselves |
| VarSet, FEM objects | | not read, and not in the report |

### Sketches

- **Pieces.** Lines, arcs, circles, points, B-splines and whole ellipses come in, with
  construction geometry. Arcs of ellipses, hyperbolas and parabolas do not. A feature
  whose outline they leave open stands as its stored shape.
- **Constraints** are tried one by one against the geometry FreeCAD solved. One that holds
  is kept and drives the sketch. One that does not, or has no equivalent, is left out and
  reported.
- **Ellipses** keep their shape and place. The solver here has no ellipses, so what
  constrains one is left out.
- **B-splines** are exact: degree, poles, weights, knots and periodicity. Dimensions on
  the pole and weight circles go on shaping the curve. A point on an inner knot follows
  the curve, but a constraint on it cannot move it.
- **External geometry** comes in as a projection that follows the edge or corner where
  that is found on the solid built here. Otherwise it is held where FreeCAD projected it,
  and the report says so. It is read from files of FreeCAD 1.0 and later, which store it.
- **A sketch on a face** is attached to the flat face lying in its plane, and keeps its
  origin and turn. Where there is none, or two different ones, it stays where it was and
  follows nothing.

### Blends of a face

A fillet or chamfer that names a face takes that face here too, and an edge the face gains
later is rounded with the rest. Where the face cannot be named, or its blend does not come
out as FreeCAD's did, its edges are listed one by one.

A chamfer of two sizes measures the first on the lower-numbered of an edge's two faces.
Where that is not the face named, the two sizes come in changed over, which is the same
chamfer. Each keeps the calculation behind it. A chamfer at an angle cannot be changed
over, so it comes in as edges.

### Sheet metal

Three objects of the SheetMetal add-on come in as [sheet-metal](sheet-metal.md) features:
its base from a closed sketch, a wall on one edge, and an unfolding. A wall brings its
angle, radius, length and what that is measured to, Bend Type, gaps, extensions, reliefs,
and its miters where AutoMiter is off. A DIN K-factor is halved. Where an edge's first
end, a face's long edge or the way the sheet thickens is OpenCascade's to say, each is
tried and the stored shape decides.

Everything else in the add-on stands as its stored shape, and the steps after it are bent
from that: a wall on several edges, drawn by a sketch or set by another face, perforated
bends, other reliefs, a base from an open outline, a K-factor from a material sheet, base
shapes, bends on a corner, corner reliefs, extended faces, folds, forming, hems,
junctions, conversions of a solid, and wrapped or extruded cutouts.

### Spreadsheet values

Each alias becomes one of the document's values, and a number that followed it in FreeCAD
follows it here. **A calculation is kept only when it comes to the number FreeCAD last
worked out.** Anything else is left as that number, and the report says which and why: a
condition, a range, a cell with no alias, another object's property, a function or unit
with no counterpart.

Names and functions are respelled where the two languages differ. A sine of a bare number
is in degrees, as FreeCAD takes it. An alias that already means something here, such as
`h` for an hour, or that two sheets share, gets its sheet's label in front.

Merging a file into a document that already defines one of its names keeps the numbers and
lets the calculations go.

### Colors and transparency

FreeCAD keeps these in a view file that it writes only with its window open. A file saved
by `freecadcmd` has none. A part shown 80 % transparent comes in at an opacity of 0.2. The
alpha byte of a FreeCAD color is not its transparency and is ignored: some versions leave
it 0, and others write 255 on a part that is half clear. A sketch's own transparency is
not taken.

### What is measured

| Held to FreeCAD's shape | Measure | Within |
|---|---|---|
| Pads and pockets beyond a plain length, revolutions, grooves, holes, shells, drafts, booleans, whole-shape patterns | volume and extent of the whole solid | 1e-3 |
| Lofts, primitives, pipes, helices | volume and extent of what each added or took away | 1e-3 |
| Helices, uneven patterns, sheet-metal steps | also where it is centered, which tells one turned or spaced one way from the other | 1e-3 |
| Fillets and chamfers | the volume taken away | 2 % |
| Uneven chamfers | also where that volume is centered | 2 % of its size |
| Holes with modeled threads | volume | 1e-3 and half a percent of the ring the thread is cut in |

The slack is in millimeters and cubic millimeters, plus one part in a million. Modeled
threads have more because FreeCAD's thread faces are B-splines close to the helix, and
those here are exact.

## FreeCAD documents out

The export is the history, not the solids it led to. FreeCAD works the features out again
when it recomputes. The file also holds each body's solid as built here, so the model
shows as soon as it opens.

| Written as FreeCAD's own | Stands as the solid it left |
|---|---|
| sketches with their constraints | a sketch with a curve through points |
| extrusions: pad, pocket | one of some regions of its sketch, up to or from a face |
| revolution, groove, helix | one up to a face; a helix that moves out as it turns |
| hole | one with a modeled thread |
| mirror, linear and circular pattern | unevenly spaced, or copies that stand apart |
| box, cylinder, sphere, cone, torus | the other primitives, and one that does not start its body |
| boolean | one whose tool is not a body of its own |
| | fillet, chamfer, shell, draft, offset and other changes to faces; imports, fasteners, instances |

FreeCAD names edges and faces by OpenCascade's count, which only OpenCascade knows. A
fillet therefore cannot be told to it. Such a feature becomes a base feature whose
description says why, and what follows is built on that. A sketch on a face is written
where the face put it. A line or plane a feature goes by is the body's own axis or plane
where it is one, and else a datum written where it stood.

The solids are written with their true surfaces, so a fillet arrives round and a thread
helical. Where the two kernels differ, the writer does what OpenCascade wants:

- a face that winds past a turn of its surface is cut into a face for each turn
- an edge that a face only runs out along and back is left out of that face
- a cone opened past a right angle is measured the other way along

A solid with a surface OpenCascade's text has no form for, such as a ruled one, is written
as facets. The command line says which and why.

## Exports

The Export button in the toolbar opens the Export sidebar. It has a box for the model as
STEP, FreeCAD and 3MF, one for each drawing, bill of materials and render, and a small
picture of each drawing and render. What is ticked is part of the document. A new drawing
starts ticked, as a PDF.

- One file goes beside the document, named after it. Several go in a folder beside it,
  `NAME Exports`.
- A drawing goes out as a PDF, SVG, DXF, PNG or JPEG. The pictures are at 300 dots to the
  inch.
- Each file is written whole or not at all.
- Each line ends in a Copy and a Share button, which work whether or not the line is on.
- The File menu's Export commands write one file wherever the panel says. A drawing's row
  can also copy its sheet in any of its formats, and Shortcuts has actions for the common
  ones.

### Copy and Share

A line's Copy and Share buttons hand over that one export under its own name, such as
`Turned Base.pdf`. The file is made when it is asked for, from the document as it is then,
the same way the Export button makes it. It never comes from a file exported earlier, and
the document need not be saved.

- Copy puts the file on the clipboard. A drawing, a render and a bill of materials are
  there as their contents too, and an SVG and a CSV also as text, so they can be pasted
  into a page or a message. A slow copy does not replace something copied after it.
- Share opens the system's share sheet. The sheet asks for the file as it opens, and on an
  iPad and an iPhone comes up once it is made.
- A button turns into a spinner while its file is made. If the file cannot be made, the
  line says why. The buttons are off for the model and the renders while the document has
  no solid.
- The files are kept in the temporary folder for a day, since the clipboard refers to them.

### Staying up to date

Each file written carries a fingerprint in an extended attribute: a digest of the design
and the file's own settings. A file is out of date when it is missing or its fingerprint
is not the one it would get now. The files cannot be compared themselves, because a STEP
file and a PDF carry the time they were written. Export settings and bills of materials
are not part of the design's digest, nor is which file of the package a thing is kept in.
A CSV has a digest of its own text.

The document can bring its exports up to date when its window closes, and a moment after
each change. A window whose exports fail on closing stays open.

### The sandbox

A sandboxed app may write the document it was given and nothing else in that folder, which
is where exports go. So the first Export asks for the folder, and keeps the answer as a
security-scoped bookmark. A folder covers the folders inside it. An export that follows a
change never opens a panel; it says what it needs.

### Small pictures

The small pictures of drawings and renders are made from what the window has already
built, never by building the document again. They are made a moment after the design last
changed, and only for rows on screen. The old picture stands until the new one is ready.
None is made while the model is rolled back, nor a render's while a section cuts the
model.

### DXF

A sheet's DXF is for a CAD program that reads drawings and not PDFs. It is R12, which
nearly all of them read, at 1:1 in millimeters from the sheet's bottom left corner
whatever the drawing's units.

| Layer | What is on it |
|---|---|
| `VISIBLE` | edges, break lines, a thread's thin lines |
| `HIDDEN`, `CENTER` | hidden lines and center lines, each in its linetype |
| `HATCH` | a section's hatching |
| `DIMENSIONS` | lines, filled arrows and figures |
| `ANNOTATIONS` | notes, view names, cutting planes, detail circles |
| `BORDER`, `TITLEBLOCK` | the frame and zones; the title block |
| `BEND`, `BEND_TANGENT` | a flat pattern's bend lines |

A line style with no standard layer gets one named after it, so a new style reaches the
DXF without more work. Words are text at the sheet's height, and ⌀, ° and ± are DXF's own
codes. Shading and decals are pictures and are left out.

A sketch's DXF or SVG is its profile alone, in the sketch's coordinates at true size,
without construction geometry. Lines, circles and arcs go out as themselves. Splines and
ellipses go out as polylines, because R12 has no other form for them.

## Renders

A render is a picture of the model that the document keeps: where it is seen from, how it
is drawn and its size in pixels. The + at the head of the sidebar adds one of the view the
canvas has, ray traced, 1920 across at 3:2.

**Open, it is a frame on the live canvas.** The canvas turns and zooms as ever, and what
is outside the frame is dimmed. When the view has been still for a moment the picture
fades in, coarse at first, and then sharpens. Move the view and the model is back at once.

- The frame is always in the middle, because a camera looks along the middle of what it
  sees. The picture is the canvas's own camera cropped: a longer lens from the same place,
  not a nearer eye. Slide the view to move things in the picture.
- Its handles change its shape. The capsule below has a lock against moving the view by
  accident, the ratio (1:1, 5:4, 4:3, 3:2, 16:10, 16:9, 2:1 or Free) and the pixels.
- The style is one of the canvas's four, or Ray Traced.
- Done or Escape returns the canvas to the view it had before.

**A render keeps only the camera.** It shows the model as it stands, with no pose or
hiding of its own. It shows the whole model: a section's cut is put aside while a render
is open, and opening one closes the open study.

A picture on screen is made at the screen's size. Save Picture and an export make it at
the render's. An export ray traces where the render asks for it and the machine can, and
otherwise draws it. A finished picture is kept until its settings, the model, the lighting
or the size of its frame change, and an unfinished one goes on from where it had got to.

**A render never holds up a canvas.** The graphics processor runs one list of commands to
its end, so each pass is made in bands of rows that take about 4 ms. None starts while any
window's canvas has a frame to draw, or for 0.3 s after.

## Design decisions

| Decision | Reason |
|---|---|
| FreeCAD files translated and not opened | Their meaning is FreeCAD's code. Only the design in them can be carried over |
| Stored shapes stand in for what does not match | One feature with no counterpart does not cost the rest of the part, and a wrong solid is never passed off as the right one |
| Constraints and calculations tested against FreeCAD's numbers | The number in the file is the only proof that the translation means the same |
| Imported faces named by a hash | A count changes when the vendor writes the file again |
| Meshes refused when they do not close | Something built from them would fail later, with less to say why |
| FreeCAD export of features | FreeCAD opens the history, not a picture of where it led |
| Outward Arc-joined Thickness not made as a sharp shell | FreeCAD rounds the wall there, so the solid would differ |

## How it is checked

**Import.** `Tests/Fixtures` holds FreeCAD documents written by scripts beside them that
print what FreeCAD measures. The tests hold each translated feature to those volumes and
extents, and each stand-in to its reason.

| Fixture | Holds |
|---|---|
| `PartDesign.FCStd` to `PartDesign4.FCStd` | the features in the table above, translated and standing in |
| `Blends.FCStd` | fillets and chamfers, a corner rounded between two earlier rounds among them |
| `Pipes.FCStd`, `PolarAxes.FCStd`, `Threads.FCStd` | pipes; patterns about edges; modeled threads |
| `BSplines.FCStd`, `Projections.FCStd` | B-spline sketches; external geometry |
| `SheetMetal.FCStd`, `Fasteners.FCStd` | the two add-ons |
| `Links.FCStd`, `StandIns.FCStd`, `Transparency.FCStd` | links; stored shapes; opacity |
| `TwoLengthsPadCyclicExpr.FCStd`, `FEMBox.FCStd` | files from FreeCAD itself: a pad of 29452.431 mm³; FEM objects passed over |
| `Colours.step` | colors of a STEP file |

Two of FreeCAD's own measures are off, so the checks use exact volumes there:

- a solid bounded by a rational or periodic B-spline, by as much as 0.3 %. `bsplines.py`
  works the volumes out from the curves, and the kernel matches those to 1e-6.
- an ellipsoid, which FreeCAD keeps as a B-spline face, by 4e-4, and half of one by 1 %.

FreeCAD's PartDesign example, the crankcase of its engine block and every step of its
Basic Part Design Tutorial match in volume to 1e-3 mm³ and in face count, measured with
`Scripts/brpinfo.cpp`.

**FreeCAD export.** `make fcstd-check` has FreeCAD itself open the export of a document
with a feature of each kind, of every FreeCAD fixture and of the examples. FreeCAD must be
installed, so `make test` leaves it out. It requires that:

- every stored shape is valid, makes triangles and can be cut in two with the halves
  adding up
- the features worked out again come to the solids built here, within a ten-thousandth of
  the volume and, for the bounding box, a thousandth of its diagonal (1 % and 2 % where
  the stored solid is facets)
- no object is left in error, and no sketch moves when FreeCAD solves it

**Exports.** `make export-check`, part of `make test`, runs the command line's export on
The Widget: one file, several, and failures. `ExportTests` covers names, folders and
staleness. The `renders` scenario covers renders.

## Limitations

- STEP is written without colors.
- An imported STEP solid is drawn in one color, whatever its faces have.
- The uses of an imported assembly's solid are not instances of one body.
- A dropped picture or an imported mesh does not become editable geometry.
- FreeCAD's Fixed, Binormal and Auxiliary pipes need a sweep with a frame that is fixed,
  keeps an up direction or faces a second curve. A pipe through more sections needs a
  profile blended along the path. springrep's sweeps have neither.
- A helix here keeps its profile as far from the axis all the way, so one that widens is
  not rebuilt from FreeCAD.
- Expressions on anything but a spreadsheet's cells are left as numbers.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/FCStd/FCStdImport.swift` | translating a FreeCAD document, the measures, the report |
| `Sources/Core/FCStd/FCStdObjects.swift`, `FCStdAppearance.swift` beside it | its objects and properties; colors and transparency |
| `Sources/Core/FCStd/FCStdFeatures.swift`, `FCStdExport.swift`, `FCStdDocument.swift` beside it | writing features; faceted shapes; the file |
| `Kernel/src/brep.rs`, `Kernel/src/occ.rs` | reading and writing OpenCascade's shape text |
| `Sources/Core/MeshImport.swift`, `Sources/Core/ThreeMF.swift` | reading meshes; writing 3MF |
| `Sources/Core/ImportedFaceNames.swift` | names of an import's faces |
| `Sources/Core/Exports.swift` | what is exported, where, and fingerprints; joining STEP files |
| `Sources/App/Exports.swift`, `Sources/App/ExportPanel.swift` | running exports, small pictures; the sidebar |
| `Sources/App/ExportAccess.swift` | leave to write in a folder |
| `Sources/App/MeshExport.swift` | STL and USDZ |
| `Sources/Core/Drawing/DrawingDXF.swift`, `Sources/Core/DXFWriter.swift`, `Sources/Core/SketchExport.swift` | DXF of a sheet and a sketch |
| `Sources/App/Renders.swift`, `Sources/App/RenderFrame.swift`, `Sources/App/RenderFrameView.swift` | renders and their frame |
| `Sources/App/RayTracer.swift` | ray tracing in bands |
| `Sources/App/Sharing.swift` | taking dropped files over every part of the window |
