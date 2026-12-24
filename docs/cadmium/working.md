# Editing Cadmium files

[Cadmium](../Cadmium.md) › Editing Cadmium files

You can edit a document by hand, generate it with a script or use an agent. Keep the package in version control to review changes.

**Reload the files after Dimensional saves.** The app reformats the source, removes comments, recalculates numbers and omits default arguments. Reloading before your next edit keeps you from overwriting those changes.

## The command line

Run the app executable directly to use the command line. For an installation in `/Applications`, set the shell variable `D` as follows.

```bash
D=/Applications/Dimensional.app/Contents/MacOS/Dimensional
```

These commands accept a `.dimensional` package, a single `.cadmium` file, a FreeCAD `.FCStd` file or a `.step` file. They run without a window, including on a build machine or with the screen locked.

| Command | Result |
| --- | --- |
| `solids FILE` | lists the final solids; exits with status 1 if the document can't be read or a feature fails to build |
| `values FILE` | the named values and what they come to, a part's own as `PART: NAME`, then what the model measures |
| `set FILE "wall=4 mm" … [-o OUT]` | changes named values and saves, in place without `-o`; a part's own value is `"PART: NAME=VALUE"`, and what one instance changes `"INSTANCE: NAME=VALUE"` |
| `save FILE -o OUT.dimensional` | saves as a package, or `-o OUT.cadmium` as one file |
| `render FILE -o OUT.png` | a picture of the model, as the canvas draws it, or of one sketch, as its editor does (below) |
| `export FILE [--into DIR] [--all]` | what the document's exports say (see [Exports](outputs.md#exports)), or with `--all` everything |
| `export-step FILE -o OUT.step [--body NAME]` | one solid as STEP |
| `export-stl FILE -o OUT.stl [--body NAME]` | the solids, or one, as binary STL |
| `export-3mf FILE -o OUT.3mf [--body NAME]` | the solids, or one, as 3MF: in millimeters, each body named and colored |
| `export-usdz FILE -o OUT.usdz` | the model as USDZ, with its materials |
| `export-pdf FILE -o OUT.pdf [--drawing TITLE]` | a drawing, or all of them, as PDF |
| `export-dxf FILE -o OUT.dxf [--drawing TITLE]` | a drawing as DXF: the sheet at 1:1 in millimeters, a layer for each kind of line |
| `bom FILE [--bom NAME] [-o OUT.csv]` | a bill of materials as CSV |
| `mcp` | serves the Model Context Protocol (below) |
| `help` | the full usage |

A first word that is neither a command nor a file is refused with exit status 2.

`save` is also a check that the format reads back as it is written: the
documents in `Examples/` save back byte for byte the same.

### Pictures

`render` draws the model as the canvas does:

| Option | Does |
| --- | --- |
| `--size 1200x800` | the picture's size in pixels |
| `--style visualized` | `shaded`, `visualized`, `wireframe` or `xray` |
| `--view front` | `isometric`, `front`, `top`, `right`, `rear`, `bottom` or `left` |
| `--from 1,-1,0.6` | looks from that way, framed so the model fills the picture: from the front right, above |
| `--at X,Y,Z` | puts that place in the middle |
| `--zoom 2` | draws it that many times larger |
| `--parallel` | without perspective |
| `--section z` | cuts the model square to an axis through its middle, leaving out the side toward the eye; `--section-at 5` cuts at that place, `--section-flipped` leaves out the far side |
| `--body Bracket` | draws that solid alone |
| `--lines edges,hidden` | the lines drawn over it: any of `edges`, `hidden` and `sketches`, or `none` |
| `--dark` | on a dark background |

```bash
"$D" render Bracket.dimensional -o bracket.png --size 1200x800 --from 1,-1,0.6 --section y
```

`--sketch NAME` draws one sketch in place of the model, as its editor shows
it: seen square on and filling the picture, on its plane's grid, with its
pieces, its points, its dimensions in the document's unit and the marks of
its constraints. The sketch is named as the text names it, `Plate.Outline`,
or `Fixture.Plate.Outline` in a part; the end of the name is enough where
only one sketch ends so, and a name that is not there is refused with those
that are.

```bash
"$D" render Bracket.dimensional -o outline.png --sketch Plate.Outline --size 800x500
```

Its colors are the editor's. Pieces are green once nothing of the sketch is
left free and white (black on the light canvas) while something is;
construction pieces are dashed blue, and what follows the model purple. A
dimension that drives is orange, and one that only measures is blue and in
parentheses. The marks are `H` and `V` for horizontal and vertical, `∥`,
`⊥`, `T` for tangent, `=`, `⊙` where points coincide, `∈` for a point on a
curve, `⋈` for symmetric and `⊠` for fixed.

A sketch takes these of the options above, and refuses the others:

| Option | Does |
| --- | --- |
| `--size 800x500` | the picture's size in pixels, a point of the editor's canvas to each |
| `--zoom 2` | draws it that many times larger, about its middle |
| `--model` | draws the model behind the sketch, faded back as the editor has it, and cut at the sketch's plane where some of it stands in front |
| `--dark` | on a dark background |

The pictures on these pages are made with `render`, from their examples, by
`make docs-check`.

## The MCP server

`Dimensional mcp` serves the [Model Context Protocol](https://modelcontextprotocol.io)
for Claude Code, Claude Desktop and Codex. There is no tool for each thing a
document can do: an agent edits the document's text, as a person would, and
the server gives it what the text alone does not.

```bash
claude mcp add --scope user dimensional -- "$D" mcp
```

```bash
codex mcp add dimensional -- "$D" mcp
```

| Tool | |
| --- | --- |
| `reference` | how Cadmium is written: a compact account of this documentation, for an agent about to write a document |
| `check` | whether the document reads, and if not the line and what is wrong; what did not build and why; each sketch not fully constrained; the solids (for an instance or a pattern of bodies that shows several, how many), values and mates |
| `inspect` | every face, edge and corner of a solid, with the exact text that names it |
| `render` | a picture of the model, with the same options as the command line; with `sketch`, of that sketch as its editor shows it |
| `read`, `edit`, `write` | the files, for clients with no file tools of their own; an edit is refused if the file has changed since it was read |
| `studies`, `solve` | a document's studies and their answers; `solve` solves one, which can take minutes, and is called again until it is done |
| `documents` | the documents open in the app |
| `status` | which Dimensional answered, and whether it is up to date |

A document open in the app with nothing unsaved shows each change as the
server writes it.

## Version control

A package is a folder of text files, so `git` diffs and merges it as it would
source code. Some habits help:

- Commit the package as it is. Nothing in it is derived, so there is nothing
  to ignore.
- A STEP file kept in `Imports/` is stored once by git, however many times the
  history around it changes.
- Let the app save before committing, so that the text is in the app's own
  form and a diff shows only what changed.
- Comments are not kept: put what should last in a [note](features.md#notes).
- A `.git` folder, or any hidden file, inside a package is not read and is
  left alone by a save.
- Each part, study and drawing is a file of its own, so two people working on
  different parts or on the drawings seldom touch the same file.
