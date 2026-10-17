# Build 46 — brief

**Written for the coding session that implements it.** Build 45 shipped 16–17 Oct; patch 46a (Android over-the-air:
motorway flake fix, Nearby 60 s idle timeout, Overture credit removed) is on Shorebird stable since 17 Oct
(`docs/round46a-brief.md`). **Owner, 17 Oct: "ok lets go"** to build 46: the same code on every platform, plus two
small changes. Target: **1.0.0+46** on iPhone/iPad (TestFlight), Mac (`mac-46`) and Android (Play, internal first).

**Rules that do not bend:**
- **Never compete with PlaceWright.** Every heavy command under `taskpolicy -b`, **one heavy job at a time**;
  Android/Gradle with `GRADLE_OPTS="-Dorg.gradle.daemon=false"`, and check no Gradle/Kotlin daemon is left after.
  `flutter test --ignore-timeouts`; never weaken a test.
- **No engine change.** `core/` is not touched.
- Work in `~/dev/ssa-round46` on branch `round46` (from `main`), never on `main`, never edit the Dropbox tree; never
  `git commit -a` (add by path). Work from `~/Dropbox/…` paths, never `/Volumes/…`.
- Never read, print or cat `keys/`, `key.properties`, keystores, Shorebird's or App Store Connect's credentials.
  No uploads, no publishing, no Play Console, no TestFlight, no `gh release`, no `shorebird patch`. Never drive the
  owner's app or devices. When instructions conflict, stop and ask; if a permission is denied, stop and say so.

## Step 1 — the two changes (Sonnet)

1. **Remove two unused Android permissions.** `google_sign_in_android` (Credential Manager) brings
   `USE_BIOMETRIC` and `USE_FINGERPRINT` into the merged manifest; the app never uses them. In
   `app/android/app/src/main/AndroidManifest.xml` add `xmlns:tools="http://schemas.android.com/tools"` to `<manifest>`
   and:
   ```xml
   <uses-permission android:name="android.permission.USE_BIOMETRIC" tools:node="remove" />
   <uses-permission android:name="android.permission.USE_FINGERPRINT" tools:node="remove" />
   ```
   **Proof:** one **debug** APK is allowed for this check only (`taskpolicy -b flutter build apk --debug`, no install):
   list its permissions (`aapt2 dump permissions` or `apkanalyzer manifest permissions`). Expected exactly: INTERNET,
   ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, CAMERA, ACCESS_NETWORK_STATE and the app's own
   `…DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` — nothing else. Report the list.
2. **Credits wording.** `app/lib/screens/credits_screen.dart`, the "This app's engine" entry, says *"A Rust
   implementation of tulip-1024 angular segment analysis…"*. The public `credits.md` says the engine is a **port**.
   Change the first sentence to: *"A port, in Rust, of depthmapX's tulip-1024 angular segment analysis (salalib,
   GPLv3) on OpenStreetMap road-centre lines."* Keep the rest of the entry as it is.

**Gate (owner accepted a lighter gate for this build, 17 Oct: the change is a manifest line and a sentence):**
- `git diff --stat main -- core app/ios app/macos app/pubspec.yaml app/pubspec.lock` **empty** (no version bump in
  this step).
- `flutter analyze` clean.
- App suite **once under Shorebird's Flutter 3.47.7** (Android's compiler) and **once under `~/dev/flutter` 3.47.1**
  (Apple's), one at a time.
- The permission list from the debug APK.

**Report** in `docs/round46-step1.md`. Commit by path, push `round46`, stop.

## Step 2 — the builds (same window, only after the architect's review AND the owner's yes on the change summary)

Merge `round46` into `main`, bump `1.0.0+45 → 1.0.0+46`, check `git status` clean and `app/`/`core/` equal the reviewed
commit, then build as at build 45 (`docs/round45-brief.md`, the build-45 sections):
- **iOS IPA** with `~/dev/flutter` 3.47.1.
- **Mac app + DMG**, notarized and stapled (`tools/build-macos.sh`; its entitlements gate must pass).
- **Android Play bundle** via `tools/build-android.sh play` (`shorebird release android`, Flutter 3.47.7; this
  creates Shorebird release **1.0.0+46** — covered by the owner's build yes; `--no-confirm` allowed for this run) and
  the **test APK**.
Report paths, sizes and sha256 in `docs/build-46-report.md`. Nothing uploaded. Stop.

## After (architect)

Verify each signed file (IPA: version, signer, purpose strings, 9 exports; DMG: notarized, stapled, entitlements incl.
camera + network.server, 9 exports per slice; AAB: versionCode 46, upload-key signer, the permission list above, 9
exports per ABI, Shorebird release exists). Mac launch check (announced). Each upload is its own yes, run by the
architect: TestFlight; `mac-46` + `mac-latest.json`; Play **internal testing first** — the owner then proves Drive
sign-in on his phone with the Play-installed 46 (the permissions are gone) before it goes to the closed test.

## Review — step 1 (architect, 17 Oct, `round46` at `89f5c0e`) — ACCEPTED

Re-run in `~/dev/ssa-r45-audit` at `89f5c0e`, background priority: the only native change is the manifest (1 file,
+6/−1); analyze clean; app suite **374 passed, 7 skipped** once under 3.47.7 and once under 3.47.1 (the lighter gate the
owner accepted); tree clean. Diff read: `xmlns:tools` plus the two `tools:node="remove"` lines; the Credits engine
sentence exactly as briefed. The debug-APK permission list is the expected six; the **release** merge is re-checked on
the AAB. Next: `docs/build-46-change-summary.md` to the owner.

## Build 46 — built, verified, shipped (architect, 17 Oct)

Owner, 17 Oct: *"Yes, go ahead with build 46 as in the change summary … No uploads."*, then *"push the uploads as well"*,
and for Play *"yes do it thru the browser"*. Merge `907553e`, version bump `2aec5b3` (main, pushed), by the architect
(the coder's permission check refuses merges in the shared tree). The coder built from `2aec5b3`.
- **IPA** 28,644,255 bytes, sha256 `72f947bf…57fb`: **PASSES** — 1.0.0 (46), Apple Distribution 34HB2Y7F9A, profile
  "SpaceSyntaxApp App Store", `get-task-allow` false, camera + local-network strings, 9 engine exports, no Google
  framework, no "Overture Maps", "A port, in Rust" present. **TestFlight: UPLOAD SUCCEEDED**, delivery `46173ed3-…`.
- **DMG** 30,819,208 bytes, sha256 `2127eb4a…3c52`: **PASSES** — DMG and app stapled, "Notarized Developer ID", build 46,
  entitlements sandbox/camera/network.client/network.server (no allow-unsigned), `libss_ffi.dylib` x86_64+arm64 with 9
  exports each, no Google framework, strings as above. **Launch check** (announced): 20 s from the read-only mount, quit
  cleanly, no crash report. **`mac-46` PUBLISHED**, Latest; `mac-latest.json` → 46. Fetched back: DMG sha256 equal,
  manifest byte-identical.
- **AAB** 74,255,438 bytes, sha256 `c2576eca…37e9`: **PASSES** — versionCode 46, signer = upload key (SHA-256
  `94:F1:01:11…`), permissions exactly INTERNET, fine/coarse location, CAMERA, ACCESS_NETWORK_STATE and the app's own
  receiver permission (**USE_BIOMETRIC / USE_FINGERPRINT gone**), 9 exports per ABI (arm64-v8a, armeabi-v7a, x86_64),
  `shorebird.yaml` inside; Shorebird release **1.0.0+46 android: active, Flutter 3.47.7**.
  **Play internal testing: 46 LIVE** (owner dragged the file; architect filled the release in Chrome): "Available to
  internal testers", released 17 Oct 3:21 PM; device support unchanged (12,378 phones, 6,795 tablets).
- **Not done:** the owner's Drive sign-in check on his phone with the Play-installed 46, then the closed test (its
  own step); TestFlight 46 processing status (check VALID).
- **Owner, 17 Oct:** *"I installed 46 from Play internal testing, turned on Sync pins with Google Drive, and sign-in
  worked. Send 46 to the closed test."* — **Drive sign-in proven without the biometric permissions.** Architect, in
  Chrome: internal 46 → Promote → "Closed testing - Alpha" (same notes), saved, Publishing overview → **sent for review**
  ("Changes in review", 46 (1.0.0) start full rollout; Google's quick checks up to 14 min, review typically ≤ 7 days).
