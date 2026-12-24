# Studies

[Stress](stress.md), [dynamics](dynamics.md) and [thermal](thermal.md) studies share a grid of cubic cells, a scheduling system and controls for viewing results. [Optics](optics.md) uses ray tracing instead of a grid.

See [Studies](../cadmium/studies.md) for the Cadmium syntax.

## Working in a study

Open a study to replace the modeling tools on the left rail with study controls. Click **Done** to return to the model.

- **Find a study** under Mechanical for stress, modes, shock, vibration and drop, or Heat for thermal studies. Expand its row to see fixtures, loads or heat inputs. A thumbnail below the row previews the result.
- **Open a study** by clicking its row, eye icon or any of its inputs. The + button creates and opens a new study. Results appear on the parts alongside fixtures and loads. The left rail shows the available inputs and Done. The right rail identifies the study type.
- **Close a study** with Done, the study tile on the right or Escape when nothing is selected. The parts return to their original colors and shapes.

The document remembers the open study when saved. Undo reverses opening or closing it. Only one study can be open. Opening one closes any open sketch, modeling tool, drawing, bill of materials, render or Light, and switching to any of those closes the study. The same rule applies to mouse actions, keyboard shortcuts, menus and Undo.

### Selecting components for a study

By default, a study includes every part, even parts added later. To limit the study, select bodies, parts or instances before creating it. Excluded components appear at 0.12 opacity. They contribute no mesh, support or load.

Deleting a part removes it from studies that reference it. Deleting the last explicitly selected part restores the default scope of all parts.

### What a condition is on

A fixture, a load and heat each keep one list of what they are on: a part whole, or some
of its faces.

- For a fixture or a load, a part whole means all its faces. For heat it means its volume.
- A force on several entries is one force, shared by area. A power is shared by volume
  among whole parts and evenly among faces.
- Faces are held by reference, so they follow later edits as a shell's or a decal's do. A
  face an edit removed is said to be gone.
- A condition belongs to one study. Two studies of the same parts are each held and loaded
  in their own way. One that is added goes to the open study, or with none open to the one
  that is solved. Deleting a study deletes its conditions.
- A condition on a part the study leaves out says so.

In the Inspector the list comes first, before the kind and the figures, and so do the
study's own parts. That order is the rule for every feature's editor: what it is picked
from, then its settings. The target in the list's header takes faces clicked on the
canvas, on any part, and bodies picked by their rows. A second click takes one off.

## Solving

**A build never waits on a study.** It ends as soon as the model is built. It draws a
study's results where they are of the parts as they are now, and otherwise leaves the
parts in their own colors and hands back what there is to solve. So dragging a part is as
quick with a study in the document as without one: 4 ms a step on The Widget either way.

"As they are now" is judged by a key of everything the answer depends on: the solids where
they stand, their materials, the conditions and the study's settings. Moving the camera,
changing what the parts are colored by, or editing a part the study leaves out solves
nothing.

| Rule | Detail |
|---|---|
| When | Once builds have been quiet for 0.3 s for the open study, 2 s for another |
| Which | The open study first. With none open, the first mechanical study that is not suppressed, and the heat study it takes its temperatures from or else the first, so the sidebar and Inspector have something to say |
| One at a time | A study that is not open is set aside when the open one wants solving, and solved again after from the start |
| How urgently | The open study as the user's own work (User-initiated), another on what the Mac has spare (Background) |
| Builds first | While one runs, the study under way drops to Background and none begins |
| Overtaken | A mechanical study whose parts have moved on is stopped partway. A heat study is let finish and its answer dropped |

Setting a mechanical study up, which means tessellating the parts with conditions and
sampling their faces, is done apart as well: at 96 cells on The Widget it takes half a
second. The open study's fixtures and loads are drawn from it as soon as it is done, and
meanwhile from the last one while the parts they are on have not changed.

**Play and pause.** A window opens paused. The Solve tile, on the right rail while a study
is open, plays and pauses all solving. Paused, nothing is solved, but an answer kept from
before is looked for and shown, and the open study is still set up so its conditions can
be drawn. The tile says which it is: Solving, Waiting, Up to Date, Out of Date or Paused,
or names the other study being solved.

**Progress.** The tile's symbol gives way to a ring that fills as the open study is
solved. The kernel calls back with a share from 0 to 1 that never goes back. The answer to
that call says whether to go on, which is how a study is stopped, and at each call the
solving thread takes the urgency the window now asks for. Heat reports nothing, so its
ring only turns.

A picture, a test, a scenario and the command line solve in the build and wait for the
result. An agent's `solve` works apart from it: see [Agents](agents.md).

## What is kept

Three things are kept so that nothing is solved twice. None is in the document.

| Kept | Where | Under what | Room |
|---|---|---|---|
| The answer | `~/Library/Caches/Dimensional/Studies`, a file each | The whole question | 1 GB |
| What the parts fill of the grid | Memory | The solids' own numbers and the grid | 4 grids, 1 GB |
| A stress study's multigrid | Memory | The elements, materials and held directions, compared exactly | 3, 1 GB |

[Modes](dynamics.md#modes) are kept in memory in the same way.

**Answers.** A document that opens with a study open shows its results as soon as its
parts are built, and a change taken back shows what it showed before.

- What is kept is what the kernel returned, compressed: 2.3 MB for the bracket fixture at
  96 cells. Part names, worst values, notes and colors are worked out again from the
  document, since the features' ids are made anew at every reading.
- The name is a SHA-256 of the kind of study, the kernel's version, the question as text,
  and every solid as its measures and its faces' triangles to an eighth of a cell.
  Measures alone would not do: a pocket turned in place changes none of them.
- Nothing of the document is in the name, so two documents that ask the same thing share
  an answer.
- Past 1 GB the answers longest unused go, down to three quarters of that. So does any not
  used for thirty days. The system may empty the folder at any time.
- A damaged file, or one whose size does not fit the grid, is ignored and the study
  solved.
- Tests, scenarios and the command line keep none, so they solve what they show. The
  variable `DIMENSIONAL_STUDY_CACHE` names another folder, or `none`.

**Set-up.** A study solved again with only its loads, acceleration or warmth changed takes
the cells and the multigrid from the last and only solves. A changed fixture or material
makes a new multigrid; a rebuilt part is a new solid and is cut again. The answer is the
same to the last bit as solving from nothing. On a bracket of 256 × 64 × 64 cells the
set-up falls from about 1.8 s to 0.05 s, out of a solve of about 7 s. A heat study keeps
only its cells, about a tenth of its work, because its operator holds what its loads
change.

## A study's own view

A study keeps the camera its results are looked at from and the cut they are shown at. A
stress worth showing is often inside a part, seen from one side.

- Opening a study glides the camera to its view, with its cut sliding in. Leaving glides
  back to where the model was being looked at and slides the cut out.
- While it is open, wherever the canvas rests for 350 ms becomes its view. A study with no
  view yet is given none until the canvas is moved, so opening a document does not edit
  it.
- A view given any other way, by an edit or a file changed on disk, is where the canvas
  goes.
- The view is no part of the question. Changing it builds and solves nothing.
- **Looking is no step of Undo's.** The view is saved with the document, but a step for
  every place the camera rested would bury the real edits. Undo of anything else leaves
  the view where it is.

Two things follow from keeping a view outside the undo manager, and both are done by hand.
The platform learns that a document has changes only from an undo step, so the document is
told directly that it has something to save; one never saved has nobody to tell, and its
view goes out with the next save. And an undo step holds the whole document as it was, so
taking one back puts the present views on it first. A render's camera is a step, because
there the camera is the picture.

## Reading the results

- **Color map**, on every studied part, of the chosen quantity, with a legend of its
  range.
- **Probe**: the value under the pointer, wherever a part is colored.
- **In section**, the face the cut makes is colored too, read inside the solid. It is the
  way to see how deep something goes.
- **Figures**: the worst values are at the top of the Inspector while the study is open,
  and each part's are in the report below its settings.
- **Sidebar picture**: the last results of each study, kept under its row until it is
  solved again.

The rest is for mechanical studies.

**Highlight.** The most stressed tenth of the parts is drawn a little lighter with a white
ring where it begins. A slider on the legend, or Highlight in the Inspector, sets the
share, from 0.1 % to all. For a factor of safety it is the least safe share. It is a share
of the parts, counted by the grid's nodes, and not of the colors' range: at a sharp inside
corner the largest value is one node that reads high, and the visible surface may come
nowhere near it. The least value is not marked, since it is nearly always somewhere
nothing is asked of the part.

**Isosurface.** The Isosurface tile draws the parts see-through, with the highlighted
share solid inside them. The solid is cut from the study's own cells, each in six
tetrahedra, and closed by the parts' own faces where those are beyond the level. A section
cuts it too.

**Deformed shape.** The parts are drawn moved, exaggerated so that the largest
displacement is 5 % of the parts' size. The Inspector sets another factor; 1 is true size.
With it a faint **ghost** of the parts where they were is drawn, which can be seen and not
picked.

**Yield stripes.** Wherever a part is stressed past what it may bear, it is striped red
and white over its colors. Stripes are no color of the scale, whose own top is dark red.
They are drawn unlit, at a fixed width on screen. How much a part may bear is under
[Stress](stress.md#yield-and-factor-of-safety).

**Fine enough to show it.** A mesh made to draw a shape has a flat face in two triangles,
and colors at its corners say nothing of what lies between. The parts a study colors are
therefore drawn in triangles no longer than two of its cells, halving their sides until
they are, or until the part has 150,000 triangles. The bracket fixture goes from a few
hundred to about fifty thousand. This is done once for a part. What each vertex is drawn
with is found in one pass on every core and kept while the part and the settings are the
same: on The Widget at 96 cells, 188,000 triangles, the build that draws a study just
solved takes 0.4 s, and one after it 7 ms.

## The grid

Every study is solved on one grid of cubes. The resolution is how many cubes the longest
side is cut into: of the parts' box for a mechanical study, of the studied space for a
thermal one. Rays cast along all three axes measure how much of each cube each part fills.
In a mechanical study the parts' low sides lie on planes of nodes, so that a face square
to an axis there does too.

| | Cubes, chosen | Tetrahedra fitted to the solids |
|---|---|---|
| Meshing | None. Any solid that rays can be cast at works, imported STEP included | Needs a volume mesher robust on thin walls, sliver faces and tangent blends. Dimensional has none, and writing one is a project of its own |
| Parts that touch | Found by themselves: they fill neighboring cubes, which share nodes or faces | Need conforming meshes or tied constraints at each interface, and the interfaces found first |
| Solving | Every element is the same cube, so no global matrix, and multigrid is natural | General sparse system |
| Curved faces | A staircase. Peak stress there is within about 5 % on a fine grid, 10–15 % at eight cells to the radius, worse with fewer | Followed, so excellent for each unknown |

The staircase is kept small by counting a cube only for its real share of material, and
for heat by scaling each cube's faces to the solid's measured surface. The studies, their
conditions and their tests say nothing of cubes, so a fitted mesh, still the better answer
for stress concentrations, could replace the solver behind them.

## Limitations

- Parts closer than a cube touch, even if they do not quite.
- The grid is not refined where a part is thin or a feature small. It is halved whole for
  the multigrid, and a finer patch would need hanging nodes in the elements, the levels,
  the coarsest solve and every reading of a result. Raise the resolution, or study the
  part with fewer about it.
- The color scale runs from the least value to the largest, so a singular corner washes
  out the rest. The highlight and the probe are the better guides.
- The resolution goes to 256 cells along the longest side.

## How it is checked

- `StructuralTests` covers studies of some of the parts, conditions being a study's own,
  one study open at a time, solving apart from the build, and the open study going first.
- `StudyCacheTests` reads an answer back as written, finds the same study of renamed parts
  by a second evaluator, solves again for a changed load, size or grid, refuses an answer
  of another size, and holds the folder under its limit.
- `StudyViewTests` covers the view.
- Two kernel tests hold a study solved from what was kept equal, to the last bit, to one
  solved from nothing.
- The scenarios `studyparts` and `studypictures` run and picture them in the app.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/StudySolving.swift` | Solving apart from a build: the work, its order, stopping it |
| `Sources/App/StudySolver.swift` | When a window solves which study, and how urgently |
| `Sources/App/StudyMode.swift` | Opening, leaving, one thing worked in at a time |
| `Sources/App/LoadedList.swift` | The lists of what a study is of and a condition is on |
| `Sources/Core/StudyCache.swift` | Answers kept on disk |
| `Kernel/src/thermal/kept.rs` | What the solids fill of a grid, kept in memory |
| `Sources/Core/StudyView.swift`, `Sources/App/StudyViewing.swift` | A study's own view, and the canvas following it |
| `Sources/App/StudyPictures.swift` | The small pictures in the sidebar |
| `Sources/App/Workbench.swift` | The rails, with the Solve, Isosurface and study tiles |
| `Sources/App/CanvasMaterials.swift` | The shader: colors, highlight ring and yield stripes |
