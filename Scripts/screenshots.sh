#!/bin/zsh
# Regenerates Dimensional's screenshots, light and dark, on the Mac, the iPad
# and the iPhone.
#
#   Scripts/screenshots.sh [-o <folder>] [--no-build] [--install] [macos] [ipad] [iphone]
#   make screenshots [ARGS=--install]
#   make screenshots ARGS="--install ipad iphone"  those two's alone
#   SHOTS="Model Stress" Scripts/screenshots.sh    only those shots
#
# On the Mac, a run builds the app (make app), and for every shot below opens
# a fresh copy of a document in a copy of the app with its screenshot mode on
# (Sources/App/ScreenshotMode.swift), which puts the window in the shot's
# state, and captures the window in both appearances. All but one are of The
# Widget, the demo document the app comes with (Examples/The
# Widget.dimensional): its model shaded and visualized, cut open, a drawing's
# sheet and two studies' results, with the drawings' small pictures in the
# sidebar. The other, FreeCAD, is of FreeCAD's own PartDesignExample, from
# FreeCAD's examples where FreeCAD is installed (the shot is skipped,
# with a warning, where it is not; 26.3's is a screwdriver bit, and another
# version's may be another part). It is read from there, not kept here, and
# imported by the app's command line (`Dimensional save`) before it is
# opened: opened in a window, the import runs out of stack on the thread
# documents are read on, and the app quits. With --install the images go into
# docs/screenshots/ as AVIF, where README.md (Dimensional's web page) shows
# them. The App Store's are made from those by the website's own script
# (twargeweb, scripts/prepare-app-store-screenshots.py).
#
# The window is taken from the screen by itself (`screencapture -l`), as the
# other apps' shots are: a window's own picture of itself (`cacheDisplay`)
# leaves out its canvas and its glass, and draws the sidebar empty. It can be
# taken while the Mac is locked, as long as its display is awake: the
# application cannot come to the front then, so in screenshot mode it draws
# its window as the one in front whether it is or not, and the window is
# taken wherever it is. With the display asleep nothing is drawn, so the
# script wakes it (`caffeinate -u`; a locked Mac stays locked) and keeps it
# awake until it is done. Scripts/screenshots/kit.sh has the rest: the options, where files go,
# and what the Mac shots need (Screen Recording permission, and the Mac to
# themselves for a minute, unlocked).
#
# The iPad and the iPhone are simulators of this script's own, made the first
# time ("Dimensional Screenshots (…)") and shut down after, so that nothing
# done in another simulator shows; they need no permission and leave the Mac
# free. The app is built for both by `make ipad` and opens a copy of The
# Widget itself. Each is taken upright and put in its bezel, as the other
# apps' are.
# The simulator cannot run the canvas's own shaders
# (Sources/App/CanvasMaterials.swift), so nothing that is lit, dashed or
# visualized is shown on them: the model is shaded, with nothing picked.
set -euo pipefail
cd "${0:A:h}/.."

APP=Dimensional
PLATFORMS=(macos ipad iphone)
source Scripts/screenshots/kit.sh
kit_start "$@"

APPEARANCES=(light dark)
BUNDLE_ID=com.twarge.app.dimensional
BUILT=build/DerivedData/Build/Products/Debug/Dimensional.app   # where `make app` puts it
BUILT_IOS=build/iPad/Debug-iphonesimulator/Dimensional.app      # where `make ipad` puts it
IPAD="iPad Pro 13-inch (M5)"                                     # 2064x2752 upright, the App Store's 13-inch size
IPHONE="iPhone 17 Pro"                                           # 1206x2622 upright, its 6.3-inch size
WINDOW=1440x900                                                  # points: 2880x1800 pixels
WIDGET="Examples/The Widget.dimensional"
FREECAD=/Applications/FreeCAD.app/Contents/Resources/share/examples/PartDesignExample.FCStd

# The kit takes a window only while its application is in front, which it
# cannot be while the Mac is locked. In screenshot mode Dimensional draws its
# window as the one in front wherever it is (ScreenshotMode.drawAsActive), so
# here it is taken as it is: the window alone, without its shadow.
_kit_mac_capture() {
    local window=$("$KIT_WORK/bin/window-id" $KIT_PID | cut -d' ' -f1)
    [[ -n $window ]] || return 1
    screencapture -x -o -l $window "$1"
}

if (( KIT_BUILD )) && kit_wants macos; then
    kit_step "Building for macOS"
    make app
fi
if (( KIT_BUILD )) && { kit_wants ipad || kit_wants iphone; }; then
    kit_step "Building for the iOS Simulator"
    make ipad
fi
kit_wants macos && app=$(kit_mac_copy $BUILT $BUNDLE_ID.screenshots)

# shot <name> <document> <launch arguments…>: the shot in each appearance,
# after SETTLE seconds (6 unless set) for the window to build and draw what
# it shows before the captures begin to be compared,
# named as README.md shows it: Dimensional-<name>[-dark].png, with no
# platform in the name, since there is only the one. A fresh copy of the
# document each time, since the app may save it, with its extension hidden so
# that the window is titled without it.
shot() {
    local name=$1 document=$2; shift 2
    [[ -z ${SHOTS:-} || " $SHOTS " == *" $name "* ]] || return 0
    local look title=${document:t:r}
    local copy=$KIT_WORK/demo/${(U)title[1]}${title[2,-1]}.${document:e}
    for look in $APPEARANCES; do
        kit_step "macOS $look $name"
        rm -rf "$KIT_WORK/demo"
        mkdir -p "$KIT_WORK/demo"
        cp -R "$document" "$copy"
        SetFile -a E "$copy"
        # The kit's `pgrep | head` fails under pipefail once the app has
        # quit; the window is set up a few seconds after it opens.
        setopt local_options no_pipefail
        KIT_SETTLE_DELAY=${SETTLE:-6} kit_mac_shot "$app" "$(kit_name "$name" "" $look)" --open "$copy" -- \
            -ScreenshotMode YES -ScreenshotWindow $WINDOW -ScreenshotAppearance $look "$@" \
            -hidesRailNames NO \
            -NSTextInsertionPointBlinkPeriodOn 100000000 -NSTextInsertionPointBlinkPeriodOff 1
    done
}

if kit_wants macos; then
    # Not a display asleep: the window is not drawn then, so it is woken,
    # which a locked Mac stays, and kept awake until the script is done. A
    # locked Mac is fine (see above).
    caffeinate -u -t 2
    caffeinate -d -w $$ &
    sleep 1
    print 'import CoreGraphics; exit(CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? 1 : 0)' > "$KIT_WORK/awake.swift"
    [[ -x $KIT_WORK/bin/awake ]] || swiftc -o "$KIT_WORK/bin/awake" "$KIT_WORK/awake.swift" 2>/dev/null \
        || kit_fail "could not compile the display check"
    "$KIT_WORK/bin/awake" || kit_fail "the display is asleep and could not be woken: wake it (the Mac may stay locked) and run this again"
    # The Mac, held until this script exits: kit_mac_lock's own trap is set
    # inside a function, where zsh lets the lock go as soon as it returns.
    until mkdir "$KIT_LOCK" 2>/dev/null; do
        holder=$(cat "$KIT_LOCK/pid" 2>/dev/null || true)
        if [[ -n $holder ]] && ! kill -0 $holder 2>/dev/null; then
            rm -rf "$KIT_LOCK"
            continue
        fi
        (( ${waited:-0} )) || kit_step "Waiting for another app's screenshots to finish with the Mac"
        waited=1
        sleep 2
    done
    print $$ > "$KIT_LOCK/pid"
    KIT_HAS_LOCK=1
    trap 'rm -rf "$KIT_LOCK"' EXIT INT TERM

    # The Widget, built: shaded, and visualized, with the drawings' small
    # pictures under the model in the sidebar. A build and a study's solve
    # are long enough for the progress shown to stand still between captures,
    # so each waits before the comparing starts.
    SETTLE=25 shot Model $WIDGET -ScreenshotView model -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.95
    SETTLE=35 shot Visualized $WIDGET -ScreenshotView model -ScreenshotStyle visualized \
        -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.95
    # Cut open through the middle of the shaft, the near half taken away so
    # that the cut faces the view: the bases, the threads and the bore of the
    # shaft in section.
    SETTLE=40 shot Cutaway $WIDGET -ScreenshotView section -ScreenshotSection y:1:flip \
        -ScreenshotLook 0.45,0.3 -ScreenshotZoom 0.95
    # The turned base's drawing, dimensioned by ordinates, at 2:1.
    SETTLE=30 shot Drawing $WIDGET -ScreenshotView drawing -ScreenshotDrawing 'Turned Base'
    # A study open with its results on the parts: stress under the load on
    # the shaft's bore, and heat from the screw's cap.
    # From the model's own angle, a little further off than the model shot,
    # to leave the scale's room under it.
    SETTLE=70 shot Stress $WIDGET -ScreenshotView study -ScreenshotStudy Stress \
        -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.85
    SETTLE=70 shot Thermal $WIDGET -ScreenshotView study -ScreenshotStudy Thermal \
        -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.85

    # FreeCAD's PartDesign example imported: its features translated into the
    # history and built again by springrep.
    if [[ ! -f $FREECAD ]]; then
        kit_warn "no FreeCAD at ${FREECAD%%/Contents/*}: the FreeCAD shot is left as it was"
    elif [[ -z ${SHOTS:-} || " $SHOTS " == *" FreeCAD "* ]]; then
        kit_step "Importing FreeCAD's PartDesignExample"
        imported=$KIT_WORK/PartDesignExample.dimensional
        rm -rf "$imported"
        "$BUILT/Contents/MacOS/Dimensional" save "$FREECAD" -o "$imported"
        shot FreeCAD "$imported" -ScreenshotView model -ScreenshotLook isometric -ScreenshotZoom 0.75
    fi
fi

# device_shot <page name> <device type> <launch arguments…>: The Widget on that
# simulator, in each appearance, as Dimensional-<page name>[-dark].png. The app
# is launched as if for the first time, or iOS would open the last document
# again itself, and says by a file in its tmp/ when the shot is ready: the
# browser and a long build both stand still long enough to be taken for it.
device_shot() {
    local page=$1 type=$2 udid data look out waited; shift 2
    [[ -z ${SHOTS:-} || " $SHOTS " == *" $page "* ]] || return 0
    kit_step "Preparing $APP Screenshots ($type)"
    udid=$(kit_sim "$type")
    kit_sim_install $udid $BUILT_IOS
    data=$(kit_sim_data $udid $BUNDLE_ID)
    for look in $APPEARANCES; do
        # Switched with the app closed, and given time to finish redrawing:
        # an app launched straight after the switch can stay black.
        xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
        kit_sim_appearance $udid $look
        sleep 5
        kit_step "$page $look"
        out=$(kit_name $page "" $look)
        rm -rf "$data/Library/Saved Application State" "$data/tmp/ScreenshotReady"
        xcrun simctl launch $udid $BUNDLE_ID -ScreenshotMode YES -ScreenshotDemo YES \
            -ScreenshotAppearance $look -ScreenshotView model "$@" >/dev/null || kit_fail "could not launch $APP"
        for waited in {1..300}; do
            [[ -f $data/tmp/ScreenshotReady ]] && break
            sleep 1
        done
        [[ -f $data/tmp/ScreenshotReady ]] || kit_fail "The Widget was never ready on the $page"
        KIT_UDID=$udid
        kit_settle "$KIT_OUT/capture/$out" _kit_sim_capture
        kit_frame "$KIT_OUT/capture/$out" "$type" "$KIT_OUT/web/$out"
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    kit_sim_appearance $udid light
    xcrun simctl shutdown $udid 2>/dev/null || true
}

if kit_wants ipad; then
    # The history beside the model, and not the inspector: upright, there
    # is not room for both.
    device_shot iPad "$IPAD" -ScreenshotPanel sidebar -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.95
fi
if kit_wants iphone; then
    # The model, which an iPhone opens on: the history is a page of its own.
    device_shot iPhone "$IPHONE" -ScreenshotLook 0.62,0.42 -ScreenshotZoom 0.95
fi

kit_finish
