# SpaceSyntaxApp (v2 Release — `1.1.0+47`)

An on-device Space Syntax application for **macOS, Windows, iOS, and Android**
that runs tulip-1024 angular segment analysis on OpenStreetMap street and
walkable networks, held to exact numerical agreement with **UCL `depthmapX`
v0.9.1**.

## Highlights in v2 (`1.1.0+47`, Engine Ruleset `1.1`)

- **`depthmapX` Curve & Segment Alignment:** Implements Ramer–Douglas–Peucker
  GPS-jitter simplification (`3.0 m` vehicular, `1.5 m` walkable; following
  Kolovou et al., 2017) plus bend and loop splitting so curved streets become
  straight `depthmapX` segments natively across every platform.
- **Route-Bounded Metric Radii:** Carries a per-radius coverage bitmask through
  a cyclic 514-slot tulip-1024 Dial bucket queue (`segmtulip.cpp` semantics),
  supporting arbitrary numbers of radii and resumable chunked checkpoints.
- **Vehicular & Walkable Networks:** Analyses both vehicular RCL networks (with
  optional motorway/expressway/tollway exclusion) and walkable networks
  (plazas/squares opened via visibility/spine rules, multipolygon inner-courtyard
  holes respected, footways, steps, and dual carriageways preserved).
- **Normalised Measures (Hillier & Yang 2012, JOSS 3(2), Appendix 2):**
  - `NACH_r = log(CH_r + 1) / log(TD_r + 3)`
  - `NAIN_r = (NC_r + 2)^1.2 / TD_r` (with `NAIN_tk` and `NAIN_mt` exported
    alongside in CSV/GeoJSON for cross-tool comparison).
- **Cross-Platform Desktop & Mobile:** Native builds for macOS (universal
  `arm64 + x86_64`), Windows (`x64`), iOS, and Android (`arm64-v8a`,
  `armeabi-v7a`, `x86_64`).

## Repository Layout

```
core/
  ss-core/   Rust analysis engine (OSM parse, clean, squares, tulip-1024 ASA, export)
  ss-ffi/    C ABI dynamic/static library for Flutter (macOS, Windows, iOS, Android)
  ss-cli/    Command-line runner & Overpass fetcher for reproducible research
  LICENSE    GNU GPLv3+ licence with UCL depthmapX / salalib attribution

app/         Flutter application (iOS, Android, macOS, Windows)
docs/        Methods specification, SSS paper draft, and privacy policy
tools/       Platform build scripts (build-macos.sh, build-ios.sh,
             build-android.sh, build-windows.ps1) and depthmapX oracle rig
```

## Licensing & Attribution

- **Analysis Engine (`core/`):** Licensed under **GNU General Public License
  v3.0 or later (`GPL-3.0-or-later`)**, crediting Alasdair Turner, Tasos
  Varoudis, Petros Koutsolampros, and the `depthmapX` development team at
  University College London (`salalib`). See `core/LICENSE`.
- **Data:** Street network data © OpenStreetMap contributors, licensed under
  ODbL 1.0. Satellite imagery © Esri and its data providers.
