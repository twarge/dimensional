# The canvas

The canvas displays the model and handles navigation and selection. See [The window](window.md) for the controls that float over the canvas.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-Visualized-dark.avif">
  <img src="../screenshots/Dimensional-Visualized.avif" alt="The Widget in the Visualized style, in its materials, standing on a ruled floor with a soft shadow">
</picture>

## Draw styles

Choose a display style and overlays from the Display menu on the right rail or the View menu.

| Style | What it draws | What can be switched |
|---|---|---|
| Wireframe | Edges, outlines and sketches | Hidden edges, grid |
| X-Ray | Transparent surfaces with dashed hidden edges | Grid |
| Shaded | Lit surfaces in the document's colors, with sketches | Edges (on), hidden edges, decals (on), grid |
| Visualized | Material finishes under studio lighting with a sun and floor | Edges, hidden edges, sketches, ray tracing (on), floor (on), grid (on), lighting |

<!-- figure canvas-xray | The Widget | --style xray --from 1,-2,0.8 --size 1200x700 | The Widget in the X-Ray style, its hidden edges dashed and the threaded shaft seen inside the column -->
<img src="figures/canvas-xray.avif" alt="The Widget in the X-Ray style, its hidden edges dashed and the threaded shaft seen inside the column">
<!-- /figure -->

**Transparency.** Glass, fused silica and quartz appear transparent in every style that renders surfaces. You can also set [opacity](../cadmium/reference.md#body-look-arguments) for an individual solid. Subsequent features don't inherit the setting.

Only X-Ray draws both sides of a transparent part. The back face often coincides with another part's surface. Drawing both at the same depth would cause flicker.

X-Ray draws each surface twice: as depth alone, which tells the hidden edges from the ones in view, and then in color over the lines. Two shaders don't put a surface at exactly the same depth, so the colored one is drawn slightly nearer the eye (`dimensionalInFront`). At the same depth it came out with holes and streaks.

**Sketches.** Nothing on the bench hides a sketch: where a solid is in front, its lines are drawn
again dashed. A picked sketch is drawn wider, in the selection's color and over everything, even
when it is hidden or used up.

### Finishes and decals

A material is what a body is made of ([Materials](materials.md)). A
[surface finish](../cadmium/features.md#surface-finish) is how some of its faces are left.
Visualized draws a face as finished: a polished face reflects, a blasted one does not, a mirror
coating hides what is behind it, and an anti-reflection coating all but stops the reflection.
View ▸ Color by Surface Finish colors each face by its finish, with a legend. Where two finishes
name one face, the later wins. A face name the solid does not have is not reported.

A [decal](../cadmium/features.md#decals) is a picture on a flat face or a cylinder. It stays on
its face through later features and edits upstream, and changes nothing of the solid.

- On a flat face up is as near the document's Z as the face allows, and Y on a level face.
- Selected, it has a handle at each corner and a knob to turn it. A drag stops on the face's
  middle and on tenths, a turn on steps of 15°. Command holds it to none of that. Each drag is
  one undo step.
- It is drawn as the face's own triangles cut to the picture, a hair off the face, so faces and
  edges are numbered and picked as without it. A section cuts it too.
- The ray tracers lay the picture's color over the face's own before the light is added up, so
  it is lit and shadowed as the face is. It does not yet shade what is behind glass.
- A drawing shows decals only when told to, on views that look at the face. STEP has no widely
  read way to place a picture, so an export leaves them out and says so.

## Lines

A line in RealityKit is one pixel wide and lies at the very depth of the faces it belongs to.
Drawn plainly it breaks into dashes and dots. Four things are done about it.

- **Drawn nearer.** An edge in view is drawn a hair nearer the eye than it is, so it does not
  win and lose by turns against its own faces.
- **Drawn four times.** A one-pixel line is whole only where it runs through the middle of a
  pixel. Each line is drawn where it is and three times round it, 0.75 of a device pixel off, a
  little over two pixels in all. The copies are instances of the mesh in one draw. As entities
  of their own they took a turn of a thousand parts from 17 ms a step to 29.
- **Picked lines are wider** by six more copies further out, and their dashes by six of their
  own. These are drawn four times as much nearer, since a face seen aslant is nearer the eye
  beside the line than at it. They are made when something is first picked, then switched on and
  off.
- **Outlines are widened to one side**, outward along the surface's normal. On the other side
  the surface itself comes round in front of the copies.

The outline of a curved face, where it turns away from the eye, is traced again as the view
moves. Each stretch knows which face it is on, so in a wireframe a picked face is seen by the
edges round it and its own stretches of outline.

RealityKit goes over a mesh again for each thing changed in it, which with hundreds of parts costs
more than working the lines out. So as little is changed as can be:

- **An outline is drawn with lines to spare**, of no length, and within the bounds of its whole
  part. A step of a turn then moves its vertices, and leaves its count and its bounds alone.
- **A parallel view is panned and zoomed without either.** Its outlines and dashes depend only on
  which way it looks, so they are not worked out again (`PartRecord.seen`).

What is picked is lit in the system's selection color. A shader's colors are fixed when it is
compiled, so this one travels with each material as its glow, which the shaders have no other use
for, and the materials are made again when the system's color changes. RealityKit tone-maps the
picture, lines included, so the color comes out a little muted.

## Light and floor

Visualized is lit by Studio, Blue & Red, Spotlight or Sunset. Each is a room, the lamps in it and
a sun. One picture of the room and its lamps lights all four renderers: RealityKit, its
reflection probe, and the live and offline ray tracers.

The lights are fixed in the world, placed for the isometric view a document opens in. Turn Model
in Fixed Lighting keeps them where the eye is instead, so the model turns under them as on a
turntable. They turn about Z alone, which leaves the sun above and the floor below. Renders
follow the same choice.

**The floor** fades into the canvas's color between 1.1 and 4.5 of the model's radii from its
middle, so it has no edge and no horizon. It is not drawn while the eye is under it.

- It is opaque and fades by shining with the canvas's color, because a blended surface takes no
  shadow in RealityKit.
- Its shader is in a Metal library of its own. Making a custom material costs main-thread time
  by the size of its library, and in the shared one it took `make drawing-spin` from 22 to
  about 29 ms.
- The ray tracers give the floor 2.7 of the sun and 0.6 of the room. Lit as the parts are, the
  shadow and the grid all but vanished on the light canvas. With this, the light floor is 0.925
  where lit and 0.79 in shadow, against RealityKit's 0.93 and 0.79.

**Reflections without ray tracing.** The model is pictured from its own middle, and from the
middle of each of up to eight shiny parts, and the parts are lit from those pictures. A
reflection is right on a small part and drifts on a long one, and nothing reflects itself.

## The live ray trace

Where the machine has Metal ray tracing and MetalFX's temporal denoiser, Visualized is ray traced
as the canvas is worked in. There is one way of drawing, turning or still, so nothing jumps when
the view stops.

1. The render's own kernel follows two paths of light through each pixel of a smaller picture,
   of at most 600,000 pixels, and fewer if frames come late. Two paths through half as many
   pixels each way come nearer the still than one through all of them, for less than half the
   work.
2. The denoiser makes the canvas's picture of that, up to three million pixels, from what the
   kernel says of the surface behind each pixel and from the frames before.
3. A view that has stopped is drawn for forty more frames, while the denoiser still learns from
   them, and then left.

- **Edges keep with surfaces.** A turned view would reach RealityKit a frame or two before its
  ray-traced picture. So RealityKit's camera, the parts being dragged and the gizmo are moved
  only when the picture of that step is handed to the screen.
- **RealityKit draws the solids as depth only**, over the traced picture, so handles, edges and
  sketches are still hidden by what is in front. What is picked, lined up with or faded is
  tinted by the tracer.
- **A drag moves matrices, not triangles.** Everything that stands is one acceleration
  structure, and each lot of parts moved together is another. After the first step only the
  structure that says where each stands is made again. On a thousand blocks that takes the
  tracing thread a millisecond or two.
- **A resized canvas** stretches the denoiser it has until it has been one size for ten frames,
  since making one takes several frames' time.
- **A step is asked for only in the build the canvas was last handed.** A build can come in while
  its thing is gliding, and the moves then change a moment before the model does.

It is not used while a sketch is open, faces are colored by finish or a study's results color the
parts.
View ▸ Ray-Traced Render… (⇧⌘R) is the exact still: every part reflects the others and itself,
and it sharpens over a few seconds. A render leaves the graphics alone for 0.3 s after a canvas
last had a frame to draw.

## Moving the view

| | Trackpad | Mouse | Touch screen |
|---|---|---|---|
| Turn | Two fingers | Right button | Two fingers, going the same way |
| Slide | Two fingers with Shift | Right button with Shift, or the middle button | One finger, begun off the parts |
| Zoom, about the pointer | Pinch | Wheel | Pinch |
| Roll | Two fingers twisted | | |

A trackpad or a mouse on an iPad does as on a Mac, but for the two-finger double tap that fits
everything: iPadOS does not report it.

**On a touch screen, a pinch holds the model.** What is under the fingers stays under them as they
move together, apart or along. Two fingers are told apart in their first few points: going the same
way they turn the view, and otherwise they hold it. They do not do both, because a pinch is never
quite even and would turn what it holds. A finger that lands or lifts part way changes between
these from where the view is. The last of two to lift slides nothing for 0.08 s, since two never
leave at the same instant. While a sketch tool draws, one finger is the pointer and two only hold.
A second finger takes the first one's point back, and the one left when it lifts does nothing.

**A finger drags the part it lands on,** as a press with the pointer does
([Assembly](assembly.md)), and a tap picks the face or edge under it. It drags a tool's arrow and the
gizmo's handles too. Begun anywhere else it slides the view, and so it does on a part that is
anchored, or on any while Drag Parts is off. Nothing moves until a finger has gone 10 points, so two
that land on a part move the view. A second one that lands while a part is being dragged puts the
part back and has the view. One held still on a part opens its menu, and drags nothing after that.

**In a sketch on an iPhone,** a finger drags a point or a dimension's number, having no Pencil to. On a
line it slides the view. Two quick taps are the double-click: on a dimension's number, they open it to
be typed over.

**An Apple Pencil is the pointer.** It selects, draws and drags, and does not move the view. A double
tap on its side and a squeeze do what Settings ▸ Apple Pencil on the iPad has for each:

| Set to | In a sketch | On the model |
|---|---|---|
| Switch between current tool and eraser | The eraser, and back to the tool before it | The same: a touch deletes the feature that made the face, or a sketch |
| Switch between current tool and last used | The drawing tool, and the select tool | Nothing |
| Show color palette, ink attributes or contextual palette | The palette | The palette |

The palette opens at the tip, for what is under it. In a sketch it has the constraints the selection
can take and the drawing tools. On the model it has what the left rail would do to the selection,
and with a tool in hand, Cancel and Done. Fit is always in it but over a drawing. Dimensional has no
settings of its own for these.

A turn is a trackball's: the model follows the hand about the screen's own axes, over the top and
under the bottom. Nothing keeps Z upright. The view cube and the standard views put it straight.

**It stops on square views.** Turned slowly to within 2.5° of a view square to the document, the
view stops on it, stays while the hand goes 4° further, and goes on from there. At more than 60
points a second it does not stop, nor while coasting. A drag that sets out from a square view
leaves it at once. Command turns freely.

**The view cube** has 26 places to click. The view turns the least way round, then rolls only as
far as puts a document axis up the screen, whichever is nearest. The cube can be dragged, and
View ▸ View Cube hides it. Corners are cut deeper than edges so that they are as easy to hit as
the faces.

**Home**, on the right rail, turns to the home view and frames the whole model in one glide.
Right-click or hold it to choose another home view (Dimetric until then), Fit All or Fit
Selection. In a sketch it frames the sketch.

**A glide** takes its steps from the display, one a frame, and starts and ends at rest, with no
jolt. Between perspective and orthographic the field of view narrows as the camera backs off, so
what is looked at keeps its size. The pace is in Settings. A display that is asleep calls
nothing, so a timer steps the glide then, and checks that watch one pass with the Mac locked.

**What the hand is told.** A trackpad that can tick does when something in hand arrives where it
belongs. One feel is for coming into line with something that is there, such as a sketch point on
an end or the view square to the document. The other is for a mark on a scale, such as a round
number of millimeters. It ticks on arriving and never on leaving, and what catches a thing holds
it a little further than it took to catch it, so nothing ticks twice at an edge. A mouse feels
none of it, so a tick is never the only sign.

**Round numbers** depend on the view: whole millimeters zoomed in, then fives, tens and fifties.
An arrow is caught by one from within a few points, and otherwise stops on tenths. The gizmo has
steps of its own, chosen in Drag Steps on the rail. Command lets a drag go anywhere. How parts
line up as they are dragged is in [Assembly](assembly.md).

## Picking

- A click picks a face, an edge or a solid. Shift or Command adds to the selection, or takes out.
- Faces can be picked in every style. In Wireframe a face is lit by the edges round it, and a
  dashed edge behind it can be picked while hidden edges are shown. In X-Ray a lit face is drawn
  more solid than the rest.
- Option-click picks the whole body, as its row in the list does.
- In a sketch a click picks a piece, or lets it go, with no key held.
- A drag draws a rectangle, or a lasso if View ▸ Drag to Select says so. It picks the bodies that
  lie wholly inside it, or the pieces of the open sketch.

Only the built model is picked from. Nothing drawn in its place meanwhile can be picked,
measured, cut or exported.

## The grid

A sketch's plane, a plane being chosen, an empty model's floor and, when turned on, the ground
under a model in the styles without a floor all have one grid. It is spaced by powers of two: the
largest below a tenth of what the view shows either side of its target, with every fourth line
stronger.

Each step is half the one before, so zooming in only subdivides. Lines already there stay where
they are, and new ones come in between them over the first four tenths of the way to the next
step. Steps of 1, 2 and 5 cannot do this, since a grid of 2 is not a grid of 5 with lines added.

The grid runs out to five times what the view shows either side, fading. The lines over a sketch
are drawn by SwiftUI and the ones under a model by the floor's shader. SwiftUI blends a color as
it is stored and RealityKit in linear light, so the shader asks for the opacity that comes to the
same color.

Visualized's floor is ruled differently, in tens: lines a fifth to a fiftieth of the view apart,
every tenth strong. A sketch that is open has its own grid and hides the one under the model.

## Section view

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-Cutaway-dark.avif">
  <img src="../screenshots/Dimensional-Cutaway.avif" alt="The Widget cut open through its shaft, the cut faces hatched, with the section's bar at the foot of the canvas">
</picture>

View ▸ Section View (⇧⌘X) cuts the model open at a plane square to X, Y or Z. A bar moves the
plane, flips the side that is kept, puts it on a datum plane, and closes it. The first cut goes
through the middle, square to the axis the camera looks most nearly along, with the near side
taken away. Where two axes are as near, Y comes before X and X before Z.

**The cut is made on the triangles, not by the kernel.** Each solid's triangles and edges are
clipped at the plane, and the opening is filled by sweeping across its outline. That takes
milliseconds, where a kernel boolean on a threaded screw takes up to half a second, so the plane
follows the slider. The cut face is as exact as the tessellation. Its hatching is drawn in screen
space and keeps its spacing at any zoom. Drawings cut their section views by the same code.

**It belongs to the window.** Volumes, names, the selection and the file are untouched. A study
is the exception, and keeps the cut its results are shown at ([Studies](studies.md)).

**The cut slides in.** It starts outside the model and sweeps through what it takes away, and
goes back the way it came. Between two cuts that face alike it moves along. Between two that do
not, one goes out over the first half and the other comes in over the second. The slide runs on
the same clock and easing as a glide of the camera, so the two arrive together. Reduce Motion
does both at once, and dragging the bar sets the plane directly.

**A sketch cuts the model at its own plane.** What is on the side the sketch is looked at from is
taken away, and its lines lie on the cut face, whose hatching is faint. The bar's own section is
back when the sketch closes. A sketch with all of the model in front of its plane cuts nothing,
rather than everything. ⇧⌘X turns the cut off for that sketch, and Settings for every sketch.

## Drawing less while the full result is on its way

The canvas never keeps the user waiting for a big model to be built or drawn. Interim geometry is
the same solid drawn more roughly for a moment. It is not a stand-in as an import has one, which
is a solid of the document ([Import and export](import-export.md)).

| While | The canvas draws |
|---|---|
| A build runs | The last good model. A part is uploaded again only when its revision changes |
| The view moves on a big model | Coarser meshes of its big parts |
| A document opens | The meshes kept from its last save, or else each solid as soon as it is built |

### Coarser meshes while the view moves

Settings ▸ General ▸ Detail while the view moves:

| | Models over | Parts over | Keeps about | At least |
|---|---|---|---|---|
| Off | never | | | |
| Light | 1,000,000 triangles | 5,000 | 1/4 | 1,000 |
| Medium, the default | 400,000 | 2,000 | 1/8 | 500 |
| Aggressive | 150,000 | 500 | 1/20 | 200 |

- **How it is made.** Vertices are gathered into the cells of a grid, each face's apart, so sharp
  edges stay sharp and face numbers hold. All the faces' vertices in a cell share one place, so no
  crack opens. It is quick and never fails, which matters more here than the quality a quadric
  decimation would give.
- **When it is made.** After every upload, away from the main thread, a part on each core. The
  meshes go onto the GPU for at most 4 ms a turn of the main thread, since 400 at once took
  180 ms.
- **When it is drawn.** From the first step of a change of view until it has been still for
  180 ms. Dragging a part coarsens nothing. A part in a study's colors is left in full, since its
  coarse mesh would have none.
- **What it buys.** Mostly the outlines, which are traced on the main thread at every step. They
  are traced round the coarse meshes in motion, and round the full ones away from the main thread
  at rest.

### Meshes kept between openings

Saving a document keeps the meshes it was drawn with in `~/Library/Caches/Dimensional/Meshes/`,
and opening it draws them until the first build is in.

- **Only a picture.** The session's model stays empty until the build, and the kept parts are
  numbered from -2 down, which no object of a document is.
- **Not in the package.** They change with every save and are nothing of what the document is, so
  git and sync never see them.
- **Named for the files.** The key is a SHA-256 of every file of the document that is not hidden.
  Changed by an editor or a `git pull`, the document has another key and nothing kept for it.
- **Kept only when whole.** A save keeps them when the model on screen is all of what is saved,
  not during a build or under a section, a roll-back or a tool's preview. It drops those of the
  files it replaced.
- **Optional.** The folder is held under 256 MB, the longest unused going first, and any unused for
  thirty days. A damaged file, or one of an unknown version, is ignored.
- **Small.** A part over 2,000 triangles is kept at about an eighth, and the whole is compressed.
  The format is set out in `MeshCache.swift`.

### The first picture

With no meshes kept, the first build shows its parts as they come. This holds whenever there is no
model on screen to keep, including a big import into an empty document.

- The evaluator tells of each solid likely to be drawn: its box once built, and its mesh once
  drawn. What is drawn is known only when the whole history is built, so this is a guess. A wrong
  one costs a box shown for a moment.
- Solids built from nothing are built at once, a core each, and each is drawn on the same core
  straight after. A solid built from others is a see-through box until the rest is drawn.
- The canvas is given the picture at once, then again at most every 100 ms, and it is swapped for
  the model whole.
- A mesh arrives as it was built, with its placement beside it. The canvas keeps the mesh of a part
  whose revision has not changed, so one that arrived already moved would be moved twice.
- RealityKit goes on drawing a surface that was see-through as flat white once its material is
  solid. A surface whose way of being drawn changes therefore gets a new entity.

## Design decisions

| Decision | Reason |
|---|---|
| The camera, the grid and coarse meshes are the canvas's alone | A window that followed every turn of the view would make its rails and lists again at each step |
| The last good model stays until the next is whole | An edit to one feature of a thousand redraws only what it touched |
| Interim geometry is kept apart from the model | One is what the model is, the other how fast a picture of it can be drawn |
| The section is cut from triangles | A kernel boolean is too slow to follow a slider |
| The denoiser runs in motion and at rest | A quick picture that a better one takes over from would jump |

## How it is checked

`make spin` turns `Examples/Icon.dimensional` and a thousand blocks
(`Tests/Fixtures/Many.dimensional`) in a window. It fails if the median turn of the main thread
takes over 25 ms, a frame being 16.7, or if the window is made again more than a few times.
`make drag` drags one of the thousand. It fails if the main thread works longer than that in a
step, or if the window or the canvas is made again more than a few times. On CI, which draws on a
virtual GPU, 100 ms is allowed.

`TurntableTests`, `CameraTurnTests` and `DragStepsTests` cover the view and drags, `PickingTests`
picking, `SectionPlaneTests` and `StudyViewTests` the cut and its slide, `MeshCoarseningTests`,
`MeshCacheTests` and `BuildArrivalTests` interim geometry, `DecalTests` decals, and
`TransparencyTests` opacity.

**A turn of the view.** 400 curved parts, 4.4 M triangles, on a MacBook Air shared with other work.
Each is the median time of a step, then the 95th percentile.

| Style | Full meshes | Coarse while turning |
|---|---|---|
| Wireframe, debug build | 425 ms | 150 ms |
| Wireframe, optimized | 102 / 146 ms | 82 / 104 ms |
| Visualized, optimized | 27 / 37 ms | 16.7 / 26 ms |
| Shaded, optimized | 16.7 / 18.7 ms | 16.7 / 18.1 ms |

The coarse meshes, 360,000 triangles in all, take about 5 s to make in a debug build. What is left
of a wireframe step is RealityKit refilling 400 outline meshes.

**Changing less of each mesh.** 400 cylinders on an M5, optimized, hidden edges shown. Main thread a
frame, before and after an outline had lines to spare and a parallel view kept its lines.

| | Before | After |
|---|---|---|
| Wireframe, orbit | 49 ms | 34 ms |
| X-Ray, orbit | 55 ms | 38 ms |
| Wireframe, parallel, pan | 49 ms | 12 ms |
| X-Ray, parallel, pan | 55 ms | 15 ms |

**The first picture.** 400 spheres and tori, 7.2 M triangles, in a debug build on a busy machine.

| Whole build | First solid told of | Half the meshes in | First picture | Whole model shown |
|---|---|---|---|---|
| 4.9 s | 0.10 s | 1.9 to 2.7 s | 0.16 to 0.30 s | 4.3 to 4.8 s |

Showing parts as they come costs the build nothing that can be told from noise: 5.2 s with it and
4.9 s without. `dimensional-probe --arrivals FILE` gives the evaluator's side of this.

### Switches

All are for debug builds. A snapshot is `DIMENSIONAL_SNAPSHOT=out.png Dimensional FILE`, a picture
of the canvas alone.

| Switch | What it does |
|---|---|
| `DIMENSIONAL_SPIN=6` | Turns the view for that many seconds and says what each step cost. `_CHECK=1` makes it a test, with `_LIMIT_MS`. `_STYLE` sets the style, `_EDGES=1` draws edges, `_FILLS=1` fills the screen, `_SETTLE` waits longer first, `_RENDERS=1` has a render sharpen meanwhile |
| `DIMENSIONAL_DRAG=4` | Drags a solid for that many seconds. It edits the document, so give it a copy. `_CHECK`, `_LIMIT_MS` and `_STYLE` as above. `_SNAPS=0` lines nothing up, `_DROPS` picks up and puts down again, `_SHOT=out` pictures it, `_IN_PART=1` drags in an active part, `_GLIDE=1` glides it back |
| `DIMENSIONAL_ROUGH_FROM=999999999` | The triangles a model needs before it is coarsened. This many turns it off |
| `DIMENSIONAL_OPEN_PROBE=1` | Says how long after launch a document was drawn, and built. `save` also saves it, which keeps its meshes |
| `DIMENSIONAL_MESH_CACHE=DIR` | The folder for kept meshes. A probe or scenario keeps none without it |
| `DIMENSIONAL_FIRST_PICTURE=1` | Says when the first picture went to the canvas, and when the whole model did |
| `DIMENSIONAL_TIMING=1` | With `dimensional-probe FILE`, times a section square to each axis and slanted |
| `DIMENSIONAL_HAPTICS=1` | Prints each tick asked for |
| `DIMENSIONAL_SNAPSHOT_STYLE`, `_LINES`, `_VIEW`, `_PROJECTION`, `_ZOOM`, `_APPEARANCE` | How a snapshot is drawn |
| `DIMENSIONAL_SNAPSHOT_SECTION=y:15:flip` | Cuts the model open in a snapshot |
| `DIMENSIONAL_SNAPSHOT_FACE=3`, `_HOVER=3`, `_PICKED=whole` | Lights a face as picked, a face under the pointer, or the first part picked whole |
| `DIMENSIONAL_SNAPSHOT_FINISHES=1`, `_SKETCH=NAME` | Colors by finish; shows a sketch as its editor does |
| `DIMENSIONAL_SNAPSHOT_RAYTRACE=N` | The ray-traced still, after N passes |
| `DIMENSIONAL_SNAPSHOT_LIVETRACE=N` | The live trace, N frames after the view stopped. `_TURNED=N` turns it first, `_MOVED=0.5,0,0.2` drags the first solid that far in the model's radii, `_MOVED_PARTS=N` the first N, `_FADED=1` fades the rest |
| `DIMENSIONAL_SCENARIO=glide`, `cube`, `decal`, `sketchsection` | With `DIMENSIONAL_SNAPSHOT=out`: records glides as strips and tables, draws the view cube, handles a decal, and goes through a sketch's cut. `-sketchSection NO` is as with the setting off |
| `DIMENSIONAL_WINDOW_PROBE=shot` | Pictures the window from the screen, before and after X-Ray and Wireframe. `DIMENSIONAL_PROBE_PICK` names features whose bodies are picked first, `DIMENSIONAL_PROBE_STYLE` the style, and `DIMENSIONAL_PROBE_IN_SIGHT=1` brings the window in front |

## Limitations

- A part far away, or small on screen, is not drawn coarser at rest.
- Without kept meshes, no box can be shown for a solid before it is built, since nothing says how
  big it is. Instances and sketches come only with the whole build.
- An edit does not start the denoiser again, so the frame after one still leans on those before it.
- A section slides in steps that are each a build.

## Source files

| File | What is in it |
|---|---|
| `Sources/App/ModelCanvas.swift` | The canvas's view: gestures, picking, what is handed to the scene |
| `Sources/App/CanvasScene.swift` | The RealityKit scene: parts, lines, floor, coarse meshes |
| `Sources/App/CanvasMaterials.swift` | The shaders and materials, the lighting, and both grids |
| `Sources/App/CanvasPalette.swift` | The canvas's colors, and the system's for what is selected |
| `Sources/App/EnvironmentProbe.swift` | Reflections without ray tracing |
| `Sources/App/LiveRayTracer.swift`, `LiveRayTraceView.swift` | The live ray trace, and its layer under RealityKit's |
| `Sources/App/RayTracer.swift`, `RayTracerDecals.swift` | The kernel both ray tracers use, and the still |
| `Sources/App/CanvasInput.swift` | Mouse, trackpad and fingers, as gestures |
| `Sources/App/Viewpoint.swift`, `CanvasCamera.swift`, `CameraMove.swift` | The view, its styles and standard views, and glides |
| `Sources/Core/Turntable.swift`, `DragSteps.swift` | Turning and catching; round numbers |
| `Sources/Core/FingerDrag.swift` | What fingers do to the view as they land, move and lift |
| `Sources/App/PencilTools.swift` | An Apple Pencil's palette, and the eraser |
| `Sources/App/ViewCube.swift`, `Haptics.swift` | The cube; ticks |
| `Sources/Core/Picking.swift` | What a ray strikes |
| `Sources/Core/MeshSection.swift`, `Sources/App/SectionBar.swift` | Cutting triangles at a plane; the section's bar |
| `Sources/Core/StudyView.swift` | How a cut slides, `SectionSlide` |
| `Sources/Core/MeshCoarsening.swift` | Coarser meshes |
| `Sources/Core/Script/MeshCache.swift` | Meshes kept between openings |
| `Sources/Core/Decal.swift`, `DecalPlacement.swift`, `Sources/App/CanvasDecals.swift` | A decal's patch, its handles, and drawing it |
| `Sources/App/CanvasSnapshot.swift` | A picture of the canvas off screen |
| `Sources/App/SnapshotLauncher.swift` | The probes and snapshots |
