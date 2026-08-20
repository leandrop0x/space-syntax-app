# Space Syntax App

An on-device mobile app (iOS + Android, desktop later) that runs space syntax
analysis on OpenStreetMap street networks: segment angular NACH / NAIN at radii
400–5000 m and Rn, computed entirely on the phone, with exports that the space
syntax research community can verify in depthmapX and QGIS.

## Repository layout

```
docs/     methods-spec.md   — Methods Specification v0.1 (the contract for the
                              engine; written to be implemented against without
                              further design decisions; depthmapX is the oracle)
          methods-spec.pdf  — same, typeset for review

design/   space-syntax-mobile-ui.html — 10-screen mockup board (open in browser)
          space-syntax-mobile-ui.pdf  — same, one screen per page
          artboards/                  — individual screen sources + canvas layout
          renders/                    — 2x PNG renders of each screen

tools/    md2pdf.py, shots2pdf.py     — document/render build scripts
```

## Key decisions (frozen 2026-08-20)

- **Mirror depthmapX exactly** — tulip-1024 angular analysis; `depthmapXcli` /
  salalib is the numerical oracle in CI. See `docs/methods-spec.md` §0, §12.
- **v1 scope:** vehicular graph only, analysed at all radii (incl. 400–1200 m);
  pedestrian graph variant (twinned carriageways kept, crossings in) is v1.1.
- **Cleaning:** fully automatic (roundabouts, twins, slip roads, stubs, gated
  roads) with a complete audit log; parameters in spec Table 2.
- **Stack:** shared Rust core (parse / clean / analyse / export) + Flutter UI +
  MapLibre. Same core targets a CLI and future macOS/Windows/Linux apps.
- **Exports are the public API:** GeoPackage + DXF + unlinks + CSV + manifest +
  cleaning log per study, ODbL-attributed.
- **Benchmark locality:** suburban Metro Manila (not Intramuros); validation
  also against Space Syntax OpenMapping (GB).

## Next steps

1. depthmapXcli checking rig (staff) — spec §12.1
2. Rust performance spike: parse → clean → angular choice on a Metro Manila
   extract, on-device — spec §12.4 budgets
3. Work package 1 for implementation: spec §5–§7 (topology, cleaning,
   segmentation) with synthetic fixtures

## Data licensing

Street network data © OpenStreetMap contributors, ODbL 1.0. Exported study
bundles are derivative databases under ODbL.
