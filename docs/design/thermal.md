# Thermal

A thermal study predicts steady-state temperatures and heat flow. For example, you can model heat transfer from a hot element through a plastic standoff and into the air inside an enclosure. See [Studies](studies.md) for the shared solver controls and results.

See [Studies](../cadmium/studies.md#thermal) for the Cadmium syntax.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-Thermal-dark.avif">
  <img src="../screenshots/Dimensional-Thermal.avif" alt="The Widget's thermal study: the brass cap and handles at 100 °C, the shaft and plate warm, the wood base coolest at 29 °C, with the scale beneath">
</picture>

## What it does

The surrounding medium can be still air, water or vacuum. The model assumes a single ambient temperature. You can apply three types of **Heat** to parts or faces.

| Heat input | Entire part | Selected faces |
|---|---|---|
| Power, W | Distributed uniformly through the volume | Distributed by face area |
| Temperature, °C | Fixed throughout the part | Fixed in the cells along the faces |
| Film, W/(m²·K) | Overrides the study coefficient on the part's surfaces | Overrides the coefficient locally, for example under a fan |

Use negative power to remove heat.

The **boundary** setting controls how heat leaves the system.

| Boundary | Meaning |
|---|---|
| Convection from Parts | Each part's surface loses heat through a film to the medium beside it. The medium itself is not solved |
| Convection at the Edge | The medium conducts, and the edge of the studied space loses heat through a film |
| Held at Ambient | The medium conducts, and the edge is at ambient |
| Insulated | The medium conducts, and nothing passes the edge |

A study added in the app starts as Convection from Parts with a film of 8 W/(m²·K), the
middle of the usual range for natural convection from things a few centimeters across. Use
5 for large still surfaces, 10 for small ones, and 25 to 100 for a fan. A film of 0 passes
nothing.

The parts are colored by temperature. The report gives each part's mean, coolest and
warmest, the heat between each pair of parts, the medium and the room, the area,
temperature and watts of each loaded face, and the balance of heat in and out. A slice can
be drawn through the temperatures of everything, the medium included.

## Physics

Steady conduction, ∇·(k∇T) + q = 0, with these terms.

**Convection from parts.** A face on the medium loses q″ = h (T − T_medium), with h from
the faces' own film, else the part's, else the study's. Outside, the medium is at ambient.
Each pocket the parts close off, such as the air in a box, is well mixed and has one
unknown temperature, joined to every face around it by hA. Heat into a closed box so
passes by its air as well as by what stands in it. The studied space need then be only a
couple of cells wider than the parts, and the resolution goes into the parts.

**Radiation**, if asked for. A face with nothing straight ahead of it before the edge of
the studied space radiates εσA(T⁴ − T₀⁴) to the room, whatever the boundary is. One that
faces another part exchanges σA(T₁⁴ − T₂⁴)/(1/ε₁ + 1/ε₂ − 1) with it, as two plates do. A
is the part's real surface, a thin sheet's edge included. ε is the part's, or its bare
material's; finish matters more than metal, so say what an anodized or painted part has.
Nothing radiates through water.

Inside an enclosure radiation is often as large as convection, so turn it on for a
realistic answer. Convection alone is easier to check by hand.

**Contact.** Parts that touch conduct through each other. The study can put one
resistance, in m²·K/W, wherever two parts meet; without it a joint is perfect.

Conductivities, emissivities and the rest are in [Materials](materials.md). A part with no
material is taken to be aluminum, and the study says so.

## How it works

The space about the parts is cut into cubes, and the equation is solved as a finite volume
balance on them.

- **Between two cubes** the conductance is that of half of each in series, with the
  contact resistance where they are different solids. Heat from copper into air is then
  right however different the two are.
- **A thin part is not lost.** What a ray passes in a cube is in series, and the rays
  through it are side by side. A sheet lying along the cubes carries heat by its real
  thickness, a wire by its real section, and a film across the path resists by its
  thickness over its conductivity.
- **Surface area is the solid's own.** Each cube face on the outside of a part is worth
  the part's measured surface shared over its exposed cube faces, and not the staircase's.
- **Pockets** are found by flood-filling the medium's cubes: one that cannot reach the
  edge of the grid is closed. Its temperature is solved in one of its cubes, linked to
  every face around it. The links keep the system symmetric and positive definite, so the
  solver needs no change.
- **Faces.** The grid's cubes know which part they are, not which face. The rays cross the
  exact geometry and report the face of each crossing, so each outside side of a cube is
  given the face most rays crossed through it, or failing that its neighbors'. A staircase
  on a slanted face thus stands for that face.

It is solved by conjugate gradients preconditioned by a multigrid W-cycle, until the
residual is a millionth and the heat in equals the heat out to a part in a thousand. A
million cubes take about half a second, ten million about four.

Radiation goes as the fourth power, so the temperatures are found several times over. Each
pass takes the tangent at the last temperature toward the room, and the chord between two
faces, which keeps the system symmetric. It stops when nothing changes by more than a
hundred-thousandth of the largest rise, or after 40 passes, and goes half way where the
swings grow.

## Design decisions

| Turned down | Why |
|---|---|
| A network of lumped resistances | Fast and easy to explain, but it needs a length and a section for every path. That fits a cylindrical standoff and not a bracket, and it cannot draw a color map |
| Tetrahedral finite elements | No mesher, and conforming meshes needed where parts touch: see [The grid](studies.md#the-grid) |
| Solving still air as a conductor, as the usual boundary | Across a 20 mm margin still air is worth about 1.3 W/(m²·K), several times less than natural convection, so an enclosure comes out far too hot |
| Following the flow of the medium | Not attempted. A film stands in for it |

## How it is checked

`Tests/CoreTests/ThermalTests.swift` solves these through the evaluator, each within 3 %
of its closed form:

| Case | Closed form |
|---|---|
| Nylon rod with insulated sides between blocks at 100 °C and 0 °C | Q = kAΔT/L |
| Block at 150 °C, insulated nylon standoff, aluminum plate in air | Plate's rise ΔT·R_plate/(R_standoff + R_plate), with L/(kA) and 1/(hA) |
| Stainless pin from a held block into air | A fin: √(hPkA)·θ·tanh(mL_c), L_c = L + A/P |
| Bar held at its two end faces | kAΔT/(L − d), the held cubes' middles being half a cube d in from each end |

The kernel's own tests (`Kernel/src/tests.rs`) add:

| Case | Held to |
|---|---|
| Heated ball in a hollow: ΔT = P/(4πk)·(1/R − 1/R₀) | 2 % |
| Heated ball in a vacuum: P = εσA(T⁴ − T₀⁴) | 1 % |
| Heated ball losing P = hAΔT from its surface | 1 % |
| Hot block in a closed box: θ/(1/hA_block + 1/hA_inside + 1/hA_outside), and the air between | 2 % |
| Sheet a tenth of a cube thick, and a wire far thinner than one, joining two blocks | 3 % and 5 % |

### The heater in a box

`Tests/Fixtures/Thermal.dimensional`, and the scenario `thermal`: an aluminum box 100 × 80
× 50 mm with 2 mm walls, closed, in air at 25 °C with a film of 8 W/(m²·K) everywhere and
no radiation. A nylon standoff, Ø10 × 20 mm, stands on its floor with a 20 × 20 × 10 mm
aluminum block on top, held at 150 °C. It is solved on 160 × 129 × 82 cubes of 0.64 mm in
15 steps, with heat in equal to heat out within 0.01 %.

| | Solver | By hand |
|---|---|---|
| Box, mean | 31.00 °C (30.98 to 31.08) | 30.99 °C |
| Air inside | 37.41 °C | 37.42 °C |
| Power to hold 150 °C | 1.628 W | 1.629 W |
| Standoff | 31.1 to 144.2 °C, mean 74.4 °C | |

By hand, hA is 0.0122 W/K from the block to the air inside, 0.2427 W/K from that air to
the box and 0.272 W/K from the box to the room. The standoff is a fin in the air inside,
with m = √(hP/kA) = 113 m⁻¹ and mL = 2.26. Balancing the air and the box gives the figures
above: 1.370 W leaves the block by convection and 0.259 W by the standoff, of which only
0.067 W reaches the box that way.

So most of the heat reaches the box through the air inside. With only the conduction path
the box would rise 125 · 3.68/(1019 + 3.68) = 0.45 K and not 6. A plastic standoff
isolates conduction well, but in a closed box the air and radiation couple the heater to
the walls anyway:

| Radiation | Box | Air inside | Heater power |
|---|---|---|---|
| None | 31.00 °C | 37.41 °C | 1.63 W |
| Bare aluminum, ε = 0.09 | 30.98 °C | 37.37 °C | 1.74 W |
| Block and box painted, ε = 0.85 | 32.09 °C | 38.28 °C | 3.19 W |

## Limitations

- Steady state only, with conductivity the same at every temperature and in every
  direction.
- Nothing moves. The film is given, not worked out from a face's size, attitude and
  temperature. Where the medium is solved as a conductor in open air, warm parts come out
  too hot, without radiation often by several times.
- What the conducting boundaries are right for is heat that goes through solids: into a
  mount or a heat sink held at a temperature, across joints and insulators, and through
  gaps too thin for air to circulate in.
- A face held at a temperature is held half a cube inside its real place, and its edge is
  as sharp as a cube. One too small for any cube is reported, with a note to raise the
  resolution.
- A face's film counts only with Convection from Parts.
- Radiation sees only what is straight ahead along the grid's axes. Sideways and
  mirror-like radiation are not followed. Emissivity is a part's, not a face's.
- A thin part on a slant is a staircase and carries less than it should, by up to a half.
- A part with no cubes of its own conducts by its real section but loses no heat from its
  surface, and has no contact resistance. One the rays miss is left out. The study says so
  of either.
- A part no heat can leave, such as a heated one alone in a vacuum without radiation, has
  no temperature to find, and the study says so.

## Source files

| File | What is in it |
|---|---|
| `Kernel/src/thermal.rs` | Filling the cubes, films, pockets, radiation and the solver |
| `Kernel/src/thermal/kept.rs` | What the solids fill, kept for the next study |
| `Sources/Core/Thermal.swift` | The study, its heat, and what it found |
| `Sources/App/ThermalPanel.swift` | Its report, the sidebar's study rows, the legend and the probe |
| `Sources/App/ThermalScenario.swift` | The scenario `thermal` |
| `Tests/CoreTests/ThermalTests.swift` | The checks above |
