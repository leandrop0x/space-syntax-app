# Round 46a — step 1 report (coder, 17 Oct 2026)

Branch `round46a` in `~/dev/ssa-round46a`, from `main` at `162a807` (pushed first). Dart only.

## What changed
1. **Merged `flake-motorway-test`** (`09717af`): clean merge (`837eb7c`). Touches `engine.dart`, `pipeline.dart`, new
   `test/release_ordering_test.dart`, `docs/flake-motorway-test.md`.
2. **Nearby receiver idle timeout** (`app/lib/nearby.dart`, `receiveNearby`): new parameter
   `Duration idleTimeout = const Duration(seconds: 60)`. The timer starts when the response headers are in and is
   reset on every chunk. On expiry the subscription is cancelled, the partial file is deleted and a `NearbyException`
   ("The other device stopped sending, so nothing was kept. Try again.") is thrown. The timer is cancelled right after
   the body finishes and again in `finally`, so none is left running after success, failure or Cancel. Cancel, size,
   hash and redirect checks are unchanged.
   Two new tests in `test/nearby_test.dart` (loopback): a server that sends 300 bytes then goes silent (300 ms
   timeout) fails with that message and no file is left; a slow steady sender (10 chunks, 100 ms apart, 800 ms timeout,
   total about 1 s) completes byte-identical.
3. **Overture Maps credit removed** from `app/lib/screens/credits_screen.dart` (the entry only; `grep Overture` in
   `app/lib` and `app/test` now finds nothing).

Commit of items 2–3: `95fd4b8`.

## Gate
- `git diff --stat main -- core app/android app/ios app/macos app/pubspec.yaml app/pubspec.lock app/assets`: **empty**.
  `git status` clean after all runs (pubspec.lock untouched).
- `flutter analyze` (3.47.1): **No issues found.**
- App suite under **Shorebird Flutter 3.47.7** (`~/.shorebird/bin/cache/flutter/5bef02a1…/bin/flutter`, confirmed 3.47.7
  by `--version`), `taskpolicy -b flutter test --ignore-timeouts`, one at a time: **3 of 3 green**, each
  374 passed, 7 skipped (wall time 5:42, 10:06, 18:14: the machine was busy; not a product effect).
- Suite once under `~/dev/flutter` **3.47.1**: green, 374 passed, 7 skipped (13:49).
- `DRY_RUN=1 tools/patch-android.sh 1.0.0+45`:
  `(in app/) /Users/lrplocalai/.shorebird/bin/shorebird patch android --release-version 1.0.0+45 --track staging`.
  Nothing ran.

## Stall finding ("study bundle → importFile" frozen once under load, 16 Oct)
No cause proven; I did not reproduce it (no stall in four full runs, though runs took up to 18 min under load).
What the code shows: the test builds its bundle with a 3 MB `List.generate` plus a 200 000-element JSON, zips it,
then hashes and imports it, all CPU work on one isolate; on efficiency cores or in a crowded machine this can pass the
default 30 s test timeout, and `--ignore-timeouts` exists for that. The earlier log shows every unfinished test as
"did not complete" only because the session stopped the run. The receiver had no idle timeout, so a real silent
sender could hold it forever, but loopback to a local sender that is alive does not hit that. Best guess: slowness
under load, not a hang; the new idle timeout does not change that test (it uses the default 60 s). Assertions untouched.

## Not done / not checked
Nothing built, patched, installed or uploaded. No device check of the receiver timeout.
