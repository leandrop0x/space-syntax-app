# Build 44 record

Built 15 Oct 2026 by the coder window (SS Builder 44) from `~/Dropbox/LRP48GBMiniWorking/space-syntax-app`, branch `main`,
every build at `taskpolicy -b`; Android with `GRADLE_OPTS="-Dorg.gradle.daemon=false"`. Nothing uploaded, nothing
launched, no emulator. No artifact was rebuilt after the first build.

## Commits
- `main` built at `d916a1d` (version bump `1.0.0+43 -> 1.0.0+44`), pushed to origin.
- Merged `round43` (`a721dde`) into `main`; architect notes `b1febdb` pushed first.
- `core/ss-core/src/analyze.rs`: 0 lines of diff against build-43 commit `863a003`.

## Artifacts (paths relative to the repo; sizes in bytes)
| Artifact | Path | Size | sha256 |
|---|---|---|---|
| iOS IPA | app/build/ios/ipa/SpaceSyntaxApp.ipa | 28329907 | 275a40d93febbb6d55b4f06906bb3011f2b520bd7dc3e8f136958c7f11c72eee |
| Mac DMG (notarized, stapled) | app/build/macos/SpaceSyntaxApp-44.dmg | 30362166 | f2e206811fa3b7ac527a72fde688b9f0e9ceca50d1c985c4b14c3ecc7aef6c5d |
| Android Play bundle | app/build/app/outputs/bundle/release/app-release.aab | 68006729 | 661050ecc83e9eedfcdaf4f3a6c1557fc74c616535e761e2ab66bc3eee21fc0b |
| Android test APK | app/build/app/outputs/flutter-apk/app-release.apk | 70214752 | 23e54b206b9ed4fe5f7e79f08ec88dc9f72f3721088268cb1d3776d46ac378c5 |

Mac app: `app/build/macos/Build/Products/Release/SpaceSyntaxApp.app` (notarized, stapled).
DMG notarization submission id `93f27753-0539-4edc-a870-14d81873e7a3` (Accepted).

## Android signer (AAB and APK, same certificate)
Subject: CN=Leandro Nicholas R. Poco, O=Consilio Operazioni Inc., L=Metro Manila, C=PH
SHA-256 fingerprint: `94:F1:01:11:DD:2B:85:F8:82:50:07:70:BD:D8:8E:35:48:E6:BF:68:B5:14:A6:89:5E:F0:B6:F3:CE:ED:C4:97`
(keytool on the AAB; apksigner on the APK gives the same digest). It is NOT the retired `000af073…6b3e` key.

## Gate lines printed by the scripts (filtered from the full logs)

### tools/build-ios.sh
```
1:=== 1/5  Rust tests ===
53:test tests::gate_severs_network ... ok
108:=== 2/5  Rust -> iOS static libs ===
117:=== 3/5  Ship gate, part 1: source vs linker export list ===
119:  exported in Release.xcconfig  : 9
120:  OK: 9/9
122:=== 4/5  Flutter release archive ===
127:Xcode archive done.                                         170.3s
128:✓ Built build/ios/archive/Runner.xcarchive (189.5MB)
131:    • Version Number: 1.0.0
149:=== 5/5  Ship gate, part 2: symbols in the shipped binary ===
159:  exported from Runner: 9 (need 9)
160:  OK: 9/9  -- gate passed
162:=== 6/6  Version gate: what shipped must be what pubspec says ===
163:  pubspec: 44   archive: 44
164:  ipa: 44
165:  OK: archive and IPA both report 44
```

### tools/notarize-macos.sh
```
1:=== 1/6  build + sign (tools/build-macos.sh) ===
52:test tests::gate_severs_network ... ok
159:test tests::gate_severs_network ... ok
220:   gate (arm64): 9/9
221:   gate (x86_64): 9/9
275:   gate: signing cert 99E98A81300EAC1A159F5B4F55E974722D0D3619 is in the embedded profile
284:   codesign --verify --strict: OK
286:   SpaceSyntaxApp.app build 44 ready, universal (arm64 + x86_64): app/build/macos/Build/Products/Release/SpaceSyntaxApp.app
287:   (a signature passing this gate has not been proven to LAUNCH — that
288:    needs an actual install + open + log show check; see HANDOFF §0a)
289:   notarizing build 44
291:=== 2/6  notarize the app ===
304:=== 3/6  staple + verify the app ===
310:/Users/lrplocalai/Dropbox/LRP48GBMiniWorking/space-syntax-app/app/build/macos/Build/Products/Release/SpaceSyntaxApp.app: accepted
314:=== 4/6  build the DMG ===
318:=== 5/6  notarize + staple the DMG ===
335:/Users/lrplocalai/Dropbox/LRP48GBMiniWorking/space-syntax-app/app/build/macos/SpaceSyntaxApp-44.dmg: accepted
339:=== 6/6  done ===
340:   build 44 ready: /Users/lrplocalai/Dropbox/LRP48GBMiniWorking/space-syntax-app/app/build/macos/SpaceSyntaxApp-44.dmg
```

### tools/build-android.sh play
```
15:   gate arm64-v8a: 9/9
16:   gate armeabi-v7a: 9/9
17:   gate x86_64: 9/9
80:   INTERNET permission present
87:   signed with the upload key
```

### tools/build-android.sh
```
5:   gate arm64-v8a: 9/9
68:   INTERNET permission present
```

## Notes / misses
- No gate failed. The iOS script prints "9/9" for the export list and "archive 44 / ipa 44".
- The APK script's engine gate printed only arm64-v8a (9/9), but the APK contains libss_ffi.so for all three ABIs.
- Gradle daemon check: after the Play-bundle build one Gradle 8.2 daemon (pid 18165, started 11:09, parent pid 1)
  and its Kotlin daemon remain. They started before my Android build (11:33, Gradle 9.3.1) and are not from it,
  so I did NOT stop them (probably PlaceWright's). The architect or owner should decide.
- Mac app was not launched (rule). Architect to run the build-43 verification recipe on these exact files.
