# Working on Dimensional

How Dimensional is laid out, built, tested and released. How each part of it works, and why, is in
the [design pages](README.md#how-it-works); the notation is in [Cadmium](Cadmium.md).

Dimensional is a native macOS app in SwiftUI, on the
[springrep](https://github.com/springcraft-ai/springrep) geometry kernel, drawn with RealityKit.
The iPad and iPhone app builds and runs but is not finished ([Not yet](#not-yet)).

## Layout

| | |
|---|---|
| `Kernel/` | a Rust crate: springrep behind a small C interface, the study and optics solvers, and the constraint solver gcs (`Kernel/vendor/gcs`) |
| `Sources/Core/` | Swift with no interface: the feature model, the evaluator, Cadmium's reader and writer (`Script/`), drawings (`Drawing/`), FreeCAD files (`FCStd/`) |
| `Sources/App/` | the app: windows, canvas, tools, Inspectors, the command line and the agents' server |
| `Sources/Probe/` | `dimensional-probe`, which builds files as the app would and reports every feature |
| `Sources/QuickLook/` | the Quick Look extension |
| `Tests/` | the Swift tests, and the documents they read (`Fixtures/`, each with its source and license) |
| `Web/` | the engine as WebAssembly, and the live documentation ([Web/README.md](../Web/README.md)) |
| `Scripts/` | the checks, pictures and builds the Makefile runs |
| `Examples/` | the documents the app and the documentation show |

The kernel is linked into the app and called directly. An operation goes to it as a small piece of
JSON with the solids it works on, which stay on its side; a mesh comes back as buffers of numbers.

## Building

You need Xcode 27 and a Rust toolchain. Open `Dimensional.xcodeproj` and run the Dimensional
scheme, or use the Makefile. The first build compiles springrep and takes a few minutes.

- A new source file has to be added to the project, in Xcode or by hand in `project.xcproj`.
- `cargo` is found where rustup or Homebrew put it, since Xcode opened from the Dock has none of
  the shell's `PATH`.

| Command | Does |
|---|---|
| `make app`, `make run` | build the app; build and open it |
| `make release`, `make sandboxed` | an optimized build; the same in the App Sandbox |
| `make ipad` | the app for an iPad or an iPhone in the simulator |
| `make probe FILES="a.FCStd b.step"` | what files come to when built, feature by feature |
| `make mcp` | the server agents are pointed at ([Agents](design/agents.md)) |
| `make web`, `make web-guide` | the WebAssembly engine; the live documentation |
| `make icon`, `make symbols` | the icon, from `Examples/Icon.dimensional`; the app's own symbols |
| `make notices` | the acknowledgments in the About window, from `Kernel/Cargo.lock` |
| `make app DEFINE=NAME` | a build with a Swift compilation condition set, to try something once |

The Makefile's working builds are signed ad hoc and entitled to nothing. They need no certificate,
the command line and the snapshots can write where they are told, and they have no iCloud. Xcode's
own builds are signed for the team, sandboxed and with iCloud.

The executable is also a [command line](cadmium/working.md#the-command-line), which opens no
window: `Dimensional help` lists what it does.

## Testing

| Command | Checks | In `make test` |
|---|---|---|
| `make kernel` | the Rust tests | no: run both |
| `make test` | the Swift tests, then the checks marked here | |
| `make spin`, `make drag`, `make drawing-spin` | that a window stays smooth while the view turns, a solid is dragged, and a big drawing is made | yes |
| `make export-check` | the command line's exports | yes |
| `make mcp-check` | the agents' server, spoken to as a client does | yes |
| `make docs-check` | every example, link and figure in the documentation | yes, with `FIGURES=no` |
| `make fcstd-check` | that FreeCAD opens and rebuilds what is exported for it | no: FreeCAD must be installed |

CI runs `make kernel`, `make test` and a release build on each push to `main` and each pull request
(`.github/workflows/ci.yml`). Its runners draw on a virtual GPU, so the smoothness checks allow
100 ms there against 25 ms on a Mac.

### Scenarios

A scenario drives the app through a piece of work with the calls a window makes, checks what
happened, and writes pictures of it. They are in debug builds only, and no other check runs them.

```sh
D=build/DerivedData/Build/Products/Debug/Dimensional.app/Contents/MacOS/Dimensional
DIMENSIONAL_SCENARIO=thermal DIMENSIONAL_SNAPSHOT=out $D [document]
```

`DIMENSIONAL_SNAPSHOT` is where the pictures go. `DIMENSIONAL_SNAPSHOT_APPEARANCE` is `light`,
`dark` or both.

| About | Scenarios |
|---|---|
| sketching | `sketch`, `sketchtools`, `sketchconnect`, `sketchpatterns`, `sketchsection`, `smartdimension`, `regions` |
| features | `featuretools`, `handles`, `direct`, `datums`, `decal`, `references`, `rebuild`, `values`, `calciumpanel` |
| assemblies | `assembly`, `assemble`, `crumb`, `isolation` |
| drawings | `drawing`, `drawinglayout`, `drawingdriving`, `intentdimensions`, `sectionline`, `breaks`, `bom` |
| studies | `structural`, `mechanical`, `thermal`, `optics`, `studyparts`, `studypictures` |
| the window | `sidebar`, `materials`, `measure`, `glide`, `renders`, `cube`, `demo` |

### Probes

A probe times or records a real window. What each switch does is in
[The window](design/window.md#how-it-is-checked) and [The canvas](design/canvas.md#how-it-is-checked).

## Moving the springrep pin

`Kernel/Cargo.toml` pins springrep to one git revision, because a new kernel can rebuild a
document to different geometry. The tests hold volumes and extents to 1e-3, which would
not catch a smaller change, so a move is checked with the probe's `--precise` output (to
1e-6) before and after:

```sh
make app
P=build/DerivedData/Build/Products/Debug/dimensional-probe
cp $P build/probe-before
for f in Tests/Fixtures/*.FCStd Tests/Fixtures/*.step Examples/*.dimensional; do $P --precise "$f"; done > build/before.txt
```

Then set the new `rev` and move the lock to it alone, so nothing else in it changes:

```sh
cargo update --manifest-path Kernel/Cargo.toml -p springrep --precise <rev>
make notices
make kernel && make test && make ipad
for f in Tests/Fixtures/*.FCStd Tests/Fixtures/*.step Examples/*.dimensional; do $P --precise "$f"; done > build/after.txt
diff <(grep -v -e '^springrep' -e 'built in' build/before.txt) <(grep -v -e '^springrep' -e 'built in' build/after.txt)
```

`make notices` writes the About window's acknowledgments (`Resources/Acknowledgments.txt`)
again from the new lock: the license and copyright of every crate linked into the app, which
a new springrep can change by what it brings in. Commit it with the lock; `make test` fails
while the two disagree (`AcknowledgmentsTests`), and so does any other change to
`Kernel/Cargo.lock`. Read what changed in it: a crate with a license that is not MIT,
Apache-2.0 or the like is a question to settle before the move goes in, and one that ships no
license file stops the script until its repository's is added to `Scripts/notices/`.

Explain each line that differs as a fix, a regression or a tolerance difference before the
move is committed. To compare speed, run `build/probe-before` and the new probe in turn on
`Tests/Fixtures/PartDesign3.FCStd`, the slowest fixture, under `/usr/bin/time -p`. Compare
user time: wall time moves with whatever else the machine is doing.

Two kernel tests record where springrep stood at the last move.
`the_binormal_pipe_freecad_stored_reads_but_does_not_draw` holds that springrep cannot yet
draw the Binormal pipe FreeCAD stored in `PartDesign3.FCStd`. It fails on the day springrep
can, and should then hold that it draws. `a_corner_round_runs_on_between_the_rounds_of_the_rim`
holds a corner round that springrep first made in 2.2.1.

## The demo document

The Widget is the example the app comes with. File ▸ Open The Widget Demo copies it out of the app
into a temporary folder and opens the copy as an untitled document, which is saved nowhere until it
is saved; the one in the app is never written to. On iPad and iPhone it is **Open Demo Document** on
the first screen, which makes a new document with The Widget in it; the system names it. The `demo`
scenario checks all of that, and that every drawing and study of it is there and nothing in it
fails.

## Screenshots

`make screenshots` builds the app, opens The Widget in each state, and takes its window, light and
dark, into `build/screenshots/web/`. `ARGS=--install` puts the pictures in `docs/screenshots/`,
which the README and these pages show. It takes ten minutes or so. `ARGS="--install ipad iphone"`
takes only those of the iPad and the iPhone.

- It needs Screen Recording permission for the terminal.
- It works with the Mac locked, as long as the display is awake, which the script sees to. The app
  then draws its window as the one in front, and holds it clear until there is nothing more to draw.
- The window is taken from the screen, because a window's own picture of itself has no canvas, no
  glass and an empty sidebar.
- The iPad and the iPhone are simulators of the script's own, made the first time. The app opens The
  Widget there itself, and leaves a file in its `tmp/` when the picture can be taken. The simulator
  cannot run the canvas's own shaders, so the model is shown shaded, with nothing picked.
- One picture is of FreeCAD's PartDesign example, imported. Without FreeCAD installed it is left as
  it was.

`Scripts/screenshots/kit.sh` is shared with the other Twarge apps. The App Store's pictures are made
from these in the website's repository.

## Releasing

**To the App Store.** Push a tag such as `v0.2`, or run Actions ▸ App Store and type a version.
`.github/workflows/appstore.yml` runs CI, then `make archive` and `make upload`, and the build
appears in TestFlight. Both can be run by hand.

- The version is the tag without its `v`, or the one typed, or `MARKETING_VERSION` in the project.
  The build number is 100 more than the run, and its attempt (`141.1`), so nothing in the
  repository is bumped.
- Xcode makes the distribution certificate and profile at export, with the App Store Connect key.
- The upload is for the Mac only. The workflow's header says what an iPad or an iPhone needs.

The workflow needs these secrets, under Settings ▸ Secrets and variables ▸ Actions:

| Secret | What |
|---|---|
| `ASC_KEY_ID` | the App Store Connect API key's ID. The key needs the Admin role, for cloud signing |
| `ASC_ISSUER_ID` | the issuer's ID |
| `ASC_KEY_P8` | the contents of `AuthKey_<KEYID>.p8`, as they are |
| `BUILD_CERTIFICATE_BASE64` | an Apple Development `.p12` of the team, in base64 |
| `P12_PASSWORD` | the password it was exported with |

**Outside the store.** `make notarize DEVELOPER_ID="Developer ID Application: …" NOTARY_PROFILE=name`
signs the release, has Apple notarize it, and staples the ticket. This build has no iCloud.

### Set up once

These cannot be changed once a build is in anyone's hands: the bundle identifier
`com.twarge.app.dimensional`, the document types under it, the iCloud container
`iCloud.com.twarge.app.dimensional` and the settings store.

1. Register the identifier, and make the app's record in App Store Connect. The workflow's first
   check fails, saying so, where there is none.
2. Make the iCloud container and give it to the App ID, with iCloud Documents and key-value storage.
   Adding iCloud under Signing & Capabilities in Xcode does all of it.

Until the second is done, a build from Xcode or `make archive` stops for want of a profile.

## Not yet

- **iPad.** An Apple Pencil's double tap and squeeze, and a trackpad's gestures, are written and not
  tried on a device. The decal picker and saving a render to a file are missing.
- **iPhone.** It has what the iPad has, laid out for one column
  ([The window](design/window.md#layout)), and has been tried in the simulator only.
- What each part of the app does not do is under Limits on its [design page](README.md#how-it-works).
