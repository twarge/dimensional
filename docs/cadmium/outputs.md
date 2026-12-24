# Renders, exports and bills of materials

[Cadmium](../Cadmium.md) › Renders, exports and bills of materials

Use `exports.cadmium` to define renders and file exports. Use `bom.cadmium` for bills of materials and their item settings.

## Renders

A `render` statement defines a camera view and image settings. In this example, `export(Hero)` exports the render named `Hero`.

```cadmium package=render file=exports.cadmium
@cadmium(version = 1)

Hero = render(azimuth = 30deg, elevation = 25deg, style = visualized, rayTraced = true, size = [2048, 1536])
export(Hero)
```

```cadmium package=render
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Cube = body(material = "brass") {
  Block = box(length = 20, width = 20, height = 20)
}
```

| Argument | Meaning | Default |
| --- | --- | --- |
| `azimuth`, `elevation` | where the camera stands round the model and how high | always written |
| `roll` | turned about its line of sight | `0deg` |
| `zoom` | a multiple of the distance the model fills the view at | `1` |
| `target = [x, y, z]` | what the camera turns about, in the document's unit | the middle of the model |
| `fitRadius` | the radius, in the document's unit, the view was fitted to | the model's own |
| `orthographic = true` | without perspective | in perspective |
| `style` | `shaded`, `visualized`, `wireframe` or `xray` | `shaded` |
| `rayTraced = true` | ray traced, with true reflections and glass | `false` |
| `dark = true` | on a dark background | light |
| `size = [2048, 1536]` | the picture's size in pixels | `[1920, 1080]` |
| `fieldOfView = 30deg` | the camera's field of view, up and down | `45deg` |
| `locked = true` | its view is kept when the canvas is turned while it is open | |
| `freeform = true` | its frame may be dragged to any shape | |

The camera's numbers are written so that they read back exactly.

`Dimensional render FILE -o OUT.png` makes a picture of the model without a
window and without a render statement: see
[The command line](working.md#the-command-line).

## Exports

`export(…)` says what is written out beside the document whenever its exports
are brought up to date:

| Written | Exports |
| --- | --- |
| `export(step)` | the solids, as one STEP file |
| `export(fcstd)` | the model, as a FreeCAD document |
| `export(threemf)` | the solids, as 3MF: in millimeters, each body named and colored |
| `export(Sheet)` | a drawing, as PDF; `format = svg`, `dxf`, `png` or `jpeg` for another kind |
| `export(Parts)` | a bill of materials, as CSV |
| `export(Hero)` | a render, as JPEG |

A drawing called `step`, `fcstd` or `threemf` is written
`export(drawing = step)`. A drawing's DXF is its sheet at 1:1 in millimeters,
a layer for each kind of line.

`updateExports(onClose = true, onChange = true)` brings out-of-date exports
up to date when the window is closed, and a moment after each change.
`Dimensional export FILE` writes them from the command line: one file beside
the document, named after it, or several in a folder `NAME Exports/`.

## Bills of materials

```cadmium package=bom file=bom.cadmium
@cadmium(version = 1)

Parts = bom(of = Fixture, build = 10, layout = structured, margin = 5)
item(Fixture.Plate, partNumber = "FX-001", description = "Base plate", vendor = "Machine shop", cost = 42)
```

```cadmium package=bom
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Fixture = part() {
  Plate = body(material = "aluminum") {
    Slab = box(length = 80, width = 50, height = 10)
  }
}
```

A bill of materials lists the items of the whole document, or `of` one part:

| Argument | Meaning | Default |
| --- | --- | --- |
| `of = Fixture` | the part it covers | the whole document |
| `categories = [made, purchased]` | the kinds of item it lists: `made`, `purchased`, `hardware` | all three |
| `filter = "…"` | only items whose name, part number or description has this in it | |
| `build = 10` | how many of what it covers are built | `1` |
| `layout = structured` | each item under the part it is in | `flattened`, one row an item |
| `margin = 5` | extra, as a percentage of the quantity, for the categories `marginOn` | `0` |
| `marginMinimum = 2` | at least this many extra | `0` |
| `marginOn = [hardware]` | the categories a margin is for | `[hardware]` |
| `cost = false` | costs not shown | shown |
| `mergeCopies = false` | items whose names differ only in a FreeCAD counter not taken as one | taken as one |
| `includeHidden = false` | hidden bodies not counted | counted |

`item(…)` says what the document knows of one item, for every bill of
materials: an item is a body by its name, through what holds it as from
anywhere else, or a fastener by its key in quotes,
`item("fastener:ISO4762 M6×20", pack = 100)`. It takes `variant` (what an
instance with values of its own makes of the body), `category`,
`excluded = true`, `partNumber`, `description`, `vendor`, `cost`, `currency`
(an ISO 4217 code, `"USD"` unless it says) and `pack`, how many it is sold in.

`Dimensional bom FILE --bom Parts -o parts.csv` writes one as CSV.

> `cost = false` on a bill of materials hides the costs that an item's `cost`
> gives, so `cost` is a switch on one statement and a price on the other.
> This is likely to change.
