# Tutorial cards — APPROVED PROVISIONALLY by the owner, 24 September 2026

> **Owner, 24 Sep ~19:30:** *"Approved provisionally"* — *"For all"*. Every card below ships in build 41 as
> written, marked provisional; he may rewrite any of them later (a data change, no code). The three choices at
> the end stay as drafted: the dual city out, the NACH shop levels out, *The Social Logic of Space* not credited.

**For Leandro to rewrite or approve, card by card.** Drafted by the architect
from the sources themselves, read for this draft from the UCL course mirror
(`Fundamental Papers/`) and, for the 2012 paper, from CORE. Every claim below
carries the page it rests on, so each can be checked in a minute. Nothing here
ships until you approve it (P29, round 41 step 5b). Design:
`docs/onboarding-tutorial-design-2026-09-24.md`.

**Sources, short names:** SitM = Hillier, *Space is the Machine* (1996; 2007
ed.). HV07 = Hillier & Vaughan, *The City as One Thing* (2007). HI05 = Hillier
& Iida, *Network and Psychological Effects in Urban Movement* (2005). NM93 =
Hillier, Penn, Hanson, Grajewski & Xu, *Natural Movement* (1993). CAP99 =
Hillier, *Centrality as a Process* (1999). HYT12 = Hillier, Yang & Turner,
*Normalising Least Angle Choice in Depthmap*, JOSS 3(2) (2012). HV07 pages are
the PDF's own; SitM pages are the book's.

**What changed from the design study's table, because the sources said so:**
- Card 2: the angular-movement study was **four London areas**, not sixteen —
  sixteen is the number of tests (four areas × walking/driving × two measures).
- Card 6: natural movement is **not** always the largest share of movement —
  attractors can far exceed it; it is the most pervasive and consistent part.
  The "60–80%" and "three-quarters" figures in the literature are shares of
  the *differences* between streets, not of the total — so no number is used.
- Card 8: *The City as One Thing* shows scale by radius (its Fig. 1.12) and,
  separately, the "dual city"; it never ties the two together, so the card
  keeps scale only. The dual city is left out (your call — see the note).
- Card 9: "safety" is dropped — in SitM safety follows from movement, not the
  other way round; **building density** replaces it (SitM p.123).
- *The Social Logic of Space* is not credited: every copy in the mirror is an
  empty file, so nothing could be checked against it. Add it back from your own
  copy if you want it.
- "Centres are made, not placed" is our phrase, not a quotation from any source.

---

### Card 0 — Welcome
Today's one-screen introduction, unchanged, as the first card (it already
covers how the network is fetched and cleaned, NACH and NAIN in a sentence
each, radius, and gates). **Points at:** nothing. **Question:** none.

### Card 1 — It's the whole network
**Body:** Space is not a backdrop to what people do; it is part of it. What
matters about a street is not the street alone but how it relates to every
other street at once — its **configuration**. The app draws your streets as
the analysis sees them: segments, joined at junctions.
**Source:** Hillier & Vaughan 2007; Hillier 1996.
**Checked:** HV07 p.3 (the two founding ideas; Fig. 1.1 caption), p.2
(relations that take other relations into account); SitM p.1.
**Screen:** the network drawn as segments while the map finishes downloading.
**Question:** *Which street do you think is the most connected here? Tap it.*
(Remembered for cards 2 and 4.)

### Card 2 — People navigate by angles and turns, not metres
**Body:** In four London areas, movement on foot and by car was counted at 356
points and compared with three ways of measuring distance. Routes with the
**least change of angle** matched the counts best in 11 of 16 tests, the
**fewest turns** narrowly in the other 5 — and plain distance in metres never
did best.
**Source:** Hillier & Iida 2005.
**Checked:** HI05 p.487 (four areas: Barnsbury, Clerkenwell, South Kensington,
Knightsbridge; 356 gates; 11 of 16 least angle, 5 fewest turns, "marginally";
metric never best), pp.487–488 (conclusion: geometry and topology, not
metres); HV07 p.8 (the same in brief). *Note for you:* the paper's own tables
show fewest turns winning by only 0.003–0.069 in R², and one table's asterisk
disagrees with its numbers (Clerkenwell pedestrian closeness) — the headline
holds, the margins are small.
**Screen:** the depth tool from the street they tapped — depth spreading by
turns, not by metres.
**Question:** *Is the street two turns away "closer" than the one 200 m
straight ahead?*

### Card 3 — Every trip is two things
**Body:** Every journey is a **destination** chosen and a set of **spaces
passed through** on the way there. Space syntax measures each: how easy a
street is to get *to*, and how likely it is to be passed *through*.
**Source:** Hillier & Iida 2005; Hillier & Vaughan 2007.
**Checked:** HV07 p.7; HI05 p.479; HYT12 p.156; NM93 p.30 (the earliest
statement of the pair); SitM pp.125–126 (origin, destination, spaces between).
**Screen:** the two measures introduced as a pair (NAIN, NACH chips).
**Question:** none.

### Card 4 — To-movement: integration (NAIN)
**Body:** **Integration** measures how easy a street is to reach from every
other street within the radius — how central it is by angle, not by distance.
High integration marks the streets people are most likely to be heading
*to*. The app shows it normalised (**NAIN**), so places of different size can
be compared.
**Source:** Hillier, Yang & Turner 2012; Hillier & Vaughan 2007.
**Checked:** HV07 p.7 and note 2 (integration = closeness = to-movement);
HYT12 p.165 and Appendix 2 eq. (3), pp.191–192 (NAIN = (NC + 2)^1.2 / TD — the
app's formula since your ruling of 24 Sep).
**Screen:** NAIN at R400, the legend with its values, their card-1 guess
marked.
**Question:** *Is your guess red?*

### Card 5 — Through-movement: choice (NACH)
**Body:** **Choice** measures how often a street lies on the simplest routes
*between* all other pairs of streets within the radius. High choice marks the
streets people pass *through*. The app shows it normalised (**NACH**).
**Source:** Hillier, Yang & Turner 2012; Hillier & Vaughan 2007.
**Checked:** HV07 p.7 and note 2 (choice = betweenness = through-movement);
HYT12 p.155, p.160 (normalisation by depth), Appendix 2 eq. (2), p.191
(NACH = log(CH + 1) / log(TD + 3) — exactly the engine's).
**Screen:** NACH at R400.
**Question:** *Which of these streets would you avoid on a quiet evening walk
— and which would you open a shop on?*
*Option for you:* HYT12 p.165 gives tentative NACH levels — shops begin to
cluster around 1.2, a local centre around 1.4, a main centre around 1.5. The
paper does not tie them to a radius, so the draft leaves them out; add them
if you trust them at R400.

### Card 6 — Natural movement
**Body:** Natural movement is *"the proportion of urban pedestrian movement
determined by the grid configuration itself."* It is not always the largest
part — a station or a market can draw far more — but it is the most
pervasive and consistent, and the grid shapes where those attractors
end up, not the other way round.
**Source:** Hillier, Penn, Hanson, Grajewski & Xu 1993; Hillier 1996, ch. 4.
**Checked:** NM93 p.32 (the definition, quoted), pp.31–32 (not always the
largest; most pervasive and consistent), p.31 and Fig. 3 (configuration can
shape attractors; attractors cannot change configuration); SitM p.120.
**Screen:** NACH and NAIN in turn over the satellite image (the existing
strength control).
**Question:** *Do the red streets match where it's busy?*

### Card 7 — The movement economy
**Body:** Uses that need passing trade — shops, cafés, markets — settle where
movement already is, and bring more. So centres grow where the grid gathers
people, at every scale: from a couple of shops and a café to a whole district.
Economics and politics still decide in the end; the grid sets the odds.
**Source:** Hillier & Vaughan 2007; Hillier 1996; Hillier 1999.
**Checked:** HV07 p.14 (movement-seeking uses migrate to movement-rich
places, attract more, and centres form at all scales); SitM pp.125–127;
CAP99 pp.107–108 (centrality as a process; economic and political factors
still decide).
**Screen:** the streets in the top colour class of **both** NACH R400 and
NAIN R400 picked out.
**Question:** *Is there a high street or a market among them?*

### Card 8 — Scale: the radius changes the question
**Body:** The same city reads differently at different scales. For short
trips, the busiest routes pick out the cores of local "urban villages"; for
trips of any length, choice traces the city's main structure — and often the
edges between its areas. Switch the radius and watch which streets stay red.
**Source:** Hillier & Vaughan 2007.
**Checked:** HV07 p.12, Fig. 1.12a (choice for trips of any length) and
Fig. 1.12b (trips up to 1.25 km, the cores of several urban villages); p.11
(the spokes that join areas).
**Screen:** the radius chips, R400 → R800 (R2000 on a larger study).
**Question:** *Which red streets stay red at the larger radius — and which
were only local?*
*Left out, for you to decide:* HV07 p.13's "dual city" — a public process
that tends to look alike across cultures, and a residential one that differs
between regions and even within them. It is a separate idea from radius in
the source, so it would need its own card.

### Card 8b — optional, "One more idea": the deformed wheel
**Body:** Many towns share one pattern of integration: a **hub** of strong
streets near the centre, **spokes** running out to the edge, part of a **rim**,
and quieter residential areas in between. It is common, not universal — and it
reads best in a town or small city, less in a dense metropolitan core.
**Source:** Hillier 1996; Hillier & Vaughan 2007.
**Checked:** SitM ch. 4 note 12, p.137; ch. 9, p.285 (a local version); HV07
pp.9–11 (Apt, Atlanta, Tokyo, London; "not universal"), p.12 (it is an
integration pattern — so shown with NAIN, not NACH).
**Screen:** NAIN at the largest radius the study has.
**Question:** *Can you see a hub and spokes here?*

### Card 9 — What this is, and what it isn't
**Body:** This is a model of the **potential** for movement that the street
network creates — not a count of people. Attractors can outweigh the grid;
building density sets how many people are on foot, road width how many cars;
and culture shapes the forms movement takes. Space syntax sets out what the
grid itself contributes, other things being equal.
**Source:** Hillier 1996; Hillier et al. 1993; Hillier & Vaughan 2007.
**Checked:** SitM p.115 (potential), p.123 (building density and pedestrian
levels; road width and vehicle flows), p.125 (other things being equal);
NM93 p.31 (attractors can outweigh), p.32 (different forms in different
cultures), p.61; HV07 p.7; HYT12 p.156.
**Screen:** none — the map as it is.
**Question:** none.

### Card 10 — Now your own study
**Body:** That was a small study — walkable, 800 m, radii 400 and 800 m. Keep
it, delete it, or drop a pin anywhere and choose your own network, area and
radii.
**Source:** none.
**Screen:** *Keep this study* · *Delete it* · *Drop your own pin*.
**Question:** none.

---

**For your reply:** approve as is, or rewrite any card in your own words —
the text is one data file, so changing it touches no code. Your decisions:
the dual city (own card, or out); the NACH shop levels on card 5 (in or out);
*The Social Logic of Space* as a credit on card 1 (from your own copy, or
out).
