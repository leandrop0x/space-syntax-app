# SpaceSyntaxApp — Punchlist (build 13)

**What has been done, in plain English.** Updated 2026-08-22.
Build 13 = version 1.0.0(13), ship gate 9/9 symbols verified on the shipped binary, all engine tests green.

Builds 12 and 13 were cut on the same day. Build 12 added the printed atlas; build 13 adds
everything from "cross-device" onwards below, plus the route-rendering fix.

---

## Part 1 — New since build 11

### The printed atlas (issue #8 — was the biggest gap)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 24 | **PDF atlas export** | A proper printed report: cover, method note, then one A4 landscape map per measure and radius — the NACH sequence first, then NAIN. This is how findings actually reach clients, officials and reviewers. | Done |
| 25 | **Faded satellite underlay on every map** | The street network is drawn over a dimmed satellite photograph, so a reader who does not know the area can still see where they are. | Done |
| 26 | **North arrow and scale bar** | On every map page, so the sheets stand on their own once printed and separated. | Done |
| 27 | **Site pin with label** | The location you pinned is marked with a white pin and its name, so the reader can see what the study is centred on. | Done |
| 28 | **Imagery always fills the frame** | Earlier drafts left grey margins where the cached tiles ran out. The atlas now takes whatever zoom level the cache actually holds and crops to fill. | Done |
| 29 | **Coordinates kept as data when a study is named** | Naming a study no longer loses its position. The name is the title; the coordinates and the EPSG code appear in the data block. | Done |
| 30 | **Page numbers and consistent attribution footers** | Every page carries the same OpenStreetMap and imagery attribution, and its number. | Done |

### Doing real work on a phone without losing it

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 31 | **Milestone saves during analysis** | The long stage now writes a checkpoint as it goes. Work is no longer all-or-nothing. | Done |
| 32 | **Resume after a crash** | If iOS kills the app at 62%, the next run offers to resume from the last milestone instead of starting over. Verified by killing the app mid-run on purpose. | Done |
| 33 | **Analysis sub-steps** | The long stage now names what it is doing — building the segment map, running the angular traversal, finalising choice — instead of showing one opaque bar. | Done |
| 34 | **Size pre-flight with informed consent** | Before downloading anything, the app asks iOS how much memory it may actually use, estimates the study from its segment count and radii, and tells you the risk in plain words. It does not stop you. You decide, and the milestone saves make a big run survivable. | Done |
| 35 | **Study rename** | Studies are named, not labelled with GPS coordinates. | Done |

### Working anywhere, on more than one device

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 36 | **Map regions, worldwide** (issue #25) | Download an area once — anywhere on earth, 5 to 60 km across — and work offline from it afterwards. The app is no longer effectively Philippines-only. | Done |
| 37 | **Cross-device transfer** (issue #26) | Send a study, or just a pin, to another device. Fieldwork on the phone, writing up on the iPad. | Done |
| 38 | **Projection adapts to wherever you are** | The app picks the correct UTM zone from your pin's longitude and hemisphere. Verified worldwide against an independent geodesic calculation: worst-case round-trip error 0.78 mm. Measurement is always in metres on the ground, never in map units. | Done |

### Correctness

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 39 | **Route rendering fixed** | Traced routes were drawing "slashing" lines that were not in the network. The cause was real: each street's geometry was being joined in stored order, ignoring which end the route actually entered from. The engine now reports the entry end and the route is assembled in travel order. | Done |
| 40 | **Metric route shown beside the angular one** | The simplest route (least turning) and the shortest route (least distance) are drawn together. When they diverge sharply, that divergence is the finding — it is not a bug. | Done |

> **Important:** because of the cleanup and formula changes in build 11, numbers are **not comparable** with studies run on builds 7–9. Re-run rather than compare. Builds 11 → 13 are comparable to each other.

---

## Part 2 — Known limitations in build 13

| # | Limitation | Plain English |
|---|---|---|
| L1 | **Numbers are "plausible, not validated"** | Until the depthmapX checking rig runs, values are internally consistent but unverified against the oracle. **This remains the credibility gate** — it matters more than anything else on the roadmap. |
| L2 | **No straighten tool** (issue #27) | The cleanup editor can link, extend, unlink and gate, but cannot straighten a street that OpenStreetMap has drawn with a spurious kink. A kink adds turning cost and can push a route onto a genuinely odd detour. |
| L3 | **No before/after transparency layers** (issue #27) | You cannot yet show a reader the raw network and the cleaned network, with every edit marked, over the satellite photo. For a method whose credibility rests on what the cleaning did, this should exist. |
| L4 | **First run does not go straight to the pin screen** | Asked for, not built. The app still opens on an empty study list. The onboarding screen exists but is not wired in. |
| L5 | **No thumbnails, list toggle or sorting** | Asked for, not built. Studies are a plain list, unsorted. |
| L6 | **No NACH threshold filter** | Highlighting everything above e.g. 1.35 across all radii — the "foreground network" idea the app is named after — is not built. |
| L7 | **Corrections are not in the export bundle** | They are saved with the study, replayed on every run and audit-logged, but not yet written into the exported files, so a reviewer cannot reproduce them from the export alone. |
| L8 | **Pre-built map cells not published** | 1,027 cells covering 14 Philippine regions are built but not uploaded, so those areas still fall back to live OpenStreetMap queries. |
| L9 | **Gates can still be placed on the results screen** | They should live only in the cleanup stage. Both work; it is untidy. |
| L10 | **Route tracing needs a fresh run** | Studies reopened from the library cannot trace routes yet. |
| L11 | **No orphan checkpoint step** | The stepped analysis does not stop to show you stranded fragments for repair. |
| L12 | **No rotunda-undo tool** | If the simplified preset over-collapses a roundabout there is no one-tap undo. Use the conservative preset. |
