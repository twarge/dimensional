#!/bin/zsh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Builds the engine a web page runs, Web/dist/dimensional.wasm: the kernel, the core over it, and the two made small.
#
#   Web/build.sh [debug]
#
# It needs swift.org's toolchain with its WebAssembly SDK, which Xcode's own does not have, Rust's
# wasm32-unknown-unknown target, and Binaryen's wasm-opt. tools.sh fetches them all. To use others, say where:
#   SWIFT_WEB=…/usr/bin/swift   SWIFT_WEB_SDKS=folder of SDKs   WASM_OPT=…/wasm-opt
set -e -o pipefail
cd "${0:h}"
source ./versions.sh
config=${1:-release}
# The first of these that is there: what tools.sh fetched, or what is installed.
swift=${SWIFT_WEB:-$web_tools/swift-$swift_version-RELEASE.xctoolchain/usr/bin/swift}
[[ -n $SWIFT_WEB || -x $swift ]] || swift=$HOME/Library/Developer/Toolchains/swift-$swift_version-RELEASE.xctoolchain/usr/bin/swift
sdks=${SWIFT_WEB_SDKS:-$web_tools/sdks}
[[ -n $SWIFT_WEB_SDKS || -d $sdks ]] || sdks=
optimize=${WASM_OPT:-$web_tools/binaryen-$binaryen_version/bin/wasm-opt}
[[ -n $WASM_OPT || -x $optimize ]] || optimize=$(command -v wasm-opt || true)
[[ -x $swift ]] || { echo "Web/build.sh: no swift at $swift: Web/tools.sh fetches it" >&2; exit 1 }
[[ -n $optimize || $config = debug ]] || { echo "Web/build.sh: wasm-opt is not to be found: Web/tools.sh fetches it" >&2; exit 1 }

export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$PWD/kernel/target}
cargo build --release --manifest-path kernel/Cargo.toml --target wasm32-unknown-unknown
mkdir -p .build/kernel dist
library=$CARGO_TARGET_DIR/wasm32-unknown-unknown/release/libdimensional_kernel_web.a
# A library that has not changed keeps its time, so that nothing is linked again for it.
cmp -s $library .build/kernel/${library:t} || cp $library .build/kernel/

$swift build -c $config --product Engine --swift-sdk swift-$swift_version-RELEASE_wasm ${sdks:+--swift-sdks-path} ${sdks:+$sdks}
made=$($swift build -c $config --show-bin-path --swift-sdk swift-$swift_version-RELEASE_wasm ${sdks:+--swift-sdks-path} ${sdks:+$sdks})/Engine.wasm
if [[ $config = debug ]]; then cp $made dist/dimensional.wasm; exit; fi
features=(--enable-bulk-memory --enable-bulk-memory-opt --enable-sign-ext --enable-mutable-globals
  --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-simd
  --enable-call-indirect-overlong)
$optimize -Oz --strip-debug --strip-producers $features $made -o dist/dimensional.wasm
echo "dist/dimensional.wasm: $(stat -f %z dist/dimensional.wasm) bytes, $(gzip -9 -c dist/dimensional.wasm | wc -c | tr -d ' ') as a server sends it"
