# Build 43 change summary — for your approval

For your review before anything is cut or uploaded. This does not authorise a
build: it is the plain-language account the standing rule asks for first.
**2 October 2026**, written after round 42's steps 0–2, each reviewed and
accepted by the architect (`docs/round42-brief.md`). Build 42 (the walkable-copy
fix) is already out; this summary covers what is new since it. Every number
below comes from those reviews.

**Nothing of build 43 has been built or run on a device yet.** It was tested on
the Mac mini: the engine's tests (86 + 13, on both Mac slices), the app's test
suite, and byte-for-byte comparisons against build 42's engine.

---

## 1. A new option: "Leave out motorways, expressways, tollways"

**What it is.** A switch on the pin screen, beside *Include gated / private
roads*, for **vehicular studies only**. **Off by default**, so nothing changes
unless you turn it on. It is hidden for walkable studies, which already leave
motorways out.

**Why.** On your Châtelet study, NAIN at Rn peaked 4–6 km from the centre, and
the top 1% of streets were 59% motorway and trunk road — against about 1% of
the network. A ring road joined to every radial is the shallowest thing in the
system. The switch lets you see the city without them.

**Exactly what it leaves out:**
- every `motorway` and `motorway_link` (the slip roads);
- any road tagged as a motorroad, an expressway or a tollway;
- a `trunk` or `trunk_link` that is closed to **both** walkers **and**
  cyclists (this is what catches the Boulevard Périphérique).

A plain trunk road is **kept**. A trunk closed only to walkers is also kept.

**What it removes, measured on your data:**
- **Metro Manila** (the published cells): about **444 km of 23,379 km (1.9%)**.
  Out: the Skyway (71 km), North Luzon Expressway (55 km), South Luzon
  Expressway (45 km), Manila–Cavite Expressway (25 km), Cavite–Laguna
  Expressway (20 km), the NLEX–SLEX Connector, NLEX Harbor Link, the
  CAVITEX–C-5 Link, the NAIA Expressway and the Skyway Extension. In a
  1,200 m study the network goes from 315,787 to 314,517 segments.
- **EDSA and Roxas Boulevard lose only flyovers and ramps.** The narrowed rule
  takes 8.3 km beyond the motorways in Manila: EDSA at Ortigas and Monumento
  (about 3.7 km), Roxas Boulevard (1.7 km) and the Guiguinto and Zapote
  overpasses. In every case the through road is kept alongside, so EDSA and
  Roxas stay connected. EDSA, C-5 (apart from its CAVITEX link), Commonwealth
  and Roxas stay in. (This was read from tags and geometry, not by looking at a
  map.)
- **Paris** (your Châtelet map): out are the A86, A1, A15, A3, A4, the
  Autoroute du Nord, the Autoroute de l'Est and the N 118, and — by your ruling
  — **the whole Boulevard Périphérique (71.5 km)** and its slip roads. In a
  1,200 m study the network goes from 132,340 to 130,680 segments.
- **Châtelet NAIN Rn, top 1%** (10 km study): with the switch off, **59%** of
  the top 1% are motorway or trunk roads (the Périphérique alone is 160 of 720
  streets). With it on, **0%** — the top 1% is led by Boulevard Ney and the
  other Boulevards des Maréchaux, the Seine quays and Clichy. The mean NAIN Rn
  of the top 1% goes from 1.97 to 1.15. With the motorways out, Rn's highest
  streets are the next ring in, not the historic core: that is how Rn reads a
  ring-and-radial city over 10 km.

**Where it is carried.** Like *Include private roads*: the pin screen, a
re-run, Move pin, the Library card (a "NO MOTORWAYS" badge and a line of
text), the iCloud recipe, a shared pin, the atlas footer on every map page and
in picture exports, and the exported REPRODUCE.txt (which gives the
`--no-motorways` command).

## 2. Whole-region studies are much faster

On the Paris region, walkable (219,101 streets, R400–R2000), the architect
measured, at background priority and against an untouched build 42 engine:

| | build 42 | build 43 |
|---|---|---|
| time | **47.6 minutes** | **4.1 minutes** |

Smaller walkable studies speed up too (Barcelona 28.0 s → 10.1 s, Venice
22.7 s → 6.6 s). **The results are byte-identical** (see section 3).

**What was slow.** Not the cleaning rules the brief suspected, but four loops
in the walkable network's handling of squares that compared every square with
every dead end, street, segment or other square, and a rebuild of the whole
network's connections after every single repaired junction. **What changed:**
each now looks only at what is nearby. The same tests run, on the same items,
in the same order.

**What this means for you.** The whole-region dialog used to warn that a
large region takes about 11 minutes to clean. That note is **updated in this
build**: it now says that preparing the network takes seconds, that the Paris
region (about 220,000 streets, walkable) took about 4 minutes for the whole run
on a Mac, and that a phone is slower and has not been measured.

## 3. Everything else is unchanged — and proved

- **With the switch off, every number equals build 42.** The architect re-ran
  Singapore and Barcelona (vehicular, with relation squares) and Barcelona,
  Venice and the Paris region (walkable) against an untouched build 42 engine:
  every output file is byte-identical, and the cleaning logs are equal once
  sorted. One file, the cleanup markers (`cleaning_marks.json`), holds the
  **same markers in a different order**; build 42 itself writes them in a
  different order on every run, and the order is not drawn.
- **Internal:** an engine test that failed once under load (another test could
  empty the engine's shared session at the wrong moment) now takes its turn.
  It checks exactly what it did before.
- The analysis code (`analyze.rs`) is untouched, and so is the app apart from
  the new option.

## 4. What is NOT in build 43

- **The natural boundary (P27)** — drawing a study region from the street
  network's own breaks. It is an accepted design only; it is still to be built.
- **A whole-region *vehicular* mode.** Region studies stay walkable only.

## 5. What nobody has checked on a device

- **The new option on the pin screen** — how it looks and reads on a phone, an
  iPad and a Mac. It is tested in code (wording, default off, hidden for
  walkable) but nobody has seen it.
- **Phone timing** of a whole-region study: all the speed figures are from the
  Mac mini.
- The size estimate on the pin screen does not know about the switch, so with
  it on the estimate is slightly high; the cleaning report does not name the
  roads that were left out.

## Ship gate (not yet run)

Build 43 needs: the engine libraries rebuilt for iOS and Mac (the engine
changed); the full test gate on the built libraries; a device look at the new
option; and **your approval of this summary.** Publishing the Mac download and
its update notice is, as before, a separate yes.
