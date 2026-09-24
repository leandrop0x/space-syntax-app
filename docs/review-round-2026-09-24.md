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
