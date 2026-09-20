# Walkable network — step 3b + step 4 report

Branch `walkable`, review baseline `11f90d5` (step 3 accepted, merged from Dropbox `main` @ `6d35e84`), this stop `dedd12f`.

## What I did

### 3b-1. iCloud: `studyw:` key space

Read the architect's correction carefully before touching anything: the coder's own step-3 analysis of the build-≤39 case was right about the mechanism, wrong about the conclusion. Both native sides (`ios/Runner/AppDelegate.swift:72`, `macos/Runner/MainFlutterWindow.swift:70`) filter Dart's `"get"` reads to keys with `hasPrefix("study:")` — a fixed native constant, unreachable from Dart. Adding a second accepted prefix there, rather than trying to work around it from the Dart side, is what actually solves it.

**The two native lines, the only native change allowed**, both changed identically:
```swift
if (k.hasPrefix("study:") || k.hasPrefix("studyw:")), let s = v as? String { out[k] = s }
```
Typechecked, not built: `xcrun swiftc -typecheck` against the real device SDKs — `iphoneos`/`arm64-apple-ios15.0` for the iOS file (with a two-line local stub for `GeneratedPluginRegistrant`, which only exists after `flutter build`/`pod install`; nothing about the change under test needed it) and `macosx`/`arm64-apple-macos12.0` (the project's own deployment target) for the Mac file, both against the real `Flutter`/`FlutterMacOS` frameworks in the local Flutter SDK cache. Both clean.

`cloud_sync.dart`: `CloudSync.push` now writes under `studyw:<id>` for a pedestrian study and `study:<id>` for vehicular (`_cloudKeyPrefix`); `CloudSync.pull` accepts either prefix and silently skips anything else (`_idFromCloudKey`) — a key under a scheme this build does not recognise is ignored, not guessed at. `syncStudies`'s own read/write path already goes through `CloudStudy.graphVariant`, so no further change was needed there.

Tests ([walkable_cloud_sync_test.dart](../app/test/walkable_cloud_sync_test.dart)), against a mocked platform channel: a walkable pin serialises under `studyw:`, a vehicular one under `study:`, both read back with their own id and variant, and an unrecognised prefix present in the mocked store is ignored rather than crashing the pull.

### 3b-2. Move pin and route tracing on a "Run as…" sibling's own screen

Step 3 deliberately left these unwired on the sibling `ResultsScreen` a "Run as walkable/vehicular network…" opens, since the caller's own `onMovePin`/`onPrepareRoute` closures are bound to the study the sheet was opened FROM. Fixed by building them fresh from the sibling's own `meta.json`, the same way `studies_screen.dart`'s `_openResults` already does for any study opened from the Library: `onPrepareRoute` constructs a `StudyParams` from the sibling's own radii/private-setting/variant; `onMovePin` is a new `_movePinFor(studyDir, lat, lon)` in `results_screen.dart` — the same dialog flow `studies_screen.dart`/`pipeline_screen.dart` each already carry their own copy of, parametrised to run over the sibling's directory rather than duplicating a fourth near-identical copy's worth of NEW logic beyond what the existing pattern already tolerates.

Proven end to end in [walkable_run_as_variant_test.dart](../app/test/walkable_run_as_variant_test.dart): tapping "Run as walkable network…" pushes a genuinely new `ResultsScreen` for the sibling (the original stays mounted underneath, Navigator's own `maintainState`, not replaced), and that new screen's OWN "Move pin…" opens its own dialog rather than doing nothing.

**Two real layout bugs found by this test, both fixed, neither specific to my own code — general disclosure:**
- The phone action bar (`_actionBar`) overflowed once every optional button was present at once (label, filter, route, depth, re-run) — a combination that already existed for any study opened from the Library with routing enabled, just never previously tested at phone width with all three callbacks set. Fixed: the button cluster scrolls horizontally instead of clipping.
- The re-run sheet's Column overflowed by a few pixels at some window heights once item 5's "Run as…" entry (added in step 3) brought it to six possible rows. Fixed: wrapped in `SingleChildScrollView`.
- The results-screen title Row (name + WALKABLE badge, added in step 3) could overflow when the sidebar's available width was unusually narrow — I could not fully pin down whether this was reachable by a real user (production's own sidebar has a 300 px floor) or only a two-`ResultsScreen`-mounted-at-once test artifact; rather than leave it open, I replaced the `Row` with a `Wrap` plus a bounded `ConstrainedBox` for the title text, which cannot overflow by construction regardless of cause.

### 4-1. Estimator: count from a map already on disk

`device_budget.dart` gained `estimateSegmentsForStudy`: when a downloaded region fully covers the fetch box, or the cached extract fits it (`regions.dart`'s `regionCellsForBox` / `acquire.dart`'s `sharedExtractFits`, both already existed), it sums the length of the ways the engine would KEEP — a simplified Dart mirror of `ss-core/src/osm.rs`'s `classify()` (the highway-tag whitelist and the private-road check; the area/indoor/sidewalk-subtype/shadow-footway refinements are left out, since they move a small fraction of the total length and this is a planning figure, not the engine's own selection) — and divides by a mean-segment-length constant calibrated from the run matrix:

| | singapore | barcelona | tokyo | venice | weighted mean |
|---|---|---|---|---|---|
| vehicular m/segment | 78.0 | 84.6 | 47.2 | 107.2 | **73.8** |
| pedestrian m/segment | 119.5 | 61.4 | 53.1 | 39.0 | **104.8** |

(ss-cli, study-m 1200, radii 400/800, the same four extracts used for every step's byte-identity check; kept-km computed by the same classifier the estimator uses, segment counts from each city's own `network:` log line.) Without a map on disk, the existing density guess is used, tripled for a walkable study (matches the run matrix's own vehicular→pedestrian segment-count ratios reasonably across all four cities), with a plain caveat sentence that a dense historic core can hold far more than even that.

**This does real file I/O** (a downloaded region can be tens of MB), so it never runs from `build()` or on every keystroke: `pin_screen.dart` schedules it on the same 450 ms debounce idea as the existing name suggestion, off the UI thread (`Isolate.run`), keyed on (pin, variant, private) so it only re-reads when one of those actually changed. The synchronous fallback (the density guess) is always available immediately, so the estimate box never blocks waiting for disk.

**One real isolate-safety bug caught by `navigation_test.dart`, not by my own new tests:** my first version wrote the `Isolate.run` closure inline inside the debounce `Timer`'s callback. Dart's closure-capture shares the surrounding method's context, so the isolate spawn tried to send the State's own `Timer` field along with it — unsendable, and `flutter test`'s `fake_async` harness caught it immediately (two existing tests failed with `ArgumentError: object is unsendable`) where a real device run might not have, if the Timer field happened not to be reachable the same way at runtime. Fixed the same way `pin_screen.dart`'s own pre-existing `_suggestFromCells` already does it: a top-level function, capturing nothing but its own parameters.

Tests ([walkable_estimator_test.dart](../app/test/walkable_estimator_test.dart)): the classifier on a small synthetic network (a kept residential way, a footway kept only for pedestrian, a private road excluded unless asked for, a square never counted as a line length); the no-map fallback and its ×3/caveat; a cached extract for this exact pin counted; a cached extract for a different pin correctly not used.

### 4-2. Docs

- `docs/user-guide.md` gained §2a "Which network?" — what each network holds, sidewalks (labelled and shadowing) and why they are removed, squares (drawn paths kept, entrances joined, voids opened and named, linkable by hand with the existing cleanup tools), islands (kept when large enough and within reach of the study), ferries and indoor routes out, private behind the existing switch, older studies staying vehicular, and the `studyw:` sync boundary.
- `docs/HANDOFF.md` §0a gained a 2026-09-21 entry (engine + app summary, gate, known limits, "not yet done: merge + build 40").
- `docs/punchlist.md`'s P21 moved from "DESIGNED, not started" to "DONE IN THE BRANCH 2026-09-21", with a closing paragraph on the app-side work.
- PDFs regenerated via `tools/md2pdf.py` for all three, plus `docs/HANDOFF.pdf` (kept in sync since every other doc here carries a paired PDF).

### 4-3. `docs/build-40-change-summary.md`

Written for the owner's own review, per the instruction: what changes (the two-way network choice and everything it touches), what does NOT change (vehicular numbers byte-identical, `analyze.rs` untouched, older studies unaffected), what must be rebuilt (engine libraries for iOS and Mac; the two Swift lines; Android stays behind this round, not part of the current shipping pipeline), the ship-gate list (checked items for what is done, open items for merge/rebuild/device-build/click-through/owner sign-off), and the known limits from step 3's report plus this stop's own. This document does not authorise cutting build 40 — it is the account the standing rule asks for before that decision.

## Gate

- `flutter analyze`'s own last line: `No issues found! (ran in 1.1s)`.
- `flutter test`, 3 runs: all pass, **101 passed / 7 pre-existing skips** each time (was 89/7 at step 3's own report; +5 test files this stop — cloud_sync, run-as-variant wiring, and the estimator — accounting for the difference along with the tests already added since).
- `git diff 11f90d5 -- core/ss-core/src/analyze.rs`: **0 lines** (`core/ss-core` was not touched at all this stop — `analyze.rs`'s own diff is necessarily 0 as a result).
- `core/` diff against the step-3 commit: **0 files** — no core change of any kind this stop, ss-ffi included.
- **Vehicular byte-identity holds by construction**: `ss-cli` depends only on `ss-core` (unchanged since step 2d), and this stop touched no file `ss-cli`'s own binary depends on — not re-verified by a fresh `ss-cli` run this stop, since nothing that could affect it changed.
- `pubspec.yaml`, `ios/`, `android/`, `tools/build-*` untouched; `ios/Runner/AppDelegate.swift` and `macos/Runner/MainFlutterWindow.swift` changed by exactly the one permitted line each (shown above), typechecked, never built.

## One disclosure: `results_screen.dart`'s diff is much larger than the change

While fixing the re-run sheet's overflow I ran `dart format` on this file to
clean up the indentation my own edit left behind, not realising the file's
existing formatting predated the project's current `dart format` settings —
it reformatted the WHOLE file (~3,000 line diff) rather than just the block I
touched. I could not cleanly revert just that pass without a git command this
session's own safety rules correctly refuse (discarding uncommitted work),
so the commit carries it. `dart format` is a pure formatter — it never
changes what code does, only whitespace and line-wrapping — and `flutter
analyze`/`flutter test` both stayed clean through it, so I am confident
nothing behavioural rides along with the noise. Flagging it plainly rather
than letting a much bigger diff than expected speak for itself.

## What I did NOT do

- Did not build or run the app on a device or simulator, per the standing instruction for this branch of work — the two Swift lines are typechecked only.
- Did not re-run the vehicular byte-identity check against a fresh `ss-cli` build this stop, since no file it depends on changed (see Gate above) — the check from step 3's own report still applies unchanged.
- Did not extend `results.bin`'s trailer to carry the graph variant, or give the engine a positioned log entry for sidewalk/shadow exclusions — both are `core/ss-core`/`ss-ffi` changes and were out of scope for a stop that touched no core file beyond the two Swift lines; both are named as known limits in the change summary for the owner's own view.
- Did not merge `walkable` into `main` or cut build 40 — that is the explicit next step after the owner's review of `docs/build-40-change-summary.md`, not authorised by writing it.
- Did not calibrate the estimator's pedestrian mean-segment-length figure against a fifth city beyond the four already in the run matrix; the per-city spread (39-120 m) is real and reported plainly rather than smoothed over.

Branch pushed: `walkable`.
