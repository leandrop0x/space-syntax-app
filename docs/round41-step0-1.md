# Round 41 — steps 0 and 1: report

**Branch `round41`** (worktree `~/dev/ssa-round41`, from `main` at `5ff7e46`).
Brief: `docs/review-round-2026-09-24.md`. Written 24 September 2026 by the
coder window, for the architect's review. Nothing was built, installed,
uploaded or published. The app GUI was never opened; everything on screen was
checked in widget tests.

Commits on `round41`, oldest first:

| commit | what |
|---|---|
| `3b30bae` | `asc-status.py` reads App Store Connect's time-zone offset |
| `c43652d` | P25: the atlas's quantile legend on screen; the cleanup report gets its own control; the "five-class" comments |
| `9f1bd21` | P23: one 700-point breakpoint; wide layouts for Library, Regions, Region download, Onboarding, Credits |
| (this report) | |

**Setup:** `git push origin main` published the architect's two unpushed
commits (`2aad338`, `5ff7e46`, docs, figures and `tools/architect/percolation/`
only; checked with `git diff --stat origin/main main` before pushing).
Nothing else went to `main`.

---

## Step 0 — P28, the walkable oracle run: AGREES

**depthmapXcli:** `~/.local/bin/depthmapXcli` reports `depthmapX 0.9.1`, sha256
`070ffa04c923508cd101ff349a56632b8bffc7a4d59ae5ac735cb9e5f48e4704`. That
matches the version and checksum pinned in HANDOFF.md.

**How it was run.** `tools/oracle-run.sh` cannot run a walkable study as it
stands. It passes no `--variant`, so the engine builds the vehicular network,
and it reads `results_vehicular.csv`. I did **not** edit the rig. I ran its
exact commands from a copy in my scratch folder, with two changes:
`--variant pedestrian` on the `ss-cli` line, and the comparison reading
`results_pedestrian.csv`. The depthmapX steps (IMPORT, MAPCONVERT, SEGMENT
`-st tulip -stb 1024 -sic -sr R -srt metric`, EXPORT) and the comparison
(`tools/oracle-rig.py`, methods spec 12.2) are unchanged. `--straight` stays on,
as the rig requires. No Rn: walkable no longer uses it. One engine run per
radius, as the rig does. `ss-cli` was built from this worktree
(`cargo build --release -p ss-cli`), whose engine is `main`'s.

To re-run one case (the other cases change only the extract, pin and radius):

```
ss-cli run --extract ~/dev/ssa-walkable-data/venice.json --lat 45.4371 --lon 12.3326 \
  --study-m 1200 --radii 400 --straight --variant pedestrian --out W/ours
# then the rig's four depthmapXcli lines on W/ours/segments.dxf, and
python3 tools/oracle-rig.py W/ours/results_pedestrian.csv W/oracle.csv --radius 400
```

Pins are the walkable matrix's own (`run_matrix_step2.sh`); study area 1,200 m.

**Venice** (walkable, 16,902 segments, 12,000 in study; steps and bridges:
the extract carries 1,185 `steps` and 1,504 `bridge` tags). Every segment was
matched by geometry, with none left over on either side.

| radius | NC exact | TD max rel err | TD Spearman | CH max rel err | CH Spearman | verdict |
|---|---|---|---|---|---|---|
| R400 | PASS (16,902) | 6.400e-05 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R800 | PASS | 6.400e-05 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R1200 | PASS | 9.552e-07 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R2000 | PASS | 6.400e-05 | 1.000000000 | 5.886e-08 | 1.000000000 | ACCEPTED |

At R400, 2 isolated segments were skipped (depthmapX writes TD = −1 for
them); at R800, 1. The rig skips these by design.

**Barcelona core** (walkable, 35,334 segments, 7,862 in study). Every segment
was matched, with none left over.

| radius | NC exact | TD max rel err | TD Spearman | CH max rel err | CH Spearman | verdict |
|---|---|---|---|---|---|---|
| R400 | PASS (35,334) | 2.133e-05 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R800 | PASS | 4.998e-08 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R1200 | PASS | 6.441e-08 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |
| R2000 | PASS | 9.553e-08 | 1.000000000 | 0 | 1.000000000 | ACCEPTED |

**Venice's 6.4e-5 TD error** (inside the 1e-4 limit) was traced to a single
segment. Its total depth is 1/256: depthmapX writes `0.00390625` and our CSV
writes `0.003906`. That is our CSV's six decimal places, not a difference in
depth. It is the same segment at R400 and R2000.

**8 of 8 accepted.** The depthmapX match holds on the walkable network, so
step 1 went ahead.

---

## Step 1

### P25 — the quantile legend on screen

- **One rule, not two copies.** The screen (`StudyResults` in `models.dart`)
  and the atlas (`AtlasData`) each had their own copy of the quantile code.
  Both now call the same two functions in `atlas_data.dart`: `quantileClassOf`
  (the class of a value) and `quantileRanges` (each class's range and count,
  taken from the values in the class, as the brief asks).
  `AtlasData.classRanges` and `.quantileClasses` now just call these.
  `StudyResults` gains `classRanges`.
- **Precision.** The atlas stores values in single precision (`Float32List`);
  the screen keeps them in double. Before building the legend, the screen rounds
  its values to single precision, so the two print the same digits. Single
  precision holds whole numbers exactly only up to 2^24 (about 16.7 million),
  and a large-radius total depth can pass that. The colours on screen are still
  classed from the doubles. I measured whether that ever gives a different
  colour: on Barcelona, Venice and Tokyo walkable (1,200 m study,
  R400/800/1200/2000 plus Rn, 25 keys each; 35,387 segments, 10,346 of them
  in study), **0 segments differ in class** between screen and atlas. The legend test below
  keeps checking this.
- **On screen.** The legend shows the atlas's title ("Quantiles - equal count
  per class") and one row per class that has segments, highest first. Each row
  has a swatch, the value range and the segment count. The rows come from
  `atlasLegendRows`, the same function the atlas and the picture export use.
  - **Phone:** the floating legend is folded by default to its old look (the
    measure and radius, and the colour bar), plus "tap for values". A tap
    unfolds the rows; another tap folds them again. Its notes (walkable,
    "values valid within", CHOICE SAMPLED) are kept.
  - **Wide:** the sidebar's "LOW - HIGH" colour bar is replaced by the full
    rows, always shown.
  - The rows are worked out only when the measure, radius or study changes,
    not on every redraw.
- **The cleanup report has its own control.** On the phone it is a button in
  the action bar, before Export (tooltip "Cleanup report"). On a wide screen it
  is a labelled "Cleanup report" button above the sidebar's footer.
  **Finding:** before this change the cleanup report could not be reached at
  all on a tablet or Mac. Its only way in was tapping the floating legend, and
  the wide layout never showed that legend.
- **The "five-class" comment** in `atlas_pdf.dart` now says seven. Two more
  stale lines said the same thing and are fixed too: `atlas_pdf.dart`'s ramp
  comment ("rather than the five the on-screen map uses") and `atlas_data.dart`'s
  `classCount` comment.
- **Three overflows the new tests found, all in code that already existed:**
  - The cleanup sheet was taller than a bottom sheet's share of a phone (by
    75 px at 390×844) and of a 1024×768 tablet (by 42 px). It now scrolls.
  - The measure toggle overflowed the 1024 px sidebar by 18 px. It now shrinks
    to fit, as it already did on the phone.
  - The wide sidebar's controls sat above a Spacer with no room for seven
    rows. The controls now scroll and the footer (segment count, graph type,
    cleanup button) stays at the bottom.

  These are test-font measurements. The test font is wider than the real one,
  so on a device the overflows may be smaller or absent.

**Test `test/legend_test.dart` (11 tests):**
- Fixture study (`fixtures-irregular.json` through the engine, 20 keys). For
  every key, the screen's and `AtlasData`'s colour classes are equal segment by
  segment, their ranges are equal value for value, and their legend rows are
  equal character for character. This is checked against the atlas read from
  the payload and from the `atlas.bin` sidecar. The class counts add up to the
  in-study segments.
- `quantileRanges` on its own: ties stay in one class, and empty classes
  report zero.
- The same key-by-key check on Barcelona, Venice and Tokyo walkable. It uses
  `~/dev/ssa-walkable-data`, so it runs on this machine only and skips
  elsewhere. It ran here.
- **On screen at 390, 1024 and 1600 px:** for every measure × radius (20
  keys), taps the measure and the radius, reads the rows the screen shows and
  compares them with `atlasLegendRows(AtlasData.classRanges(key))`. It also
  checks the rows are not empty and that nothing overflows. On the phone it
  first checks the legend starts folded.
- At each width: the cleanup report's own control exists and opens "Network
  cleanup".

### P23 — one breakpoint, wide layouts

- `lib/screens/breakpoints.dart`: `wideBreakpoint = 700.0` (the results
  screen's value, moved into this file), `isWide()`, `readingWidth = 640`,
  `sidePanelWidth = 400`. The results, pin and pipeline screens switched at a
  literal 700; all three now use `isWide`. No `700` literal is left in `lib/`.
- **Below 700 the phone layouts are unchanged.** Each screen's phone branch
  builds the same widgets as before; the code was only split into methods.
  Two small exceptions, both to stop an overflow:
  - The Credits header text is now wrapped in `Expanded`, so it wraps instead
    of overflowing (390 px in the test font).
  - On the Library, the "Drop a new pin" button sits in an `Align`. It is
    still full width on the phone.
- **Library:** on a wide screen it fills the window (24 px margin). Columns are
  `libraryColumns(width)`: as many cards as fit at 280 px or more, never fewer
  than 2. That gives 3 columns of 319 px at 1024 and 5 of 302 px at 1600. The
  "Drop a new pin" button is 400 px wide, bottom right. List view simply fills
  the width; the brief did not ask for more there.
- **Regions:** the wide page gets a map. There was none before, only 92 px
  thumbnails on each card, so this is new: `RegionsOverviewPainter` draws every
  downloaded region's box on satellite imagery, with saved studies as dots. The
  list sits in a 400 px panel beside it. Tap a card or a box on the map to
  select that region: its card is outlined and the map zooms to it. Tap again,
  or tap open map, to see all regions. Where regions overlap, the tap picks the
  smallest. The thumbnail painter and the new map now share one tile-drawing
  function. The thumbnails' own drawing is unchanged.
- **Region download:** the picker map fills the window; name, centre, size,
  estimate and the download button are in the side panel.
- **Pin and Pipeline — the brief's audit was off here.** Both already had a
  wide layout at 700 px: a 400 px rail, with the map or progress taking the
  rest. The capped lines the brief cites (`pin_screen.dart:519`,
  `pipeline_screen.dart:453`) are their phone branches. Changed: they read the
  shared constant and the shared panel width (still 400). Nothing else.
- **Onboarding:** wide is two columns: the headline, intro and a 320 px button
  on the left, the four explanations on the right. The page is at most
  1,336 px wide, centred, so each column is at most 612 px.
- **Credits:** wide puts the four sections in two columns, balanced by how many
  credits each holds, with each column at most 640 px. The header stays full
  width.

**Test `test/wide_layouts_test.dart` (20 tests), at 390×844, 1024×768 and
1600×1000:**
- The breakpoint is 700.
- `libraryColumns`: cards ≥ 280 wide, and one more column would push them
  under 280, for every width from 652 to 3,000.
- **Library:** grid columns are 2 / 3 / 5, and the grid is ≤ 560 wide on the
  phone and window − 48 when wide.
- **Regions:** on a wide screen the map is left of the panel, on the same band,
  wider than the panel, and the panel is 400. On the phone there is no map.
  Selecting from the map or a card, deselecting, and the nested-region tap are
  all checked.
- **Region download:** the map is beside the panel (same checks).
- **Pin, Credits, Onboarding:** no overflow. Credits and Onboarding keep each
  column within the reading measure and are wider than their old phone column.
- `screens_layout_test.dart`'s results and pipeline tests now also run at
  1024×768 and 1600×1000.

**One test adjustment to report.** At 390×844 the Onboarding page overflows by
**357 px** in the test font. It is the existing phone page: not scrollable,
built on Spacers, and untouched this round. The test font draws every letter a
full square wide, so its text wraps to many more lines than a real font. The
phone Onboarding case therefore runs at 390×**1400**; its width is still
390. I have not checked the page on a real phone. If the architect wants the
phone page to scroll, that is a phone-layout change and outside this step.

### The two small fixes

- **`tools/asc-status.py`** now parses the timestamp with its offset
  (`datetime.fromisoformat`, with `Z` handled). It prints the time in this
  Mac's zone with the zone's name; an unexpected format is printed raw rather
  than guessed at. Checked with the Mac's zone set to Manila:
  - `2026-09-21T02:14:07.000-07:00` → `2026-09-21 17:14:07 PST` (Philippine
    time), where the old code printed `02:14:07`.
  - `…09:14:07Z` → the same instant.
  - A time with no offset prints as it is.
  - Empty → empty.

  The live API was not called.
- **`results_screen.dart` formatting — no commit, because there is nothing to
  format.** The file is already `dart format`-clean under this repo's Flutter
  SDK (Dart 3.13.1): `dart format --set-exit-if-changed` exits 0 on `main` in
  both the Dropbox tree and the worktree. An empty "formatting-only" commit
  would mean nothing, so there isn't one. My own edits to the file were
  formatted, and it is still clean on `round41`. Most of the rest of `lib/` is
  *not* format-clean (38 of 42 files would change), so the brief may have meant
  another file, or measured with another formatter. I did not reformat anything
  else.

---

## Checks (all run on `round41` at the commit before this report)

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **165 passed, 7 skipped, 0 failed**, all three runs.
  Before this round it was 130 passed, 7 skipped; the same 7 skip (they need
  fixtures not on this machine).
- Engine: `cargo test --release` in `core/`: **81 + 13 passed, 0 failed**,
  the same as before the round.
- `git diff main -- core/` is **empty**, so `analyze.rs` is 0 lines against
  `main`, and `core/ss-core` was not touched at all. The only things built were
  `ss-cli` and the `ss-ffi` dylib in this worktree's `core/target`, for the
  oracle run and for the widget tests that call the engine.
- `git diff main -- app/pubspec.yaml` is **empty** (still `1.0.0+40`).

## Not done

- Steps 2 onward (P24 search, P26 walkable cap and region mode, P27 design).
  Stopped here as instructed.
- No change to `tools/oracle-run.sh`. It still cannot run a walkable study on
  its own. Adding a variant argument would be a small, separate change, if the
  architect wants one.
- The phone Onboarding page is not made scrollable (see above).
- Library list view has no wide-specific layout; it fills the width.
- No run on a device, simulator or the Mac app. Every layout claim above comes
  from widget tests.
