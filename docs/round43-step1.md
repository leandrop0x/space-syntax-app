# Round 43 — step 1 (report)

Coder window, 8 October 2026. Branch `round43`; `main` pushed and merged in first.
Seven items: the brief's four, and items 5–7 from the architect's step-A review.
`analyze.rs`, `pubspec.yaml`/`.lock` and `tools/architect/*` untouched (checked
with `git diff main --stat`). Nothing built for a device, installed, uploaded or
published; no emulator. Every heavy command ran at `taskpolicy -b`.

## What changed

1. **Cleanup marks in a fixed order.** `ss_core::export::sort_marks` sorts by
   latitude, longitude, kind, rule, note; the CLI (`cleaning_marks.json`) and the
   FFI clean stage (the `marks` the app writes) both use it.
2. **The pin screen's estimate knows the motorway switch.** `isMotorwayLike` in
   `device_budget.dart` mirrors `is_motorway_like`; `keptWayStats`,
   `keptWayLengthMeters` and `estimateSegmentsForStudy` take `excludeMotorways`
   (vehicular only, like the engine); the pin screen passes it and re-estimates
   when the switch is toggled. **Only the counted-from-the-map-on-disk path
   changes**; with no map on disk the figure is still the density guess, which
   has no way-by-way detail to subtract from.
3. **The cleanup report names what the switch left out.** Engine: when the
   switch is on, the build records the km it removed and the ten longest roads
   by name (name, else ref), and — separately — the km on ways with neither
   (`motorways_excluded_len_m`, `_top`, `_unnamed_len_m` in the cleaning
   summary). I first let "unnamed road" rank among the names; on Singapore it
   came out largest (211 km) and meant nothing, so it is now one line of its
   own. App: the *Network cleanup* sheet shows "Motorways, expressways, tollways
   left out — N km", the named roads beneath, then "ways with no name or ref".
   The new fields are skipped when empty, so with the switch off nothing is
   written that was not written before.
4. **A street with no NAIN value is neutral grey** (`0xFF8C8C8C`), not the
   lowest colour: on the screen map, the printed atlas's map pages and the
   picture export. The legend (screen, atlas, picture) gets one more row — grey
   swatch, "no value", its count — only when there are any. The seven classes
   and ranges are unchanged (the valued streets are classed exactly as before;
   a test checks the ranges equal those of the valued streets alone). The
   buffer's no-value streets are the same grey, faded. **Scope: NAIN only**
   (`measureHasNoValueClass`); a missing NACH/NC/TD value (a street never run as
   an origin under sampling) keeps the colour it had. Say if you want that
   widened.
5. **"0 km" on the study card.** `studies_screen.dart` (grid card and list row)
   uses `areaWords`: "500 m", "1.2 km".
6. **Right words per platform.** `memoryStopWords` (device_budget.dart): macOS /
   iOS / **Android will probably stop the run** / generic. `locationSettingsPath`
   (location.dart): iPhone words unchanged; Android "Settings > Apps >
   SpaceSyntaxApp > Permissions > Location."; Mac "System Settings > Privacy &
   Security > Location Services > SpaceSyntaxApp."
7. `app/android/.gitignore`: `/.kotlin/`.

**Noticed, not changed:** the cleanup sheet's footer says "Bundle exported to
Files > SpaceSyntaxApp > export_latest" on every platform — an iPhone path on
Android too. And `tools/architect/vehicular_proof.sh` is unchanged: I did not
add `cleaning_marks.json` to it (the reviewer can compare it as a set; the
byte-equality check between two runs is in this report's table).

## The proofs (against a fresh build of `main`'s `core/`)

`ss-cli` built from `git archive main core` and from this branch (final commit's
engine), then, for each case, main once and the branch twice. Singapore and
Barcelona (136 relation squares) vehicular, study 1200 m, radii 400/800;
Venice and Barcelona walkable, same.

| case | every file except marks and log: main = branch | branch run 1 = run 2 | marks equal as a set | marks byte-identical run 1 / run 2 | sorted log: main = branch |
|---|---|---|---|---|---|
| Singapore vehicular | IDENTICAL | IDENTICAL | yes (399) | **yes** | yes |
| Barcelona vehicular | IDENTICAL | IDENTICAL | yes (23) | **yes** | yes |
| Venice walkable | IDENTICAL | IDENTICAL | yes (713) | **yes** | yes |
| Barcelona walkable | IDENTICAL | IDENTICAL | yes (1,778) | **yes** | yes |

"Every file" = results CSV, GeoJSON, DXF, summary CSV and **manifest.json** (which
carries the cleaning summary — the report's numbers). With the switch off the
report is therefore byte-identical to `main`'s.
`vehicular_proof.sh` (REF = the fresh main build): Singapore and Barcelona
IDENTICAL, sorted cleaning logs `d38f22b4fa` / `c5752db791` both sides.

**Honest note on the cleaning log.** It is *not* byte-identical between two runs
(row order — hash-map iteration, as `vehicular_proof.sh`'s header says of
`main` too; Barcelona vehicular happened to match). I did not change the log
(the brief asked only for the marks), so I compared it sorted, as the proof
script does. I did not re-demonstrate main varying run to run this step.

**Switch on** (`--no-motorways`, vehicular): every file except `manifest.json`
is identical to main's; the manifest differs only by the three added
`cleaning_summary` keys (nothing changed, nothing removed). Marks as a set equal
to main's. Reports: Barcelona 17.9 km left out — Ronda Litoral 12.9 km, B-10
1.8 km, "21" 0.3 km, unnamed ways 3.0 km; Singapore 719.5 km — Pan-Island
Expressway 87.2, Ayer Rajah 54.4, Central 34.0, Tampines 33.6, East Coast
Parkway 31.3, Seletar 29.7, Bukit Timah 24.9, Kallang–Paya Lebar 23.3, Kranji
15.9, Lebuhraya Pasir Gudang 14.3 (inside the 20 km fetch, Johor side), unnamed
ways 211.1 km. (Not checked against a map; read from the tags.)

## Tests

New: Rust `motorway_switch_matches_the_shared_case_list` (osm.rs) and
`motorway_switch_is_reported_by_name` (lib.rs); app `motorway_estimate_test.dart`
(23), `cleanup_report_motorway_test.dart` (2), `no_value_nain_test.dart` (5),
`platform_words_test.dart` (3). **Item 2's "same list through both"**:
`tools/fixtures/motorway_tag_cases.json` (20 tag combinations with the expected
"motorway-like", "kept switch off", "kept switch on") is read by the Rust test
and the Dart test; both must give those answers.
`sheet_test.dart` (existing) changed in one line: its legend-parity expectation
now passes the no-value count, as the picture's legend does.

**Not tested by a test:** the printed atlas's own map painter drawing the grey
(`atlas_pdf.dart`): its code is the same three-pass shape as the picture
export's, which *is* drawn in a test, and `flutter analyze` is clean; a printed
page with a no-value NAIN street has not been looked at. The screen painter's
grey pass is likewise unlooked-at on a device (no device in this step).

## The gate (`tools/architect/gate_wt.sh`, background priority)

- `flutter analyze`: no issues.
- `cargo test --release`: **88 + 13 native, 88 + 13 on `x86_64-apple-darwin`**
  (was 86 + 13).
- App suite (`flutter test --ignore-timeouts`): **318 passed, 7 skipped** —
  **but run 1 of the gate FAILED** on one test,
  `motorway_switch_test.dart › end to end through the real engine › toll=yes
  leaves those ways out when on, and changes nothing when off` (the gate keeps
  only the last line, so I do not have the failure message). Runs 2 and 3 of the
  same gate passed; I then ran that file alone (all 21 passed) and the whole
  suite **three more times, all passed** — five clean runs in a row. I could not
  reproduce it and **do not know its cause**; the test drives the real engine
  and uses the same engine library as the later runs. Treat it as an unexplained
  one-off until it recurs; the architect's own run of the gate is the check.

## Handoff state
Committed and pushed on `round43`. No background job is running.
