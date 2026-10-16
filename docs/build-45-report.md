# Build 45 — report (coder, 16 Oct) — STOPPED at the Android Play bundle

`main` = merge of `round45` + `1.0.0+45` + `--no-confirm` on the Shorebird release command (pushed, `f9d5cf4`).
Owner's yes confirmed to this window in chat before I started. Everything at `taskpolicy -b`, from the `~/Dropbox/…` path.

| Step | Result |
|---|---|
| `tools/build-ios.sh` | **OK.** Engine tests, 9/9 export gate, archive and IPA both report build **45**. |
| `tools/build-macos.sh` | **OK.** `codesign --verify --strict` OK; engine `x86_64 arm64`; build 45, universal. |
| `tools/notarize-macos.sh` | **OK.** Notarized and stapled; Gatekeeper source "Notarized Developer ID". |
| `tools/build-android.sh play` | **FAILED** (below). Nothing uploaded to Shorebird. |
| test APK (`tools/build-android.sh`) | **Not run** (instruction: stop on any failure). |

## Artifacts that exist
| file | size (bytes) | sha256 |
|---|---|---|
| `app/build/ios/ipa/SpaceSyntaxApp.ipa` | 28,645,454 | `2d4ee65bfd54ac4f341f7e2ff97ec7f7cab30b9bd3b82d6ec0ab7ec66d42c11a` |
| `app/build/macos/SpaceSyntaxApp-45.dmg` | 30,822,147 | `1e383db7d4f2d1484c59846e48f183a8c0c3019b98bdc23964f107ac14786c64` |
| `app/build/macos/Build/Products/Release/SpaceSyntaxApp.app` | (bundle) | — |

I did not verify signer/permissions/entitlements, launch anything, or upload anything; that is the architect's recipe.
Nothing was deleted or rebuilt over. `app/build/app/outputs/bundle/release/app-release.aab` is **left over from an earlier
build (not build 45)**; do not mistake it for this run's output.

## The Android failure
`shorebird release android --artifact aab --flutter-version 3.47.1 --no-confirm` installed Shorebird's Flutter 3.47.1
(`91f8bd7507`) and ran its Gradle build, which failed in `:app:mergeReleaseAssets` (4 min 2 s):

> Could not find io.flutter:armeabi_v7a_release:1.0.0-5d531788691ec3404cac0cee66ead4007b177363 (and `arm64_v8a_release`,
> `x86_64_release`) — searched dl.google.com, repo.maven.apache.org and **download.shorebird.dev/download.flutter.io**.

Reading: `shorebird flutter versions list` shows 3.47.1 as available, but the **engine artifacts for that Flutter
(engine `5d531788…`) are not on Shorebird's artifact server**, so the Android engine jars cannot be resolved. This is
not our code (the same step-3 plan; nothing in the app changed since). The failure came during the build, before
Shorebird creates the release, so **no release 1.0.0+45 was created or uploaded** (the Shorebird log has no upload/create
lines; I did not call any Shorebird command that would list releases). No Gradle/Kotlin daemon is running from this run.

Not done, deliberately: re-running with `--flutter-version 3.47.7` (the version Shorebird bundles, whose artifacts
presumably exist). That is a change from the accepted step-3 decision (pin to our 3.47.1), and it would also mean
the shipped Flutter differs from the one the 370-test suite ran under — the architect/owner decide. Options: (a) release
with 3.47.7 and run the app suite under 3.47.7 first; (b) try another 3.47.x that has artifacts (e.g. 3.47.6/3.47.4) —
unchecked; (c) retry later / ask Shorebird; (d) ship build 45 to Play without Shorebird (plain `flutter build appbundle`)
and add Shorebird in 45's successor. Note a Shorebird release can be made only once per version number; a failed
build before upload does not consume it.

Log: `/private/tmp/claude-501/b45/play.log` (mine) and `~/Library/Application Support/shorebird/logs/1792133519147_shorebird.log`.
AAB/APK size vs build 44: not measurable (no build 45 Android artifact).
