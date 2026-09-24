# Round 41 — step 3c: report (P31, NAIN follows the paper)

**Branch `round41`**, from step 3b (`db93ff8`). Brief: "OWNER'S RULING, 24 Sep
— NAIN follows the paper (P31) — step 3c", in `docs/review-round-2026-09-24.md`
on `main`. That file is in the local `main` (`df78d90`) but is not yet pushed
to `origin/main`; I read it with `git show main:…` and did not merge it into
`round41`. Written 24 September 2026 by the coder window. Nothing was built,
installed, uploaded or published; the GUI was never opened; `pubspec.yaml` is
unchanged.

| commit | what |
|---|---|
| `1ef10ac` | engine: `nain()` (the one permitted `analyze.rs` change) and the exports |
| `00576b5` | app: existing studies updated from their own NC and TD; the formula named |
| `c66339a` | rig, methods spec §8.2, user guide, build-41 change summary |
| (this report) | |

---

## 1. `analyze.rs`: `nain()` only

**What the engine gave a segment that reaches nothing, before this change.**
I read it from real output rather than assume. A segment with TD ≤ 0 got an
ordinary number, not "no value":

| NC, TD | NAIN before (NC^1.2/(TD+2)) | what it is |
|---|---|---|
| 1, 0 | **0.5** | an isolated segment (NACH 0) |
| 2, 0 | **1.148698** | reaches one other segment at zero angular depth (a straight continuation) |

How many at R400: Singapore vehicular 628 (624 with NC 1, 4 with NC 2),
Singapore walkable 305 (300 + 5), Barcelona vehicular 13 (4 in study),
Barcelona walkable 2, Venice walkable 1. At R2000 and Rn on Barcelona: none.

**The ruling's premise didn't hold.** It asked to keep "the same *no value*
meaning", but there was none to keep. Under the paper's formula all of these
would divide by zero. I stopped and asked. **The owner chose "no value"**,
over zero or keeping the old number:
- `nain()` returns NaN when TD ≤ 0.
- The exports write NaN as an empty CSV cell and `null` in GeoJSON.
- The app treats it as missing: left out of the legend's ranges, and drawn in
  the lowest colour as missing values already are.
- `NAIN_mt` follows the same rule. `NAIN_tk` keeps its number.

**The diff against `main`:** `nain()`'s doc comment, its body, and its unit
test (the new formula at NC 10 / TD 5, plus no value at TD 0 for NC 1 and
NC 2). Nothing else in `analyze.rs`: 14 lines added, 5 removed.

## 2. Exports

- **CSV:** per radius, `NC, TD, CH, NACH, NAIN, NAIN_tk, NAIN_mt`.
- **GeoJSON:** the same NAIN properties.
- **The two alternatives:**
  - `NAIN_tk` = NC^1.2/(TD+2): the same expression the old `nain()` had,
    now in `export.rs`.
  - `NAIN_mt` = NC^1.2/TD.
- **`summary_stats.csv`:** the NAIN mean and max skip segments with no value.
- **The manifest** gains `nain_formula`: `NAIN`, `source`, `NAIN_tk`,
  `NAIN_mt`.
- **The app's own payload and `results.bin`** carry NAIN only. The screen,
  legend and atlas show NAIN only; the screen's parser would otherwise treat
  the alternatives as extra measures.

## 3. The proof, against a fresh build of `main`

- **Reference:** `main`'s `core/` (`df78d90`; `core/` is unchanged since
  `8a6b226`) extracted with `git archive` and built in my scratch folder,
  against the branch's `ss-cli`.
- **Runs:** study 1,200 m, R400/800. Rn included for both vehicular cases and
  Barcelona walkable.
- **Singapore walkable without Rn.** Its Rn run on `main` was still going
  after about 10 minutes and I stopped it; walkable studies no longer use Rn,
  and the ruling does not ask for it.
- **How NAIN is checked:** the paper's formula applied to **main's own NC and
  TD**. TD is printed to six decimals, and is snapped to its exact 1/256 value
  (see §4 for why that is exact), then printed as the engine prints it.

| case | rows | non-NAIN CSV columns differing | NAIN ≠ (NC+2)^1.2/TD on main's NC, TD | no value | NAIN_tk ≠ main's NAIN | NAIN_mt wrong |
|---|---|---|---|---|---|---|
| Singapore vehicular (R400, R800, Rn) | 74,655 | **0** | **0** of 223,965 | 708 | **0** | 0 |
| Singapore walkable (R400, R800) | 122,745 | **0** | **0** of 245,490 | 334 | **0** | 0 |
| Barcelona vehicular (R400, R800, Rn) | 4,398 | **0** | **0** of 13,194 | 17 | **0** | 0 |
| Barcelona walkable (R400, R800, Rn) | 11,027 | **0** | **0** of 33,081 | 2 | **0** | 0 |

And in every one of the four:
- **GeoJSON:** geometry and every non-NAIN property identical. NAIN (rounded
  to 1e-6, as the engine writes it) equals the formula for every value.
  `NAIN_tk` equals main's NAIN for every value.
- **DXF:** byte-identical.
- **`summary_stats.csv`:** radius, segment count, mean and max NACH
  identical. Mean and max NAIN change, as they should.
- **Sorted cleaning log:** identical.
- **`manifest.json`:** only `nain_formula` added; every other key identical.

**"Bit for bit" for `NAIN_tk`:** equal as exported, in every CSV cell and
every GeoJSON value. It is also the identical Rust expression the old
`nain()` evaluated.

**The oracle rig with the declared formula** (§6):
- Venice R800 walkable: 16,901 NAIN values, max relative error 1.694e-6,
  0 no-value mismatches, **ACCEPTED**.
- Barcelona R400 vehicular: 20,638 values, 8.512e-7, 0 mismatches,
  **ACCEPTED**.
- NC, TD and CH are as before on both.

## 4. Existing studies

- **The stamp.** `meta.json` records `nain_formula` on every run: at start and
  on save. A study without it was computed with NC^1.2/(TD+2).
- **The update.** The first time an old study is opened from the Library, a
  brief "Updating NAIN to the paper's formula - no re-run" appears. It
  rewrites NAIN in `results.bin` and `engine_out.json` from the study's own
  NC and TD (through `writeMergedStudy`, the same writer Add radii uses),
  stamps `meta.json` (with `nain_updated_from`), and rebuilds the atlas and
  thumbnail sidecars. No engine run, no network.
- **Why it can be exact.** Stored TD is rounded to six decimals, but the
  engine's TD is always a whole number of 1/256 steps (tulip 1024 gives 513
  angular bins and a depth scale of 256; `segment.rs`, `analyze.rs`). The
  rounding error, at most 5×10⁻⁷, is far inside half a step, so the stored
  value snaps back to the exact one.

**Measured, not assumed** (`nain_update_test.dart`):
1. Run the study through the app's own pipeline (the paper's NAIN, exact).
2. Make it look like a build-40 study: the old formula in the NAIN column,
   no stamp.
3. Update it.
4. Compare every NAIN with the fresh run:

| study | NAIN values | no value | differing from the fresh run | worst relative difference without the snap |
|---|---|---|---|---|
| fixture (R100/250/400 + Rn) | 240 | 0 | **0** | 0 |
| Barcelona walkable (R400–R2000) | 44,106 | 2 | **0** | 4.354e-7 |
| Venice walkable (R400/800) | 14,016 | 2 | **0** | 1.262e-7 |
| Barcelona vehicular (R400/800) | 8,779 | 17 | **0** | 7.111e-6 |

**The largest difference is 0: the update equals a fresh run bit for bit.**
Without the snap it would have been up to 7.1e-6 (relative). NACH, CH, TD
and NC are untouched, and a second update does nothing.

**Add radii never merges two formulas.** It updates the study first (the same
update), and refuses if that isn't possible; the added radii are computed by
the paper's engine. Tested: a study saved as build 40 would, with R200
added, has the paper's NAIN on all three radii, old and new.

**Not covered: the oldest studies.** A study with `engine_out.json` but no
`results.bin` (older than the binary sidecar) can't be updated this way. It
keeps its old NAIN, and the legend and atlas name that formula: they read the
study's stamp rather than assume. Re-running it gives the paper's.

## 5. The formula is named

- **Legend:** under a NAIN map, a footnote with the formula and its source,
  or "the formula before build 41" for a study still carrying it. Tested both
  ways.
- **Atlas footer and picture-export footer:** on NAIN pages, the same.
  Other pages are unchanged, and a NACH picture's footer is still `main`'s
  word for word (tested).
- **`REPRODUCE.txt`:** a NAIN section naming the formula, the source, the
  meaning of an empty cell and both alternative columns. It reads which
  formula from the exported tables' own manifest, so an export made before
  this says so. Also fixed: its reproduce command no longer adds `--rn` for a
  study that ran without Rn (every walkable study since step 3).

## 6. Rig, methods spec, user guide

- **`tools/oracle-rig.py`.** depthmapX does not compute NAIN, so the rig reads
  the formula our run declares (`manifest.json` beside the CSV) and applies it
  to depthmapX's own NC and TD. It checks our NAIN to the same 1e-4, with
  blanks exactly where depthmapX's TD is 0 or −1. A pre-build-41 run (no
  declared formula) is reported as not checked. Results in §3.
- **Methods spec §8.2, rewritten:**
  - the formula, with the paper, appendix, page and equation;
  - the primary source found on CORE (`core.ac.uk/download/16255392.pdf`);
  - this ruling, superseding 21 August;
  - the Alabang figures;
  - the three exported conventions in a table. The August text promised a
    dual export the code never wrote; this is now real;
  - no value where TD ≤ 0;
  - how existing studies are updated, and that it is exact;
  - the rig's transitive check.

  §10's CSV row and `summary_stats` lines are updated to match.
- **User guide.** "Reading the results" names the paper for both NACH and NAIN
  (equations 2 and 3), says a street with no NAIN is left out of the legend,
  and explains `NAIN_tk` and `NAIN_mt`. The "Numbers across builds" section
  says build 41 changes NAIN and not NACH, with the Alabang figures.

## 7. The build-41 change summary

`docs/build-41-change-summary.md` is new: a **draft** for the owner, which
authorises nothing. It opens with "NAIN changes, NACH does not":
- the Alabang walkable figures (32% of streets change colour at R400, 9.6% at
  R800, 4.7% at R1200, under 2% at R2000, none at Rn; 77.5% and 98.5% of the
  top tenth unchanged at R400 and R2000);
- existing studies updated on opening, with no re-run;
- no value for a street that reaches nothing.

It then covers round 41's other changes in plain language: layouts, legend,
search, the walkable cap and regions, squares and their re-run. It ends with
what the ship gate still needs, including that Apple's search has never been
exercised on a device.

## Checks

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **223 passed, 7 skipped, 0 failed**. That is step 3b's
  214, plus 7 in `nain_update_test.dart` (4 studies, Add radii, and 2 legend
  cases) and 2 more in `atlas_wording_test.dart`. The same 7 skip.
- Engine: `cargo test --release` **84 + 13** native; `--target
  x86_64-apple-darwin` **84 + 13**.
- `analyze.rs` against `main`: only `nain()` (14 lines added, 5 removed).
  `pubspec.yaml` unchanged. `results_screen.dart` still `dart format`-clean.

## Found on the way

- **An empty study can't paint its map.** My first legend test put the pin off
  the fixture's network, so nothing was in the study. The results map then
  failed to paint (`Offset argument contained a NaN value`, the map's bounds
  being empty). A test mistake; I moved the pin. But it means a study with
  **no** in-study streets would fail to draw. That was already the case; it is
  not caused by this step. Not fixed.
- **The ruling's text isn't on `origin/main` yet.** The architect's latest
  `main` commits (`b610ffa` through `df78d90`, and `7b9d5f0`) appear to be
  local only.
