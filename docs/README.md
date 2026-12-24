# Dimensional documentation

| Task | Guide |
|---|---|
| Get started with the app | [Dimensional](../README.md) |
| Read or edit model files | [Cadmium syntax and examples](Cadmium.md) |
| Understand the implementation | [Design documentation](#how-it-works) |
| Build, test or release the app | [Working on Dimensional](development.md) |
| Embed interactive examples | [Dimensional in a web page](../Web/README.md) |

Each topic is explained in one place. The Cadmium syntax is documented only in the Cadmium pages, and the design pages link to it.

## How it works

**The document**

- [The model](design/model.md): feature history, rebuilds, persistent names, parts, instances and values.
- [The document](design/document.md): package structure, reading, saving and iCloud.

**Modeling**

- [Sketching](design/sketching.md): drawing, constraints and the solver
- [Datums](design/datums.md): planes, axes and points to build on
- [Sheet metal](design/sheet-metal.md): walls, bends and flattening
- [Assembly](design/assembly.md): dragging, snapping and mates
- [Materials](design/materials.md): built-in materials, physical properties and custom materials

**User interface**

- [The window](design/window.md): layout, feature history, keyboard shortcuts and background builds
- [The canvas](design/canvas.md): rendering, selection, section views and performance

**Drawings and exports**

- [Drawings](design/drawings.md): sheets, views, dimensions
- [Bills of materials](design/bills-of-materials.md): component counts and production quantities
- [Importing and exporting](design/import-export.md): STEP, meshes, FreeCAD, pictures

**Studies**

- [Studies](design/studies.md): the simulation grid, solver scheduling and results
- [Stress](design/stress.md), [Thermal](design/thermal.md),
  [Modes, shock, vibration and drop](design/dynamics.md)
- [Optics](design/optics.md): light sources, lenses and detectors

**Agents**

- [Agents](design/agents.md): the server Claude and Codex use

## The examples

The illustrations use these documents from `Examples/`.

| Document | Shows |
|---|---|
| [The Widget](../Examples/The%20Widget.dimensional) | a whole design: a mated assembly, five drawings and six studies. The app comes with it, under File ▸ Open The Widget Demo |
| [Assembly Test](../Examples/Assembly%20Test.dimensional) | a half-round part held in its saddle by mates |
| [Scissor Lift](../Examples/Scissor%20Lift.dimensional) | two arms on one pin, held to a rail by mates |
| [Soccer Ball](../Examples/Soccer%20Ball.dimensional) | two bodies and patterns of patterns |
| [Parabolic Mirror](../Examples/Parabolic%20Mirror.dimensional) | a spline profile driven by named values, and light from its focus sent out parallel |
| [Diode Laser](../Examples/Diode%20Laser.dimensional) | an optical bench, with a lens drawn from its equation |
| [Icon](../Examples/Icon.dimensional) | the app's icon, which `make icon` draws |

## Rebuilding

Run `make docs-check` to build every Cadmium example, regenerate figures and check links. The figures use the source on each page or the models in `Examples/`. `make test` runs the same checks without regenerating figures. Use `make screenshots` to refresh the window screenshots.
