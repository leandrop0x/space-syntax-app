# SpaceSyntaxApp — Roadmap

**Where we go from here.** Updated 2026-08-22, after build 13.
Each row says what it is in plain English, why it matters, and what it costs.

---

## Shipped since the last roadmap

R8 (PDF atlas), R5 (study rename, in part), R10 (bundles across devices), R14 (crash resilience
and resume) and R15's engine-side work are **done** and have moved to the punchlist. R15's remaining
step is a single upload. What follows is what is left, re-ordered by what the last round of testing
actually exposed.

---

## Tier 0 — The credibility gate

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R16 | **The checking rig** (issue #1) | Your staff's depthmapX comparison harness: run the same network through both, compare the numbers. | Until this runs, every value the app produces is "plausible, not validated". No feature matters more for community acceptance, and nothing else on this list can substitute for it. | Staff task |

## Tier 1 — Confirmed, next up

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R18 | **Straighten tool and transparency layers** (issue #27) | Two related things. First, a straighten tool beside extend, for streets OpenStreetMap has drawn with a spurious kink — a kink is turning cost, and turning cost is what this method measures, so a bad kink can send a route on a genuine-looking detour. Second, two review layers before analysis: the raw network over satellite, then the cleaned network with every link, unlink, gate and extension marked. | The straighten tool fixes a real source of wrong answers. The layers are how you *show* a space syntax audience what the cleaning did — for a method whose credibility rests on the cleaning, that transparency is the argument. | Medium |
| R1 | **Gate counts and best-fit radius** (issue #20) | Stand at a street corner, tap a counter as people pass, and the app tells you which radius of analysis best predicts what you counted. Follows the UCL/Space Syntax observation protocol: at least 25 gates, 2.5 minutes each in busy areas, rounds walked in alternating directions. | This is the community's *actual* workflow — the app currently does step 2 of a ten-step method, and steps 4–9 are observation and correlation. No other tool does this on a phone, and it turns the app from a calculator into a research instrument. | Large |
| R2 | **Attraction reach from map features** (issue #22) | Beyond "where is movement potential", answer "what can you actually reach from here" — shops, schools, transit, parks within a given walking radius. | The growth edge of the field (Place Syntax / Chalmers). The input data is already inside the extracts we download, so it costs computation, not new sources. | Medium |

## Tier 2 — High value, low cost

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R3 | **More measures from the same computation** (issue #19) | Add Integration, Connectivity and Mean Depth — all derivable from numbers we already compute. | Integration is still the single most-reported measure in the literature (~58% of studies); Connectivity ~47%. We are throwing them away. | Small |
| R5b | **Library polish: first-run, thumbnails, sorting** (issues #13, #17) | Go straight to the pin screen on a fresh install; show studies as a grid of little maps, two per row, with a list toggle; sort by name or date. Asked for, still outstanding. | Daily usability, and the first thing a new user meets. | Small |
| R6 | **NACH threshold filter** (issue #13) | Highlight every segment above a chosen NACH value across all radii — e.g. 1.35 and above — to reveal the persistent structure. | This is literally the "foreground network" idea, and it suits the app's name. | Small |
| R7 | **Corrections in the export bundle** (issue #12) | Write your links, extends, unlinks and gates into the exported files. | Reviewers can then see and reproduce your judgement calls from the export alone. Also builds the dataset for R12. | Small |
| R15 | **Publish the pre-built map cells** (issues #11, #12 data) | Upload the 1,027 cells covering 14 Philippine regions (79 MB) that are already built and sitting on disk. | Instant setup across those regions instead of waiting on OpenStreetMap servers. | Small — one upload |
| R4 | **Segment-length weighting** (issue #19) | Make results insensitive to how finely a street happens to be chopped up in the data. | A 2026 peer-reviewed study found angular *choice* is fragile at small radii precisely because of this. This is the field's own fix. | Medium |

## Tier 3 — Deliverables and interoperability

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R9 | **Open cleanly in QGIS and depthmapX** (issues #14, #23) | Column names and files that other space syntax software recognises, with ready-made map styling. | Makes our output citable and droppable into anyone else's pipeline instead of a private format. | Small |
| R11 | **Comparison screen** (issue #15) | Two studies side by side with a statistic, not just a visual flip — gates on vs off, pedestrian vs vehicular. | This is the shape of your Alabang gated-exclusion study. | Medium |

## Tier 4 — Research and infrastructure

| # | Work | Plain English | Why it matters | Effort |
|---|---|---|---|---|
| R13 | **Corridor-based dual-carriageway merge** (issue #9) | Merge divided avenues properly — by collapsing the sliver between the carriageways, not by pairing lines. | The correct version of the rule that caused the network damage. It is what the state-of-the-art tools do, and what the QGIS toolkit's authors designed but never finished. | Large |
| R12 | **Learning from your corrections** (issue #16) | Every correction you make is a labelled example. Accumulate them, then let the app propose corrections for your approval. | Gets you out of the graph-janitor role without ever making silent changes. | Large / research |
| R17 | **Research wiki** (issue #24) | A structured index of the space syntax literature — 5,091 works harvested so far — with summaries and a "what is contested" section. | Grounds every methods decision in citable sources, and is useful in its own right. | Ongoing background |

## Explicitly not planned

Axial maps and all-line generation (historical — the field moved on); full urban-scale visibility
graph analysis and agent modelling (needs a different data model and far more compute than a phone
has); building-interior analysis (alive, but a different product). One cheap exception worth
prototyping later: **tap-to-isovist** — tap a point, see what is visible from it.
