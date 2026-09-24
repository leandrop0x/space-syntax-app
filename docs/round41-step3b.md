# Round 41 — step 3b: report

**Branch `round41`**, from step 3 (`7992452`). Five items from the architect's
step-3 review. Written 24 September 2026 by the coder window. Nothing was
built, installed, uploaded or published; the app GUI was never opened;
`analyze.rs` is 0 lines against `main`; `pubspec.yaml` is unchanged.

| commit | item |
|---|---|
| `793786e` | 1: no test reads the owner's live app folder |
| `e023e60` | 2: square relations reach walkable pin studies built from regions |
| `e720af6` | 3: atlas / picture wording for region studies |
| `8b13c01` | 4 and 5: `ss-cli --region-box` without `--study-m`; the region dialog on cleaning time |

---

## 1. No test depends on the owner's live data

- **Copied once.** The Paris region's cells (30 `c*.json.gz` plus
  `region.json`, 25 MB) are now in `~/dev/ssa-walkable-data/paris_region/`.
  The copy used a 60-second guard in case the OS held the folder; it did not
  need it.
- **The Paris test.** It now copies those cells into a temporary region under
  the test's own folder, and skips with a message if the copy is absent. It
  passes in about 1 s.
- **Searched for the same pattern.** I looked for every test path containing
  `Library/Containers`, a hard-coded home path or `HOME`, and every test that
  uses `appDocs`:
  - The Paris test was the only one reading live app data.
  - Every test that uses the app's folders sets `containerRoot` to a
    temporary directory first.
  - `legend_test` and `walkable_estimator_test` read
    `~/dev/ssa-walkable-data`, the test data, not the app.
  - `atlas_la_test` only runs when `ATLAS_STUDY` is set. Its usage note
    suggested pointing that at the live container; it now says to point it at
    a copy, and why.

## 2. Squares reach walkable pin studies built from downloaded regions

**The bug.** Confirmed as the architect said. In fact there were three drops,
not two, all fixed:
- `regionCellsForBox` read nodes and ways only.
- `cellsToExtractJson` wrote nodes and ways only.
- `fetchMissingCells` (the gap-fill for the same pin study) also threw away
  the square relations its own tile query asks Overpass for, both from the
  study's map and from the cell it saves.

**The fix.** All three carry relations now, de-duplicated by id as
`writeRegionExtract` does. A map with **no** relations is written exactly as
before (no `relations` key), so every existing no-squares study map is
byte-for-byte what build 40 wrote. A test checks that.

**Not changed.** `downloadRegion` also discards the relations its tile query
returns. But it never marks a region as having squares: new regions show "NO
SQUARES" and offer "Update squares", which is where squares come from. So
that is consistent, and I left it. Keeping them there would be a small change
worth making later; it would need the manifest's squares flag set with it.

**Proof on Paris data.** The owner's Paris cells hold **no** square
relations: I counted 0 across all 30, and "Update squares" has never been run
on that region. So a before/after on them as they stand would be 0 and 0 and
prove nothing. I made a separate copy
(`~/dev/ssa-walkable-data/paris_squares_docs`) of the 4 cells a Châtelet pin
study needs (48.8589 N, 2.3470 E; R400/800; study 800 m; map 1.6 km). I
topped that copy up with the app's own `topUpSquares`: a real Overpass fetch,
public read-only OSM data, the same thing the app's button does. The owner's
region and app folder were not touched. The four cells gained 40, 57, 169 and
65 square relations.

The pin study's map was then built from those cells twice: by **`main`'s**
`regions.dart` (extracted from `main` with `git archive`) and by the
branch's. The same engine then ran both:

| | main's code (before) | this branch (after) |
|---|---|---|
| relations in the study's map | **0** | **326** (331 across the four cells; 5 squares straddle two cells, kept once) |
| nodes / ways | 415,048 / 117,388 | 415,048 / 117,388 |
| engine `squares_found` | 4,515 | **4,868** (+353; a relation can close into more than one ring) |
| relations the engine could not chain | 0 | 0 |
| squares opened (S4 star + spine) | 1,838 | 1,974 |
| entrances joined | 521 | 597 |
| walkable segments | 42,056 | **43,070** |
| relation-square rings named in the cleaning log | 0 | 197 (from 187 relations) |

The same two maps run **vehicular** are byte-identical: results, GeoJSON,
DXF, summary, and sorted log `f6579bddf3` in both. Vehicular studies ignore
squares, as they should.

**Vehicular byte identity.** `tools/architect/vehicular_proof.sh` from
`main`, with `REF=` a fresh build of `main`'s `core/` (`ce6c9d7`, whose
`core/` is unchanged since `8a6b226`):

```
reference ss-cli: …/scratchpad/mainsrc/core/target/release/ss-cli (Sep 24 17:23:40 2026)
singapore: results/geojson/dxf/summary IDENTICAL | sorted cleaning_log reference d38f22b4fa vs branch d38f22b4fa
barcelona: results/geojson/dxf/summary IDENTICAL | sorted cleaning_log reference c5752db791 vs branch c5752db791
```

(This change is Dart-only, so the engine proof is unchanged by construction.
The vehicular Châtelet run above is the check aimed at this change.)

**Tests** (`region_cells_test.dart`, 3 new):
- A fixture cell carrying a square relation, repeated in two cells: it
  reaches the study map once.
- A map without squares has exactly build 40's keys.
- A fetched gap cell keeps the squares its tile brought.

**Existing walkable studies built from downloaded regions need a re-run to
gain their squares.** Their maps were built without them. So do those built
on a gap cell fetched from Overpass. Nothing is re-run automatically.

## 3. Atlas and picture wording for region studies

- **Pin study: unchanged.** `atlasMapNote` and the cover's sentence stay as
  they were.
- **Region study:** the map-page note, the cover and the picture footer say
  the faded spectrum is "the band within R of the region's edge - part of
  each of those streets' catchment lies beyond the map", and mention no
  circle.
- **How it's wired.** New `atlasMapNoteFor(regionBandM)` and
  `atlasCoverFadeNote(regionBandM)` return the old text when there is no
  band. The atlas and `SheetSpec` receive `regionBandM` only for a region
  study (its largest radius).
- **Proof the pin text is unchanged:**
  - **A cross-tree comparison.** One payload was built from the fixture pin
    study. Then `main`'s code (`git archive main app`) and the branch's each
    built the atlas (uncompressed) and a picture footer from it. Every text
    string was compared: **2,269 lines, one difference**, the PDF's
    creation timestamp (`D:20260924092540Z` against `…092534Z`). The footer is
    identical.
  - **A committed test** (`atlas_wording_test.dart`, 3 tests). `main`'s
    sentences are frozen verbatim and must equal the pin output. Region
    wording is checked at 800 m, 2 km and 1.2 km. A built atlas prints
    "circle" for a pin study and not for a region.

## 4. `ss-cli --region-box` without `--study-m`

- **Now.** With `--region-box`, `--study-m` defaults to the largest radius,
  the value the app records for a region study (a region's in-study test
  never reads it). Checked: a region run without it gives 43,492 segments,
  31,249 in study.
- **A pin study** still requires `--study-m`, and now says so in plain words
  instead of a bare `expect` panic.
- **The step-3 report's command** is corrected to the one actually run
  (`--study-m 0` had been left out), with a note.

## 5. The region dialog and cleaning time

The dialog now says, before the run, in amber: the whole region's network is
cleaned first and that is not in the estimate; on a large region it is most
of the run; "the Paris region (about 220,000 streets) took about 11 minutes
to clean on a Mac, then about a minute to analyse. A phone takes longer." A
test checks it is shown.

I did **not** add a cleaning-time formula. One large measurement (Paris) is
too little to fit one to: Singapore's whole map (150,030 segments, 44.5 s end
to end) against Paris (219,101 segments, about 11 minutes of cleaning) shows
cleaning growing far faster than the street count, and I would be inventing
the curve. I also removed a line I had first drafted, "the run can be left and
continued": only the analysis saves progress, so an interrupted run cleans
again from the start.

## Checks

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **214 passed, 7 skipped, 0 failed**. That is step 3's
  208, plus 3 in `region_cells_test` and 3 in `atlas_wording_test`; the region
  dialog test gained its cleaning-note check.
- Engine: `cargo test --release` **84 + 13** native; `--target
  x86_64-apple-darwin` **84 + 13**.
- `analyze.rs`: 0 lines against `main`. `pubspec.yaml`: unchanged.
  `results_screen.dart`: still `dart format`-clean.
