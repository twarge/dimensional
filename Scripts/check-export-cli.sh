#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The command line's `export`, as CI runs it: a document's exports written
# headlessly, one beside it or several in "NAME Exports/", and a status
# that is not 0 when something could not be made. And a sketch's picture,
# from `render --sketch`.
#
#   Scripts/check-export-cli.sh path/to/Dimensional
set -u
tool="$1"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "export-check: $*" >&2; failures=$((failures + 1)); }

# The example, with what it exports itself taken out, and a drawing added.
# Its six studies stay: an export does not solve them, which takes minutes.
doc="$work/The Widget.dimensional"
cp -R "Examples/The Widget.dimensional" "$doc"
rm "$doc/exports.cadmium"
cat > "$doc/Drawings/Sheet.cadmium" <<'SHEET'
@cadmium(version = 1)

Sheet = drawing(of = [Widget Assembly.Turned Base], size = A4, scale = "1:1", title = "Base") {
  front = view(front, at = [100, 150])
  A = detail(front, center = [28.6, 0, 3], radius = 4, at = [200, 150])
}
SHEET

# Nothing chosen: refused, and nothing written.
"$tool" export "$doc" 2>/dev/null && fail "a document that exports nothing exited 0"

# One export: beside the document, named after it.
echo 'export(step)' > "$doc/exports.cadmium"
"$tool" export "$doc" > "$work/out.txt" || fail "a STEP export failed"
[ -s "$work/The Widget.step" ] || fail "The Widget.step was not written beside the document"
grep -q "The Widget.step" "$work/out.txt" || fail "the file written was not printed"
grep -q "END-ISO-10303-21" "$work/The Widget.step" || fail "The Widget.step is not a STEP file"

# Several: in "The Widget Exports/".
cat > "$doc/exports.cadmium" <<'EXPORTS'
@cadmium(version = 1)

Hero = render(azimuth = 34deg, elevation = 23deg, size = [320, 200])
export(step)
export(fcstd)
export(threemf)
export(Sheet)
export(Hero)
EXPORTS
"$tool" export "$doc" > /dev/null || fail "a several-file export failed"
for file in "The Widget.step" "The Widget.FCStd" "The Widget.3mf" Base.pdf Hero.jpg; do
    [ -s "$work/The Widget Exports/$file" ] || fail "The Widget Exports/$file was not written"
done
head -c 4 "$work/The Widget Exports/Base.pdf" | grep -q "%PDF" || fail "Base.pdf is not a PDF"
unzip -p "$work/The Widget Exports/The Widget.3mf" 3D/3dmodel.model | grep -q 'unit="millimeter"' \
    || fail "The Widget.3mf has no model in millimeters"

# The model alone as 3MF: one object a body, each named.
"$tool" export-3mf "$doc" -o "$work/alone.3mf" || fail "export-3mf failed"
unzip -p "$work/alone.3mf" 3D/3dmodel.model | grep -q 'name="Wood Base"' || fail "alone.3mf has no Wood Base"
"$tool" export-3mf "$doc" --body "Wood Base" -o "$work/wood.3mf" || fail "export-3mf --body failed"
[ "$(unzip -p "$work/wood.3mf" 3D/3dmodel.model | grep -c '<item ')" -eq 1 ] || fail "wood.3mf is not the one body"
# The body's 3MF opens again as a solid of the same size, and saves with
# the file kept in the package as it was.
"$tool" values "$work/wood.3mf" | grep -q "^length of wood = 100 mm" || fail "wood.3mf does not open as the body"
"$tool" save "$work/wood.3mf" -o "$work/wood.dimensional" || fail "save of wood.3mf failed"
cmp -s "$work/wood.3mf" "$work/wood.dimensional/Imports/wood.3mf" || fail "wood.3mf is not kept byte for byte"
grep -q '^wood = importMesh("Imports/wood.3mf")$' "$work/wood.dimensional/model.cadmium" || fail "wood.dimensional does not import it"
# A drawing as DXF: the sheet at 1:1, a layer for each kind of line, the
# words as TEXT; one sheet, so a document of several says which.
"$tool" export-dxf "$doc" --drawing Base -o "$work/base.dxf" || fail "export-dxf failed"
for word in AC1009 VISIBLE HIDDEN CENTER DIMENSIONS BORDER TITLEBLOCK TEXT EOF; do
    grep -qx "$word" "$work/base.dxf" || fail "base.dxf has no $word"
done
"$tool" export-dxf "$doc" -o "$work/all.dxf" 2> /dev/null && fail "export-dxf of one of several drawings, none named, exited 0"
xattr -p com.twarge.dimensional.export "$work/The Widget Exports/The Widget.step" > /dev/null 2>&1 \
    || fail "The Widget.step does not say what it was made from"

# --into places them as if the document were elsewhere; --all takes everything.
mkdir "$work/ci"
rm "$doc/exports.cadmium"
"$tool" export "$doc" --into "$work/ci" --all > /dev/null || fail "export --all --into failed"
[ -s "$work/ci/The Widget Exports/The Widget.FCStd" ] || fail "--into did not place the files there"

# A bill of materials: written by export as CSV, and printed by `bom`.
# Said in a file of the document's that is neither of the two it is kept
# in by default: any file of Cadmium in the package is read.
mkdir -p "$doc/purchasing"
cat > "$doc/purchasing/parts.cadmium" <<'BOM'
Parts = bom(build = 3)
item(Widget Assembly.Turned Base, cost = 2.5)
export(Parts)
BOM
"$tool" export "$doc" > /dev/null || fail "a bill of materials export failed"
head -1 "$work/The Widget.csv" | grep -q "^Item,Name," || fail "The Widget.csv is not a bill of materials"
"$tool" bom "$doc" --bom Parts | grep -q "^Total," || fail "bom printed no total"
"$tool" bom "$doc" --bom Nothing > /dev/null 2>&1 && fail "bom of a list that is not there exited 0"
rm -r "$doc/purchasing"

# A sketch's picture, as `render --sketch` writes it with no window: of the
# size asked for, another for another sketch, and one that is not there
# refused, naming those that are; as is what only the model's picture takes.
cat > "$work/Sketched.cadmium" <<'SKETCHED'
Plate = body() {
  Outline = sketch(on = XY) {
    rect = rectangle(center = [0, 0], width = 40, height = 20)
    coincident([rect_center, ORIGIN])
    distance(rect_side0, 40)
  }
  Slab = extrude(Outline, length = 4)
  Holes = sketch(on = Slab.end) {
    bore = circle(center = [var 5, var 2], radius = var 3)
  }
}
SKETCHED
"$tool" render "$work/Sketched.cadmium" --sketch Plate.Outline --size 320x240 -o "$work/outline.png" || fail "render --sketch failed"
"$tool" render "$work/Sketched.cadmium" --sketch Plate.Holes --size 320x240 --dark --model -o "$work/holes.png" \
    || fail "render --sketch --dark --model failed"
[ "$(sips -g pixelWidth -g pixelHeight "$work/outline.png" 2>/dev/null | awk '/pixel/ { printf "%s ", $2 }')" = "320 240 " ] \
    || fail "a sketch asked for at 320x240 was not drawn that size"
[ -s "$work/holes.png" ] && ! cmp -s "$work/outline.png" "$work/holes.png" || fail "two sketches made the same picture"
"$tool" render "$work/Sketched.cadmium" --sketch Plate.Missing -o "$work/missing.png" 2> "$work/said.txt" \
    && fail "a sketch that is not there exited 0"
grep -q "Plate.Outline, Plate.Holes" "$work/said.txt" || fail "a sketch that is not there was refused without those that are"
[ -e "$work/missing.png" ] && fail "a sketch that is not there was drawn"
"$tool" render "$work/Sketched.cadmium" --sketch Plate.Outline --view top -o "$work/top.png" 2>/dev/null \
    && fail "a sketch seen from a view was not refused"
"$tool" render "$work/Sketched.cadmium" --model -o "$work/model.png" 2>/dev/null && fail "--model with no sketch was not refused"

# A word that is no command is refused, where the application would open
# and wait: given 20 seconds, so that this fails if it does.
perl -e 'alarm 20; exec @ARGV' "$tool" inspectt "$doc" > /dev/null 2> "$work/said.txt"
[ $? -eq 2 ] || fail "a command there is not did not exit 2"
grep -q "no command 'inspectt'" "$work/said.txt" || fail "a command there is not was not said to be none"

# A feature that does not build fails the export.
sed -i '' 's/radius = 2, faces/radius = 200, faces/' "$doc/Parts/Widget Assembly.cadmium"
grep -q "radius = 200, faces" "$doc/Parts/Widget Assembly.cadmium" || fail "the example has no fillet to spoil"
echo 'export(step)' > "$doc/exports.cadmium"
"$tool" export "$doc" > /dev/null 2>&1 && fail "a document that does not build exited 0"

if [ "$failures" -eq 0 ]; then
    echo "export-check: ok"
else
    exit 1
fi
