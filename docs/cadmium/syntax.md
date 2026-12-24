# Syntax

[Cadmium](../Cadmium.md) › Syntax

Cadmium describes the model with statements that Dimensional can read and write. It has no numeric variables, arithmetic operators or user-defined functions. Write calculations in Calcium using [named values](values.md).

## Statements

Write one statement per line. Most statements assign a name to the result.

```cadmium body
Plate = box(length = 60, width = 40, height = 6)
Edge = chamfer(length = 1, edges = [edge(Plate.end, Plate.u_min)])
```

In the first statement, `Plate` names the result of `box`. The arguments in parentheses specify its dimensions. Statements such as sketch constraints and `export(Render)` don't produce a result you can reference, so they have no name.

For bodies, parts, sketches, drawings, studies and bills of materials, enclose nested statements in braces after the call.

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Spacer = body(material = "nylon") {
  Ring = sketch(on = XY) {
    e0 = circle(center = [var 0, var 0], radius = var 8)
    e1 = circle(center = [var 0, var 0], radius = var 4)
  }
  Tube = extrude(Ring, length = 5)
}
```

A file of Cadmium begins with lines that start `@`: `@cadmium(version = 1)`
first in every file, and `@settings(defaultLengthUnit = mm)` after it in
`model.cadmium` (see [Versions](document.md#versions) and
[Units](document.md#units)). Nothing else comes before them.

## Arguments

An argument is labeled, `length = 60`, but for the one thing a statement
works on, which comes first and has no label: the sketch an extrusion extrudes,
the edge a constraint holds, the feature a pattern repeats.

```cadmium body
Outline = sketch(on = XY) {
  e0 = circle(center = [var 0, var 0], radius = var 10)
}
Disc = extrude(Outline, length = 3)
```

An argument the statement does not take, one without its label, or one said
twice, is refused with a message that says what was wrong and on which line;
nothing in a statement is passed over unread. A number out of the range an
argument takes is refused, never moved into it. Arguments may come in any
order; the app writes them in a fixed one. An argument left out has its
default, and the app leaves out every argument that has its default: it writes
only what differs. Each thing has one way of being written.

## Values

| Kind | Written | Notes |
| --- | --- | --- |
| Number | `6`, `-2.5`, `1e-3`, `0.4375in`, `90deg`, `7.85g/cm^3` | a unit, if any, straight after it, as Calcium writes one; see [Units](document.md#units) |
| String | `"aluminum"`, `"A \"quoted\" word"` | in double quotes; `\"`, `\\`, `\n`, `\t` inside |
| True or false | `true`, `false` | |
| Name | `Plate`, `Plate.end`, `e0.start` | what the history has named, and what is taken from it after a full stop; see [Names and scopes](#names-and-scopes) for `^Plate` and `.Plate` |
| List | `[60, 40, 6]`, `[Plate.end, Plate.u_min]` | in square brackets, separated by commas; a comma after the last is allowed |
| Object | `{ size = "M6x1", class = "6H" }` | labeled values in braces |
| Call | `edge(Plate.end, Plate.u_min)` | a statement's form, used as a value |

A point or a direction is a list of numbers, `[x, y, z]` in the model and
`[x, y]` in a sketch.

A word the notation itself defines, one of a set an argument chooses from, is
written bare, in camel case: `style = visualized`, `head = button`,
`boundary = convection`, `texture = beadBlasted`. A name that something else
defines is a string in quotes: a material, `material = "aluminum"`; a
standard, a size or a thread class, `size = "M6x1"`; a scale, `"1:2"`; a
color, `"#c0c4cc"`; and any text. A bare word given in quotes, or a string
given bare, is refused with a message that says which the argument takes.

`XY`, `XZ`, `YZ`, `X`, `Y`, `Z` and `ORIGIN` are the origin's planes, axes and
point wherever a plane, an axis or a point is taken, and nothing else may be
called them.

## Names

A name begins with a letter or `_` and goes on with letters, digits and `_`. It
may be several words, with one space or one hyphen between each and the next:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Turned Base = body() {
  Sketch 2 = sketch(on = XY) {
    e0 = circle(center = [var 0, var 0], radius = var 12)
  }
  Disc = extrude(Sketch 2, length = 4)
}
```

Any other name is written in backquotes: one that starts with a digit, or has
other punctuation in it, as `` `1/4-20 hole` `` and `` `Pad (copy)` ``. So is
`true`, `false`, and a name whose first word is `var`. The pieces of a sketch are
each called by one word, with no spaces or hyphens.
A thing has one name, which is what the sidebar shows. Two things in the same
braces cannot share one: a second is refused when the file is read, and in the
app it is given the next number, `Sketch 2`. Names may be repeated in different
braces: each body has its own `Sketch`, and each study its own `Fixture` (see
[Names and scopes](#names-and-scopes)).

## Comments

`//` begins a comment, which runs to the end of the line:

```cadmium body
// The plate the rest is built on.
Plate = box(length = 60, width = 40, height = 6) // 6 mm stock
```

Comments are read past and not kept. The app writes each file again from what
it read, so a comment is gone after the document is saved from the app or the
command line. Keep what should last in a note, which is a statement of its own
and can go anywhere in the history (see [Notes](features.md#notes)):

```cadmium body
Plate = box(length = 60, width = 40, height = 6)
Stock = note("From 6 mm stock.")
```

## `var`

A number written after `var` is worked out rather than chosen.

In a sketch, every position is written with `var`: it is where the solver last
put the point, and the sketch's constraints may move it. A position without
`var` is the same to the solver; the word is kept for whoever reads it.

```cadmium sketch
e0 = line(start = [var 0, var 0], end = [var 40, var 0])
horizontal(e0)
```

Elsewhere, `var` marks a number written only for whoever reads it, which the
app works out again: the diameter of a threaded hole is what its thread's tap
drill comes to, and is written last, after `var`:

```cadmium body
Plate = box(length = 30, width = 30, height = 10)
Spots = sketch(on = Plate.end) {
  e0 = point(at = [var 0, var 0])
}
Tapped = hole(Spots, depth = 8, thread = { size = "M5x0.8" }, diameter = var 4.2)
```

## Formulas

A number may follow a named value. The number is written after `var`, and
the calculation after the number and an arrow, `<=`, in Calcium as it stands:

```calcium package=formula
wall = 3 mm
holes = 30 mm
```

```cadmium package=formula
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Box = body() {
  Base = box(length = var 60 <= 2 holes, width = 40, height = var 3 <= wall)
}
```

The arrow says where the number comes from, and never compares (see
[Named values](values.md)). The number is what the calculation last came to,
so the text builds with nothing worked out; the app works it out again and
writes the new number when it saves. A calculation that has a comma of its
own, outside any bracket, is written in quotes: `var 12 <= "max(a, b)"`.

A bare number in a calculation, or in the values, is in millimeters whatever
unit the document is in. One with a unit keeps it, so that
`var 12.7 <= 0.5 in`.

A formula is written in place of one of a feature's own numbers, or a
dimension's; one written anywhere else is refused, with a message naming the
numbers that can take one.

## Tolerances

What a size may be out by is written after it with `±`, as Calcium writes a
measured value:

```cadmium body
Plate = box(length = 60 ± 0.1, width = 40 ±[+0.2, -0.05], height = 6)
```

`± 0.1` is the same either way. `±[+0.2, -0.05]` is out by more one way than
the other: the side over has a `+`, the side under a `-`. A tolerance written
on a number that follows a formula comes before the formula:
`var 3 ± 0.1 <= wall`. A tolerance that a size has only because its named value
has one (`wall = 3 ± 0.1 mm`) is not written: it is worked out again with the
size. A drawing shows the tolerance of each size it dimensions, and has none
of its own to say (see [Drawings](drawings.md#dimensions)).

## Names and scopes

The braces a statement is in say what it belongs to, and nothing else does.
A body's braces hold what is done to it; a part's hold its bodies, datums,
instances and mates and the parts in it; a sketch's hold its pieces and
constraints; a study's hold its fixtures and loads.

A name is looked for in the braces it is written in first, and then in those
around them. From outside a body, what is in it is named through the body:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Base = body() {
  Slab = box(length = 40, width = 40, height = 5)
}

Post = body() {
  Foot = sketch(on = Base.Slab.end) {
    e0 = circle(center = [var 0, var 0], radius = var 4)
  }
  Pin = extrude(Foot, length = 15)
}
```

`Base.Slab.end` is the top face of the box `Slab` in the body `Base`.

Where something nearer has the same name, put a `^` in front to pass over the
braces the name is written in and start from the ones around them. Each further
`^` goes out one more, so `^^Base` starts two levels up:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Rig = part() {
  Base = body() {
    Slab = box(length = 40, width = 40, height = 5)
  }
  Lid = body(position = [0, 0, 20]) {
    Base = box(length = 40, width = 40, height = 2)
    Seat = datumPlane([^Base.Slab.end])
  }
}
```

In the braces of `Lid`, `Base` is the box. `^Base` is the body beside `Lid`. From
where it starts, the name is looked for as any other is, there and then further
out. Only the braces of bodies, parts and studies count: a sketch's do not, so
in a sketch `^` starts from outside the body the sketch is in.

A `^` does not say what it goes out to. Copy the text of `Rig`, call the copy
`Rig 2`, and `^Base` in it is the copy's own base.

Put a full stop in front to start from the document itself, outside every part
and body:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Arm = body() {
  Bar = box(length = 40, width = 10, height = 5)
}

Rig = part() {
  Arm = body(position = [0, 30, 0]) {
    Bar = box(length = 20, width = 10, height = 5)
  }
  Near = datumPlane([Arm.Bar.end])
  Far = datumPlane([.Arm.Bar.end])
}
```

In the braces of `Rig`, `Arm` is the part's own body. `.Arm` is the one in the
document. After the full stop comes the whole path, so the part's own is
`.Rig.Arm`.

The app writes either only where the plain name would find something else: `^`
for what is in the same part or body, and a full stop for what is outside it.

Every piece of a sketch has a name, kept as it is written, `hub = circle(…)`;
what the app draws itself it calls `e0`, `e1`, `e2` …. The faces a piece makes
are named after it (see [Faces, edges and vertices](faces.md)).
