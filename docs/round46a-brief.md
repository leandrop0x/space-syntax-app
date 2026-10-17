# Round 46a — brief: the first Shorebird patch (Android, Dart only)

**Written for the coding session that implements it.** Build 45 shipped on 16–17 October (record:
`docs/round45-brief.md`). Shorebird release **1.0.0+45** is active on Android (Flutter 3.47.7). **Owner, 17 Oct:**
*"start round 46a"*. This round's code goes to Android phones as an over-the-air **patch** on top of build 45.
iPhone, iPad and Mac get the same code at build 46.

**Rules that do not bend:**
- **Dart only.** A Shorebird patch cannot carry native changes. **No change** to `core/`, `app/android`,
  `app/ios`, `app/macos`, assets, plugins or `pubspec.yaml`/`pubspec.lock` (no new dependency, **no version bump**:
  the patch is built at 1.0.0+45). If a step seems to need one of those, stop and ask.
- **Never compete with PlaceWright.** Every heavy command runs under `taskpolicy -b`, **one heavy job at a time**
  (never two suites at once). `flutter test --ignore-timeouts` where only the slowdown fails a test; never weaken a test.
- Work in `~/dev/ssa-round46a` on branch `round46a` (from `main`), never on `main`, never edit the Dropbox tree.
  Never `git commit -a`; add files by path.
- Nothing is built for release, patched, installed, uploaded or published. **Never run `tools/patch-android.sh`**
  (the `DRY_RUN=1` form is fine) and never run `shorebird patch` or `shorebird release`: a patch is a publish, and the
  architect runs it with the owner's yes. Never drive the app GUI. Never touch `keys/`, `key.properties`, keystores
  or Shorebird's credentials file.
- When instructions conflict, stop and ask; if a permission is denied, stop and say so.

## Step 1 — the three changes (Sonnet)

1. **Merge the motorway flake fix.** `git merge flake-motorway-test` (`09717af`, accepted 17 Oct; review at the end
   of `docs/round45-brief.md`). It touches `app/lib/engine.dart`, `app/lib/pipeline.dart`, adds
   `app/test/release_ordering_test.dart` and `docs/flake-motorway-test.md`. It should merge cleanly; if not, stop.
2. **Nearby receiver idle timeout** (`app/lib/nearby.dart`, `receiveNearby`). Today it has a 10 s connect timeout
   and no idle timeout, so a sender that goes silent mid-transfer holds the receiver until the user taps Cancel.
   Add a parameter `Duration idleTimeout = const Duration(seconds: 60)`: if no bytes arrive for that long (from the
   response headers onward, reset on every chunk), cancel the subscription, delete the partial file, and throw
   `NearbyException` with a plain message, e.g. *"The other device stopped sending, so nothing was kept. Try
   again."* Cancel, the size, hash and redirect checks behave exactly as now. Make sure the timer is cancelled on
   every exit path (no timer left running after success, failure or Cancel).
   **Tests** (loopback, as in `nearby_test.dart`): a server that sends part of the file and then goes silent →
   with a short `idleTimeout` (e.g. 300 ms) the receiver fails with that message and the partial file is gone; a
   slow but steady sender (chunks spaced below the timeout) still completes byte-identical. Also look at why the
   loopback "study bundle → importFile" test stalled once under heavy load (round-45 note, 16 Oct): if you find a
   cause, report it; do not change that test's assertions.
3. **Remove the Overture Maps credit** from `app/lib/screens/credits_screen.dart` (the `Overture Maps Foundation`
   entry, ~l. 76). No app code uses Overture. Nothing else on that screen changes.

**Gate (report each):**
- `git diff --stat main -- core app/android app/ios app/macos app/pubspec.yaml app/pubspec.lock app/assets` is
  **empty**.
- `flutter analyze` clean.
- App suite **three times under Shorebird's Flutter 3.47.7** (`~/.shorebird/bin/cache/flutter/<rev>/bin/flutter`,
  or the path `shorebird doctor` gives; this is the Flutter the patch is compiled with), and **once under
  `~/dev/flutter` 3.47.1** (build 46's Apple apps). One run at a time, `taskpolicy -b`.
- `DRY_RUN=1 tools/patch-android.sh 1.0.0+45` output (staging track).

**Report** in `docs/round46a-step1.md`: what changed, the gate, the stall finding. Commit by path, push `round46a`,
stop.

## After step 1 (architect)

Review and re-run the gate in a separate checkout. Then a change summary for the owner
(`docs/patch-46a-change-summary.md`). With his yes: merge into `main`, check the tree equals the reviewed commit,
`taskpolicy -b tools/patch-android.sh 1.0.0+45` to **staging** (Shorebird refuses any native difference; never
override it), check on a test phone (owner's device or the emulator, announced) that the patch arrives and the
Credits screen has no Overture line, then promote to stable only on a second yes. Rollback:
`shorebird patches rollback` or the console. (The public `credits.md` in `ss-extracts` has no Overture line;
checked 17 Oct.)

## Review — step 1 (architect, 17 Oct, `round46a` at `4a6b555`) — ACCEPTED

Re-run in `~/dev/ssa-r45-audit` at `4a6b555`, background priority: native-folder diff vs main (`core`, `app/android`,
`app/ios`, `app/macos`, pubspec, lock, assets) **empty**; analyze clean; app suite **374 passed, 7 skipped** — three of
three under Shorebird's Flutter 3.47.7 (the patch's compiler) and once under 3.47.1; tree clean afterwards.
Read against the brief: the flake fix merged unchanged (`837eb7c`); the idle timer is armed after the headers, reset
per chunk, cancelled after the body and in `finally`, checked before the size check, and wipes the partial file; Cancel,
size, hash and redirect paths unchanged. Overture entry removed, nothing else on the Credits screen. The stall finding
(CPU-heavy test setup under load, not a hang) is plausible and unproven; no assertion changed.
Next: `docs/patch-46a-change-summary.md` to the owner.

## Patch 46a — on staging, checked (architect, 17 Oct; owner's yes: "merge round46a, patch to staging, check on the emulator. Not stable yet.")

- **Merged** `round46a` into `main` (`27ce104`; `app/` and `core/` equal the reviewed `4a6b555`; version 1.0.0+45) and
  pushed. (The coder's permission check refused the merge in the shared tree, so the architect ran it on the owner's yes.)
- **Patch:** `taskpolicy -b tools/patch-android.sh 1.0.0+45 staging` → **"Published Patch 1!"**, track **Staging**,
  arm32 901 KB / arm64 730 KB / x86_64 900 KB. No native or asset difference reported. No Gradle daemon left.
- **Emulator** (`ssa_test`, headless, background priority; the old build-43 test install was removed first because its
  signer differs): `shorebird preview --release-version 1.0.0+45 --track staging` installed versionCode 45. First launch:
  *"Patch 1 successfully downloaded. It will be launched when the app next restarts."* After a restart: successful
  launch, *"Patch 1 is already installed"*. **Credits → Data ends at Esri World Imagery; no Overture line**
  (`docs/patch-46a-credits-emulator.png`). Emulator shut down.
- **Not done:** promotion to **stable** (all Android users) — a second yes. Not checked on a real phone.
- Noted: Shorebird logs "No public key configured; skipping signature verification" (patch signing is optional; a
  possible hardening for later). The Credits screen's engine entry still says "A Rust implementation", while
  credits.md says "port"; align at build 46.
- **PROMOTED TO STABLE (owner's yes, 17 Oct: "Yes, promote patch 46a to stable for all Android users.")**
  `shorebird patches set-track --release-version 1.0.0+45 --patch-number 1 --track stable` → "Patch 1 on release 1.0.0+45 is
  now in channel stable!"; `patches list`: `726171 #1 track: stable`. Android phones on build 45 download it on their next
  launch and run it on the one after. Rollback: `shorebird patches rollback`. **Round 46a is complete.**
