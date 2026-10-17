# Build 46 — builds report (coder, 17 Oct 2026)

All built from git HEAD **2aec5b3** (main, version 1.0.0+46) in the Dropbox tree; `git status` clean before and after;
`git diff --stat 89f5c0e HEAD -- app core` = app/pubspec.yaml only. One at a time, `taskpolicy -b`. Nothing uploaded.
Paths are under `~/Dropbox/LRP48GBMiniWorking/space-syntax-app/`.

| Artifact | Path | Bytes | sha256 |
|---|---|---|---|
| iOS IPA (Flutter 3.47.1) | app/build/ios/ipa/SpaceSyntaxApp.ipa | 28,644,255 | 72f947bf25115f7db04cd97269bc5ed75cdc14747fdd38f48b069ba3940c57fb |
| Mac DMG (notarized, stapled) | app/build/macos/SpaceSyntaxApp-46.dmg | 30,819,208 | 2127eb4a89a84643294decea4ee119dfc82edfb4a9ffd8e4616dbb22ea503c52 |
| Play bundle AAB | app/build/app/outputs/bundle/release/app-release.aab (copy: ~/dev/build46-artifacts/app-release.aab) | 74,255,438 | c2576ecabd80206b1a7bbd4714ea93d7de1622ff5a242fb89a4c47be322737e9 |
| Test APK | app/build/app/outputs/flutter-apk/app-release.apk | 88,422,334 | dfd1b121e428dc1d65273303858278c803d6416c165b4f791cf9962162f9a7da |

- **iOS:** `tools/build-ios.sh`: Rust tests, export gate 9/9, version gate pubspec 46 = archive 46 = ipa 46.
- **Mac:** `tools/notarize-macos.sh` (builds via build-macos.sh, signs, notarizes, staples app and DMG). Both accepted by
  Gatekeeper ("Notarized Developer ID"). The script's output tail I kept did not show the entitlements-gate lines, but it
  exited 0; I checked the signed app myself: CFBundleVersion 46; entitlements include app-sandbox, device.camera,
  network.client, network.server, user-selected read-write, location.
- **Android:** `FLUTTER_PIN=3.47.7 tools/build-android.sh play` → **Shorebird "Published Release 1.0.0+46"**
  (`shorebird release android --artifact aab --flutter-version 3.47.7 --no-confirm`). Script verify: INTERNET present,
  libss_ffi.so for arm64-v8a / armeabi-v7a / x86_64, "signed with the upload key". AAB is 74.3 MB (build 45 was ~71M by
  the script's rounding; not otherwise compared). I did not run the full permission/versionCode check on the AAB
  (architect's job); the manifest edit is in the merged code.
- **Test APK:** plain `tools/build-android.sh` (no argument); same verify, contains all three ABIs. 837 s Gradle.
- After Android: no Gradle or Kotlin daemon left (pgrep empty).
- Build logs: ~/dev/ios46.log is empty (output went to the task file), ~/dev/and46.log, ~/dev/apk46.log.
