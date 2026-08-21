# SpaceSyntaxApp — Roadmap

**Where we go from here.** Written 2026-08-22, after build 11.
Each row says what it is in plain English, why it matters, and what it costs.

---

## Tier 1 — Confirmed, next up

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R1 | **Gate counts and best-fit radius** (issue #20) | Stand at a street corner, tap a counter as people pass, and the app tells you which radius of analysis best predicts what you counted. Follows the UCL/Space Syntax observation protocol: at least 25 gates, 2.5 minutes each in busy areas, rounds walked in alternating directions. | This is the community's *actual* workflow — the app currently does step 2 of a ten-step method, and steps 4–9 are observation and correlation. No other tool does this on a phone, and it turns the app from a calculator into a research instrument. | Large |
| R2 | **Attraction reach from map features** (issue #22) | Beyond "where is movement potential", answer "what can you actually reach from here" — shops, schools, transit, parks within a given walking radius. | The growth edge of the field (Place Syntax / Chalmers). The input data is already inside the extracts we download, so it costs computation, not new sources. | Medium |

## Tier 2 — High value, low cost

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R3 | **More measures from the same computation** (issue #19) | Add Integration, Connectivity and Mean Depth — all derivable from numbers we already compute. | Integration is still the single most-reported measure in the literature (~58% of studies); Connectivity ~47%. We are throwing them away. | Small |
| R4 | **Segment-length weighting** (issue #19) | Make results insensitive to how finely a street happens to be chopped up in the data. | A 2026 peer-reviewed study found angular *choice* is fragile at small radii precisely because of this. This is the field's own fix. | Medium |
| R5 | **Study rename, thumbnails, sorting** (issues #13, #17) | Name your studies instead of reading coordinates; see them as a grid of little maps; sort by name or date; go straight to the pin screen on first run. | Daily usability. | Small |
| R6 | **NACH threshold filter** (issue #13) | Highlight every segment above a chosen NACH value across all radii — e.g. 1.35 and above — to reveal the persistent structure. | This is literally the "foreground network" idea, and it suits the app's name. | Small |
| R7 | **Corrections in the export bundle** (issue #12) | Write your links, extends, unlinks and gates into the exported files. | Reviewers can then see and reproduce your judgement calls. Also builds the dataset for R12. | Small |

## Tier 3 — Deliverables and interoperability

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R8 | **Export suite: PDF atlas and snapshots** (issue #8) | A printable atlas — one page per measure and radius, A4 landscape, NACH pages then NAIN — plus map snapshots with satellite and labels. | This is how findings actually get presented to clients, officials and reviewers. | Medium |
| R9 | **Open cleanly in QGIS and depthmapX** (issues #14, #23) | Column names and files that other space syntax software recognises, with ready-made map styling. | Makes our output citable and droppable into anyone else's pipeline instead of a private format. | Small |
| R10 | **Bundles across devices** (issue #14) | Open the same study on another phone, an iPad, or a Mac. | Fieldwork on one device, writing on another. | Medium |
| R11 | **Comparison screen** (issue #15) | Two studies side by side with a statistic, not just a visual flip — gates on vs off, pedestrian vs vehicular. | This is the shape of your Alabang gated-exclusion study. | Medium |

## Tier 4 — Research and infrastructure

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R12 | **Learning from your corrections** (issue #16) | Every correction you make is a labelled example. Accumulate them, then let the app propose corrections for your approval. | Gets you out of the graph-janitor role without ever making silent changes. | Large / research |
| R13 | **Corridor-based dual-carriageway merge** (issue #9) | Merge divided avenues properly — by collapsing the sliver between the carriageways, not by pairing lines. | The correct version of the rule that caused the damage. It is also what the state-of-the-art tools do and what the QGIS toolkit's authors designed but never finished. | Large |
| R14 | **Crash resilience: resume after interruption** (issue #18) | If the analysis is interrupted, offer to resume at 62% instead of starting over. Warn before starting a study too big for the device. | Long analyses on phones will always be vulnerable; this makes them survivable. | Medium |
| R15 | **Wider map coverage** (issues #11, #12 data) | Publish the pre-built network cells for the 14 Philippine regions already built (1,027 cells, 79 MB). | Instant setup anywhere in those regions instead of waiting on OpenStreetMap servers. | Small — needs one upload |
| R16 | **The checking rig** (issue #1) | Your staff's depthmapX comparison harness. | **The credibility gate.** Until it runs, every number is "plausible, not validated". Nothing else on this list matters as much for community acceptance. | Staff task |
| R17 | **Research wiki** (issue #24) | A structured index of the space syntax literature — 5,091 works harvested so far — with summaries and a "what is contested" section. | Grounds every methods decision in citable sources, and is useful in its own right. | Ongoing background |

## Explicitly not planned

Axial maps and all-line generation (historical — the field moved on); full urban-scale visibility graph analysis and agent modelling (needs a different data model and far more compute than a phone has); building-interior analysis (alive, but a different product). One cheap exception worth prototyping later: **tap-to-isovist** — tap a point, see what is visible from it.
