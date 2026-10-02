# Whole-region mode, vehicular — briefing

**For Leandro, 2 October 2026.** A proposal, not built. It extends the
whole-region mode you already have (walkable, since build 41) to the
vehicular network. Every number below was measured on your own maps; anything
not yet measured says so.

---

## 1. What you have today

On the **Regions** page, a downloaded region offers *Analyse this region —
walkable, up to 2 km*. The app analyses **every street in the region at
once**, at radii up to 2 km, without Rn.

- **Streets near the region's edge are faded.** A street closer to the edge
  than the largest radius has part of its catchment outside the map, so its
  values are cut short. Those streets are drawn faded and left out of the
  legend's colour classes, exactly as streets outside a study circle are
  today.
- **Everything else is exact.** A street's value at radius R depends only on
  the streets within R of it along the network. Inside the faded band, the
  region gives the same numbers a pin study would.
- **Since build 43 it is quick:** the Paris region, walkable (219,101
  streets), runs in about 4 minutes on the Mac mini at background priority.
  It took 48 minutes before.

## 2. What the vehicular version adds

The same button, for the vehicular network: *Analyse this region —
vehicular, up to 5 km* (the largest radius is your call — see §6).

**What it measures, for every street in the region, at each radius you pick:**

| measure | what it tells you |
|---|---|
| **NACH** (normalised choice) | through-movement: how often a street lies on the simplest routes between other streets within the radius |
| **NAIN** (normalised integration, the 2012 paper's formula) | to-movement: how easy a street is to reach from every other street within the radius |
| CH, TD, NC | the raw values behind them (choice, total depth, node count) |

Radii: any of 400 m, 800 m, 1.2 km, 1.5 km, 2 km, 2.5 km, 3 km, 4 km and 5 km.
**No Rn** — a region's edge is the edge of the download, not of the city, so
Rn would describe the box rather than the place. (Rn inside a natural edge is
what the natural boundary, P27, is for.)

**Your settings carry over:** *Include gated / private roads* and *Leave out
motorways, expressways, tollways* both apply, as they do for a pin study.

## 3. What it produces

The same products as any study — only bigger:

- **The map:** every street in the region coloured by the measure and radius
  you choose, with the faded edge band; pan and zoom across the whole region.
- **The legend with values:** seven equal-count classes over the valid (not
  faded) streets, each with its value range and count.
- **The tools:** tap a street for its values; route and depth from any street;
  the foreground filter.
- **The printed atlas:** one page per measure and radius at region scale, the
  band along the box named on each page, and — with round 43 — the
  foreground pages at your slider's setting, or *Foreground only*.
- **Exports:** CSV and GeoJSON with every value (NAIN in all three
  conventions), DXF, and `REPRODUCE.txt` with the exact command.
- **In the Library:** its own card with the region's box; it travels by
  AirDrop and syncs its setup to your other devices like any region study.

## 4. The catch: large radii eat the region

The faded band is as wide as the largest radius. A region is built from map
cells about 5.5 km across, so the valid core shrinks quickly as the radius
grows. For a region the size of your Paris download (30 cells, roughly
28 × 22 km):

| largest radius | faded band | valid core |
|---|---|---|
| 2 km | 2 km each side | about 24 × 18 km |
| 3 km | 3 km | about 22 × 16 km |
| 5 km | 5 km | about 18 × 12 km |

So R5000 needs a big region to leave much of value. The dialog will show the
valid core for the radii you pick, before anything runs.

## 5. What it costs

- **Network size:** a vehicular network has fewer streets than a walkable one
  — the Paris region is about **132,000** streets vehicular against 219,000
  walkable.
- **Measured:** the Paris region, vehicular, radii up to 2 km, runs in **under
  a minute** at background priority (build 43).
- **Not yet measured:** radii up to 5 km. The work per street grows with the
  area of its catchment, so R5000 costs several times R2000. The first step
  of the work measures Paris and Metro Manila at 3 and 5 km — time and memory
  — before anything is built, and sets the limit the dialog enforces from
  that.
- **A phone** will be slower; it will be measured on one before it ships.

## 6. Decisions for you

1. **The largest radius.** Proposed: **5 km**, with the dialog showing the
   valid core so the trade-off is visible. Smaller (3 km) is cheaper and
   leaves more of the region valid.
2. **Go ahead?** It is mostly app work — the engine already analyses region
   boxes, and only lets them run walkable today. Roughly: one measuring step,
   one building step, the usual proofs (pin studies unchanged, a region's
   values equal to a pin study's in their shared valid area).

**Not in it:** Rn (see §2), and splicing several regions together — one
region at a time, as now.
