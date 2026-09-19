#!/bin/zsh
# Cut an iOS release build: Rust engine -> static libs -> Flutter IPA -> ship gate.
# The ship gate is the important part: Xcode's linker exports nothing from an
# executable by default, so a missing -exported_symbol line ships an app that
# passes every simulator test and dies on a real device.
set -eo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

echo "=== 1/5  Rust tests ==="
cd "$ROOT/core"
~/.cargo/bin/cargo test --release 2>&1 | grep -E "^test |test result:"

echo
echo "=== 2/5  Rust -> iOS static libs ==="
~/.cargo/bin/cargo build --release -p ss-ffi --target aarch64-apple-ios
~/.cargo/bin/cargo build --release -p ss-ffi --target aarch64-apple-ios-sim
mkdir -p target/ss-ios/iphoneos target/ss-ios/iphonesimulator
cp target/aarch64-apple-ios/release/libss_ffi.a     target/ss-ios/iphoneos/
cp target/aarch64-apple-ios-sim/release/libss_ffi.a target/ss-ios/iphonesimulator/
echo "  libs refreshed"

echo
echo "=== 3/5  Ship gate, part 1: source vs linker export list ==="
SRC_COUNT=$(grep -c 'pub unsafe extern "C" fn ss_\|pub extern "C" fn ss_' ss-ffi/src/lib.rs)
LDF_COUNT=$(grep -o '\-exported_symbol,_ss_[a-z_]*' "$ROOT/app/ios/Flutter/Release.xcconfig" | sort -u | wc -l | tr -d ' ')
echo "  declared in ss-ffi/src/lib.rs : $SRC_COUNT"
echo "  exported in Release.xcconfig  : $LDF_COUNT"
if [ "$SRC_COUNT" != "$LDF_COUNT" ]; then
  echo "  FAIL: counts differ. Every ss_* entry point needs an -exported_symbol line."
  grep -o 'pub unsafe extern "C" fn ss_[a-z_]*\|pub extern "C" fn ss_[a-z_]*' ss-ffi/src/lib.rs | sed 's/.*fn /    src: /' | sort
  grep -o '\-exported_symbol,_ss_[a-z_]*' "$ROOT/app/ios/Flutter/Release.xcconfig" | sed 's/.*,_/    ldf: /' | sort -u
  exit 1
fi
echo "  OK: $SRC_COUNT/$SRC_COUNT"

echo
echo "=== 4/5  Flutter release archive ==="
cd "$ROOT/app"
WANT=$(grep '^version:' pubspec.yaml | sed 's/.*+//')
# A failed export leaves the previous run's IPA in place, and a glob will
# happily find it. Clear the directory so a stale file cannot masquerade as
# this build -- that is how a build-8 binary was nearly shipped as build 13.
# A stale archive is as dangerous as a stale IPA: if the archive step fails,
# the gates below would happily validate the PREVIOUS build. Clear both.
rm -rf build/ios/ipa build/ios/archive
# Xcode skips "Process Info.plist" when it thinks nothing changed, so a version
# bump in pubspec.yaml alone can leave the archive stamped with the PREVIOUS
# build number -- caught by the version gate below on build 17. Touching the
# plist forces that step to re-run.
touch ios/Runner/Info.plist
~/dev/flutter/bin/flutter build ipa --release --build-number="$WANT" 2>&1 | tail -25

echo
echo "=== 5/5  Ship gate, part 2: symbols in the shipped binary ==="
APP_BIN=$(find "$ROOT/app/build/ios/archive/Runner.xcarchive/Products/Applications" -name Runner -type f -maxdepth 2 2>/dev/null | head -1)
if [ -z "$APP_BIN" ]; then
  echo "  FAIL: no archive binary found"
  exit 1
fi
FOUND=$(nm -gU "$APP_BIN" 2>/dev/null | grep -o '_ss_[a-z_]*' | sort -u)
N=$(echo "$FOUND" | grep -c .)
echo "$FOUND" | sed 's/^/    /'
echo "  exported from Runner: $N (need $SRC_COUNT)"
if [ "$N" != "$SRC_COUNT" ]; then
  echo "  FAIL: the binary does not export every entry point. Do not ship."
  exit 1
fi
echo "  OK: $N/$SRC_COUNT  -- gate passed"

echo
echo "=== 6/6  Version gate: what shipped must be what pubspec says ==="
APP_PLIST="$ROOT/app/build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app/Info.plist"
GOT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PLIST" 2>/dev/null)
echo "  pubspec: $WANT   archive: $GOT"
if [ "$WANT" != "$GOT" ]; then
  echo "  FAIL: the archive carries a different build number than pubspec.yaml."
  exit 1
fi
IPA=$(ls -t "$ROOT/app/build/ios/ipa/"*.ipa 2>/dev/null | head -1)
if [ -n "$IPA" ]; then
  TMP=$(mktemp -d)
  unzip -o -q "$IPA" -d "$TMP"
  IPA_V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$TMP"/Payload/*.app/Info.plist 2>/dev/null)
  rm -rf "$TMP"
  echo "  ipa: $IPA_V"
  if [ "$IPA_V" != "$WANT" ]; then
    echo "  FAIL: the IPA is not this build. Export it from the archive again."
    exit 1
  fi
  echo "  OK: archive and IPA both report $WANT"
  echo
  echo "IPA ready: $IPA"
else
  echo "  NOTE: no IPA exported (signing). Archive is good:"
  echo "  $ROOT/app/build/ios/archive/Runner.xcarchive"
fi
