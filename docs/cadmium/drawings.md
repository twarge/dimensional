# Drawings

[Cadmium](../Cadmium.md) › Drawings

A drawing is one statement. Dimensional saves each drawing in its own file, `Drawings/<its name>.cadmium`. Put views, sections, details, breaks, dimensions and notes inside its braces. Keeping drawings in the package lets you move, rename and version them with the model.

```cadmium package=drawing
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = body(material = "aluminum") {
  Plate = box(length = 60, width = 40, height = 8 ± 0.1)
  Spots = sketch(on = Plate.end) {
    e0 = circle(center = [var 0, var 0], radius = var 4)
  }
  Holes = hole(Spots, diameter = 8, extent = throughAll)
}
```

```cadmium package=drawing file=Drawings/Sheet.cadmium figure=drawings-sheet drawing=Bracket
@cadmium(version = 1)

Sheet = drawing(of = [Bracket], size = A4, scale = "1:1", author = "A. Engineer", number = "BR-001") {
  front = view(front, at = [70, 150])
  top = view(top, at = [70, 90])
  iso = view(isometric, at = [200, 150], scale = "1:2")
  length = dimension(horizontal, on = top, between = [left, right], labelOffset = [0, -28])
  thick = dimension(vertical, on = front, between = [bottom, top], labelOffset = [-40, 0])
  bore = dimension(diameter, on = top, between = [edge(Bracket.Holes.e1, Bracket.Plate.end)], labelOffset = [14, 14], class = "H7")
  note("Break all sharp edges", at = [20, 30])
}
```
<!-- figure drawings-sheet An A4 drawing sheet of the bracket: front, top and isometric views with dimensions and a title block -->
<img src="figures/drawings-sheet.avif" alt="An A4 drawing sheet of the bracket: front, top and isometric views with dimensions and a title block">
<!-- /figure -->

Dimensional recalculates the scale and view positions each time it draws the sheet unless you've specified them explicitly. Moving a view saves these settings. Views reference features by name, so reopening a drawing always shows the current model.

Sheet coordinates start at the lower left. All positions and lengths on the sheet use millimeters. Model coordinates, including section offsets and detail centers, use the model's unit. Dimensions also use that unit unless you override it with a setting such as `units = in`.

## The sheet

With no arguments, a drawing includes the whole document on an A3 sheet. Dimensional picks the largest standard scale that fits the views and adds dimensions automatically.

| Argument | Meaning | Default |
| --- | --- | --- |
| `of = [Bracket, Fixture]` | the bodies, parts or features it draws | everything, and whatever is added later |
| `size = A2` | `A4`, `A3`, `A2`, `A1`, `A0`, or `A` to `E` | `A3` |
| `portrait = true` | the sheet stood on its end | landscape |
| `scale = "1:2"` | the scale, as a ratio in quotes | the largest standard scale the views fit at |
| `projection = third` | `first` or `third` angle | first on an ISO sheet, third on an ANSI one |
| `orientation = [[0, 1, 0], [1, 0, 0]]` | the model's directions that Front shows to the right and up | X and Z |
| `hiddenLines = false` | hidden lines left out | drawn |
| `decals = true` | decals shown | not shown |
| `shaded = true` | views shaded | lines only |
| `title = "…"` | the title | the names of what it is of |

### The title block

The title block shows the drawing's title, and these when they are written:

`author = "…"`, `number = "…"`, `revision = "…"`, `date = "2026-12-11"`,
`tolerance = "…"`, `material = "…"`.

## Views

Each view is named, and is one of:

| Written | Is |
| --- | --- |
| `view(front)` | a projection: `front`, `top`, `right`, `left`, `bottom`, `rear` |
| `view(isometric)` | a picture: `isometric`, `dimetric` or `trimetric`, with no hidden lines unless it says `hiddenLines = true` |
| `section(front, plane = YZ, offset = 12.5)` | a section of another view, cut along the plane `YZ`, `XZ` or `XY` moved `offset` along its normal; `flipped = true` looks the other way, `tilt = 10deg` tilts the cut |
| `detail(front, center = [40, 0, 18], radius = 6)` | a circle of another view or section, drawn larger |
| `flat(bends = table)` | a sheet-metal body laid flat (see [Flat patterns](#flat-patterns)) |

Each takes `at = [x, y]`, where its middle is on the sheet; `scale = "4:1"`,
its own scale; `hiddenLines`, `decals` and `shaded`, where it differs from the
drawing; and `ordinates = true` for ordinate dimensions in that view.

```cadmium package=views
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Shaft = body(material = "steel") {
  Profile = sketch(on = XZ) {
    e0 = line(start = [var 0, var 0], end = [var 10, var 0])
    e1 = line(start = [var 10, var 0], end = [var 10, var 30])
    e2 = line(start = [var 10, var 30], end = [var 6, var 30])
    e3 = line(start = [var 6, var 30], end = [var 6, var 120])
    e4 = line(start = [var 6, var 120], end = [var 0, var 120])
    e5 = line(start = [var 0, var 120], end = [var 0, var 0])
    coincident([e0.end, e1.start])
    coincident([e1.end, e2.start])
    coincident([e2.end, e3.start])
    coincident([e3.end, e4.start])
    coincident([e4.end, e5.start])
    coincident([e5.end, e0.start])
  }
  Turned = revolve(Profile, axis = Y, angle = 360deg)
}
```

```cadmium package=views file=Drawings/Shaft.cadmium figure=drawings-views drawing=Shaft
@cadmium(version = 1)

Sheet = drawing(of = [Shaft], size = A4, scale = "1:2") {
  front = view(front, at = [70, 130])
  A = section(front, plane = XZ, offset = 0, at = [150, 130])
  B = detail(front, center = [10, 0, 30], radius = 8, at = [240, 130], scale = "2:1")
  break(along = Z, from = 50, to = 100, on = [front, A], style = zigzag)
}
```
<!-- figure drawings-views A drawing of a turned shaft: a front view with a break, a section below it and a detail of the shoulder -->
<img src="figures/drawings-views.avif" alt="A drawing of a turned shaft: a front view with a break, a section below it and a detail of the shoulder">
<!-- /figure -->

## Breaks

`break(along = Z, from = 50, to = 100, on = [front, A])` leaves the stretch
from one place to the other along an axis out of the views it lists, closing
the pieces up. `style` is how its lines are drawn: a gentle `curve` unless it
says `zigzag`, `smallZigzag`, `straight` or `jagged`. The drawing's
`gap = 6` is how far apart the pieces are on the sheet, and a dimension across
a break wears a small S in its line unless the drawing says `marks = false`.

## Dimensions

A drawing is dimensioned automatically, from the model's history, unless it
gives dimensions of its own or says `dimensions = none`. The drawing's
arguments say how:

| Argument | Meaning | Default |
| --- | --- | --- |
| `dimensions = none` | no dimensions | automatic, or those given |
| `lengths = chain` | lengths set out as `chain` or `ordinate` | from one baseline |
| `valueNames = under` | a size's named value written `under` it, or `only` the name | none |
| `dimensionsFrom = shapes` | automatic dimensions from the shapes alone | from the history |
| `units = in` | the unit the dimensions are in: `mm`, `cm`, `m`, `in`, `ft` or `yd` | the document's |
| `decimals = 2` | places after the point, 0 to 6 | as the size needs |
| `ordinates = true` | ordinate dimensions in every view | |
| `ordinatesFrom = corner` | where ordinates count from: `ORIGIN`, `corner` or a point `[x, y, z]` | `ORIGIN` |

A dimension of its own is `dimension(kind, on = view, between = […])`:

| Kind | Measures |
| --- | --- |
| `distance` | straight-line distance between two references, or the length of an edge |
| `horizontal`, `vertical` | across the sheet or up it |
| `radius`, `diameter` | an edge that is a circle or part of one |
| `angle` | between two straight edges |
| `hole` | a hole's callout: its count, sizes, depths and thread |

What it is between:

| Written | Is |
| --- | --- |
| `edge(a, b)` | an edge, as a fillet names one |
| `left`, `right`, `bottom`, `top` | a side of what the view shows |
| `outline(Ball.e0)`, `outline(Ring.e0, 2)` | the outline of a round face, and the second of a ring's two |
| `edge(Body, 12, near = [x, y, z])`, `outline(Body, 3)` | an edge or a round face by its number on a body, where it has no name; `near` finds it again if the body numbers its edges anew |
| `vertex(a, b, c)` | a corner |
| `bend(1)` | a bend's line on a flat view, by its number |
| `[x, y, z]`, `ORIGIN` | a place in the model, and its origin |

and its own arguments:

| Argument | Meaning |
| --- | --- |
| `labelOffset = [x, y]` | where its label is, from where the app would put it |
| `count = 4` | written as one of so many, `4×` |
| `ordinate = true` | an ordinate dimension |
| `reference = true` | in brackets, for reference |
| `class = "H7"` | a fit's tolerance class, written after the size |
| `chamfer = 45deg` | a chamfer's size and angle together |

A dimension's number is read from the view each time the sheet is drawn, so it
says what the model is and never what it was.

What a size may be out by is the model's to say and not the drawing's: a
dimension has no tolerance of its own. One that measures a size the model
gives a tolerance, as `thick` above measures the plate's `height = 8 ± 0.1`,
is shown with it, `8 ±0.1`, and follows it when the model changes (see
[Tolerances](syntax.md#tolerances)). To put a tolerance on a dimension, write
it after the size in the model. A dimension that measures no one size of the
model, between two faces that separate features made, shows none.

## Notes

`note("Break all sharp edges", at = [20, 30])` writes text on the sheet,
`height = 5` high in millimeters (3.5 unless it says).

A note, the title and the rest of the title block may have calculations in
them, between braces: with `bore = 5.2 mm`, `note("Hole {bore}")` is drawn
`Hole 5.2 mm` and `{bore in inch}` is `0.2047 inch`. The values are those the
drawing's bodies see. One that cannot be worked out is drawn in its braces
with a question mark, `{boer?}`. `{{` and `}}` are a brace each.

## Flat patterns

A sheet-metal body (a `sheet` and its `bend`s, see
[Sheet metal](features.md#sheet-metal)) is drawn laid flat by a `flat` view:
the blank as it is cut, a line where each bend goes, and the blank's size and
each bend's place dimensioned. Nothing in the model need be unfolded for it.

```cadmium package=flat
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Tab = body(material = "steel") {
  Outline = sketch(on = XY) {
    rect = rectangle(center = [0, 0], width = 50, height = 30)
  }
  Blank = sheet(Outline, thickness = 1.5)
  Flange = bend(edge = edge(Blank.end, Blank.rect_side1), angle = 90deg, radius = 1, length = 15)
}
```

```cadmium package=flat file=Drawings/Flat.cadmium figure=drawings-flat drawing=Tab
@cadmium(version = 1)

Sheet = drawing(of = [Tab], size = A4, scale = "1:1") {
  front = view(front, at = [60, 175])
  top = view(top, at = [60, 120])
  flat = flat(bends = table, at = [150, 120])
  base = dimension(horizontal, on = flat, between = [left, bend(1)], labelOffset = [0, -22])
}
```
<!-- figure drawings-flat A drawing of a sheet-metal tab, bent and laid flat, with its bend line and a table of its bends -->
<img src="figures/drawings-flat.avif" alt="A drawing of a sheet-metal tab, bent and laid flat, with its bend line and a table of its bends">
<!-- /figure -->

| Argument | Meaning | Default |
| --- | --- | --- |
| *body* (first) | the sheet-metal body, as `of` names it | the drawing's first that is sheet metal |
| `bends = table` | how each bend is said: `notes`, a note on its line (`UP 90° R1`); `table`, a number there and a table beside the view; `lines`, its line alone | `notes` |
| `tangents = true` | the lines where each bend meets the flat either side drawn too | not drawn |
| `kFactor = 0.4` | how far through the thickness the line that neither stretches nor shrinks lies, 0 to 1 | an `unfold`'s of the body, or 0.5 |
| `face = Blank.start` | the face kept flat and looked at | an `unfold`'s, or the sheet's `end` |

A dimension to a bend's line is `bend(1)`, the bends numbered in the order
they are made.

## Exporting a drawing

`Dimensional export-pdf FILE -o OUT.pdf --drawing Bracket` writes one drawing
as PDF, by its title, or every drawing with no `--drawing`.
`Dimensional export-dxf FILE -o OUT.dxf --drawing Bracket` writes one as DXF:
the sheet at 1:1 in millimeters, a layer for each kind of line. The app also
writes SVG, PNG and JPEG, and `exports.cadmium` can say which drawings are
exported, and as what, when (see [Exports](outputs.md#exports)).
