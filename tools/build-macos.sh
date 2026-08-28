#!/bin/zsh
# Build the macOS app with the Rust engine embedded.
#
#   tools/build-macos.sh
#
# Output: app/build/macos/Build/Products/Release/SpaceSyntaxApp.app
#
# The engine ships as a dylib in Contents/Frameworks (engine.dart looks there
# first). Re-signing preserves the entitlements Xcode baked in — the sandbox
# is ON deliberately, so the app gets an iOS-like container and every storage
# path in the Dart code works unchanged.
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

echo "== engine (host dylib)"
cd core && ~/.cargo/bin/cargo build --release -p ss-ffi
cd "$ROOT"
DYLIB=core/target/release/libss_ffi.dylib

# ship gate, same nine entry points as iOS
GATE=$(nm -gU "$DYLIB" | grep -cE "_ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)")
[ "$GATE" = "9" ] || { echo "GATE FAILED: $GATE/9 engine symbols in dylib"; exit 1; }
echo "   gate: $GATE/9"

echo "== app"
cd app && ~/dev/flutter/bin/flutter build macos --release
APP=build/macos/Build/Products/Release/SpaceSyntaxApp.app

echo "== embed engine + re-sign"
mkdir -p "$APP/Contents/Frameworks"
cp "$ROOT/$DYLIB" "$APP/Contents/Frameworks/"
codesign --force --sign - "$APP/Contents/Frameworks/libss_ffi.dylib"
# keep the entitlements the build baked in (sandbox, network, location)
ENT=$(mktemp).plist
codesign -d --entitlements "$ENT" --xml "$APP" 2>/dev/null
codesign --force --sign - --entitlements "$ENT" "$APP"
rm -f "$ENT"

echo "== verify"
codesign -dv "$APP" 2>&1 | grep -E '^Identifier|^Signature'
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
echo "   SpaceSyntaxApp.app build $V ready: app/$APP"
