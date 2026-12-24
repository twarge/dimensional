#!/bin/zsh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Fetches what build.sh needs and Xcode does not have: swift.org's toolchain, its WebAssembly SDK, Binaryen's wasm-opt
# and Rust's wasm32-unknown-unknown target. twargeweb's workflow runs it before it builds the live pages.
#
#   Web/tools.sh
#
# It downloads 1.7 GB, checks it against versions.sh, and unpacks it, 5 GB, into ~/Library/Developer/dimensional-web (or
# WEB_TOOLS). Nothing is installed: to be rid of it, delete that folder. What is there already is left as it is.
set -e -o pipefail
source "${0:h}/versions.sh"
work=$(mktemp -d)
trap 'rm -rf $work' EXIT
mkdir -p $web_tools/sdks

# fetch URL SHA-256: the file, in $work/download
fetch() {
  echo "Web/tools.sh: ${1:t}"
  curl --fail --silent --show-error --location --retry 3 --output $work/download $1
  echo "$2  $work/download" | shasum -a 256 --check --quiet
}

release=swift-$swift_version-RELEASE
site=https://download.swift.org/swift-$swift_version-release
if [[ ! -d $web_tools/$release.xctoolchain ]]; then
  fetch $site/xcode/$release/$release-osx.pkg $swift_sha256
  pkgutil --expand-full $work/download $work/swift
  rm $work/download
  mv $work/swift/$release-osx-package.pkg/Payload $web_tools/$release.xctoolchain
fi
if [[ ! -d $web_tools/sdks/${release}_wasm.artifactbundle ]]; then
  fetch $site/wasm-sdk/$release/${release}_wasm.artifactbundle.tar.gz $swift_wasm_sha256
  mkdir $work/sdk
  tar -x -f $work/download -C $work/sdk
  mv $work/sdk/${release}_wasm.artifactbundle $web_tools/sdks/
fi
if [[ ! -d $web_tools/binaryen-$binaryen_version ]]; then
  fetch https://github.com/WebAssembly/binaryen/releases/download/$binaryen_version/binaryen-$binaryen_version-arm64-macos.tar.gz $binaryen_sha256
  mkdir $work/binaryen
  tar -x -f $work/download -C $work/binaryen
  mv $work/binaryen/binaryen-$binaryen_version $web_tools/
fi
rustup target add wasm32-unknown-unknown
