# Bodies and parts

[Cadmium](../Cadmium.md) › Bodies and parts

## Bodies

A body represents a single solid. List its features between braces in the order they should run.

```cadmium figure=bodies-body from=1,-1,0.8
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = body(material = "aluminum") {
  Profile = sketch(on = XZ) {
    e0 = line(start = [var 0, var 0], end = [var 40, var 0])
    e1 = line(start = [var 40, var 0], end = [var 40, var 5])
    e2 = line(start = [var 40, var 5], end = [var 5, var 5])
    e3 = line(start = [var 5, var 5], end = [var 5, var 30])
    e4 = line(start = [var 5, var 30], end = [var 0, var 30])
    e5 = line(start = [var 0, var 30], end = [var 0, var 0])
    coincident([e0.end, e1.start])
    coincident([e1.end, e2.start])
    coincident([e2.end, e3.start])
    coincident([e3.end, e4.start])
    coincident([e4.end, e5.start])
    coincident([e5.end, e0.start])
    coincident([e0.start, ORIGIN])
    horizontal(e0)
    horizontal(e2)
    horizontal(e4)
    vertical(e1)
    vertical(e3)
    vertical(e5)
    distance(e0, 40)
    distance(e5, 30)
    distance(e1, 5)
    distance(e4, 5)
  }
  Angle = extrude(Profile, length = 20)
  Inside = fillet(radius = 3, edges = [edge(Angle.e2, Angle.e3)])
}
```
<!-- figure bodies-body An L-shaped aluminum angle bracket with a filleted inside corner -->
<img src="figures/bodies-body.avif" alt="An L-shaped aluminum angle bracket with a filleted inside corner">
<!-- /figure -->

The first feature makes the solid, and what follows is built onto it: a
feature that adds material joins it, one that takes material away cuts it. A
body is built whole, wherever its braces are, and a datum or a sketch the body
uses is in its braces too.

`body(…)` takes where the body stands and how it looks:

| Argument | Meaning |
| --- | --- |
| `position = [x, y, z]` | where its origin is, in the part it is in |
| `axis = [x, y, z]`, `angle = 30deg` | turned about that axis by that angle |
| `material = "steel"` | what it is made of (see [Materials](#materials)) |
| `color = "#c0c0c0"` | the color it is drawn in, in place of its material's |
| `opacity = 0.5` | from 0, clear, to 1, solid |
| `emissivity = 0.85` | how well its surface radiates heat, from 0 to 1 |
| `film = 10` | W/(m²·K) its surfaces lose to the air, where a thermal study convects from them |
| `hidden = true` | not drawn |

A single-feature body doesn't need braces. You can put the body arguments directly on the feature.

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Washer = cylinder(radius = 6, height = 1.5, material = "brass")
```

### More solids in one body

The first feature of a body makes its solid. A second solid made in the same
braces is joined to the first unless it says `union = false`, which keeps it
apart until another statement uses it. A primitive that comes after the first
solid must say so, and is then joined, cut or intersected by a statement of its
own:

```cadmium body figure=bodies-union from=1,-1,0.8
Plate = box(length = 40, width = 40, height = 6)
Boss = cylinder(radius = 8, height = 10, position = [0, 0, 8], union = false)
Joined = union(Boss)
Bore = cylinder(radius = 4, height = 30, position = [0, 0, 5], union = false)
Drilled = cut(Bore)
```
<!-- figure bodies-union A square plate with a round boss joined to its top, bored through -->
<img src="figures/bodies-union.avif" alt="A square plate with a round boss joined to its top, bored through">
<!-- /figure -->

A solid kept apart that takes several statements to make is a body of its own,
declared inside the braces of the one it belongs to:

```cadmium body
Plate = box(length = 40, width = 40, height = 6)
Rib = body() {
  Blank = box(length = 40, width = 4, height = 12)
}
```

Bodies that use each other's faces stay as they are written; the app builds
them in turns, in an order that gives each what it needs.

## Parts

A part groups bodies, datums, instances, mates and other parts. It is an
assembly or a sub-assembly:

```cadmium figure=bodies-part from=1,-1,0.7
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Clamp = part() {
  Jaw = body(material = "steel") {
    Block = box(length = 30, width = 12, height = 20)
  }
  Pad = body(position = [0, 0, 12], material = "delrin") {
    Top = box(length = 30, width = 12, height = 4)
  }
}
```
<!-- figure bodies-part A steel block with a white plastic pad on top -->
<img src="figures/bodies-part.avif" alt="A steel block with a white plastic pad on top">
<!-- /figure -->

`part(…)` takes `position`, `axis` and `angle`, as a body does, and
`values = "Values/Clamp.calcium"` for [values of its own](values.md#a-parts-own-values).
A part that is in no other is kept in a file of its own,
`Parts/<its name>.cadmium` (see [The document](document.md)).

## Instances

An instance shows a body, a part or another instance again, somewhere else,
without building it again: the same solids, which follow whatever is done to
the original. A body is named by a statement in its braces, the last of them
for the body as it ends up: `instance(Peg.Shank)`.

```cadmium figure=bodies-instance from=1,-1,0.7
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Peg = body(material = "brass") {
  Shank = cylinder(radius = 3, height = 20)
}
Second = instance(Peg.Shank, position = [15, 0, 0])
Third = instance(Peg.Shank, position = [30, 0, 0], axis = [1, 0, 0], angle = 90deg)
```
<!-- figure bodies-instance Three brass pegs, the third lying on its side -->
<img src="figures/bodies-instance.avif" alt="Three brass pegs, the third lying on its side">
<!-- /figure -->

The instance's `position`, `axis` and `angle` say where it puts what it shows,
in the part the instance is in, whatever becomes of the original. With
`relative = true` they are a move from where the original stands instead, and
follow it when it is moved (this makes no difference to an instance of a body,
which is shown as it was built either way).

An instance can be a tool: `cut(Copy)`, `union(Copy)` or `intersect(Copy)` in
a body's braces uses the copy up and leaves the original as it is. An instance
that one body alone uses this way is written in that body's braces. It is
never the solid that is changed.

`overrides = { wall = "4 mm" }` shows a copy built with some of the original's
named values changed; see [Named values](values.md#overrides).

## Patterns of bodies

The feature patterns (`linearPattern`, `circularPattern`, `scaledPattern`)
repeat features within a body; see [Features](features.md#patterns). Written
outside the body's braces and given a body or a part, rather than a list of
features, the same patterns repeat the whole body:

```cadmium figure=bodies-pattern from=0.3,-1,0.9
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Spoke = body(material = "aluminum") {
  Bar = box(length = 30, width = 4, height = 3, position = [20, 0, 0])
}
Wheel = circularPattern(Spoke, instances = 6, axis = [0, 0, 1], center = [0, 0, 0])
```
<!-- figure bodies-pattern Six bars arranged evenly round a center like the spokes of a wheel -->
<img src="figures/bodies-pattern.avif" alt="Six bars arranged evenly round a center like the spokes of a wheel">
<!-- /figure -->

`linearPattern(Body, instances = 3, spacing = 10, axis = [1, 0, 0])` repeats
it in a line, `scaledPattern(Body, instances = 3, factor = 2)` repeats it
larger each time, and `mirror(Body, origin = [0, 0, 0], normal = [1, 0, 0])`
makes its mirror image. A linear or a circular one builds nothing: each copy
is the body as it ends up, shown again where the pattern puts it, as an
instance shows it, and a bill of materials counts each. A mirror or a scaled
one builds its copies.

What is repeated may also be an instance, a part or another pattern. A
pattern of an instance repeats every solid the instance shows, one of a part
everything in the part, and one of a pattern that pattern whole: what it
repeats and each of its copies.

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Spoke = body(material = "aluminum") {
  Bar = box(length = 30, width = 4, height = 3, position = [20, 0, 0])
}
Wheel = circularPattern(Spoke, instances = 6, axis = [0, 0, 1])
Axle = linearPattern(Wheel, instances = 2, spacing = 40, axis = [0, 0, 1])
Spare = instance(Spoke.Bar, position = [0, 60, 0])
Spares = linearPattern(Spare, instances = 3, spacing = 8, axis = [0, 0, 1])
```

`Axle` is a second wheel of six spokes, and `Spares` two more of the spare.
A pattern of a sketch, a datum or anything else with no solid to show is
refused. Where the copies' solids are built with, by `cut(Axle)` in a body's
braces or by a mirror, each copy's faces carry the pattern's name for the
copy as well as their own, `Wheel.copy2`, and a copy of a copy carries both
patterns' (see [Face names](reference.md#face-names)).

## Materials

`material = "…"` names what a body is made of. The app has these:

`delrin`, `black delrin`, `PEEK`, `aluminum`, `polyimide`, `alumina`, `glass`,
`fused silica`, `N-SF11`, `PMMA`, `quartz`, `silicon`, `copper`, `brass`,
`nylon`, `ABS`, `PTFE`, `steel`, `stainless steel`, `cast iron`, `wood`.

and, for lenses, these glasses and crystals besides. `glass` is N-BK7:

`borosilicate`, `B270`, `N-BaK4`, `N-BaF10`, `N-LaK22`, `N-F2`, `N-SF5`,
`N-SF6`, `N-SF10`, `N-SF57`, `S-LAH64`, `S-TIH53`, `D-ZK3`, `D-ZLaF52LA`,
`calcium fluoride`, `magnesium fluoride`, `barium fluoride`,
`zinc selenide`, `germanium`, `sapphire`.

A material sets the color a body is drawn in and, for studies, its density,
stiffness, strength and thermal properties: its mass is `mass of Bracket`
(see [Measured values](values.md#measured-values)). A name is the app's or
the document's own, written as it is listed.

A document can have materials of its own, each a statement in
`Materials/<its name>.cadmium`. One is complete in itself, giving its group and
every figure a material has, or is derived from another and says only what it changes:

```cadmium package=materials file=Materials/Anodized.cadmium
@cadmium(version = 1)

material("Anodized", base = "aluminum", color = "#1c1c1e", emissivity = 0.85)
```

```cadmium package=materials
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Cover = body(material = "Anodized") {
  Sheet = box(length = 50, width = 30, height = 2)
}
```

What a material derived from another does not say is read through from its
base as the base is now. `group` is the group a material is listed in:
`"Metals"`, `"Plastics"`, `"Glass"`, `"Ceramics & Crystals"`, `"Other"`, or one
of any other name, as `group = "Titanium Alloys"`. A material's figures, and their units:

| Figure | Unit |
| --- | --- |
| `density` | kg/m³ |
| `youngsModulus` | GPa |
| `poissonsRatio` | |
| `yieldStrength` | MPa |
| `lossFactor` | |
| `thermalConductivity` | W/(m·K) |
| `thermalExpansion` | µm/(m·K) |
| `specificHeat` | J/(kg·K) |
| `emissivity` | from 0 to 1 |
| `electricalResistivity` | Ω·m |
| `relativePermeability`, `relativePermittivity`, `refractiveIndex` | |
| `roughness`, `opacity` | from 0 to 1 |

and besides them `sellmeier = [[B, C], …]`, how the index changes with color, `transmits =
[1200, 9000]`, the wavelengths it passes in nanometers, `base`, `grade = "…"`, `color`, `metal = true`,
`brittle = true` and `note = "…"`. A material complete in itself must give
density, Young's modulus, Poisson's ratio, yield strength, thermal
conductivity, thermal expansion, specific heat and electrical resistivity.

No material of the document's own may be called what one of the app's is, or
differ from another only by case, a space or a hyphen.
