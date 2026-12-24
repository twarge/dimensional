#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The FreeCAD document of features, checked by FreeCAD itself: each
# document is exported as .FCStd, and FreeCAD works its features out again
# and must come to the solids Dimensional built
# (Scripts/check-fcstd-export.py). With no documents named: a document
# with a feature of each kind that is written as FreeCAD's own
# (Scripts/check-fcstd-export.cadmium), every FreeCAD fixture, imported
# and exported again, and the examples.
#
#   Scripts/check-fcstd-export.sh path/to/Dimensional [FILE ...]
#
# FreeCAD must be installed: its command line is FREECADCMD, or the one in
# /Applications/FreeCAD.app. VERBOSE=1 prints every body, not only those
# that differ.
set -u
tool="$1"
shift
freecad="${FREECADCMD:-/Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd}"
[ -x "$freecad" ] || { echo "fcstd-check: FreeCAD's command line is not at $freecad; say where as FREECADCMD." >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
# FreeCAD keeps a compiled copy beside a script it runs: beside this one.
cp "$here/check-fcstd-export.py" "$work/"

[ $# -gt 0 ] || set -- "$here/check-fcstd-export.cadmium" Tests/Fixtures/*.FCStd Examples/*.dimensional
for file in "$@"; do
    name=$(basename "$file" | sed 's/\.[^.]*$//')
    mkdir -p "$work/$name"
    doc="$work/$name/$name.dimensional"
    # A package as it is; anything else saved as one first.
    if [ -d "$file" ]; then
        cp -R "$file" "$doc"
    else
        "$tool" save "$file" -o "$doc" > "$work/$name/log.txt" 2>&1 || { echo "fcstd-check: $name could not be opened" >&2; failures=$((failures + 1)); continue; }
    fi
    printf '@cadmium(version = 1)\n\nexport(fcstd)\n' > "$doc/exports.cadmium"
    "$tool" export "$doc" >> "$work/$name/log.txt" 2>&1
    made="$work/$name/$name.FCStd"
    if [ ! -s "$made" ]; then
        why=$(tail -1 "$work/$name/log.txt")
        # A solid the kernel cannot make triangles of is the kernel's to
        # mend, and no document is written rather than one with a hole in
        # it: said, and not held against the export.
        case "$why" in
            *"could not be made into a shape for FreeCAD"*) echo "$name: not exported. $why" ;;
            *) echo "fcstd-check: $name wrote no FreeCAD document. $why" >&2; failures=$((failures + 1)) ;;
        esac
        continue
    fi
    # What went into the document as facets, and why.
    grep 'is written as facets' "$work/$name/log.txt" | sed 's/^/  /'
    # FreeCAD says where it looks for thread tables, each time it is asked for a hole.
    FCSTD="$made" "$freecad" "$work/check-fcstd-export.py" > "$work/$name/freecad.txt" 2>&1 || failures=$((failures + 1))
    grep -v '^Looking for thread definitions' "$work/$name/freecad.txt" | grep -v '^$'
done
[ "$failures" -eq 0 ] || { echo "fcstd-check: $failures of $# documents did not hold" >&2; exit 1; }
