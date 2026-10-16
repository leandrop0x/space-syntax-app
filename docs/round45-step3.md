# Round 45, step 3 — Shorebird (over-the-air Dart patches, Android only)

Branch `round45`, `main` merged in first (b3cb57d brief). Coder: Sonnet 5.5.
**Not run, by instruction:** `shorebird release`, `shorebird patch`, any `flutter build`,
`tools/build-android.sh`. Run: `shorebird doctor -v`, `shorebird init`, `--help` pages,
`shorebird flutter versions list`, and the new scripts' `DRY_RUN=1` mode (prints only).
I never read `~/Library/Application Support/shorebird/credentials.json` or `keys/`.

## 1. The Flutter-version question
- Shorebird 1.6.128 bundles **Flutter 3.47.7** (engine `4b936a0c…`); `~/dev/flutter` is **3.47.1**.
  Same minor line (3.47), six patch releases apart.
- **The mismatch can be removed:** `shorebird release android` has `--flutter-version`, and
  `shorebird flutter versions list` shows **3.47.1 is available** (3.47.0–3.47.7 all are).
  Releases are therefore built with `--flutter-version 3.47.1` — the same Flutter our app
  suite runs under — and a patch is always built with the release's own Flutter version.
  So what Shorebird ships is what we tested; there is no 3.47.7 build of our app.
  `tools/build-android.sh` reads the pin from `~/dev/flutter/bin/flutter --version`, so it
  follows `~/dev/flutter` if that is ever upgraded (and refuses if it cannot read it).
- Because of that I did **not** run the app suite under 3.47.7 (the brief asks for it only if
  the versions differ in what we build with). If you want it anyway, it is one command, but
  `flutter test` under another Flutter can rewrite `pubspec.lock`/plugin registrants, so I
  would do it in a throwaway checkout. Say so and I will.
- Unverified: that Shorebird's patched 3.47.1 engine behaves identically to stock 3.47.1 —
  that is Shorebird's claim, and it is what the staging test on a phone is for.

## 2. `shorebird init` — what changed
- **`app/shorebird.yaml` (new):** `app_id: 3a629488-8b23-4086-ad1d-08400b733f6b` (public, not
  a secret); `auto_update` left at its default **true** (the line stays commented out).
- **`app/pubspec.yaml`:** one line, `- shorebird.yaml` under `flutter: assets:`. No version
  bump, no dependency.
- **`init` also "fixed" `macos/Runner/Release.entitlements`** by adding
  `com.apple.security.cs.allow-unsigned-executable-memory` (a hardened-runtime exception that
  Shorebird's doctor wants for its macOS/iOS JIT-less updater). **I reverted it**
  (`git checkout`): this step is Android-only and that exception would weaken the notarized
  Mac app. Worth knowing if `shorebird init` or `doctor` is ever run again — it will offer the
  same "fix". The committed Release.entitlements is exactly step 1's.
- The doctor's other checks all passed (INTERNET present; no legacy keepDebugSymbols;
  lock files tracked).

## 3. Changed files
- `app/shorebird.yaml` (new), `app/pubspec.yaml` (asset line).
- `tools/build-android.sh` — see below.
- `tools/patch-android.sh` (new, executable).
- `app/test/nearby_test.dart` — **my own earlier test was timing-fragile** (fixed 100/500 ms
  sleeps; it failed once under this machine's load in the gate's run 2: the timeout test saw the
  bundle not yet deleted). Replaced with a poll (`until`, up to 20 s) before the same
  assertions. No assertion weakened.

## 4. `tools/build-android.sh play`
`flutter build appbundle --release` → `shorebird release android --artifact aab
--flutter-version 3.47.1`. Same output path (`app/build/app/outputs/bundle/release/app-release.aab`),
same signing (Gradle reads the upload key via `key.properties`, which the script's existing
gate checks and I never read), same post-build gates (INTERNET, nine engine symbols per ABI,
jarsigner "signed"). Target ABIs: Shorebird's default is arm, arm64, x64 — the same three as
before. The test-APK paths (`(none)` and `all`) still run plain `flutter build apk --release`
and never touch Shorebird. The script now exports `GRADLE_OPTS=-Dorg.gradle.daemon=false`
itself; `taskpolicy -b` stays the caller's prefix as before (header comment says so).
`DRY_RUN=1` prints the commands and exits before anything runs. Dry-run output
(`DRY_RUN=1 tools/build-android.sh play`):
```
DRY RUN - nothing is run
== engine (arm64-v8a armeabi-v7a x86_64)   (in core/)
   ~/.cargo/bin/cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o <repo>/app/android/app/src/main/jniLibs build --release -p ss-ffi
== app   (in app/)
   ~/.shorebird/bin/shorebird release android --artifact aab --flutter-version 3.47.1
   output: app/build/app/outputs/bundle/release/app-release.aab
```
(`DRY_RUN=1 tools/build-android.sh` shows the unchanged `flutter build apk --release`.)
**`shorebird release --dry-run` exists but still compiles the whole app** (it only skips the
upload), so it is not a way to "show" the command without building; I did not use it.
**Note for build 45:** `shorebird release` uploads the release to Shorebird and the version
comes from `pubspec.yaml` (`1.0.0+45` after the bump); it cannot be repeated for the same
version number.

## 5. `tools/patch-android.sh`
`tools/patch-android.sh <release-version> [staging|stable]` → runs, in `app/`,
`shorebird patch android --release-version <v> --track <track>`; **default track `staging`**.
Refuses without a version, refuses anything not shaped `N.N.N+N` (so `latest` and a bare
`1.0.0` are rejected), refuses any track but staging/stable. It never passes
`--allow-native-diffs` or `--allow-asset-diffs`. `DRY_RUN=1` prints only. Dry runs:
```
$ DRY_RUN=1 tools/patch-android.sh 1.0.0+45
   (in app/)  ~/.shorebird/bin/shorebird patch android --release-version 1.0.0+45 --track staging
$ DRY_RUN=1 tools/patch-android.sh 1.0.0+45 stable
   (in app/)  ~/.shorebird/bin/shorebird patch android --release-version 1.0.0+45 --track stable
$ tools/patch-android.sh          -> usage message, exit 1
$ tools/patch-android.sh latest   -> "release version must look like 1.0.0+45", exit 1
```
**(verify) the staging track:** `shorebird patch android --help` documents `--track` ("the
track to publish the patch to", default `stable`) but does not list the track names. I believe
`staging` is a built-in track and `shorebird preview` can install it on a test phone, but I
could not check without publishing. First use of the script is the check; if `staging` is
refused it will fail, not fall through to stable (the script always passes `--track`).

## 6. What the updater contacts on the device (Data safety input) — **from recall, not measured**
`shorebird doctor` tests reachability of `api.shorebird.dev`, `console.shorebird.dev`,
`oauth2.googleapis.com`, `storage.googleapis.com`, `cdn.shorebird.cloud`; the first and the
last are, to my understanding, the two a phone talks to (patch check, patch download); the
rest are the CLI's. Per Shorebird's docs as I recall them, the check sends the app id, the
release version, the platform/arch and the current patch number — no account, no user data;
there is no analytics SDK in our app. **Verify by capturing the test phone's traffic on first
launch of the staging build before the Data safety form is filed.** The check runs in the
background at app launch (`auto_update: true`).

## 7. APK/AAB size
**Not measured** — no build was allowed. Shorebird replaces `libflutter.so` with its own engine
build and adds the updater (Rust, linked in); published figures I recall are on the order of a
few MB per ABI, but I have no measurement. The architect will see it on the build-45 AAB.

## 8. App code
Nothing visible changes and nothing was added to the app: with `auto_update: true`, Shorebird
downloads a patch in the background and applies it **on the next launch**. If you want an
"update ready — restart to apply" prompt, that needs `shorebird_code_push` (a new
dependency, with `auto_update: false` or in addition) — **proposed, not added.**

## 9. Limits to remember (Shorebird's, and ours)
Patches carry Dart code only. The Rust engine in `jniLibs`, permissions (including the camera
and network-state ones added this round), plugins and assets need a full Play release;
Shorebird refuses native/asset differences by default and the script never overrides that.
`pubspec.yaml`'s `shorebird.yaml` asset line is itself an asset in the build-45 release, so
it is part of the base and not a diff.

## Gate
- `flutter analyze`: **No issues found.** App suite, three full runs at `taskpolicy -b
  --ignore-timeouts`: **355 passed, 7 skipped, 0 failed**, runs 1/2/3 (20:26, 22:55, 15:53 min —
  the machine was busy). (An earlier gate attempt had run 2 fail on my nearby timeout test
  as described in §3; I fixed the test and re-ran the whole gate from scratch.)
- `git diff --stat main -- core`: empty. `cargo test` not run (no `core/` change).
- No Android build, so I started no Gradle daemon; one pre-existing `GradleDaemon` is still
  running that I did not start.
