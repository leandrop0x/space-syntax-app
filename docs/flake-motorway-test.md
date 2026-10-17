# The intermittent "no session: run load first" in motorway_switch_test (16 Oct 2026)

**Symptom.** `app/test/motorway_switch_test.dart`, "end to end through the real
engine toll=yes leaves those ways out…", failed about 1 full-suite run in 10 with
`engine: no session: run load first`, never when the file ran alone.

## Cause (proved)

It is **not** state shared between test files. `flutter test` starts one
`flutter_tester` process per file (observed with `lsof` during a full run: three
different pids each mapping `libss_ffi.dylib`), and the engine's `SESSION` is a
static inside that process's copy of the library. Two files cannot touch each
other's session.

It is a race **inside one process**, in the app's own `StudyRun`:

1. `StudyRun.runAll()` ends with `_releaseIfUnwatched()`, which — when no screen
   is attached, as in every test — calls `unawaited(_release())`.
2. `_release()` sets `_active = null` at once, then sends `ss_stage_free` on a
   fresh isolate (`Isolate.run`) and awaits it — but nobody awaits `_release()`.
3. The test's `StudyRun.releaseIdle()` (and the next `StudyRun.claim()`) look at
   `_active`, find it already null, and return immediately: they do not wait for
   that free.
4. The next run's `Load` then starts on yet another isolate. Isolate start-up
   order is not guaranteed; under a loaded full-suite run (14 test processes on
   14 cores) the stale free can start *after* `Load` has built the session and
   before `Cleanup`, which finds nothing: `no session: run load first`.

The `toll=yes` test makes three back-to-back runs (off, on, plain), so it gives
the race the most chances; it is the one that surfaced.

**Evidence.**
- A trace of every engine call in a normal run (temporary, reverted) shows the
  pair `ss_stage_free … ss_stage_free … ss_stage_load` after each run, the first
  being the un-awaited release, started only ~20 ms ahead of the claim's own.
- A probe reproducing exactly that call pattern against the real engine
  (stale free un-awaited, then the claim's free, `Load`, `Cleanup`), 150 loops,
  with 24 busy processes: **2 of 150 lost the session** (`no session`).
  Unloaded: 0 of 150. (Probe not committed; it was a 20-line scratch test.)

## Fix (app code, `core/` untouched)

`app/lib/pipeline.dart`: `StudyRun` remembers the free a release has sent
(`_engineFreeing`) and `claim()`, `releaseIdle()` and `_reactivate()` await it
before touching the engine. Frees chain, so overlapping releases are all waited
for. This is also a real (if rarely hit) defect in the app: a run started right
after another one finished could lose its Load.

`app/lib/engine.dart`: a `@visibleForTesting stageFreeDelay` (zero in
production) so a test can make the free start late, as load does.

**Regression test** `app/test/release_ordering_test.dart` (2 tests, deterministic:
it delays the free by 400 ms). Without the fix both fail
("nothing may still be on its way to empty the next run's session"); with it
both pass.

No assertion in `motorway_switch_test.dart` was changed, skipped or retried.

## Verification

17 Oct 2026, `~/dev/ssa-flake` (branch merged with main, app/ and core/ equal to f9d5cf4 apart from this fix),
`taskpolicy -b flutter test --ignore-timeouts`, 10 consecutive full runs, **10 of 10 green**
(372 passed, 7 skipped each; 350-721 s each; no stall in any run):
run 1-10: All tests passed.

Earlier, on 16 Oct, before the architect asked for a pause, runs while another suite and build were
using the machine stalled twice in files this fix does not touch (nearby_test.dart; then a stall
near add_radii_test.dart/legend_test.dart). Those were not investigated (queued separately by the
architect). A first version of the fix hung screens_layout_test.dart (a free created inside a
widget test's fake-async zone never completed); the free is now sent from the root zone.
