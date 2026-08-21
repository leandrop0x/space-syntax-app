# Street-network simplification: survey of the existing corpus

*Compiled 2026-08-21 (owner directive: "learn from the existing corpus of
knowledge"). Source code of every open tool was read directly; citations
inline. Informs issues #9 (corridor merge), #12 (cleanup editor), and the
redesign of clean.rs.*

## Headline lesson

**Dual-carriageway merging is a face problem, not an edge-pairing problem.**
Every serious tool abandoned (or never attempted) per-edge pairing — the
approach our v1 cleaner tried and that failed in the field (issue #9).
The corridor is the *polygon enclosed between* the carriageways: detect it,
collapse it to a skeleton, and preserve the strokes that continue through it.

## Per-tool findings

### OSMnx (Boeing; simplification.py)
- Degree-2 merge with full geometry preservation; endpoint rules handle
  oneway/twoway transitions via a neighbor-degree {2,4} test; optional
  "don't merge across attribute change" relaxations.
- `consolidate_intersections`: tolerance = per-node buffer radius (nodes
  ≤ 2×tol apart merge; default 10). Two ideas to adopt verbatim:
  1. **Cluster connectivity split**: a spatial cluster is split into the
     weakly-connected components of its induced subgraph before merging —
     nearby-but-unconnected nodes are NEVER merged (kills a whole class of
     false merges; ~20 lines).
  2. **Append-don't-drag reconnection**: original edge geometry is kept
     whole; the new centroid is appended as one extra coordinate (straight
     stub), so approach bearings survive.
- Ref: Boeing 2025, Transactions in GIS 29(3) e70037.

### neatnet (Fleischmann et al., CEUS 123 (2026) 102354) — state of the art
- **Face artifacts**: polygonize the network; Face Artifact Index =
  log(circular compactness × area); adaptive per-city threshold from the
  KDE valley (no magic numbers). Artifact faces = dual-carriageway slivers,
  roundabouts, junction pockets. Contagion rule sweeps in adjacent
  elongated/circular slivers. (Fleischmann & Vybornova, JOSIS 28 (2024).)
- **COINS strokes with C/E/S typology**: every edge belongs to a continuity
  stroke; per artifact, strokes are Continuing (through it), Ending, or
  Single. **Collapse consumes S then E; C strokes are inviolable** — this is
  how continuity survives simplification.
- Collapse mechanics: sausage (2-node dual segment) → straight line if
  ≤1.1× original; symmetric faces → boundary-nodes-to-centroid (Voronoi
  skeleton if lines would exit the polygon; sharp-elbow <75° → straight
  node-to-node); complex clusters → merged-polygon **Voronoi skeleton**
  (densify 1 m, same-source-ridge filter, clip, simplify, snap ends).
- **Kink-free node consolidation ("cookie-cutter + spider")**: cluster by
  average-linkage hierarchical clustering cut at tolerance (NOT radius
  chaining); cut all edge geometry inside a tolerance/2 disk; join cut
  points to the weighted centroid with straight spider legs; re-weld
  degree-2. Approach geometry outside the disk untouched. `preserve_ends`
  exempts dead-ends.
- Benchmark: closest to manual ground truth of all tools; ~57 s median.

### momepy
- **COINS** (Tripathy et al., EPB 48(8) 2021): split to elementary
  segments; per-vertex interior angles; mutual-best-partner above an angle
  threshold (~120°, flow_mode) → strokes. ~200 lines, deterministic,
  O(E) — trivially portable to Rust, and philosophically native to space
  syntax (continuity lines).
- Roundabout simplification: compactness >0.7 faces + adjacent slivers
  absorbed by Hausdorff distance; incoming line chosen for extension to the
  centroid via COINS (which arm truly continues).
- `extend_lines`: heal gaps by **extrapolating the last segment's bearing**
  until it hits the network — no kink at the joint (vs our nearest-vertex
  snap); barrier geometries supported (walls!).

### parenx (nptscot)
- Whole-network buffer → raster skeletonize (or Voronoi of buffer
  boundary). Insensitive to digitization mess (its virtue) but: one global
  buffer constant, raster wobble, centroid-knot junctions, attributes lost,
  slowest in benchmarks. Not our path, but validates skeletonization.

### ArcGIS cartographic generalization (docs)
- Merge Divided Roads: candidates gated by same class + "generally
  parallel" + merge distance; road-character codes special-case circles/
  ramps/never-merge. = classified strokes + parallelism gate.
- Collapse Road Detail: refuses collapses that would break connectivity;
  run corridors-first, junction-detail-second (ORDERING we should copy).
- Thin Road Network: stroke/hierarchy-ranked pruning, marks invisible
  rather than deleting (cf. our alive flags + audit log).

### GRASS v.clean
- Vocabulary of safe primitives + canonical order (snap → break → rmdupl →
  rmsa). **rmdangle run iteratively with increasing thresholds** (shortest
  dangles first) — our single-pass 10 m stub trim should adopt this.

### Key papers
Thomson & Richardson 1999/2002 (strokes / good continuation); Tripathy et
al. 2021 (COINS); Thom 2005 (OS ITN dual-carriageway collapse via thin-face
detection + Delaunay skeleton; implemented in IGN CartAGen); Haunert &
Sester 2008 (straight-skeleton collapse); Fleischmann & Vybornova 2024
(face artifacts); Fleischmann et al. 2026 (neatnet); Boeing 2025 (OSMnx).

## Design consequences for our cleaner (agreed direction)

1. **COINS strokes become a first-class concept** in ss-core: continuity
   protection (C strokes inviolable), roundabout arm selection, gap
   pairing ("which two ends belong together"), future hierarchy thinning.
2. **Corridor merge (issue #9 option B) = face artifacts + CES + skeleton**,
   seeded by OSM semantics we trust (oneway pairs, junction=roundabout,
   *_link): polygonize → thin/small faces (Thom-style thresholds, neatnet
   contagion) → group adjacent faces → drop S/E inside, keep C → sausage
   shortcut (straight line ≤1.1×) → Voronoi/straight skeleton for the rest.
   Corridors FIRST, junction collapse SECOND (ESRI ordering).
3. **Junction consolidation: cookie-cutter + spider replaces
   centroid-pulling** (fixes the field-reported kinks); average-linkage
   clustering replaces radius chaining; cluster-connectivity split before
   any merge (fixes false merges/cut continuations); preserve_ends.
4. **Stub trim: iterative with increasing thresholds; post-collapse dangle
   sweep after every collapse pass; min_dangle_length keeps real
   culs-de-sac.**
5. **Healing: bearing extrapolation instead of vertex snap** (no kink), with
   optional barrier support (gated-village walls).

Defaults worth copying: COINS angle 120°; consolidation tolerance ~10 m;
skeleton densify 1 m, clip 2 m; min dangle 10–20 m; sausage ratio 1.1×;
thin-face isoareal <0.5 & area <1e5 m²; circle isoperimetric >0.9 &
area <5e4 m².

## Field-defect mapping (build 9 reports)

| Defect | Cause | Corpus fix |
|---|---|---|
| Continuations cut at intersections | no continuity model; radial cluster merges | C-stroke inviolability; cluster connectivity split |
| Junction kinks | centroid dragging | cookie-cutter + spider; append-only reconnection |
| Dangles | one-pass trim; collapses create new ones | iterative rmdangle; post-collapse dangle sweep |
| Dual merge disabled | per-edge pairing unstable | face-artifact corridor collapse |
| Streets not continuing through gaps | no stroke pairing | COINS stroke ends identify the pair; bearing extrapolation heals |
