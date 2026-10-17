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
