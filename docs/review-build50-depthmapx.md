# Build 50 — depthmapX check (Claude, architect seat, 5 Dec 2026)

**Engine under test:** `ss-cli` built from build 50's exact commit `ddb059d` in a clean checkout (`~/dev/ssa-r45-audit`),
background priority. **Baseline:** build 46 (`7e3682f`, engine identical to `2aec5b3`). **Oracle:** `depthmapXcli` v0.9.1,
sha256 `070ffa04…4704` (the pinned one). **Rig:** `tools/oracle-run.sh` + `oracle-rig.py`, unchanged since build 46.
**Inputs:** the round-41 benchmark extracts (`~/dev/ssa-walkable-data/{venice,barcelona}.json`), study area 1,200 m.

## 1. Agreement with depthmapX on the same segment map — 9 of 9 ACCEPTED (methods spec §12.2)

| run | segments | NC | TD max rel err | CH max rel err | Spearman | NAIN max rel err |
|---|---|---|---|---|---|---|
| Venice walkable R400 | 16,905 | exact | 6.400e-05 | 0 | 1.0 | 1.6e-06 |
| Venice walkable R800 | 16,905 | exact | 6.400e-05 | 0 | 1.0 | 1.8e-06 |
| Venice walkable R1200 | 16,905 | exact | 9.552e-07 | 0 | 1.0 | 2.0e-06 |
| Venice walkable R2000 | 16,905 | exact | 6.400e-05 | 5.9e-08 | 1.0 | 2.2e-06 |
| Venice vehicular R800 | 695 | exact | 6.400e-05 | 0 | 1.0 | 1.8e-06 |
| Barcelona walkable R400 | 35,416 | exact | 2.133e-05 | 0 | 1.0 | 1.7e-06 |
| Barcelona walkable R800 | 35,416 | exact | 4.998e-08 | 0 | 1.0 | 2.4e-06 |
| Barcelona walkable R1200 | 35,416 | exact | 6.325e-08 | 0 | 1.0 | 2.5e-06 |
| Barcelona walkable R2000 | 35,416 | exact | 9.725e-08 | 0 | 1.0 | 2.2e-06 |

Build 46 baseline on Venice and Barcelona walkable R800: ACCEPTED with the round-41 figures. The 6.4e-5 TD error is the
known six-decimal CSV rounding of one segment at 1/256. **The analysis still computes what depthmapX computes.**

## 2. Build 50 changes the network the analysis runs on (normal app run, R800, no `--straight`)

Build 50 (commit `9abbcfa`, "depthmapX curve alignment") simplifies each road (Ramer-Douglas-Peucker, 3 m vehicular /
1.5 m walkable) and then **splits every remaining bend into separate straight segments** (`simplify_tolerance_m`, on by
default). Before, a curved road stayed one segment and its angular cost came from its polyline (spec R7.1).

| run | segments 46 → 50 | mean length | NACH800 mean | NAIN800 mean |
|---|---|---|---|---|
| Venice walkable | 7,009 → 9,611 (+37%) | 28.7 → 20.9 m | 0.802 → 0.814 | 0.769 → 0.555 (−28%) |
| Venice vehicular | 109 → 217 (+99%) | 133.5 → 66.9 m | 0.870 → 0.912 | 1.401 → 0.801 (−43%) |
| Barcelona walkable | 11,027 → 15,821 (+43%) | 54.2 → 37.7 m | 0.929 → 0.933 | 1.133 → 0.885 (−22%) |
| Barcelona vehicular | 4,398 → 5,601 (+27%) | 90.2 → 70.7 m | 1.012 → 1.003 | 1.496 → 1.302 (−13%) |

NACH levels hold; NAIN levels drop 13–43%, because curves now add depth. Studies run in builds ≤ 46 and ≥ 47 are not
directly comparable. **This is a change of method that needs the owner's ruling** (keep, make it a setting, or revert),
and the methods spec R7.1 and the user guide must then say which rule the app uses.
