#!/bin/zsh
# Build the Android app with the Rust engine embedded.
#
#   tools/build-android.sh            # arm64 only (every real phone since 2016)
#   tools/build-android.sh all        # + armv7 and x86_64 (old phones, emulator)
#
# Output: app/build/app/outputs/flutter-apk/app-release.apk
#
# The engine is cross-compiled per ABI with cargo-ndk and dropped into
# app/src/main/jniLibs/<abi>/, which is where Gradle packages native code from
# and where Android's loader finds it by bare name (engine.dart asks for
# "libss_ffi.so" there rather than the .dylib the Apple platforms use).
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

export JAVA_HOME=${JAVA_HOME:-$(ls -d ~/dev/jdk-17*/Contents/Home 2>/dev/null | head -1)}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$(ls -d $ANDROID_HOME/ndk/* 2>/dev/null | tail -1)}
[ -d "$ANDROID_NDK_HOME" ] || { echo "no NDK under $ANDROID_HOME/ndk"; exit 1; }

if [ "$1" = "all" ]; then
  TARGETS=(arm64-v8a armeabi-v7a x86_64)
else
  TARGETS=(arm64-v8a)
fi

echo "== engine ($TARGETS)"
cd core
ARGS=()
for t in $TARGETS; do ARGS+=(-t $t); done
~/.cargo/bin/cargo ndk $ARGS -o "$ROOT/app/android/app/src/main/jniLibs" \
  build --release -p ss-ffi
cd "$ROOT"

# ship gate: the same nine entry points as every other platform, checked in
# the .so that will actually be packaged
for t in $TARGETS; do
  SO="app/android/app/src/main/jniLibs/$t/libss_ffi.so"
  [ -f "$SO" ] || { echo "GATE FAILED: $SO missing"; exit 1; }
  GATE=$("$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-nm" \
    --defined-only --extern-only "$SO" \
    | grep -cE " (ss_run_study|ss_free_string|ss_stage_load|ss_stage_clean|ss_stage_analyze|ss_stage_analyze_chunk|ss_stage_normalize|ss_stage_free|ss_route)$")
  [ "$GATE" = "9" ] || { echo "GATE FAILED: $GATE/9 engine symbols in $t"; exit 1; }
  echo "   gate $t: $GATE/9"
done

echo "== app"
cd app && ~/dev/flutter/bin/flutter build apk --release
APK=build/app/outputs/flutter-apk/app-release.apk

echo "== verify"
# INTERNET is the one permission Flutter does not inject into release builds;
# without it every fetch fails silently, so the build asserts it is present.
"$ANDROID_HOME"/build-tools/*/aapt2 dump permissions "$APK" | grep -q 'android.permission.INTERNET' \
  || { echo "GATE FAILED: no INTERNET permission in the APK"; exit 1; }
echo "   INTERNET permission present"
unzip -l "$APK" | grep 'libss_ffi.so'
echo "   $(cd "$ROOT/app" && ls -lh $APK | awk '{print $5}') ready: app/$APK"
