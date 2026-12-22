# StreetGraph

A free, open-source, on-device street network analysis application for
**macOS, Linux, Windows, iOS, and Android** that runs continuous-angle
segment analysis on OpenStreetMap vehicular and walkable street networks.

## Highlights

- **Independent Clean-Room Rust Engine (`MIT OR Apache-2.0`):** Written from
  scratch using continuous-angle least-turn Dijkstra (Dijkstra 1959; Hillier &
  Iida 2005; Turner 2007), route-bounded metric radii with Pareto
  metric-dominance re-opening, and strictly-intermediate symmetric Brandes
  (2001) fractional betweenness, with resumable chunked checkpoints.
- **Per-Study Curve Splitting (OFF by Default):** New studies keep continuous
  curved polylines between junctions by default; analysts can toggle
  **Split curved roads at their bends** (`3.0 m` vehicular, `1.5 m` walkable;
  Kolovou et al., 2017) per study and record the choice on every export.
- **Vehicular & Walkable Networks:** Analyses both vehicular road-centre-line
  networks (with optional motorway/expressway/tollway exclusion) and walkable
  networks (plazas/squares opened via visibility/spine rules, multipolygon
  inner-courtyard holes respected, footways, steps, and dual carriageways
  preserved).
- **Normalised Measures (Hillier, Yang & Turner 2012, JOSS 3(2), Appendix 2):**
  - `NACH_r = log(CH_r + 1) / log(TD_r + 3)`
  - `NAIN_r = (NC_r + 2)^1.2 / TD_r` (with `NAIN_tk` and `NAIN_mt` exported
    alongside in CSV/GeoJSON/QGIS packages for cross-tool comparison).
- **Research Exports:** Ready-to-open **QGIS 3.x Research Packages (`.zip`)**
  with pre-styled `.qgs` project, UTM projection, GeoJSON, CSV + WKT, and
  summary statistics, plus full Unicode A4 landscape **PDF Atlases** and
  reproducible CLI bundles (`REPRODUCE.txt`).
- **5-Platform Reach:** Native builds for macOS (universal `arm64 + x86_64`),
  Linux (`x64`), Windows (`x64`), iOS, and Android (`arm64-v8a`, `armeabi-v7a`,
  `x86_64`), bundled with open-licence IBM Plex Sans & Mono fonts.

## Repository Layout

```
core/
  ss-core/   Rust analysis engine (OSM parse, clean, squares, continuous-angle Dijkstra + Brandes 2001, export)
  ss-ffi/    C ABI dynamic/static library for Flutter (macOS, Linux, Windows, iOS, Android)
  ss-cli/    Command-line runner & Overpass fetcher for reproducible research
  LICENSE    MIT OR Apache-2.0 dual licence

app/         Flutter application (iOS, Android, macOS, Linux, Windows)
docs/        Methods specification, user guide, and privacy policy
tools/       Platform build scripts (build-macos.sh, build-ios.sh,
             build-android.sh, build-linux.sh) and external benchmark scripts
```

## Licensing & References

- **StreetGraph Engine (`core/`):** Dual-licensed under **MIT OR Apache-2.0**.
  Contains zero code derived from `depthmapX` or `salalib`. See `core/LICENSE`.
- **External Validation Benchmark (`depthmapX`):**
  > depthmapX development team. (2020). *depthmapX* (Version 0.8.0) [Computer
  > software]. Retrieved from https://github.com/SpaceGroupUCL/depthmapX/
  
  Referenced strictly as an independent external academic benchmark (tested
  against `depthmapXcli` v0.9.1 on Barcelona and Venice; in-study Spearman
  `ρ > 0.99` on NACH and NAIN). StreetGraph is an independent project with no
  affiliation with, endorsement by, or code from the `depthmapX` maintainers or
  UCL Space Syntax Laboratory.
- **Typography (`app/assets/fonts/`):** IBM Plex Sans and IBM Plex Mono © IBM
  Corp., licensed under the **SIL Open Font License 1.1 (`OFL-1.1`)**.
- **Data:** Street network data © OpenStreetMap contributors, licensed under
  ODbL 1.0. Satellite imagery © Esri and its data providers.
