#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Builds the agents' server where Claude Desktop, Claude Code and Codex are
# pointed: build/mcp/Dimensional.app, from this checkout as it is now,
# unsandboxed (so that it reaches any document) and optimized (so that a
# study solves as fast as it does in the app), and says of any server still
# running an older build that it is to be started again.
#
#   Scripts/build-mcp.sh            make mcp
#   CONFIGURATION=Debug Scripts/build-mcp.sh
#   MCP_SIGN_IDENTITY=- Scripts/build-mcp.sh     signed ad hoc
#
# The build says where it was built from (DimensionalSource in its
# Info.plist), so that its `status` can say when the source has changed
# since (BuildAge, MCPAccess.swift).
#
# It is signed with your Apple Development certificate where there is one,
# and ad hoc where not. macOS gives a privacy permission, iCloud Drive's
# folder or Full Disk Access, to an app by its signature: one signed ad hoc
# is a new app each time it is built, and loses what it was allowed; one
# signed with a certificate keeps it.
#
# The new build is checked (it answers `status` over the protocol) before
# it takes the old one's place, which it does in one step: a server that
# is running goes on running the old one until its client starts it again.
set -eu

cd "$(dirname "$0")/.."
root=$(pwd)
configuration=${CONFIGURATION:-Release}
derived=build/DerivedData-mcp
products="$derived/Build/Products/$configuration"
target=build/mcp/Dimensional.app
next=build/mcp/Dimensional.app.new

echo "mcp: building $configuration from $root"
xcodebuild -project Dimensional.xcodeproj -scheme Dimensional -destination 'platform=macOS,arch=arm64' \
    -configuration "$configuration" -derivedDataPath "$derived" -quiet \
    CODE_SIGN_ENTITLEMENTS= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
    build

mkdir -p build/mcp
rm -rf "$next"
ditto "$products/Dimensional.app" "$next"
plist="$next/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :DimensionalSource" "$plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :DimensionalSource string $root" "$plist"

# By the certificate's hash: two certificates may carry the same name.
identity=${MCP_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ { print $2; exit }')}
identity=${identity:--}
codesign --force --deep --sign "$identity" "$next" 2>/dev/null
if [ "$identity" = "-" ]; then
    echo "mcp: signed ad hoc: a privacy permission given to it lasts until it is built again"
else
    echo "mcp: signed with $(security find-identity -v -p codesigning | awk -v h="$identity" '$2 == h { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }')"
fi

# It answers before it is put in place.
answer=$(printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"build-mcp","version":"0"}}}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"status","arguments":{}}}' \
    | "$next/Contents/MacOS/Dimensional" mcp 2>/dev/null | tail -n 1)
rm -f "$(getconf DARWIN_USER_CACHE_DIR)com.twarge.app.dimensional/Agents connected/build-mcp"
case "$answer" in
    *'\"server\":\"dimensional\"'*) ;;
    *) echo "mcp: the new build did not answer as it should, and is left at $next: $answer" >&2; exit 1 ;;
esac

rm -rf "$target.old"
if [ -e "$target" ]; then mv "$target" "$target.old"; fi
mv "$next" "$target"
rm -rf "$target.old"
echo "mcp: $root/$target"

running=$(pgrep -f "$root/$target/Contents/MacOS/Dimensional mcp" | wc -l | tr -d ' ')
if [ "$running" -gt 0 ]; then
    echo "mcp: $running server(s) still run the build before; start them again to use this one:"
    echo "     quit Claude Desktop and open it again; /mcp, then reconnect, in Claude Code; a new session in Codex"
fi
