# Drawings

Drawing views project the model onto a sheet. Dimensions can work in both directions. Edits to the model update the drawing, and editing a driving dimension on the sheet changes the model. See [Drawings](../cadmium/drawings.md) for the Cadmium syntax.

## What it does

Each view stores feature references, orientation, scale and position on the sheet. Dimensional regenerates the lines from the current model whenever you display or export the sheet.

New Drawing draws what is selected, or everything when nothing is. It gives the sheet
Front, the views above and beside it, and a picture of the part. A drawing of everything
also draws what is added later. While the views of a new drawing are being chosen, Return
and Escape both keep the views the sheet has.

<!-- figure drawings-metal-base | The Widget | --drawing "Metal Base" | A sheet as New Drawing lays it out: front, top and right views with their dimensions, a hole callout and a dimetric picture in the corner -->
<img src="figures/drawings-metal-base.avif" alt="A sheet as New Drawing lays it out: front, top and right views with their dimensions, a hole callout and a dimetric picture in the corner">
<!-- /figure -->

### Views

| View | Projection |
|---|---|
| Standard | Front and five related views in first-angle or third-angle projection |
| Picture | Isometric, dimetric (half depth along the receding axis) or trimetric |
| Section | A cut through the model with hatched cross sections |
| Detail | An enlarged circular region of another view |
| Flat pattern | An unfolded sheet-metal body |

**A view inherits.** Its scale, hidden lines, decals and shading are its own where it says
so, and otherwise come from its parent. A section or a detail follows the view it was
taken from, a standard view follows Front, and Front follows the sheet. The inspector's
pickers name where each setting comes from. A view whose scale is not the sheet's says so
under it.

A picture added to a sheet is a dimetric without hidden lines. It is there to show the
part, not to measure from.

### Sections

A line drawn across a view says where the model is cut. Its ends catch on corners, middles
and centers. The section is then dragged out to one side of the line, and that side says
which way it looks.

### Details

Choose Detail on the rail (L), or Add Detail… in a view's inspector. Press where the
middle goes and drag out to the reach; a click makes a small one. The parent gets a chain
circle and a leader to the detail's letter.

- The scale is a standard one, at least twice the parent's. It is as large as brings the
  circle to about 50 mm across, up to five times the parent's.
- A detail is cut from its parent's own lines, so it shows what the parent shows: hidden
  lines, a section's hatching, shading.
- Its center is a place in the model, so the circle stays on the part.
- A flat pattern cannot have a detail.

### Breaks

A break leaves a stretch of a long part out and closes the pieces up. What is measured
across it is still the model's own length. Because the stretch belongs to the model and
not to the sheet, views in line with one another shorten alike and stay in line. The
inspector can also make a break that lets the view fit at a larger scale.

### Flat patterns

Add Flat Pattern is offered in the drawing's inspector when a body it draws began as a
sheet. The view is the blank seen square on from the face that is kept, with its cutouts.

- Each bend is a thin phantom line down the middle of the strip it lays flat as. A note on
  it gives the direction, angle and inside radius: `UP 90° R2`. The direction is as seen
  from the face looked at. The notes can be a numbered table instead, or left out.
- The lines where a bend begins and ends can be drawn too.
- Under the view stand `FLAT PATTERN`, the thickness and the K-factor. The title block
  says the material.
- A drawing that dimensions itself gives the blank's width and height, and the place of
  each bend that runs square to the sheet, from the blank's left or bottom.

The document needs no unfolding for this. How the blank is computed is in [Sheet
metal](sheet-metal.md#laying-flat).

### Shading

A view can be shaded: the part in its own color behind the lines. A section is shaded as
it is cut, a detail shows its parent's picture inside its circle, and a break cuts the
picture in two. The color is thinned toward white so that a black line still stands on the
darkest face. A sheet shown dark, as a blueprint, draws it more thinly still.

### Title block

The title block names the material of everything drawn. Where parts differ, it lists each
material, the heaviest first, as many as fit at the smallest readable size, and then
`other`. `other` also ends the list where a part has no material. The drawing can give its
own words instead. A line too long for its cell is set smaller.

### Units

A drawing gives dimensions in the document's unit unless it says another. The model does
not change, and places on the sheet are millimeters of paper in either case.

| | Millimeter drawing | Inch drawing |
|---|---|---|
| Places | zeros after the last figure are dropped | thousandths, zeros kept |
| Zero before the point | kept | dropped, as ASME Y14.5 writes it: `.250`, `1.500` |
| Inch thread's depth | `↧12.7 [.50]` | `↧.500` |
| Units cell | `mm` | `INCH` |

Feet and yards are written as inches are. Angles are in degrees on every drawing.

### Moving about

Two fingers on the trackpad move the sheet. A pinch zooms about the middle of the screen,
and a mouse's wheel about the pointer.

## Laying out a sheet

**Scale.** The sheet takes the largest standard scale at which the views fit with a row of
dimensions about them.

**The picture's corner.** The picture goes in the corner the other views leave, cornerwise
from Front. It is placed by what it covers and not by the box around the part, because a
post on a plate fills little of its box.

**Centering.** The views that are measured from go in the middle of the frame, and the
picture goes where that leaves it. A view over the title block with less than three rows
of room above the block moves left with the rest, or up.

**Dimensions never stand on the part.**

- Lengths stand outside their view in rows, the first 10 mm from the outline and the next
  ones 7 mm apart, the shortest nearest. They take the side with more room, and a row that
  does not fit there goes on the other side.
- A radius, a diameter or a hole's callout stands outside too, on a leader. Its slant is
  the one that makes the leader shortest while the figures stay in the frame, off the
  other views, the title block and other figures, and the leader crosses no other leader.
- The rows of lengths have first claim on their room. A leader through them is the last
  choice.
- Views do not move for any of this when a drawing dimensions itself as it is drawn. Only
  dimensioning on request spreads the views, or takes a smaller scale.

## Dimensioning itself

A drawing dimensions itself until a dimension is moved, changed, removed or added by hand.
From then on the dimensions are the drawing's own.

**The history comes first.** The driving dimensions of the sketches and the lengths of the
sweeps are what the designer typed, so the drawing gives those, each once, on the view
that shows it true. The lines alone cannot say which sizes were meant and which merely
follow. Nothing more is added for a body with a history, except ordinates where asked for.

**A body with no history**, such as an import, is dimensioned from its lines by a
draftsman's rules:

- Each size is given once on the sheet, Front first.
- Nothing is measured to a hidden line.
- A hole is sized where it shows as a circle, and holes alike are counted: `4×`.
- A shaft's steps are sized as diameters from the side, and a ball as `S⌀`.
- Lengths run from the left and the bottom, so one error does not add to the next. A
  drawing can ask for a chain or for ordinates instead.

A driving size with no view that shows it is listed under Not Shown in the inspector.

### Holes

The kernel finds each hole from its faces, whatever made it, including an import. Its
callout is in ASME Y14.5's order: how many alike and the bore, or the thread with its
drill, then what is at the mouth. Depth is to the end of the full diameter and leaves out
the drill's point. Holes alike on one view share one callout. What a callout says is not
dimensioned again. A hole no view looks into is called out on a section through its axis.

### Bolt circles

Holes set around a center by a circular pattern are called out as a bolt circle. The view
draws the circle as a center line and marks each hole along the way out from the middle.

| Pattern | Callout under the hole's own lines |
|---|---|
| All the way around, evenly | `EQUALLY SPACED ON A`, `⌀50 BC` |
| Part of a turn, evenly | `30° APART ON A`, `⌀50 BC` |
| Uneven | the circle alone |

This is read from the history and never guessed. Holes drawn one by one on a circle are
placed as any others are. The pattern counts only where every place in it has a hole.

### Fillets and chamfers

Each is given where a view shows it true. Along a straight edge that is the view that
looks along it. A chamfer around a circle has no such view, so it is given from the side,
between the two circles it leaves. It must be seen: a chamfer around the mouth of a bore
is listed under Not Shown as needing a section. A chamfer says its angle after its
distance, `1.6 × 45°`.

### Reference dimensions

A sketch's reference dimensions come last, in brackets and with no tolerance. One is given
only where the finished part has an edge the view sees, not a hidden one, at each end. One
between construction lines, to an edge a later cut took away, or that repeats a size
already given is left off without comment. Its size is measured from the solved sketch,
because the number a reference keeps is the one it had when it was placed. It cannot be
typed over.

## Changing the model from the sheet

Double-click a dimension's figures to open a field where they stand. The Size row of the
inspector is the same field. What is typed goes to the number in the history that gives
the size, as one step that Undo takes back. The drawing is not edited; it is drawn again
from the model.

**A size opens only where exactly one number gives it.** The sheet and the inspector say
why a size does not open:

| Size | Opens |
|---|---|
| A sketch's dimension, a sweep's length, a hole's sizes, the size that sets a bolt circle | yes; a callout's sizes each on their own |
| One that follows a named value and nothing more, the value a plain number | yes, and the value changes |
| One that follows any other calculation | no; the calculation is shown |
| One read from the part's lines | no |
| One that speaks for two numbers alike, `2× ⌀8` of two circles dimensioned apart | no |
| A reference dimension | no |

A size the model cannot be built with is taken back once the build has said so. On an inch
drawing a number with no unit is in inches.

A tolerance belongs to the model. Set in the inspector, or typed after the size, it is
written beside the number that gives the size.

## How it works

**Two steps.** The slow step works out the lines of each view from the model, at the
model's size, one processor core to a view and off the main thread. A view is done again
only when its solids or its direction change. The quick step places those lines on the
sheet and draws the frame, title block, hatching and dimensions. It runs at every step of
a drag. A break changes only the quick step.

**One list of strokes.** The quick step makes a plain list of strokes and words in
millimeters. The window, the PDF, the SVG and the DXF are all made from it, so they cannot
disagree.

**Hidden lines** come from the triangles the canvas draws. Every sharp edge and every
place a curved face turns away from the viewer is a line. Each is cut where it crosses
another on the sheet, and each piece is then wholly seen or wholly hidden: it is hidden
when a triangle nearer the viewer covers its middle.

**Circles are true.** A circle's radius is read from the facets' corners, which lie on the
true edge.

**Shading and decals** are pictures made on the processor. The triangles are gone over a
pixel at a time and the nearest is kept. The picture is kept until the solids, their
colors or the view's direction change.

**Flat patterns** are made each time from the bent body. Bends are found where the body
crosses from one face to the next, because the flat outline has no edge there. They are
numbered in the order the history makes them.

**Sheets are kept.** After each build the window works out every drawing in the background
at low priority and keeps it, so a drawing opens at once. A sheet stopped part way is not
kept.

## Design decisions

| Decision | Reason |
|---|---|
| Hidden lines from the triangles, not the kernel's exact hidden-line drawing | The kernel draws one solid at a time, so bodies would not hide one another. It finds the outlines of only cylinders, cones, spheres and tori, and compares every curve with every other. The facets are finer than a printed line is wide |
| Dimensions from the history first | Lines cannot tell which sizes matter to whoever makes the part |
| Bolt circles only from patterns | Holes that happen to lie on a circle were not necessarily meant as one |
| No tolerance on the drawing | A tolerance is the model's, and every drawing of the size shows the same one |
| Material in the title block, not the sheet's size | The sheet itself says its size |
| Shading made by the app's own code on the processor | The window, PDF and SVG get the same picture, and no graphics card is needed |

## How it is checked

- `DrawingFlatTests` lays out a bracket 60 long with a 20 wall about a 2 radius and a 15
  wall about a 1 radius, 2 thick, at a K-factor of 0.4. The blank's length must be 60 + 20
  + 15 + (2.8 + 1.8) · π/2 to 1e-3 mm, and each bend line must stand where its arc puts it
  to 1e-6 mm.
- `DrawingDrivingTests`, `DrawingIntentTests`, `DrawingDetailTests`, `DrawingBreakTests`,
  `DrawingShadingTests`, `HoleCalloutTests` and `DrawingDXFTests` cover the parts they
  name.
- The `drawinglayout` scenario makes a drawing of a plate with a boss, a post and holes,
  as New Drawing does. Given a document, it reports each figure that is over a view, off
  the frame or on another figure.
- The `drawingdriving` scenario types over sizes through the window's own path.

## Limitations

- Automatic dimensions are a first draft for a person to prune.
- A size between two faces that separate features made shows no tolerance, because no one
  number gives it.
- The two-finger drag of the sheet on iPad is built and has not been tried on a device.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/Drawing/Drawing.swift` | a drawing, its views, scales and layout |
| `Sources/Core/Drawing/DrawingLayout.swift` | the two steps, line weights |
| `Sources/Core/Drawing/HiddenLine.swift` | seen and hidden lines |
| `Sources/Core/Drawing/DrawingDimensions.swift` | measuring, arranging, dimensioning from lines |
| `Sources/Core/Drawing/DrawingDrivers.swift` | the history's numbers as dimensions |
| `Sources/Core/Drawing/DrawingDriving.swift`, `Sources/App/DrawingDimensionEditing.swift` | typing over a size |
| `Sources/Core/Drawing/DrawingHoles.swift`, `HoleSpec.swift` beside it | hole callouts |
| `Sources/Core/Drawing/DrawingBoltCircles.swift` | bolt circles |
| `Sources/Core/Drawing/DrawingOrdinates.swift` | ordinates for what is left unplaced |
| `Sources/Core/Drawing/DrawingDetail.swift`, `DrawingBreaks.swift`, `DrawingFlat.swift` beside it | details, breaks, flat patterns |
| `Sources/Core/Drawing/DrawingSectionLine.swift`, `Sources/App/DrawingSectioning.swift` | sections by pointing |
| `Sources/Core/Drawing/DrawingShading.swift`, `DrawingDecals.swift` beside it | shading and decals |
| `Sources/Core/Drawing/DrawingExport.swift`, `DrawingDXF.swift` beside it | PDF, SVG and pictures; DXF |
| `Sources/App/DrawingSheetView.swift`, `Sources/App/DrawingPanel.swift` | the sheet in the window, its inspector |
| `Sources/Core/Script/DrawingScript.swift` | reading and writing a drawing |
