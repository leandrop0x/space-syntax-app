# SpaceSyntaxApp

A free, open-source, on-device Space Syntax application for **macOS, Linux,
Windows, iOS, and Android** that runs tulip-1024 angular segment analysis on
OpenStreetMap street and walkable networks, held to exact numerical agreement
with **UCL `depthmapX` v0.9.1**.

## Highlights

- **Exact `depthmapX` Agreement (9/9 Oracle Benchmarks):** Reproduces
  `depthmapX`'s tulip-1024 angular segment analysis (`segmtulip.cpp` semantics),
  including route-bounded metric radii via a per-radius coverage bitmask and a
  cyclic 514-slot Dial bucket queue, supporting arbitrary radii and resumable
  chunked checkpoints.
- **Per-Study Curve Splitting (OFF by Default):** New studies keep continuous
  curved polylines by default; analysts can toggle **Split curved roads at
  their bends (`depthmapX` style)** (`3.0 m` vehicular, `1.5 m` walkable;
  Kolovou et al., 2017) per study and record the choice on every export.
- **Vehicular & Walkable Networks:** Analyses both vehicular RCL networks (with
  optional motorway/expressway/tollway exclusion) and walkable networks
  (plazas/squares opened via visibility/spine rules, multipolygon inner-courtyard
  holes respected, footways, steps, and dual carriageways preserved).
- **Normalised Measures (Hillier & Yang 2012, JOSS 3(2), Appendix 2):**
  - `NACH_r = log(CH_r + 1) / log(TD_r + 3)`
  - `NAIN_r = (NC_r + 2)^1.2 / TD_r` (with `NAIN_tk` and `NAIN_mt` exported
    alongside in CSV/GeoJSON for cross-tool comparison).
- **5-Platform Reach & Consistent Typography:** Native builds for macOS
  (universal `arm64 + x86_64`), Linux (`x64`), Windows (`x64`), iOS, and
  Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`), bundled with open-licence
  IBM Plex Sans & Mono fonts for deterministic cross-OS layout and full Unicode
  A4 landscape PDF atlases.
- **Place Search Everywhere:** Offline local search across downloaded maps on
  all platforms, Apple Maps on iOS/macOS, and OpenStreetMap (Photon + Nominatim)
  on Android, Linux, and Windows.

## Repository Layout

```
core/
  ss-core/   Rust analysis engine (OSM parse, clean, squares, tulip-1024 ASA, export)
  ss-ffi/    C ABI dynamic/static library for Flutter (macOS, Linux, Windows, iOS, Android)
  ss-cli/    Command-line runner & Overpass fetcher for reproducible research
  LICENSE    GNU GPLv3+ licence with UCL depthmapX / salalib attribution

app/         Flutter application (iOS, Android, macOS, Linux, Windows)
docs/        Methods specification, user guide, SSS paper draft, and privacy policy
tools/       Platform build scripts (build-macos.sh, build-ios.sh,
             build-android.sh, build-linux.sh, build-windows.ps1) and oracle rig
```

## Licensing & Attribution

- **Analysis Engine (`core/`):** Licensed under **GNU General Public License
  v3.0 or later (`GPL-3.0-or-later`)**, crediting Alasdair Turner, Tasos
  Varoudis, Petros Koutsolampros, and the `depthmapX` development team at
  University College London (`salalib`). See `core/LICENSE`.
- **Typography (`app/assets/fonts/`):** IBM Plex Sans and IBM Plex Mono © IBM
  Corp., licensed under the **SIL Open Font License 1.1 (`OFL-1.1`)**.
- **Data:** Street network data © OpenStreetMap contributors, licensed under
  ODbL 1.0. Satellite imagery © Esri and its data providers.
