# The window

The model fills the window. Tools float over the canvas, with the feature history on the left and the Inspector on the right. See [The canvas](canvas.md) for rendering and navigation.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-Model-dark.avif">
  <img src="../screenshots/Dimensional-Model.avif" alt="The window with The Widget open: the history in the sidebar, the tools down the left of the canvas, the view's controls down the right, and the inspector">
</picture>

## Layout

| Where | What |
|---|---|
| Left, over the canvas | The sidebar: Values, the Model's history, and the document's drawings, bills of materials, renders and studies |
| Left of the canvas | Tools available for the current selection |
| Right of the canvas | A rail of the view's controls and, in a sketch, its constraints |
| Top right of the canvas | The view cube |
| Top of the canvas | The crumb, which names where the work is, and the isolation bar |
| Bottom of the canvas | The section's bar, legends and the build capsule |
| Right, over the canvas | The inspector, which also holds Export, Materials, Values and the settings of the tool in hand |

What the tool in hand expects is said at the top of the inspector, or on a card over the
canvas when the inspector is shut.

**The canvas has the whole window's width.** The sidebar and the inspector lie over it as the
toolbar does, and the model, a drawing's desk and a render's dimming show through their glass.
Showing or hiding a panel or the toolbar never resizes the canvas.

- The canvas's middle stays the middle of what is clear between the panels. A fit, the home
  view, a sheet and a render's frame are centered there and move over when a panel comes or
  goes.
- The camera is not shifted to do this. The canvas runs as far out at each side as the wider
  panel reaches. Under the narrower one that is past the window's edge, at the cost of drawing
  pixels nobody sees.
- The view is told the shape of the clear part, not of the canvas, since that is what a fit
  fills. What floats over the canvas keeps in from the panels by the same clearance.
- What the inspector holds must leave the glass alone. A grouped form and a sidebar list do. A
  plain list, a text editor or a panel with its own background paints over it, so the Values
  and Materials panels hide theirs.
- On an iPad the system draws the inspector's column opaque, and in a narrow window the sidebar
  covers the canvas.

**One toolbar on an iPad.** The split view's own bar is the document's: Back, the title and its
menu, and Export, Materials and Details at the window's right edge, with + and the sidebar's button
over the sidebar. The inspector opens under the bar, so its buttons stay where they are.

- The system would wrap each document in a second bar, with a Back and a title of its own. It
  does not where the app declares a launch scene (`DocumentGroupLaunchScene`).
- For a document opened from Files, Spotlight or Handoff it leaves the second bar up all the
  same, so the window hides it (`documentBars`), once the split view's bar has a Back.
- In a window too narrow for the sidebar beside the model, the model is shown first. Back goes to
  the list, and Show Model there returns. Back on the list closes the document. SwiftUI leaves the
  document's own Back on the model when a wide window is made narrow, so `documentBars` takes it
  off there.
- The inspector of a narrow window is the iPhone's sheet, over the lower half of the model.

**On an iPhone it is the iPad's window in one column.** A document opens on the model. Back goes to
the list, and Show Model there returns without picking anything.

- A tap on a row picks it and brings up the model with the inspector in a sheet over its lower
  half. It is the inspector of the Mac and the iPad, and each change goes into the history as it
  is made: there is no Done or Cancel, and Undo takes one back. A second tap opens a sketch, or
  makes a part or a body the active one. The model above the sheet can still be turned and picked
  from until the sheet is pulled up. It leaves as a sketch or a tool begins, and for a pick on the
  model that a setting asks for, after which it is back. On its side an iPhone gives a sheet the
  whole screen.
- A swipe to the right goes back to the list from the screen's edge only. iOS takes one from
  anywhere, which over the canvas is a hand sliding the view.
- A tool that makes something, Extrude or Hole, has its card at the foot of the canvas with Cancel
  and Done under it. The card scrolls, and leaves the model in sight with the keyboard up.
- Undo, Redo, the View menu, Settings and About are in the toolbar's More menu, there being no
  menu bar.
- The rails show no names unless Settings asks for them. In a sketch held upright the view cube is
  put away: the hint and the rails need its place.
- A field for a number has the number pad, with what was in it picked to be typed over. `=` over
  the pad begins a calculation and brings up the whole keyboard; `123` goes back, and the
  checkmark is Return, which the pad lacks.
- Picking on the model for a setting puts the sheet away, and the hint has a Done in place of Return
  and Escape; the sheet comes back after.
- A larger iPhone on its side is wide enough for the iPad's columns, and has them. The inspector is
  beside the model while the list is shut. With the list open too it lies over the model, and goes
  for a tool or a pick.
- On its side, the hint keeps between a tool's card and the view cube. The cube goes where the list,
  a card and the hint leave it no room.
- While a number is typed in a sketch on its side, the crumb and the hint are put away. The keyboard
  leaves room for the field alone.

What is done differently is in `PhoneLayout.swift` and `NumberPad.swift`, and asked for by
`phoneRoom` or `isPhone`, which are nil and false anywhere else.

**Light or dark.** Settings ▸ General ▸ Appearance is System, Light or Dark. On a Mac it sets
the application's own appearance, so menus, Settings and the open and save panels follow. On an
iPad it is in the View menu and is each window's color scheme. It stays on the device.

**Distraction-free.** View ▸ Distraction-Free Mode (⇧⌘D) hides the toolbar until the pointer
is at the top of the window, and on a Mac the rails until it is over them. On an iPad a tap just
under the status bar brings the toolbar back too. The mode puts the sidebar and the inspector
away as well, unless Settings says not to. The panels' own state is left alone, so turning the
mode off brings back what was there. Settings can also hide the rails' names or buttons, and
give the toolbar a background.

**Settings synced through iCloud.** Devices share rail preferences, Breadcrumbs, sketch sectioning and dimming, transition speed, detail during navigation, the initial intensity map setting and gizmo increments. Panel sizes and window views stay local. Without an iCloud account, all settings stay on the device.

## The rails

The left rail adapts to the selection. With nothing selected, it shows Search, Sketch, Add and New Body. Select a sketch for Extrude, Revolve and Sheet. Select edges for Fillet and Chamfer, plus Bend if they belong to a sheet. Select two bodies for Boolean operations. Each tile shows its shortcut. Press ⌘F to search by command name.

On an iPad and an iPhone each button takes a touch over 44 by 44 points (`RailMetrics`), a Mac's being a pointer's size. A rail taller than the room scrolls by a drag along it, also one that begins on a button.

The hint says what the tool in hand expects. The Select tool of a sketch has nothing to say, so its card has only the solver's verdict and any error, and there is no card in an empty sketch.

- **The way out is the first tile**, always with the same ✕ and Esc: Exit Sketching, Close
  Drawing, Close Render, or Done in a study. With something merely selected there is no such
  tile. Escape, a click on nothing or Deselect All (⇧⌘A) lets go of it.
- **A pick in the history while a sheet is up** puts the sheet away and shows the model with it
  picked. A pick made from the sheet, as by a dimension's link to what it measures, leaves the
  sheet up.
- **The sidebar's + adds what is made from the model**: drawings, bills of materials, renders
  and studies. At its head are Part and Body.

**Symbols.** Where SF Symbols has one that fits, a feature's symbol is the system's. Where it
has none, it is Dimensional's own, drawn as strokes by `Scripts/make-symbols.swift` and written
as SF Symbols templates, so it follows the text's size and weight. What a feature does is in
the primary color, and what it does it to in the secondary.

### Extruding on the canvas

Extrude (E) puts an arrow on the selected sketch, and the solid is rebuilt as the arrow moves.
Pulled away from the body the sketch was drawn on, it is joined to it. Pushed in, it is cut out
of it. Otherwise it is a body of its own. The distance can be typed instead. Return makes it
one step in the history and Escape takes it back.

An arrow seen end on cannot be pulled, so the view comes round to show it from the side. That
is judged by where the view is going and not by where it has got to, since a sketch just opened
may still be coming round square to its plane.

## The sidebar

The Model section shows the history as bodies, each listing in order the features that built
its solid. What a feature used up is folded under it: the sketch a pad swept, the solids a
boolean took with their own histories. The tree is read from the flat history and not stored.
How bodies and parts own things is in [The model](model.md#parts-and-instances).

- **One thing is active at a time**, a part or a body, and takes what is made next. A
  double-click on its row, its context menu, or changing one of its features makes it active.
  With none made active, the last body takes it.
- **New Body** adds an empty body to the active part and makes it active. Its row is marked
  Empty, and it builds nothing and is counted nowhere. The first solid made for it becomes the
  body under its name. While nothing is drawn in it, its origin is shown and its Origin row is
  open, since its planes are what it is started on. That is only how it is drawn, and nothing
  of it is written.
- **An Origin row picked** has its three axes and its point drawn on the canvas, where its body
  or part stands, for as long as it is picked. Its eye is apart from that: it draws the planes as
  well, and goes on drawing them when the row is let go of. An origin picked whole is not taken
  by any tool, so the rails stay as they are with nothing picked. Its planes, axes and point have
  rows of their own under it for that. While a reference is being picked, a click on the Origin
  row does nothing.
- **A name is typed over in its row**: Return with the row picked, Rename in its menu, or a
  click on the name of a row already picked, as in the Finder. Return keeps the name and
  Escape leaves it.
- **A drawing, a bill of materials or a render** opens by a click anywhere on its row, its small
  picture included.
- **A sketch already used** is not drawn, but its row's eye, Space or H keeps it shown, in front
  of the solid. It is still used, and not there to sweep again. This is a flag apart from
  hidden, because a used sketch is not drawn to begin with.

### The crumb

The crumb names where the work is: the document, each part down to the one worked in, the body
made active, and the sketch open, each with its row's symbol. A body active only by being the
last is not named, so a document just opened has no crumb.

- A click on any piece but the last goes out to it and picks what it names. It leaves an open
  sketch on the way.
- A click on the last piece picks it, and a second one types over its name. The document's name
  is the file's and is changed in the window's title.
- Escape with nothing in hand goes out one piece at a time and picks nothing.
- Past 560 points the names in the middle are cut short first and keep their symbols. On an iPad
  and an iPhone no name is cut short: a crumb with no room, there or in a narrower window, scrolls
  sideways. It stands at its last piece, goes back there as the work moves, and fades at an end
  that goes on.
- View ▸ Breadcrumbs turns it off. Escape works the same without it.

### Isolating

Isolate (⌥⌘I) draws the selected bodies or parts alone and glides to frame them. It is in the
View menu, on the rail and in a row's context menu, and is offered for a selection all of which
is in a body or is a part. A bar names what is isolated, and its Exit, or ⌥⌘I again, glides
back to the view there was.

Isolation is the view's, like a section. Nothing in the document is hidden, the sidebar still
lists all of it, and what is isolated is edited as ever. The bar is drawn whether or not the
crumb is, because it says what is seen and not where the work is.

### Dragging rows

A row can be dragged before or after another row, into a part or a body, or out of every part.
It takes with it every row picked, when it is one of them. Three things can change:

| Dragged | What changes |
|---|---|
| Into or out of a part | What it belongs to. It is given again in that part's coordinates, so nothing moves on the canvas |
| A sketch or a datum into a body | The body it is in |
| A feature up or down its own body | Which solid each feature of the body changes. Whatever used the body from outside is given the feature it now ends with |

Not every place can be had: a part's own things come before the parts in it, what is in no part
comes after every part, and a feature cannot come before what it is made from. These rules are
not worked out a second time for dragging. The app puts the row where it was asked to go, puts
the history in the order it is kept in, reads the tree again, and refuses if the row is not
where it was asked to be. So a place the pointer offers is one the document keeps.

Where the pointer is on a row says what it could mean, likeliest first: the upper part is
before it, the lower part after it, and the middle of a part or body into it. The first that is
allowed is marked with a line or a ring.

A material dragged onto a solid's row is given to it, and a file dropped anywhere on the
sidebar is imported. Copying and pasting rows is in
[The document](document.md#copy-and-paste).

### Sidebar icons in Exposé

macOS 27.2 draws a `Label`'s icon in a sidebar list, when it has no style of its own, as a layer
blended against what is behind it. The window server leaves such layers out at many scales, so
in Mission Control and App Exposé the icons blink or go missing. Every row's icon therefore
takes a foreground style of its own (`sidebarIconInk`), which draws the accent color or gray by
hand. A new row's icon must take it too.

To see whether a new macOS still needs this, build with
`make app DEFINE=SIDEBAR_ICONS_SYSTEM_STYLE` and follow the comment over `sidebarIconInk` in
`Sources/App/SidebarRows.swift`. The fault can be shown without Exposé by a private build of a
renamed copy. `SLSSetWindowTransform` (SkyLight, found with `dlsym`) scales one window as Exposé
does, and `CGWindowListCreateImage` pictures it. At 0.964 and 0.611 of full size the icons are
missing, and at 1 and 0.5 they are there.

## The inspector

The inspector shows the selected feature's numbers, or the document's when nothing is selected.
A feature's editor lists first what it is picked from, then its settings.

### Picking what a feature refers to

Each row that names a solid, a face, an edge or a sketch has a target button. While it is
pressed, clicks on the model go into that reference and the feature stays selected.

- **One thing** (a solid, a decal's face, a mate's end) takes one click and is done.
- **A list** (a shell's faces, a fillet's edges, what a datum is made from) stays open. A click
  adds and a second takes off. What is listed is lit. Return, Escape, the button again or
  selecting anything else ends it.
- **A click that cannot be used** is refused with the reason, and the picking goes on: an edge
  where a face is wanted, or a solid built after the feature.
- **A row that names a whole solid** also has a menu of the solids that could be used, since one
  already used up cannot always be clicked. A sketch is taken by a click on its lines or its row.
- **Each click is one undo step.**

A face or an edge a feature lists is one of the solid it works on as it finds it, and the
feature may have removed it. So while one is picked, the view is rolled back to just before the
feature, and put back after. Fixtures and loads are on the part as it ends up and roll nothing
back.

A feature that something is built on is not drawn itself. Picked in the sidebar, the faces that
carry its name are lit on every solid drawn. They are lit only, and not picked.

### Number fields

Every number field is a calculator. `25.4/2` and `2 in + 1 mm` leave the number they come to. A
bare number is in the field's unit. Beginning with `=`, or naming a value, keeps the calculation
too, and the field then shows the number tinted and the calculation when clicked into. What does
not come to a number stays as typed, in red, and changes nothing. Values themselves are in
[The model](model.md#named-values), and how a kept calculation is written is in
[Formulas](../cadmium/syntax.md#formulas).

A length or an angle is shown to a few decimal places. A plain number, such as an equation's
constant or a load, may be of any size. Where those places would leave too little of it, it is
shown to eight figures, in powers of ten if need be: `-7.2065825e-8`.

A size the part is made to also takes what it may be out by, typed after it
([Tolerances](../cadmium/syntax.md#tolerances)). Typing the size again without one takes it
away. A size that follows values that have tolerances is out by what the calculation comes to:

- Each side goes to the side the result moves to. A bore of 6 mm that may be 0.012 over leaves
  `20 mm - bore` out by 0.012 under and nothing over.
- Several values combine in quadrature, not by adding the worst of each. Two walls of ± 0.1
  make ± 0.14.
- Such a tolerance is not written to the document or offered for typing over, since it is worked
  out again with the size. One typed on the size itself is used instead.
- The sketch solver takes no notice of tolerances. Drawings show them.

## The keyboard

A tool's key is a plain letter, shown on its tile. The Tools menu lists every command on the
rails that has a key, made from the same items the rails draw, and under them the canvas's own.

**Who a key is for** goes by what holds the keyboard:

| Holder | What the canvas still gets |
|---|---|
| The canvas, or the window itself | Every key |
| The sidebar's list | All but the arrows, which move its rows, and Return on a row, which renames it |
| A control | Letters, Escape and Delete. Tab, Space, Return and the arrows are the control's |
| A field being typed in | Nothing |
| A window under a sheet or not in front | Nothing |

⌘↓ opens what is picked from anywhere but a field.

The menu's key equivalents are a second way to the same press, since the canvas takes a key
before the menus are asked. Two rules keep them honest. They are set only while the canvas's
letters are live, so a letter typed into a field is the field's. And one press that reaches
both within a quarter of a second acts once. Where two tools share a key, the first enabled one
has it. With a tool in hand, no other tool's key works.

**Escape steps back from the nearest thing**, one press at a time: a reference being picked, a
drag, the ruler, then a tool, a plane being chosen or what a sketch has in hand, then the sketch
itself. Outside those, a build whose capsule is up is stopped first. Then the selection is let
go, then the study is left, then the scope goes out one piece at a time.

### Without a pointer

With Keyboard Navigation off, Tab goes between the canvas and the list. With it on (System
Settings ▸ Keyboard), Tab also reaches the rails, the crumb and the inspector's fields and
rows, and a ring round the canvas says when it has the keys.

| Where | Keys |
|---|---|
| The canvas | → ← step through the solids in the list's order. ↓ goes in to faces, then edges, and ↑ comes back out. ⇧ adds to what is picked. Return opens it. ⌥ with an arrow turns the view 15°, ⌥⇧ slides it a tenth of what is seen, ⌘= and ⌘− zoom |
| Choosing a sketch's plane | ← → go round the three planes, ↓ to the faces seen, ↑ back. Return or Space starts the sketch |
| Picking a reference | The arrows step as above and Space takes it |
| A sketch, selecting | → ← go through its pieces, then the origin and axes. ↓ goes in to a piece's ends and center |
| The list | The arrows move its rows, → opens one and ← shuts it, Return renames, ⌘↓ opens |
| Search (⌘F) | ↑ ↓ choose and Return runs |

Faces go in reading order as they are seen, in rows a sixth of the height apart, with the hidden
ones after. A face's edges go clockwise from twelve o'clock.

The Model menu has what a right-click on a row offers, because a menu bar is a key away and a
right-click is not. RealityKit's `ARView` asks to be a stop of its own in the key loop, so the
canvas hands the keyboard on from it.

## Several windows on one document

File ▸ New Window for Document (⌥⌘N) opens another window on the document in front, on a screen
that has none of its windows if there is one. It starts with the same view, rows, panels and
model drawn.

| Shared | Each window's own |
|---|---|
| The document, Undo, Save and the edited mark | View, selection, tool, sketch, open sheet, panels, section, roll-back and build |

The window the document opened in stays the document's own. Only it keeps how the document was
last looked at, keeps exports up to date, tells Spotlight, answers the values, keeps the meshes
of what is saved, and asks when the file has changed on disk. Closing it closes the others.
Closing another closes only that one, and it is not opened again at the next launch.

The document makes the window itself through `NSDocument.makeWindowControllers`. A window hosted
by hand has the document's Save and Undo but not the menus, since SwiftUI's commands follow only
the windows SwiftUI made.

## A build under way

A build never holds the window. It is made away from the main thread, the last model built stays
on screen, and everything works on that one meanwhile. How the evaluator and the kernel stop is in
[The model](model.md#stopping).

- **A change does not wait for the build before it.** The build under way is told to stop and
  the newest change is built. Nothing of a stopped build is shown. What it finished is kept, so
  the next build makes only the rest.
- **A change that builds alike stops nothing.** A window asks for its model more often than it
  changes it, and stopping at each ask would never finish opening a large document.
- **The first quarter second is left alone.** A model that builds in less is shown at every
  value a drag passes through. The cost is that a slow model shows nothing new while a value is
  dragged without pause, and follows when the hand rests.
- **A build that does not stop in ten seconds is given up on.** The session takes a new
  evaluator with nothing kept, and lets the old one go when its call returns.
- **The user can stop it**, by a click on the capsule or Escape once the capsule is up. Nothing
  is built in its place until the capsule is clicked again or something changes.

After 400 ms a capsule at the foot of the canvas says "Rebuilding…", or "Building…" before there
is a first model. Its ring fills with the features built of those to be built, and its last
fifth is the drawing. It is a button to VoiceOver too. It is held back while a section slides,
since each step of that is a build.

Exports, saves and `dimensional-probe` build with an evaluator of their own, so none of this
touches them. A drawing is made again and a mate settled only when a build has finished. What is
drawn before the first build is in is in [The canvas](canvas.md#the-first-picture).

## Design decisions

| Decision | Reason |
|---|---|
| The rail offers only what applies to the selection | The model has the window. Everything else is found by name in Search |
| The tree is worked out from the history, not stored | There is one account of the model, and a drag is checked by reading the tree again |
| The list is one drop target, not one a row | A drop between two rows lands on neither |
| Where a row is, is asked of a view behind it | `onGeometryChange` does not fire when the table scrolls or moves a row |
| A tool's letter is taken before the menu bar is asked | As a key equivalent alone it would take a letter typed into a field |
| A build is stopped, not queued behind | Waiting for the rest of a build no longer wanted is the one cost that buys nothing |
| Picking for a reference is a mode with a button | A plain click lets go of the feature, so changing a reference would need a modifier that nothing says |

## How it is checked

`BuildStopTests` checks that a stopped build says nothing failed, keeps what it finished and is
never shown over a newer one. `TreeMovingTests` covers dragging rows, `FeatureTreeTests` what the
tree lists, `SettingsSyncTests` the iCloud copy and `SymbolTests` that every feature has a symbol
the app can draw.

Halfway through The Widget's first build, a changed value brings the new model between two
thirds of a whole build after the change and a quarter second more than a whole one.

The switches below are for debug builds. Those that edit or save change the document they are
given, so give them a copy.

| Switch | What it does |
|---|---|
| `DIMENSIONAL_SCENARIO=direct` | Models from an empty document through the calls the window makes, with a picture at each step |
| `DIMENSIONAL_SCENARIO=references` | Presses the inspector's target buttons and clicks through them |
| `DIMENSIONAL_SCENARIO=sidebar` | Renames rows by keys and clicks |
| `DIMENSIONAL_SCENARIO=crumb` | Checks the crumb on a body in a part in a part |
| `DIMENSIONAL_SCENARIO=isolation` | Checks isolating and leaving it |
| `DIMENSIONAL_SCENARIO=rebuild` | Changes a value halfway through a build, stops builds, and drags a quick model through forty values. Takes a document. `DIMENSIONAL_REBUILD_VALUE` names the value |
| `DIMENSIONAL_WINDOW_PROBE=keys` | Checks the keys, the menu's and the canvas's |
| `DIMENSIONAL_WINDOW_PROBE=stop` | Builds the document again whole, stops it with Escape, and clicks beside the capsule and on it |
| `DIMENSIONAL_WINDOW_PROBE=sidebar` | Clicks a row's name, again after a pause, and a render's picture |
| `DIMENSIONAL_WINDOW_PROBE=drop` | Drops the file `DIMENSIONAL_PROBE_FILE` names on the sidebar, the canvas and the inspector |
| `DIMENSIONAL_WINDOW_PROBE=droprows` | Drags rows of the tree, and a material onto a solid |
| `DIMENSIONAL_WINDOW_PROBE=clip` | Sends Copy, Paste and Cut |
| `DIMENSIONAL_BUILD_CAPSULE=0.4` | Shows the capsule that far along, or `stopped` |
| `DIMENSIONAL_EDIT_PROBE=1` | Suppresses the last feature that is not a sketch, takes that back, and says how long the main thread was kept from turning while the document opened and each was built |
| `DIMENSIONAL_SAVE_PROBE=1` | Makes one edit, saves as the Save command does, says whether the document knew it had changed and Undo had the edit, and quits. `undo` takes the edit back first. `autosave` leaves the saving to the document group. `twice` edits and saves again. `autosaves` edits six times while the package is stirred from outside, and fails if the document is read again or left unsaved. A path ending in `.dimensional` saves there. `watch` only says what the document holds while the package changes on disk; `watch-edited` edits first, and `watch-edited:Revert` presses that button of the sheet that asks |

A scenario needs `DIMENSIONAL_SNAPSHOT=out` for where its pictures go, and a window probe takes
`DIMENSIONAL_PROBE_OUTPUT=out` for the same. By hand: Tab does not move the focus in a window
that is not in front, and a click made through Accessibility selects without moving the first
responder. A script driving a copy in the background must give the canvas the keys with a real
click.

## Limitations

- From the keyboard, drawing, bill-of-materials and render rows can only be opened from the
  Model menu. A sketch cannot be drawn by typed coordinates, and a drawing's details and
  dimensions are placed with the pointer.
- On an iPhone, hints still speak of clicks and keys, several things cannot be picked at once
  in the list, and a tool's card covers much of a low screen on its side. Nothing has been tried on
  a device.
- Print (⌘P) does nothing on an iPad or an iPhone. ⌫ and Escape in the sidebar's lists work on a Mac only.
- A mate's end cannot be picked on a solid that an instance shows.
- A command chosen before a new window's first frame reaches the window it was opened from.
- Other work that asks the window's evaluator, such as a measurement, waits for the build in
  hand.

## Source files

| File | What is in it |
|---|---|
| `Sources/App/DocumentView.swift` | The document window |
| `Sources/App/DocumentSession.swift` | A window's state: selection, view, builds; the capsule |
| `Sources/App/WindowChrome.swift` | The canvas under the panels, the toolbar, distraction-free |
| `Sources/App/Workbench.swift` | What the rails offer, and what Escape, Return and each key do |
| `Sources/App/ToolRail.swift` | How a rail is drawn |
| `Sources/App/PhoneLayout.swift` | What an iPhone lays out differently |
| `Sources/App/NumberPad.swift` | The number pad over an iPhone's fields |
| `Sources/App/FeatureList.swift`, `SidebarRows.swift` | The sidebar and its rows |
| `Sources/App/TreeDrop.swift`, `Sources/Core/TreeMoving.swift` | Dragging rows, and where they may go |
| `Sources/App/ScopeCrumb.swift`, `Isolation.swift` | The crumb and isolating |
| `Sources/App/Inspector.swift`, `NumberField.swift` | The inspector and its fields |
| `Sources/App/ReferencePick.swift`, `FeatureLighting.swift` | Picking for a reference, and lighting what a feature made |
| `Sources/App/KeyMenu.swift`, `KeyboardReach.swift`, `CanvasKeyPicking.swift` | The Tools menu, who a key is for, and picking by keys |
| `Sources/App/DirectModeling.swift` | Extruding on the canvas |
| `Sources/App/DocumentWindows.swift` | More windows on one document |
| `Sources/App/AppAppearance.swift`, `CloudSettings.swift` | Light or dark, and settings that follow the user |
| `Sources/Core/BuildAttempt.swift` | One build, that can be stopped or given up on |
| `Sources/Core/Symbol.swift` | The symbols, the system's and Dimensional's own |
