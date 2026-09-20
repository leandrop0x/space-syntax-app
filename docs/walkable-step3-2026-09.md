# Walkable network — step 3 report: the app

Branch `walkable`, review baseline `0fff558` (step 2d accepted, merged from Dropbox `main` @ `38bbf88`), this stop `3fe3d41`.

## What I did

Read brief §14 and re-read §2's "Study identity" and "App" sections, then threaded `graphVariant`/`excludeShadowFootways` through every carrier class, fixed study identity everywhere it is computed, built the pin-screen control, the badges and variant-aware text, the Run-as-variant re-run path, the Regions top-up button, and the cleanup-map marks — in that order, since items 4 and 5 both depend on item 1's plumbing being complete first.

### 1. `StudyParams.graphVariant`/`excludeShadowFootways` through all nine files

`cloud_sync.dart`, `move_pin.dart`, `pipeline.dart`, `rerun.dart`, `pin_screen.dart`, `pipeline_screen.dart`, `studies_screen.dart`, `study_store.dart`, `transfer.dart` — all nine now carry both fields end to end: `cfgJson` sends `graph_variant`/`exclude_shadow_footways`; `meta.json` records both from `saveStudy` and the start manifest (absent reads as vehicular / shadow-exclude on, so every study saved before this step reads exactly as it always ran).

`core/ss-ffi/src/lib.rs`'s `parse_cfg` gained the `exclude_shadow_footways` read (`graph_variant`/`include_private_roads` already existed) — the one permitted core change, six lines, nothing else in `core/`.

Auditing this surfaced two pre-existing gaps that would have broken a walkable study silently once these fields existed with real defaults:

- **`rerun.dart`'s `recomputeAll` and `addRadii`** built their delta `StudyParams` without `graphVariant` at all. "Recompute all" on a walkable study would have silently reset it to vehicular; "Add radii" would have rebuilt the delta session as vehicular too, either failing the fingerprint check or, worse, computing the wrong network. Fixed by reading `meta['graph_variant']`/`meta['exclude_shadow_footways']` the same way `includePrivate` already was. This is what item 5's "prove a walkable study can add a radius" actually depends on — [walkable_add_radii_test.dart](../app/test/walkable_add_radii_test.dart) is that proof, through the real engine.
- **`transfer.dart`'s `importFile`** derived the destination folder from `studyIdOf(lat, lon)` with no variant. Importing a pedestrian study bundle at a pin that already had a vehicular study would have landed in, and overwritten, the vehicular study's own `engine_out.json`/`results.bin`/`meta.json` — a real data-loss bug, not a hypothetical one. Fixed by reading `graph_variant` from the bundle's own `meta.json` before computing the id.

### 2. Study identity

`studyIdFor(lat, lon, [graphVariant])` in `study_store.dart` is the one generator (`studyIdOf` in `pipeline.dart` is a thin alias); vehicular ids are unchanged, a walkable id gets a `_ped` suffix. Every site the brief named was audited and fixed: `move_pin.dart:119`, `pipeline.dart`'s two `loadEdits` sites, `transfer.dart:175`ish (`importFile`), `study_store.dart:24` and its `id.split('_')` stub parser (now recognises a 3-part `_ped` id the same way it recognises a 2-part vehicular one), `pin_screen.dart`'s `_checkInterrupted` (now scoped by variant, so an interrupted vehicular run at a pin is never offered — or discarded — when setting up a walkable one at the same pin), and `results_screen.dart`'s three `studyIdOf` call sites (frames' study dir, share-bundle label, atlas study id) — all now pass the study's own `res.graphVariant`.

Coexistence is proven at the data layer in [walkable_identity_test.dart](../app/test/walkable_identity_test.dart): a vehicular and a walkable study at the same coordinates list as two separate `StudyEntry`s, in two separate folders, including while both are still interrupted.

**cloud_sync and a device on build ≤39.** I read both sides: the Dart `pull()`/`syncStudies` and the native filter in `app/ios/Runner/AppDelegate.swift` (read only — off-limits to edit this step). The native `"get"` handler filters keys by `k.hasPrefix("study:")` before ever handing them to Dart; that prefix is fixed regardless of anything the new build's Dart code does, which rules out the fix I considered first — giving a pedestrian entry its own key prefix so an old device would never see it. Since old Dart code's own `k.substring('study:'.length)` has no re-check, and `syncStudies`'s inbound loop creates `Directory('$docs/studies/$id')` directly from that id string rather than re-deriving it, a synced `study:14.5_121.0_ped` key lands in the CORRECT folder even on build ≤39 — it does not crash, and it is not silently filed as a vehicular record. What an old device *does* get wrong: its own Library listing is folder-driven, so it correctly shows the synced `_ped` folder, but if the analyst taps it, old code's own `studyIdOf(lat, lon)` (two-part only, unaware of variant) computes a *different*, vehicular directory — so tapping "Continue" on a synced walkable pin quietly starts a brand-new *vehicular* study at the same coordinates rather than opening the pedestrian one. Confusing, but not destructive: the `_ped` folder is never touched or overwritten. A real fix needs the sync protocol itself versioned (e.g. old code checking for an id suffix it does not understand and refusing to act on it), which cannot be done by changing only the new build's Dart code — it needs every device's app updated. I did not implement a workaround beyond making the new build's own handling fully correct; this is a known limit, not a guess.

### 3. Pin screen

A two-way control beside "Include private roads" — "Streets for vehicles" / "Everything walkable" — reusing the existing `_chip` pill rather than introducing a new widget style, with one sentence under it naming what each holds. Under walkable, a switch "Treat footways that shadow a street as its sidewalk" (on by default, matching the engine's own default). When the pin sits inside a complete region whose manifest has `squares: 0`, a walkable study gets a plain warning: "This region was downloaded before squares were included - update it on the Regions page for plazas to appear as through spaces." Confirmed with `flutter analyze` clean and covered by [walkable_screens_test.dart](../app/test/walkable_screens_test.dart).

### 4. Badge, hard-coded strings, components_kept, export naming, REPRODUCE.txt

- A "WALKABLE" badge on the Library card (grid and list) and on the results screen's own title, all reading `StudyEntry.graphVariant`/`StudyResults.graphVariant` — never re-derived from the payload.
- The two hard-coded `"vehicular graph"` strings (results_screen.dart, the wide sidebar footer and the phone detail sheet) now read `res.isPedestrian`.
- The legend gained a "walkable network" line, shown only for a pedestrian study.
- `components_kept > 1` (already computed by the engine, read by the app for the first time this step) shows "N separate walkable areas — each piece a walker never leaves the others to cross between" in the cleaning sheet.
- Export/bundle file names already carry the variant for free, because the study id itself does (`_ped`) and every export path is built from that id — `exportLabel`, the atlas filename, and the transfer zip's label all inherit it without further changes.
- `REPRODUCE.txt` now names the graph variant and the shadow-footway switch, and its `ss-cli run` command carries `--variant pedestrian`/`--no-shadow-footways` when they apply — both flags already existed in `ss-cli` (an earlier engine step added them; my working notes going into this step said they did not, which was stale — I re-checked the actual source before writing this rather than trust that note).
- `export_share.dart`'s `_checkExportIsThisStudy` compared the pin only; a vehicular and a walkable study at the same pin would have passed each other's guard. It now also compares `manifest.json`'s `graph_variant` against the study's own.

**One thing I did NOT source from the payload, on purpose.** "Results header, legend, atlas and sheet footers read the payload's variant" — I did not literally parse a `variant` key out of `engine_out.json`/`results.bin` for this. The full JSON payload does carry `"variant"` at its top level, but the fast `results.bin` sidecar's trailer does not (only `ss-ffi`'s config-parsing was in scope this step; extending the sidecar's own format was not, and `results.bin` is the path a finished study almost always opens through — the JSON fallback is rare). So `StudyResults` carries `graphVariant` as a field the caller supplies from `meta.json`/`StudyParams` (falling back to the payload's own key only when nothing else is available), never re-derived from the sidecar. This is correct in every case I found, including the fast path, and does not risk silently reading "vehicular" for a walkable study opened from its sidecar.

### 5. Re-run sheet: "Run as walkable/vehicular network…"

Added to both places item 5 named: the results screen's re-run sheet and the Library's long-press → Re-run… sheet. Same pin, radii and private setting, name suffixed `(walkable)`/`(vehicular)`, a sibling study — the original is never touched (`rerun.dart`'s new `RunAsVariant` request / `runAsVariant` function, both proven by the fixed `addRadii`/`recomputeAll` above). Move pin and Recompute keep the variant they were set up with.

Since `handleRerun` for this request returns the SIBLING's results, not the study the sheet was opened from, both call sites open a *new* results screen for the sibling rather than replacing `res` in place — replacing it in place would have left `_studyDir` (a `late final`), the re-run/move-pin closures and the frames all still pointing at the ORIGINAL study while the screen showed the sibling's data. On the new sibling's screen, `onReRun` is correctly rebound to its own study directory (add/remove/recompute, and running back the other way again, all work); `onMovePin`/`onPrepareRoute` are **not** carried over, because those closures were bound by the caller to the original study specifically, and reusing them would move or route-trace the wrong study. This is a real, if narrow, "what I did not do" — see below.

### 6. Regions card: "Update squares"

A teal "Update squares" button appears on a complete region with `squares: 0`, calling `topUpSquares` through the same `_resuming`/`RegionProgress` machinery a resumed download already uses (no new progress-bar plumbing needed), with a plain success/failure snackbar. The card's badge slot now also reads "SQUARES" (green) or "NO SQUARES" (amber) for a complete region, alongside the existing RESUMING/NO MANIFEST/INCOMPLETE badges.

Adding this button to the existing `Row` overflowed a phone-width card once "Update squares" and "New study here" both showed (caught by [walkable_screens_test.dart](../app/test/walkable_screens_test.dart), not by eye) — fixed by making the leading button group an `Expanded(Wrap(...))` instead of a `Row` + `Spacer`, so it drops to a second line rather than clipping. This was a genuine layout bug my own addition introduced, not a pre-existing one.

### 7. Cleanup map marks

R-AREA kinds (`square_entry_joined`, `square_opened`, `square_entry_unjoined`, `square_open_failed`, `relation_square_unchainable`) now have their own colours (teal for a joined/opened square, red for one the rules could not resolve — distinct from every vehicular cleaning colour), their own shapes (a closed square, an open-sided square, a squared-off gap, a crossed-out square, a warning triangle), and their own legend lines in `atlas_pdf.dart`. There is no separate on-screen cleanup map in this app (confirmed again this step: `inspector_screen.dart` recomputes junction/dead-end dots from geometry and never reads `cleaning_marks.json`) — the atlas PDF is the one place these marks are drawn, so that is where this item lives.

**Sidewalk/shadow exclusions could not be drawn distinctly, and this is a real engineering limit, not a shortcut.** I traced `graph.rs`'s shadow-footway exclusion (`Selection::ExcludedShadowFootway`) end to end: it is counted — `CleaningSummary.shadow_footways_excluded_len_m`/`shadow_footways_excluded_ways` — but it is never logged as a `LogRow` with a position (`r.at`), the mechanism every other mark in this section depends on. There is no per-way position to draw. Adding one is a `core/ss-core` change, off-limits this step (only `ss-ffi`'s config parsing was permitted in `core/`). Instead, I surfaced the existing aggregate in the results screen's "Network cleanup" sheet, next to "Private network excluded", for a pedestrian study whose shadow exclusion is nonzero: "Footways excluded as sidewalk (shadowing a street) — N ways, X.X km." This makes the fact visible; it does not put it on the map, because the data to put on the map does not exist yet.

## Tests

All new, none touching `core/`:

- [walkable_identity_test.dart](../app/test/walkable_identity_test.dart) — `studyIdFor`/`studyIdOf` round-trip including `split('_')`, meta defaults (absent = vehicular / shadow-exclude on), a saved study's own variant reading back, coexistence of a vehicular and a walkable study (complete and interrupted) at one pin, and `StudyParams.cfgJson`'s two new keys.
- [walkable_transfer_test.dart](../app/test/walkable_transfer_test.dart) — `SharedPin` round-trip (new fields, version bump, and a pre-existing vehicular pin's safe default), and `writeStudyTransfer`/`importFile` proving both variants at one pin import into two folders without either overwriting the other's `engine_out.json`.
- [walkable_add_radii_test.dart](../app/test/walkable_add_radii_test.dart) — end to end through the real engine (mirrors the existing `add_radii_test.dart` harness): a pedestrian study's `addRadii` result matches a one-shot pedestrian run of the same radius union, field for field, and its `graphVariant` survives the round trip.
- [walkable_screens_test.dart](../app/test/walkable_screens_test.dart) — the pin-screen control (default vehicular, switching reveals the shadow switch, the squares-missing region warning), the Library's WALKABLE badge, and the Regions card's three button states (offers Update squares / already topped up / incomplete offers Resume instead).

## Gate

- `flutter analyze`'s own last line: `No issues found! (ran in 1.0s)`.
- `flutter test`, 3 runs: all pass, **89 passed / 7 pre-existing skips** each time (was 70/7 at step 2d's own last report on this branch; the difference is this step's four new test files plus tests added upstream between then and now — nothing pre-existing regressed).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines** (untouched — `core/ss-core` was never in scope this step).
- `core/ss-ffi/src/lib.rs` diff against the pre-step commit: 6 lines, exactly the `exclude_shadow_footways` read in `parse_cfg`, nothing else.
- **Vehicular byte-identity, both files**, `ss-cli` built from this branch vs. a fresh `git worktree` of Dropbox `main` @ `38bbf88` (the pre-existing, engine-work-not-yet-merged baseline every step has compared against): `ss-cli` does not even depend on `ss-ffi` (only `ss-core`, untouched), so this is confirmatory rather than a surprise —

| file | segments | csv/geojson/dxf/summary | cleaning_log.csv (sorted) | cleaning_marks.json (JSON-sorted) |
|---|---|---|---|---|
| singapore.json | 74,655 (both) | byte-identical | 400/400 rows, identical | 3/3 marks, identical |
| barcelona.json | 4,398 (both) | byte-identical | 24/24 rows, identical | 3/3 marks, identical |

`manifest.json` differs from `main`'s in schema (extra `CleaningSummary`/`Params` fields — `components_kept`, `squares_*`, `shadow_footways_excluded_*`, `exclude_shadow_footways`, and so on) — expected and unrelated to this step: `main` predates all of steps 0–2d's engine work, which has never been merged back to it (per "the engine work is closed", not "merged"). Every prior step's own byte-identity table reports the same four columns for the same reason; I checked the actual manifest diff by eye rather than assume it was clean.

## What I did NOT do

- Did not source `StudyResults.graphVariant` from the engine payload itself in the common case — see item 4 above. It is always supplied by the caller from `meta.json`/`StudyParams`, which is correct everywhere I traced, but is a deliberate design choice worth the architect's eyes rather than a silent one.
- Did not carry `onMovePin`/`onPrepareRoute` over to a "Run as variant" sibling's results screen (item 5) — see above. Add/remove/recompute radii and running back the other way work fully on the sibling; moving its pin or tracing a route on it from that screen do not, and are simply absent rather than wired to the wrong study.
- Did not fix the cloud_sync build ≤39 confusion described under item 2 — it needs the sync protocol itself versioned across every device, not a change to this build's Dart code alone. Documented, not guessed at.
- Did not draw sidewalk/shadow exclusions on the cleanup map (item 7) — the engine records no position for them; surfaced as an aggregate in the cleaning sheet instead. A `core/ss-core` change would be needed to do more, and that was off-limits this step.
- Did not touch `pubspec.yaml`, `ios/`, `macos/`, `android/`, `tools/build-*`, or anything under `core/ss-core` — confirmed by `git diff --stat` against the pre-step commit.
- Did not open or drive the app; every check above is `flutter analyze`/`flutter test`/`cargo`/`ss-cli`/`cmp`, per the brief's own instruction for this step.

Branch pushed: `walkable`.
