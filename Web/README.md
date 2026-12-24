# Dimensional in a web page

This folder makes the live examples on the web: [the documentation of Cadmium](https://twarge.com/dimensional/cadmium/), where every example can be changed and seen to change, and the models on [Dimensional's own page](https://twarge.com/dimensional/).

The engine is the app's own. `Sources/Core`, the Swift that reads Cadmium, solves its sketches and mates and evaluates its history, and the Rust kernel under it are compiled from the same files as the app into one WebAssembly module, `dimensional.wasm`, which runs in a worker of the visitor's browser. Nothing is sent to a server.

```sh
make web         # the engine, Web/dist/dimensional.wasm (build.sh); three minutes or so
make web-guide   # that, then every page, into Web/dist/site and Web/dist/preview (make-guide.py)
python3 -m http.server -d Web/dist/preview   # then http://localhost:8000/dimensional/
```

`make web-guide` builds every example of `docs/Cadmium.md` and `docs/cadmium/`, and the three models, with the module it is about to publish, and fails naming the page and line of any that does not build.

## What it needs

Xcode's Swift has no WebAssembly target, so the engine is built with swift.org's. This fetches it, with the rest:

```sh
Web/tools.sh   # downloads 1.7 GB; 5 GB in ~/Library/Developer/dimensional-web, a folder to delete to be rid of it
```

`versions.sh` names what it fetches and the SHA-256 of each: Swift's toolchain for macOS, its SDK for WebAssembly, which must be of the same version, and `wasm-opt` from [Binaryen](https://github.com/WebAssembly/binaryen/releases). It adds Rust's `wasm32-unknown-unknown` target too. A toolchain in `~/Library/Developer/Toolchains`, an SDK put in place by its `swift sdk install` and a `wasm-opt` on the `PATH` will do as well, and `SWIFT_WEB`, `SWIFT_WEB_SDKS` and `WASM_OPT` name others.

## What is in it

| | |
| --- | --- |
| `Package.swift` | the engine as a Swift package. `Sources/DimensionalCore/Core` is a link to the app's `Sources/Core`; `FCStd` is left out, and FreeCAD files with it |
| `Sources/Foundation`, `simd`, `CoreGraphics`, … | stand-ins with the names of Apple's modules, with as much of each as the core uses. Foundation's is over FoundationEssentials, without the language tables that would double the download |
| `Sources/Engine` | what the page calls: `Web.swift` builds a document's files, `Picture.swift` puts the result in a glTF file, `Drag.swift` moves its parts by their mates and writes where they went |
| `kernel` | `Kernel/` as a static library for WebAssembly |
| `page` | the page's scripts: `live.js` turns a `<figure class="live">` into an editor and a view, `viewer.js` draws models and sketches and takes the app's gestures, `worker.js` and `engine.js` run the module, `pack.js` makes a model small to send |
| `bake.js`, `jsc.js` | run the same module with no browser, in the JavaScriptCore that comes with macOS |
| `make-guide.py` | the pages, from the Markdown in `docs` |
| `notices` | the licenses of what is in the engine and not in the app: the libraries of Swift, Rust and C it is linked with |

The core has one line for it: on WASI there is one thread, so `Evaluator` keeps no executor of its own.

## How a page works

An example is text in the page, readable without JavaScript. Its model was built ahead and is in the page's pack, so it is seen at once. The engine, 9 MB as it is sent, is fetched the first time someone points at a model or types in an example, and is shared by all of them.

A click in a model takes the keyboard and two-finger scrolling, which orbits as in the app; Shift slides and a pinch zooms. Dragging a part in an example that is a whole document moves it as its mates allow, and writes its new position into the text, where Undo takes it back. Dragging anything else turns the view.

Decals, FreeCAD files, solved studies and ray-traced renders are not in it.

## The licenses

Every page with a live example has a line, Licenses, that opens to what is in the engine, whose it is and the licenses in full (`live/licenses.html`). `make-guide.py` makes it from the app's `Resources/Acknowledgments.txt`, and fails if the web's kernel has other crates than the app's, and from `notices/`, a file for each library that comes with the languages: `=== library`, its license, source and copyrights, and after an empty line the text, word for word.

Those were read on 21 December 2026 from the projects' own repositories and from what came with Rust 1.99.1. Look at them again when `versions.sh` names another Swift: `swift build … -Xlinker -Map=FILE` with its arguments says which libraries the module took anything from. That dlmalloc's C, in wasi-libc, is in the public domain is why it has no file.

## In the documentation

The pages are written once, for GitHub and the web. What GitHub alone should show goes between `<!-- github -->` and `<!-- /github -->`; what only the web should, in a comment that opens with `<!-- web` on a line of its own. Every `###` statement in `docs/cadmium/reference.md` has an example, or says why not: `<!-- no example: … -->`. `make docs-check` fails otherwise.

## Publishing it

twarge.com is made in twargeweb, by a workflow on GitHub (`.github/workflows/publish.yml` there). It clones this repository's `main`, runs `Web/tools.sh`, `Web/build.sh` and `Web/make-guide.py`, copies everything in `Web/dist/site` into `/dimensional/`, and makes Dimensional's page from the README, with `docs/site/models.html` where that says `<!-- site: … -->`. It runs every night, when twargeweb is pushed to, and by *Run workflow* in its Actions tab; it builds this again only when `main` has moved. If an example does not build, the site stays as it was.

A new page in the documentation needs nothing in twargeweb: add it to `PAGES` in `make-guide.py`.
