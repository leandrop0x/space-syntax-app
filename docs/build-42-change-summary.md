# Build 42 change summary

**1 October 2026.** A small build. The owner approved it on 1 October:
*"ship the walkable-copy fix as a small build yes"*. It carries round 42 step 0
only (P32, accepted at `6918ff0`; see `docs/round42-step0.md`).

**What changes.** A walkable copy of a study now covers the walkable scale:
its largest radius after the 2 km cap, never more than the study it was
copied from. This applies to *Run as walkable*, a walkable *Recompute* and a
walkable *Move pin*. A 10 km vehicular study with radii to R5000 now gives a
2 km walkable copy that downloads 4 km of streets, not 12, and opens at that
scale. *Move pin* of a walkable study also gets the 2 km, no-Rn limit it never
had, and says what it leaves out. The confirmation carries one line when the
area shrinks, for example "Walkable study: 2 km around the same pin (the
vehicular study covers 10 km)."

**What does not change.** Vehicular studies, region studies and *Add radii*.
Existing walkable studies are not touched until recomputed. The engine is
identical to build 41 (`core/` is unchanged by the merge); results for the
same study and settings are the same.

**Not checked on a device:** how the new dialog text reads on a phone.
