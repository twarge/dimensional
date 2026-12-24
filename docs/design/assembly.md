# Assembly

Mates define how components fit together. Align two holes, seat one face against another or center a shaft in a bore. Dimensional maintains the alignment when either component changes.

See [Assemblies](../cadmium/assemblies.md) for the Cadmium syntax.

You can stop after any of these steps.

1. **Drag** a solid to move its body, part or instance.
2. **Snap** to nearby geometry to align the components.
3. **Keep** the alignment by pressing Return after you drop the component. Dimensional saves the relationship as a **mate**.

<!-- figure assembly-scissor | Scissor Lift | --from -0.45,-1,0.3 --size 1200x700 | Two crossed arms pinned together at their middles, one hinged on the end of a slotted rail and the other's end hole kept in line with the slot, with a loose pin beside them -->
<img src="figures/assembly-scissor.avif" alt="Two crossed arms pinned together at their middles, one hinged on the end of a slotted rail and the other's end hole kept in line with the slot, with a loose pin beside them">
<!-- /figure -->

The scissor lift uses five mates and one anchor. The rail is fixed. One coaxial mate aligns an arm with the hole at the end of the rail. Another aligns the two arms at their centers. Two touching mates hold the arms against the sides of the rail. A tangent mate keeps the other arm's end hole against the slot wall. The loose pin has no mates, so it stays where you place it.

## Components and editing scope

A **component** is a body, part or instance that you can drag or constrain with a mate. Each component belongs directly to a part or to the document. The **scope** is the active part, or the document if no part is active.

- **Inside the active part**, dragging a solid moves the direct child that contains it. Drag a bolt in a clamp inside a fixture. With no active part, the fixture moves. Activate the fixture and the clamp moves. Activate the clamp and only the bolt moves.
- **Outside the active part**, dragging uses the nearest enclosing scope that also contains the selected solid. You can snap a component to geometry outside its scope, but you can't create a mate across scopes.
- **When only one part is visible**, the drag targets its contents. This rule applies recursively. Use the part's gizmo to move it as a unit.
- **Each mate belongs to one part or the document.** It connects two direct children or one child and an origin plane or axis in that scope.

From outside, a part behaves as a rigid unit. Activate the part to rearrange its components. Every instance shows the same internal arrangement.

Each body instance has an independent placement. Consider two pins supporting a bar. Moving the first pin must leave the second free to align with the other hole. If both pins inherited the first pin's movement, the solver couldn't settle the bar.

### Making a part active

- **Check the active part** in the [breadcrumb path](window.md#the-crumb) above the canvas. Components outside the active scope dim as you drag.
- **Activate a part** with Make Active in the sidebar, double-click its row or secondary-click a solid and choose a containing part, such as *Work in Clamp*.
- **Leave a part** by clicking a breadcrumb. With no other operation active, Escape takes you up one level.

## Mates

A mate is a feature that builds nothing, like a datum. It has a kind and two references, and
some kinds have a distance, an angle or a flip. The first component it names is **held**, and
follows the second.

| Kind | Between | Takes away |
|---|---|---|
| Touching | two flat faces or planes, face to face | 1 slide, 2 turns |
| Flush | two flat faces or planes, level and facing the same way | 1 slide, 2 turns |
| Coaxial | two axes, of a round face, a cone, a round or straight edge, a datum, an origin | 2 slides, 2 turns |
| Inserted | two round edges, their axes in line and their planes together | 3 slides, 2 turns |
| Tangent | a round face or edge and a flat face or plane, either held | 1 slide, 1 turn |
| Point | a corner or a center and a point, an axis or a plane | 3, 2 or 1 slides |
| Parallel | two directions | 1 or 2 turns |
| Distance | two faces, a face and an axis or a point, two axes, two points, or a point and an axis | what the two on each other would; between two points, or a point and an axis, 1 slide |
| Angle | two faces, or two edges or axes | 1 turn |
| Width | two flat faces of one component, or its axis or center, midway between two faces of another | 1 slide and 2 turns; an axis 1 and 1; a center 1 slide |
| Symmetric | one of each of two components, mirrored in a plane | as flush, coaxial, inserted or point |
| Locked | two components, whole | all six |
| Anchored | one component, and where it stands | all six |

What the table does not say:

- **Tangent** keeps the axis its radius off the flat face, on the side the face looks to. The
  flat one is its whole plane and not the face's outline, so a pin kept to the wall of a slot
  runs on past the slot's ends unless something else stops it.
- **Distance** between two faces is measured in front of the target, the two facing each other.
  A negative one is behind it. Between two points, or a point and an axis, it has no side. A
  round edge is its axis beside another axis, and its center otherwise. A distance of zero is
  solved as coaxial or point, so that nothing divides by it.
- **Angle** leaves the turn about the other's direction. A door at 30° to its frame can be
  anywhere on a cone until its hinge says which.
- **Width** needs each pair of faces to be of one component and to run alongside each other. They
  need not face apart: two faces of a step have a middle too.
- **Symmetric** is about a plane of the part, of the component held to, or of a third component, and
  never of the component held. The held component is then put after the plane's component as well.
- **Locked** moves nothing when it is made. The first settling writes down where the first component
  stands in the second's coordinates, and from then on it goes wherever that puts it.

A mate made without saying which way round it goes takes the way nearer to where the component
stands when it is first settled, and that is written down.

### What a mate refers to

A mate names faces, edges, corners and datums as everything else in a document does, and finds
them through the same code as a [datum](datums.md). It can also name a component's own origin
planes and axes, and a face as one instance shows it.

- **A face that is gone** makes the mate *lost*. It turns red in the list, and the component it held
  stays where it last stood.
- **A face with no name** can be snapped to but not kept.
- **A mate is removed with either of its ends,** and stands in its part after everything it
  names.

### What is anchored

An anchored component stays where its placement has it. No hand drags it, no mate moves it, and a
mate that could only be met by moving it is in conflict. A mate that holds an anchored component
to a free one is read the other way about, so that the free one comes to it.

- **The first component in a part is anchored with the part's first mate,** in the same step. Only
  then: a part whose anchor was deleted is not given another, and nothing is added to a
  document on opening it.
- **Anchor**, on the rail with one component selected, anchors it or lets it go. So does deleting the
  anchor's row.

### Who follows whom

The direction of a mate settles what a change of size moves: a plate made taller lifts the lid
on it, not the other way.

- What follows the dragged component is not offered as a target, so that no ring is made. In a text
  edited by hand, a ring is an error on the last mate that closes it.
- **Reverse**, in a mate's inspector, swaps the two.

A drag by hand does not go by the direction: see below.

## Dragging mated components

A component with mates is moved with everything its mates join it to, by all of them at once. The
lid slides along the wall it touches, a crank goes round and takes its rod and slider, and a
component pulled the way its mates forbid stays, as near the pointer as they let it.

As the drag begins, the components joined to the one in hand, through mates that hold and through
the faces bodies were begun on, are given to the [constraint
solver](sketching.md#the-constraint-solver) together. What is anchored is fixed, and the part
itself is the ground. Each move of the pointer asks it to bring the pressed point under the
pointer, starting from its last answer, so a linkage keeps the way it is put together. What
moved is committed on release as one step.

- **One reading of a mate.** The build and the drag both take what a mate asks from the same
  function (`Feature.Mate.conditions`), so they cannot disagree about it. Where the drag stops,
  the mates are met, and settling afterwards finds nothing to move.
- **Something has to stay, or all of it drifts.** Components joined to each other with no anchor and
  no mate to the part's planes are dragged all the same, each going as little as brings the
  pressed point under the pointer. Nothing says which should rather stay. That is what the
  anchor is for.
- **Where a component is free to turn, it turns.** Pulled by a corner, a lid on a floor swings
  round behind the pointer. This is the solver's shortest motion and not a rule added here.
- **Snapping goes on** only while nothing moves but the component in hand and what is held to it. The
  snap is put to the solver, and is taken only if it can be reached that way.
- **A component that cannot move says so:** *Lid is held where it is by its mates*, or *Base is
  anchored: delete Anchored to move it.*

**The solver works under a turn.** gcs refuses every step of a drag for components that stand
exactly square to the axes and can tilt together: a dependence that is exactly zero before a
step reads as wholly changed after it, however short the step. So `assembly.rs` hands it
everything turned by one fixed turn that leaves nothing square, and turns the answers back. The
test `things_square_to_the_axes_are_moved` fails without it, and is the one to try when gcs is
brought up to date.

### Nothing is built while it moves

Solids are built in their own coordinates and drawn where a placement puts them, so moving a
component changes a matrix and no mesh. A step of a drag sets the transforms of what moves and
nothing else, and no view of the window is made again.

- **What goes along is drawn going along:** the copies a pattern places of a moved body, the
  screws in its holes, the fastener on its edge.
- **A body begun on a face** slides over that face, as the build would put it back there.
- **Snaps are worked out off the main thread,** the latest place of the pointer first. Meanwhile
  the component follows the pointer, and a snap already in force keeps hold for 0.1 s while the next
  is worked out. On release the snap is worked out at once.
- Under a section, and with a study open, the meshes themselves are moved, since the cut and
  the colors are of the mesh where it stands.

A fastener on an edge or in a hole is not dragged off it.

## Solving mates and storing results

**The placement is the answer.** A held component's position and turn stay where they always are,
and hold the solved place. The next time they are the start, and the nearest answer to them is
taken. That keeps a component with freedom left where the user put it, as a sketch's points are
kept. Nothing that draws, measures, exports or counts needs to know of mates.

Components are taken in order, each after everything it is held to, and each is solved alone. The
result for a mate is one of:

| It is | When |
|---|---|
| met | it holds, and took some freedom away |
| redundant | the others already imply it. This is allowed: a second pair of bolt holes is exactly this. |
| in conflict | it cannot be met with those before it. It is red, says by how much it misses, and the component is placed by the others. |
| lost, a ring, or a mismatch | an end is gone, it would hold a component to itself, or its ends are not what its kind is between |

A conflicting mate is refused when it is offered, so a conflict comes only from a later edit.

Settling is a pure function from a document and the mates' geometry to a document
(`DocumentContents.settling`). It runs in two places:

- **In the edit,** with the geometry of the last build. Moving a component changes where a target
  stands and not its shape, so this is exact, and is part of the same undo step. A held component is
  first carried along with its first target, then solved, so a lid that can slide on a base goes
  with the base.
- **After a build** that found a reference somewhere new, such as the top of a pad made longer.
  The document is amended with no step of its own and built again, until nothing moves. After
  four rounds it is given up, with *The mates do not settle: something they place is built from
  where it stands.*

A component within 4e-6 mm and 2e-7 rad of its place is left alone, which is more than a placement
loses by being saved to a millionth.

**What builds with no window settles the same way:** the command line, the
[agents' server](agents.md), Shortcuts, Quick Look and exports. A picture, a measurement or a
STEP file made there is of the components where a window shows them. The agents' `check`, `inspect`
and `render` leave the text as it was, and `check` lists what the mates moved. A document that
never settles fails the command. Studies are solved once, of the model at rest.

### How the solver is built

Every mate comes to one or both of two kinds of condition on the held component's one rigid move:

| Mate | Direction | Point |
|---|---|---|
| Touching, Flush | its normal along the target's, against it or with it | a point of its face on the target's plane, the gap or offset away |
| Coaxial | its axis along the target's | a point of its axis on the target's line |
| Inserted | its axis along the target's | its center on the target's, the gap along the axis |
| Tangent | its axis square to the target's normal | a point of its axis on the target's plane moved by the radius |
| Point | | its point on the target's point, line or plane |
| Parallel | its direction along the target's | |
| Distance | as touching, tangent or coaxial, by what the two are | a point on a plane moved by the distance, or so far from a line or a point |
| Angle | its direction on a cone about the target's | |
| Width | its middle plane's normal along the other middle plane's; an axis square to it | a point of its middle on the other's middle plane |
| Symmetric | as flush, coaxial or inserted, onto the target's mirror image | the same |
| Locked | two of its directions, as the lock has them | its origin where the lock has it |

`Kernel/src/placement.rs` puts these to gcs in steps, because a solver is asked only for *a*
solution. It knows nothing of one condition before another, nor of the least change, and the
app needs both.

1. **The turn, from the directions,** one after another, those that say which way before those
   that say only what is square. The first starts from the least turn there is, so that it
   cannot come out half a turn round. Each later one keeps those before it.
2. **The slide, from the points,** with the turn held. All at once, and where that cannot be, one
   after another, each kept only if it leaves those before it met. A point a set way off a point
   or a line is taken last, to the nearer of its two places.
3. **A turn the points need.** For a point still missed, the turn is let go with all that is met
   kept: two bolt holes clock a cover about the first, and an arm pinned at its middle swings
   until its end is on a line. A solver finds the answer its start leads to, so it is started a
   quarter and a half turn round as well, and the least turned answer is taken.

What is left free is gcs's own diagnosis of the conditions that are met. It is said in words in
the inspector: *Slides along X, turns about Z*.

The same question gives the same numbers, to the bit. Which way round a direction goes is
always written and never left to the starting place.

### A body begun on a face

A body whose first sketch is on a face of something else is held there without a mate. The
sketch lies on the face wherever the body's own origin is. Left at that, the body's position
would say nothing of where the body is, and its origin planes and its gizmo would stand away
from it. So such a body has a **seat**: its origin is kept in the plane of the face, as the
first condition on the body, before its mates. Nothing is written for it, since the sketch says
it.

- **Going to its seat moves nothing built.** The origin slides square to the face and the solid
  stays. What was built is taken to stand where the origin does, less how far the origin has
  come since the build (`Seats`). Mates on the body's faces are of the solid, and mates on its
  origin planes are of the origin.
- **The seat is never in conflict.** A mate that would have the origin off the face is the one
  that cannot be met.
- The inspector says what a body stands on. A sketch on a datum plane, or one a later feature is
  made from, seats nothing.
- A fastener finds a Hole feature's holes on the hole's sketch, in the hole's body. Where that
  body is seated, the holes are brought into the fastener's coordinates first.

## Snapping

**Snap**, on the rail, is off until it is turned on, and is kept between launches. With it
off, a component goes where it is dragged and its mates still hold it. **Drag Parts**, off, makes
every press a pick, and a finger's drag begun on a part slide the view.

### Landmarks

Each solid is read once for what can be snapped to and the answer is kept with it. It is read
from faces and not from history, so an imported solid snaps as one drawn here does.

| Landmark | From |
|---|---|
| plane | each flat face, and which way it faces |
| axis | each cylinder, cone and torus face and each round edge; a cylinder or a cone says whether it is a hole or a shaft |
| line | each straight edge |
| point | each corner, each round edge's center, each sphere's center |

Each component also has its origin planes, axes and point, and so has the scope. Those line up only
with one another.

### What pairs with what

| Dragged | Target | Snap | Mate offered |
|---|---|---|---|
| flat face | flat face, facing it | lands on it | Touching |
| flat face | flat face, facing the same way | comes level with it | Flush |
| hole, shaft or rim | hole, shaft or rim | axes in line | Coaxial |
| corner or center | corner or center | meet | Point |
| flat face | flat face within 10° | squared up | Parallel |
| origin plane, axis or point | the same of another component or of the part | level, in line, or together | Flush, Coaxial, Point |

A shaft goes only in a hole no smaller than it is, and never on another shaft. A hole goes with
a hole of any size, equal sizes first.

### How a drag finds them

The question is always the same: put the component where the pointer asks, as far as its conditions
allow. The conditions are its kept mates, then the snaps found on this move, each added only if
it can be met along with those before it. It is the solver of one component again, with tentative
mates, at 0.1 to 0.5 ms a call.

1. **Where the pointer asks.** The component slides in the plane of the screen through the point it
   was pressed at.
2. **Landing.** With the pointer over a flat face of another solid, the component is laid on it by
   its own face that looks at the target within 15°, the outermost that way, which is the one
   that would touch first. The pressed point stays under the pointer.
3. **What was pressed.** A round face or edge pressed goes in line with the one under the
   pointer.
4. **Lining up.** Within the freedom left, pairs that are nearly met are tried: those of the
   solids, nearest first; then the one turn that squares the component with the solid it is over;
   then origins. Nearly is 8 points on screen and 10° of turn, so it is as forgiving zoomed out
   as in. At most 32 pairs are tried on a move.
5. **Keeping hold.** A snap in force keeps hold until the pointer is half as far away again, so
   the component does not chatter between two.

A snap may move what it lines up only a little farther than it was out, so that a component is never
carried off by one. Candidates come from solids whose boxes the component nearly reaches, and the
400 nearest are read at the press, so the size of the document does not matter much.

| Held during a drag | Does |
|---|---|
| Command | nothing is lined up |
| Tab | lays the next face down |
| Escape | puts the component back |
| Shift at the press | selects with the rectangle, as a drag from empty canvas does |
| Shift at the release | keeps the snaps without asking |

A press that travels less than 5 points is a click.

### What a snap looks like

Flat faces that meet are lit on both sides, as picked ones are. Axes in line have a center line
through both, points together have a dot, and an origin plane is a dashed square. A pill by the
pointer says it in words: *On Base · level · hole in line*. Coming into line is felt on a
trackpad.

## Keeping

A release with snaps in force shows a small card where the component was dropped, with a tick by
each mate it could keep.

- **Return**, or Keep, adds what is ticked in one step, *Mate Lid to Base*.
- **Anything else** lets the card go: Escape, a change to the document, the next drag. The component
  stays where it was dropped, and nothing holds it.
- **What cannot be kept has no tick** and says why: *Base is outside Clamp: lined up once*, or
  that a face has no name to be kept by.

## Gizmo controls

A component slid by a handle of its gizmo lines up as one dragged by hand does, and is offered the
same mates, through the same code.

- **What the handle allows goes first,** as conditions before the component's mates and before any
  snap. An arrow brings a side level with one square to the arrow. It does not bring in line a
  hole that is off its line, and nothing that needs a turn is taken.
- **Landing on the face under the pointer is the middle dot's alone,** since an arrow or a tile
  stands off to one side of the component.
- **Drag Steps**, on the rail while the gizmo is up, sets a distance and an angle to go by, from
  where the drag began. Until changed, the distance is the round size that suits the view, and
  the angle 5°. Both are kept, through iCloud as well.
- **Lining up comes before a step.** Along what the snap leaves free, the component is still on its
  steps.
- **Option or Command** lets the handle go anywhere while it is down. The canvas tells the drag
  again when a modifier key changes, so the handle answers without the pointer moving.
- **What is not a component** goes by its steps and lines up with nothing: a feature in a body, a
  sketch, a light, a load. So does a turn by an arc. What is typed in the inspector is as typed.

A handle moves only the component it is on.

## Other ways to create mates

**Assemble** (A), on the rail, makes a mate from what is picked: a face, an edge, a corner, a
datum or an origin plane, axis or point of one component, and one of another. The first picked moves
to the second, by whatever turn that takes, so this is the way to turn a component over.

- **The kind is what the two call for:** two flat faces touching, or flush where they already
  face the same way; two round edges inserted; two axes coaxial; a round face and a flat one
  tangent; a corner on a point, an axis or a plane. A ball is held by its center, but not to a
  flat face of a solid, which would sink it half in.
- **Distance, Angle and Locked are only for the asking,** in the tile's menu. They begin as the
  two stand, so making one moves nothing.
- **It is tried before it is offered,** on a copy of the document with the mates there are. The
  tile says what a click makes, *Touching · Lid to Base*, or why there is none: *Pick one more*,
  *Both are of Base*, *Held so by Seat*, *Would conflict with Seat*. A mate named there is one
  that, taken away, would let the new one be met.
- **The other way round** is taken where only it works. The part's own origin is only ever held
  to, and a component is not held to what follows it.
- **It goes in the innermost part that holds both components,** from the scope inward. The scope is
  never widened: a component outside it is refused.

**Several at once.** Two or three picks of each of two components make as many mates in one step.
The picking does not say which goes to which, nor whether two flat faces touch or are level. So
every way is tried with the component alone, and the one that turns it least, and then moves it
least, is taken. A component roughed into place gets what it was roughed in for. The menu has the
other sets of kinds. Two flat faces of one component with one or two of another can be a width, and
one pick of each of two components with a plane picked last is a symmetric mate.

**It glides.** What a mate moves goes there on the canvas in the time of a turn of the view, or
at once with Reduce Motion. The document changes once, at the click. The same is so of a mate
flipped, reversed or changed, of what a build finds its mates now ask elsewhere, and of an
undo. A change that comes while components are on their way takes them on from where they are.

**In the inspector** a mate has its two ends, each to be picked again on the canvas, its kind,
its numbers, Flipped, Reverse, and how it stands. A component lists what holds it and what is left
to it. **In the sidebar** a part's mates are in a Constraints row at the end of the part, not
under the bodies they hold. A mate that does not hold is red, and so is the row it is folded
away in. A mate picked lights what it holds by on both components.

## Design decisions

| Decision | Reason |
|---|---|
| Constraints on geometry, not joints between two frames | A flat face has no natural point on it, and a pair of frames cannot say "on this face and against that wall". FreeCAD, Onshape and Fusion use joints, and Fusion added constraints beside them in 2025. |
| The build solves one component at a time | "What does this change move?" always has a plain answer, an earlier mate is never undone for a later one, and the same text gives the same model. |
| The drag solves all of them at once | A hand's pull has to be shared among several components, which one at a time cannot do. |
| The first component is anchored | Something has to stand still, or every drag carries the whole lot off. SolidWorks fixes the first component, and Inventor and Fusion ground it. The anchor is in the list like any mate, and is deleted like one. |
| No rules on top of the solver to choose what stays | The anchor is the answer to drift. Weights or a second pass would be guesses. |
| The mating face is found, not grabbed | Other tools ask for the face that will touch, so the view is turned to reach an underside. Here it is the face that looks at what is under the pointer. |
| A snap is offered, not kept | Most drags only put a component somewhere. |
| The answer lives in the placement | Nothing else in the app has to know of mates. |
| Mates stay within one part | A mate to something outside would make the part depend on where it is used, which an instance of it elsewhere could not honor. |
| Constraints have a row of their own | A mate is between two components, and belongs under neither. |

## How it is checked

| What | Where |
|---|---|
| 200 rounds of random placements: each of nine kinds of condition alone, and the first with each other, is met to 1e-6 mm and 1e-7 rad from a random start; the same question twice gives the same bits | `MateSolvingTests` |
| each kind of mate, conflicts by their size, rings, seats, an instance beside its original, a scissor, a history that never settles, a build with no window | `MateTests` |
| a kind for each pair of picks, several at once, refusals | `MateProposalTests` |
| landing, lining up, keeping hold, and what a handle allows | `SnappingTests`, `LandmarkTests` |
| what a press moves | `StandingTests` |
| a four-bar taken right round in steps of 1° and of 30° comes back to 1e-5 mm; a slider-crank pulled too far stops within 1% of its full reach and returns; an ungrounded pair drifts, an anchored one does not | `Kernel/src/assembly.rs` |
| no view is made again while a solid moves, and the main thread is never kept longer than 25 ms (100 ms in CI), on `Tests/Fixtures/Many.dimensional` | `make drag` |

`DIMENSIONAL_SCENARIO=assembly`, in a debug build, runs drag, snap and keep through the
session's own calls. Given a document it also drags each component in each part, and checks that
the build then has every solid where the drag drew it. The Widget has mates, copies and screws
to go along. `DIMENSIONAL_SCENARIO=assemble` does the same for the rail's tile, and `crumb` for
the ways in and out of a part.

## Limitations

- **No closed loops in the build.** In a four-bar linkage two components have to give way to each
  other at once, and the last link's mate is a conflict or a ring. The solver under a drag works
  such loops. Were the build to use it, saved documents would stay the same, and what is to be
  decided is which component gives way.
- **No motion:** no range for a distance or an angle, no driven joints.
- **Bodies, parts and instances only.** Lights, detectors and sketches take no mates.
- No round face against a round one, such as a pin on a cam, and no ball in a cone.
- **Hole patterns are not matched as groups.** Each hole lines up by itself.
- Two straight edges are not brought in line by a drag.
- The gizmo shows every handle of a held component, though its drags go only where the mates allow.
- A face an instance shows cannot be picked for a mate's end in the inspector, nor the second
  face of a width or a mirror's plane.
- One component is dragged at a time.
- FreeCAD's joints are not read as mates on import.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/Standing.swift` | components, the component a solid belongs to in a scope, where it stands |
| `Sources/Core/Mate.swift` | the kinds, what each asks, settling, seats, anchors, the build that settles |
| `Sources/Core/MateSolving.swift`, `Kernel/src/placement.rs` | the solver of one component: conditions and freedom; the steps gcs is asked in |
| `Sources/Core/AssemblyDrag.swift`, `Kernel/src/assembly.rs` | the solver under a drag: which components go to it; the problem stated to gcs |
| `Sources/Core/Landmarks.swift`, `Kernel/src/landmarks.rs` | what of a solid can be lined up with |
| `Sources/Core/Snapping.swift` | which snaps a drag takes |
| `Sources/Core/MateProposal.swift` | the mates a selection calls for, and why none |
| `Sources/Core/DragSteps.swift` | the steps a handle goes by |
| `Sources/Core/Evaluator.swift` | finds each mate's ends on the built model, each in its own component's coordinates |
| `Sources/App/BodyDrag.swift` | press, drag, release and Escape |
| `Sources/App/PlacementGizmo.swift` | the gizmo and Drag Steps |
| `Sources/App/SnapMarks.swift`, `MateKeeping.swift` | the marks and the pill; the card, and what a picked mate lights |
| `Sources/App/MateFromSelection.swift`, `MateGlide.swift` | Assemble and Anchor; gliding |
| `Sources/App/ScopeCrumb.swift` | the crumb |
| `Sources/App/AssemblyScenario.swift`, `AssembleScenario.swift`, `CrumbScenario.swift` | the scenarios |
