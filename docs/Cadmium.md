# Cadmium

Cadmium is Dimensional's plain-text format for parts, assemblies, drawings, studies and bills of materials. Each statement describes a step in the model or a related item such as a drawing. You can edit the files by hand, generate them with scripts and review changes in Git.

```cadmium figure=overview from=1,-1,0.8
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = body(material = "aluminum") {
  Plate = box(length = 60, width = 40, height = 6)
  Fillet = fillet(radius = 4, edges = [
    edge(Plate.u_min, Plate.v_min),
    edge(Plate.u_max, Plate.v_min),
    edge(Plate.u_max, Plate.v_max),
    edge(Plate.u_min, Plate.v_max),
  ])
  Holes = sketch(on = Plate.end) {
    e0 = circle(center = [var -20, var -10], radius = var 3)
    e1 = circle(center = [var 20, var -10], radius = var 3)
    e2 = circle(center = [var 20, var 10], radius = var 3)
    e3 = circle(center = [var -20, var 10], radius = var 3)
  }
  Hole = hole(Holes, diameter = 6, extent = throughAll)
}
```
<!-- figure overview A rectangular aluminum plate with rounded corners and four holes -->
<img src="cadmium/figures/overview.avif" alt="A rectangular aluminum plate with rounded corners and four holes">
<!-- /figure -->

In this bracket, `Plate` creates a box and `Fillet` rounds four edges. The `Holes` sketch places circles on the top face. `Hole` drills through the plate at each circle. The face names `Plate.end` and `Plate.u_min` come from the box feature and remain valid when you change its dimensions.

KittyCAD's KCL inspired Cadmium's syntax. The two formats aren't interchangeable.

The format is still under development. The guide flags inconsistencies that may change before release.

## Contents

1. [The document](cadmium/document.md): the package and its files, the one-file
   form, [versions](cadmium/document.md#versions) and
   [units](cadmium/document.md#units)
2. [Syntax](cadmium/syntax.md): statements, arguments, values, lists, strings,
   names, comments, formulas and tolerances, names and scopes
3. [Bodies and parts](cadmium/bodies.md): bodies, parts, instances, patterns
   of bodies, appearance and materials
4. [Sketches](cadmium/sketches.md): planes, pieces, constraints, dimensions,
   construction geometry, patterns and mirrors, regions
5. [Features](cadmium/features.md): every feature, grouped by what it does,
   with [imports](cadmium/features.md#imports),
   [sheet metal](cadmium/features.md#sheet-metal),
   [decals](cadmium/features.md#decals) and
   [fasteners](cadmium/features.md#fasteners)
6. [Faces, edges and vertices](cadmium/faces.md): how the history names them,
   and how to find a name
7. [Assemblies](cadmium/assemblies.md): mates, what a mate refers to, anchoring
8. [Named values](cadmium/values.md): `values.calcium`, a part's own values,
   overrides, and [measured values](cadmium/values.md#measured-values)
9. [Drawings](cadmium/drawings.md): sheets, views, sections, details, breaks,
   dimensions, notes, the title block and
   [flat patterns](cadmium/drawings.md#flat-patterns)
10. [Studies](cadmium/studies.md): thermal, stress, modes, shock, vibration
    and drop, with the units of every quantity
11. [Renders, exports and bills of materials](cadmium/outputs.md)
12. [Editing Cadmium files](cadmium/working.md): the `Dimensional` command line, the
    MCP server for Claude and Codex, git
13. [Reference](cadmium/reference.md): every statement, in tables of its
    arguments, their types, defaults and units

For a complete example, open [The Widget](../Examples/The%20Widget.dimensional). It includes an assembly, drawings, studies and a render. [The Soccer Ball](../Examples/Soccer%20Ball.dimensional) shows how nested patterns turn two bodies, a pentagon and a hexagon, into 32 panels.

<!-- github -->
[Try the examples in your browser](https://twarge.com/dimensional/cadmium/). Edit the source or drag a component to rebuild the model with Dimensional's own engine.

For implementation details, see [the design documentation](README.md#how-it-works).
<!-- /github -->

## How these pages are checked

Every Cadmium example on these pages is read and built by the app, with no
window, by `make docs-check`, which fails naming the page and line of any
example that does not read or whose features do not build. The pictures are
made by the same script from the same text, so they cannot drift from what
the examples say. On the web the same examples are live, each built ahead by
the engine the page runs (`make web-guide`).
