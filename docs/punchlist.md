# SpaceSyntaxApp — Punchlist (build 11)

**What has been done, in plain English.** Written 2026-08-22.
Build 11 = version 1.0.0(11), ship gate 9/9 symbols, all 19 engine tests green.

---

## Part 1 — What build 11 fixes and adds

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 1 | **Conservative cleanup (new default)** | The app now only breaks streets at intersections, repairs genuine gaps, and removes duplicate lines. It no longer trims, collapses roundabouts, or deletes slip roads unless you ask. What OpenStreetMap drew is what you analyse. | Done |
| 2 | **T-junction repair** | OpenStreetMap often draws a side street stopping 5–15 m short of the road it joins, with no connecting point, because wide roads are drawn as a single centre line. The app now detects these and connects them — but only when the street clearly points at the junction, so a cul-de-sac behind a wall is never wrongly welded to the road outside. 131 repaired in the Alabang test area. | Done |
| 3 | **Fewer broken ends than the raw data** | In the Filinvest test frame: raw OpenStreetMap has 109 dead ends, the old cleaner produced 204, the new one produces 104. The cleaner now repairs more than it removes. | Done |
| 4 | **Twin-carriageway merging switched off** | This was the rule that chopped your networks. Both sides of a divided avenue are now kept as drawn, which matches what the QGIS Space Syntax Toolkit actually ships. A proper corridor-based merge is planned. | Done |
| 5 | **Loop-eating bug fixed** | The engine had been silently deleting closed loops and roundabout rings whenever it merged junctions — 15 km of street disappeared in one test run. | Done |
| 6 | **Cleanup editor** | You can now correct the graph by hand: **link** two points, **extend** a cut-off street along its own direction until it meets the next one, **unlink** a crossing that is really a flyover, and **gate** a street. | Done |
| 7 | **Corrections are permanent and auditable** | Every correction is saved with the study, replayed automatically on every re-run, and written into the audit log. Your judgement is recorded, not hidden — which is what makes the results defensible to other researchers. | Done |
| 8 | **Original vs Cleaned toggle** | One button flicks the map between the network as mapped and the network after cleaning, in the same view, so you can see exactly what changed. | Done |
| 9 | **Review before cleaning** | The Inspect button is available straight after Load, so you can examine the raw network before any rule touches it. | Done |
| 10 | **Map markers and legend** | Junctions show as dots, dead ends as diamonds, your unlinks as circles, your gates as boxes, your links and extensions as coloured connectors — with a legend. | Done |
| 11 | **Satellite underlay and street labels** | Both the cleanup views and the small pipeline preview can show satellite imagery underneath, and street names can be toggled on. | Done |
| 12 | **Route tracing (new)** | Tap two streets and the app draws the *simplest* route between them — the one with least turning — and tells you the cost: turns, kilometres, number of segments. | Done |
| 13 | **Angular depth (new)** | Tap one street and the whole network colours by how far every other street is from it *in turning*. The clearest demonstration of what this analysis actually measures. | Done |
| 14 | **Live progress during analysis** | The long stage now shows "13,192 / 30,192 origins – 44%" with a progress bar, and the map colours in as it computes. | Done |
| 15 | **Gate recompute no longer looks frozen** | It was never frozen; it was silently recomputing everything. It now shows progress. | Done |
| 16 | **Export no longer crashes** | The export bundle was being compressed on the screen's thread, so iOS killed the app for being unresponsive. It now happens in the background. | Done |
| 17 | **Screen stays awake during analysis** | iOS suspends and then kills apps that go to the background mid-computation. This was probably your most common mystery crash. | Done |
| 18 | **Opening a saved study no longer freezes** | Large studies are 25–100 MB of data; reading it now happens off the screen's thread. | Done |
| 19 | **Honest cleanup report** | Every removal is now counted and logged, including 33 km that used to vanish without trace. | Done |
| 20 | **Credits screen** | "Standing on shoulders": the research this app is built on, the software it learns from (with depthmapX's full author lineage), and the data it uses. | Done |
| 21 | **NAIN formula corrected** | Now `NC^1.2 / (TD+2)`, matching the QGIS toolkit and Space Syntax's own training material, per your ruling. | Done |
| 22 | **Tulip and choice corrected to match depthmapX exactly** | Found by reading depthmapX's source: the angular bin arithmetic and the no-halving convention for choice. | Done |
| 23 | **Oracle version pinned** | depthmapX resumed development after five dormant years and its 2026 releases changed results. We now validate against v0.9.1 by name, verified at source. | Done |

> **Important:** because of items 1, 2, 21 and 22, numbers in build 11 are **not directly comparable** with studies you ran on builds 7–9. Re-run rather than compare.

---

## Part 2 — Known limitations in build 11

| # | Limitation | Plain English |
|---|---|---|
| L1 | Gates can still be placed on the results screen | They should live only in the cleanup stage now. Both work; it is untidy. |
| L2 | Route tracing needs a fresh run | Tracing works when you reach results through the pipeline. Studies reopened from the library cannot trace yet. |
| L3 | No PDF atlas yet | The export bundle (CSV, GeoJSON, cleaning log, manifest) works; the printed atlas does not exist yet. |
| L4 | No rotunda-undo tool | If the simplified preset over-collapses a roundabout, there is no one-tap undo. Use the conservative preset. |
| L5 | No orphan checkpoint step | The stepped analysis does not yet stop to show you stranded fragments for repair. |
| L6 | Corrections are not in the export bundle | They are saved with the study and audit-logged, but not yet written into the exported files. |
| L7 | Numbers are "plausible, not validated" | Until your staff's depthmapX checking rig runs, the values are internally consistent but unverified against the oracle. This is the credibility gate. |
