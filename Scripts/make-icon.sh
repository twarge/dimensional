#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The application's icon, drawn again from its solid.
#
# Examples/Icon.dimensional is the solid. Dimensional itself renders it,
# shaded, from the dimetric view, once on the light canvas and once on the
# dark; the dark one says where the solid is and the light one gives its
# light and shade, and that cut-out is the upper layer of
# Resources/AppIcon.icon, the Icon Composer file the system draws the icon
# from. In the dark appearance the layer is another picture of the same
# solid: its light and shade colored from green to yellow and its edges
# drawn over them, pale and heavy. The lower layer is the floor it stands
# on, a grid and a shadow drawn through the same camera, fainter in the dark;
# the tiles are the gradients in icon.json, which this leaves alone. The flat
# pictures, which are of the light appearance, in the asset
# catalog, which the build passes over while AppIcon.icon is there, and the
# badge on a document's icon are Icon Composer's own drawing of that file.
#
#   make icon          or          APP=path/to/Dimensional Scripts/make-icon.sh
set -eu
cd "$(dirname "$0")/.."

APP=${APP:-build/DerivedData/Build/Products/Debug/Dimensional.app/Contents/MacOS/Dimensional}
ICTOOL=${ICTOOL:-$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool}
VIEW=dimetric
AZIMUTH=0.361367
ELEVATION=0.339836
DOCUMENT=Examples/Icon.dimensional
BOUNDS=-50,-50,-50,50,50,50
# The solid's colors in the dark appearance: where it is in shade, where it
# is lit, and its edges. Then the floor's lines, in both.
SHADE=${SHADE:-#1e8a3c}
LIGHT=${LIGHT:-#f6e84a}
LINE=${LINE:-#fbf7c4}
GRID=${GRID:-#ffffff}
ICON=Resources/AppIcon.icon
ASSETS=Resources/Assets.xcassets
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

[ -x "$APP" ] || { echo "No Dimensional at $APP: make app, or set APP." >&2; exit 1; }
[ -x "$ICTOOL" ] || { echo "No ictool at $ICTOOL: it comes with Xcode's Icon Composer." >&2; exit 1; }

"$APP" render "$DOCUMENT" -o "$WORK/light.png" --size 4096x4096 --style shaded --view "$VIEW" --lines none
"$APP" render "$DOCUMENT" -o "$WORK/dark.png" --size 4096x4096 --style shaded --view "$VIEW" --lines none --dark
swiftc -O -o "$WORK/picture" Scripts/icon-picture.swift
# The visible edges alone, for drawing heavily: a debug build's snapshot,
# which stands a quarter nearer than a render unless told to zoom.
DIMENSIONAL_SNAPSHOT="$WORK/wire.png" DIMENSIONAL_SNAPSHOT_VIEW="$VIEW" DIMENSIONAL_SNAPSHOT_STYLE=wireframe \
    DIMENSIONAL_SNAPSHOT_LINES=edges DIMENSIONAL_SNAPSHOT_ZOOM=1.25 DIMENSIONAL_SNAPSHOT_APPEARANCE=dark \
    "$APP" "$DOCUMENT" > /dev/null
# By day the solid as the canvas shades it; by night colored and drawn.
BOX=$("$WORK/picture" cutout "$WORK/light.png" "$WORK/dark.png" "$ICON/Assets/Solid.png" 1024 680)
"$WORK/picture" cutout "$WORK/light.png" "$WORK/dark.png" "$ICON/Assets/Solid-Dark.png" 1024 680 \
    "$WORK/wire.png" "$SHADE" "$LIGHT" "$LINE" > /dev/null
# The floor under it, through the same camera: the view's two angles are
# ViewPreset's, and the bounds are the cube's in Examples/Icon.dimensional.
"$WORK/picture" floor "$ICON/Assets/Floor.png" 1024 680 4096 "$BOX" "$AZIMUTH" "$ELEVATION" "$BOUNDS" "$GRID" 0.8
"$WORK/picture" floor "$ICON/Assets/Floor-Dark.png" 1024 680 4096 "$BOX" "$AZIMUTH" "$ELEVATION" "$BOUNDS" "$GRID" 0.5

# The whole icon as the system would draw it, then with the margin a flat
# macOS icon keeps round its tile.
"$ICTOOL" "$ICON" --export-image --output-file "$WORK/flat.png" --platform macOS --rendition Default \
    --width 1024 --height 1024 --scale 1 > /dev/null
"$WORK/picture" fit "$WORK/flat.png" "$ASSETS/AppIcon.appiconset/icon_1024.png" 1024 824
for size in 512 256 128 64; do
    "$WORK/picture" fit "$WORK/flat.png" "$ASSETS/AppIcon.appiconset/icon_$size.png" "$size" "$((size * 824 / 1024))"
done
# At 32 and 16 pixels a grid is noise: those are of the solid and its shadow.
cp -R "$ICON" "$WORK/Small.icon"
"$WORK/picture" floor "$WORK/Small.icon/Assets/Floor.png" 1024 680 4096 "$BOX" "$AZIMUTH" "$ELEVATION" "$BOUNDS" "$GRID" 0 bare
"$ICTOOL" "$WORK/Small.icon" --export-image --output-file "$WORK/small.png" --platform macOS --rendition Default \
    --width 1024 --height 1024 --scale 1 > /dev/null
for size in 32 16; do
    "$WORK/picture" fit "$WORK/small.png" "$ASSETS/AppIcon.appiconset/icon_$size.png" "$size" "$((size * 824 / 1024))"
done
"$WORK/picture" fit "$WORK/flat.png" "$ASSETS/DocumentBadge.imageset/badge@2x.png" 256 200
"$WORK/picture" fit "$WORK/flat.png" "$ASSETS/DocumentBadge.imageset/badge.png" 128 100
echo "Icon drawn from $DOCUMENT ($VIEW)."
