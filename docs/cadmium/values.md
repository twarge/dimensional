# Named values

[Cadmium](../Cadmium.md) › Named values

Define document-wide values in `values.calcium`, alongside `model.cadmium`. Calcium supports calculations with units. Write one definition per line.

```calcium
wall = 3 mm
width = 40 mm
hole diameter = 5 mm + 2 * 0.1 mm
holes = width - 2 wall
```

Names can contain spaces. Formulas can refer to other values and carry units through the calculation. Dimensional preserves the original Calcium text.

To add a note, start at the left margin. Indented lines always count as calculations. A hyphen or slash between words, as in `broad-area`, or a parenthesis after a space doesn't turn a note into a calculation. If a note contains other arithmetic symbols or an `=`, end it with a period. Start headings with `#`.

```calcium
# Laser

A broad-area diode at the origin shines along Z, its fast axis along Y

stripe width = 0.1 mm
```

Nothing else in the file is passed over. A line Calcium cannot read, or an
answer it cannot work out, is said with its line: in the app beside the line,
by `check` under `valueProblems`, and by `Dimensional values`. Calcium reads `in`
before a power as the word that converts, so a cubic inch is `inch^3`:
`volume of Peg in inch^3`, never `in in^3`, which is said to be unreadable.

A number in the model follows a value by saying so where it is written (see
[Formulas](syntax.md#formulas)):

```calcium package=follow
wall = 3 mm
width = 40 mm
```

```cadmium package=follow figure=values-follow from=1,-1,0.8
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Box = body() {
  Shell = box(length = var 40 <= width, width = var 40 <= width, height = 20)
  Hollow = shell(thickness = var 3 <= wall, faces = [Shell.end])
}
```
<!-- figure values-follow An open square box with walls 3 mm thick -->
<img src="figures/values-follow.avif" alt="An open square box with walls 3 mm thick">
<!-- /figure -->

Only a feature's own numbers and a sketch dimension's value can follow a
value; the positions a sketch draws are where its constraints put them.

A value may say what it may be out by, as Calcium writes a measured value:
`wall = 3 ± 0.1 mm`, or `bore = 6 ±[+0.012, -0] mm`. Every size that follows
it is then out by what its formula comes to, `var 6 <= 2 wall` by 0.2, with
nothing written after the size (see [Tolerances](syntax.md#tolerances)).
Two values that are each out combine as independent errors do: with
`wall = 3 ± 0.1 mm` and `skin = 3 ± 0.1 mm`, `wall + skin` is out by 0.14,
and `2 wall` by 0.2.

A name that is also one of Calcium's units or constants takes its place:
after `m = 3`, `m` is no longer the meter. The app marks such a name, and one
with the word `in` in it, which Calcium reads as a conversion.

A line may end in `=>`, and the app then writes what it comes to after the
arrow: `width / 2 => 20 mm`. Nothing reads the answer back.

The `<=` in the model is the same arrow seen from the answer's side: Calcium
writes `width / 2 => 20 mm`, and Cadmium writes `var 20 <= width / 2`, 20 from
`width / 2`. It never means less than or equal. Calcium does compare with
`<=`, and one in a calculation still does: everything after the first arrow is
the calculation.

`Dimensional values FILE` prints every value and what it comes to, and
`Dimensional set FILE "wall=4 mm"` changes one and saves the document (see
[The command line](working.md#the-command-line)).

## A part's own values

A part may have values of its own. What is in the part sees them before the
document's, and a name the part defines again is that one inside it. The app
keeps them in a file of the package, named by the part's statement:

```calcium package=part-values file=Values/Bracket.calcium
wall = 4 mm
```

```cadmium package=part-values
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = part(values = "Values/Bracket.calcium") {
  Plate = body() {
    Slab = box(length = 30, width = 20, height = var 4 <= wall)
  }
}
```

```calcium package=part-values
wall = 3 mm
```

Here the document's `wall` is 3 mm, and inside `Bracket` it is 4 mm. What
the part's values work out from a name the part defines again uses the
part's: with the document's `hole = peg + 2 mm` and the part's `peg = 8 mm`,
`hole` inside the part is 10 mm.

A body may have values of its own too, in the same way, as a block first in
its braces.

## Values written in the text

Values can also be written in the text itself, in a `values { … }` block of
Calcium, its lines set in two spaces and the block closed by a `}` on a line
of its own:

```cadmium
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

values {
  wall = 3 mm
}

Bracket = part() {
  values {
    wall = 4 mm
  }
  Plate = body() {
    Slab = box(length = 30, width = 20, height = var 4 <= wall)
  }
}
```

A document says its values in one place, in `values.calcium` or in a block,
and writes them back where they were. A document that is one file has all its
values this way.

## Overrides

An instance can show its part built with some of its values changed:

```cadmium figure=values-overrides from=1,-1,0.8
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Bracket = part() {
  values {
    wall = 4 mm
  }
  Plate = body() {
    Slab = box(length = 30, width = 20, height = var 4 <= wall)
  }
}
Thicker = instance(Bracket, position = [40, 0, 0], overrides = { wall = "10 mm" })
```
<!-- figure values-overrides Two plates side by side, the second one thicker -->
<img src="figures/values-overrides.avif" alt="Two plates side by side, the second one thicker">
<!-- /figure -->

Each override is a name and the Calcium it is given, in quotes. The instance
shows a copy built with them; the original is unchanged. Only a name that
what it shows already uses can be changed, `{ wall height = "10 mm" }`. An instance of an
instance adds its changes to those of the one it shows, and wins where both
change a name.

## Measured values

What the model measures of itself is a value too, named for what it is and
what it is of:

| Name | Is | Unit |
| --- | --- | --- |
| `volume of Peg` | the solid's volume | mm³ |
| `area of Peg` | its surface area | mm² |
| `mass of Peg` | its mass, where its material says how dense it is | g |
| `length of Peg`, `width of Peg`, `height of Peg` | how far it reaches along X, Y and Z, as it was built | mm |
| `volume of Fixture`, `mass of Fixture` | of every body in a part, and in the parts in it | mm³, g |
| `volume of Screws`, `mass of Screws`, … | of every screw, nut and washer a `fasten` places, by the `fasten`'s name | mm³, g |

A body or a part goes by its name. A name in Calcium is words of letters,
figures and `_` between spaces, so another is made one: what
cannot be in a word is `_` between two things that can, `M3×8` is `M3_8` and
`O-ring` is `O_ring`, but a space in a word that begins with a figure,
`3-way` is `3 way`; and figures standing alone join the word before, `Body 2`
is `Body2`, since Calcium would read them as a number to multiply by. Where
another solid has it already, it is said after the name of the part it is in,
`Kit Pin`, or with nothing to tell it by, with a number, `Pin_2`.

What an instance in a part shows is not counted in the part's volume or mass.
A value of the document's own with one of these names is used instead of the
measurement.

What makes no solid has nothing to measure, and none of these names: a light
source, a detector, a study.

A measured value can be used in the values, `cost = mass of Peg * 0.02 / g`,
and is printed by `Dimensional values`. A number of the model cannot follow
one, since what the model measures depends on that number.
