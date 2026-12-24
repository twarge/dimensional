# Dimensional

Dimensional is a free, open-source parametric CAD application for Mac. You can design parts, assemble them, produce dimensioned drawings and simulate how they respond to loads, heat and vibration.

Dimensional uses the [springrep](https://github.com/springcraft-ai/springrep) geometry kernel for extrusions, revolutions, Boolean operations, fillets, chamfers, patterns, threads and sheet metal. It imports FreeCAD, STEP, STL, OBJ and 3MF files and requires macOS 27.

Choose **File ▸ Open The Widget Demo** to open a copy of the assembly used throughout this guide. On iPad and iPhone, tap **Open Demo Document** on the first screen.

<!-- site: docs/site/models.html -->

You can also [try the Widget, the Assembly Test and the Soccer Ball in your browser](https://twarge.com/dimensional/). Rotate a model, drag a part or edit the source text. The browser uses the same modeling engine as the app.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Visualized-dark.avif">
  <img src="docs/screenshots/Dimensional-Visualized.avif" alt="The Widget in Visualized, each part in its material: the wood base, the aluminum plate, turned base and shaft, and the steel screw with its brass cap, four brass handles and brass screw heads">
</picture>

## The Widget

The Widget is a small assembly. From the bottom up:

- **Wood Base**, a 10 cm square block of wood with its top edges chamfered
- **Metal Base**, an aluminum plate held to the wood by four brass DIN 96 wood screws
- **Turned Base**, a round aluminum flange with three tapped #4-40 holes and brass button-head screws
- **Main Shaft**, turned from a profile and tapped 1/2-13 down its middle
- **Widget Screw**, a part of its own: a steel shaft with a modeled 1/2-13 thread, a brass cap with four countersunk M4 holes, and four brass handles

Mates keep the shaft centered on the turned base, the plate seated on the wood and each handle aligned with its hole in the cap. Resize a part and the mated parts move with it.

The same document includes five drawings, six studies and the settings for a ray-traced render.

## The window

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Model-dark.avif">
  <img src="docs/screenshots/Dimensional-Model.avif" alt="The Widget shaded in the window: its parts and bodies in the history on the left, small pictures of its drawings under them, the tools floating over the model">
</picture>

The feature history is on the left and the Inspector shows settings for the selected feature on the right. The tools float over the model.

The left rail changes with your selection. With nothing selected, it offers Sketch and Add. Select a sketch to extrude or revolve it, edges to fillet or chamfer them, or two bodies for Boolean operations. Press ⌘F to find a tool by name. The Tools menu lists keyboard shortcuts on both Mac and iPad.

Use **✕** at the top of the rail to exit a sketch, close a drawing or render, or finish a study. To clear the selection, press Escape or ⇧⌘A, or click an empty area of the canvas.

- **History** lists each body's features in order, much like FreeCAD's PartDesign. Expand Widget Assembly to see its bodies and the nested Widget Screw part. Expand a sweep to see its sketch.
- **Breadcrumbs** show your location above the model, for example `The Widget › Widget Assembly › Main Shaft › Sketch 2`. Click an ancestor to select it. To rename the last item, click it, pause and click again. Toggle the path with View ▸ Breadcrumbs.
- **Isolate** (⌥⌘I) hides everything except the selected bodies or parts and fits them in the window. Try it on the Widget Screw. Click Exit or press ⌥⌘I again to restore the previous view.

### Moving and assembling parts

Drag a solid to move its body or part. Use the gizmo's arrows and planes to translate the selection or drag an arc to rotate it. Turn on **Snap** in the right rail to align faces, holes and shafts as you drag. Press Return to save the alignment as a mate.

**Assemble** (A) uses the faces or edges you select on two components. You can also mate a component to an origin plane. The rail previews the proposed mate (*Touching · Lid to Base*) or explains a conflict (*Would conflict with Seat*). Select two or three pairs to create several mates at once. Mates between bodies in the same part belong to that part, even when you're editing a different part.

The model animates each change in position as you create, flip, reverse or undo a mate. When you drag a mated component, the others move as far as their mates allow. A lid can slide along a wall it touches, for example. A fully constrained lid stays put.

Dimensional anchors the first component in a part when you add the first mate. Use **Anchor** on the rail to release it or fix another component in place.

### Selection and navigation

- Click a face, edge or solid to select it. Shift-click or Command-click to add or remove items. Option-click selects a whole body. Drag from empty space to draw a selection rectangle, or use the lasso.
- Rotate with two fingers, hold Shift to pan and pinch to zoom. On an iPad or iPhone screen, one finger drags the part it lands on and pans from anywhere else, two rotate and a pinch zooms. Click the view cube to look at the model from a particular side.
- Press Tab to switch between the model and history. On the model, use ← and → to cycle through solids, ↓ to move into faces and edges, ↑ to move back out and Return to open the selection. Use ⌥ with an arrow to rotate and ⌘= or ⌘− to zoom.
- In a sketch, the arrows move between lines and points. In the history, they navigate, expand and collapse rows.
- Distraction-free mode hides the toolbar, panels and rails until you move the pointer over them.
- **New Window for Document** (⌥⌘N) opens another view of the same document. Both windows share edits and undo history.

## Persistent face and edge names

The fillet on the Brass Cap refers to its top face by name, `Extrude.end`. That name stays valid when you edit an earlier feature, even if the face numbering changes.

Dimensional never reuses a deleted feature's name. If you delete `Hole` and drill another hole, the new feature is `Hole 2`. The circular pattern reports the missing original hole so you can decide which feature to repeat.

To change a reference, click the pick button beside it in the Inspector. Dimensional temporarily rolls the model back to just before that feature and highlights the current references. Click a new face or edge to replace a single reference. For a list, click to add an item and click again to remove it.

Select a feature in the sidebar to highlight the surfaces it created. A hole highlights its walls, a pocket highlights its walls and floor, and a fillet highlights its rounded surfaces.

## Sketching

Dimensional uses [gcs](https://github.com/cad-rs/gcs) to solve sketches with the same constraint terminology as FreeCAD. The Main Shaft starts as a half profile revolved about its centerline. Each handle also starts as a revolved profile, with a B-spline rounding the end.

Draw lines, polylines, rectangles, center rectangles, circles, arcs, splines, polygons, slots, ellipses and points. The tools support snapping and optional rounded rectangle corners. A polygon or rectangle stays a single statement in the source until an edit splits it. Its segments retain their original names.

Use Fillet, Chamfer, Trim and Offset to edit geometry. **Project** brings model edges into the sketch and keeps them linked.

**Dimension** (D) uses the selection and label position to choose a measurement. Select a circle for its diameter, an arc for its radius or two lines for their angle or parallel spacing. To dimension a turned part, select a point and place the label across the centerline. The Main Shaft uses this technique for diameters of 31.75 mm at the foot and 19 mm at the top.

Type a dimension directly on the sketch or drag a point within its constraints. Dimensional rejects redundant or conflicting constraints. If a dimension would overconstrain the sketch, it appears in brackets as a reference measurement.

A sketch attached to a face follows that face as the model changes. While you edit, the app hides geometry in front of the sketch plane. Once a feature uses the sketch, the app hides the sketch itself. Click the eye in the history to show it over the solid.

## Expressions and named values

Every numeric field accepts [Calcium](https://twarge.com/calcium/) expressions such as `25.4/2`, `sqrt(2)*10` and `2 in + 1 mm`. Start with `=` to save the expression for recalculation. Otherwise the field stores the result.

You can define named values for a document or an individual part. The Widget assembly defines these values.

```
wood base size = 10±0.1 cm
wood base thickness = 19.6±0.1 mm
metal base size = 76.2±[0.1,0.0] mm
metal base thickness = 6 mm
turned base thickness = 6.09 mm
metal base round = 57.2 mm
cryogenic mate = 19 mm
```

The bore in the Turned Base and the spigot under the Main Shaft both use `cryogenic mate`. Change it to 20 mm and both diameters update together. Sketch dimensions, features and drawings can all use the same value.

You can also read measurements by name, such as `volume of Main Shaft` or `mass of Brass Cap`. For fasteners, use the name of the `fasten` statement. In the Widget, `mass of Screws` gives the combined mass of the four screws listed as `3×12 DIN 96 ×4`.

Bodies and parts can define local values. For example, only the Widget Screw can see its `cap diameter`. You can override a value for an individual instance. Select the document's or part's values in the sidebar to see the source or calculated results in the Inspector.

## Display modes and rendering

**Wireframe** and **X-Ray** show hidden edges as dashed lines. **Shaded** shows lit surfaces with visible edges. **Visualized** adds studio lighting, material finishes and a floor that fades into the background.

The **Materials** sidebar lists the materials in your design and shows how much it weighs. Click a material to apply it to the selection or drag it onto a single solid. The library includes aluminum, steel, stainless steel, cast iron, copper, brass, Delrin, PEEK, nylon, ABS, PTFE, PMMA, polyimide, glass, ceramics, silicon and wood.

On Macs with Metal ray tracing, Visualized updates soft shadows and reflections as you rotate the model. For a full render with multiple reflections and refraction through glass, choose **Ray-Traced Render** (⇧⌘R).

- **View ▸ Lighting** offers Studio, Blue & Red, Spotlight and Sunset.
- **View ▸ Turn Model in Fixed Lighting** rotates the model under stationary lights, like a turntable.
- **View ▸ Floor** toggles the floor. **View ▸ Grid** adds a grid with finer divisions as you zoom in.

For smoother navigation, Dimensional temporarily reduces detail while you rotate large models. Adjust **Settings ▸ Detail while the view moves** from Off to Aggressive.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Cutaway-dark.avif">
  <img src="docs/screenshots/Dimensional-Cutaway.avif" alt="The Widget cut open through its middle: the screw's steel shaft down the Main Shaft's bore, the bases and the brass cap in section, the cut faces hatched">
</picture>

- **Section view** (⇧⌘X) hatches the cut surfaces as you move the section plane with the slider. Cut through the center of the Widget to see the screw inside the shaft's tapped bore.
- **Surface finishes** include polished, ground, bead blasted, anodized and coated. View them in Visualized or color the model by finish.
- **Decals** attach images to faces and follow them through edits.
- Make any part transparent to see what's inside.

## Drawings

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Drawing-dark.avif">
  <img src="docs/screenshots/Dimensional-Drawing.avif" alt="The Turned Base's drawing at 2:1: its front and top views dimensioned, its three holes called out on a 42 mm bolt circle, and a picture of the flange beside them">
</picture>

The Widget has five drawings. One shows the assembly and the others detail the Turned Base, Metal Base, Main Shaft and Wood Base.

Dimensional generates dimensions from sketches, holes, fillets, chamfers and patterns. On the 2:1 drawing of the Turned Base, the bore is Ø19 THRU. Three Ø3.26 THRU holes sit at equal intervals on a Ø42 bolt circle.

Add section views, enlarge a detail or shorten a long part with a break. For sheet metal, include the flat pattern with bend lines and notes. An isometric, dimetric or trimetric view fits in the remaining space. You can shade individual views or the whole sheet.

Use named values in notes and title blocks. For example, `Bore {cryogenic mate}` displays "Bore 19 mm" and updates when the value changes. Export drawings as PDF, SVG or DXF. DXF exports use a 1:1 scale and a separate layer for each line type.

## Fasteners and bills of materials

Select **Fasten** on the rail or in the Hole inspector to place a fastener in every hole created by that feature. ISO, DIN and ASME screws, bolts, nuts and washers follow the hole edge as it moves. You can display threads symbolically or model the cut.

Four brass DIN 96 wood screws secure the Widget's plate. Three #4-40 button-head screws, each ⁷⁄₁₆ inch long, hold the turned base. For a pointed wood screw, a blind hole serves as a pilot hole and a through hole provides clearance for the shank.

The Widget Screw has a 1/2-13 thread cut into its steel shaft. Each handle ends in a #10-24 thread.

The bill of materials counts each instance of a body, so the Widget lists four handles. It groups fasteners by standard, size and length. Set production quantities, margins, part numbers and costs in the Inspector, then export the list as CSV.

## Studies

Open a study from the sidebar to see its fixtures and loads and view the results on the model. Click **Done** to return to modeling. The Widget includes six studies. The stress, modes, shock and vibration studies use the bottom face of the wood base as the support. The drop study has none.

- **Stress** applies a 100 N lateral load to the shaft. Stress peaks at 3.3 MPa at the foot of the shaft, giving a factor of safety of 83. Color the parts by stress, displacement or factor of safety. Stripes indicate yielding. The isosurface below highlights the region of highest stress.
- **Modes** calculates natural frequencies and mode shapes. The illustration shows the second mode.
- **Shock** applies a 50 g half-sine pulse lasting 11 ms through the base.
- **Vibration** calculates the response to random vibration.
- **Drop** simulates a one-meter fall onto a hard floor.
- **Thermal** holds the holes in the brass cap at 100 °C in 25 °C air. The Inspector reports each part's temperature and heat flow between parts.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Stress-dark.avif">
  <img src="docs/screenshots/Dimensional-Stress.avif" alt="The Widget's stress study: the parts drawn faint, the screw's threads showing through, and an isosurface round the foot of the shaft where the push stresses it most, with the scale beneath">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-Thermal-dark.avif">
  <img src="docs/screenshots/Dimensional-Thermal.avif" alt="The Widget's thermal study: the brass cap and handles at 100 °C, the shaft and plate warm, the wood base coolest at 29 °C, with the scale beneath">
</picture>

You can keep editing while studies run. When you stop editing, Dimensional solves the open study and runs the others in the background. Use **Solve** on the right rail to pause or resume. A million cells take about half a second.

To study a subset of the assembly, select the bodies before you create the study. The remaining bodies appear dimmed. Each study remembers its view and has a separate file in `Studies/`. Dimensional caches results on your Mac so you can reopen the document without repeating the calculation.

## Light

Place light sources and detectors to turn the model into an optical bench. Dimensional traces rays against the exact surfaces of the solids. Glass refracts light according to the source wavelength, mirror coatings reflect it and other surfaces block it. Select a detector to see the spot diagram.

## Sheet metal

Set the sheet thickness, then bend walls up from the edges of the outline. Specify the bend radius, gap and k-factor to preview the flat blank alongside the folded part. Drawings can dimension the blank and bend locations and label each bend with its direction, angle and radius.

## FreeCAD and STEP

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-FreeCAD-dark.avif">
  <img src="docs/screenshots/Dimensional-FreeCAD.avif" alt="FreeCAD's PartDesign example imported: its features in the history, rebuilt by springrep">
</picture>

Choose **File ▸ Import** or drop files anywhere in the window. Dimensional keeps imported STEP and mesh files in the document package. FreeCAD files are translated and not kept.

- **FreeCAD** imports rebuild objects as features in the history. The import report explains which objects translated directly, which required approximations and which were skipped.
- **STEP** files with multiple solids become parts with one feature per solid. Each solid retains its color.
- **STL, OBJ and 3MF** imports convert closed meshes to solids and merge coplanar triangles. You can measure, section, draw, cut, join, pattern and mate the result. The mesh must be closed, and no shell can have more than 30,000 face corners. Dimensional refuses anything else. STL and OBJ use the document's length unit unless you specify another in the import statement.

Export models as STEP, STL, 3MF, USDZ or FreeCAD documents. For slicers, 3MF preserves body names and colors and uses millimeters. FreeCAD exports include bodies, sketches and features. You can also export drawings as PDF, SVG or DXF, renders as JPEG and bills of materials as CSV.

The Export sidebar tracks exports and updates them in the background after each edit. Each line there also has Copy and Share buttons, which hand over that one export as the document is now. The Widget includes a 2048 × 2048 ray-traced render with a saved viewpoint. Open it to frame the shot, rotate or zoom, then pause to see the image fade in. Lock the view to keep the framing.

## A document you can read

Finder shows a `.dimensional` package as a single file. Inside, the feature history is plain text in a format called Cadmium, so you can review changes in Git.

Each body lists its features in order inside braces. Feature names are local to a body, so several bodies can each have a `Sketch` and an `Extrude`. To reference a feature from another body, include the body name. For example, the Turned Base starts with a sketch on `Metal Base.Extrude.end`.

```
Turned Base = body(position = [0, 0, 26], material = "aluminum") {
  Sketch = sketch(on = Metal Base.Extrude.end, hidden = true) {
    e0 = circle(center = [var 0, var 0], radius = var 28.6)
    e1 = circle(center = [var 0, var 0], radius = var 9.5)
    coincident([e0.center, ORIGIN])
    diameter(e0, var 57.2 <= metal base round)
    coincident([e1.center, e0.center])
    diameter(e1, var 19 <= cryogenic mate)
  }

  Extrude = extrude(Sketch, length = var 6.09 <= metal base thickness, regions = [[e0]])
  Chamfer = chamfer(length = 3, edges = [edge(Extrude.end, Extrude.e0)])
  ...
  Hole = hole(Sketch 2, extent = throughAll, clearance = { size = "#4-40 UNC" })
}
```

In the Widget package, `model.cadmium` is the main file. The assembly lives in `Parts/`, drawings in `Drawings/` and studies in `Studies/`. The render settings are in `exports.cadmium`. Calcium values live in `values.calcium` and `Values/`.

The package omits derived geometry, preserves imported STEP files byte for byte and leaves unrelated files alone. Choose **Export as One File** when you need a single text file. In Quick Look, you can rotate the model and preview each drawing.

The [Cadmium guide](https://github.com/twarge/dimensional/blob/main/docs/Cadmium.md) includes tested examples and reference tables for every statement. [Try the examples online](https://twarge.com/dimensional/cadmium/) to see how edits affect the model.

## iPad and iPhone

On iPad, the history sits beside the model and the tools float over it, as on the Mac. Apple Pencil selects, draws and drags without moving the view. On iPhone, the model and the history each fill the screen, and the details of what you pick come up in a sheet.

<div style="display:flex; flex-wrap:wrap; gap:1.5em; justify-content:center; align-items:flex-end; margin:1.5em 0;">
  <div style="flex:16 1 16em; max-width:24em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-iPad-dark.avif">
      <img src="docs/screenshots/Dimensional-iPad.avif" alt="The Widget on iPad: its parts and bodies in the history beside the shaded model, with small pictures of its drawings under them">
    </picture>
  </div>
  <div style="flex:10 1 10em; max-width:15em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Dimensional-iPhone-dark.avif">
      <img src="docs/screenshots/Dimensional-iPhone.avif" alt="The Widget on iPhone: the shaded model filling the screen, with the tools over it">
    </picture>
  </div>
</div>

## Mac, iPad and iPhone integration

- **Claude, Codex and other agents** can use Dimensional's MCP server to read, edit and validate Cadmium, render models and solve studies.
- **Command line** tools run without opening a window. Export STEP, STL, 3MF, USDZ, PDF and bills of materials, render an image or edit a named value.
- **Shortcuts** actions include Export STEP, Export Drawing, Render Model, Export USDZ, Export STL, Export 3MF and Set Value.
- **iCloud Drive** provides a Dimensional folder. Tool settings sync across devices.

## Current limitations

- The iPad and iPhone app runs, but still lacks render saving and the decal picker. The iPhone layout is new and has only been tried in the simulator.
- Assembly tools don't yet support creating mates from hole patterns or simulating moving mechanisms.
- STEP exports omit colors. Imported STEP solids support one color per solid.
- Sketch fillets and chamfers don't yet support corners formed by arcs.

## Support

Dimensional uses the Apache 2.0 license. [Report an issue on GitHub](https://github.com/twarge/dimensional/issues), read the [build instructions](https://github.com/twarge/dimensional/blob/main/docs/development.md) or explore the [design documentation](https://github.com/twarge/dimensional/blob/main/docs/README.md).
