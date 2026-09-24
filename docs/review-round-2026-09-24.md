# Review round after build 40 — the owner's testing notes, 24 September 2026

**Written for the coding session that implements it.** The owner used build 40
in the field and gave nine notes. The architect read the code and measured on
the owner's own studies before writing anything below; every number here was
measured, not recalled. Punchlist P23–P28. Target: **build 41**. No build is cut
without a change summary and the owner's approval.

**Rules that do not bend:** `core/ss-core/src/analyze.rs` stays **0 lines**
against `main`. Anything that touches `core/ss-core` must prove the vehicular
output **byte-identical** to `main`'s `ss-cli` (Singapore AND Barcelona with
relations, sorted cleaning logs) — `tools/architect/vehicular_proof.sh` is the
reviewer's copy of that check. `pubspec.yaml` is not bumped. Nothing is built,
installed, uploaded or published. Never drive the app GUI while the owner is
using the Mac or a run is live; announce any window before opening it. Work in
the worktree and branch named in your paste, never on `main`. When
instructions conflict, stop and ask.

---

## Notes 1–2 — the screens waste the width on tablet and desktop (P23)

Owner: *"the area download screen looks clunky/too small for desktop and tablet
format — it still looks like its configured for phones"*; *"same thing for map
regions and studies"*.

**Audited:** seven screens are capped at a fixed width and centred, whatever
the window size — `region_download_screen.dart:147` and `regions_screen.dart:226`
(620 px), `pin_screen.dart:519`, `studies_screen.dart:1263` and
`credits_screen.dart:94` (560 px), `pipeline_screen.dart:453` (640 px),
`onboarding_screen.dart:19` (480 px). The Library is worse than its cap
suggests: inside the 560 px column its grid is fixed at `crossAxisCount: 2`
(`studies_screen.dart:1340`). **Only the results screen adapts** — it switches
layout at `_wideBreakpoint = 700.0` (`results_screen.dart:59`).

**Do:** one rule for the whole app — the results screen's 700 px breakpoint,
promoted to a shared constant. Below it, today's phone layouts unchanged.
Above it:
- **Library:** fill the window; grid columns from the available width (a card
  about 280–320 px wide), not a fixed 2.
- **Regions** and **Region download:** the map takes the width; the list and
  controls sit beside it in a side panel, not under it.
- **Pin, Pipeline:** the map or the progress takes the space; the controls
  become a side panel.
- **Onboarding, Credits:** reading text keeps a comfortable measure (about 640
  px) — a line of prose should not run 1,800 px wide — but the page stops
  looking like a phone floating in empty space.

Widget tests at three widths (phone 390, tablet 1024, desktop 1600) for the
Library column count and for Regions / Region download putting the map beside
the panel.

## Note 3 — search for a place or a street (P24)

Owner: *"cant we search a general location or street so that its easier to find
it in the map download or pin drop"*. **Owner's ruling: local search plus
Apple's search, with the privacy policy updated.**

**Audited:** there is no search. It is deliberate — `study_names.dart:3` and
`region_download_screen.dart:78` cite the privacy policy (*"location never
leaves the device"*) as the reason names come from the map, never a geocoder.
The downloaded cells DO hold names: one London cell (`c5150_-15`) has
**11,697 named ways** of 34,549, Trafalgar Square among them. They hold **no**
place nodes (neighbourhoods, towns) — the query is `way[highway]`.

**Do — two sources, one search field** on the Pin screen and the Region
download screen:
1. **On the device, first and always:** street and square names from every
   downloaded region's cells and the cached extract. Instant, offline, nothing
   leaves the device. Tapping a result moves the map there.
2. **Apple's map search, below it:** `MKLocalSearchCompleter` for suggestions
   as you type, `MKLocalSearch` to resolve one, through a platform channel on
   iOS and macOS (the two `Runner` files already carry channels). Label the
   section so the analyst can see which results came from where. Android: none
   yet — the section is simply absent.
3. **The privacy policy** (`docs/play/privacy-policy.md`) gains two sentences:
   *search text you type is sent to Apple's map search* (only if you type in the
   search field), and *the Mac app checks a small file on GitHub once a day to
   see whether a newer build exists* — build 40 already does this, and the
   policy's *"Nothing else leaves the device"* is currently untrue. Find where
   the policy is actually **published** for the App Store listing and report the
   URL, so the change lands where people read it; do not publish it.

Tests: the local index finds a street in a fixture cell, ranks exact matches
first, ignores unnamed ways; the Apple section is hidden when the channel is
unavailable (tests, Android).

## Note 4 — a legend with values: quantiles, equal count (P25)

Owner: *"cant we present a legend for network values quantized across the color
shades used - quantile equal count"*.

**Audited:** the map is **already** coloured by quantiles — seven equal-count
classes over in-study segments (`atlas_data.dart:291` `classCount = 7`). The
**printed atlas already has exactly this legend**: seven swatches, each with
its value range and segment count, titled *"Quantiles – equal count per class"*
(`atlas_pdf.dart:102`, `:604`). The **on-screen** legend
(`results_screen.dart:2791`) is a 120 px gradient bar with the measure and
radius and **no numbers at all**.

**Do:** put the atlas legend on screen, computed by the **same** code
(`AtlasData`'s ranges — taken from the values that landed in each class, not
from the cut positions, which is what keeps it honest when many values tie), so
the screen and a printed sheet can never disagree about what a colour means.
Seven rows: swatch, value range, segment count. Keep it compact on a phone
(collapsible), full on a wide screen.
- The legend is today **also the button to the cleanup report**
  (`onTap: _showCleaningSheet`). Give that its own control; do not lose it.
- `atlas_pdf.dart:13` says *"five-class"*; it is seven everywhere. Fix the
  comment.

Test: the on-screen legend's ranges equal `AtlasData`'s for the same study, key
by key.

## Note 5 — NAIN at Rn "sucks integration away from the core" in Paris (no code — findings; one decision OPEN)

**Measured on the owner's Châtelet study** (vehicular, 306,084 segments, 76,640
in study, pin at Châtelet): at **R2000** mean NAIN is highest at the core and
falls steadily outward (1.384 at 0–1 km → 1.047 at 9–10 km). At **Rn** it peaks
**4–6 km out** (1.581). The top 1% of segments by NAIN Rn are **70% motorway,
trunk and their slip roads** against under 1% of the network — by name the
Boulevard Périphérique (both carriageways), the A86, the A3, the Autoroutes du
Nord and de l'Est. At Rn every segment in one connected network has the same
node count, so NAIN Rn is pure angular closeness, and a motorway ring joined to
every radial is the shallowest thing in the system. The formula is not the
cause: `NC^1.2/(TD+2)` (owner's ruling 21 Aug) vs `NC^1.2/TD` differ by a
negligible amount at Rn's total depths, and depthmapX does not compute NAIN at
all — it is derived from NC and TD, which the oracle rig has verified.

**UPDATE, same day — the primary source was found** (CORE; Hillier & Yang, JOSS 3(2) Appendix 2, p. 191): NAIN =
(NC + 2)^1.2 / TD, which is neither of the engine's columns, and at R400 on a walkable study the choice moves 32% of
segments to another colour class. "Negligible" above holds at Rn only. Decision P31;
`docs/onboarding-tutorial-design-2026-09-24.md` §6.

**OPEN — the owner to rule:** a switch that excludes motorways and their links
from the vehicular network (like *Include private roads*). **Not in scope for
this round until he rules.**

## Note 6 — results do not sync to other devices — SHELVED by the owner

By design: iCloud carries a study's setup only (`cloud_sync.dart:7`); a finished
Paris study is ~650 MB. *Library → long-press → Send to another device* moves a
finished study by AirDrop. **Do nothing.**

## Note 7 — walkable: radii to 2,000 m, across the whole region (P26)

Owner: *"for walkable networks - can we limit the analysis radii to 2000m, but
across the full region of the network - this allows me to pan within the
network to see certain areas/centralities"*.

**Measured** (`ss-cli`, walkable, radii 400/800/1200/2000, on the Mac):

| | time | peak memory |
|---|---|---|
| **Singapore, the whole map — 150,030 segments, no Rn** | **44.5 s** | **763 MB** |
| Barcelona core, ~11,000 segments, no Rn | 4.6 s | 65 MB |
| the same Barcelona run with Rn | 7.1 s | 74 MB |

Every study today computes Rn (`pipeline.dart:98` — *"every study has Rn"*), but
the engine already skips it on request (`include_rn`). A finite radius costs in
proportion to the network; Rn costs with its square. Without Rn, a region-wide
walkable run is routine.

**Do:**
1. **Walkable studies: radii capped at 2,000 m, no Rn.** (The architect's
   reading is that this applies to **every** walkable study, not only the region
   mode — the owner did not object; confirm in your report that the pin screen
   and the re-run sheet both enforce it.) Vehicular unchanged.
2. **Region mode:** from the Regions page, *Analyse this region — walkable, up
   to 2 km*. The map is the region's own cells. Results cover every street in the
   region. Streets within the **largest chosen radius** of the region's edge have
   their catchment cut by the edge and are **faded**, exactly as streets outside
   a study are faded today. The study is a region study, not a pin-and-circle —
   choose and document how its id, `meta.json`, the Library card, sync and
   transfer carry that; a region study must never collide with a pin study.
3. **Engine touch:** in-study today is a circle
   (`export.rs:331` `in_study_flags` — midpoint within `study_radius_m` of the
   pin). A region needs in-study = inside the region's box and more than the
   largest radius from its edge. This is `core/ss-core` — the vehicular
   byte-identity proof is **required**, and a new test proves a pin-and-circle
   study's in-study flags are unchanged bit for bit.
4. The size estimator covers region mode (its junction counting already reads
   region cells).

## Note 8 — the download is a box, not a circle (no change)

**Audited:** the study area **is** a circle (`export.rs:333`); the download is
a box drawn around a larger circle, deliberately (`overpass.dart:28`,
*"superset is fine"*). The engine measures radius as metric distance along the
route (`analyze.rs:7`, salalib's `metricdepth`), so every in-study street's
catchment lies within *study radius + R* of the pin, inside the download: **no
finite radius is affected by the box.** Only Rn sees the corners — and any drawn
edge biases Rn, a circle included. **Do nothing**; note 9 is the real answer.

## Note 9 — a natural boundary drawn by the street network (P27 — DESIGN FIRST, no code)

Owner: administrative boundaries are wrong because *"most areas behave as
city-regions or town-scapes"*; he asked how to derive the boundary from the
street network. On 21 August he called this *"the mathematical edge"*; the
literature noted then (`HANDOFF.md` ~1180): percolation-based delineation
(Arcaute et al.), natural cities / head-tail breaks (Jiang), Gil 2017 on edge
effects.

**Both methods were run by the architect on the owner's own data**
(`tools/architect/percolation/`, figures in `docs/figures/`):

- **Percolation:** link every street intersection to every other within a
  distance *d*; raise *d*; follow the pin's cluster. It grows in **steps** —
  flat stretches are edges the network draws itself, jumps are where two
  fabrics meet. **Paris:** a stable plateau at 105–110 m reaching ~9 km, which
  crosses the Périphérique in both directions. **Intramuros:** at **81–88 m the
  pin's cluster is Intramuros itself** — 135 intersections reaching 0.51 km,
  lying on the walled city's own streets (checked against those streets by name
  from the map data); at 89–101 m the fringe outside the walls; at **102 m all of
  Metro Manila joins in one step** (140,000+ intersections, off the edge of the
  20 km download). Manila has no middle plateau: its fabric is one continuous
  field.
- **Natural cities (Jiang):** triangulate the intersections, cut every edge
  longer than the mean. Proved and checked: this is **exactly percolation at
  d = the mean edge** (the shortest links that bind points always lie on the
  triangulation) — Paris, mean 104.447 m, 4,880 intersections, identical by
  both routes. **Rejected as the default** because the mean depends on how much
  map was downloaded: the same Paris gives Châtelet's natural city as **0.1 km**
  on a 5–16 km map, **0.9 km** on a 20 km circle and **8.7 km** on the full
  download — a 90-fold swing from the download extent alone.

**The owner's design, as agreed:** percolation **defines the study region**.
1. Drop a pin; the app downloads generously and runs percolation.
2. It shows the steps as **nested outlines** (Intramuros → its fringe → Metro
   Manila).
3. The analyst **picks one**; it becomes the study region — every street inside
   analysed at every radius, Rn included, nothing outside.
4. If the chosen outline runs into the edge of the download, the app says so and
   offers to fetch more before running.

A cut at a real break in the fabric (a moat, a river, where the city thins out)
distorts far less than a circle cut through continuous city — not zero, and the
study records which step was chosen so it is reproducible.

**This step is a DESIGN DOCUMENT FIRST, no code**, reviewed before anything is
built. It must settle: turning a cluster into a **polygon** (proposed: the union
of the triangulation's triangles whose three edges are all ≤ d — the region the
cluster actually fills, holes and all); the triangulation in Rust (crate or
port — say which, with its licence) and its cost at 180,000 intersections;
whether it runs on the **walkable** network, the vehicular one, or both (they
will differ — measure both on Paris and Intramuros); clipping the network to the
polygon; how a boundary study is identified, stored, synced and transferred; the
outline-picking UI; and what Rn means inside a polygon. Port the architect's
Python as the reference and prove the Rust gives the same steps on the same
input.

## Owed from the walkable review — the oracle on a walkable network (P28)

The walkable brief (§3) required *one oracle-rig run on a dense walkable sample
to confirm the depthmapX match holds on this kind of network*. **It was never
done**, and the architect accepted the branch without it. `depthmapXcli` is at
`~/.local/bin/depthmapXcli` (the rig pins v0.9.1 — check the binary's version
first). Run the rig on a dense walkable sample — Venice or Barcelona's core,
very short segments, steps and bridges — at R400–R2000 (walkable no longer uses
Rn) and report NC, TD and CH agreement per radius. **No code change.** If it
does not agree, stop and report; that outranks everything else here.

## Two small fixes, found along the way

- `tools/asc-status.py` truncates App Store Connect's `-07:00` timestamps
  without converting them — build 40's upload looked seven hours old. Parse the
  offset.
- `results_screen.dart` is not `dart format`-clean; one formatting-only commit,
  nothing else in it.

---

## Sequence

| step | what | engine touched? | proof the architect will re-run |
|---|---|---|---|
| **0** | P28 — the walkable oracle run | no | the rig's own comparison, re-run |
| **1** | P23 layouts + P25 legend + the two small fixes | no | gate ×3, the width tests |
| **2** | P24 search + the privacy policy text | no (native: two `Runner` files) | gate, Swift typecheck, the local-index tests |
| **3** | P26 walkable cap + region mode | **yes** — `in_study_flags` | gate, vehicular byte-identity, determinism |
| **4** | P27 — the boundary **design document only** | no | architect's review, then the owner |
| 5 | P27 implementation | yes | set after step 4 |

Each step: commit, push the branch, write a short report in `docs/`, **stop**.
Report what you did, what you did not do, and every number — and when a number
misses its target, report the miss rather than moving the target.

---

## Review — steps 0 and 1 (architect, 24 Sep, branch `round41` at `2d87569`) — ACCEPTED

**Step 0, the walkable oracle run (P28) — CLOSED, and it holds.** 8 of 8
accepted: Venice and Barcelona's core, walkable, R400/800/1200/2000, every
segment matched by geometry, NC exact, TD and CH within 1e-4 with Spearman 1.0.
**Re-run independently by this seat** with the pinned oracle (depthmapXcli
0.9.1, sha256 `070ffa04…`, as HANDOFF records): Barcelona R800 and Venice R2000
reproduce the coder's figures exactly — 35,334 and 16,902 segments, TD 4.998e-08
and 6.400e-05, CH 0 and 5.886e-08. Venice's 6.4e-5 is one segment of total depth
1/256 written to six decimals (0.003906 against 0.00390625 — the arithmetic
checks). The walkable network now has the depthmapX proof the walkable brief
required and this seat accepted the branch without.

**Step 1 — verified here, not taken from the report:** gate green (analyzer
clean; app suite **165 passed / 7 skipped, three runs of three**, was 130/7;
engine tests unchanged); files touched only `app/lib`, `app/test`,
`tools/asc-status.py` and docs — `core/`, `pubspec.yaml`, `ios/`, `macos/` 0
files. **The printed atlas is unchanged from build 40**: the quantile code was
refactored into one shared function, and the coder's own test proves only
screen = atlas on the new branch, so this seat fingerprinted `AtlasData`'s
classes and ranges for every key on three of the owner's real studies in both
trees — Alabang walkable (34,696 segments × 30 keys), Manila (246,398 × 55),
Paris (306,084 × 55): identical, class for class and range for range.

**The coder corrected this brief twice, and was right both times.** Pin and
Pipeline already switched to a wide layout at 700 px on `main`
(`pin_screen.dart:506`, `pipeline_screen.dart:444`) — the brief listed their
phone branches' caps as if they were the whole screen. And `results_screen.dart`
was already `dart format`-clean on `main` (exit 0 in-tree); the brief carried a
note that went stale when walkable step 4b fixed it. It declined to make an
empty "formatting" commit rather than invent one.

**A real bug in build 40, found by the coder's tests:** the cleanup report's
only entrance was tapping the floating legend, and the legend lives only in the
phone layout (`_buildCompact`, `results_screen.dart:1479` on `main`) — **on iPad
and Mac the cleanup report has been unreachable.** Fixed: its own control in
both layouts.

**Sent on with step 2 (small):** the phone Onboarding page overflows by 357 px
in the test font and the coder ran that one test at 390×1400 instead of 390×844,
disclosing it. The page is built on Spacers and cannot scroll, so large
accessibility text on a small phone would overflow for real: make it scroll and
put the test back to 390×844. And give `tools/oracle-run.sh` a variant argument,
so the walkable check can be repeated without a hand-edited copy.

## Review — step 2 (architect, 24 Sep, `round41` at `4e1b2de`) — ACCEPTED

**Verified here:** gate green (analyzer clean; **184 passed / 7 skipped, three
runs of three**; 188 engine tests native + Intel); `core/` and `pubspec.yaml` 0
files; native changes purely additive (0 lines removed) and the search class
identical in both `Runner` files; **both Swift files typecheck clean on this
seat's own run** against the real iOS and macOS SDKs (exit 0, no warnings).

**Privacy, traced in the code rather than taken from the tests:**
`place_index.dart` has no network code of any kind. Apple's channel is reached
from exactly one place — the search field's typed-text handler
(`place_search_field.dart` `_changed`), only after two letters and a 350 ms
pause — and `resolve` only when the analyst taps an Apple result. What is sent
is the typed text, the map's centre and a fixed 50 km span. The policy's new
lines say exactly that: *what you type, together with the area the map is
showing*. The coder widened the brief's wording to say the map area is sent too,
because it is — correct, and the more honest sentence. It also fixed a code
comment that claimed the policy says *"location never leaves the device"*, which
the policy never said.

**Finding for the owner: the privacy policy is not published anywhere.** App
Store Connect's app record (read with the stored API key, read-only) has
`privacyPolicyUrl = null`; the app has only ever gone to TestFlight. No GitHub
Pages site exists on any of the owner's repositories. Hosting it and entering
the URL are the owner's decisions, needed before any App Store or Play
submission.

**Accepted as disclosed:** Apple's live answers are unverified until a build
(first run: try a query on the Mac, where the sandbox must let MapKit out); one
intermediate commit fails two tests on its own (the tip passes all).

## Review — step 3 (architect, 24 Sep, `round41` at `7992452`) — the engine work ACCEPTED; four things back as step 3b

**Verified here:** `analyze.rs` 0 lines; engine 84 + 13 tests natively and on
the Intel slice (194 across both); analyzer clean; **vehicular byte-identity**
against the pre-walkable reference, Singapore and Barcelona-with-relations,
identical with sorted cleaning logs; **walkable pin studies unchanged** —
Venice, this seat's own run of a fresh `main` build against the branch, results,
GeoJSON, DXF and summary identical; **region mode deterministic** (Barcelona,
box 41.365–41.400 N × 2.150–2.200 E, run twice, every output identical);
and **the in-study rule measured independently**: of 11,186 segments, this
seat's own box-minus-800 m test (true along-length midpoints) agrees on 11,179;
the 7 others lie within 3 m of the threshold, the precision of this seat's
flat-earth yardstick against the engine's projection. App suite **207 passed /
7 skipped, three runs of three**, with one test excluded (below).

**The coder was right about the proof script.** Its reference is the 18
September pre-walkable build, not current `main`. For vehicular that is the
stricter reference; for walkable it is the wrong one. The script now says so
and takes `REF=`; the coder built `main` fresh for the walkable comparison, and
that is the right method.

**Back as step 3b:**
1. **A test reads the owner's live app folder and hangs the gate.** *"the
   owner's Paris region against the engine (this machine only)"* reads
   `~/Library/Containers/dev.leandrop0x.foreground/…/regions/r_48.87_2.30`. On
   this seat's runs it blocked for over two minutes, twice, at ~3% CPU; the
   estimator it calls takes 1.9 s. A plain `ls` of that folder then blocked
   too — the operating system was holding the folder (a pending privacy prompt
   or a sync provider; not visible from here). The code is not at fault; the
   test is: a default-suite test must never depend on the owner's live data.
   Copy the Paris region's cells once into `~/dev/ssa-walkable-data/` and read
   them there.
2. **Fix the dropped squares for pin studies — a build-40 bug, confirmed on
   `main`.** `cellsToExtractJson` (`regions.dart:393`) writes nodes and ways
   only; *Update squares* puts relation squares into the cells, so every
   walkable pin study built from a downloaded region has been missing them.
   Carry `relations` through `regionCellsForBox` and `cellsToExtractJson`.
   Changing pin-study results is the point here; vehicular must stay
   byte-identical (it ignores relations — prove it again).
3. **The atlas wording for region studies** — no circle; name the band along
   the box. Pin-study wording unchanged.
4. **`ss-cli --region-box` without `--study-m` panics**, and the report's
   reproduction command omits it. Default `study_m` to the largest radius when
   a box is given.

**Correction to what the owner was told.** A whole-region walkable run is not
"under a minute" at Paris scale. Singapore's 150,030 segments took 44.5 s, but
the Paris region's 219,101 took **12 minutes**, almost all of it
single-threaded cleaning (`heal_endpoints`, `rebuild_adj`) before the analysis
starts — and `main` takes the same on the same map, so it is the cleaning, not
region mode. The region dialog's time estimate must include it. Speeding up
cleaning is engine work under the byte-identity rule and gets its own item
(P30).

## OWNER'S RULING, 24 Sep — NAIN follows the paper (P31) — step 3c

*"agree lets do it"* — after seeing the formulas compared on his own Alabang
walkable study. **This supersedes the ruling of 21 August (issue #3).**

**NAIN = (NC + 2)^1.2 / TD** — Hillier & Yang, JOSS 3(2) 2012, Appendix 2,
equation (3), p. 191: the reciprocal of normalised angular total depth, the +2
on the node count as the paper's guard against Depthmap's NC = −1. The two
conventions used until now are **kept as exported alternatives**:
`NC^1.2/(TD+2)` (QGIS Space Syntax Toolkit and the training platform — the
app's NAIN up to build 40) and `NC^1.2/TD` (the paper's main text; depthmapX
`docs/howdoi.md`). NACH is unchanged: equation (2), log(CH+1)/log(TD+3), is
already exactly what the engine computes.

**Found while scoping it:** the methods spec (§8.2) says exports *"carry both
columns — NAIN_Rr and NAIN_alt_Rr"*. The code never did — `export.rs` and
`ss-ffi` write one NAIN only. This step delivers what the spec promised.

**Also found:** every finished study stores `NC_Rr` and `TD_Rr` for every
segment and radius, so NAIN on existing studies can be **recomputed from what
is stored**, with no engine re-run.

**Step 3c, for the coder:**
1. **`analyze.rs` — the one permitted change, by the owner's ruling:** the body
   of `nain()` and its unit test, nothing else. Define what a segment that
   reaches nothing gets (TD ≤ 0): read what the engine gives such a segment's
   NC and TD today and what NAIN it gets, and keep the same *no value* meaning.
2. **Exports:** `NAIN_Rr` is the paper's formula; add `NAIN_tk_Rr` =
   NC^1.2/(TD+2) and `NAIN_mt_Rr` = NC^1.2/TD to the CSV and GeoJSON, and
   `nain_formula` to the manifest. The on-screen map, legend and atlas show NAIN
   only.
3. **The proof, restated for a change that is meant to happen:** on Singapore
   and Barcelona, vehicular and walkable, against a fresh build of `main`:
   every column other than NAIN **byte-identical**; the new NAIN **equal to
   (NC + 2)^1.2 / TD applied to main's own NC and TD**; `NAIN_tk` **equal to
   main's old NAIN**, bit for bit.
4. **Existing studies:** stamp `nain_formula` in `meta.json`; a study without it
   was computed with NC^1.2/(TD+2). Recompute its NAIN from its stored NC and TD
   when it is opened (or on an explicit *Update NAIN — no re-run*), and
   **measure** how close that comes to a fresh engine run of the same study —
   stored values may carry less precision than the engine's doubles; report the
   largest difference rather than assume none. *Add radii* must never merge
   NAIN values made by two formulas.
5. **Say which formula** on the legend's footnote, the atlas footer and
   `REPRODUCE.txt`.
6. **The oracle rig** applies the declared formula (`oracle-rig.py`); the
   **methods spec §8.2** is rewritten: the primary source found, this ruling,
   the dual export now real. The **user guide** names the source.
7. The **build-41 change summary** says plainly that NAIN maps at short radii
   change — on the Alabang walkable study, 32% of streets change colour at R400,
   under 2% at R2000, none at Rn — and that NACH does not.

## Review — step 3b (architect, 24 Sep, `round41` at `db93ff8`) — ACCEPTED

Gated on the exact commit in a separate checkout, because the coder's worktree
was already mid-way through step 3c: engine 194 tests native + Intel, analyzer
clean, app suite **214 passed / 7 skipped, three runs of three — no hang**, the
Paris estimator test included and now reading its copy; vehicular output
identical to the pre-walkable reference, sorted logs included. No test reads the
owner's app folder any more (the only remaining matches are mocked channel
names).

**The squares fix, confirmed and wider than asked:** relations are carried
through `regionCellsForBox`, `cellsToExtractJson` **and** `fetchMissingCells` —
a third drop the brief had not named. On a Châtelet walkable study built from
cells topped up with the app's own `topUpSquares` (a copy, not the owner's
region): 0 → 326 relation squares reach the map, walkable segments 42,056 →
43,070; the same maps run vehicular are byte-identical. A map with no squares
is written exactly as build 40 wrote it. **Existing walkable studies built from
downloaded regions need a re-run to gain their squares** — for the change
summary.

**Step 3c's zero-depth rule, checked on real data before review:** `nain()`
returns no value where total depth is zero. On the owner's studies those
segments are almost all genuinely isolated (Alabang walkable: 1 at R400; Paris
vehicular: 195 at R400, 30 at R800, 5 at R1200 — and one, at R400, reaching a
single other segment at zero depth). The rule is right; how a no-value street
is drawn is still to check.

## Review — step 3c (architect, 24 Sep, `round41` at `da79068`) — ACCEPTED

Gated on the exact commit in a separate checkout: engine 194 tests native +
Intel, analyzer clean, app suite **223 passed / 7 skipped, three runs of
three**. `analyze.rs` differs from `main` only in `nain()`, its doc comment and
its unit test (two hunks) — the change the owner ruled.

**Reproduced here, not taken from the report** — Barcelona walkable, R400/800,
a `main`-built `ss-cli` against the branch's: the 17 columns other than NAIN
identical in every one of 11,027 rows; all 22,052 new NAIN values equal
(NC + 2)^1.2 / TD applied to **main's** NC and TD (TD snapped to its exact
1/256 step); the 2 zero-depth cells left blank; `NAIN_tk` equal, as exported
text, to main's NAIN in every cell. The coder's four-case proof (Singapore and
Barcelona, vehicular and walkable) and its oracle runs with the declared
formula stand with it.

**The brief's premise was wrong and the coder caught it.** It said to keep the
existing "no value" meaning for a segment that reaches nothing; build 40 had
none — such a segment got NC^1.2/2 (0.5 for an isolated one). The coder
stopped and asked the owner, who chose **no value** (NaN; empty in CSV, null in
GeoJSON, left out of the legend's ranges). Credit it: that is the rule working.

**Existing studies update exactly.** Engine TD is always a whole number of 1/256
steps, so a stored six-decimal TD snaps back to the exact value; on four studies
the updated NAIN equals a fresh run bit for bit (without the snap it would have
been up to 7.1e-6 relative). No engine re-run, no network, idempotent; Add radii
updates first and never mixes formulas.

**Carried forward, not blocking:** a no-value street is still drawn in the
lowest colour, which reads as "least integrated" rather than "not measured" —
worth a neutral grey later.

## Review — step 4 (architect, 24 Sep, `round41` at `31021b1`) — the design ACCEPTED; four corrections, four decisions for the owner

`docs/boundary-design-2026-09.md` (P27), one commit, docs and five figures
only. Nothing outside `docs/` changed since the merge (`0352c93`; the watch
held everything else frozen), `analyze.rs` carries only the ruled `nain()`
change. The Rust timing program was the owner's to approve and he did (asked
18:15, *"Yes, throwaway bench"*); it lives in scratch only. The owner's app
folder was only copied from — three files per study (network, meta, engine
output) in two timed copies; the document says "two study files".

**Reproduced here, with a yardstick of this seat's own** — every pair of
intersections within d found by a grid and joined directly, no triangulation
at all (`tools/architect/percolation/perc_pairs.py`). Control first, the
owner's Intramuros study: 59, 120, 135, 311 and 23,064 intersections at 81,
83, 88, 101 and 102 m — the brief's numbers exactly. The Manila cells
built with `ss-cli` give the same, metre for metre. Walkable: 5 → 635 at 81 m,
1,155 at 88 m, 8,968 at 89 m, as reported. Input checked, not assumed: the
cells carry full OpenStreetMap tags (644 keys, `sidewalk` and `footway`
among them), and `ss-cli`'s walkable defaults match the app's (shadow footways
excluded, squares carried). The polygon rules, by this seat's own code
(`poly_check.py`): Intramuros at 88 m, rule A 0.068 km² holding 51% of its own
streets, rule D 0.338 km²; Paris at 108 m, A 9.768 km² and 58%, D 35.333 km²
and 93%, 801 severed streets — all as reported. (Rule D holds 86% of
Intramuros's own streets by true along-length midpoints, not 89%; immaterial.)
The seed rule's picks at Châtelet without private roads — 127, 531, 1,837,
5,425, 17,865 — identical. `delaunator` 33–41 ms and `spade` 53–54 ms on
178,767 intersections (357,509 triangles), re-run. Licences read from the
crates as downloaded: `delaunator` ISC (© 2018 Mapbox), `robust` MIT OR
Apache-2.0. The §12 argument that any valid Delaunay triangulation gives the
same clusters is the standard one (the shortest links that bind the points
always lie on every Delaunay triangulation); it is right, ties included.

**Why Intramuros does not isolate on foot — traced here; the document left it
open.** It is the moat, not the wall. For cars the moat is a ring 80–100 m wide
with no intersections in it; on foot it is laced with garden and moat paths
(off Santa Lucia Street, Lawton Road, Magallanes Drive and Riverside Drive)
whose intersections sit within about 60 m of the streets inside, some much
closer, so the ring fills in long before 81 m (`trace_bridge.py`). Percolation measures how densely
intersections sit, not whether you can walk through. **The finding survives
the stricter method:** Arcaute et al. (2016, read from the paper) define a
second percolation that joins two intersections only along a real street, at
the street's length. Run on the walkable network (`net_perc.py`), at 81 m 88
of the cluster's 178 intersections already lie outside the walls — the paths
through the gates and in the moat gardens make the walled city one fabric with
its surroundings for a walker. The same paper ran the method on the Ordnance
Survey MasterMap Integrated Transport Network (roads), so the published
precedent is the vehicular reading; the walkable one is new ground.

**"Worse than a circle" at Paris, refined.** Counted per kilometre of edge, the
natural outline is the cleaner cut in both places: Paris 108 m, **3.7 streets
severed per km of outline against 12.0 for the same-area circle**; Intramuros
88 m, 6.8 against 9.2. The Paris plateau cuts more streets in total only
because it is a branching band with ten times the circle's edge (218 km,
holes included, against 21 km). So the premise holds for the break itself;
the shape is what costs. The picker's severed-street count stays a good idea.

**Corrections, to fold into the design before step 5:**
1. **The seed must keep the ladder nested.** "The largest cluster with an
   intersection within 250 m" can change identity as d grows
   (`seed_nest.py`): harmless at Châtelet (every switch is below 30
   intersections), but on walkable Intramuros it switches at 73 m between two
   different clusters of 227 and 257 — two offered outlines that do not
   contain each other. Fix: take the largest nearby cluster at the first d it
   reaches the 30-intersection step minimum, then follow that cluster; nested
   by construction.
2. §11: "a radius longer than the region's extent repeats Rn" must use the
   greatest **network** (metric) distance within the clipped network, not the
   outline's width.
3. §8: the native filters already pass `study:`, `studyw:` and `studyr:`;
   `studyb:` is the fourth.
4. §4.2 and §4.4 carry the moat explanation and the per-km figures above.

**For the owner:** Rn in a walkable boundary study (the design's §13.1 —
architect concurs: yes when it fits; Rn was dropped for walkable because a box
edge is arbitrary, and a natural edge is exactly what makes Rn mean
something); which network draws a walkable study's outline, now that
Intramuros is a vehicular step only (architect: its own network, as the
design proposes — it is the network analysed, and the clip stays exact); the
design's three small defaults; and whether build 41 ships without the P27
implementation (architect: yes — P27 is a new crate, native work, UI and
proofs, and its usability waits on P30's 12-minute cleaning).

## OWNER'S RULINGS, 24 Sep — on the step-4 design (P27)

*"Ok then yes"* — to all four of the architect's recommendations above:
1. **A boundary study computes Rn — on either network, walkable included —
   whenever the estimator says it fits the device**; otherwise Rn is shown as
   unavailable, with the reason. The P26 cap (2 km, no Rn) stays for walkable
   pin and region studies.
2. **A walkable study's outline is drawn on the walkable network** (each
   network on its own, as the design proposes). On foot Intramuros has no
   outline of its own; that is accepted as the finding.
3. **The design's three defaults stand:** download 10 km vehicular / 5 km
   walkable first; each outline's severed-street count shown in the picker and
   printed on the atlas; seed distance 250 m (locked per correction 1).
4. **Build 41 ships without the P27 implementation.** P27 is built in round 42.

**Same evening, the owner:** *"Can we include 41 with the onboarding tutorial for
the next build"* — the onboarding tutorial (P29) in build 41. The architect's
answer: it fits (app work only, no engine number touched); its three open
choices (`docs/onboarding-tutorial-design-2026-09-24.md` §5 — who writes the
cards, which samples, the deformed wheel; the fourth, NAIN, is settled by P31)
are put to him before its implementation step is written.

**Next — step 4b, docs only:** the design amended with the four corrections and
these rulings; the punchlist. The build-41 change summary waits until build
41's scope is final.

## Review — step 4b (architect, 24 Sep, `round41` at `a472a21`) — ACCEPTED

Docs only (the design and the punchlist; nothing outside `docs/` since `31021b1`).
The four corrections and the four rulings are in, in the review's own terms: the
seed locks at 30 intersections so the ladder nests; "longer than the region"
is the greatest network distance in the clipped network; `studyb:` is the
fourth prefix; the moat explanation and the per-km figures in §4.2 and §4.4,
credited. P27 is marked accepted, implementation round 42.

## OWNER'S RULINGS, 24 Sep — the onboarding tutorial (P29) goes into build 41

*"Yes to all"* — to the three choices in
`docs/onboarding-tutorial-design-2026-09-24.md` §5 (the fourth, NAIN, was
settled by P31):
1. **The architect drafts the card text from the papers; the owner rewrites or
   approves every card.** Draft: `docs/onboarding-cards-draft.md` (to come, on
   `main`). No card ships unapproved.
2. **Bundled samples: Barcelona's Ciutat Vella and Intramuros**, walkable,
   study 800 m, R400 + R800.
3. **The deformed wheel is an optional card**, off the default path.

## Step 5 — the onboarding tutorial (P29), for build 41

**The spec is the design study** (`docs/onboarding-tutorial-design-2026-09-24.md`
§3–4); this section settles what it left open. App work only.

1. **Cards are data** — `app/assets/onboarding/cards.json`: per card an id,
   title, body, source line, the control it points at (a named anchor on the
   results screen), what the screen shows (measure and radius; depth from the
   guessed street; satellite strength; the "high in both" highlight), the
   question, and `optional`. If the architect's draft is on `main` when you
   start, use it; otherwise the design's §3 table. Either way every card carries
   `"approved": false` until the owner has approved it — the app ignores the
   field; the change summary reports it. **Update, 24 Sep ~19:30 — the owner
   approved the architect's drafts provisionally, all cards** (*"Approved
   provisionally"* — *"For all"*): use `docs/onboarding-cards-draft.md` as
   written, every card `"approved": "provisional"`; its three open choices stay
   as drafted (dual city out, NACH shop levels out, no *Social Logic of Space*
   credit). Step 5b is only needed if he rewrites a card.
2. **Entry.** It replaces today's one-screen onboarding on first run (that
   screen's words become the first card), is re-openable from Credits
   (*Tutorial*), and is never shown again once finished or skipped — the
   existing `Documents/onboarded` flag, so people who already have it are not
   interrupted.
3. **Location.** One plain sentence before the system prompt, the policy's own
   words (the coordinate stays on the device; the map around it is downloaded,
   as for any study), then `currentLatLon()`. Granted: a normal **walkable pin
   study at that spot — study 800 m, R400 + R800, no Rn** — through the normal
   pipeline, the real download and progress screens; card 1 is taught while the
   map comes in. Declined, failed, or no network: the **sample chooser**, saying
   why. The privacy policy (`docs/play/privacy-policy.md`) describes location
   only for the location *button*: add the tutorial to that sentence. Do not
   publish it.
4. **Samples.** Two finished walkable studies, bundled as transfer zips
   (`app/assets/samples/`) and installed with `transfer.dart`'s import — the
   code AirDrop already uses — the first time the tutorial needs one. **Made by
   the app's own pipeline code, headless** (a tool test or script, never the
   GUI), from fixed extracts, never the owner's app folder: Intramuros at the
   owner's study pin 14.5908, 120.9762 from the published Manila cells
   (`~/Dropbox/LRP48GBMiniWorking/ss-extracts/cells`, the app's own input for
   the Philippines); Ciutat Vella at Plaça de Sant Jaume, about 41.3826, 2.1771
   (confirm by the street names around it) from
   `~/dev/ssa-walkable-data/barcelona.json`, which covers the 1.6 km reach.
   Engine at this branch, so NAIN is (NC + 2)^1.2 / TD and stamped;
   OpenStreetMap's ODbL credit travels in the zip and shows on screen. The
   generator stays in the repo so a sample can be rebuilt. **Report each zip's
   size; if either is over 3 MB, stop and report before bundling.**
   **A sample never overwrites a study the analyst has** (an Intramuros walkable
   study at that pin is plausible for this owner): choose how a sample's id
   avoids that, and say how it syncs — not to iCloud unless it is kept.
5. **The guided layer** sits on the real results screen, phone and wide
   layouts both, pointing at the real controls: Next, Back, *Skip tutorial* on
   every card. Card 1's tapped street is remembered and marked on cards 2 and
   4. Card 6 switches NACH and NAIN over the satellite at the existing strength
   control — **no side-by-side view**. Card 7's "high in both" is the segments
   in the **top class of both NACH R400 and NAIN R400 by the legend's own
   quantile code** (`AtlasData`) — the one new drawing, tutorial-only. The
   deformed wheel sits after the last card as *One more idea*. At the end:
   *Keep this study* / *Delete it* / *Drop your own pin*.
6. **Tests:** every card's anchor exists in both layouts (390×844 and
   1600×1000); next / back / skip; finishing sets the flag and it does not come
   back; re-open from Credits; location declined → sample chooser; fetch
   failure → sample, with the reason; the guessed street survives to card 4;
   "high in both" equals `AtlasData`'s top classes; no overflow at 390×844 with
   text scale 1.3 (step 1's lesson); a sample import never overwrites an
   existing study; nothing reads the owner's app folder.

**Rules:** `core/` 0 files (`analyze.rs` keeps only `nain()`); no native
changes (geolocator is already in); `pubspec.yaml` gains only its assets
entries — version NOT bumped; nothing built, installed or published; no GUI;
gate: analyzer clean, app suite three times. Report in
`docs/round41-step5.md`: the sample sizes, the bytes the app grows by, and
anything you could not verify without a device (the location prompt itself).
Then step 5b swaps in the owner-approved text; then the build-41 change
summary.

## Review — step 5 (architect, 24 Sep, `round41` at `5aa952c`) — the tutorial ACCEPTED; one small fix with step 6

**Stopped where the brief said, and asked.** The Intramuros sample came out
at 6,753,006 bytes, over the 3 MB limit, because a Manila pin study assembles
two whole 0.05° cells (19,264 segments for 1,195 in study). The architect
ruled the cut to the study's 1.6 km fetch box, the same as Ciutat Vella.

**Gated on the exact commit in a separate checkout:** engine 194 tests native
+ Intel, analyzer clean, app suite **247 passed / 7 skipped, three runs of
three** (was 223). `core/`, `app/ios`, `app/macos` 0 files since step 4b;
`analyze.rs` diff hash unchanged (`1703d18b8469`); `pubspec.yaml` gains only
its two asset folders, version not bumped.

**The samples, re-made here with the committed generator:** both ways for
Intramuros, cut (1,686,322 bytes) and whole-tile (6,753,023) — the same 1,195
in-study streets by geometry and **0 of their 11,950 values different** (NC,
TD, CH, NACH, NAIN at R400 and R800), by this seat's own comparison. The
shipped zips' `engine_out.json` equal the regenerated ones byte for byte, for
both samples; the only other differences are save times in `meta.json` and
the order of Intramuros's 94 cleaning marks (the same marks). Both stamp
walkable, 800 m, R400 + R800, no Rn, `nain_formula` (NC+2)^1.2/TD, the map's
source and timestamp, and the ODbL credit.

**The card text is the owner's, word for word:** all eleven bodies and
questions, and the optional deformed wheel, equal the provisionally approved
draft; every card `"approved": "provisional"`.

**The iCloud catch is closed properly:** one rule (`studySyncs`) that every
push passes through, and the pull side refuses `sample_` ids, dot-folders and
a held tutorial study; the Library and the Regions pin list skip half-unpacked
folders. The privacy policy's location paragraph now covers the tutorial,
accurately; still unpublished.

**Found on the way, a build-40 gap:** the route and depth tools were missing
from the iPad/Mac layout; now in the wide sidebar (additive).

**Back with step 6 (small):** the coder's own known gap — if the app is killed
mid-tutorial, the tutorial's study stays in the Library held off iCloud with no
way out. Its Library card gets *Keep this study* / *Delete it*.
**Not verifiable without a device, for the change summary:** the location
prompt, the hand-over from the progress screen to the tutorial, satellite tiles
on card 6, phone timing.

## Review — step 6 (architect, 25 Sep, `round41` at `67e7b84`) — ACCEPTED; the change summary goes to the owner

Gated on the exact commit in a separate checkout: engine 194 tests native +
Intel, analyzer clean, app suite **249 passed / 7 skipped, three runs of
three**. Nothing frozen touched (`core/`, native, `app/assets`, `pubspec.yaml`
0 files since step 5).

**The held tutorial study:** its Library card is marked *TUTORIAL — NOT KEPT*;
the long-press menu offers *Keep this study* (lifts the hold, so it syncs like
any study) and *Delete it*, which refuses any study the tutorial did not make.
The menu now scrolls (it overflowed a 390 × 844 phone by 18 px with the two
extra rows). Two tests.

**`docs/build-41-change-summary.md`, read against every review above:** the
NAIN figures (32% / 9.6% / 4.7% / under 2% / none; 77.5% and 98.5% of the top
tenth), the samples (1,686,323 and 2,670,580 bytes; 0 of 11,950 values changed
by the cut), the squares (326; 42,056 → 43,070), depthmapX 8 of 8 within
1e-4, the Paris region's 12 minutes — all as reviewed. Two claims checked in
the code rather than taken: the atlas and the exports name the NAIN formula;
the region dialog says before it runs that cleaning is not in its estimate.
What is not in build 41 and what no device has checked are stated plainly.
The coder disclosed that it briefly emptied the summary with a bad shell
command and rewrote it in full before committing; the committed file is
complete.

## OWNER'S APPROVAL, 25 Sep — build 41

*"Yes proceed"* — on `docs/build-41-change-summary.md` (round41 `67e7b84`).
**Covered:** merge `round41` into `main`; `pubspec` 1.0.0+40 → 1.0.0+41; the
engine rebuilt for iOS and Mac; iOS archive; Mac sign, notarize, staple, DMG;
then the TestFlight upload — **after this seat has checked the exact built
files**, as for build 40, and after its own announced launch check of the Mac
app. **Not covered, still his separate yes:** publishing the Mac DMG and
`mac-latest.json` on `ss-extracts` (from build 41 the Mac app announces its own
updates, so publishing the manifest notifies users); anything Android.
The owner will try the tutorial on a device (Credits → Tutorial) once build
41 reaches TestFlight — the parts no test here can reach.

## BUILD 41 SHIPPED to TestFlight, 25 Sep (architect's verification)

`main` at `dfc7f00` (merge `05a124a` + version 1.0.0+41). The merge changed
`analyze.rs` against pre-merge `main` by exactly the ruled `nain()` diff
(hash `1703d18b8469`); the merged tree equals the reviewed round41 tip plus
this seat's docs.

**iOS — VALID on TestFlight** (`tools/asc-status.py 41`, this seat's own run:
uploaded 04:06). The uploaded file is the one verified here, not a re-export
(`upload-ios.sh` deletes the IPA and exports again, so it was not run; the
coder uploaded with its final `altool` command after re-confirming the hash):
`SpaceSyntaxApp.ipa`, 28,286,763 bytes, sha256 `73b937ea…31ef`; build 41,
1.0.0, `dev.leandrop0x.foreground`; 9/9 engine exports; Apple Distribution
with the *SpaceSyntaxApp App Store* profile (no device list,
get-task-allow false); iCloud key-value entitlement with its value; both
samples and `cards.json` inside, byte-identical to the reviewed assets.

**Mac — built, notarized, stapled; NOT published** (the owner's separate
yes): `SpaceSyntaxApp-41.dmg`, 30,280,992 bytes, sha256 `ea6291e8…1e43`;
stapler and `spctl` (Notarized Developer ID) on the DMG and the app inside;
engine `x86_64 arm64`, 9 exports per slice; sandbox, network client, location
and iCloud entitlements; samples inside. **Launched from the read-only mount,
announced and with the owner's yes**, for about 40 s, then quit cleanly — no
crash report. `log show` returned nothing at all from this seat, the control
included (no line of any process in the last minute), so the amfid log was
**not** read; the launch itself is the evidence, since the -413 failure stops
the app at exec.

**Open with the owner:** the device check (Credits → Tutorial, on a phone and
on the Mac, the location prompt and the hand-over); publishing the Mac DMG
and `mac-latest.json`; the privacy policy's home; the motorway switch; P30.

**OWNER'S APPROVAL, 25 Sep — publish the Mac build:** *"Publish the Mac also"*.
Covers: release `mac-41` on `leandrop0x/ss-extracts` with the verified
`SpaceSyntaxApp-41.dmg` (sha256 `ea6291e8…1e43`), then `mac-latest.json` on
`mac-latest` pointing at it — which makes every build-40 Mac announce build
41. Order: the DMG first, its GitHub digest checked equal to the verified
file, only then the manifest. `mac-40`, `mac-38` and the map-cell tags stay.

**MAC BUILD 41 PUBLISHED, 25 Sep — verified from outside by this seat.**
Release `mac-41` ("Latest"): `SpaceSyntaxApp-41.dmg`, 30,280,992 bytes;
GitHub's digest and a fresh public download both sha256 `ea6291e8…1e43`, and
the download is byte-identical to the file verified and launch-checked here.
`mac-latest.json` (333 bytes) serves build 41, short 1.0.0, the `mac-41` URL
and that sha256, so every build-40 Mac now announces build 41. `mac-40`
(`79080a61…e576`), `mac-38` (`88a9faa1…da7a`) and the five map-cell releases
unchanged. The coder saw the old manifest from a cache for about a minute
after the upload; this seat's fetch, later and cache-busted, got the new one.
