# The document

Dimensional stores each document as a package of text files. The app reads the entire package into a single value, edits that value and writes the files back in a consistent format.

See [The document](../cadmium/document.md) and
[Syntax](../cadmium/syntax.md) for the Cadmium syntax.

## The package

Finder displays a `.dimensional` folder as one file. Git can track the individual files inside it. See [The document](../cadmium/document.md) for the package layout.

- **Every file is one notation.** Every `.cadmium` file in the package, in any folder, is
  read as part of one document. The history is all their features together, each read
  after what it names. What is said about the history (drawings, studies' views, bills of
  materials, renders, exports) is read after all of it and may name anything in it.
- **The layout determines where new items go.** Each existing item returns to the file it was
  read from. A drawing moved by hand into the model's file stays there. There is one
  exception: a part in no other part, read from `model.cadmium`, moves to a file of its
  own at the next save, so that two people working on two parts do not edit one file.
- **What an import names may be anywhere** in the package, and is written back where it
  is.
- **Imports, meshes and pictures are kept byte for byte.** Several features that use the
  same file share one copy.
- **Names that differ only by case get files of their own.** A Mac's volumes ignore case,
  so `Leg` and `leg` would otherwise be one file and the last one written would win. The
  second is numbered.
- **Nothing in the package is derived**, except the answers after each `=>` in the values,
  which are written as Calcium writes them so that the file reads the same in any editor.
  Nothing reads an answer back.

The Finder's icon and what the space bar shows are made when asked for, by two Quick Look
extensions that build the document as the app does. What the app keeps to open faster is
in the system's caches and not in the package: the last meshes (see
[The canvas](canvas.md)) and the answers to studies (see [Studies](studies.md)). A
document is whole without them.

### One file

A document can also be one `.cadmium` file, with the imports, pictures and values inside
it, for where a folder cannot go. It opens, edits and saves as it is. File ▸ Export as One
File makes one, and Save As from it makes a package again. The app opens other formats, a
FreeCAD document or a STEP file, but writes only its own two forms, so the first save of
an import asks where to put the new document and never writes over the original.

## Reading

**The reader is strict.** A statement, argument, unit or word it does not know is refused,
with the file and the line. Nothing is passed over, because whatever was skipped would be
gone at the next save. A number out of range is refused and never moved into range.

**It takes more than the app writes.** The text is also written by hand. Units on numbers,
positions with or without `var`, and sketch pieces under any name are all read. Each
sketch is solved once as it is read, so positions need only be roughed in, and a dimension
changed in the text moves the sketch.

**It reads in the order of what is named.** The braces a statement is in say what it
belongs to, not when it is read. Two parts that each use something of the other need no
order between them. See [Order](model.md#order).

A document that cannot be read is not opened. The message gives the reason and says that
the document is a folder of text files that can be put right with Show Package Contents.

### Versions

Every file says the version of the notation it is in, and the app stamps its own on every
file it writes. The version goes up with each release that adds anything to the notation.
A strict reader would refuse the addition anyway; the version lets it say so plainly.

A document with any file in a newer version is refused whole, before anything else of it
is read, with the file, both versions and the advice to update Dimensional. The app does
not write over such a file either. A window whose document becomes newer on disk, from
another Mac or an agent, says so and saves nothing over it.

Until the first release there is no older form to read. When the notation changes, the
repository's documents are converted and the old reading is removed. After it, an older
version will be read and written back in the new one.

### Units

The model is always in millimeters. The document's unit is only how lengths are written
and shown, so changing it moves nothing: the same lengths are written again. Each is
written in the fewest figures that read back as the same length, so a document changed to
inches and back is written as it was. Calculations are never converted.

The unit is set in the inspector with nothing picked. Settings ▸ General ▸ New Documents
chooses the one a new document starts in.

## Writing back

The app writes each file again from what it read, not from the text as typed.

- The same document always gives the same text. Nothing in it is random and nothing is by
  position: features and sketch pieces go by name.
- Only what differs from a default is written, and each thing is written one way.
- Lengths and angles are rounded to a millionth of a millimeter or a degree. That is below
  what the kernel tells apart, and drops the noise a solver leaves.
- A plain number may be of any size, so it is written in the fewest figures that read back
  as it: an equation's constant of `-7.2065825e-8`, a B-spline's weight, a study's load, a
  material's resistivity, a camera's. One the solver worked out is written to twelve
  significant figures.
- Each part's statements come together, and a body's inside it. Two people who add to two
  parts merge without a conflict.
- Comments are not kept. What should last goes in a note, which is a feature.

## Saving

A save writes only the files whose bytes differ and removes only the document's own files
that are no longer part of it. The document's own are its Cadmium files, `values.calcium`,
and what is in the folders the app fills itself. A README, a datasheet or a `.git` stays,
and a change to one neither reloads the window nor makes an export out of date. An edit to
a document with a large STEP file therefore writes one small text file.

The system asks for a save into a copy of the package beside the original, and puts the
copy in its place when the writing is done. The app writes its changes into that copy
itself. The usual way, handing the system a tree of file contents, would write every file
each time.

A document that has not finished opening is not saved, because the window exists before
the file has been read and a save then would write an empty document over it.

Every edit is a step of Undo, and registering the step is what tells the system there is
something to save. Turning a study's results about changes the document without a step, so
the app tells the system's own document object instead (see [Studies](studies.md)).

## Changes from outside

A window watches its package. A `git pull`, an editor saving `model.cadmium`, an agent's
edit or another copy of the app is taken up as it happens.

1. The package says something in it changed. The app waits until 0.5 s has passed with
   nothing more, since a checkout changes many files.
2. It reads the package and compares what is the document's with what it last read or
   wrote. If they are the same, nothing happens.
3. If they differ it waits 0.2 s and reads again. If the two readings differ, or do not
   read as a document, as in the middle of a checkout, it does nothing: the end of the
   change is another change.
4. With nothing unsaved in the window, what is on disk replaces what is open. The open
   study and its view stay as they are.
5. With unsaved edits, the window asks: **Save Anyway** keeps them and replaces what is on
   disk; **Revert** takes what is on disk and drops them.

**Its own save is told by content, not by time.** What is written goes into the copy
first, and the package holds the old files until the copy is put in place. Meanwhile
iCloud may touch the package at any moment. So the app remembers both what the package
last held and what it has written since, and a package that holds either is as the
document left it.

Two faults of the system are worked round here:

- AppKit saves nothing over a file date it does not know, and asks about it. A hidden file
  added beside the model gives the package a new date and leaves the document as it was,
  so the app tells AppKit the new date.
- AppKit's own question about a changed file is kept from coming up. Its Revert first
  saves the edits as a version, and there a document of SwiftUI's `Document` protocol
  hangs, the main thread waiting on itself (macOS 27.2 SDK). The app asks in its own
  alert, and tells AppKit there is nothing to save until the answer.

## iCloud

The app has a folder named Dimensional in iCloud Drive, on the Mac, the iPad and the iPhone. The
system offers it in the save panel and the document browser, and shows it once a document
has been saved in it. A document there is watched like any other.

A few settings follow the user between devices, through iCloud's key-value store: the tool
buttons and their names, the row of names at the top of the canvas, cutting the model at a
sketch's plane and how far it fades, the pace of view transitions, the detail while the
view moves, and the gizmo's steps. The sizes of panels and a window's view stay on the
device.

The device's own settings remain what the app reads; the app only copies between them and
iCloud:

- What iCloud holds wins when it arrives, since it is the later word from another device.
- What is set here and differs from what iCloud holds is sent.
- A value is written only where it differs, so a copy one way is not answered by a copy
  back.
- When the iCloud account changes, all of the new account's settings are taken.

Without an account, or in a build signed without iCloud, settings stay on the device.

## Copy and paste

Cut, Copy, Paste and Duplicate (⌘D) work on what is picked in the model: a body whole,
with its sketches and datums; a part with all that is in it; a study with what it is
solved with; a sketch, a datum, an instance, an import. A feature of a body is copied as
its body.

What goes on the pasteboard is text in Cadmium: a document of what was copied and all it
is made from, such as the body a sketch is drawn on, with the document's values and
materials. So it builds by itself, and pastes into another document, an editor or a
conversation. Pasting reads it as any document is read and adds it under free names.

It is given where it stands in the document, whatever part it was in, and given again in
the coordinates of the part it is pasted into. A copy lies where what it was copied from
lies. Paste goes into the active part; Duplicate, into the part the original is in.

Beside the text goes a note only the app reads: which open document it came from and what
only came along. Pasted back into that document, what came along is not made twice, and
the copy of a sketch on a face is on that same face. If any of it has gone since, all of
it is pasted.

On the Mac the Edit menu's own commands do this. The app puts a responder after the window
in its chain, which is asked only when nothing with the keys answers, so a field being
typed in still takes them for its text. None of it is offered while a sketch is being
drawn.

## Design decisions

| Decision | Reason |
| --- | --- |
| Text in a folder, not a database or JSON | a person, a script, an agent and git can all read and change it |
| No arithmetic or variables in Cadmium | the app has to write back what it read; calculations live in Calcium, taken as it stands |
| Not kept a subset of KCL, which it began from | a call goes its own way where that says it better |
| Comments are dropped | files are written from the model, and a comment belongs to nothing in it |
| Refuse a newer document whole | read in part, it would lose the rest at the next save |
| Imports kept as separate, untouched files | megabytes of a vendor's text stay as shipped, and git stores them once |
| Meshes and study answers outside the package | they change with every save and are no part of what the document says |
| Ask when both sides changed | neither the edits nor what is on disk is thrown away unasked |

## How it is checked

| Test | What it holds |
| --- | --- |
| `LengthUnitTests` | the documents in `Examples/` save back byte for byte; a change of unit moves nothing |
| `StrictReaderTests` | takes every shape of statement in the repository's documents, says something more or wrong in it, and requires a refusal; units and ranges |
| `ScriptTests` | a save touches only what changed; what is the document's own; names that differ by case; a save on its way is no change from outside; every kind of feature survives the text |
| `NewerCadmiumTests` | a newer file anywhere refuses the document and is left as it was on disk |
| `PartOrderTests` | two people adding to two parts merge without a conflict |
| `SettingsSyncTests` | what is taken from iCloud, what is sent, and that a copy is not answered |
| `TreeMovingTests` | copying bodies and parts, free names, what only came along |

In debug builds `DIMENSIONAL_SAVE_PROBE` drives a real window. `autosaves` edits a
document six times while the package is stirred from outside and hidden files come and go,
and fails if the document is read again or left unsaved. `watch` and `watch-edited` report
what a window does while the package changes. `DIMENSIONAL_WINDOW_PROBE=clip` sends Cut,
Copy and Paste as the menu does.

## Limitations

- When two devices change the same document through iCloud, nothing on an iPad says so.
- One feature, with its sketch, cannot be pasted onto another body, and a sketch's lines
  cannot be copied inside the sketch editor. Drawings, bills of materials and renders have
  a Duplicate of their own and do not go on the pasteboard.
- Only a package is watched for changes from outside, not a document that is one file.

## Source files

| File | What is in it |
| --- | --- |
| `Sources/Core/Script/DocumentPackage.swift` | the package, its layout, saving what differs, versions, what the package is known to hold |
| `Sources/Core/Script/ScriptSyntax.swift` | the grammar and the parser |
| `Sources/Core/Script/ScriptReader.swift` | statements into features |
| `Sources/Core/Script/ScriptWriter.swift` | features into statements, and how numbers are written |
| `Sources/Core/Script/ScriptNames.swift` | names found and written by scope |
| `Sources/Core/Script/ScriptFormulas.swift` | formulas and tolerances after numbers |
| `Sources/Core/Script/DrawingScript.swift` | drawings |
| `Sources/Core/Clip.swift` | what copying takes, and pasting it |
| `Sources/Core/SettingsSync.swift` | the rules for settings in iCloud |
| `Sources/App/DimensionalApp.swift` | the document in the app: opening, saving, changes from outside |
| `Sources/App/PackageWatcher.swift` | watching the package |
| `Sources/App/CloudSettings.swift` | which settings go to iCloud |
| `Sources/App/TreeClipboard.swift` | the pasteboard and the Edit menu |
| `Sources/QuickLook/` | the Finder's icon and preview |
