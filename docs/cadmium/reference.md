# Cadmium reference

These tables describe the statements Dimensional writes when it saves a document. Each entry lists the accepted arguments, types, defaults and units. For worked examples and document structure, see the [Cadmium guide](../Cadmium.md).

## How to read the tables

- **Positional arguments** appear without labels in the order shown. Write all other arguments as `label = value`.
- **Default** gives the value used when you omit an argument. You must supply every argument marked **required**. Dimensional omits default values when saving unless the Meaning column says otherwise.
- The reader rejects unknown arguments, duplicate arguments and out-of-range numbers. It never clamps a value to the nearest limit.
- **Lengths** use the document unit from `@settings(defaultLengthUnit = …)` when written without a unit. Dimensional also saves them in that unit. You can specify a different unit explicitly, as in `4cm` or `0.25in`. Positions and lengths on a drawing's sheet are always in millimeters; the tables mark them.
- **Other quantities** use the unit in the Unit column. Compatible units convert automatically, as in `1kN`, `40psi`, `300K`, `200GPa` and `7.85g/cm^3`. The reader rejects incompatible units and units on dimensionless numbers.
- **Unit syntax** follows Calcium. Append units directly to the number. Use `^` for powers, `*` for products, `/` for ratios and parentheses for grouping, as in `cm^3` and `W/(m^2*K)`. Use `inch^3` for cubic inches because Calcium doesn't accept powers of `in`. See [Units](document.md#units).
- **Angles** use degrees, for example `30deg`.
- **Directions** (`axis`, `normal`, `pull`, `direction`) are three unitless numbers. Only the direction matters, not the length, and changing the document's unit doesn't scale them.
- **Points** use `[x, y, z]` in the model and `[x, y]` in the sketch plane.
- **Numbers** can include a tolerance or formula, as in `length = 10 ± 0.1`, `length = 10 ±[+0.1, -0.05]` and `radius = var 30 <= holes / 2`. The `var` keyword marks a value the app calculates.
- **Names** can have spaces and hyphens, as in `Drawing 2` and `Slow-Axis Lens`. A name with other punctuation, or that starts with a digit, needs backquotes, as in `` `1/4-20 hole` `` (see [Names](syntax.md#names)). From outside a part or body, qualify the feature or face name with its parent, as in `Lid.Pad` or `Lid.Pad.e3`.
- **Words and strings** have distinct syntax. Write predefined choices without quotes using the spelling shown in the table, as in `kind = roller` or `size = A3`. Quote free text and external names such as materials, standards, sizes, thread classes, scales, colors and files. Examples include `material = "aluminum"` and `scale = "1:2"`. Each table says which form an argument takes; the other form is refused.
- **Reserved names** include the planes, axes and origin `XY`, `XZ`, `YZ`, `X`, `Y`, `Z` and `ORIGIN`. Features, drawings, bills of materials and renders can't use these names.

## The file's own lines

### @settings

`@settings(defaultLengthUnit = mm)`

Written after `@cadmium` in `model.cadmium`, and in a document exported as one file. In any other file it is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `defaultLengthUnit` | bare word: `mm`, `cm`, `m`, `in`, `ft`, `yd` | `mm` | — | The unit of every bare length in every file of the document, and the unit the app writes them in (see [Units](document.md#units)). Always written. |

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = in)

Shim = box(length = 2, width = 1, height = 1mm)
```

### @cadmium

`@cadmium(version = 1)`

Written first in every file of Cadmium, before `@settings` where there is one; anywhere else it is refused. The app checks it before it reads the rest of the file. The attributes come before any statement; an attribute other than these two, or an argument of one other than those here, is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `version` | whole number, 1 or more; the app writes `1` | read as this version | — | The version of the notation the file is written in. A document with any file in a newer version than the app's is refused whole, for reading and for writing. |

```cadmium
@cadmium(version = 1)

Ball = sphere(radius = 8)
```

## Arguments every feature takes

### Common arguments

`Name = feature(…, union = false, hidden = true, shown = true, suppressed = true)`

Written after a feature's own arguments, in this order, with the body look arguments (below) last.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `union` | `false` | joined to the body | — | Written only as `union = false`, on a statement in a body's braces that makes a solid and leaves it a solid of its own beside the body. |
| `hidden` | `true` | `false` | — | The feature is hidden. |
| `shown` | `true` | `false` | — | Sketches only: the sketch stays drawn after something is built from it. |
| `suppressed` | `true` | `false` | — | The feature is left out when the history is built. |

```cadmium body
Slab = box(length = 40, width = 30, height = 6)
Post = cylinder(radius = 5, height = 24, position = [0, 0, 12], union = false)
Joined = union(Post)
Rounds = fillet(radius = 3, faces = [Slab.end], suppressed = true)
```

### Body look arguments

`color = "#c0c4cc", opacity = 0.5, material = "aluminum", emissivity = 0.85, film = 8`

What a body is drawn as, gives off heat by, and is made of. Written on the `body(…)` statement where the body has braces, and on its first feature where it has none; the reader refuses them on any other feature.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `color` | `"#rrggbb"`, or `[r, g, b]` with each from 0 to 1 | none | — | Its color. Written as `[r, g, b]` only where the color is not a whole number of 255ths. |
| `opacity` | plain number from 0 to 1 | none | — | How much of what is behind it its surface hides. Not read here for a decal, whose `opacity` is its picture's. |
| `material` | string | none | — | What it is made of: one of the app's materials (`"aluminum"`, `"stainless steel"`, `"PEEK"`, …) or one the document defines with `material(…)`. A name that is neither is refused. |
| `emissivity` | plain number from 0 to 1 | none | — | How well its surface radiates heat. |
| `film` | plain number, 0 or more | none | W/(m²·K) | What its surfaces lose to the air beside them, where a thermal study convects from the parts. Not read here on `thermal` and `heat`, whose `film` is their own. |

```cadmium
Clear = body(color = "#3d7bd9", opacity = 0.35) {
  Case = box(length = 24, width = 24, height = 24)
}
Core = body(material = "brass") {
  Ball = sphere(radius = 8)
}
```

## Bodies and parts

### body

`Name = body(position = [x, y, z], axis = [x, y, z], angle = 90deg, from = Solid, color = "…", …) { … }`

A body is written whole, with everything done to it in its braces in the order it is built: first `values { … }` where it has its own, then its statements. A statement in its braces works on the body as it stands and does not name it. A solid made there and left apart is either `union = false` or a body declared in these braces. A body with no solid yet is `Name = body() { … }` holding its sketches.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where the body stands in its part. Not written on a body declared in another body's braces, which stands where that one does. |
| `axis` | `[x, y, z]` | unturned | — | The axis it is turned about. Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |
| `from` | name of a solid | none | — | The solid of another body this body starts from. |
| `color`, `opacity`, `material`, `emissivity`, `film` | see [Body look arguments](#body-look-arguments) | none | — | The body's look and material. |

```cadmium
Lever = body(position = [0, 0, 5], axis = [0, 0, 1], angle = 20deg, material = "steel") {
  values {
    thickness = 6 mm
  }

  Arm = box(length = 50, width = 12, height = var 6 <= thickness)
  Ends = fillet(radius = 5.9, edges = [
    edge(Arm.u_min, Arm.v_min),
    edge(Arm.u_min, Arm.v_max),
    edge(Arm.u_max, Arm.v_min),
    edge(Arm.u_max, Arm.v_max),
  ])
}
```

### part

`Name = part(position = [x, y, z], axis = [x, y, z], angle = 90deg, values = "Values/Name.calcium") { … }`

A part holds bodies, datums, instances, mates and other parts, written in its braces. A part with nothing in it has no braces. Its values, where they are not a file, are a `values { … }` block first in its braces. A part in no other part is written in a file of its own in `Parts/`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where the part stands in the part it is in, or in the document. |
| `axis` | `[x, y, z]` | unturned | — | Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |
| `values` | string: a path in the package | none | — | A file of Calcium values that are the part's own. Written only where they are kept in a file. |

```cadmium
Caster = part(position = [0, 0, 10]) {
  Fork = body(material = "steel") {
    Block = box(length = 14, width = 16, height = 20, position = [0, 0, 8])
    Gap = box(length = 14, width = 9, height = 16, position = [0, 0, 4], union = false)
    Slot = cut(Gap)
  }
  Wheel = body(material = "nylon", axis = [1, 0, 0], angle = 90deg) {
    Tire = cylinder(radius = 10, height = 8)
  }
}
```

### instance

`Name = instance(Thing, position = [x, y, z], axis = [x, y, z], angle = 90deg, relative = true, overrides = { width = "30" })`

What a body or a part is shown again somewhere else: the same solids, not copies.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *Thing* (positional) | name of a feature of a body, of a part, or of another instance | required | — | What it shows. A feature of a body stands for the body as it ends up. |
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where it puts what it shows, in the part the instance is in. |
| `axis` | `[x, y, z]` | unturned | — | Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |
| `relative` | `true` | `false` | — | Its placement is a move from where the part or instance it shows stands, and follows that when it moves. |
| `overrides` | `{ name = "expression", … }` | none | — | Values of what it shows that this instance changes, each as the expression it is given as. |

```cadmium
Foot = body(material = "nylon") {
  Pad = cone(bottomRadius = 8, topRadius = 5, height = 6)
}
Second = instance(Foot.Pad, position = [30, 0, 0])
Third = instance(Foot.Pad, position = [0, 30, 0], relative = true)
```

### parts

`parts([Lid, Rig])`

Written in `model.cadmium` only where the parts in files of their own are not in the order their files are read in.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *parts* (positional) | list of part names | required | — | The parts in no other part, in the order they come in the history. |

```cadmium package=reference-parts
parts([Base, Lid])
```

```cadmium package=reference-parts file=Parts/Lid.cadmium
@cadmium(version = 1)

Lid = part(position = [0, 0, 14]) {
  Cover = body(color = "#3d7bd9") {
    Sheet = box(length = 40, width = 30, height = 2)
  }
}
```

```cadmium package=reference-parts file=Parts/Base.cadmium
@cadmium(version = 1)

Base = part() {
  Tub = body() {
    Block = box(length = 40, width = 30, height = 20)
    Hollow = shell(thickness = 2, faces = [Block.end])
  }
}
```

### values

`values { … }`

A block of Calcium, one value a line, set in two spaces. It is the document's values at the top of `model.cadmium` (where they were read from there, or in a document exported as one file; otherwise they are the file `values.calcium`), a part's values first in the part's braces, and a body's values first in the body's braces. It takes no arguments.

```cadmium
values {
  width = 40 mm
  wall = width / 10
}

Tray = body() {
  Block = box(length = var 40 <= width, width = 30, height = 12)
  Hollow = shell(thickness = var 4 <= wall, faces = [Block.end])
}
```

### note, caveat

`Name = note("From 6 mm stock.")`, `Name = caveat("Post: it was a cone in the file it came from.")`

Text kept in the history, anywhere in the document, a part or a body, and copied, moved and deleted along with the rest of what it is in. It builds nothing. A `caveat` warns, and is shown so: a FreeCAD import writes one after each feature it could not carry over exactly, starting with the feature's name. A drawing's `note` is [its own](#note-on-a-drawing).

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *first, positional* | string | **required** | — | What it says, over as many lines as it likes (`\n`). |

```cadmium
Read me = note("Print flat side down.")
Plate = body() {
  Slab = box(length = 40, width = 30, height = 6)
  Stock = note("From 6 mm stock.")
}
```

## Sketch planes

What a sketch's `on = …` is written as. Each is worked out again when the history is built, so a sketch on a face follows the face.

### XY, XZ, YZ

`on = XY`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `XY` | word | — | — | The origin plane through X and Y. What a sketch is on when `on` is left out. |
| `XZ` | word | — | — | The origin plane through X and Z. |
| `YZ` | word | — | — | The origin plane through Y and Z. |

A face's name (`on = Pad.end`, or `on = face(…)`) puts the sketch on that flat face, and a datum plane's name (`on = Plane1`) on that plane.

```cadmium
Floor = body(color = "#4a7fd0") {
  Outline = sketch(on = XY) {
    e0 = circle(center = [var 0, var 0], radius = var 20)
  }
  Disc = extrude(Outline, length = 1)
}
Wall = body(color = "#d9743d") {
  Outline = sketch(on = XZ) {
    e0 = circle(center = [var 0, var 0], radius = var 20)
  }
  Disc = extrude(Outline, length = 1)
}
Side = body(color = "#4fae62") {
  Outline = sketch(on = YZ) {
    e0 = circle(center = [var 0, var 0], radius = var 20)
  }
  Disc = extrude(Outline, length = 1)
}
```

### offsetPlane

`offsetPlane(XY, offset = 12.5)`, `offsetPlane(Pad.end, offset = 2)`, `offsetPlane(Plane1, offset = 2)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *plane* (positional) | `XY`, `XZ`, `YZ`, a face, or a datum plane | required | — | The plane it is offset from. |
| `offset` | length | required | length | How far along that plane's normal. |

```cadmium
Low = body() {
  Outline = sketch(on = XY) {
    rect = rectangle(center = [0, 0], width = 40, height = 30)
  }
  Slab = extrude(Outline, length = 4)
}
High = body(color = "#4a7fd0") {
  Outline = sketch(on = offsetPlane(Low.Slab.end, offset = 15)) {
    e0 = circle(center = [var 0, var 0], radius = var 12)
  }
  Disc = extrude(Outline, length = 4)
}
```

### facePlane

`facePlane(Pad.end, position = [x, y, z], axis = [x, y, z], angle = 30deg)`

A plane somewhere of its own in the frame of a face or a datum plane: written where the sketch is moved or turned within the face, not only offset from it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *face* (positional) | a face, or a datum plane | required | — | What the frame is the face's or the plane's. |
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where the sketch's origin is in that frame. |
| `axis` | `[x, y, z]` | unturned | — | Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |

```cadmium body
Block = box(length = 40, width = 30, height = 10)
Label = sketch(on = facePlane(Block.end, position = [8, 0, 0], axis = [0, 0, 1], angle = 30deg)) {
  rect = rectangle(center = [0, 0], width = 16, height = 6)
}
Recess = extrudeCut(Label, length = 3)
```

### { origin, xAxis, yAxis }

`{ origin = [x, y, z], xAxis = [x, y, z], yAxis = [x, y, z] }`

A plane that is none of the above, by where it is and its two axes. Where its axis or its angle follows a formula, which needs those numbers to be written on, it is written `{ origin = [x, y, z], axis = [x, y, z], angle = 30deg }` instead: the turn that takes XY to it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `origin` | `[x, y, z]` | required | length | Where the sketch's origin is. |
| `xAxis` | `[x, y, z]` | required | — | The sketch's X direction. |
| `yAxis` | `[x, y, z]` | required | — | Toward the sketch's Y direction. |
| `axis` | `[x, y, z]` | unturned | — | In the second form: the axis XY is turned about. |
| `angle` | angle | `0deg` | deg | In the second form: how far XY is turned. |

```cadmium body
Outline = sketch(on = { origin = [0, 0, 10], xAxis = [1, 0, 0], yAxis = [0, 1, 1] }) {
  rect = rectangle(center = [0, 0], width = 30, height = 20)
}
Ramp = extrude(Outline, length = 4)
```

### sketch

`Name = sketch(on = XY, flipped = true) { … }`

In its braces: its pieces, then its mirrors and patterns, then its constraints, one a line.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `on` | one of the planes above | `XY` | — | The plane it is drawn on. Always written. |
| `flipped` | `true` | `false` | — | On the other side of what it lies on: its normal turned round. An origin plane turned over is written as that plane and `flipped = true`. |

```cadmium body
Outline = sketch(on = XY, flipped = true) {
  e0 = line(start = [var 0, var 0], end = [var 30, var 0])
  e1 = line(start = [var 30, var 0], end = [var 0, var 20])
  e2 = line(start = [var 0, var 20], end = [var 0, var 0])
  coincident([e0.end, e1.start])
  coincident([e1.end, e2.start])
  coincident([e2.end, e0.start])
  horizontal(e0)
  vertical(e2)
  distance(e0, 30)
  distance(e2, 20)
}
Gusset = extrude(Outline, length = 5)
```

## Sketch pieces

Each piece is written `name = kind(…)`, and every piece has a name: letters, digits and `_`, starting with a letter. The faces swept from a piece are named after it, `rim = circle(…)` sweeps `Pad.rim`, and a save keeps the name as it is written. What the app draws it calls `e` and a number, `e5`. `start`, `end`, `bound`, `ORIGIN`, `X`, `Y` and `all` are refused as names. A point in a sketch is written `[var x, var y]`, the `var` saying the solver places it, in the document's unit.

### Arguments every sketch piece takes

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `construction` | `true` | `false` | — | Construction geometry: it holds the others in place and is no part of a profile. Refused on a copy, which is construction where what it copies is. |
| `projects` | `edge(…)` or `vertex(…)` | none | — | What in the model it is the projection of. Such a piece is always construction geometry, and is written with `construction = true`. |
| `copy` | `[pattern, piece, step]` or `[pattern, piece, step, row]` | none | — | It is a copy a mirror or pattern made: the pattern's name (`p1`, `m0`), the piece it copies, and which repeat (with the row for a grid's). |

```cadmium sketch
e0 = line(start = [var -20, var 0], end = [var 20, var 0], construction = true)
e1 = circle(center = [var -12, var 0], radius = var 5)
e2 = circle(center = [var 12, var 0], radius = var 5)
coincident([e1.center, e0])
coincident([e2.center, e0])
```

### line

`e0 = line(start = [var 0, var 0], end = [var 40, var 0])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `start` | `[x, y]` | required | length | Where it starts. |
| `end` | `[x, y]` | required | length | Where it ends. |

```cadmium sketch
e0 = line(start = [var 0, var 0], end = [var 40, var 10])
distance(e0, 40)
```

### arc

`e1 = arc(center = [var 0, var 0], start = [var 10, var 0], end = [var 0, var 10])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `center` | `[x, y]` | required | length | Its center. |
| `start` | `[x, y]` | required | length | Where it starts; it runs counterclockwise from here. |
| `end` | `[x, y]` | required | length | Where it ends. |

```cadmium sketch
e0 = arc(center = [var 0, var 0], start = [var 20, var 0], end = [var 0, var 20])
radius(e0, 20)
```

### circle

`e2 = circle(center = [var 0, var 0], radius = var 5)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `center` | `[x, y]` | required | length | Its center. |
| `radius` | length, written `var` | required | length | Its radius. |

```cadmium sketch
e0 = circle(center = [var 0, var 0], radius = var 12)
diameter(e0, 24)
```

### point

`e3 = point(at = [var 10, var 5])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `at` | `[x, y]` | required | length | Where it is. |

```cadmium body
Plate = box(length = 40, width = 20, height = 5)
Spots = sketch(on = Plate.end) {
  e0 = point(at = [var -10, var 0])
  e1 = point(at = [var 10, var 0])
}
Holes = hole(Spots, diameter = 6, extent = throughAll)
```

### ellipse

`e4 = ellipse(center = [var 0, var 0], majorRadius = 10, minorRadius = 5, rotation = 30deg)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `center` | `[x, y]` | required | length | Its center. |
| `majorRadius` | length | required | length | Half its long axis. |
| `minorRadius` | length | required | length | Half its short axis. |
| `rotation` | angle | `0deg` | deg | How far its long axis is turned from the sketch's X. |

```cadmium body
Outline = sketch(on = XY) {
  e0 = ellipse(center = [var 0, var 0], majorRadius = 20, minorRadius = 10, rotation = 30deg)
}
Disc = extrude(Outline, length = 4)
```

### spline

`e5 = spline(through = [[var 0, var 0], [var 10, var 5], [var 20, var 0]], closed = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `through` | list of `[x, y]` | required | length | The points it goes through: two or more, or three or more closed. |
| `closed` | `true` | `false` | — | It closes on itself. |

```cadmium body
Outline = sketch(on = XY) {
  e0 = spline(through = [[var 20, var 0], [var 6, var 9], [var -14, var 14], [var -14, var -14], [var 6, var -9]], closed = true)
}
Cam = extrude(Outline, length = 6)
```

### bspline

`e6 = bspline(poles = [[var 0, var 0], …], degree = 2, weights = […], knots = […], multiplicities = […], periodic = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `poles` | list of `[x, y]` | required | length | Its control points. |
| `degree` | whole number | `3` | — | Its degree. |
| `weights` | list of plain numbers | all `1` | — | Each pole's weight. Written only where one is not 1. |
| `knots` | list of plain numbers | evenly spaced | — | Its knots, where they are not evenly spaced. Written with `multiplicities`. |
| `multiplicities` | list of whole numbers | — | — | How many times each knot is repeated. Required with `knots`. |
| `periodic` | `true` | `false` | — | It closes on itself smoothly. |

```cadmium sketch
e0 = bspline(poles = [[var 0, var 0], [var 10, var 20], [var 30, var 20], [var 40, var 0]], degree = 3)
```

### other

`e7 = other()`

A piece carried through from an import that Dimensional has no word for and does not draw, kept so that the pieces after it keep their numbers. It takes only the arguments every piece takes.

<!-- no example: only an import has one -->

### polygon

`hex = polygon(sides = 6, center = [0, 0], radius = 10, angle = 15deg)`

A regular polygon, one statement: its sides, joined and equal, and a construction circle through its corners, held by the constraints the Polygon tool gives it. The first corner is along the sketch's X from the center, or `angle` round from there, and the rest go counterclockwise. Its pieces are `hex_side0`, `hex_side1`, … and the circle `hex`; they are also read as `hex.side0`, and `hex.corner2` is where side 2 starts. A pattern takes `hex` for all its sides. The app writes it back as this one statement while it is whole. Once an edit breaks it (a piece deleted, trimmed, filleted or chamfered, one side made construction, a constraint that holds it taken off), it is written as its pieces, each under the name it had. A polygon called `e` and a number is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `sides` | whole number, 3 to 360 | required | — | How many sides. Always written. |
| `center` | `[x, y]` | required | length | Its center. Always written. |
| `radius` | length, more than 0 | required | length | How far its corners are from the center. Always written. |
| `angle` | angle | `0deg` | deg | How far its first corner is turned from the sketch's X. |
| `construction` | `true` | `false` | — | Its sides are construction geometry. |

```cadmium body
Outline = sketch(on = XY) {
  hex = polygon(sides = 6, center = [0, 0], radius = 12, angle = 30deg)
}
Nut = extrude(Outline, length = 8)
Bevel = chamfer(length = 1, edges = [edge(Nut.end, Nut.hex_side2)])
```

### rectangle

`rect = rectangle(center = [0, 0], width = 40, height = 20, radius = 3)`

A rectangle, one statement, as the Rectangle tools draw it: its sides from the bottom counterclockwise, the bottom and top horizontal; where it is rounded, an arc at each corner, tangent to the sides and all of one radius; and a construction point in its middle. Its pieces are `rect_side0` (the bottom) to `rect_side3`, `rect_corner0` (bottom left) to `rect_corner3` where it is rounded, and `rect_center`. They are also read as `rect.side0`, `rect.corner0` and `rect.center`; on a sharp one `rect.corner2` is where side 2 starts. It is written back as itself while it is whole, and as its pieces once broken, as a polygon is. A rectangle called `e` and a number is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `center` | `[x, y]` | required | length | Its middle. Always written. |
| `width` | length, more than 0 | required | length | Along the sketch's X. Always written. |
| `height` | length, more than 0 | required | length | Along the sketch's Y. Always written. |
| `radius` | length, 0 or more and less than half its narrower side | `0`: sharp | length | The radius its corners are rounded to. |
| `construction` | `true` | `false` | — | Its sides and corners are construction geometry. |

```cadmium body
Outline = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 40, height = 24, radius = 5)
}
Plate = extrude(Outline, length = 4)
```

## Sketch patterns

A sketch's mirrors and patterns are written after its pieces, `m0 = mirror(…)` and `p0 = linearPattern(…)` or `circularPattern(…)`, in a sketch's braces. A pattern is called what it is written as; the app calls one it makes `m` or `p` and a number. The copies they make are written among the pieces, each with `copy = […]`. Outside a sketch's braces `linearPattern`, `circularPattern` and `mirror` are the patterns and the mirror of a body: see [Patterns and mirrors](#patterns-and-mirrors).

### Arguments every sketch pattern takes

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | `all`, or a list of pieces `[e0, e1]` | required | — | What it repeats. `all` is every piece of the profile that is not construction geometry. A polygon or a rectangle by its name stands for its sides, and a rounded rectangle's corners. |
| `skip` | list of steps `[2, 3]`, or of `[step, row]` pairs | none | — | The copies it leaves out. A linear pattern's are always written as pairs. |

```cadmium sketch
e0 = circle(center = [var 0, var 0], radius = var 3)
p0 = linearPattern(all, instances = 5, spacing = 10, skip = [[2, 0]])
```

### mirror (in a sketch)

`m0 = mirror([e0, e1], axis = Y)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `axis` | `X`, `Y`, or a line of the sketch by its name | `Y` | — | The line it mirrors across. Always written. |

```cadmium sketch
e0 = line(start = [var 4, var 0], end = [var 20, var 0])
e1 = line(start = [var 20, var 0], end = [var 4, var 15])
coincident([e0.end, e1.start])
m0 = mirror([e0, e1], axis = Y)
```

### linearPattern (in a sketch)

`p0 = linearPattern([e0], instances = 3, spacing = 10, angle = 30deg)`, `p1 = linearPattern([e0], instances = [3, 2], spacing = [10, 15])`, `p2 = linearPattern([e0], within = [e7], spacing = 5, margin = 1)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `instances` | whole number, 1 or more, or `[instances, rows]` | `2` (one row) | — | How many along the first direction, the original among them; and how many rows along the second. Always written, except with `within`, which refuses it. |
| `spacing` | length, or `[spacing, rowSpacing]` | `10` (rows `10`) | length | From one copy to the next, and from one row to the next. Negative runs the other way. Within an outline, one number is both directions'. Always written. |
| `angle` | angle, or `[angle, rowAngle]` | `0deg` (rows `90deg`) | deg | The direction of the rows, and of the second direction, from the sketch's X. |
| `within` | list of pieces | none | — | An outline to fill: as many copies as fit inside it, either way from the original. It then takes no `instances`. |
| `margin` | length | `0` | length | With `within`: how far clear of the outline every copy stays. |

```cadmium body
Plate = box(length = 60, width = 40, height = 4)
Grid = sketch(on = Plate.end) {
  e0 = circle(center = [var -20, var -10], radius = var 3)
  p0 = linearPattern([e0], instances = [5, 3], spacing = [10, 10])
}
Holes = extrudeCut(Grid)
```

### circularPattern (in a sketch)

`p3 = circularPattern([e0], instances = 6, center = e5.center, angle = 180deg)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `instances` | whole number, 1 or more | `4` | — | How many, the original among them. Always written. |
| `center` | `ORIGIN`, or a point of the sketch: `e5.center`, `e2.start`, a point `e3` | `ORIGIN` | — | The point the copies turn about. |
| `angle` | angle | `360deg` | deg | The whole arc the copies are shared out over, counterclockwise, clockwise where negative. Over a whole turn the last copy is one step short of the original; over less it is at the end of the arc. Written only where it is not a whole turn. |

```cadmium body
Disc = cylinder(radius = 25, height = 4)
Ring = sketch(on = Disc.end) {
  e0 = circle(center = [var 18, var 0], radius = var 2.5)
  p0 = circularPattern([e0], instances = 8, center = ORIGIN)
}
Holes = extrudeCut(Ring)
```

## Sketch constraints and dimensions

Written after the patterns, one a line. What a constraint holds is written first: one element, or two in a list.

### What a constraint names

| Written | Meaning |
|---|---|
| `e3`, `rim` | The piece itself, by its name; a point piece's place. |
| `e3.start`, `e3.end` | An end of a line, an arc, or an open spline or B-spline. |
| `e3.center` | The center of a circle or an arc. |
| `e3.pole1`, `e3.leg0` | A B-spline's pole, or the straight leg of its control polygon from that pole to the next, counted from 0. |
| `hex.side2`, `hex.side2.end`, `hex.corner2`, `rect.center` | A piece of a polygon or a rectangle through the figure's name, or an end of one; `hex.corner2` is where side 2 starts (a rounded rectangle's `rect.corner2` is its corner's arc). The same pieces are named `hex_side2`, `rect_center`. |
| `ORIGIN`, `X`, `Y` | The sketch's origin and its two axes. |
| `element(i, p)` | What the writer has no name for: the piece by its place `i` among the sketch's pieces (not its name), and `p` the part of it, 0 the curve, 1 its start, 2 its end, 3 its center, 4 a pole, 5 a leg. Written for a piece that is not in the sketch, such as an imported sketch's external geometry, and for a point piece taken as a curve, `element(i, 0)`. |

```cadmium sketch
hex = polygon(sides = 6, center = [0, 0], radius = 10)
rim = circle(center = [var 1, var 1], radius = var 16)
coincident([hex.center, ORIGIN])
coincident([rim.center, ORIGIN])
horizontal(hex.side1)
```

### Arguments every constraint takes

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | an element, or `[a, b]` | required | — | What it holds. |
| `at` | an element | none | — | A third element it holds, where it has one (other than `symmetric`'s). |
| `name` | string | none | — | Its name. |
| `reference` | `true` | `false` | — | It measures and does not drive: a reference dimension. |
| `labelOffset` | `[x, y]` | where the app puts it | length | Where its figures are drawn, from where they would be. |

```cadmium sketch
e0 = line(start = [var 0, var 0], end = [var 30, var 0])
e1 = line(start = [var 30, var 0], end = [var 30, var 20])
coincident([e0.start, ORIGIN])
coincident([e0.end, e1.start])
horizontal(e0)
vertical(e1)
distance(e0, 30, name = "Run")
distance(e1, 20)
distance([e0.start, e1.end], 36.055513, reference = true)
```

### coincident, horizontal, vertical, parallel, perpendicular, tangent, equalLength, equalRadius, fixed

`coincident([e0.end, e1.start])`, `horizontal(e0)`, `equalLength([e0, e2])`, `equalRadius([e4, e5])`, `fixed(e3)`

| Statement | Holds | Meaning |
|---|---|---|
| `coincident` | two elements | Two points together, or a point on a curve. |
| `horizontal`, `vertical` | a line, or two points | Along the sketch's X, or its Y. |
| `parallel`, `perpendicular` | two lines | Parallel, or at a right angle. |
| `tangent` | two curves | Touching without crossing. |
| `equalLength` | two lines, or two B-spline legs | The same length. |
| `equalRadius` | two circles or arcs | The same radius. |
| `fixed` | one piece | Held where it is. |

They take only the arguments every constraint takes.

```cadmium sketch
e0 = line(start = [var 0, var 0], end = [var 30, var 1])
e1 = line(start = [var 31, var 0], end = [var 38, var 18])
e2 = line(start = [var 38, var 19], end = [var 9, var 18])
e3 = line(start = [var 8, var 18], end = [var 0, var 0])
e4 = circle(center = [var 14, var 9], radius = var 4)
e5 = circle(center = [var 25, var 9], radius = var 5)
coincident([e0.end, e1.start])
coincident([e1.end, e2.start])
coincident([e2.end, e3.start])
coincident([e3.end, e0.start])
horizontal(e0)
parallel([e0, e2])
parallel([e1, e3])
equalLength([e0, e2])
equalRadius([e4, e5])
tangent([e4, e5])
```

### symmetric

`symmetric([e0.start, e0.end], about = Y)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | `[a, b]` | required | — | The two points mirrored. |
| `about` | a line, an axis or a point | none | — | What they are symmetric about. |

```cadmium sketch
e0 = line(start = [var -14, var 5], end = [var 17, var 5])
symmetric([e0.start, e0.end], about = Y)
distance(e0, 30)
```

### distance, horizontalDistance, verticalDistance, angle, radius, diameter

`distance(e6, 30)`, `distance([e0.start, e2], 50, centerline = true)`, `horizontalDistance([ORIGIN, e3], var 12 <= gap)`, `angle([e0, e1], 30deg ± 0.5deg)`, `radius(e4, 5)`, `diameter(e4, 10)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | an element, or `[a, b]` | required | — | What it measures. |
| *value* (positional, second) | length, or angle for `angle` | required | length; deg for `angle` | The dimension, with what it may be out by and what it follows written on it. |
| `centerline` | `true` | `false` | — | `distance` only: a point's distance across a line to its mirror on the far side, `distance([point, line], 50, centerline = true)`. |

```cadmium sketch
e0 = line(start = [var 0, var 0], end = [var 40, var 0])
e1 = line(start = [var 0, var 0], end = [var 25, var 20])
e2 = circle(center = [var 30, var 8], radius = var 4)
coincident([e0.start, ORIGIN])
coincident([e1.start, e0.start])
horizontal(e0)
distance(e0, 40)
distance(e1, 32)
angle([e0, e1], 40deg)
diameter(e2, 8)
horizontalDistance([ORIGIN, e2.center], 30)
verticalDistance([ORIGIN, e2.center], 8)
```

### equation

`equation(e3, "y = a*x^2 + c", a = var 0.25, c = 0)`, `equation(e3, "x = r*cos(t), y = r*sin(t)", r = var 10, t = [var 0, var 1.570796])`

An open spline held to an equation.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *curve* (positional) | an open spline | required | — | The curve held. |
| *equation* (positional, second) | string | required | — | The equation, in x and y, or in t. |
| *each parameter* (labeled by its own name) | plain number, `var` or not | worked out from where the curve is | — | Each parameter the equation has. Written `var` where the solver works it out, bare where it is held. It may be of any size: `-7.2065825e-8`. |
| `t` | `[start, end]`, each `var` or not | worked out | — | A curve in t: where along t its start and end are. |
| `name` | string | none | — | Its name. |

```cadmium sketch
e0 = spline(through = [[var -20, var 20], [var -10, var 5], [var 0, var 0], [var 10, var 5], [var 20, var 20]])
equation(e0, "y = a*x^2", a = 0.05)
```

### constraint

`constraint("Type", [e0, e1], 2.5)`

A constraint of a kind Dimensional has no word for, carried through from an import, by the type its source called it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *type* (positional) | string | required | — | The kind of constraint, as its source named it. |
| *what* (positional, second) | an element, or `[a, b]` | required | — | What it holds. |
| *value* (positional, third) | number | `0` | length | Its value, written only where it is not 0. |

It also takes the arguments every constraint takes.

<!-- no example: only an import has one -->

## Faces, edges and corners

### Face names

`Pad.e3`, `Lid.Pad.end`, `face(Pad.e3, Shell.inner, original = true, beside = [Slot.e2], near = [10, 5, 20])`

A face is named by the feature that made it and what that feature called it: `Pad.rim` is the face swept from the sketch piece `rim`, and `Pad.e3` from the piece `e3`. Where the name alone is all there is to it, that is what is written; otherwise `face(…)`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *names* (positional, one or more) | face names | required | — | Every name the face carries, the first the one it is called by. |
| `original` | `true` | `false` | — | The face the names were first given to, rather than one made from it since that carries a name more: a pattern's copy of it, or the wall behind a shell's hollow. |
| `beside` | list of face names | none | — | Faces it meets: which piece of a face cut in pieces is meant. |
| `near` | `[x, y, z]` | none | length | About where it was, in its solid's own coordinates: of the faces still alike, the nearest is meant. |

```cadmium body
Outline = sketch(on = XY) {
  rim = circle(center = [var 0, var 0], radius = var 15)
}
Pad = extrude(Outline, length = 10)
Shaft = sketch(on = Pad.end) {
  e0 = circle(center = [var 0, var 0], radius = var 5)
}
Post = extrude(Shaft, length = 15)
Rounds = fillet(radius = 2, faces = [Pad.end])
```

### edge

`edge(Pad.e0, Pad.end)`, `edge(Pad.e0, Pad.end, exact = false)`

An edge, by the two faces it is between: what a fillet, a chamfer, a bend, a datum, a pattern's axis, a fastener's seat and a drawing's dimension name an edge by.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *faces* (positional, two) | faces | required | — | The faces it is between. |
| `exact` | `false` | `true` | — | Written only as `exact = false`: wherever the two faces' surfaces meet, rather than only where the named faces themselves do. |

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Round = fillet(radius = 4, edges = [edge(Block.end, Block.u_max)])
```

### vertex

`vertex(Pad.e0, Pad.e1, Pad.end, near = [10, 0, 5])`

A corner, by the faces that meet at it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *faces* (positional, three or more) | faces | required | — | The faces that meet at it. |
| `near` | `[x, y, z]` | none | length | Where it is, where those faces meet at more than one corner. |

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Corner = datumPoint([vertex(Block.end, Block.u_max, Block.v_max)])
```

## Extrusions and cuts

### extrude, extrudeCut

`Pad = extrude(Sketch, length = 10)`, `Pocket = extrudeCut(Sketch, length = 5)`, `Slot = extrudeCut(Sketch)`

In a body's braces `extrude` joins the body as it stands, and `extrudeCut` is taken out of it; the first statement there is the body, and outside any braces an `extrude` is a solid of its own.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sketch* (positional) | a sketch, or a `bind` of one | required | — | The profile swept. |
| `regions` | list of regions, each a list of curves by their names: `[[e1, e2, e3, e4], [right(e1), e5]]` | the whole sketch | — | The closed regions of the sketch it uses, each by the curves round its outside. A curve said bare has the region on its left, going the way it runs (a line from its start to its end, a circle counterclockwise); `right(e1)` has it on its right. A loop inside a region is a hole in it and is not listed. Where regions are alike in their curves, a whole number 2 or more last in the list says which, counted left to right and then bottom to top: `[e1, e2, e3, 2]`. |
| `length` | length | `extrude`: required unless another end is given; `extrudeCut`: through all | length | How far it runs from where it starts. |
| `to` | a face, a datum plane, or `{ origin = [x, y, z], normal = [x, y, z] }` | none | — | Up to that face or plane, in place of a length. |
| `extent` | bare word: `throughAll`, `toFirst`, `toLast`, `toShape` | none | — | What it goes to, in place of a length: `throughAll` is through the solid it works on, written only on `extrude`, as an `extrudeCut` with no end goes through; `toFirst` is up to the first face of the solid that the line through the middle of its outline meets, and `toLast` up to the last; `toShape` is up to the solid itself, whatever faces it has there. |
| `offset` | length | `0` | length | Ending at a face or plane (`to`, or `extent` as `toFirst` or `toLast`): how far beneath it, into the solid; out of it where negative. |
| `lengthBehind` | length | `0` | length | How far it also runs behind where it starts: its second side. |
| `toBehind` | a face, a datum plane, or `{ origin, normal }` | none | — | Its second side goes up to that face or plane. |
| `extentBehind` | bare word: `throughAll`, `toFirst`, `toLast` | none | — | Its second side's `extent`. |
| `offsetBehind` | length | `0` | length | Its second side's `offset`. |
| `start` | a face, a datum plane, or `{ origin = [x, y, z], normal = [x, y, z] }` | the sketch's plane | — | Where it starts, in place of the sketch's plane. |
| `startOffset` | length | `0` | length | How far on from where it starts the sweep begins; behind it where negative. |
| `symmetric` | `true` | `false` | — | Half each side of where it starts. Not with a second side. |
| `reversed` | `true` or `false` | `extrude`: `false`; `extrudeCut`: `true` | — | Against the sketch's normal rather than along it. Written on `extrude` only as `reversed = true`, and on `extrudeCut` only as `reversed = false`: a cut goes into the solid its sketch lies on unless it says not. |
| `taper` | angle | `0deg` | deg | How far its sides lean out as they leave the sketch; negative narrows it. |
| `taperBehind` | angle | `0deg` | deg | The same, for its second side. |
| `direction` | `[x, y, z]`, or a datum axis or plane | the sketch's normal | — | The way it runs, where that is not square to the sketch. A plane's normal is its direction. |
| `alongDirection` | `true` | `false` | — | Its lengths are measured along `direction` rather than square to the sketch. Written only with `direction`. |

```cadmium body
Outline = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 40, height = 24)
}
Pad = extrude(Outline, length = 12, taper = -5deg)
Mouth = sketch(on = Pad.end) {
  e0 = circle(center = [var 0, var 0], radius = var 7)
}
Pocket = extrudeCut(Mouth, to = Pad.start, offset = 3)
```

### revolve, revolveCut

`Turned = revolve(Sketch, axis = Y, angle = 360deg)`, `Groove = revolveCut(Sketch, axis = Datum1, to = Pad.end)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sketch* (positional) | a sketch, or a `bind` of one | required | — | The profile turned. |
| `axis` | `X`, `Y` (the sketch's), a datum axis, or `{ origin = [x, y, z], direction = [x, y, z] }` | `Y` | `origin`: length | The line it turns about. Always written. |
| `angle` | angle | `360deg` | deg | How far it turns. Written unless it turns up to something. |
| `to` | a face | none | — | Turns up to that face, whose plane holds the axis. |
| `extent` | bare word: `toFirst`, `toLast` | none | — | In place of an angle: `toFirst` is until it first meets the solid it works on, and `toLast` until it comes out of that solid for the last time within a turn. |
| `angleBehind` | angle | `0deg` | deg | How far it also turns the other way: its second side. |
| `symmetric` | `true` | `false` | — | Half each way. Not with `angleBehind`. |
| `reversed` | `true` | `false` | — | Turns the other way. |
| `regions` | list of regions | the whole sketch | — | As on `extrude`. |

```cadmium body
Half = sketch(on = XZ) {
  rect = rectangle(center = [10, 10], width = 20, height = 20)
}
Turned = revolve(Half, axis = Y, angle = 360deg)
Notch = sketch(on = XZ) {
  e0 = circle(center = [var 20, var 10], radius = var 4)
}
Groove = revolveCut(Notch, axis = Y, angle = 270deg)
```

### helix, helixCut

`Spring = helix(Sketch, axis = Y, pitch = 4, turns = 5)`

A sketch's outlines screwed about an axis, as a thread or a spring is.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sketch* (positional) | a sketch, or a `bind` of one | required | — | The profile. |
| `axis` | as on `revolve` | `Y` | — | The line it turns about. Always written. |
| `pitch` | length | required | length | How far it rises in one turn. |
| `turns` | plain number | required | — | How many turns; need not be whole. Always written. |
| `leftHanded` | `true` | `false` | — | Turned left-handed. |
| `reversed` | `true` | `false` | — | Rises against the axis. |
| `growth` | length | `0` | length | How far the profile moves out from the axis each turn; in where negative. |
| `regions` | list of regions | the whole sketch | — | As on `extrude`. |

```cadmium body
Wire = sketch(on = XZ) {
  e0 = circle(center = [var 12, var 0], radius = var 1.5)
}
Spring = helix(Wire, axis = Y, pitch = 5, turns = 4, growth = -1)
```

### sweep, sweepCut

`Rail = sweep(Profile, path = Path, twist = 90deg)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *profile* (positional) | a sketch, or a `bind` of one | required | — | What is swept. |
| `path` | a sketch | required | — | What it is swept along. |
| `regions` | list of regions | the whole sketch | — | As on `extrude`. |
| `twist` | angle | `0deg` | deg | How far it turns from one end of the path to the other. |

```cadmium body
Route = sketch(on = XZ) {
  e0 = line(start = [var 0, var 0], end = [var 0, var 20])
  e1 = arc(center = [var 15, var 20], start = [var 15, var 35], end = [var 0, var 20])
  e2 = line(start = [var 15, var 35], end = [var 35, var 35])
  coincident([e0.end, e1.end])
  coincident([e1.start, e2.start])
  tangent([e0, e1])
  tangent([e1, e2])
}
Section = sketch(on = XY) {
  e0 = circle(center = [var 0, var 0], radius = var 5)
  e1 = circle(center = [var 0, var 0], radius = var 4)
}
Pipe = sweep(Section, path = Route)
```

### loft, loftCut

`Duct = loft([Bottom, Top], ruled = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sections* (positional) | list of two or more sketches | required | — | The outlines it goes through, in order. |
| `ruled` | `true` | `false` | — | Straight from one section to the next. |
| `apex` | `[x, y, z]` | none | length | A point it closes to past the last section. |
| `developable` | `true` | `false` | — | Each side unrolls flat, as sheet bent into it does. |

```cadmium body
Bottom = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 40, height = 40)
}
Top = sketch(on = offsetPlane(XY, offset = 30)) {
  rect = rectangle(center = [0, 0], width = 16, height = 16)
}
Duct = loft([Bottom, Top], ruled = true)
```

## Primitives

Every primitive stands about its own placement: a new one is about the origin. Each takes `position`, `axis` and `angle` as a body does, and makes a solid of its own, or the body's first solid in its braces.

### box

`Block = box(length = 10, width = 10, height = 10, position = [x, y, z], axis = [x, y, z], angle = 90deg)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `length` | length | `10` | length | Along its X. Always written. |
| `width` | length | `10` | length | Along its Y. Always written. |
| `height` | length | `10` | length | Along its Z. Always written. |
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where its middle is. |
| `axis` | `[x, y, z]` | unturned | — | Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |

```cadmium
Block = box(length = 30, width = 20, height = 10, axis = [0, 0, 1], angle = 20deg)
```

### cylinder

`Pin = cylinder(radius = 5, height = 10)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `radius` | length | `5` | length | Always written. |
| `height` | length | `10` | length | Along its Z, half above its middle and half below. Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Pin = cylinder(radius = 6, height = 25)
```

### sphere

`Ball = sphere(radius = 5)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `radius` | length | `5` | length | Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Ball = sphere(radius = 12)
```

### cone

`Tip = cone(bottomRadius = 5, topRadius = 2, height = 10)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `bottomRadius` | length | `5` | length | At its lower end. Always written. |
| `topRadius` | length | `2` | length | At its upper end. Always written. |
| `height` | length | `10` | length | Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Tip = cone(bottomRadius = 10, topRadius = 3, height = 18)
```

### torus

`Ring = torus(majorRadius = 10, minorRadius = 2)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `majorRadius` | length | `10` | length | From its center to the middle of its tube. Always written. |
| `minorRadius` | length | `2` | length | Of its tube. Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Ring = torus(majorRadius = 14, minorRadius = 4)
```

### wedge

`Ramp = wedge(x2Min = -5, x2Max = 5, z2Min = 0, z2Max = 0)`

The solid between a base rectangle at `yMin` and a top rectangle at `yMax`, corner joined to corner. Each bound is written only where it differs from a new wedge's.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `xMin`, `xMax` | length | `-5`, `5` | length | The base's extent along X. |
| `zMin`, `zMax` | length | `-5`, `5` | length | The base's extent along Z. |
| `yMin`, `yMax` | length | `-5`, `5` | length | Where the base and the top are along Y. |
| `x2Min`, `x2Max` | length | `-3`, `3` | length | The top's extent along X. |
| `z2Min`, `z2Max` | length | `-3`, `3` | length | The top's extent along Z. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Ramp = wedge(x2Min = -5, x2Max = 5, z2Min = 0, z2Max = 0)
```

### ellipsoid

`Egg = ellipsoid(xRadius = 4, yRadius = 4, zRadius = 2)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `xRadius`, `yRadius`, `zRadius` | length | `4`, `4`, `2` | length | Its semi-axes. Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Egg = ellipsoid(xRadius = 14, yRadius = 10, zRadius = 7)
```

### tetrahedron, octahedron, dodecahedron, icosahedron

`Die = icosahedron(edge = 10)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `edge` | length | `10` | length | The length of its edges. Always written. |
| `position`, `axis`, `angle` | as on `box` | | | |

```cadmium
Four = tetrahedron(edge = 14, position = [-30, 0, 0])
Eight = octahedron(edge = 12, position = [-9, 0, 0])
Twelve = dodecahedron(edge = 6, position = [12, 0, 0])
Twenty = icosahedron(edge = 9, position = [34, 0, 0])
```

## Booleans

### union, cut, intersect

`union(Boss)`, `cut([Pin1, Pin2])`, `intersect(Envelope)`

Written in a body's braces: the body as it stands joined to, cut by, or intersected with the solids named, each by the feature that made it: a solid made apart in these braces (`union = false`), the last statement of a body declared in them, or an instance or a pattern of a body.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *tools* (positional) | a solid, or a list of solids | required | — | What it works with. |

```cadmium body
Cube = box(length = 24, width = 24, height = 24)
Ball = sphere(radius = 16, union = false)
Rounded = intersect(Ball)
Bore = cylinder(radius = 6, height = 40, union = false)
Drilled = cut(Bore)
Pin = cylinder(radius = 3, height = 40, union = false)
Whole = union(Pin)
```

## Edges and faces

### fillet

`fillet(radius = 2, edges = [edge(Pad.e0, Pad.end)])`, `fillet(radius = 1, faces = [Pad.end])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `radius` | length | required | length | Its radius. |
| `radii` | list of lengths, one for each edge | none | length | Each edge's own radius, in the order of `edges`. Not with `faces`. |
| `endRadius` | length | none | length | Of one edge, with no `faces`: its radius at its end, running evenly from `radius` at its start. |
| `rho` | plain number, more than 0 and less than 1 | none | — | A conic section in place of a circle: 0.5 a parabola, less an ellipse, more a hyperbola. |
| `middleRadius` | length | none | length | A curvature-continuous section, bending at this radius at its middle. |
| `setback` | length | none | length | At a corner of three edges: each round held whole until this far from the corner, the corner a patch between them. |
| `faces` | list of faces | none | — | Whole faces: every edge round each of them. Written before `edges`. |
| `edges` | list of `edge(…)` | none | — | The edges, one by one. Written unless only `faces` are taken. One of `faces` and `edges` is required. |

```cadmium body
Block = box(length = 40, width = 24, height = 12)
Even = fillet(radius = 4, edges = [edge(Block.end, Block.v_min)])
Growing = fillet(radius = 1, endRadius = 6, edges = [edge(Block.end, Block.v_max)])
```

### chamfer

`chamfer(length = 1, edges = [edge(Pad.e0, Pad.end)])`, `chamfer(length = 1, angle = 30deg, edges = […])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `length` | length | required | length | How far back from each edge on its first face, and on its second unless said otherwise. |
| `secondLength` | length | `length` | length | How far back on each edge's second face. |
| `angle` | angle | none | deg | The bevel leaves each edge's first face at this angle, in place of a second length. Not with `secondLength`. |
| `lengths` | list of lengths, one for each edge | none | length | Each edge's own length, in the order of `edges`. Not with `faces`. |
| `endLength` | length | none | length | Of one edge, with no `faces`: its length at its end, running evenly from `length`. |
| `endSecondLength` | length | none | length | Of one edge: its second length at its end. |
| `faces` | list of faces | none | — | As on `fillet`. |
| `edges` | list of `edge(…)` | none | — | As on `fillet`. |

```cadmium body
Block = box(length = 40, width = 24, height = 12)
Even = chamfer(length = 3, edges = [edge(Block.end, Block.v_min)])
Steep = chamfer(length = 3, secondLength = 7, edges = [edge(Block.end, Block.u_max)])
```

### shell

`shell(thickness = 2, faces = [Pad.end], outward = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `thickness` | length | required | length | The wall's thickness. |
| `faces` | list of faces | none: a closed hollow | — | The faces taken away, which open the hollow. Always written. |
| `outward` | `true` | `false` | — | The wall is added outside the solid. |
| `rounded` | `true` | `false` | — | The wall is the same thickness all round, round at each edge. |

```cadmium body
Block = box(length = 40, width = 24, height = 16)
Hollow = shell(thickness = 2, faces = [Block.end, Block.u_max])
```

### offset

`offset(distance = 1)`

The whole solid grown all round, or shrunk where negative.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `distance` | length | required | length | How far. |

```cadmium
Before = body() {
  Pad = box(length = 20, width = 12, height = 8)
}
After = body(position = [32, 0, 0]) {
  Pad = box(length = 20, width = 12, height = 8)
  Grown = offset(distance = 2)
}
```

### thicken

`Slab = thicken(Pad, thickness = 2, faces = [Pad.end])`

A solid of its own: the slab some faces sweep as they move out along their normals. The solid is left as it is.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *solid* (positional) | a solid | the body as it stands | — | The solid whose faces are taken. Written unless it is the body as it stands. |
| `thickness` | length | required | length | How far out; in where negative. |
| `faces` | list of faces | required | — | The faces. |

```cadmium body
Pad = cylinder(radius = 12, height = 16)
Sleeve = thicken(Pad, thickness = 3, faces = [Pad.side], union = false)
```

### moveFaces

`moveFaces(distance = 2, faces = [Pad.end])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `distance` | length | required | length | How far out along their normals; in where negative. |
| `faces` | list of faces | required | — | The faces moved; the faces round them follow. |

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Longer = moveFaces(distance = 12, faces = [Block.u_max])
```

### fullRound

`fullRound(faces = [Rib.side_0, Rib.end, Rib.side_2])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `faces` | list of three faces | required | — | The middle face, replaced by a round tangent to all three, and one either side of it, in any order. |

```cadmium body
Rib = box(length = 40, width = 8, height = 20)
Crest = fullRound(faces = [Rib.v_min, Rib.end, Rib.v_max])
```

### defeature

`defeature(faces = [Pocket.floor])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `faces` | list of faces | required | — | The faces taken off; the gap is closed by the faces round it. |

```cadmium body
Block = box(length = 40, width = 24, height = 12)
Spots = sketch(on = Block.end) {
  e0 = circle(center = [var -10, var 0], radius = var 5)
  e1 = circle(center = [var 10, var 0], radius = var 5)
}
Holes = extrudeCut(Spots)
Filled = defeature(faces = [Holes.e0])
```

### draft

`draft(angle = 3deg, faces = [Pad.e0, Pad.e1], origin = [0, 0, 0], pull = [0, 0, 1], parted = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `angle` | angle | required | deg | How far each face is tilted; positive narrows the part along `pull`. |
| `faces` | list of faces | required | — | The faces tilted. |
| `origin` | `[x, y, z]` | `[0, 0, 0]` | length | A point of the neutral plane. Always written. |
| `pull` | `[x, y, z]` | `[0, 0, 1]` | — | The way the part leaves the mold; the neutral plane is square to it. Always written. |
| `parted` | `true` | `false` | — | The neutral plane is a parting line: each face is split there and tilted away from it both ways. |

```cadmium body
Block = box(length = 30, width = 30, height = 20)
Sloped = draft(angle = 8deg, faces = [Block.u_min, Block.u_max, Block.v_min, Block.v_max], origin = [0, 0, -10], pull = [0, 0, 1])
```

### surface

`surface(faces = [Lens.front], texture = polished, ra = 0.05, coating = antiReflection, wavelength = "1064 nm", angle = 0deg)`

How some faces are finished, or with no faces named, all of them. The solid is left as it is.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `faces` | list of faces | every face | — | The faces finished. |
| `texture` | bare word: `asMachined`, `ground`, `lapped`, `polished`, `beadBlasted`, `anodized` | none | — | Its texture. |
| `ra` | number, 0 or more | none | µm | Its roughness, Ra. |
| `scratchDig` | string | none | — | An optical polish as scratch-dig: `"60-40"`. |
| `flatness` | string | none | — | Flatness or irregularity: `"λ/10 at 633 nm"`. |
| `coating` | bare word: `antiReflection`, `highReflection`, `mirror`, `beamsplitter`, `protective` | none | — | Its coating. |
| `wavelength` | string | none | — | The wavelength or band the coating is for: `"400–700 nm"`. A string here, a number on `lightSource`. (Likely to change.) |
| `angle` | angle | none | deg | The coating's angle of incidence. |
| `reflectance` | string | none | — | The coating's target: `"R < 0.25 %"`. |
| `spec` | string | none | — | A vendor's code, or a specification by name. |
| `note` | string | none | — | The finish's note. |

```cadmium
Mirror = body(material = "fused silica") {
  Blank = cylinder(radius = 12.7, height = 6)
  Polish = surface(faces = [Blank.end], texture = polished, scratchDig = "20-10", flatness = "λ/10 at 633 nm", coating = highReflection)
}
```

## Holes and threads

### hole

`hole(Sketch, depth = 12, point = 118deg, thread = { size = "M6x1", class = "6H", depth = tapped }, diameter = var 5)`, `hole(Sketch, extent = throughAll, counterbore = { diameter = 11, depth = 6.5 }, clearance = { size = "M6x1" }, diameter = var 6.6)`

A hole at the center of each circle and arc of a sketch, and at each of its points, cut into the body as it stands. A tapped hole is drilled at its thread's tap drill, a clearance hole at its screw's clearance, and one made to take a pin or an insert at the hole that takes it: those say their diameter last, as `var`, for whoever reads it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sketch* (positional) | a sketch | required | — | Where the holes are. |
| `diameter` | length | required, unless a thread, a clearance or `takes` gives it | length | The hole's diameter. Written first where nothing gives it. Where something does, written last: as `var` where it is what that gives, and as a plain length where it was made something else. |
| `depth` | length | required, unless `extent` is given | length | How deep its side goes, to where its point begins. |
| `extent` | bare word: `throughAll` | none | — | Right through, in place of a depth. |
| `start` | bare word: `entry` | the sketch's plane | — | Its mouth is where it goes into this body, each hole's where it goes in, rather than on the sketch's plane: for a hole at another body's sketch. |
| `point` | angle | none: a flat end | deg | The angle between the sides of the drill's point. |
| `depthToTip` | `true` | `false` | — | Its `depth` is to the tip of its point. Written with `depth` and `point`. |
| `counterbore` | `{ diameter = …, depth = … }` | none | length | A wider round step at its mouth. |
| `countersink` | `{ diameter = …, angle = …deg }` | none | length; deg | A cone at its mouth, from `diameter`, `angle` between its sides. |
| `counterdrill` | `{ diameter = …, depth = …, angle = …deg }` | none | length; deg | A counterbore whose floor is a countersink. |
| `taper` | angle | `0deg` | deg | How far its side leans in as it goes deeper. |
| `reversed` | `true` | `false` | — | Drilled along the sketch's normal rather than against it. |
| `thread` | `{ size = "M6x1", class = "6H", depth = … or tapped, leftHanded = true, modeled = true }` | none | `depth`: length | The thread tapped in it. `size` (string) is required; `class` (string) is the tolerance class; `depth = tapped` (bare word) is as deep as a tap reaches, DIN 76's runout short of the hole's depth; `depth` left out is as deep as the hole; `modeled = true` cuts the thread in the model. |
| `clearance` | `{ size = "M6x1", fit = fine }` | none | — | A clearance hole for a screw, not threaded. `size` (string) is required, and is the size of the screw's thread. `fit` (bare word) is how much room it leaves the screw: `fine`, `medium` or `coarse` (ISO 273's words), `medium` where it is left out; `close`, `normal` and `loose` (ASME B18.2.8's for the same three) are read too. Either standard's word is read for any screw; the app writes ISO 273's, and an inch screw's in ASME B18.2.8's. |
| `takes` | `{ standard = "ISO8734", size = "6" }`, both strings | none | — | A hole made to take a pin, an insert, a shoulder or a wood screw. Not with `thread` or `clearance`. |

```cadmium body
Plate = box(length = 60, width = 24, height = 14)
First = sketch(on = Plate.end) {
  e0 = point(at = [var -20, var 0])
}
Bored = hole(First, extent = throughAll, counterbore = { diameter = 11, depth = 6.5 }, clearance = { size = "M6x1" })
Second = sketch(on = Plate.end) {
  e0 = point(at = [var 0, var 0])
}
Sunk = hole(Second, extent = throughAll, countersink = { diameter = 12, angle = 90deg }, diameter = 6)
Third = sketch(on = Plate.end) {
  e0 = point(at = [var 20, var 0])
}
Tapped = hole(Third, depth = 10, point = 118deg, thread = { size = "M6x1" })
```

A row of screws through several bodies is one sketch and a hole in each body, each with a size and a depth of its own. Moving a circle of the sketch moves them all.

```cadmium
Base = body() {
  Block = box(length = 40, width = 20, height = 12, position = [0, 0, 6])
  Tapped = hole(Cover.Spots, depth = 8, start = entry, point = 118deg, thread = { size = "M4x0.7" })
}
Cover = body() {
  Plate = box(length = 40, width = 20, height = 5, position = [0, 0, 14.5])
  Spots = sketch(on = Plate.end) {
    e0 = point(at = [var -12, var 0])
    e1 = point(at = [var 12, var 0])
  }
  Clear = hole(Spots, extent = throughAll, clearance = { size = "M4x0.7" })
}
```

### thread

`thread(face = Shaft.side, size = "M8x1.25", class = "6g", length = 12, offset = 2, leftHanded = true, modeled = true, reversed = true)`

A thread on a cylindrical face of the body as it stands.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `face` | a face | required | — | The cylindrical face. |
| `size` | string | required | — | The thread: `"M8x1.25"`, `"1/4-20 UNC"`. |
| `class` | string | none | — | Its tolerance class. |
| `length` | length, more than 0 | the whole face | length | How long it is. |
| `offset` | length, 0 or more | `0` | length | How far along the face from its end it starts. |
| `leftHanded` | `true` | `false` | — | A left-hand thread. |
| `modeled` | `true` | `false` | — | Cut in the model, rather than only said. |
| `reversed` | `true` | `false` | — | Starts at the face's other end. |

```cadmium body
Shaft = cylinder(radius = 6, height = 30)
Screwed = thread(face = Shaft.side, size = "M12x1.75", length = 16, modeled = true)
```

## Patterns and mirrors

`linearPattern`, `circularPattern` and `mirror` written outside a sketch's braces are these, the patterns and the mirror of the model; inside a sketch's braces they are the sketch's own (see [Sketch patterns](#sketch-patterns)).

In a body's braces a pattern repeats the features in its list, or with no list the body as it stands, and joins the copies to the body. A body named first, outside a body's braces or first in them, is repeated whole: a pattern of bodies. A linear or circular pattern of a body builds nothing: each copy is the body as it ends up, shown again where the pattern puts it, as an instance shows it, and a bill of materials counts each. A scaled pattern or a mirror of a body builds its copies. In another body's braces a pattern of a body, `Row = linearPattern(Pin, …)`, is used up by that body, `cut(Row)`.

What a pattern of bodies names may also be an instance, a part or another pattern of bodies. It then repeats all that shows: every solid the instance shows, everything in the part, or what the other pattern repeats and each of its copies, so `linearPattern(Ring, …)` is the whole ring again at each step. A mirror or a scaled pattern of one builds its solid from all of them. Anything with no solid to show (a sketch, a datum, a mate, an empty body) is refused, and so is a part the pattern is itself in. Where a copy's solid is built with, as a boolean's tool or by a mirror or a scaled pattern, its faces carry the pattern's name for the copy as well as their own, `Ring.copy2` (a grid's `Grid.copy2_1`), and a copy of a copy carries each pattern's: `face(Rows.copy1, Rows.pin_side, Ring.copy2)`.

### linearPattern (outside a sketch)

`linearPattern([Pocket], instances = 4, spacing = 12, axis = [1, 0, 0])`, `linearPattern(instances = 3, spacing = 20, axis = [0, 1, 0], instances2 = 2, spacing2 = 15, axis2 = [1, 0, 0])`, `Row = linearPattern(Pin, instances = 5, spacings = [10, 10, 12, 10], axis = Datum1)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | a list of features, or a body | the body as it stands, whole | — | What is repeated. |
| `instances` | whole number, 1 or more | required | — | How many along the first direction, the original among them. Always written. |
| `spacing` | length | required, unless `spacings` | length | From one copy to the next. |
| `spacings` | list of lengths, one fewer than `instances` | none | length | How far each copy is from the one before, where they are not all the same. Written in place of `spacing`. |
| `axis` | `[x, y, z]`, or a datum axis or plane | required | — | The way it runs; a plane's normal. Always written. |
| `instances2`, `spacing2`, `spacings2`, `axis2` | as above | no second direction | | A second direction, which makes a grid. Given `instances2`, the other three are read as above. |

```cadmium body
Plate = box(length = 70, width = 40, height = 5)
Spot = sketch(on = Plate.end) {
  e0 = circle(center = [var -28, var -13], radius = var 3)
}
Bore = extrudeCut(Spot)
Grid = linearPattern([Bore], instances = 5, spacing = 14, axis = [1, 0, 0], instances2 = 3, spacing2 = 13, axis2 = [0, 1, 0])
```

### circularPattern (outside a sketch)

`circularPattern([Hole1], instances = 6, axis = [0, 0, 1], center = [0, 0, 0])`, `circularPattern([Hole1], instances = 3, angle = 90deg, axis = Hub.side)`, `circularPattern(instances = 4, angles = [90deg, 80deg, 100deg], axis = Hub.side, reversed = true)`

What it repeats is said as on the linear pattern.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | a list of features, or a body | the body as it stands, whole | — | What is repeated. |
| `instances` | whole number, 1 or more | required | — | How many, the original among them. Always written. |
| `angle` | angle | `360deg` | deg | The whole arc the copies are shared out over, as on a sketch's `circularPattern`: over a whole turn the last copy is one step short of the original; over less there is a copy at each end. Written only where it is not a whole turn. |
| `angles` | list of angles, one fewer than `instances` | none | deg | Each copy's step from the one before, where they are not all the same. Written in place of `angle`. |
| `axis` | `[x, y, z]`; a datum axis; a round face; `edge(…)`; or a piece of a sketch by its name, `Sketch.rim` | `[0, 0, 1]` | — | What it turns about. Always written. |
| `center` | `[x, y, z]` | `[0, 0, 0]` | length | A point of the axis. Written with an axis given as numbers. |
| `reversed` | `true` | `false` | — | Turns the other way about a datum axis or a thing of the model. Not written with an axis given as numbers, which is turned round instead. |

```cadmium body
Hub = cylinder(radius = 25, height = 6)
Spot = sketch(on = Hub.end) {
  e0 = circle(center = [var 18, var 0], radius = var 3)
}
Bore = extrudeCut(Spot)
Ring = circularPattern([Bore], instances = 7, axis = [0, 0, 1], center = [0, 0, 0])
```

### scaledPattern

`scaledPattern([Boss], instances = 3, factor = 2)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | a list of features, or a body | the body as it stands, whole | — | What is repeated. |
| `instances` | whole number, 2 or more | required | — | How many, counting the original. Always written. |
| `factor` | plain number above 0 | required | — | How many times larger the last copy is than the original. Always written. |

```cadmium
Bell = body() {
  Cup = cone(bottomRadius = 6, topRadius = 3, height = 8)
}
Larger = scaledPattern(Bell, instances = 3, factor = 2)
```

### mirror (outside a sketch)

`mirror(plane = Datum1)`, `mirror(origin = [0, 0, 0], normal = [1, 0, 0])`, `Image = mirror(Arm, plane = Datum1)`

In a body's braces, the body as it stands mirrored. Named first, a body is mirrored, its image standing beside it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *body* (positional) | a body | the body as it stands | — | The body mirrored, where it is not the one whose braces this is in. |
| `plane` | a datum plane | none | — | The plane it mirrors in, in place of `origin` and `normal`. |
| `origin` | `[x, y, z]` | `[0, 0, 0]` | length | A point of the plane. Written with `normal` where there is no `plane`. |
| `normal` | `[x, y, z]` | `[1, 0, 0]` | — | The plane's normal. Written with `origin`. |

```cadmium
Arm = body(position = [20, 0, 0]) {
  Bar = box(length = 24, width = 10, height = 6)
  Slope = chamfer(length = 5, edges = [edge(Bar.end, Bar.u_max)])
}
Image = mirror(Arm, origin = [0, 0, 0], normal = [1, 0, 0])
```

### mirrorFeatures

`mirrorFeatures([Pocket, Hole1], plane = Datum1)`, `mirrorFeatures(origin = [0, 0, 0], normal = [0, 1, 0])`

Earlier features done again on the other side of a plane; with no list, the body as it stands whole.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *features* (positional) | a list of features | the body whole | — | What is mirrored. |
| `plane` | a datum plane | none | — | As on `mirror`. |
| `origin` | `[x, y, z]` | `[0, 0, 0]` | length | As on `mirror`. |
| `normal` | `[x, y, z]` | `[1, 0, 0]` | — | As on `mirror`. |

```cadmium body
Plate = box(length = 60, width = 30, height = 6)
Outline = sketch(on = Plate.end) {
  hex = polygon(sides = 3, center = [18, 0], radius = 8)
}
Pocket = extrudeCut(Outline, length = 3)
Other = mirrorFeatures([Pocket], origin = [0, 0, 0], normal = [1, 0, 0])
```

## Datums

### datumPlane, datumAxis, datumPoint

`Plane1 = datumPlane([Pad.end], offset = 5)`, `Axis1 = datumAxis([Hub.side])`, `Point1 = datumPoint([vertex(Pad.e0, Pad.e1, Pad.end)])`, `Plane2 = datumPlane([XY, Axis1], angle = 30deg, method = angle)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *references* (positional) | list of faces, `edge(…)`, `vertex(…)`, datums, or origin planes, axes and point (`XY`, `XZ`, `YZ`, `X`, `Y`, `Z`, `ORIGIN`) | required | — | What it is made from. |
| `offset` | length | `0` | length | How far a plane is moved along its normal. |
| `angle` | angle | `0deg` | deg | About the line of a plane at an angle, or round the cylinder of a tangent one. |
| `flipped` | `true` | `false` | — | A plane's normal, or an axis, turned round. |
| `method` | bare word: planes `offset`, `angle`, `threePoints`, `normal`, `midplane`, `tangent`, `lineAndPoint`, `parallel`; axes `twoPoints`, `edge`, `circleAxis`, `cylinderAxis`, `intersection`, `normalAxis`; points `vertex`, `midpoint`, `center`, `crossing`, `nearest`, `projection` | the first its references allow | — | How it is made, where its references allow more than one way. |
| `size` | length | as large as what it refers to | length | How large a plane is drawn, or how long an axis, from its center. |

```cadmium body
Block = box(length = 30, width = 20, height = 10)
Tilted = datumPlane([Block.end, edge(Block.end, Block.v_min)], angle = 30deg, method = angle)
Boss = sketch(on = Tilted) {
  e0 = circle(center = [var 0, var 10], radius = var 5)
}
Post = extrude(Boss, length = 12)
```

## Moving

### move

`move(by = [10, 0, 5])`, `move(axis = Z, angle = 90deg, about = [10, 0, 0], by = [0, 0, 5])`, `move(from = ORIGIN, to = [10, 0, 5])`

The body as it stands moved: turned first, about `about`, then carried by `by`; or with `from` and `to`, turned about `from` and then carried so that `from` lands on `to`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `by` | `[x, y, z]` | `[0, 0, 0]` | length | How far it is carried. Not with `from`. |
| `axis` | `X`, `Y`, `Z`, or `[x, y, z]` | unturned | — | The direction it is turned about. Written as `X`, `Y` or `Z` where it is along one. Refused without `angle`. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. Written with `axis`. |
| `about` | `[x, y, z]`, or `ORIGIN` | `ORIGIN` | length | The point the turn goes about. Only with `axis` and `angle`, and not with `from`. |
| `from` | `[x, y, z]`, or `ORIGIN` | none | length | A point of the body, put on `to`. Written with `to`. |
| `to` | `[x, y, z]`, or `ORIGIN` | none | length | Where `from` goes. |

```cadmium
Still = body() {
  Bar = box(length = 30, width = 8, height = 8)
}
Moved = body(color = "#4a7fd0") {
  Bar = box(length = 30, width = 8, height = 8)
  Turned = move(axis = Z, angle = 60deg, about = [-15, 0, 0], by = [0, 0, 10])
}
```

### bind

`Ref = bind(Lid.Sketch, axis = Z, angle = 90deg, by = [10, 0, 0])`

What another feature made, a sketch or a solid, referred to from here and placed here: a sketch to sweep, or a solid whose faces something here goes up to. It follows what it refers to and uses none of it up.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *source* (positional) | a feature | required | — | What it refers to. |
| `by`, `axis`, `angle`, `about`, `from`, `to` | as on `move` | unmoved | | Where it puts it. |

```cadmium
Lid = body() {
  Outline = sketch(on = XY) {
    hex = polygon(sides = 6, center = [0, 0], radius = 12)
  }
  Plate = extrude(Outline, length = 3)
}
Seal = body(color = "#d9743d") {
  Same = bind(Lid.Outline, by = [0, 0, 12])
  Ring = extrude(Same, length = 1)
}
```

## Sheet metal

### sheet

`Plate = sheet(Sketch, thickness = 1.5)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *sketch* (positional) | a sketch | required | — | The outline of the sheet. |
| `thickness` | length | required | length | The sheet's thickness. |
| `symmetric` | `true` | `false` | — | Half each side of the sketch. |
| `reversed` | `true` | `false` | — | Against the sketch's normal. |

```cadmium body
Outline = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 50, height = 30, radius = 6)
}
Plate = sheet(Outline, thickness = 1.5)
```

### bend

`bend(edge = edge(Plate.e0, Plate.end), angle = 90deg, radius = 1, length = 20, lengthTo = outerSharp, position = inside)`

A wall bent up from an edge of the sheet as it stands.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `edge` | `edge(…)` | required | — | Where the sheet's face meets the face that is its thickness. |
| `angle` | angle | `90deg` | deg | How far the wall is bent; negative bends it down on the other side. Always written. |
| `radius` | length | `1` | length | The inside of the bend. Always written. |
| `length` | length | `10` | length | Of the flat wall past the bend. Always written. |
| `lengthTo` | bare word: `leg`, `outerSharp`, `innerSharp`, `tangent` | `leg` | — | What `length` is measured to. |
| `position` | bare word: `outside`, `inside`, `thicknessOutside` | `outside` | — | Where the bend starts against the edge. A word here, where on every other statement `position` is a point. (Likely to change.) |
| `offset` | length | none | length | The bend starts this far past the edge (back from it where negative), in place of `position`: not with it. |
| `gap` | `[start, end]` | `[0, 0]` | length | How far in from each end of the edge the bend starts. |
| `extend` | `[start, end]` | `[0, 0]` | length | How far past each end of the bend the wall runs. |
| `relief` | `[width, depth]`, neither negative | `[0, 0]`: none | length | The slot cut beside each end of the bend. |
| `reliefFactor` | plain number, 0 or more | none | times the thickness | The relief's width and depth as this many times the sheet's thickness. |
| `reliefShape` | bare word: `rectangle`, `round` | `rectangle` | — | How a relief ends. |
| `reliefLeastGap` | length | `1` | length | A relief is cut only where the gap is wider than this. |
| `miter` | `[start, end]`, each no more than 80deg either way | `[0deg, 0deg]` | deg | How far each end of the wall is turned in from square. |

```cadmium body
Outline = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 50, height = 30)
}
Plate = sheet(Outline, thickness = 1.5)
Wall = bend(edge = edge(Plate.end, Plate.rect_side1), angle = 90deg, radius = 2, length = 15)
Lip = bend(edge = edge(Plate.end, Plate.rect_side3), angle = 45deg, radius = 2, length = 10, gap = [5, 5], relief = [2, 3])
```

### unfold

`Flat = unfold(face = Plate.end, kFactor = 0.44, union = false)`

A bent sheet laid flat: a solid of its own, beside the sheet, and so in a body's braces it says `union = false`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `face` | a face | required | — | The flat face that stays where it is. The sheet is the solid it is on. |
| `kFactor` | plain number from 0 to 1 | `0.5` | — | How far through the thickness, from the inside of a bend, the line lies that neither stretches nor shrinks. Always written. |

```cadmium body
Outline = sketch(on = XY) {
  rect = rectangle(center = [0, 0], width = 40, height = 25)
}
Plate = sheet(Outline, thickness = 1.5)
Wall = bend(edge = edge(Plate.end, Plate.rect_side1), angle = 90deg, radius = 2, length = 15)
Flat = unfold(face = Plate.end, kFactor = 0.44, union = false)
```

## Imports and decals

### importStep

`Vendor = importStep("Imports/Vendor.step")`, `Other = importStep(sameFileAs = Vendor, piece = "Bracket")`, `Stored = importStep(text = "ISO-10303-21; …", replacing = true, madeFrom = [Sketch])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *path* (positional) | string: a path in the package | one of the three is required | — | The STEP file. Written where the import has a file in the package. |
| `sameFileAs` | name of an earlier `importStep` | | — | Another piece of the file that import read. |
| `text` | string | | — | The STEP text itself, where there is no package. |
| `replacing` | `true` | `false` | — | It stands in place of the body as it stands, and uses it up. |
| `piece` | string | the whole file | — | The one solid of the file it is. |
| `madeFrom` | list of sketches | none | — | What the feature it stands in for was made from. |

<!-- no example: a STEP file is too long to show -->

### importMesh

`Shell = importMesh("Imports/shell.stl")`, `Part = importMesh("Imports/part.obj", unit = in)`, `Stored = importMesh(data = "…", format = threemf)`

A file of triangles, an STL, an OBJ or a 3MF, as a solid of flat faces: the triangles that lie in one plane are one face, named `f1`, `f2`, … (`Shell.f1`). A mesh that is not closed is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *path* (positional) | string: a path in the package, ending `.stl`, `.obj` or `.3mf` | one of *path* and `data` is required | — | The file. Written where the import has a file in the package. |
| `data` | string: the file in base64 | | — | Written in place of *path* where there is no package. |
| `format` | bare word: `stl`, `obj`, `threemf` | required with `data` | — | What the data is. Written with `data`. |
| `unit` | bare word: `mm`, `cm`, `m`, `in`, `ft`, `yd` | an STL's or an OBJ's: the document's unit; a 3MF's: its own | — | The unit the file's numbers are in. |

```cadmium package=reference-mesh
Roof = importMesh("Imports/Roof.obj")
```

```obj package=reference-mesh file=Imports/Roof.obj
v -10 -10 0
v 10 -10 0
v 10 10 0
v -10 10 0
v 0 0 12
f 1 4 3 2
f 1 2 5
f 2 3 5
f 3 4 5
f 4 1 5
```

### decal

`decal(face = Lid.top, image = "Decals/logo.png", width = 40, offset = [0, 5], rotation = 90deg, opacity = 0.8)`

A picture on a face, to look at; no solid.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *solid* (positional) | a solid | the body as it stands | — | What it is on. Written unless it is the body as it stands. |
| `face` | a face | required | — | The face, flat or cylindrical. |
| `image` | string: a path in the package | one of `image` and `data` is required | — | The picture, a PNG or a JPEG. |
| `data` | string: the picture in base64 | | — | Written in place of `image` where there is no package. |
| `width` | length, more than 0 | `20` | length | How wide it is; its height follows from the picture. Always written. |
| `offset` | `[across, up]` | `[0, 0]` | length | Where its middle is from the middle of the face. |
| `rotation` | angle | `0deg` | deg | Counterclockwise as the face is looked at. |
| `opacity` | plain number from 0 to 1 | `1` | — | The picture's opacity. Here `opacity` is the picture's, not the body's. |

<!-- no example: see Decals on the Features page -->

## Fasteners

### fastener

`Screw = fastener("ISO4762", size = "M6", length = 20, on = Plate, seat = edge(Hole1.e0, Plate.end))`

A screw, nut, washer or pin from the standards' tables.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *standard* (positional) | string, FreeCAD's name for it: `"ISO4762"` | required | — | Its standard. |
| `size` | string: `"M6"` | required | — | Its size, one of the standard's. |
| `length` | length; an inch screw's in inches, `0.75in` | required for a screw | length | Its nominal length. Not written for a nut or a washer. |
| `modeledThread` | `true` | `false` | — | The thread is modeled. |
| `leftHanded` | `true` | `false` | — | A left-hand thread. |
| `on` | a solid | none | — | The solid whose edge it sits on. Written with `seat`. |
| `seat` | `edge(…)` | none | — | The round edge it sits on. |
| `offset` | length | `0` | length | With a seat: how far out of the hole it stands. |
| `flipped` | `true` | `false` | — | With a seat: turned round, to go in from the other side. |
| `turn` | angle | `0deg` | deg | With a seat: how far it is turned about its axis. |
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where it stands; with a seat, where it last was, which tells the edge from others of the same name. |
| `axis` | `[x, y, z]` | unturned | — | Written with `angle`, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned. |

```cadmium
Bolt = fastener("ISO4762", size = "M6", length = 20, modeledThread = true)
Nut = fastener("ISO4032", size = "M6", position = [20, 0, 0])
Washer = fastener("ISO7089", size = "M6", position = [40, 0, 0])
```

### fasten

`fasten(Hole1, head = hex, length = 30, washer = true, nut = { washer = true, lockWasher = true })`

A screw in every hole a `hole` drilled, sized by the holes, with what goes with it. What it places is measured, all of it, by its name in the values: `mass of Screws`. A name is said there as Calcium can read it: `Screws 2` is `Screws2`, and a label `M3×8` is `M3_8`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *hole* (positional) | a `hole` feature | required | — | The holes. |
| `head` | bare word: `socket`, `lowHead`, `cheese`, `pan`, `button`, `countersunk`, `raisedCountersunk`, `hex`, `flange` | `socket` | — | The screw's head, which says its standard. Not with `standard`. |
| `drive` | bare word: `hex`, `torx`, `phillips`, `slot`, `none` | the head's usual one | — | What turns it. Not with `standard`. |
| `standard` | string | the one `head` and `drive` say | — | Its standard, written in place of `head` and `drive` where they cannot say it. |
| `length` | length; an inch screw's in inches, `0.75in` | required for a screw | length | Its nominal length. |
| `washer` | `true`, or a washer's standard as a string | `false` | — | A plain washer under the head: `true` for the usual one. |
| `lockWasher` | `true` | `false` | — | A split lock washer under the head. |
| `offset` | length | `0` | length | How far above where its head would bear it stands. |
| `nut` | `true`, a nut's standard as a string, or `{ standard = "…", washer = true or "…", lockWasher = true, depth = … }` | none | `depth`: length | A nut on the far side of a hole right through: `true` for the usual one, and the braces where it has something under it or says its `depth`. Refused on a blind or a tapped hole. `depth` is how far along the hole from its mouth the first of them bears. |
| `modeledThread` | `true` | `false` | — | The thread is modeled. |
| `leftHanded` | `true` | `false` | — | A left-hand thread. |

```cadmium
Base = body(material = "aluminum") {
  Plate = box(length = 50, width = 24, height = 10)
  Spots = sketch(on = Plate.end) {
    e0 = point(at = [var -14, var 0])
    e1 = point(at = [var 14, var 0])
  }
  Clear = hole(Spots, extent = throughAll, clearance = { size = "M6x1" })
}
Bolts = fasten(Base.Clear, head = hex, length = 25, washer = true, nut = { washer = true })
```

## Mates

### mateTouching, mateFlush, mateCoaxial, mateInserted, mateTangent, matePoint, mateParallel

`mateTouching([Lid.Pad.start, Base.Pad.end], gap = 0.5)`, `mateFlush([Lid.Pad.e1, Base.Pad.e1], offset = 2)`, `mateCoaxial([Pin.side, Base.Hole1.e0], flipped = false)`

One component held to another by something of each. What is held comes first, then what it is held to.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *ends* (positional) | `[held, target]`, each a face, `edge(…)`, `vertex(…)`, a datum, an origin plane, axis or point (`XY` … `ORIGIN`), `origin(Thing, XY)` or `through(Instance, …)` | required | — | What is held and what it is held to. |
| `gap` | length | `0` | length | `mateTouching` and `mateInserted`: the gap between the faces. |
| `offset` | length | `0` | length | `mateFlush`: how far one face is off level with the other. |
| `flipped` | `true` or `false` | not yet settled | — | `mateCoaxial`, `mateInserted`, `mateTangent`, `mateParallel`: whether its direction runs against the other's. Written, either way, once it has been settled. |

| Statement | Holds |
|---|---|
| `mateTouching` | Two flat faces together, face to face. |
| `mateFlush` | Two flat faces level, facing the same way. |
| `mateCoaxial` | Two axes in line. |
| `mateInserted` | Two round edges: axes in line and their planes together. |
| `mateTangent` | A round face or edge against a flat one. |
| `matePoint` | A point on a point, an axis or a plane. |
| `mateParallel` | Two directions the same. |

```cadmium
Stack = part() {
  Base = body(material = "aluminum") {
    Pad = box(length = 40, width = 30, height = 8)
  }
  Lid = body(position = [50, 20, 30], color = "#4a7fd0") {
    Pad = box(length = 24, width = 30, height = 4)
  }
  Anchored = anchored(Base)
  Seat = mateTouching([Lid.Pad.start, Base.Pad.end], gap = 1)
  Level = mateFlush([Lid.Pad.v_min, Base.Pad.v_min])
}
```

### mateDistance, mateAngle

`mateDistance([Lid.Pad.start, Base.Pad.end], distance = 5)`, `mateAngle([Lid.Pad.e1, Base.Pad.e1], angle = 30deg)`

Two components kept so far apart, or at such an angle. Neither puts one on the other.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *ends* (positional) | `[held, target]`, each a mate end | required | — | What is held and what it is held to. For `mateDistance`: two flat faces or planes, a face and an axis or a point, two axes, two points, or a point and an axis. For `mateAngle`: two faces, or two edges or axes. |
| `distance` | length | `0` | length | `mateDistance`: how far apart. |
| `angle` | angle | `0deg` | deg | `mateAngle`: the angle between the two. |
| `flipped` | `true` or `false` | not yet settled | — | Which side it is on, or which way round. |

```cadmium
Stack = part() {
  Base = body(material = "aluminum") {
    Pad = box(length = 40, width = 30, height = 8)
  }
  Lid = body(position = [50, 20, 30], color = "#4a7fd0") {
    Pad = box(length = 24, width = 30, height = 4)
  }
  Anchored = anchored(Base)
  Above = mateDistance([Lid.Pad.start, Base.Pad.end], distance = 5)
  Turned = mateAngle([Lid.Pad.v_min, Base.Pad.v_min], angle = 30deg)
}
```

### mateWidth

`mateWidth([[Tab.Pad.e1, Tab.Pad.e3], [Slot.Pad.e1, Slot.Pad.e3]])`

One component centered between two flat faces of another that run alongside each other.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *ends* (positional) | `[held, [one face, the other]]`, where `held` is two flat faces of the component held, `[one, the other]`, or one round face, round edge or center of it | required | — | What is centered, and the two faces it is centered between. |
| `offset` | length | `0` | length | How far off the middle. |
| `flipped` | `true` or `false` | not yet settled | — | Which way round it is held. |

```cadmium
Fit = part() {
  Frame = body(material = "aluminum") {
    Pad = box(length = 40, width = 30, height = 8)
  }
  Tab = body(position = [50, 20, 30], color = "#d9743d") {
    Pad = box(length = 10, width = 12, height = 8)
  }
  Anchored = anchored(Frame)
  Seat = mateTouching([Tab.Pad.start, Frame.Pad.end])
  Middle = mateWidth([[Tab.Pad.u_min, Tab.Pad.u_max], [Frame.Pad.u_min, Frame.Pad.u_max]])
}
```

### mateSymmetric

`mateSymmetric([Left.Pad.e1, Right.Pad.e1], about = YZ)`

Two components the mirror image of each other in a plane.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *ends* (positional) | `[held, target]`, two of a kind: flat faces, axes, round edges or points | required | — | One of each of the two components. |
| `about` | a flat face, a datum plane or an origin plane, as a mate end | required | — | The plane they are mirrored in. |
| `flipped` | `true` or `false` | not yet settled | — | Which way round the first is held. |

```cadmium
Pair = part() {
  Left = body(position = [-30, 0, 0], material = "aluminum") {
    Pad = box(length = 20, width = 30, height = 8)
  }
  Right = body(position = [45, 10, 5], color = "#4a7fd0") {
    Pad = box(length = 20, width = 30, height = 8)
  }
  Anchored = anchored(Left)
  Mirrored = mateSymmetric([Right.Pad.u_max, Left.Pad.u_min], about = YZ)
}
```

### mateLocked

`mateLocked([Lid, Base], position = [0, 0, 6])`

Two components kept as they stand to each other, so that they move as one.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *ends* (positional) | `[component, component]`, each a body or a part | required | — | The two components. |
| `position` | `[x, y, z]` | as they stand | length | Where the first stands, in the second's coordinates. |
| `axis` | `[x, y, z]` | unturned | — | The direction the first is turned about, in the second's coordinates. Written with `angle`. |
| `angle` | angle | `0deg` | deg | How far it is turned about `axis`. |

```cadmium
Stack = part() {
  Base = body(material = "aluminum") {
    Pad = box(length = 40, width = 30, height = 8)
  }
  Lid = body(position = [0, 0, 6], color = "#4a7fd0") {
    Pad = box(length = 24, width = 30, height = 4)
  }
  Locked = mateLocked([Lid, Base], position = [0, 0, 6])
}
```

### origin, through

`origin(Lid, XY)`, `through(Instance1, Base.end)`

The two ends of a mate that are not a face, an edge, a corner or a datum.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *component* (positional, of `origin`) | a feature or part | required | — | Whose origin. |
| *which* (positional, second, of `origin`) | `XY`, `XZ`, `YZ`, `X`, `Y`, `Z`, `ORIGIN` | required | — | Which of its origin planes, axes or point. |
| *instance* (positional, of `through`) | an instance | required | — | The instance through which it is seen. |
| *what* (positional, second, of `through`) | a mate end | required | — | What of the component the instance shows. |

```cadmium
Bench = part() {
  Post = body(material = "steel") {
    Rod = cylinder(radius = 4, height = 40)
  }
  Collar = body(position = [30, 10, 0], color = "#d9743d") {
    Ring = cylinder(radius = 9, height = 6)
    Bore = cylinder(radius = 4, height = 6, union = false)
    Bored = cut(Bore)
  }
  Anchored = anchored(Post)
  Axis = mateCoaxial([origin(Collar.Ring, Z), Z], flipped = false)
}
```

### anchored

`anchored(Base)`

One component kept where it stands: no mate moves it and no hand drags it.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *component* (positional) | a body by its name, or a feature | required | — | What is kept where it stands. |

```cadmium
Slide = part() {
  Rail = body(material = "steel") {
    Bar = box(length = 80, width = 10, height = 6)
  }
  Truck = body(position = [10, 0, 20], color = "#4fae62") {
    Block = box(length = 20, width = 10, height = 8)
  }
  Fixed = anchored(Rail)
  Seat = mateTouching([Truck.Block.start, Rail.Bar.end])
  Side = mateFlush([Truck.Block.v_min, Rail.Bar.v_min])
}
```

## Optics

### lightSource

`Source = lightSource(shape = point, halfAngle = 10deg, rays = 127, wavelength = 587.6, position = [0, 0, -50])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `shape` | bare word: `point`, `beam`, `bar` | `point` | — | A point that spreads evenly in a round cone, a parallel beam, or a bar: the stripe a laser diode shines from. Always written. |
| `halfAngle` | angle, or the bare word `fill` | `10deg` | deg | A point source: half the angle of its cone. `fill` is as wide as the first `lens` on its axis. Written for a point source. |
| `radius` | length | `5` | length | A beam: its radius. Written for a beam. |
| `fastAngle` | angle, 0 to 120° | `30deg` | deg | A bar: how wide its light is across its fast axis, its own X. The full width at half the maximum, as a datasheet gives a far field. Written for a bar, refused on another shape. |
| `slowAngle` | angle, 0 to 120° | `8deg` | deg | A bar: the same across its slow axis, its own Y. Written for a bar, refused on another shape. |
| `slowOrder` | number, 2 to 20 | `4` | — | A bar: how flat-topped its light is across its slow axis, the order of a super-Gaussian. `2` is the Gaussian of a single mode, `4` is usual of a wide stripe shining in many modes, and `20` is nearly a top hat. Refused on another shape. |
| `stripe` | length, 0 or more | `0` | length | A bar: how wide the stripe its light leaves is, along its slow axis. 0 is a point. Refused on another shape. |
| `emitters` | whole number, 1 to 1000 | `1` | — | A bar: how many stripes stand in a row along its slow axis, about its middle. They share the rays. Refused on another shape. |
| `pitch` | length, 0 or more | `0.5` | length | A bar: from the middle of one stripe to the middle of the next. Written with `emitters`, and refused without it. |
| `rays` | whole number, 1 or more | `127` | — | How many rays are traced at each wavelength, at least: a pattern sends as many as fill it. Always written. |
| `pattern` | bare word: `regular`, `even`, `random` | `regular` | — | How the rays are spread through the light. `regular`: rings of 6, 12, 18… about the middle, or a bar's grid. `even`: scattered with neither gaps nor clumps, a bar's in fours that mirror one another. `random`: each by chance. |
| `seed` | whole number, 1 or more | `1` | — | Which random pattern: the same number always gives the same rays. Refused unless `pattern = random`. |
| `wavelength` | number more than 0, or a list of them | `587.6` | nm | Its wavelength, or wavelengths. Always written. |
| `surroundingIndex` | plain number | `1` | — | The refractive index of what it shines through. |
| `position` | `[x, y, z]` | `[0, 0, 0]` | length | Where it stands. |
| `axis` | `[x, y, z]` | unturned | — | What `angle` turns it about. Refused without `angle`; written with it, only where it is turned. |
| `angle` | angle | `0deg` | deg | How far it is turned. |

```cadmium
Lamp = lightSource(shape = beam, radius = 8, rays = 37, wavelength = 587.6, position = [0, 0, -30])
Glass = lens(front = 51.5, back = -51.5, thickness = 5.3, diameter = 25.4, material = "glass")
Screen = detector(width = 20, height = 20, position = [0, 0, 40])
```

Every ray of a source carries as much light as any other, whichever the pattern, and a document always sends the same ones. A bar's are spread as a Gaussian in angle across its fast axis, flatter-topped across its slow one, and evenly along each stripe. `halfAngle` and `radius` are refused on it.

```cadmium
Diode = lightSource(shape = bar, fastAngle = 30deg, slowAngle = 8deg, stripe = 0.105, rays = 2000, pattern = even, wavelength = 976)
Row = lightSource(shape = bar, fastAngle = 35deg, slowAngle = 9deg, stripe = 0.1, emitters = 19, pitch = 0.5, rays = 1900, wavelength = 940, position = [0, 30, 0])
Glass = cylinderLens(back = -2.07, thickness = 3.56, height = 4, length = 6, material = "glass", position = [0, 0, 1.43])
Screen = detector(width = 12, height = 12, position = [0, 0, 20])
```

### lens

`L1 = lens(front = 51.5, back = -51.5, thickness = 5.3, diameter = 25.4, position = [0, 0, 20])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `front` | length | `51.5` | length | Radius of its front surface: positive with its center ahead, 0 for flat. Always written. |
| `back` | length | `-51.5` | length | Radius of its back surface, the same way. Always written. |
| `frontConic`, `backConic` | plain number | `0` | — | Conic constant k of the surface: 0 a sphere, −1 a paraboloid, less a hyperboloid. |
| `frontAspheric`, `backAspheric` | list of at most 7 plain numbers | none | mm | What h⁴, h⁶, h⁸ and on to h¹⁶ are times, h in millimeters whatever the document's unit. |
| `thickness` | length | `5.3` | length | Along its axis. Always written. |
| `diameter` | length | `25.4` | length | Always written. |
| `position`, `axis`, `angle` | as on `lightSource` | | | Where it stands. |

```cadmium
Glass = lens(front = 30, back = -30, thickness = 8, diameter = 25.4, material = "glass")
```

A surface stands z = h²/R / (1 + √(1 − (1 + k)h²/R²)) + A₄h⁴ + A₆h⁶ + … ahead of its vertex at the height h from the axis, as data sheets give it. Turned round, a surface has its radius and every A with the other sign, and the same k.

```cadmium
Glass = lens(front = 2.725382, frontConic = -0.542123, frontAspheric = [-2.07771e-5, -0.000137393, 2.029328e-5, -2.961194e-6], back = 0, thickness = 3.2, diameter = 5, material = "D-ZK3")
```

### cylinderLens

`C1 = cylinderLens(back = -20, thickness = 4, height = 10, length = 12, position = [0, 0, 20])`

A lens curved one way only, which focuses light to a line. `back = -20` is plano-convex and `back = 20` plano-concave, the flat face to the light; `front = 20` and `front = -20` are the same turned round.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `front` | length | `0`, flat | length | Radius of its front surface, positive with its center ahead, as on `lens`. |
| `back` | length | `0`, flat | length | Radius of its back surface, the same way. |
| `frontConic`, `backConic`, `frontAspheric`, `backAspheric` | as on `lens` | | | For a curve that is not a circle, h across it from the middle. |
| `thickness` | length | `4` | length | Along the light, through the middle. Always written. |
| `height` | length | `10` | length | Across the curve. Always written. |
| `length` | length | `12` | length | Along the cylinder. Always written. |
| `along` | bare word: `X`, `Y` | `Y` | — | Which of its own axes the cylinder runs along. It bends light across the other: along `Y`, the fast axis of a bar turned as it is; along `X`, the slow axis. |
| `position`, `axis`, `angle` | as on `lightSource` | | | Where the middle of its front face stands. |

```cadmium
Lamp = lightSource(shape = beam, radius = 4, rays = 61, wavelength = 587.6, position = [0, 0, -20])
Glass = cylinderLens(back = -20, thickness = 4, height = 10, length = 12, material = "glass")
Screen = detector(width = 12, height = 12, position = [0, 0, 42])
```

### detector

`Screen = detector(width = 20, height = 20, focus = follow, position = [0, 0, 100])`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `width` | length | `20` | length | Always written. |
| `height` | length | `20` | length | Always written. |
| `focus` | bare word: `follow` | stays where placed | — | It moves to where the rays come to a focus. |
| `position`, `axis`, `angle` | as on `lightSource` | | | Where it stands. |

```cadmium
Lamp = lightSource(shape = beam, radius = 8, rays = 37, wavelength = 587.6, position = [0, 0, -30])
Glass = lens(front = 40, back = -40, thickness = 6, diameter = 25.4, material = "glass")
Screen = detector(width = 16, height = 16, focus = follow, position = [0, 0, 30])
```

## Studies

A study is a statement of its own, and a file of its own in `Studies/`. What it is solved with is written in its braces: a thermal study's `heat`; a stress study's `fixture`, `load` and `contact`; a modes, shock or vibration study's `fixture`. Anything else in its braces is refused, and so is a `heat`, `fixture`, `load` or `contact` outside a study's braces. A drop study has no braces.

### Study camera arguments

`azimuth = 30deg, elevation = 20deg, roll = 5deg, zoom = 1.4, target = [0, 0, 10], fitRadius = 60, orthographic = true, section = { normal = [0, 1, 0], offset = 12.5 }`

How a study's results are looked at, kept with the study. Written after the study's own arguments, only where it has a view of its own.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `azimuth` | angle | required if any camera argument is given | deg | Where the camera stands round the model. Always written with a view. |
| `elevation` | angle | required if any camera argument is given | deg | How high it stands. Always written with a view. |
| `roll` | angle | `0deg` | deg | How far it is turned about its line of sight. |
| `zoom` | plain number above 0 | `1` | — | A multiple of the distance the parts fill the view at. |
| `target` | `[x, y, z]`, lengths | the middle of the parts | length | What the camera looks at. |
| `fitRadius` | length | the model's own | length | The radius `zoom` is a multiple of. |
| `orthographic` | `true` or `false` | `false`: perspective | — | Drawn in orthographic projection. Written only as `true`. |
| `section` | `{ normal = [x, y, z], offset = d }` | none | `offset`: length | Where the model is cut open: `normal` the way the plane faces, toward what is cut away, not `[0, 0, 0]`; `offset` how far from the origin it stands along it. |

```cadmium package=reference-camera
Bracket = body(material = "aluminum") {
  Plate = box(length = 40, width = 30, height = 5)
}
```

```cadmium package=reference-camera file=Studies/Heat.cadmium
@cadmium(version = 1)

Heat = thermal(medium = "air", ambient = 25, boundary = surfaces, film = 8, resolution = 32, azimuth = 30deg, elevation = 20deg, zoom = 1.4) {
  heat(Bracket, power = 2)
}
```

### thermal

`Heat = thermal(of = [Housing], medium = "air", ambient = 25, boundary = surfaces, film = 8, resolution = 128) { … }`

A study of where heat goes.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list of bodies, parts or instances | every part | — | The parts it is of. |
| `medium` | string: `"air"`, `"water"`, `"vacuum"` | `"air"` | — | What fills the space between the parts. Quoted, as a material is. Always written. |
| `ambient` | number | `25` | °C | The temperature of the surroundings. Always written. |
| `boundary` | bare word: `surfaces`, `convection`, `fixed`, `insulated` | `convection` | — | What the outside of the studied space is to heat. Always written. |
| `film` | number, 0 or more | `10` | W/(m²·K) | The film coefficient. Written where the boundary convects (`surfaces`, `convection`). |
| `margin` | length, 0 or more | `20` | length | How far past the parts the studied space goes. Written unless the boundary is `surfaces`. |
| `resolution` | whole number, 8 to 256 | `128` | — | How many cells the longest side of the space is cut into. Always written. |
| `contactResistance` | number, 0 or more | `0` | m²·K/W | The resistance where two parts touch; 0 is a perfect joint. |
| `radiation` | `true` | `false` | — | The parts radiate, to the surroundings and to each other. |
| `slice` | bare word: `YZ`, `XZ`, `XY` | none | — | The plane a slice through the temperatures is drawn in. Written with `offset`. |
| `offset` | length | `0` | length | How far the slice is from the origin, along its plane's normal. |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-thermal
Sink = body(material = "aluminum") {
  Plate = box(length = 40, width = 30, height = 5)
}
Chip = body(material = "silicon", position = [0, 0, 3.5]) {
  Die = box(length = 10, width = 10, height = 2)
}
```

```cadmium package=reference-thermal file=Studies/Heat.cadmium
@cadmium(version = 1)

Heat = thermal(of = [Sink, Chip], medium = "air", ambient = 25, boundary = surfaces, film = 8, resolution = 64) {
  heat(Chip, power = 3)
}
```

### heat

`heat(Board, faces = [Board.top], power = 2.5)`

In a `thermal` study's braces: heat put into, or taken out of, parts.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *part* (positional, one or more) | a body, part or instance | required | — | What it is on. |
| `faces` | list of faces | the part whole | — | Written after a part: only these faces of it. |
| `power` | number | one of `power`, `temperature` and `film` is required | W | Made evenly through it or spread over its faces; negative takes heat away. |
| `temperature` | number | | °C | Held at this. |
| `film` | number, 0 or more | | W/(m²·K) | What its surfaces lose to the air beside them, in place of the study's. |

```cadmium package=reference-heat
Bar = body(material = "copper") {
  Rod = box(length = 60, width = 8, height = 8)
}
```

```cadmium package=reference-heat file=Studies/Heat.cadmium
@cadmium(version = 1)

Heat = thermal(medium = "vacuum", ambient = 25, boundary = insulated, margin = 5, resolution = 64) {
  heat(Bar, faces = [Bar.Rod.u_min], temperature = 100)
  heat(Bar, faces = [Bar.Rod.u_max], power = -5)
}
```

### stress

`Stress = stress(of = [Bracket], resolution = 96, acceleration = [0, 0, -9.81], show = safety) { … }`

A linear static study of the parts as they stand.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list of bodies, parts or instances | every part | — | The parts it is of. |
| `resolution` | whole number, 16 to 256 | `96` | — | How many cells the longest side of the parts is cut into. Always written. |
| `acceleration` | `[x, y, z]` | `[0, 0, 0]` | m/s² | What every part is pulled by: gravity, say. A stress study's only. |
| `show` | bare word: `vonMises`, `maxPrincipal`, `minPrincipal`, `displacement`, `dx`, `dy`, `dz`, `safety` | `vonMises` | — | What the parts are colored by. |
| `exaggeration` | plain number, 0 or more | the largest a twentieth of the parts' size | — | How many times its real size the displacement is drawn. |
| `deformed` | `false` | `true` | — | Whether the parts are drawn where the loads move them. Written only as `false`. |
| `markYield` | `false` | `true` | — | Whether where a part is past its yield is marked. Written only as `false`. |
| `safetyFactor` | plain number, 1 or more | `1` | — | The factor of safety the parts are to keep. |
| `ghost` | `false` | `true` | — | Whether the parts are also drawn faint where they were. Written only as `false`. |
| `isosurface` | `true` | `false` | — | The parts drawn see-through, with what is at the worst end solid inside them. |
| `highest` | plain number from 0.001 to 1 | `0.1` | — | How much of the parts, by share, is shown as at the worst end. |
| `contact` | bare word: `bonded`, `frictionless`, `noTension` | `bonded` | — | How parts that touch hold each other, where no `contact` in its braces says otherwise. |
| `temperatures` | name of a `thermal` study | none | — | The heat study whose temperatures warm the parts. |
| `stressFreeAt` | number | the heat study's ambient | °C | Where the parts are free of stress. |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-stress
Shelf = body(material = "steel") {
  Plate = box(length = 60, width = 30, height = 4)
}
```

```cadmium package=reference-stress file=Studies/Stress.cadmium
@cadmium(version = 1)

Stress = stress(resolution = 64, acceleration = [0, 0, -9.81], show = displacement) {
  fixture(Shelf, faces = [Shelf.Plate.u_min])
  load(Shelf, faces = [Shelf.Plate.end], force = [0, 0, -50])
}
```

### modes

`Ringing = modes(of = [Frame], resolution = 48, modeCount = 12, mode = 2) { … }`

How the parts ring.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list | every part | — | As on `stress`. |
| `resolution` | whole number, 16 to 256 | `48` | — | Always written. |
| `modeCount` | whole number, 1 to 60 | `10` | — | How many modes are found. |
| `mode` | whole number, 1 or more | `1` | — | The mode shown. |
| `damping` | plain number from 0 to 0.5 | `0.02` | share of critical | Damping added to each mode. |
| `temperature` | number, -273.15 to 1000 | `20` | °C | How warm the parts are as they ring. |
| `animates` | `false` | `true` | — | Whether the mode is drawn swinging. Written only as `false`. |
| `show` | bare word: `displacement`, `dx`, `dy`, `dz`, `vonMises` | `displacement` | — | What the parts are colored by. |
| `exaggeration`, `deformed`, `markYield`, `safetyFactor`, `ghost`, `isosurface`, `highest` | as on `stress` | | | |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-modes
Fork = body(material = "stainless steel") {
  Bar = box(length = 80, width = 10, height = 3)
}
```

```cadmium package=reference-modes file=Studies/Modes.cadmium
@cadmium(version = 1)

Ringing = modes(resolution = 48, modeCount = 6, mode = 2) {
  fixture(Fork, faces = [Fork.Bar.u_min])
}
```

### shock

`Bump = shock(resolution = 48, direction = [0, 0, 1], pulse = haversine, peak = 30, duration = 6)`, `shock(spectrum = [[10, 5], [100, 50], [1000, 50]])`

What a shock to the base does to the parts.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list | every part | — | As on `stress`. |
| `resolution` | whole number, 16 to 256 | `48` | — | Always written. |
| `modeCount` | whole number, 1 to 60 | `10` | — | How many modes it is worked out by. |
| `direction` | `[x, y, z]` | `[0, 0, 1]` | — | The way the base moves. |
| `damping` | plain number from 0 to 0.5 | `0.02` | share of critical | Damping added to each mode. |
| `temperature` | number, -273.15 to 1000 | `20` | °C | How warm the parts are. |
| `pulse` | bare word: `halfSine`, `haversine`, `sawtooth`, `trapezoid`, `square` | `halfSine` | — | The pulse's shape. Not written with `spectrum`. |
| `peak` | plain number | `50` | g, with no unit written | The pulse's peak. Always written without `spectrum`. |
| `duration` | number, 0.001 or more | `11` | ms | How long the pulse lasts. Always written without `spectrum`. |
| `spectrum` | list of `[Hz, g]` pairs, rising in Hz | none | Hz, g | A shock response spectrum to work from in place of a pulse. |
| `time` | number, 0 or more | the moment the stress is greatest | ms | The moment shown. |
| `animates` | `false` | `true` | — | Written only as `false`. |
| `show` | bare word: `peak`, `vonMises`, `maxPrincipal`, `minPrincipal`, `displacement`, `dx`, `dy`, `dz`, `acceleration`, `safety` | `peak` | — | What the parts are colored by. |
| `exaggeration`, `deformed`, `markYield`, `safetyFactor`, `ghost`, `isosurface`, `highest` | as on `stress` | | | |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-shock
Mast = body(material = "aluminum") {
  Post = cylinder(radius = 4, height = 60)
}
```

```cadmium package=reference-shock file=Studies/Shock.cadmium
@cadmium(version = 1)

Bump = shock(resolution = 48, direction = [1, 0, 0], pulse = haversine, peak = 30, duration = 6) {
  fixture(Mast, faces = [Mast.Post.start])
}
```

### vibration

`Shaken = vibration(resolution = 48, direction = [1, 0, 0], psd = [[20, 0.01], [80, 0.04], [350, 0.04], [2000, 0.007]])`

What random vibration of the base does to the parts.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list | every part | — | As on `stress`. |
| `resolution` | whole number, 16 to 256 | `48` | — | Always written. |
| `modeCount` | whole number, 1 to 60 | `10` | — | How many modes it is worked out by. |
| `direction` | `[x, y, z]` | `[0, 0, 1]` | — | The way the base moves. |
| `damping` | plain number from 0 to 0.5 | `0.02` | share of critical | Damping added to each mode. |
| `temperature` | number, -273.15 to 1000 | `20` | °C | How warm the parts are. |
| `psd` | list of `[Hz, g²/Hz]` pairs, rising in Hz | `[[20, 0.01], [80, 0.04], [350, 0.04], [2000, 0.007]]` | Hz, g²/Hz | The base's acceleration spectral density. |
| `show` | bare word: `peak`, `displacement`, `dx`, `dy`, `dz`, `acceleration`, `safety` | `peak` | — | What the parts are colored by. |
| `exaggeration`, `deformed`, `markYield`, `safetyFactor`, `ghost`, `isosurface`, `highest` | as on `stress` | | | |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-vibration
Mast = body(material = "aluminum") {
  Post = cylinder(radius = 4, height = 60)
}
```

```cadmium package=reference-vibration file=Studies/Vibration.cadmium
@cadmium(version = 1)

Shaken = vibration(resolution = 48, direction = [1, 0, 0], psd = [[20, 0.01], [80, 0.04], [350, 0.04], [2000, 0.007]]) {
  fixture(Mast, faces = [Mast.Post.start])
}
```

### drop

`Fall = drop(resolution = 48, height = 1000, down = [0, -1, 0])`

What a fall onto a hard floor does to the parts. It has no braces.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list | every part | — | As on `stress`. |
| `resolution` | whole number, 16 to 256 | `48` | — | Always written. |
| `height` | length, 0 or more | `1000` | length | How far the parts fall. Always written. |
| `down` | `[x, y, z]` | `[0, 0, -1]` | — | The way they fall. |
| `time` | number, 0 or more | the moment the stress is greatest | ms | The moment shown. |
| `animates` | `false` | `true` | — | Written only as `false`. |
| `show` | bare word: `peak`, `vonMises`, `maxPrincipal`, `minPrincipal`, `displacement`, `dx`, `dy`, `dz`, `safety` | `peak` | — | What the parts are colored by. |
| `exaggeration`, `deformed`, `markYield`, `safetyFactor`, `ghost`, `isosurface`, `highest` | as on `stress` | | | |
| camera arguments | see [Study camera arguments](#study-camera-arguments) | none | | |

```cadmium package=reference-drop
Case = body(material = "ABS") {
  Block = box(length = 40, width = 24, height = 12)
  Hollow = shell(thickness = 2, faces = [Block.end])
}
```

```cadmium package=reference-drop file=Studies/Drop.cadmium
@cadmium(version = 1)

Fall = drop(resolution = 48, height = 1000, down = [0, 0, -1])
```

### fixture

`fixture(Bracket, faces = [Plate.start], kind = roller)`

In a `stress`, `modes`, `shock` or `vibration` study's braces: parts held still.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *part* (positional, one or more) | a body, part or instance | required | — | What it holds. |
| `faces` | list of faces | the part whole | — | Written after a part: only these faces of it. |
| `kind` | bare word: `fixed`, `roller` | `fixed` | — | `roller` holds only square to a flat face, which slides in its own plane: a frictionless floor, or a plane of symmetry. |

```cadmium package=reference-fixture
Beam = body(material = "steel") {
  Bar = box(length = 80, width = 10, height = 6)
}
```

```cadmium package=reference-fixture file=Studies/Stress.cadmium
@cadmium(version = 1)

Stress = stress(resolution = 64) {
  fixture(Beam, faces = [Beam.Bar.u_min])
  fixture(Beam, faces = [Beam.Bar.start], kind = roller)
  load(Beam, faces = [Beam.Bar.u_max], force = [1000, 0, 0])
}
```

### load

`load(Bracket, faces = [Arm.end], force = [0, 0, -100])`, `load(Tank, faces = [Tank.inner], pressure = 0.2)`

In a `stress` study's braces: what is put on parts.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *part* (positional, one or more) | a body, part or instance | required | — | What it is on. |
| `faces` | list of faces | the part whole | — | Written after a part: only these faces of it. |
| `force` | `[x, y, z]` | one of `force` and `pressure` is required | N | All told, spread evenly over the faces' area. |
| `pressure` | number | | MPa | Pushing into each face along its normal; negative pulls. |

```cadmium package=reference-load
Tank = body(material = "stainless steel") {
  Can = cylinder(radius = 15, height = 40)
  Hollow = shell(thickness = 2, faces = [])
}
```

```cadmium package=reference-load file=Studies/Stress.cadmium
@cadmium(version = 1)

Stress = stress(resolution = 64) {
  fixture(Tank, faces = [Tank.Can.start])
  load(Tank, faces = [Tank.Can.end], pressure = 0.2)
}
```

### contact

`contact(Window, Holder, kind = frictionless)`

In a `stress` study's braces: how two parts that touch hold each other.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *parts* (positional, two) | bodies, parts or instances | required | — | The two parts. |
| `kind` | bare word: `bonded`, `frictionless`, `noTension` | `bonded` | — | Frictionless: they bear and slide, and come apart when pulled. No tension: they hold when pressed, and come apart when pulled. |

```cadmium package=reference-contact
Table = body(material = "steel") {
  Slab = box(length = 40, width = 40, height = 6)
}
Block = body(material = "nylon", position = [0, 0, 8]) {
  Cube = box(length = 10, width = 10, height = 10)
}
```

```cadmium package=reference-contact file=Studies/Stress.cadmium
@cadmium(version = 1)

Stress = stress(resolution = 64) {
  fixture(Table, faces = [Table.Slab.start])
  load(Block, faces = [Block.Cube.end], force = [0, 0, -200])
  contact(Block, Table, kind = frictionless)
}
```

## Drawings

A drawing is written in a file of its own in `Drawings/`, unless it was read from another file.

### drawing

`Sheet = drawing(of = [Bracket, Screw], size = A2, scale = "1:2", projection = third, title = "Bracket") { … }`

In its braces: its views, then its breaks, then its dimensions, then its notes.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | list of bodies, parts or features | everything in the document | — | What it draws. A body by its name, as it ends up; a part, for everything in it. |
| `size` | bare word: `A4`, `A3`, `A2`, `A1`, `A0`, `A`, `B`, `C`, `D`, `E` | `A3` | — | The sheet: ISO sizes, or ANSI's lettered ones. |
| `portrait` | `true` | `false` | — | The sheet stands upright. |
| `scale` | string: `"1:2"`, `"4:1"`; one that is no ratio of whole numbers as a number, `"0.4"` | the largest standard scale its views fit at | — | Its scale, where it was chosen. |
| `projection` | bare word: `first`, `third` | `first` on an ISO sheet, `third` on an ANSI one | — | The angle of projection. |
| `orientation` | `[[x, y, z], [x, y, z]]` | `[[1, 0, 0], [0, 0, 1]]` | — | Which of the model's directions the Front view shows to the right, and which up. |
| `hiddenLines` | `true` or `false` | `true` | — | Whether hidden lines are drawn. Written only as `false`. |
| `decals` | `true` | `false` | — | Its views draw the decals on the faces they look at. |
| `shaded` | `true` | `false` | — | Its views shade the part behind its lines. |
| `dimensions` | bare word: `automatic`, `none` | automatic where it has no `dimension` in its braces | — | `automatic`: worked out from the views whenever it is drawn, and then it has no `dimension` in its braces. Written only as `none`: no dimensions, and none worked out. |
| `lengths` | bare word: `baseline`, `chain`, `ordinate` | `baseline` | — | How lengths are set out when it dimensions itself. |
| `valueNames` | bare word: `none`, `under`, `only` | `none` | — | Where a dimension gives a named value: the name small under its figures, or in their place. |
| `dimensionsFrom` | bare word: `history`, `shapes` | `history` | — | What it dimensions itself from: the numbers the history drives, or the lines alone. |
| `units` | bare word: `mm`, `cm`, `m`, `in`, `ft`, `yd` | the document's unit | — | The unit its dimensions are said in. Written only where it is not the document's. |
| `decimals` | whole number, 0 to 6 | the unit's usual places | — | Places after the point. |
| `ordinates` | `true` | `false` | — | It adds ordinates for what its dimensions leave unplaced. |
| `ordinatesFrom` | bare word `ORIGIN` or `corner`, or `[x, y, z]` | `ORIGIN` | `[x, y, z]`: length | What ordinates count from: the origin of what is drawn, each view's low corner, or a point of the model. |
| `gap` | number, 0 or more | `6` | mm on the sheet | How far apart the pieces of a break are closed up to. |
| `marks` | `false` | `true` | — | Written only as `false`: a dimension across a break wears no mark. |
| `title` | string | what it is of, or its own name | — | Its title, on one line. |
| `author`, `number`, `revision`, `date`, `tolerance`, `material` | string | none | — | The title block's fields. Here `tolerance` and `material` are text in the title block, where on a body `material` names a material. (Likely to change.) |

```cadmium package=reference-drawing
Bracket = body(material = "aluminum") {
  Plate = box(length = 60, width = 40, height = 8)
  Round = fillet(radius = 6, edges = [edge(Plate.u_min, Plate.v_min), edge(Plate.u_max, Plate.v_min)])
}
```

```cadmium package=reference-drawing file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, projection = third, title = "Bracket", author = "A. Engineer") {
  front = view(front)
  top = view(top)
  right = view(right)
}
```

### view

`front = view(front)`, `iso = view(isometric, at = [330, 230], scale = "1:4", hiddenLines = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *direction* (positional) | bare word: `front`, `top`, `right`, `left`, `bottom`, `rear`, `isometric`, `dimetric`, `trimetric` | required | — | What it shows. The last three are pictures of the part. |
| `at` | `[x, y]` | where it goes about Front | mm on the sheet | Where the middle of what it shows goes, from the sheet's bottom left corner. Written once a view has been put somewhere by hand. |
| `scale` | string: `"1:4"` | the drawing's | — | Its own scale. |
| `hiddenLines` | `true` or `false` | a picture: `false`; any other view: the drawing's | — | Whether its hidden lines are drawn. On a picture written only as `true`. |
| `ordinates` | `true` or `false` | the drawing's | — | Whether it is given ordinates. Refused on a picture. |
| `decals` | `true` or `false` | the drawing's | — | Whether it draws decals. |
| `shaded` | `true` or `false` | the drawing's | — | Whether it is shaded. |

```cadmium package=reference-view
Step = body() {
  Low = box(length = 40, width = 30, height = 10)
  High = box(length = 20, width = 30, height = 20, position = [-10, 0, 5], union = false)
  Whole = union(High)
}
```

```cadmium package=reference-view file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1", dimensions = none) {
  front = view(front, at = [70, 140])
  iso = view(isometric, at = [190, 130], hiddenLines = true)
}
```

### section

`A = section(front, plane = YZ, offset = 12.5, at = [260, 160], flipped = true, tilt = 15deg)`

The model cut open at a plane and looked at square on.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *view* (positional) | name of an earlier view | required | — | The view its cutting line is drawn on. |
| `plane` | bare word: `YZ`, `XZ`, `XY` | required | — | The origin plane the cut is parallel to. Always written. |
| `offset` | length | required | length | How far the cut is from that plane, along its normal, in the model. Always written. |
| `flipped` | `true` | `false` | — | Looked at from below the plane rather than above. |
| `tilt` | angle | `0deg` | deg | How far the plane is turned from square to its axis, about the line of sight of its view. |
| `at` | `[x, y]` | `[0, 0]` | mm on the sheet | Where it goes. Always written. |
| `scale`, `hiddenLines`, `ordinates`, `decals`, `shaded` | as on `view` | | | |

```cadmium package=reference-section
Bushing = body(material = "brass") {
  Outer = cylinder(radius = 20, height = 40)
  Inner = cylinder(radius = 10, height = 40, union = false)
  Bored = cut(Inner)
}
```

```cadmium package=reference-section file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1", dimensions = none) {
  top = view(top, at = [70, 120])
  A = section(top, plane = XZ, offset = 0, at = [190, 120])
}
```

### detail

`B = detail(front, center = [40, 0, 18], radius = 6, at = [330, 120], scale = "4:1")`

A circle of a view drawn again larger.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *view* (positional) | name of an earlier view or section, not a detail | required | — | What it is drawn from. |
| `center` | `[x, y, z]` | required | length | The middle of the circle, as a place in the model. Always written. |
| `radius` | length, more than 0 | required | length | How far the circle reaches. Always written. |
| `at` | `[x, y]` | `[0, 0]` | mm on the sheet | Where it goes. Always written. |
| `scale` | string | a standard scale at least twice its view's | — | Its scale. |
| `hiddenLines`, `ordinates`, `decals`, `shaded` | as on `view` | | | |

```cadmium package=reference-detail
Block = body() {
  Bar = box(length = 80, width = 30, height = 20)
  Edge = chamfer(length = 2, edges = [edge(Bar.end, Bar.u_max)])
}
```

```cadmium package=reference-detail file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1", dimensions = none) {
  front = view(front, at = [80, 130])
  B = detail(front, center = [39, 0, 9], radius = 6, at = [200, 130], scale = "5:1")
}
```

### flat

`flat = flat(at = [150, 90])`, `flat = flat(Bracket, face = Base.start, kFactor = 0.4, bends = table, tangents = true, at = [150, 90])`

A sheet-metal body's flat pattern: the blank laid flat as an `unfold` of it would lay it (no `unfold` is needed), seen square on from the face kept, with a line where each bend goes and a note on it, and the blank and the bends dimensioned. A dimension measures to a bend line as `bend(1)`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *body* (positional) | a body by its name, or a feature | the drawing's first body that is sheet metal | — | The body laid flat. |
| `face` | a face | the document's `unfold`'s face, or the sheet's `end` | — | The face kept and looked at. |
| `kFactor` | plain number from 0 to 1 | the document's `unfold`'s, or `0.5` | — | As on `unfold`. |
| `bends` | bare word: `notes`, `table`, `lines` | `notes` | — | How the bends are said: a note on each line ("UP 90° R1"), numbers and a table beside the pattern, or the lines alone. |
| `tangents` | `true` | `false` | — | It draws where each bend begins and ends. |
| `at` | `[x, y]` | required | mm on the sheet | Where it goes. Always written. |
| `scale`, `decals`, `shaded` | as on `view` | | | |
| `hiddenLines` | `true` | `false` | — | Its hidden lines are drawn. Written only as `true`. |

```cadmium package=reference-flat
Tab = body(material = "steel") {
  Outline = sketch(on = XY) {
    rect = rectangle(center = [0, 0], width = 50, height = 30)
  }
  Blank = sheet(Outline, thickness = 1.5)
  Flange = bend(edge = edge(Blank.end, Blank.rect_side1), angle = 90deg, radius = 1, length = 15)
}
```

```cadmium package=reference-flat file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1") {
  flat = flat(Tab, bends = notes, tangents = true, at = [140, 110])
}
```

### break

`break(along = X, from = 15, to = 25, on = [front, top], style = zigzag)`

A stretch of the model left out of the views it lists.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `along` | bare word: `X`, `Y`, `Z` | required | — | The axis it runs along. Always written. |
| `from` | length | required | length | Where the stretch left out starts, in the model. Always written. |
| `to` | length, past `from` | required | length | Where it ends. Always written. |
| `on` | list of view names, each showing that axis | required | — | The views it shortens. Always written. |
| `style` | bare word: `curve`, `zigzag`, `smallZigzag`, `straight`, `jagged` | `curve` | — | How its lines are drawn. |

```cadmium package=reference-break
Rod = body(material = "steel") {
  Bar = cylinder(radius = 6, height = 300, axis = [0, 1, 0], angle = 90deg)
}
```

```cadmium package=reference-break file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1") {
  front = view(front, at = [140, 110])
  break(along = X, from = -110, to = 110, on = [front], style = zigzag)
}
```

### dimension

`width = dimension(horizontal, on = front, between = [left, right], labelOffset = [0, -22])`, `holes = dimension(diameter, on = top, between = [edge(Hole1.side, Pad.top)], count = 4, class = "H7")`

Written only on a drawing that does not dimension itself; on one that says `dimensions = automatic` it is refused.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *kind* (positional) | bare word: `distance`, `horizontal`, `vertical`, `radius`, `diameter`, `angle`, `hole` | required | — | What it measures. |
| `on` | a view's name | required | — | The view it is drawn on. |
| `between` | list of: `edge(a, b)`; a side of the view `left`, `right`, `bottom`, `top`; `outline(Face)` or `outline(Face, 2)`; `edge(Body, 12, near = [x, y, z])`; `outline(Body, 3, near = [x, y, z])`; `vertex(…)`; a bend line of a flat view `bend(1)`; a place `[x, y, z]`; `ORIGIN` | required | places: length | What it measures between. A body's edge or face by its number has where it was picked, to find it again. Bends are numbered from 1 in the order the history makes them. |
| `labelOffset` | `[x, y]` | `[0, 0]` | mm on the sheet | Where its figures are, from where they would be. |
| `count` | whole number, 1 or more | `1` | — | How many alike it stands for: `4×`. |
| `ordinate` | `true` | `false` | — | Drawn as an ordinate. |
| `reference` | `true` | `false` | — | A reference dimension. |
| `class` | string: `"H7"` | none | — | A fit to say with it. |
| `chamfer` | angle | none | deg | Said as a chamfer, at this angle. |

```cadmium package=reference-dimension
Plate = body() {
  Slab = box(length = 80, width = 40, height = 6)
  Spots = sketch(on = Slab.end) {
    e0 = circle(center = [var -20, var 0], radius = var 5)
    e1 = circle(center = [var 20, var 0], radius = var 5)
  }
  Holes = extrudeCut(Spots)
}
```

```cadmium package=reference-dimension file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1") {
  top = view(top, at = [140, 120])
  width = dimension(horizontal, on = top, between = [left, right], labelOffset = [0, -12])
  bore = dimension(diameter, on = top, between = [edge(Plate.Holes.e0, Plate.Slab.end)], labelOffset = [14, 14], count = 2, class = "H7")
}
```

### note (on a drawing)

`note("Break all sharp edges", at = [20, 30], height = 5)`

Words on the sheet. A [note in the history](#note-caveat) is another thing.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *text* (positional) | string | required | — | What it says. |
| `at` | `[x, y]` | `[0, 0]` | mm on the sheet | Where its first line starts, from the sheet's bottom left corner. Always written. |
| `height` | number | `3.5` | mm on the sheet | The height of its letters. |

```cadmium package=reference-note
Ball = body() {
  Whole = sphere(radius = 20)
}
```

```cadmium package=reference-note file=Drawings/Sheet.cadmium
@cadmium(version = 1)

Sheet = drawing(size = A4, scale = "1:1", dimensions = none) {
  front = view(front, at = [140, 120])
  note("Polish all over", at = [115, 75], height = 5)
}
```

## Outputs

These are written in `exports.cadmium` (renders, exports) and `bom.cadmium` (bills of materials, items), unless they were read from another file.

### render

`Hero = render(azimuth = 45deg, elevation = 35.264deg, size = [2048, 2048], style = visualized, rayTraced = true)`

A picture of the model, by the camera it is taken from. It is exported where an `export(Hero)` says so.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `azimuth` | angle | `45deg` | deg | Where the camera stands round the model. Always written. |
| `elevation` | angle | about `35.264deg` (0.61548 radians) | deg | How high it stands. Always written. |
| `roll` | angle | `0deg` | deg | Turned about its line of sight. |
| `zoom` | plain number above 0 | `1` | — | A multiple of the distance the model fills the view at. |
| `target` | `[x, y, z]`, lengths | the middle of the model | length | What the camera turns about. |
| `fitRadius` | length | the model's own | length | The radius the view was fitted to. |
| `orthographic` | `true` | `false`: perspective | — | Drawn in orthographic projection. |
| `style` | bare word: `shaded`, `visualized`, `wireframe`, `xray` | `shaded` | — | How it is drawn. Not a break's line style. |
| `rayTraced` | `true` | `false` | — | Ray traced, with true reflections and glass; `style` is what it falls back to. |
| `dark` | `true` | `false` | — | On a dark background. |
| `size` | `[across, down]`, whole numbers from 16 to 8192 | `[1920, 1080]` | pixels | The picture's size. Here a list of pixels, where on a drawing `size` is a sheet's word and on a fastener a quoted size. (Likely to change.) |
| `fieldOfView` | angle, 0.5deg to 150deg | `45deg` | deg | The camera's field of view up and down. Used in perspective. |
| `locked` | `true` | `false` | — | Its view is kept as it is when the canvas is turned while it is open. |
| `freeform` | `true` | `false` | — | Its frame may be dragged to any shape. |

```cadmium package=reference-render
Cube = body(material = "brass") {
  Block = box(length = 20, width = 20, height = 20)
}
```

```cadmium package=reference-render file=exports.cadmium
@cadmium(version = 1)

Hero = render(azimuth = 30deg, elevation = 25deg, style = visualized, rayTraced = true, size = [2048, 1536])
```

### export

`export(step)`, `export(fcstd)`, `export(threemf)`, `export(Sheet)`, `export(Sheet, format = dxf)`, `export(drawing = step)`, `export(Parts)`, `export(Hero)`

What is written out beside the document whenever exports are brought up to date.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *what* (positional) | `step`, `fcstd`, `threemf`, or the name of a drawing, a bill of materials or a render | required, unless `drawing` | — | `step`: the solids as one STEP file. `fcstd`: the model as a FreeCAD document. `threemf`: the solids as a 3MF file. A drawing, a bill of materials (as CSV) or a render by its name. |
| `drawing` | a drawing's name | none | — | A drawing called `step`, `fcstd` or `threemf`, written in place of the positional name. |
| `format` | bare word: `pdf`, `svg`, `dxf`, `png`, `jpeg` | `pdf` | — | For a drawing only, and refused on anything else: what it is written as. |

```cadmium package=reference-export
Cube = body(material = "brass") {
  Block = box(length = 20, width = 20, height = 20)
}
```

```cadmium package=reference-export file=exports.cadmium
@cadmium(version = 1)

export(step)
export(threemf)
```

### updateExports

`updateExports(onClose = true, onChange = true)`

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `onClose` | `true` | `false` | — | Closing the window first brings out-of-date exports up to date. |
| `onChange` | `true` | `false` | — | They are written again a moment after each change. |

```cadmium package=reference-update
Cube = body(material = "brass") {
  Block = box(length = 20, width = 20, height = 20)
}
```

```cadmium package=reference-update file=exports.cadmium
@cadmium(version = 1)

export(step)
updateExports(onClose = true)
```

### bom

`Parts = bom(of = Fixture, categories = [hardware], build = 10, layout = structured, margin = 5, cost = false)`

A bill of materials: which items it lists, and how it counts them.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| `of` | a part's name | the whole document | — | The part it covers. |
| `categories` | list of bare words: `made`, `purchased`, `hardware` | all three | — | The kinds of item it lists. |
| `filter` | string | none | — | Only items whose name, part number or description has this in them. |
| `build` | whole number, 1 or more | `1` | — | How many of what it covers are built. |
| `layout` | bare word: `flattened`, `structured` | `flattened` | — | One row an item, or each item under the part it is in. |
| `margin` | plain number, 0 or more | `0` | percent | Extra, as a share of the quantity, for items of `marginOn`. Not a thermal study's margin. |
| `marginMinimum` | whole number, 0 or more | `0` | — | At least this many extra. |
| `marginOn` | list of bare words: `made`, `purchased`, `hardware` | `[hardware]` | — | The categories the margin is for. |
| `cost` | `false` | `true` | — | Written only as `false`: costs are not shown. Not an item's `cost`. (Likely to change.) |
| `mergeCopies` | `false` | `true` | — | Written only as `false`: items whose names differ only in FreeCAD's three-digit counter are not one item. |
| `includeHidden` | `false` | `true` | — | Written only as `false`: what is hidden is not counted. |

```cadmium package=reference-bom
Base = body(material = "aluminum") {
  Plate = box(length = 50, width = 24, height = 10)
  Spots = sketch(on = Plate.end) {
    e0 = point(at = [var -14, var 0])
    e1 = point(at = [var 14, var 0])
  }
  Tapped = hole(Spots, depth = 8, thread = { size = "M5x0.8" })
}
Screws = fasten(Base.Tapped, length = 12, washer = true)
```

```cadmium package=reference-bom file=bom.cadmium
@cadmium(version = 1)

Parts = bom(build = 10, margin = 5, cost = false)
```

### item

`item(Bracket, partNumber = "TL-1001", vendor = "Xometry", cost = 12.5)`, `item("fastener:ISO4762 M6×20", category = hardware, pack = 100)`

What the document says of one item, shared by every bill of materials.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *item* (positional) | a body by its name (or its first feature where it has none), or a fastener's key in quotes | required | — | The item. |
| `variant` | string | none | — | What an instance with values of its own makes of the body. |
| `category` | bare word: `made`, `purchased`, `hardware` | the one worked out | — | Its category. |
| `excluded` | `true` | `false` | — | Left out of every bill of materials. |
| `partNumber` | string | none | — | Its part number. |
| `description` | string | none | — | Its description. |
| `vendor` | string | none | — | Who it is bought from. |
| `cost` | plain number | none | `currency` | What one costs. |
| `currency` | string: an ISO 4217 code | `"USD"` | — | What `cost` is in. |
| `pack` | whole number, 1 or more | `1`: sold singly | — | Sold in packs of this many. Written only where it is 2 or more. |

```cadmium package=reference-item
Bracket = body(material = "aluminum") {
  Plate = box(length = 40, width = 24, height = 4)
}
```

```cadmium package=reference-item file=bom.cadmium
@cadmium(version = 1)

Parts = bom(build = 4)
item(Bracket, partNumber = "TL-1001", description = "Bracket, 4 mm", vendor = "Machine shop", cost = 12.5)
```

## Materials

### material

`material("Black Anodized", base = "aluminum", color = "#2f62b5", emissivity = 0.8)`

A material of the document's own, written in a file of its own in `Materials/`. A derived material says its base and what it changes; one with no base says its group and every required figure. A figure with a unit is written in it, and may be said in another of its kind: `youngsModulus = 200000MPa` is written `youngsModulus = 200`.

| Argument | Value | Default | Unit | Meaning |
|---|---|---|---|---|
| *name* (positional) | string | required | — | What it is called; what a body's `material` names it by. |
| `base` | string | none: complete in itself | — | The material it is derived from: one of the app's or another of the document's. |
| `group` | string | the base's; required with no base | — | The group it is listed in: `"Metals"`, `"Plastics"`, `"Glass"`, `"Ceramics & Crystals"`, `"Other"`, or any other name. |
| `grade` | string | the base's | — | Its grade. |
| `color` | `"#rrggbb"`, or `[r, g, b]` | the base's | — | Its color. |
| `metal` | `true` or `false` | the base's | — | Whether it is a metal. |
| `brittle` | `true` or `false` | the base's | — | Whether it is brittle. |
| `roughness` | plain number from 0 to 1 | the base's | — | How rough it is drawn. |
| `opacity` | plain number from 0 to 1 | the base's | — | How much it hides what is behind it. |
| `density` | number | the base's; required with no base | kg/m³ | |
| `youngsModulus` | number | the base's; required with no base | GPa | |
| `poissonsRatio` | plain number from 0 to 0.5 | the base's; required with no base | — | |
| `yieldStrength` | number | the base's; required with no base | MPa | |
| `lossFactor` | plain number, 0 or more | the base's | — | How much a cycle of strain loses. |
| `thermalConductivity` | number | the base's; required with no base | W/(m·K) | |
| `thermalExpansion` | number | the base's; required with no base | µm/(m·K) | |
| `specificHeat` | number | the base's; required with no base | J/(kg·K) | |
| `emissivity` | plain number from 0 to 1 | the base's | — | How well it radiates heat. |
| `electricalResistivity` | number | the base's; required with no base | Ω·m | |
| `relativePermeability` | plain number | the base's | — | |
| `relativePermittivity` | plain number, 0 or more | the base's | — | 0 for none. |
| `refractiveIndex` | plain number, 0 or more | the base's | — | 0 for none. Said without `sellmeier`, it is the index at every wavelength. |
| `sellmeier` | list of `[B, C]` | the base's | C in µm² | The terms of n² = 1 + Σ Bλ²/(λ² − C), λ in µm: its index at each wavelength. |
| `transmits` | `[from, to]` | the base's; all | nm | The wavelengths it passes. |
| `note` | string | the base's | — | A note. |

The app's own materials, by the names the document writes: `"delrin"`, `"black delrin"`, `"PEEK"`, `"aluminum"`, `"polyimide"`, `"alumina"`, `"glass"`, `"fused silica"`, `"N-SF11"`, `"PMMA"`, `"borosilicate"`, `"B270"`, `"N-BaK4"`, `"N-BaF10"`, `"N-LaK22"`, `"N-F2"`, `"N-SF5"`, `"N-SF6"`, `"N-SF10"`, `"N-SF57"`, `"S-LAH64"`, `"S-TIH53"`, `"D-ZK3"`, `"D-ZLaF52LA"`, `"calcium fluoride"`, `"magnesium fluoride"`, `"barium fluoride"`, `"zinc selenide"`, `"germanium"`, `"sapphire"`, `"quartz"`, `"silicon"`, `"copper"`, `"brass"`, `"nylon"`, `"ABS"`, `"PTFE"`, `"steel"`, `"stainless steel"`, `"cast iron"`, `"wood"`.

```cadmium package=reference-material
Cover = body(material = "Anodized") {
  Sheet = box(length = 50, width = 30, height = 2)
}
```

```cadmium package=reference-material file=Materials/Anodized.cadmium
@cadmium(version = 1)

material("Anodized", base = "aluminum", color = "#2f62b5", emissivity = 0.8)
```
