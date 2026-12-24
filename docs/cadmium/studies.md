# Studies

[Cadmium](../Cadmium.md) › Studies

A study simulates heat transfer, static loads, natural modes, shock, random vibration or a drop. Each study is one statement with the solver inputs in braces. Dimensional saves it in its own file, `Studies/<its name>.cadmium`. Studies add no geometry. Dimensional solves them on request and stores results outside the document.
<!-- web
The browser checks your edits as you type. Open the document in Dimensional to run the simulation.
-->

```cadmium package=stress
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = body(material = "aluminum") {
  Arm = box(length = 100, width = 20, height = 8)
}
```

```cadmium package=stress file=Studies/Stress.cadmium
@cadmium(version = 1)

Stress = stress(of = [Bracket], resolution = 96, show = safety) {
  Fixture = fixture(Bracket, faces = [Arm.u_min])
  Load = load(Bracket, faces = [Arm.u_max], force = [0, 0, -200])
}
```

The fixture holds one end of the bracket while a 200 N load pushes down on the other. Use local face names such as `Arm.u_min`. The body argument already identifies `Bracket`. Each study has its own scope, so you can reuse the name `Fixture` in another study.

The study type determines which statements can appear inside the braces.

| Study | Analysis | Nested statements |
| --- | --- | --- |
| `thermal(…)` | Steady-state temperatures and heat flow | `heat` |
| `stress(…)` | Linear static response in the current configuration | `fixture`, `load`, `contact` |
| `modes(…)` | Natural frequencies and mode shapes | `fixture` |
| `shock(…)` | Base excitation from a pulse or shock response spectrum | `fixture` |
| `vibration(…)` | Response to random base vibration | `fixture` |
| `drop(…)` | Impact with a rigid floor | None. Omit the braces. |

Every argument of each is in the [reference](reference.md#studies).

## Units

A study's numbers are in the units below. A number with no unit is in the
unit its quantity is said in; another unit of the same kind is converted
(`1kN`, `40psi`, `300K`, `2s`, `25W/(m^2*K)`, `1e-4m^2*K/W`), and a unit of
another kind is refused. A shock's and a vibration's `g` is standard gravity,
which Calcium's `g`, a gram, is not, so those numbers take no unit:

| Quantity | Where | Unit |
| --- | --- | --- |
| Temperature | `ambient`, `temperature`, `stressFreeAt` | °C |
| Power | `heat(power = …)` | W |
| Film coefficient | `film`, on a thermal study, a heat or a body | W/(m²·K) |
| Contact resistance | `thermal(contactResistance = …)` | m²·K/W |
| Force | `load(force = [x, y, z])` | N |
| Pressure | `load(pressure = …)` | MPa |
| Acceleration | `stress(acceleration = [x, y, z])` | m/s² |
| Shock peak | `shock(peak = …)` | g |
| Shock duration, time shown | `duration`, `time` | ms |
| Shock response spectrum | `spectrum = [[Hz, g], …]` | Hz, g |
| Acceleration spectral density | `psd = [[Hz, g²/Hz], …]` | Hz, g²/Hz |
| Damping | `damping` | share of critical |
| Drop height, margin, slice offset | `height`, `margin`, `offset` | the document's length unit |
| Camera target, fit, section offset | `target`, `fitRadius`, `section` | the document's length unit |

## Thermal

```cadmium package=thermal
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Board = body(material = "aluminum") {
  Plate = box(length = 80, width = 60, height = 3)
}
Chip = body(position = [10, 5, 2.5], material = "silicon") {
  Die = box(length = 20, width = 20, height = 2)
}
```

```cadmium package=thermal file=Studies/Heat.cadmium
@cadmium(version = 1)

Heat = thermal(medium = "air", ambient = 25, boundary = surfaces, film = 10, resolution = 128) {
  Power = heat(Chip, power = 2.5)
  Sink = heat(Board, faces = [Plate.start], temperature = 40)
}
```

`medium` is `"air"`, `"water"` or `"vacuum"`, in quotes as a material is.
`boundary` says what the outside of the studied space is to heat: `surfaces`,
where each part's surface loses heat to the medium beside it through a film;
`convection`, where the edge of the space loses it through a film; `fixed`,
held at `ambient`; or `insulated`. `film` is the film coefficient where the
boundary convects, and `margin` how far past the parts the space goes.
`radiation = true` lets the parts radiate, to the surroundings and to each
other, and `contactResistance` is the resistance where two parts touch.
`slice = XY, offset = 3` draws a slice through the temperatures, on the plane
`XY`, `XZ` or `YZ` moved that far along its normal.

`heat` is on one part or more, or `faces` of one: `power` made in it (negative
takes heat away), a `temperature` it is held at, or a `film` its surfaces lose
heat through in place of the study's.

## Stress

`fixture(Part, faces = […])` holds parts still: fixed, or with
`kind = roller` held only square to a flat face, which slides in its own
plane, as on a frictionless floor or a plane of symmetry. `load` puts a
`force = [x, y, z]` on them, spread evenly over the faces, or a
`pressure` pushing into each face. `contact(Lid, Box, kind = frictionless)`
says how two touching parts hold each other: `bonded` (the default, which
the study's own `contact` may change), `frictionless` (they bear and slide,
and come apart when pulled) or `noTension` (they hold when pressed, and
come apart when pulled).

Gravity is `acceleration = [0, 0, -9.81]`, in m/s². `temperatures = Heat` warms the parts by a thermal study's answer,
free of stress at `stressFreeAt`. `show` is what the parts are colored by:
`vonMises`, `maxPrincipal`, `minPrincipal`, `displacement`, `dx`, `dy`, `dz`
or `safety`, judged against `safetyFactor`.

## Modes, shock, vibration and drop

```cadmium package=dynamics
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Mast = body(material = "steel") {
  Pole = box(length = 10, width = 10, height = 200)
}
```

```cadmium package=dynamics file=Studies/Modes.cadmium
@cadmium(version = 1)

Modes = modes(resolution = 48, modeCount = 6) {
  Fixture = fixture(Mast, faces = [Pole.start])
}
```

```cadmium package=dynamics file=Studies/Shock.cadmium
@cadmium(version = 1)

Shock = shock(resolution = 48, direction = [1, 0, 0], pulse = haversine, peak = 30, duration = 6) {
  Fixture = fixture(Mast, faces = [Pole.start])
}
```

```cadmium package=dynamics file=Studies/Vibration.cadmium
@cadmium(version = 1)

Vibration = vibration(resolution = 48, direction = [1, 0, 0], psd = [[20, 0.01], [2000, 0.01]])
```

```cadmium package=dynamics file=Studies/Drop.cadmium
@cadmium(version = 1)

Drop = drop(resolution = 48, height = 1000)
```

`modes` finds `modeCount` modes and shows `mode`. `shock` and `vibration` are
worked out from `modeCount = 10` modes, shake the base along `direction`, and
take `damping` (a share of critical damping) and the parts' `temperature`. A
shock is a `pulse` (`halfSine`, `haversine`, `sawtooth`, `trapezoid` or
`square`) of `peak` and `duration`, or a `spectrum`. A vibration is the
base's acceleration spectral density, `psd`. A drop falls `height` along
`down`, straight down unless it says. A shock and a drop show the moment `time`, and every study but a
static or a vibration one draws its answer moving unless it says
`animates = false`.

## How a study is looked at

A study keeps the view its answer is looked at from, written after its own
arguments: `azimuth`, `elevation`, `roll`, `zoom`, `target`, `fitRadius` and
`orthographic = true`, as a render's (see [Renders](outputs.md#renders)), and
`section = { normal = [0, 1, 0], offset = 12.5 }`, a cut through the model by
the way the plane faces and how far from the origin it stands. `isosurface = true` draws the
parts see-through with the worst `highest` share of them solid,
`exaggeration` scales the displacement drawn, and `deformed = false`,
`ghost = false` and `markYield = false` turn off what is drawn by default.

On a study, `hidden = true` means the study is closed: its results are not
shown on the parts.

`Dimensional` solves studies in the app and through the MCP server's `solve`
tool, which takes minutes and is called again until it is done, and reads the
answers with `studies` (see [The MCP server](working.md#the-mcp-server)).
