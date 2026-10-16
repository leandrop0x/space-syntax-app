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

---

# UPDATE — after the hold (coder, 16 Oct, evening). This supersedes the table above.

Built only from the Dropbox tree with `git status` clean and `app/lib`, `app/test`, `core/` equal to `f9d5cf4`
(checked before each build). Tools commits: `bb533e1` (FLUTTER_PIN override), `771f89b` (Mac entitlements).

| Artifact | Size (bytes) | sha256 | Notes |
|---|---|---|---|
| `app/build/ios/ipa/SpaceSyntaxApp.ipa` | 28,645,454 | `2d4ee65bfd54ac4f341f7e2ff97ec7f7cab30b9bd3b82d6ec0ab7ec66d42c11a` | built earlier; not touched |
| **`app/build/app/outputs/bundle/release/app-release.aab`** | **74,258,364** | `7bb644245f2558167ba84946fd073d64202c639d012637c491f6510fc7096e97` | `shorebird release android --flutter-version 3.47.7 --no-confirm`; "signed with the upload key" per the script gate; finished 16:44, i.e. after the 15:15 revert. Build 44 AAB: 68,006,729 → **+6,251,635 (+9.2 %)** |
| **`app/build/app/outputs/flutter-apk/app-release.apk`** (test APK) | **88,422,398** | `1a0d9ac4733800c253eedc83e6ffebb7e0e776cf9cc8e9f31713cf5a7eff2e0b` | plain `flutter build apk --release` (Flutter 3.47.1, not Shorebird). Build 44 test APK: 70,214,752 → **+18,207,646 (+25.9 %)**. It contains all three engine ABIs (leftover `jniLibs` from the Play build; only arm64 is rebuilt), so it is not comparable like-for-like with a pure arm64 APK |
| **`app/build/macos/SpaceSyntaxApp-45.dmg`** | **30,820,009** | `e65afd0550176546abf86d0155124e74855a86944e192ff7f001416f34263e9a` | rebuilt + notarized + stapled (below). Build 44 DMG: 30,362,166 → +457,843. The old contaminated DMG is kept as `app/build/macos/SpaceSyntaxApp-45.FAILED-contaminated.dmg.old` (moved aside because `notarize-macos.sh` refuses to overwrite) |

## Android
- **Shorebird release exists:** `shorebird releases list` → `903084  1.0.0+45  android: active  3.47.7`. The first
  attempt (Flutter 3.47.1) failed before creating anything; the second (3.47.7, `FLUTTER_PIN=3.47.7`) created it.
- **Flutter 3.47.7 suite evidence, redone on clean code** (fresh checkout `~/dev/ssa-b45-3477` at `1328c7d`,
  Shorebird's Flutter 3.47.7, `taskpolicy -b … test --ignore-timeouts`): run 1 **370 passed, 7 skipped**; run 2 **370
  passed, 7 skipped**; run 3 **one failure**, `study_run_test.dart` "a checkpoint for other radii is refused" (`r.refusal`
  was null — a timing race between `requestStop()` and the checkpoint write, under load); that file alone, four more
  times: 2/2 each. Not the motorway flake; not touched by this round. I did not re-run until green. (The earlier 3.47.7
  results at the contaminated `7475b6a` are void, as you said.)
- Not verified by me: signer, versionCode, permissions, engine exports of the AAB/APK (the architect's recipe); the
  script's own gates passed (INTERNET present, 9/9 engine symbols per ABI, signed). I expect the permissions to include
  INTERNET, fine/coarse location, CAMERA, ACCESS_NETWORK_STATE (+ the app's own DYNAMIC_RECEIVER… permission).
- No Gradle/Kotlin daemon is running from my builds (checked after the APK build).

## Mac
- **Cause of the failed DMG:** `tools/build-macos.sh` signs with a hard-coded entitlements heredoc that step 1 never
  updated. **Fix (`771f89b`):** `com.apple.security.device.camera` and `com.apple.security.network.server` added to it.
- **New gate** in `build-macos.sh`, after the signature check: reads the signed app's entitlements (`codesign -d
  --entitlements - --xml`) and requires them to equal `app/macos/Runner/Release.entitlements`' keys and values
  (ignoring any value containing `$(`), plus exactly the three signing-only identity keys the script adds
  (`application-identifier`, `developer.team-identifier`, `ubiquity-kvstore-identifier`); anything else fails the
  build. Interpretation note: a literal "keys must be identical" would always fail because of those three, so I
  allow exactly those. I checked the logic against the OLD signed app before rebuilding: it would have reported
  camera and network.server missing. On the rebuilt app: "gate: signed entitlements match Release.entitlements (6 keys
  + 3 signing-only)".
- Rebuilt and notarized: app "accepted / Notarized Developer ID", DMG notarized and stapled by `notarize-macos.sh`
  (its first run stopped at "refusing to overwrite" the old DMG, after notarizing the app; I moved the old DMG aside and
  re-ran it; the app was submitted to Apple's notary twice). Not launched, not installed, not published.

## Not done / for the architect
TestFlight, `mac-45`/`mac-latest.json`, Play Console, any Shorebird patch, the Mac launch check, and verification of
the AAB/APK/DMG are yours. The pre-existing `Gradle` daemons from other windows, if any, are not mine.
