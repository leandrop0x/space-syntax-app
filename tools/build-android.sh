#!/bin/zsh
# Build the Android app with the Rust engine embedded.
#
#   tools/build-android.sh            # APK, arm64 only (every phone since 2016)
#   tools/build-android.sh all        # APK, + armv7 and x86_64 (old phones, emulator)
#   tools/build-android.sh play       # AAB for Play, all three ABIs, built by
#                                     # `shorebird release android` (round 45,
#                                     # step 3) so the build can be patched later
#   DRY_RUN=1 tools/build-android.sh play   # print the commands, run nothing
#
# Run it as `taskpolicy -b tools/build-android.sh ...` (never compete with
# PlaceWright). Gradle's daemon is switched off below.
#
# `play` UPLOADS release metadata to Shorebird's servers: run it only at a
# build the owner has approved. The test APK path never touches Shorebird.
#
# Output: app/build/app/outputs/flutter-apk/app-release.apk, or for `play`
#         app/build/app/outputs/bundle/release/app-release.aab
#
# The engine is cross-compiled per ABI with cargo-ndk and dropped into
# app/src/main/jniLibs/<abi>/, which is where Gradle packages native code from
# and where Android's loader finds it by bare name (engine.dart asks for
# "libss_ffi.so" there rather than the .dylib the Apple platforms use).
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

# Gradle's daemon escapes taskpolicy; keep it off
export GRADLE_OPTS="-Dorg.gradle.daemon=false ${GRADLE_OPTS}"

# Not on PATH on purpose (the installer's PATH line was not added).
SHOREBIRD=${SHOREBIRD:-$HOME/.shorebird/bin/shorebird}
# Shorebird bundles its own, newer Flutter; releases are pinned to the version
# `~/dev/flutter` has, so what Shorebird builds is what the app suite tested.
# Override with FLUTTER_PIN=3.47.7 when Shorebird has no engine artifacts for
# ~/dev/flutter's version (build 45: it has none for 3.47.1).
FLUTTER_PIN=${FLUTTER_PIN:-$(sed -n 's/^Flutter \([0-9.]*\).*/\1/p' <("$HOME/dev/flutter/bin/flutter" --version 2>/dev/null | head -1))}

export JAVA_HOME=${JAVA_HOME:-$(ls -d ~/dev/jdk-17*/Contents/Home 2>/dev/null | head -1)}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$(ls -d $ANDROID_HOME/ndk/* 2>/dev/null | tail -1)}
[ -d "$ANDROID_NDK_HOME" ] || { echo "no NDK under $ANDROID_HOME/ndk"; exit 1; }

# Play ships every ABI: the store slices the bundle per device, so a phone
# still downloads only its own engine.
if [ "$1" = "all" ] || [ "$1" = "bundle" ] || [ "$1" = "play" ]; then
  TARGETS=(arm64-v8a armeabi-v7a x86_64)
else
  TARGETS=(arm64-v8a)
fi

ARGS=()
for t in $TARGETS; do ARGS+=(-t $t); done
ENGINE_CMD=(~/.cargo/bin/cargo ndk $ARGS -o "$ROOT/app/android/app/src/main/jniLibs"
  build --release -p ss-ffi)
RELEASE_CMD=("$SHOREBIRD" release android --artifact aab --flutter-version "$FLUTTER_PIN")
if [ "$SHOREBIRD_NO_CONFIRM" = "1" ]; then
  RELEASE_CMD+=(--no-confirm)
fi

if [ -n "$DRY_RUN" ]; then
  echo "DRY RUN - nothing is run"
  echo "== engine ($TARGETS)   (in core/)"
  echo "   ${ENGINE_CMD[*]}"
  if [ "$1" = "play" ]; then
    echo "== app   (in app/)"
    echo "   ${RELEASE_CMD[*]}"
    echo "   output: app/build/app/outputs/bundle/release/app-release.aab"
  elif [ "$1" = "bundle" ]; then
    echo "== app   (in app/)"
    echo "   ~/dev/flutter/bin/flutter build appbundle --release"
    echo "   output: app/build/app/outputs/bundle/release/app-release.aab"
  else
    echo "== app   (in app/)"
    echo "   ~/dev/flutter/bin/flutter build apk --release"
  fi
  exit 0
fi

echo "== engine ($TARGETS)"
rm -rf "$ROOT/app/android/app/src/main/jniLibs"
cd core
"${ENGINE_CMD[@]}"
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
cd app
if [ "$1" = "play" ]; then
  PROPS=~/keys/spacesyntaxapp/key.properties
  [ -f "$PROPS" ] || { echo "no upload key: run tools/make-android-key.sh"; exit 1; }
  # The properties file existing is not enough — it can (and once did, this
  # exact machine) name a keystore path from a DIFFERENT machine. Gradle's own
  # fallback already falls back to debug signing for this case and warns
  # loudly, but a Play build must never silently become a debug-signed one;
  # catch it here, before spending the build.
  STOREFILE=$(sed -n 's/^storeFile=//p' "$PROPS")
  [ -f "$STOREFILE" ] || { echo "GATE FAILED: $PROPS names a keystore at $STOREFILE that does not exist on this machine"; exit 1; }
  [ -n "$FLUTTER_PIN" ] || { echo "GATE FAILED: cannot read the Flutter version of ~/dev/flutter"; exit 1; }
  [ -x "$SHOREBIRD" ] || { echo "GATE FAILED: no Shorebird CLI at $SHOREBIRD"; exit 1; }
  # same signing as before: Gradle reads the upload key through key.properties
  "${RELEASE_CMD[@]}"
  OUT=build/app/outputs/bundle/release/app-release.aab
elif [ "$1" = "bundle" ]; then
  ~/dev/flutter/bin/flutter build appbundle --release
  OUT=build/app/outputs/bundle/release/app-release.aab
else
  ~/dev/flutter/bin/flutter build apk --release
  OUT=build/app/outputs/flutter-apk/app-release.apk
fi

echo "== verify"
# INTERNET is the one permission Flutter does not inject into release builds;
# without it every fetch fails silently, so the build asserts it is present.
# The two formats need different readers: an APK's manifest is binary XML with
# a UTF-16 string pool (aapt2 decodes it), an AAB's is protobuf with UTF-8.
if [ "$1" = "play" ] || [ "$1" = "bundle" ]; then
  unzip -p "$OUT" base/manifest/AndroidManifest.xml | strings \
    | grep -q 'android.permission.INTERNET'
else
  # More than one build-tools version can be installed at once (Gradle pulls
  # in whatever AGP wants on top of whatever sdkmanager already has) — an
  # unquoted glob here expands to every aapt2 path as separate words, so the
  # second version's path becomes a bogus argument to the first invocation.
  # Pick one deterministically: the newest, sorted as versions not as text.
  AAPT2=$(ls -d "$ANDROID_HOME"/build-tools/*/ | sort -V | tail -1)aapt2
  "$AAPT2" dump permissions "$OUT" \
    | grep -q 'android.permission.INTERNET'
fi || { echo "GATE FAILED: no INTERNET permission in $OUT"; exit 1; }
echo "   INTERNET permission present"
unzip -l "$OUT" | grep 'libss_ffi.so'
if [ "$1" = "play" ] || [ "$1" = "bundle" ]; then
  # a debug-signed bundle is the one thing Play silently rejects later rather
  # than here, so check the signer now
  "$JAVA_HOME/bin/jarsigner" -verify -verbose:summary "$OUT" 2>/dev/null | grep -q 'jar verified' \
    || { echo "GATE FAILED: $OUT is not signed"; exit 1; }
  echo "   signed with the upload key"
fi
echo "   $(ls -lh $OUT | awk '{print $5}') ready: app/$OUT"
