# Store Listings — StreetGraph (v1.2.0, Build 58)

Assets in this folder:
- `StreetGraph-1.2.0+58.aab` — signed 3-ABI release bundle for Google Play
- `icon-512.png` — 512×512 StreetGraph store icon
- `feature-graphic-1024x500.png` — 1024×500 Google Play feature graphic
- `screenshots/` — Build 58 Google Play phone & tablet framed slides

Apple App Store slides live in `../SpaceSyntaxApp Store Assets/` (iPhone 6.9" and iPad 13").

---

## App identity (both stores)

- **App name** (30 max): `StreetGraph`
- **Subtitle (App Store, 30 max)**: `Urban Street Network Analysis`
- **Short description (Google Play, 80 max)**:
  `Urban street-network analysis — NACH and NAIN over satellite imagery.`
- **Category**: Maps & Navigation (Secondary on App Store: Reference or Education)
- **Tags (Play)**: maps, urban planning, research
- **Contact email**: bydesign@consilio.ltd (or leandro.poco@gmail.com)
- **Privacy policy URL**: `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`
- **Support / Open-source URL**: `https://github.com/leandrop0x/streetgraph`
- **Package / Bundle ID (unchanged)**: `dev.leandrop0x.foreground`
- **Apple App ID (unchanged)**: `6803673650`

---

## Full description (paste into both Google Play & App Store)

StreetGraph runs angular street-network analysis — the centrality and
connectivity methods used in urban design, mobility research, and planning
practice — directly on your device.

Drop a pin anywhere in the world. StreetGraph downloads OpenStreetMap road
centre lines around it, cleans the network automatically with a full audit log,
and computes continuous-angle centrality at radii from 400 m to 10 km plus full
network extent (Rn). Results render over satellite imagery and export cleanly
to QGIS, CSV, GeoJSON, DXF, SVG, and print-ready A4 PDF atlases.

WHAT IT COMPUTES

• NACH — Normalised Angular Choice: through-movement potential, showing which
  streets carry passing journeys across the network.
• NAIN — Normalised Angular Integration: to-movement potential, showing which
  streets are easiest to reach from everywhere else.
• Raw measures — Angular Choice, Total Depth, and Node Count — computed across
  the full buffered network (2x the largest radius) to avoid edge effects.

INDEPENDENT CLEAN-ROOM ENGINE

StreetGraph runs an independent open-source Rust analysis engine (MIT /
Apache-2.0) built from published graph algorithms: continuous-angle shortest
paths (Dijkstra 1959) with Pareto metric-dominance re-opening at finite radii,
exact fractional betweenness accumulation (Brandes 2001), and Hillier–Yang–
Turner (2012) NACH/NAIN normalisation. Every study records its engine version,
cleaning log, and parameters for full reproducibility.

BUILT FOR FIELDWORK & RESEARCH

• Vehicular and Walkable modes: switch between full road networks and
  pedestrian-accessible streets, paths, alleys, and crossings.
• Optional curve splitting: choose between simplified centre-lines or curved
  sub-segments for bending streets.
• Offline map regions: download a region once and run studies without mobile
  data.
• Crash-safe resume: long analyses save milestones as they run and resume where
  they left off if interrupted.
• Manual street editor: link, unlink, extend, straighten, or gate private
  streets — replayed deterministically on every re-run and recorded in the
  audit log.
• Foreground network filter: isolate the streets that remain structurally
  important across multiple scales.
• Research exports: one-tap QGIS package (GeoPackage + styled QML layers +
  CSV + REPRODUCE.txt), UTM DXF/SVG, and multi-page A4 landscape PDF atlases.
• Private sync & nearby transfer: sync study setups via iCloud or your own
  Google Drive, or transfer complete studies over local Wi-Fi via QR code.

Street network data © OpenStreetMap contributors (ODbL). Satellite imagery ©
Esri, Maxar, Earthstar Geographics, and the GIS User Community.

StreetGraph is an independent research and urban design instrument, not a
turn-by-turn navigation app.

---

## What's New in 1.2.0 (Build 58)

• Rebranded as StreetGraph with a new icon, obsidian slate visual palette, and
  open-source MIT / Apache-2.0 licence.
• New independent clean-room Rust engine using continuous-angle Dijkstra
  routing, Pareto finite-radius dominance, and Brandes fractional betweenness.
• One-tap QGIS package export (GeoPackage, styled QML layers, CSV, and
  REPRODUCE.txt) plus full A4 PDF Atlas export with personalised credit line.
• Optional per-study curve splitting toggle and improved walkable network
  preservation for dual-carriageway crossings and pedestrian alleys.
• Added a "Your location" button on map screens and refined cross-platform
  layout across phone, tablet, and desktop.

---

## App content declarations (Google Play)

- **Data safety**: Location (Approximate & Precise) collected ephemerally for
  App functionality only; not shared; not linked to identity; encrypted in
  transit (HTTPS).
- **Ads**: None. **In-app purchases**: None.
- **Target audience**: 18 and over (professional research tool).
- **Content rating**: Utility / Productivity → Everyone / PEGI 3.
- **App access**: All functionality is available without an account.
