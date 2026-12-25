# Dimensional: a CAD app on the springrep kernel.
#
#   make kernel   build the Rust bridge (Kernel/) and run its tests
#   make app      build the app and the probe
#   make test     the Swift tests, then the spin and export checks
#   make export FILE=Bracket.dimensional [INTO=dir]
#                 write the document's exports as its Export sidebar chooses,
#                 with no window, as CI does: one file beside it, more in
#                 "NAME Exports/" beside it; fails if any cannot be made
#   make export-check  the command line's export, tried on The Widget
#   make mcp-check  `Dimensional mcp`, the agents' server, spoken to as Claude
#                  and Codex speak to it (Scripts/check-mcp.py)
#   make docs-check  the documentation: every example of Cadmium read and
#                  built, every link followed and the figures made again
#                  (Scripts/check-docs.py); FIGURES=no leaves the figures
#   make web      the engine a web page runs, Web/dist/dimensional.wasm; needs
#                  a toolchain of its own (Web/README.md)
#   make web-guide  the documentation of Cadmium as web pages, every example
#                  live, into Web/dist/site and, to look at, Web/dist/preview;
#                  fails if an example does not build (Web/make-guide.py)
#   make mcp      the agents' server where Claude and Codex are pointed,
#                  build/mcp/Dimensional.app, built again from this checkout
#                  (Scripts/build-mcp.sh)
#   make run      build and open the app
#   make probe FILES="a.FCStd b.step"   build what the files hold and report
#   make ipad      build the application for an iPad or an iPhone, in the simulator
#   make icon      draw the icon again from Examples/Icon.dimensional
#   make screenshots [ARGS=--install]
#                  the screenshots again, light and dark, by
#                  Scripts/screenshots.sh, most of The Widget, the demo
#                  document, into build/screenshots/web; --install puts them
#                  in docs/screenshots. It takes ten minutes or so,
#                  and works with the Mac locked, waking its display;
#                  ARGS="--install ipad iphone" takes those two's alone,
#                  in the simulator
#   make symbols   draw Dimensional's own symbols again, from Scripts/make-symbols.swift
#   make notices   the acknowledgments the About window shows
#                  (Resources/Acknowledgments.txt) again, from Kernel/Cargo.lock,
#                  after a dependency changes; `make notices-check` fails if
#                  they are not what it would write
#   make spin      turn the view in a window and fail if it is not smooth
#   make drag      drag a solid about in a window and fail if anything but
#                  the canvas follows it
#   make drawing-spin  make a drawing of a big model in a window and fail if
#                  the window stalls while its views are worked out
#   make release   an optimized build, hardened, in build/Release
#   make sandboxed the same inside the App Sandbox, as the Mac App Store wants it
#   make notarize DEVELOPER_ID="Developer ID Application: …" NOTARY_PROFILE=name
#                  sign the release for giving to others, have Apple notarize it,
#                  and staple the ticket; the profile is one stored with
#                  `xcrun notarytool store-credentials`
#   make archive   the sandboxed application archived for the App Store
#   make upload    that archive sent to App Store Connect; both are what
#                  .github/workflows/appstore.yml runs (see App Store below)

DERIVED := build/DerivedData
PRODUCTS := $(DERIVED)/Build/Products/Debug
# The project signs the application for the team, with the App Sandbox and
# iCloud, which is what Xcode runs and the store takes; that needs the
# team's certificate and a profile. The builds made here for working on it
# are signed ad hoc and entitled to nothing, so that they build anywhere
# (CI has no certificate) and the command line (`Dimensional export-step …`)
# and the debug snapshots can write where they are told.
UNSANDBOXED := CODE_SIGN_ENTITLEMENTS= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
# Swift compilation conditions to build with, one or more, for trying
# something once: `make app DEFINE=SIDEBAR_ICONS_SYSTEM_STYLE` builds
# without the sidebar icons' workaround (Sources/App/SidebarRows.swift).
# Everything is compiled again when it changes.
DEFINE ?=
DEFINES := $(if $(strip $(DEFINE)),OTHER_SWIFT_FLAGS='$(addprefix -D,$(DEFINE))')
XCODEBUILD := xcodebuild -project Dimensional.xcodeproj -scheme Dimensional -destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED) -quiet $(UNSANDBOXED) $(DEFINES)

.PHONY: kernel app test spin drag drawing-spin export export-check fcstd-check mcp-check docs-check web web-guide mcp run probe clean release sandboxed notarize ipad icon symbols notices notices-check screenshots profile archive upload print-team print-bundle-id

IPAD ?= iPad Pro 11-inch (M5)

RELEASE := build/Release
RELEASE_APP := $(RELEASE)/Build/Products/Release/Dimensional.app
XCODEBUILD_RELEASE := xcodebuild -project Dimensional.xcodeproj -scheme Dimensional -destination 'platform=macOS,arch=arm64' -configuration Release -derivedDataPath $(RELEASE) -quiet

kernel:
	cargo test --release --manifest-path Kernel/Cargo.toml

app:
	$(XCODEBUILD) build

# The Swift tests, then the view turned in a window: see `spin`.
test:
	rm -rf $(DERIVED)/Tests.xcresult
	$(XCODEBUILD) test -resultBundlePath $(DERIVED)/Tests.xcresult || { Scripts/show-test-failures.sh $(DERIVED)/Tests.xcresult; exit 1; }
	$(MAKE) spin
	$(MAKE) drag
	$(MAKE) drawing-spin
	$(MAKE) export-check
	$(MAKE) mcp-check
	$(MAKE) docs-check FIGURES=no

# A document's exports, headless: see `dimensional help`.
export: app
	@test -n "$(FILE)" || (echo 'Say which document, as FILE=Bracket.dimensional.' && exit 1)
	$(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional export '$(FILE)' $(if $(INTO),--into '$(INTO)')

# The command line's export, placing one file and several, and failing as
# it should (Scripts/check-export-cli.sh).
export-check: app
	Scripts/check-export-cli.sh $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional

# The FreeCAD document of features, worked out again by FreeCAD and held
# to the solids here: every FreeCAD fixture and the examples, or FILE
# (Scripts/check-fcstd-export.sh). FreeCAD must be installed, so `test`
# does not run it.
fcstd-check: app
	Scripts/check-fcstd-export.sh $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(if $(FILE),'$(FILE)')

# The MCP server: checks, inspects, renders and edits the example over
# JSON-RPC on standard input and output, refusing what it should
# (Scripts/check-mcp.py).
mcp-check: app
	python3 -I Scripts/check-mcp.py $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional

# The documentation: each example of Cadmium read and built with no window,
# every link followed, and the figures made again, from the same text and from
# the documents in Examples/ (Scripts/check-docs.py). Making the figures takes
# a few minutes, so `test` only reads, builds and follows.
docs-check: app
	python3 -I Scripts/check-docs.py $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(if $(filter no,$(FIGURES)),--no-figures)

# The engine in WebAssembly, and the web pages whose examples it runs.
web:
	Web/build.sh

web-guide: web
	python3 -I Web/make-guide.py

# The server Claude Desktop, Claude Code and Codex run, built again from the
# checkout as it is, optimized and unsandboxed, and put in place once it
# answers; its `status` says when the source has moved on since.
mcp:
	Scripts/build-mcp.sh

# Turns the view of a document in a window for a few seconds and fails if
# that is not smooth: if the window is made again as the view turns, or a
# turn of the main thread takes longer than a frame and a half (SpinProbe).
# The CI runner draws on a virtual GPU, where a turn has taken 17 to 70 ms
# from one day to the next, so there the time allowed is SPIN_LIMIT_MS; the
# window made again fails there as anywhere.
SPIN_LIMIT_MS ?= $(if $(CI),100,25)
# It turns two: the icon's one solid, and a thousand blocks each a
# feature of its own, so that what a turn costs does not grow with the
# history (Tests/Fixtures/Many.dimensional).
spin: app
	DIMENSIONAL_SPIN=4 DIMENSIONAL_SPIN_CHECK=1 DIMENSIONAL_SPIN_LIMIT_MS=$(SPIN_LIMIT_MS) $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(CURDIR)/Examples/Icon.dimensional 2> build/spin.txt; status=$$?; grep '^spin:' build/spin.txt; test $$status = 0 || exit $$status; \
	DIMENSIONAL_SPIN=4 DIMENSIONAL_SPIN_CHECK=1 DIMENSIONAL_SPIN_LIMIT_MS=$(SPIN_LIMIT_MS) $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(CURDIR)/Tests/Fixtures/Many.dimensional 2> build/spin-many.txt; status=$$?; grep '^spin:' build/spin-many.txt; exit $$status

# Drags one of a thousand solids about in a window and lets it go, and
# fails if the window or the canvas is made again as it moves, or a step
# keeps the main thread longer than a turn of the view may: a drag is a
# matrix a step, the canvas's alone (DragProbe). Letting go edits the
# document, so it is a copy.
drag: app
	rm -rf build/drag.dimensional && cp -R Tests/Fixtures/Many.dimensional build/drag.dimensional
	DIMENSIONAL_DRAG=4 DIMENSIONAL_DRAG_CHECK=1 DIMENSIONAL_DRAG_LIMIT_MS=$(SPIN_LIMIT_MS) $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(CURDIR)/build/drag.dimensional 2> build/drag.txt; status=$$?; grep '^drag:' build/drag.txt; exit $$status

# Makes a drawing of a model big enough for its views to take seconds, as
# New Drawing does, and fails if the main thread is kept meanwhile for
# longer than a frame and a half, as `spin` has it: the views, their hidden
# lines and the dimensions are worked out away from it (DrawingProbe).
drawing-spin: app
	DIMENSIONAL_DRAWING_PROBE=1 DIMENSIONAL_DRAWING_PROBE_CHECK=1 DIMENSIONAL_SPIN_LIMIT_MS=$(SPIN_LIMIT_MS) $(PRODUCTS)/Dimensional.app/Contents/MacOS/Dimensional $(CURDIR)/Tests/Fixtures/Busy.dimensional 2> build/drawing-spin.txt; status=$$?; grep '^drawing:' build/drawing-spin.txt; exit $$status

run: app
	open $(PRODUCTS)/Dimensional.app

probe: app
	$(PRODUCTS)/dimensional-probe $(FILES)

release:
	$(XCODEBUILD_RELEASE) $(UNSANDBOXED) build

# As the project has it: a sandboxed build is the application alone,
# without the command line.
sandboxed:
	$(XCODEBUILD_RELEASE) build

notarize: release
	@test -n "$(DEVELOPER_ID)" || (echo 'Set DEVELOPER_ID to a "Developer ID Application: …" identity.' && exit 1)
	@test -n "$(NOTARY_PROFILE)" || (echo 'Set NOTARY_PROFILE to a profile stored with notarytool store-credentials.' && exit 1)
	# The Quick Look extensions first and with their sandbox, which the
	# system will not load them without; then the application round them.
	codesign --force --options runtime --timestamp --sign "$(DEVELOPER_ID)" --entitlements Resources/QuickLook.entitlements $(RELEASE_APP)/Contents/PlugIns/*.appex
	codesign --force --options runtime --timestamp --sign "$(DEVELOPER_ID)" $(RELEASE_APP)
	ditto -c -k --keepParent $(RELEASE_APP) $(RELEASE)/Dimensional.zip
	xcrun notarytool submit $(RELEASE)/Dimensional.zip --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple $(RELEASE_APP)

# App Store
#
# `make archive` then `make upload` is what the release workflow
# (.github/workflows/appstore.yml) runs, so a release can be reproduced here
# with the same flags. The project signs ad hoc for development, so what the
# store needs is given here: the team, automatic signing with an Apple
# Development identity, and the App Sandbox. With -allowProvisioningUpdates and
# an App Store Connect API key, Xcode makes and renews the distribution
# certificate and the provisioning profile itself at export, so none is stored.
#
# The API key is passed through XCODE_FLAGS:
#   make archive upload VERSION=0.2 BUILD_NUMBER=7 \
#     XCODE_FLAGS='-authenticationKeyPath /path/AuthKey.p8 \
#                  -authenticationKeyID ABC123 \
#                  -authenticationKeyIssuerID 1234-...'
#
# To see that the archive is one the store would take without signing for it:
#   make archive STORE_SIGNING='CODE_SIGN_IDENTITY=-' PROVISIONING=
TEAM           ?= 257KW9ZJFP
PLATFORM       ?= macOS
ARCHIVE_PATH   ?= build/AppStore/Dimensional-$(PLATFORM).xcarchive
EXPORT_PATH    ?= build/AppStore/export-$(PLATFORM)
EXPORT_OPTIONS ?= Resources/ExportOptions-AppStore.plist
# What each thing is entitled to is the project's: the application to the App
# Sandbox (on the Mac) and iCloud, its Quick Look extensions to the sandbox
# alone. The iCloud container has to be registered and on the App ID before a
# profile can be made for the application (README, iCloud).
STORE_SIGNING  ?= CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY='Apple Development' DEVELOPMENT_TEAM=$(TEAM)
PROVISIONING   ?= -allowProvisioningUpdates
# Extra xcodebuild flags: the App Store Connect API key, in the workflow.
XCODE_FLAGS    ?=
# Left empty, the version and the build number are the project's own.
VERSION        ?=
BUILD_NUMBER   ?=

# The profile the two Quick Look extensions share on an iPhone or iPad, had
# before the archive asks for it. They are entitled to nothing there, so both
# are signed with the team's wildcard profile; on a machine without it, as a
# CI runner is, the archive had it made once for each, and the second took
# away the file the first was to be signed with ("Build input file cannot be
# found: ….mobileprovision"). One application of nothing, under the name of
# one of them, has it made once, and the archive finds it.
profile:
	xcodebuild build \
		-project Scripts/profile/Profile.xcodeproj -target Profile -sdk iphoneos \
		SYMROOT='$(CURDIR)/build/AppStore/profile' OBJROOT='$(CURDIR)/build/AppStore/profile/obj' \
		$(STORE_SIGNING) \
		$(PROVISIONING) \
		$(XCODE_FLAGS)

archive: $(if $(filter iOS,$(PLATFORM)),profile)
	xcodebuild archive \
		-project Dimensional.xcodeproj -scheme Dimensional -configuration Release \
		-destination 'generic/platform=$(PLATFORM)' \
		-archivePath '$(ARCHIVE_PATH)' \
		$(STORE_SIGNING) \
		$(if $(VERSION),MARKETING_VERSION='$(VERSION)') \
		$(if $(BUILD_NUMBER),CURRENT_PROJECT_VERSION='$(BUILD_NUMBER)') \
		$(PROVISIONING) \
		$(XCODE_FLAGS)

upload:
	xcodebuild -exportArchive \
		-archivePath '$(ARCHIVE_PATH)' \
		-exportOptionsPlist '$(EXPORT_OPTIONS)' \
		-exportPath '$(EXPORT_PATH)' \
		$(PROVISIONING) \
		$(XCODE_FLAGS)

# What the workflow asks: the team it signs for, and the application's bundle
# identifier as the project has it.
print-team:
	@echo $(TEAM)

print-bundle-id:
	@sed -n '/"name": "Dimensional",/,/"name": "dimensional-probe",/s/.*"PRODUCT_BUNDLE_IDENTIFIER": "\(.*\)".*/\1/p' Dimensional.xcodeproj/project.xcproj

# The application alone, for an iPad or an iPhone in the simulator.
ipad:
	xcodebuild -project Dimensional.xcodeproj -target Dimensional -sdk iphonesimulator -arch arm64 -configuration Debug SYMROOT=$(CURDIR)/build/iPad OBJROOT=$(CURDIR)/build/iPad/obj -quiet build

# The icon's layers, the flat pictures and the document badge, from the solid.
icon: app
	Scripts/make-icon.sh

# The screenshots for the web page: the window in each state, captured on
# this Mac, and the app on an iPad and an iPhone, in the simulator
# (Scripts/screenshots.sh, which builds the app first).
screenshots:
	Scripts/screenshots.sh $(ARGS)

# The symbols of features and the like that the system has none for, as
# SF Symbols templates in the asset catalog.
symbols:
	swift Scripts/make-symbols.swift

# The license of every crate linked into the application, and the text of
# each, as the About window's Acknowledgments shows them: made from the
# lock file and the crates cargo has fetched (Scripts/make-notices.py), and
# committed, so a build needs neither. A test fails when the lock file has
# moved on from the one they were made from (AcknowledgmentsTests).
notices:
	python3 -I Scripts/make-notices.py

notices-check:
	python3 -I Scripts/make-notices.py --check

clean:
	rm -rf build Kernel/target Web/.build Web/dist Web/kernel/target
