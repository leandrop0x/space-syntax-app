#!/bin/zsh
# Cut an iOS release build: Rust engine -> static libs -> Flutter IPA -> ship gate.
# The ship gate is the important part: Xcode's linker exports nothing from an
# executable by default, so a missing -exported_symbol line ships an app that
# passes every simulator test and dies on a real device.
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

echo "=== 1/5  Rust tests ==="
cd "$ROOT/core"
~/.cargo/bin/cargo test --release 2>&1 | tail -15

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
echo "=== 4/5  Flutter release IPA ==="
cd "$ROOT/app"
~/dev/flutter/bin/flutter build ipa --release 2>&1 | tail -25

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
echo "Archive: $ROOT/app/build/ios/archive/Runner.xcarchive"
ls -d "$ROOT/app/build/ios/ipa/"*.ipa 2>/dev/null && echo "IPA ready."
