# Round 41 — step 3: report (P26, the walkable 2 km cap and region studies)

**Branch `round41`**, from the accepted step 2 (`4e1b2de`). Brief: note 7 of
`docs/review-round-2026-09-24.md` plus the architect's four specifics. Written
24 September 2026 by the coder window. Nothing was built, installed, uploaded
or published; the app GUI was never opened; `pubspec.yaml` is unchanged
(`1.0.0+40`).

| commit | what |
|---|---|
| `986e790` | engine: in-study for a region; the pin study's path untouched |
| `9798846` | the byte scanner moves to `json_scan.dart` (no behaviour change) |
| `38e0d56` | app: the cap, region studies, identity, sync, transfer, estimator |
| (this report) | |

---

## 1. The engine (`core/`)

**What changed.**
- **The config.** `StudyConfig` gains `study_box: Option<StudyBox>`. It is
  `None` for every pin study. Every existing constructor now says so: 26
  sites, 24 of them in `ss-core`'s tests, plus `ss-cli` and `ss-ffi`, which
  read the box.
- **One question, two shapes.** A new `export::StudyArea` answers "is this
  street in the study":
  - **Circle** (pin study): midpoint within the study radius. It calls the
    existing `in_study_flags`, **which is untouched**.
  - **Region**: the region's box, projected (each edge walked in 64 steps,
    because a line of latitude is not straight in UTM), AND more than the
    largest finite radius from its edge. It reuses `geo.rs`'s existing
    point-in-polygon and distance-to-ring, the ones the squares code uses.
- **The walkable piece filter.** `finalize_topology` / `keep_pieces_by_length`
  take the area instead of (pin, radius). For a pin study the "touches the
  study" test is the same arithmetic (`dist <= r`). For a region, a piece
  anywhere in the box counts as touching, so disconnected pieces in the faded
  band are kept and shown.
- **Both front ends.** `ss-ffi` reads `study_box` from the app's config; all
  four in-study sites and the finalize call go through the area. `ss-cli`
  gains `--region-box s,w,n,e`.
- **What is not touched.** `analyze.rs`: `git diff main --numstat` is empty
  (0 lines). No region code is in the analysis.

**Tests (3 new; engine now 84 + 13):**
- `pin_study_in_study_flags_unchanged_bit_for_bit`: `main`'s
  `in_study_flags`, copied verbatim as a frozen reference, compared with the
  branch's result. Both networks, 3 pins (on a junction and off every street)
  and 6 radii, including radii that put street midpoints exactly on the circle
  (the `<=` edge): **21,000+ flags, all equal.**
- `region_study_in_study_is_the_box_less_the_largest_radius`: a 3 km grid
  whose region is its middle 2 km, band 425 m, both networks. Every flag
  matches the expected box-and-band rule, with more than 100 streets each
  inside, in the band and beyond the box.
- `region_study_keeps_walkable_pieces_inside_its_box`: a piece in the band is
  kept, and a piece beyond the box is dropped (counted as outside the study).

**Engine tests:** `cargo test --release` 84 + 13 passed, native; `cargo test
--release --target x86_64-apple-darwin` (the Intel slice, under Rosetta):
84 + 13 passed.

### Byte identity

`tools/architect/vehicular_proof.sh ~/dev/ssa-round41`, as written:

```
singapore: results/geojson/dxf/summary IDENTICAL | sorted cleaning_log main d38f22b4fa vs branch d38f22b4fa
barcelona: results/geojson/dxf/summary IDENTICAL | sorted cleaning_log main c5752db791 vs branch c5752db791
(barcelona.json carries 136 relation squares: it proves a vehicular study ignores them)
```

**One thing about the script.** Its "main" binary is the first of
`core/target/{aarch64-apple-darwin/,}release/ss-cli` in the Dropbox tree. The
first one is the **aarch64-apple-darwin build of 18 September**, older than
`main`'s last engine change (`3fe3d41`, 20 September, the walkable merge). So
the script compares against a stale `main`.

I therefore also built `main`'s `ss-cli` fresh. I extracted `core/` from
`main` (`8a6b226`) with `git archive` into my scratch folder and built it
there; the Dropbox tree was not touched. The core is identical to where the
branch started: `git diff 5ff7e46 main -- core` is empty. Then I ran the same
comparison over **both networks** (the change touches the walkable piece
filter too):

| network | city | rows | results / GeoJSON / DXF / summary | sorted cleaning log |
|---|---|---|---|---|
| vehicular | Singapore | 74,656 | IDENTICAL | d38f22b4fa = d38f22b4fa |
| vehicular | Barcelona (136 relation squares) | 4,399 | IDENTICAL | c5752db791 = c5752db791 |
| vehicular | Venice | 110 | IDENTICAL | dba609778f = dba609778f |
| pedestrian | Singapore | 122,746 | IDENTICAL | fe954e4fbf = fe954e4fbf |
| pedestrian | Barcelona | 11,028 | IDENTICAL | 6d821d1ab9 = 6d821d1ab9 |
| pedestrian | Venice | 7,010 | IDENTICAL | 53084dcfd8 = 53084dcfd8 |

(Study 1,200 m, radii 400/800, as in the script. Row counts include the
header line.)

### A region-mode run is deterministic

**Setup.** The Paris region on disk (`r_48.87_2.30`: 30 cells, box
48.75–49.00 N, 2.15–2.45 E, about 28 × 22 km) was assembled into one map:
1,276,837 nodes and 344,049 ways. The app's own writer and an independent
Python assembly give the same counts. Run:

```
ss-cli run --extract paris_region.json --lat 48.875 --lon 2.3 --study-m 0 \
  --radii 400,800,1200,2000 --variant pedestrian --region-box 48.75,2.15,49.0,2.45 \
  --out region_runN
```

*(Corrected in step 3b. This is the command as it was actually run; the
first version of this report left out `--study-m 0`, and without it the step-3
`ss-cli` panicked. Since step 3b, `--study-m` defaults to the largest radius
when `--region-box` is given, so it may be left out. A region's in-study test
never reads it.)*

**Result.** 219,101 segments, of which 165,582 are in study; the rest are in
the 2 km band, faded. Run twice:

| file | run 1 vs run 2 |
|---|---|
| results_pedestrian.csv (59.4 MB) | identical |
| results_pedestrian.geojson (144.5 MB) | identical |
| segments.dxf (24.0 MB) | identical |
| summary_stats.csv | identical |
| manifest.json | identical |
| map_NACH_R2000.svg (23.4 MB) | identical |
| cleaning_log.csv | identical when sorted (81115533f4); row order differs |
| cleaning_marks.json | same content, different order |

The last two rows differ only in order, and `main`'s own `ss-cli` does the
same on a pin study. I ran `main` twice on Barcelona walkable:
`cleaning_marks.json` differs and the log's order differs. That's the
HashMap iteration order the proof script already sorts for; it is not region
mode.

### Finding: a whole-region walkable run is slow in cleaning, not in analysis

| run | time | peak memory |
|---|---|---|
| Paris region, run 1 | 734.8 s (12 min 15 s) | 828 MB |
| Paris region, run 2 | 757.0 s | 917 MB |
| `main`'s `ss-cli`, same map as an ordinary pin study (study 25 km, same radii, no region box) | **751.2 s** | 832 MB |

- **Where the time goes.** At 11 minutes the process was still running on
  one core (99.7% CPU). A 3-second stack sample then showed the cleaning
  stage: `heal_endpoints`, `rebuild_adj` (the adjacency list rebuilt whole)
  and `segment::build`. A sample a minute later showed the analysis running on
  every core. So nearly all of the ~12 minutes is single-threaded cleaning
  before the analysis starts. I did not profile it further or time each
  cleaning rule.
- **It isn't region mode.** The region code costs a point-in-box test per
  street, a fraction of a second over 219,000 streets. `main`'s own binary
  on the same map, as a pin study, takes the same time (last row).
- **Same numbers as `main`.** That `main` run gives 219,105 segments against
  region mode's 219,101. The 4 extra are small disconnected walkable pieces
  lying just outside the region's box: three past its east edge (longitude
  2.446–2.457; the edge is 2.45) and one past its west edge (2.143–2.149; the
  edge is 2.15). They exist because a way crossing a cell's edge carries
  nodes beyond it, and region mode drops a piece wholly outside the box, as
  designed. For every segment the two runs share (217,779 matched by their
  coordinates), **NC and CH at R2000 are identical**. Region mode computes
  exactly the numbers `main` computes on the same map; only the in-study
  flags differ, as intended.
- **Scale.** The brief's Singapore figure (150,030 segments, 44.5 s) doesn't
  carry to a 344,000-way walkable map. Cleaning grows faster than the map
  does.
- **Not fixed.** Cleaning is outside this step, and changing it would move the
  byte-identity baseline. **The owner should know that "analyse this Paris
  region" is a 12-minute run on the mini**, and longer on a phone.

## 2. The cap (app)

Every **new** walkable run and every walkable **re-run** uses radii of
2,000 m or less and no Rn:
- **Pin screen:** choosing "Everything walkable" hides the radii over 2 km
  and shows a line saying why. The run uses only radii up to 2 km. The larger
  selections are remembered, so switching back to vehicular restores them.
- **Rn off by default.** `StudyParams.includeRn` defaults to off for walkable
  and on for vehicular. The config sent to the engine follows it.
- **Recompute all** (results sheet and Library): a walkable study recomputes
  its radii up to 2 km, without Rn.
- **Run as walkable** (results sheet and Library): the sibling gets the radii
  up to 2 km, without Rn. If the study has none, the run is refused with a
  plain message.
- **Add radii:** walkable candidates stop at 2 km; `addRadii` also refuses
  anything over 2 km itself. Rn is never added (as before).
- **Saying so first.** When a recompute, or a walkable sibling, would leave out
  a radius over 2 km or Rn, a dialog names exactly what (for example "keep
  R100 and drop R2500 and Rn"). Nothing runs until the analyst agrees.
  Studies already on the device are otherwise untouched.
- **Continuing an interrupted run** saved before this keeps the Rn setting it
  was saved with (`include_rn` in meta.json; absent means Rn, as every
  earlier study had), so its checkpoint still fits.
- **Vehicular:** unchanged.

## 3. Region studies

**The button.** Regions page, on a complete region: "Analyse this region -
walkable, up to 2 km". A dialog offers radii 400 / 800 / 1,200 / 1,500 /
2,000 (default 400 / 800 / 1,200 / 2,000). It shows the run's size, counted
from the region's cells, with the usual memory, disk and time verdict. It
says the streets within the largest radius of the edge will be faded, and
warns if a study of this region already exists. Then the run goes through the
normal pipeline screen.

**The map.** The region's own cells, the whole box, written by
`writeRegionExtract`:
- Each node, way and **square relation** is copied through once, by id,
  without decoding.
- **Paris: 5.7 s, 313 MB peak**, identical counts to the Python assembly.
- It lives where every study's map lives (`Documents/extract.json`). Its meta
  records the box and `fetch_radius_m: -1`, so a pin study at the same centre
  never reuses it (a whole region would change that pin study's Rn). It is
  reused for the same region.
- A missing map says to download the region first.

**What the analyst sees.** Every street in the region is analysed and shown.
Streets within the largest radius of the edge are faded, by the engine's own
flags, as streets outside a pin study's circle are today. No circle is drawn:
a region study opens with no study radius. The legend (phone) and the sidebar
(wide) say "Whole region - streets within R of its edge are faded".

**Decided and documented:**

| | a region study |
|---|---|
| **id** | `region_<south>_<west>_<north>_<east>_ped` (3 decimals), from the BOX, not the region's folder name. That makes it the same study on every device and survives a region rename. It starts `region_`; a pin id always starts with a number or a minus sign. Tested. |
| **meta.json** | as a pin study's, plus `study_box`, `region_name` and `include_rn: false`. `lat`/`lon` are the box's centre (the engine's projection zone), and `study_m` is the largest radius. |
| **Library card** | a REGION badge in place of WALKABLE; the line under the name reads "<region> - walkable, up to X km - <date>"; unnamed, its title is "Region: <name>". |
| **re-run** | no Move pin; no vehicular sibling (refused in `rerun.dart` too); Add radii only up to its largest radius. A larger radius widens the faded band, which changes which streets are in the study, so it takes Recompute all. Radii up to the largest merge exactly: same graph and origins fingerprints, and the study's own flags are kept. |
| **iCloud** | its own `studyr:` prefix. The id half is accepted only if it is a region id. Both Runner files' `get` filters now pass `studyr:` too, so **build 40's native side never returns it**. Both typecheck clean against the iOS 27 / macOS 27 SDKs (no errors, no warnings). Arriving on another device: its setup, with its box. Tapping it explains that the region must be downloaded there and offers the Regions page. |
| **transfer** | its manifest travels as `region_study.json`. **Build 40's importer looks for a file ending `meta.json`, finds none, and refuses the zip** ("not a study transfer"), rather than reading the region's centre as a walkable pin and writing the region's results over a pin study there. This build restores it to the region id. Tested, including that a pin study at the centre is untouched. |

## 4. The size estimator

`estimateSegmentsForRegion` counts junctions over the region's cells **one at
a time** (Paris is 1.3 million nodes). Ways are de-duplicated by id, and
degree is summed over the whole region, exactly as `keptWayStats` does for one
map. Node positions are not needed for a count.

| | segments |
|---|---|
| estimator, Paris region, walkable | **242,759** (1.9 s) |
| engine, same region (`ss-cli --region-box`) | **219,101** |
| difference | **+10.8%** |

Inside the ~20% the architect set for the walkable estimator, and on the safe
side (it predicts too many). A machine-only test keeps it within 0.8–1.25×.

## 5. Findings

1. **The proof script compares against a stale `main` binary** (§1). Fixed
   on my side by building `main` fresh; the script itself is the architect's
   and I left it alone.
2. **Whole-region walkable cleaning takes about 11 minutes on Paris**, on one
   core, and `main` does the same (§1). Not fixed.
3. **Squares were being dropped from walkable pin studies built from
   downloaded regions.** `regionCellsForBox` and `cellsToExtractJson` never
   carried the cells' `relations`, so the squares a region's "Update squares"
   top-up adds never reached a walkable pin study built from that region.
   **Fixed for region studies only** (`writeRegionExtract` keeps them). The
   pin path is unchanged, because changing it changes pin-study results and
   is outside this step. The architect's call.
4. **The printed atlas's wording** ("the faded spectrum beyond the broken
   circle…", on each map page and the cover) is wrong for a region study:
   there is no circle, and the band runs along the box. The picture export
   shares those notes and has its own tests holding the two together, so I
   didn't change them here. Open.

## 6. Checks

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **208 passed, 7 skipped, 0 failed**, all three runs.
  That is step 2's 184 plus the 24 in `region_study_test.dart`. The same 7
  skip.
- One existing test changed: `walkable_run_as_variant_test.dart` now expects
  the cap dialog (its study has Rn), checks nothing runs before it is
  confirmed, and confirms it. 7 lines added, nothing removed.
- Engine: 84 + 13 native, 84 + 13 Intel slice.
- `analyze.rs`: 0 lines against `main`. `pubspec.yaml`: unchanged.
- Swift: both Runner files typecheck clean (method as in step 2).

## Not done

- The pin-study squares path (finding 3) and the atlas wording (finding 4).
- Cleaning speed on whole regions (finding 2).
- Region studies are walkable only. The engine and ids allow a vehicular one;
  nothing offers it.
- Nothing was run in the app itself. The Regions button, the dialog and the
  sheets are exercised in widget tests; the engine side on real data through
  `ss-cli`.
- Step 4 (P27 design document): not started. Stopped here.
