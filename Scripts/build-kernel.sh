#!/bin/sh
# The project's "Build the springrep kernel" phase: the Rust bridge, for the platform Xcode builds.
set -eu

# Xcode opened from the Dock has launchd's PATH, not the shell's, so look where rustup and Homebrew put cargo.
PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"
export PATH

if ! command -v cargo >/dev/null 2>&1; then
  echo "error: cargo not found. Install Rust (https://rustup.rs, or brew install rustup) and build again." >&2
  exit 1
fi

# The Mac's build is cargo's own for this machine; an iPad's and a simulator's are cross-compiled.
case "${PLATFORM_NAME:-macosx}" in
  iphoneos) TARGET=aarch64-apple-ios ;;
  iphonesimulator) TARGET=aarch64-apple-ios-sim ;;
  *) TARGET= ;;
esac

if [ -n "$TARGET" ] && command -v rustup >/dev/null 2>&1 && ! rustup target list --installed | grep -qx "$TARGET"; then
  echo "error: the Rust target $TARGET is not installed. Run \`rustup target add $TARGET\` and build again." >&2
  exit 1
fi

exec cargo build --release --manifest-path "$SRCROOT/Kernel/Cargo.toml" ${TARGET:+--target "$TARGET"}
