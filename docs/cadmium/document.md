# The document

[Cadmium](../Cadmium.md) › The document

Finder displays a Dimensional package as a single file. The underlying folder contains the document's source text and the files it references.

```
Bracket.dimensional/
    model.cadmium            the history that is in no part
    Parts/Fixture.cadmium    each part that is in no other, named after it
    Studies/Stress.cadmium   each study, with what it is solved with
    Drawings/Sheet.cadmium   each drawing
    values.calcium           the document's named values
    Values/Fixture.calcium   a part's own values
    Imports/Screw.step       a STEP, STL, OBJ or 3MF file the history imports
    Decals/Logo.png          a picture a decal shows
    Materials/Invar.cadmium  a material of the document's own
    exports.cadmium          what is exported, and the renders
    bom.cadmium              the bills of materials
```

Every package includes `model.cadmium`. Dimensional creates the other files as needed and removes them when they're empty. Folder names start with capitals. Files at the package root use lowercase names.

Dimensional saves the source as text and omits arguments that match their defaults. The format uses no JSON, and nothing derived from the source is stored. Finder icons and Quick Look previews are generated on demand.

## One notation, however many files

Every file in the package whose name ends in `.cadmium` is read as part of one
document, whichever folder it is in. The layout above is only where each thing
is put when it is new. A statement may be in any of the files, and a thing read
from one file is written back to that file, so a drawing written by hand into
`model.cadmium` stays there, and the exports a build machine wants may live in
`ci/exports.cadmium`.

The history is all the files' features together, each read after what it
names, so a part in one file may be sketched on a face of a part in another.
What is said *about* the history (drawings, studies, bills of materials and
their items, renders, exports and values) is read after all of it, and may
name anything in it.

A part that is in no other is written whole, braces and all, to
`Parts/<its name>.cadmium`. The parts' files are read in the order of their
paths, which is the order the parts come in, unless `model.cadmium` says
another:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Lid = part() {
  Cover = body() {
    Slab = box(length = 30, width = 20, height = 2)
  }
}

Rig = part() {
  Frame = body() {
    Beam = box(length = 40, width = 4, height = 4)
  }
}

parts([Rig, Lid])
```

`parts([…])` is written only where the order is not the order of the files.

## What is the document's

A save writes only the files that differ, and removes only what is the
document's own and no longer part of it: a file of Cadmium, `values.calcium`,
and what is in the folders the app fills itself (`Values/`, `Imports/`,
`Decals/`, `Drawings/` and the rest). Anything else in the package, a README
or a datasheet, is left as it is, and a change to it is no change to the
document. A file or folder whose name begins with a full stop, such as `.git`,
and anything inside another `.dimensional` kept in the package, is not read
and not removed.

## One file

A document can also be one file, `Bracket.cadmium`, for where a folder cannot
go. It is the same text, with everything the package keeps in files of its own
written inside it:

- the named values as a `values { … }` block, and a part's own values as the
  same block first in the part's braces (see [Named values](values.md));
- an imported STEP file as its text, `importStep(text = "…")`, and the same
  file imported again as `importStep(sameFileAs = Screw)`;
- an imported mesh as its bytes in base64, `importMesh(data = "…", format =
  stl)` (or `obj`, `threemf`);
- a decal's picture as `data = "…"`, its bytes in base64;
- a material of the document's own as its `material(…)` statement.

A one-file document opens, edits and saves as it is. Save As from it, in the
app, makes a package again, each thing put in the file its kind is put in.
`Dimensional save Bracket.dimensional -o Bracket.cadmium` makes the one file
from a package, and `-o Bracket.dimensional` the other way.

## Versions

Every file of Cadmium begins with the version of the notation it is written in:

```cadmium
@cadmium(version = 1)

Block = body() {
  Cube = box(length = 10, width = 10, height = 10)
}
```

The version is 1. It goes up whenever the notation gains anything, and the app
writes its own version into every file it writes. A document with any file in
a newer version than the app reads is refused whole, for reading and for
writing alike, with a message saying to update Dimensional; nothing of it is
guessed at, and the app does not write into a package that holds such a file.
Editing the version down is not the way round it: what the newer notation
says would then be refused, or read as something else.

Attributes, the lines that begin with `@`, come before any statement. A file
has only `@cadmium(version = …)`, which comes first and is checked before the
rest is read, and in `model.cadmium` `@settings(…)` after it; any
other attribute, or an argument an attribute does not take, is refused. What
is written before version 1 existed, as `model.txt`, is not read.

The format is not yet released, and version 1 is still changing: until it is
released, a document from an older build is converted when the app changes, not
read in an older form.

## Units

`model.cadmium` gives the unit the document's lengths are in, right after the
version, and only `model.cadmium` says it: it holds for every file of the document.

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = in)

Block = body() {
  Cube = box(length = 1, width = 25.4mm, height = 0.5)
}
```

A length with no unit is in the document's unit, `mm`, `cm`, `m`, `in`, `ft`
or `yd`. A number may carry its own unit, written straight after it with no
space, and is then converted; the app writes each length back in the
document's unit, with no unit of its own, so the box above is written back
`length = 1, width = 1, height = 0.5`. Changing the document's unit moves
nothing: the same lengths are written again in the new unit.

Any other number is in the unit its quantity is said in: an angle in degrees,
a time in milliseconds, and a study's force in newtons, pressure in megapascals
and temperature in degrees Celsius (see [Studies](studies.md#units)). Another
unit of the same kind is converted, as `0.5rad`, `2s`, `1kN`, `40psi` or
`300K`, and a unit of another kind is refused.

A unit is read by Calcium, the notation of the [named values](values.md), and
is written as Calcium writes one: a unit's name, a power of it, `cm^3` or
`s^-1`, and those multiplied and divided, in brackets where need be,
`7.85g/cm^3`, `25W/(m^2*K)`. Whatever unit Calcium knows is taken where a
number of its kind is: `0.4375inch`, `3mil`, `90°`, `1turn`. Calcium tells
upper case from lower, `MPa` from `mpa` and `Mm` from `mm`, and reads `in`
before a power as the word that converts, so a cubic inch is `inch^3`, never
`in^3`.

| Quantity | Units, among those Calcium knows | With no unit |
| --- | --- | --- |
| Length | `mm`, `cm`, `m`, `in`, `inch`, `ft`, `yd`, `mil`, `um` | the document's unit |
| Angle | `deg`, `°`, `rad`, `turn` | degrees |
| Time | `ms`, `s` | milliseconds |

Where a view is put on a drawing's sheet is in the sheet's millimeters, and a
drawing's dimensions are in the document's unit unless it says another (see
[Drawings](drawings.md#the-sheet)).

Named values carry their units in the values file: `wall = 3 mm`. They are
written in Calcium, which has units of its own, and a formula is kept as it is
written, never converted; see [Named values](values.md).
