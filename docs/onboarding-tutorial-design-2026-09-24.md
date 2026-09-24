# A first study of your own neighbourhood — onboarding design study, 24 September 2026

**Owner, 24 Sep:** *"can we study how to create an onboarding/tutorial session
using a persons current location — can we introduce concepts like centralities
etc to explain these are in space syntax theory"*, and *"review the space
syntax literature and use that as the onboarding narrative framework"*.
Punchlist P29. **A design study — no code yet.** The concept text is the
owner's to write or approve; everything below that paraphrases the literature
was read from the sources named, in this session, not recalled.

---

## 1. What exists today

- **One static screen, shown once** (`onboarding_screen.dart`, gated by a
  `Documents/onboarded` flag in `studies_screen.dart:85`): a headline, four
  short explanations — how the network is fetched and cleaned; NACH and NAIN in
  one sentence each; radius; gates — and *Drop your first pin*. Nothing the
  newcomer does on it touches their own place.
- **Location** already exists (`location.dart`: permission, a 20-second fix,
  plain-language failures) and is already covered by the privacy policy — the
  coordinate stays on the device; the map area it chooses is requested from the
  map services, as for any study.
- **The tools a tutorial can point at all exist:** radius chips, NACH/NAIN, tap a
  street for its values, the route and depth tools, and — from round 41 — a
  legend that states each colour's value range.
- **The user guide already carries reviewed wording** for the two measures
  (§5): NACH as *through-movement potential*, NAIN as *to-movement potential*,
  *central in the turning sense, not the distance sense*. The tutorial should
  start from that wording, not replace it.

## 2. What was measured

**A first study can run in seconds.** Walkable, study area 800 m, radii 400 and
800 m, no Rn — `ss-cli` on the Mac (M-series mini):

| place | time | peak memory |
|---|---|---|
| Tokyo, Shibuya | 1.0 s | 50 MB |
| Venice | 3.5 s | 34 MB |
| Barcelona, Ciutat Vella (dense) | 4.1 s | 49 MB |

A phone is slower, and has **not** been measured — assume several times, still
well under a minute. **The map download is the slow part**, not the analysis: a
region cell that is pre-built (the Philippines today) arrives in seconds; an
OpenStreetMap fetch elsewhere can take tens of seconds. So the tutorial starts
the download the moment the location arrives and teaches its first idea while
the map comes in.

## 3. The narrative framework, from the literature

Read for this study: Hillier, *Space is the Machine* (1996, 2007 edition);
Hillier, Penn, Hanson, Grajewski & Xu, *Natural Movement* (1993); Hillier &
Vaughan, *The City as One Thing* (2007); Hillier & Iida, *Network and
Psychological Effects in Urban Movement* (2005); Hillier, Yang & Turner,
*Normalising Least Angle Choice in Depthmap* (JOSS 3(2), 2012); Hillier,
*Centrality as a Process* (1999); the *Space Syntax Methodology* textbook. All
from the owner's UCL SSAC course mirror, plus the 2012 paper from CORE.

Each step is one idea, shown **on the newcomer's own streets**, ending in a
question they can answer by looking. Each card names its source, in a line —
a newcomer should leave knowing this is a body of research, not an app's
opinion.

| # | the idea | from | what they see | what they're asked |
|---|---|---|---|---|
| 1 | **Space is part of what people do, not a backdrop to it.** What matters is not one street but the relations among all of them at once — the *configuration*. | Hillier & Vaughan 2007; *Social Logic of Space* | their streets drawn as the analysis sees them: a network of segments, joined at junctions, while the map finishes downloading | *"Which street do you think is the most connected here?"* — they tap one; it is remembered for step 4 |
| 2 | **People move by angle, not by distance.** Across sixteen observed areas, vehicular and pedestrian, the simplest-geometry routes predicted real movement best in eleven and fewest-turns in the other five, marginally; plain distance never did. | Hillier & Iida 2005 | the **depth tool** from the street they tapped: depth spreading outward by turns, not by metres | *"Is the street two turns away 'closer' than the one 200 m straight ahead?"* |
| 3 | **Every trip is two things: a destination chosen, and the spaces passed through on the way.** | Hillier & Iida 2005; Hillier, Yang & Turner 2012 | the two measures introduced as that pair | — |
| 4 | **To-movement — integration (NAIN).** How easy a street is to get *to* from everywhere else within reach. | same | NAIN at R400 on their map; the legend with its values; their step-1 guess marked | *"Is your guess red?"* |
| 5 | **Through-movement — choice (NACH).** How often a street lies on the simplest routes *between* other places. | same | NACH at R400 | *"Which of these streets would you avoid on a quiet evening walk — and which would you open a shop on?"* |
| 6 | **Natural movement.** A large share of the movement on each street is set by the grid itself, before any shop or station is there to attract it. | *Space is the Machine*, ch. 4; Hillier et al. 1993 | NACH and NAIN side by side, and the satellite image faded in beneath | *"Do the red streets match where it's busy?"* |
| 7 | **The movement economy — centres are made, not placed.** Uses that seek movement settle where it is and bring more, so centres grow where the grid already gathers people. | Hillier & Vaughan 2007; Hillier 1999 | the streets high in **both** measures picked out | *"Is there a high street or a market among them?"* |
| 8 | **Scale — the dual city.** One process gathers people and looks alike across cultures; another shapes local, residential life and differs everywhere. Shorter radii pick out the cores of *urban villages*; longer ones the structure that joins them. | Hillier & Vaughan 2007 (their own figure: choice for trips of any length, then trips up to 1.25 km) | the radius chips: R400 → R800 → (R2000 on a larger study) | *"Which red streets stay red when you zoom out to the city — and which were only local?"* |
| 9 | **What this is and isn't.** A model of the *potential* the street network creates — not a count of people. Attractors, land use, safety and culture all matter; natural movement is defined as what remains once they are set aside. | *Space is the Machine*, ch. 4 | — | — |
| 10 | **Now your own study.** | — | *Keep this study* or *Delete it*; *Drop your own pin* | — |

The **deformed wheel** (*Space is the Machine*: a hub of strong streets near
the centre, spokes to the edge, part of a rim, residential areas in between) is
a strong optional step 8b for towns and small cities, where it shows at a glance.
It is omitted by default because in a dense metropolitan core at R400–R800 it
often won't read.

## 4. How it works

- **A guided layer on the real results screen**, not separate slides: coach
  marks that point at the actual chips, legend and tools. The newcomer learns
  the app they will use, and the tutorial cannot drift from it.
- **Location is asked for, not assumed.** One sentence before the system prompt:
  *your location stays on this device; the map around it is downloaded, as for
  any study* — matching the policy. **Declining is a first-class path:** a
  **bundled sample** runs the same tutorial with no network and no permission.
  Proposed samples: Barcelona's Ciutat Vella and Intramuros, walkable, R400/R800
  — about a megabyte of results each; OpenStreetMap-derived, so the ODbL credit
  travels with them.
- **Small and fast by construction:** walkable, study 800 m, R400 + R800, no Rn.
  Nothing larger — a first run that takes minutes loses the newcomer.
- **Skippable at every step**, re-openable from Credits / Help, and never shown
  again once finished or skipped. The existing one-screen onboarding becomes
  its first card.
- **Offline or failed fetch:** fall back to the sample and say why.
- **The text is data** (one file of cards: title, body, source, what to point
  at), so the owner can edit the wording without touching code.

## 5. Decisions for the owner

1. **Who writes the card text.** Proposed: the architect drafts from the
   sources above, the owner rewrites or approves every card. The theory has to
   be right, and stated in his voice.
2. **Which samples to bundle** — proposed Ciutat Vella and Intramuros.
3. **Whether the deformed wheel step is in the default path.**
4. **Settle the NAIN convention first** — see below. The tutorial's step 4 shows
   NAIN at R400, which is exactly where the convention changes the map.

## 6. Found on the way — the NAIN formula, from the primary source (decision needed)

The methods spec (§8.2) recorded in August that *"no open copy of Hillier, Yang
& Turner (2012) is obtainable"*, so the owner ruled for `NC^1.2/(TD+2)` from the
QGIS toolkit and the training platform, with `NC^1.2/TD` exported alongside. An
open copy is on CORE (`core.ac.uk/download/16255392.pdf`). Its **Appendix 2**
(Hillier & Yang, JOSS 3(2) p. 191) gives:

- **NACH = log(ACH + 1) / log(ATD + 3)** — equation (2). **Exactly what the
  engine computes.**
- **NAtd = ATD / (NC + 2)^1.2**, NAIN its reciprocal — equation (3):
  **NAIN = (NC + 2)^1.2 / ATD.** The +2 is on the **node count**, to avoid the
  reciprocal of zero when Depthmap reports NC = −1 for a segment longer than
  the radius (p. 192). The main text's simpler `NC^1.2/TD` is the same measure
  without that guard.

**Neither of the engine's two columns is the appendix formula.** It matters
exactly where walkable studies live. Measured on the owner's Alabang walkable
study (2,713 in-study segments), engine `NC^1.2/(TD+2)` against the paper's
`(NC+2)^1.2/TD`:

| radius | median node count | segments changing colour class | top-10% streets in common |
|---|---|---|---|
| **R400** | 43 | **32%** | 77.5% |
| R800 | 128 | 9.6% | 93.4% |
| R1200 | 261 | 4.7% | 97.0% |
| R2000 | 730 | 1.7% | 98.5% |
| Rn | 34,696 | 0% | 100% |

`nain()` is one line in `analyze.rs`. The traversal and every stored NC, TD and
CH are untouched by any choice here; only the derived column changes. The
options — the paper's formula as primary, both others kept as exported
alternatives, or no change — are the owner's ruling to make.
