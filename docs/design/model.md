# The model

Dimensional builds a model by evaluating its feature history in order. On subsequent builds it can reuse earlier results. Stable face and edge names let later features refer to the same geometry after an edit.

See [Bodies and parts](../cadmium/bodies.md),
[Features](../cadmium/features.md), [Faces, edges and vertices](../cadmium/faces.md) and
[Named values](../cadmium/values.md) for the Cadmium syntax.

## The history

The document stores a flat sequence of sketches, extrusions, primitives, Boolean operations, fillets, patterns and moves. The [springrep](https://github.com/springcraft-ai/springrep) kernel evaluates each feature against the solids produced so far. Storing only the features prevents a saved copy of the geometry from falling out of sync.

A **body** is its first solid and everything built onto it. The first feature sets its name and placement. These also belong to the body, based on what uses them:

- the sketches it is made from. A sketch that two bodies are made from is in the first, but one
  that a hole goes on from stays with the hole where the screw goes in
- a datum made from the body that the body is then built from, such as a plane off one of
  its faces that the next sketch lies on
- a solid made on the body that the body then uses up, which is a body inside it
- an instance, or a pattern of bodies, that only this body uses up as a tool

A sketch, a datum or a solid that nothing in the body uses yet is in the body because its
feature says so.

Bodies nest one level: a body made inside another has no bodies inside it. It stands where
the outer one does.

## How a build runs

### Order

Dimensional works out the build order from the references between features, so you don't have to arrange it.

- Inside a body, the order written is the order built, and a feature names only what is
  before it.
- A body is built whole. Whatever names something in a body, from outside it, is built
  after all of that body and finds it finished. So a sketch on a body's face lies where
  the face ended up, whatever was done to the body after the sketch was drawn.
- Outside bodies, the written order is kept where nothing says otherwise.

The history itself is kept in this order when it is read, after every change and before it
is written, so what is on screen is what is saved.

**Bodies that need each other are built in turns.** A lid made from a box, and then holes
in the box made from the lid, cannot each be whole before the other. One body is begun and
goes on for as long as its next feature has what it names; then a body begun earlier goes
on, or the next one is begun. Each is as near whole as the others let it be. In the text
each is still written whole in its own braces, and reading puts the turns back the same.
Where a feature cannot be built in its turn but a later one in the same body can, the
later one is built first and is written first from then on.

**A circular dependency has no order.** The document still opens. Each feature in the ring
fails and says so by the shortest way round, naming the bodies and a feature of each:
"Circular dependency between Box and Lid: base in Box needs lid, and rim in Lid needs box.
Neither can be built first." The inspector says each ring once and does not count its
features among the other failures.

The sidebar shows what other bodies are built from the picked or active one, and what it
is built from, as thin lines in the right margin of the Model rows: flat where a line
leaves what is built from, an arrow where it reaches what is built from it. Only the
picked body's lines are drawn, at most six side by side, since all of a document's at once
are more than can be followed.

- Each row draws its own piece of a line, and the pieces meet. On a Mac a row draws a little
  past itself, over what the list leaves between rows. On an iPad and an iPhone the list sets
  rows in by much more, so there a row is as tall as its cell and has that space in itself.
- A Mac keeps room for three lines in a model that has any to show, so that names do not move
  as bodies are picked. An iPad's sidebar is too narrow for its type to keep room for lines
  that are not there, so names give way only while there are some.
- On an iPad and an iPhone a row is one line of text, and *Active* or *Empty* after a name is
  left out where the whole name would not fit before it.

### Incremental rebuilds

The evaluator keeps each feature's result under a key: the exact operation, and the
revisions of the solids it was made from. On the next build, a feature whose key is
unchanged is not run again. An edit therefore rebuilds the edited feature and what is
downstream of it, and nothing else. Solids never change once made, so results are shared
freely between features and threads.

Other rules that keep a build short:

- Features built from nothing, which every solid of an import is, are built at once, one
  to a processor core.
- A solid is built in its part's coordinates and only placed when it is drawn, measured or
  handed on. Moving a part or a body builds nothing in it. What is made from solids of two
  parts is made where they stand, and is built again when either moves.
- A pattern's copies that are joined or cut the same way, one after another, go to the
  kernel as one operation. A grid of 60 by 60 holes takes about seven seconds that way.
  Cut one at a time it takes three minutes, because each is cut from a solid with every
  hole before it already in it. A pattern of a pocket and a boss alternates, and is built
  a copy at a time so that each pocket still goes through the boss before it.
- A solid is drawn with triangles that stray from it by 0.0002 of its diagonal, held
  between 0.005 mm and 0.5 mm. A fixed tolerance would be wasted on a large part and
  visible on a small one.

### Measuring

A solid is measured in two steps. Its bounding box and its counts of solids and faces are
read of every solid the history makes, because the build needs them. Its area, volume,
center and inertia take an integral over every face, so they are read the first time
something asks and then kept with the solid. A build measures the solids it leaves to be
shown, off the main thread. In a history of three hundred cuts one after another,
measuring every step was a third of the build.

### Stopping

A build can be stopped from any thread. The evaluator looks at the stop before each
feature and before it draws each solid. The kernel looks at it inside booleans, fillets,
chamfers, sweeps, face edits and the parts of sheet metal made of those, and gives up
within a moment; a loft stops only before it begins. Meshing, measuring, reading a STEP
file, laying a sheet flat for a drawing and solving a study do not look, and finish first.

A stopped build returns nothing but the fact that it was stopped. What it had finished is
kept, so the next build does only the rest. The feature it was in the middle of is not
kept, because a stopped operation does not return what it would have made. What a window
does with this is in [The window](window.md).

### When something fails

A feature that fails leaves the solid before it on screen, and says why in the inspector.
What is built on it says that the feature under it did not build. The kernel's reason is
said again plainly where it is a known one, such as rounds too wide for the face between
them; otherwise its own words are kept.

Suppressing a feature joins what follows to what came before it. Rolling back shows the
solids as they stood after a feature; the history is still built whole.

## Names

### Features

A feature is called what it is, numbered from 2 where the name is taken: `Sketch`, then
`Sketch 2`. A name is one among what is written beside it, in a body, a part or the
document, so each body starts again at `Sketch` and each study has its own `Fixture`.

A thing has one name, in the sidebar and in the text. A name that is taken is never shared:
rename `Lid` to `Base` beside a `Base` and it is `Base 2`. The same happens when a thing is
moved, pasted, merged or imported to where its name is taken. The one already there keeps
its name, and whatever refers to the other follows it. Only text written by hand can ask
for two of a name, and that is refused.

The kernel needs one name for each feature of the whole document, because a face's name
begins with its feature's. That name is the plain one where nothing else has it, and
otherwise the plain one with a tilde and a number, `Extrude~2`. The number is never shown
or written, and nothing depends on it, so a document read again may number its features
otherwise. Where the plain name would find something nearer, the text says how many levels
further out to start, `^Base.Extrude`, for something in the same part, and the whole path
from the document with a full stop before it, `.Base.Extrude`, for something outside it. A
part's text so never names the part itself, and can be copied by hand and mean the copy (see
[Names and scopes](../cadmium/syntax.md#names-and-scopes)).

**A name is never given to something else.** Delete `Pocket` while the document is open
and the next pocket is `Pocket 2`. A fillet that still names an edge of `Pocket` is told
that the edge is gone, rather than finding one on the new pocket. Undoing the deletion
brings the name back with its feature. Deleted names are not saved: in a document opened
again, a name stays out of use only while something still refers to a face by it.

### Notes

A note is a feature that builds nothing, so it has a place in the tree and can be moved,
copied and undone like anything else. It belongs to the body or part it is in, and is
copied and deleted with that. It names no feature: its place says what it is about. It was
once an argument of the feature it was about, which left nowhere for a note on the document
or on a part, and room for only one.

### Faces

A face carries the name of the feature that made it, and what that feature calls it. A
side swept from a sketch is named after the piece of the sketch, so adding a piece or
reordering them renames nothing. A line that is trimmed is the same line, with the same
name, in what is left of it; where a trim cuts it in two, the first piece keeps the name.

A name is not a key. One name may be on several faces, after a face is cut in two, copied
by a pattern or given a wall inside by a shell. One face may carry several names, after
faces have grown together. So a picked face is kept as every name it carries and, where
those are still not one face, what tells it from the others. A reference is resolved in
one place, for everything that takes one, in this order:

1. the faces that carry every name of the reference
2. of those, the ones with the fewest other names, where the original is meant and not a
   copy
3. of those, the ones beside the neighbors it names
4. of those, the one nearest where it was

A step that would leave nothing is passed over, so a neighbor that has gone leaves the
rest to decide. A reference that comes to nothing is lost, and the feature that needs it
fails. One that has come to mean several faces still builds and says so: "now matches 3
faces".

Edges and corners have no names of their own. An edge is the two faces it lies between. A
corner is the three or more faces that meet at it, and is lost when one of them is gone. A
drawing's dimension between corners follows the model; one between places does not.

The faces of a copy carry a name that says which copy they are on:

| Made by | Its faces carry |
| --- | --- |
| a pattern or a mirror of features | the original's names, and the pattern's name for the copy |
| an instance used as a boolean's tool | the instance's name in place of the original's |
| a pattern of bodies used the same way | the original's names, and each pattern's name for the copy |
| a binder, which places here what another feature made | the binder's own face name, as well as their own |

So a sketch on a face that an instance cut follows the solid that was cut, and not the one
the instance shows. The faces of imports are named for what they are: see
[Import and export](import-export.md).

A fillet or a chamfer may name whole faces instead of edges. It then takes every edge
round the face as the face stands when the blend is built, so a face that gains a side has
that edge taken too, where a list of edges would leave it sharp. In the inspector a click
on a face adds it, and takes over the listed edges that lie round it. A seam, where a face
meets itself, is not one of its edges. A size for each edge, or one that runs along an
edge, needs edges listed one by one.

## Parts and instances

A part has coordinates of its own. What is in it is made in them, a part in a part in that
one's, and drawn, picked, cut, measured and exported where the parts together put it. New
sketches and solids go into the active part. Dragging a row onto a part, grouping,
dissolving and deleting a part all leave things where they stand: what changes part is
given again in the new part's coordinates.

An instance shows a body, a part or another instance again, off the one build. It builds
nothing. Its placement replaces the original's, or, when it is relative, is a move from
where the original stands. An instance of a body shows the body as it was built, wherever
the body itself has been moved or mated to, so a second pin is a thing of its own beside
the first. An instance cannot show itself, directly or through others.

A pattern of whole bodies works the same way when it is a linear or a circular one: each
copy is the body, or the instance, part or pattern it repeats, shown again. A mirror or a
scaled pattern is no move of the body, and builds its copies. All of them use the body as
it ends up, and leave it as it is.

<!-- figure model-copies | Soccer Ball | --from 1,-1,0.6 --size 1200x800 | A soccer ball of black pentagons and white hexagons: two panels are built, and patterns of patterns show them as thirty-two -->
<img src="figures/model-copies.avif" alt="A soccer ball of black pentagons and white hexagons: two panels are built, and patterns of patterns show them as thirty-two">
<!-- /figure -->

### As tools

An instance, or a pattern that places copies, can be joined to, cut from or intersected
with a body. That uses it up and leaves the original alone. While one body, in the same
part, is all that uses it, it belongs to that body and is placed in the body's
coordinates. The body is then the same shape wherever it stands, and moving it, or the
body shown, builds nothing again. When nothing in the body uses it any more, it is let go
and stays where it stands. One that two bodies use stands in its part.

An instance is never the base of a boolean, the solid that is changed, because it has none
of its own. Combine takes as its base the first solid picked that has one. Swap Base, on
the tool rail and in the inspector, exchanges the base with a tool, which moves the
boolean into the other solid's body.

### Values an instance changes

An instance may give some of the values of what it shows another definition, for that one
showing. Everything worked out from them follows, in the parts inside it too. Before the
build, the app writes out a hidden copy of what is shown in a part whose values end with
the instance's, and points the instance at it. So the evaluator needs no second kind of
solid. Nothing of the copy is saved.

- Only a name the thing shown already sees can be changed. A name that is not there is an
  error, and the instance shows nothing.
- An instance of an instance adds its changes to the inner one's, and its own win.
- The copy is built once, and again only when what it follows changes.
- Its solids are not among the names the model measures.

The inspector lists them under **Values Here**. Emptying a field gives the value back.

## Values

### Named values

A document, a part and a body can each have a text of values. The text is
[Calcium](https://github.com/twarge/calcium), a calculator's notation, and Calcium itself,
built into the kernel library, does the working out. A number of the model that follows a
calculation is worked out before anything is built:

1. every calculation is worked out where it stands
2. the numbers that came out different are put into their features
3. the sketches whose dimensions moved are solved again, all of a sketch's dimensions
   together, since the sketch between two changes may have no solution
4. what those numbers reach is built again, and drawings follow

So the evaluator only ever sees plain numbers. The number beside a calculation in the text
is the last it came to.

**What cannot be followed is said, and the number stays as it was.** That covers a name
nothing defines, a value worked out from itself, a length given an angle, and a dimension
its sketch cannot be solved with. The panel also marks a value that takes the name of one
of Calcium's units or constants, and a name with the word `in` in it, which Calcium reads
as a conversion.

**A number changed some other way**, by a drag say, goes back into the value when its
calculation is one name and that name is a plain number. The rest of what follows the
value follows too. When the calculation is anything more, the number is kept and the
calculation let go.

**Scope.** What is built in a body sees the body's values first, then those of the body it
was made in, then its part's, those of the part that is in, and the document's. A name
defined again inside takes the place of the outer one there, also for the outer values
that are worked out from it. Where a part itself stands is read from around it. Moving a
body into a part makes it follow the part's values. Dissolving a part hands its values to
the text around it; if one of its names is already defined there, the numbers stay and
their calculations are let go.

**Renaming** a value changes it where it is defined and in every value, number, drawing
and instance that uses it, by Calcium's own reading of each line. A longer name that
contains it, a comment and a string are left alone. A value that overrides one around it
is the same value and is renamed with it. A name that is taken, or is a unit, is refused.

Model ▸ Show Values (⌥⌘V), or a Values row in the sidebar, puts the values in the
inspector: the text on one tab, what each line comes to and what uses it on the other. Add
Calculations, in a part's or a body's menu, starts one of its own.

### What can follow a value

A calculation can drive a feature's own numbers and the driving dimensions of a sketch:
the sizes and placements of solids, extrusions, holes, blends, shells, drafts, moves,
patterns, sheet metal, datums, mates, parts, instances, lenses, light sources and
detectors. Typing one, and the tolerances that follow with it, are in
[Number fields](window.md#number-fields).

A calculation is always worked out in millimeters, so that changing the document's unit
changes no answer. One typed into a field of an inch document that comes to a bare number
is taken in inches, and kept with its unit written.

### What the model measures

What is built can be read by name in the values and on a drawing: the volume, area, mass
and extents of a body, and the volume and mass of a part. Extents are along X, Y and Z as
the solid was built. A mass is the volume times the material's handbook density. What an
instance in a part shows is not counted in the part. How a name
is said in Calcium is in [Measured values](../cadmium/values.md#measured-values).

Measures are read and never set by. A number whose calculation names one, itself or
through a value, is refused, because the model would then be built from what was measured
of it. A name whose body did not build, or has no material, is there and says why it has
no number. Measures are rounded to six significant figures. They are listed on the command
line but not in the Values panel, where several for each body and part would crowd out the
values.

A `fasten` is measured by its name in the text, for all the screws it places. One that
nobody has named is shown by its size, length and count, which would change with them.

### Values on a drawing

A calculation between braces in a note or in the title block is replaced by its answer, in
the unit the value is defined in. The values are those the drawing's bodies see; bodies in
different parts share the nearest scope around them all. A changed value changes the words
with nothing projected again. One that comes to nothing stays in its braces with a
question mark.

## Holes, threads and fasteners

A hole is said the way it is asked for at the bench, by the screw it takes, and its drill
is worked out. A `fasten` puts something in every hole of one hole feature, takes its size
from the holes, and follows them.

**A hole goes on into the bodies under it.** Continue Hole, on the rail and in the hole's
inspector, makes another at the same places in the next body along it, the nearest drawn. It is
a Hole of its own in that body: what is clearance above is tapped below to start with, and its
size, depth and mouth are changed without the first. The two share the first one's sketch, so
moving a circle moves both. The first is drilled from the top, where the screw goes in, and the
bodies need not touch or share a face. The Series section of the inspector lists the others.

Such a hole is measured from where it goes into its own body (`start = entry`), not from the
sketch, which is on another. Where that is, is found each time it is built, for each hole by
itself, so a step or a slope under one of them moves only that one.

Custom, last in the Standard menu, is a hole on no standard. It starts as the hole it was, with
no thread, and every size can be typed. A hole whose text gives only a diameter is one, even at
a screw's clearance; `fasten` still puts the screw of that size in it.

| Number | Where it is from |
| --- | --- |
| tap drills | diameter less pitch for metric threads; a chart for 75 % of the thread for Unified |
| clearance holes | ISO 273 fine, medium, coarse; ASME B18.2.8 close, normal, loose |
| counterbores | DIN 974-1 for ISO 4762; the usual chart for ASME B18.3 |
| countersinks | 90° for ISO 10642, 82° for ASME B18.3, DIN 74-1 form A for wood screws |
| a tap's runout | DIN 76 |
| wood screw pilots | 0.7 of the diameter, from EN 1995-1-1; Aspen Fasteners' table for inch sizes, since ASME B18.6.1 has none |
| fastener sizes | FreeCAD's Fasteners workbench tables, each naming its file and columns |

- A thread is cosmetic unless it is modeled: the solid is as it was, and a drawing calls
  the thread out. A modeled one is cut into the face. Where the face is well short of the
  thread, a shaft turned toward its minor diameter say, the ridges are added as well, so
  it comes out in full form either way.
- A thread on a face starts at the open end, a shaft's tip or a bore's mouth, worked out
  from the solid. A size that does not fit the face still builds, and says so.
- A modeled thread's bore and its grooves are cut one after the other and never joined
  into one tool, because the kernel loses count of the thread's turns round the bore past
  sixteen.
- A screw's head bears on the counterbore's floor or at the mouth. Under a cylinder head
  the plain washer is ISO 7092's small series, which goes into the counterbore, and ISO
  7089 under any other.
- A nut goes only on a hole drilled right through and not threaded.
- The Fasten tool suggests a length that reaches through the nut, or stops short of a
  blind hole's floor. Where the holes were not made for what goes in them, it offers to
  drill them again.
- A size whose numbers could not be found is left out of the tables rather than guessed.
- A `fasten` that nobody has named is shown as what it is, with a count, and that follows
  its size, length and holes. In the text it is `Screw`. Clear its name to go back to this.

## Design decisions

| Decision | Reason |
| --- | --- |
| Faces are named by history, not numbered | a numbered edge means another edge after a change upstream |
| Names are not reused | a reference would silently find the wrong thing; a lost one can be put right |
| A reference meaning several faces builds, with a warning | most often it is still what was meant, and stopping the build would hide the rest |
| Order is worked out | with the order kept by hand, moving a body in the list could break it |
| A body is built whole | a face is then where the body's own text says it ends up, whatever outside uses it |
| The model never follows its own measures | it would have to be built from what was measured of it |
| Linear and circular copies are shown, not built | a screw shown a hundred times costs one solid |
| An instance's changed values are written out as a hidden copy | building, drawing, measuring and exporting need know nothing of them |
| The kernel is called with small operations as JSON over a C interface | a new kind of feature is one more operation, and the bridge stays small |

## How it is checked

| Test | What it holds |
| --- | --- |
| `CoreTests` | an edit rebuilds only what is downstream; a failed feature leaves the solid before it drawn; a 6 by 4 grid of holes comes to the exact volume within 0.001 mm³, overlapping holes too |
| `NameStabilityTests`, `NameScopeTests` | names retired, kept after reopening, trimmed lines, names in each scope |
| `FaceReferenceTests`, `FaceDisambiguationTests`, `VertexReferenceTests` | faces told apart after patterns, mirrors, cuts and shells; lost and ambiguous references |
| `ScriptTests`, `PartOrderTests` | bodies built in turns, circular dependencies, order kept through reading |
| `BuildStopTests` | nothing of a stopped build is shown and all it finished is reused |
| `PartTests`, `PatternBodiesTests`, `BooleanInstanceTests` | placements, instances, patterns of patterns, instances as tools |
| `ValuesTests`, `FormulaPlacementTests` | scopes, renaming, overrides, measures, formulas on every number of every feature |

`dimensional-probe FILE` builds a document and says what came of every feature. With
`--order` it prints the order it is built in, what each feature waits for, the bodies
built in turns, and what no order builds.

## Limitations

- The solids of an imported assembly are features of their own, not instances of one body.
- The numbers of a loft, a sweep, a thickening, a face offset or move, a study, a heat
  load and a decal cannot follow a value. The reader refuses a calculation written on one.
- What is drawn in a sketch cannot differ between instances except through values.

## Source files

| File | What is in it |
| --- | --- |
| `Sources/Core/Feature.swift` | the features, the document's contents, retired names |
| `Sources/Core/Evaluator.swift` | the build, what it keeps, placing and drawing |
| `Sources/Core/BuildAttempt.swift` | one build that can be stopped or given up on |
| `Sources/Core/BuildProblem.swift` | the kernel's reasons said plainly |
| `Sources/Core/PartOrder.swift` | the order of the history, turns, circular dependencies |
| `Sources/Core/FeatureTree.swift` | bodies and parts read from the history |
| `Sources/Core/NameScopes.swift` | short names, the kernel's names, scopes |
| `Sources/Core/FaceReference.swift`, `VertexReference.swift` | references and how they are resolved |
| `Sources/Core/PartInstances.swift`, `PatternBodies.swift` | instances, patterns of bodies, changed values |
| `Sources/Core/PartFrames.swift`, `PartMoving.swift` | placements, and changing part without moving |
| `Sources/Core/Values.swift` | named values, formulas, measures by name |
| `Sources/Core/Calculator.swift`, `FeatureNumbers.swift` | number fields, and a feature's numbers by name |
| `Sources/Core/HoleRecipe.swift`, `Threads.swift`, `ThreadFeature.swift` | holes and threads |
| `Sources/Core/HoleFasteners.swift`, `Fasteners.swift` | fasteners in holes; the tables are in `Fastener*Tables.swift` |
| `Sources/Core/Kernel.swift` | the kernel from Swift |
| `Sources/App/ValuesPanel.swift` | the values in the inspector |
| `Kernel/src/lib.rs` | the C interface: one entry point builds, others measure and mesh |
| `Kernel/src/values.rs` | Calcium, as the app asks it |
