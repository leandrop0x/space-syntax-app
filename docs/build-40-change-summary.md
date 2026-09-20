# Build 40 change summary — the walkable network

For your review before anything is cut or uploaded. This does not authorise a
build — it is the plain-language account the standing rule asks for first.

## What changes for you

A new choice on the pin screen, beside *Include gated / private roads*:
**Streets for vehicles** (what every study has always analysed) or
**Everything walkable**.

**Everything walkable** adds squares and plazas as open walking space (not
just the streets framing them), footways, paths and steps, and treats an
untagged footway beside a kept street as that street's own sidewalk rather
than a second, redundant path. Where a square has no drawn entrance, the app
tries to open one from what is nearby; when it genuinely cannot, the cleaning
report names the square and says why, and it can be joined by hand with the
same Link/Extend tools you already use in the cleanup editor. An island (a
piece of the map not connected to the rest by any drawn street — Giudecca,
San Giorgio Maggiore) is kept and analysed on its own, the way a pedestrian
actually experiences it, rather than discarded the way the vehicular network
already discards everything but its single largest connected piece.

Everywhere a study is shown — the Library card, the results screen, the
atlas, exported files — now says which network it is. A finished study can
be read the other way too: **Re-run → Run as walkable/vehicular network…**
computes a full sibling study at the same pin, radii and private setting,
without touching the one you started from.

The Regions page gained an **Update squares** button for an area you
downloaded before this feature existed — a small top-up, not a re-download.

The pre-run size estimate is more honest where it can be: once a map is
already on your device (a downloaded region, or the map a previous study at
that pin already fetched), it counts the actual junction-to-junction street
segments your study would analyse, the same way the engine itself would
build them, instead of guessing from typical density. Without a map yet, it
still guesses, but a walkable study's guess is tripled and says plainly
that a dense historic core can hold far more than even that.

Your pins keep syncing between your own devices exactly as before. A
walkable pin syncs to another device only once that device is running build
40 or later — an older device simply never sees it, rather than opening it
as the wrong thing.

**Also in this build (already on `main`, not new work from the walkable
branch, so nothing extra to merge): a live time-remaining estimate.** M1
(18 Sep) replaced the flat pre-run minutes figure with one that tracks the
run's own actual pace once analysis is under way and updates as it goes —
the pre-run guess had told you 740 minutes for a study that finished in
under an hour. The pre-run guess itself now says plainly that it is a
planning figure, not a measurement.

## What does NOT change

- **Every vehicular study — old or new — reads exactly as it always has.**
  The vehicular network's output is proven byte-identical to what this app
  already produces, at every step of this work, on real city extracts
  (Singapore, Barcelona) checked against a build from before this feature
  existed.
- **The analysis code itself (`analyze.rs`) was never touched.** NACH, NAIN,
  choice, total depth, node count — the numbers a study already trusts — are
  computed by the exact same code, for both networks.
- A study made before this build stays a vehicular study; nothing about it
  is reinterpreted or needs re-running because of this feature.
- `pubspec.yaml`, and everything under `ios/`, `macos/`, `android/` and
  `tools/build-*`, is unchanged except two lines described below.

## What must be rebuilt

- **The engine library, for iOS and Mac.** The walkable network is new
  engine code (`core/ss-core`, `core/ss-ffi`); the app cannot use it until
  the native libraries these platforms embed are rebuilt from this branch
  and relinked into their own build.
- **Two lines of Swift, iOS and Mac** (`AppDelegate.swift`,
  `MainFlutterWindow.swift`) — the iCloud key filter that lets a walkable
  pin sync under its own key space (`studyw:`) so a device on build 38 or
  earlier (there is no build 39 — this is build 40) never sees a variant it
  cannot run. Typechecked against the real SDKs; not yet built into an app.
- **Android stays behind this round.** It is not part of the current
  shipping pipeline (parked since the toolchain work — nothing Android has
  reached a release build yet), so it gets no rebuilt engine library this
  cycle; it simply keeps whatever it already has.

## The ship-gate list

- [x] Engine: 94 tests, native and the Intel slice (`--target x86_64-apple-darwin`)
- [x] `flutter analyze`: clean
- [x] `flutter test`: 106 passed / 7 pre-existing skips (fixture gaps, unchanged), three runs
- [x] `git diff` against pre-feature `main` on `core/ss-core/src/analyze.rs`: 0 lines
- [x] Vehicular byte-identity: Singapore and Barcelona, `ss-cli` output identical to pre-feature `main` — freshly re-measured this stop (results/geojson/dxf/summary byte-identical, cleaning log and marks identical after sorting), not just inherited from an earlier step
- [x] `pubspec.yaml`, `ios/`, `macos/`, `android/`, `tools/build-*` untouched, except the two named Swift lines
- [ ] Merge `walkable` into `main`
- [ ] Rebuild and relink the engine libraries (iOS, Mac) from the merged tree
- [ ] `pubspec.yaml`: `1.0.0+38` → `1.0.0+40` (there is no build 39; nothing is cut at 39), at build time, not before
- [ ] A real device build (not just typechecked) with the two Swift lines in
- [ ] Click-through on a real device, both networks, at least one study per platform you ship
- [ ] Your review of this summary and the go-ahead to cut the build

## Known limits, going in with eyes open

- **The size estimate is a real count once a map is on disk, not a perfect
  one.** It counts junction-to-junction segments the same way the engine
  builds them, but does not replicate the engine's own cleanup (duplicate
  removal, T-junction merging and the like). Checked against measured runs:
  Tokyo within 9%, Barcelona within 15%, Venice within 28% (all closer than
  the flat guess it replaced, which was 2.7x too low for Venice). Singapore
  remains far off (86% high) — its own OpenStreetMap data is unusually
  duplicate-heavy (already true of it in the engine numbers earlier in this
  work: 2,697 km of unlabeled shadow footways alone), and cleaning that away
  in Dart rather than in the engine was judged not worth the risk of quietly
  drifting from what the engine actually does. Reported plainly rather than
  smoothed into a false precision.
- **The network label the app shows is read from the study's own record
  (`meta.json`), not re-derived from the results file itself.** The fast
  results sidecar most studies open through does not carry the variant, and
  extending that file format was out of scope for the app-only work — this
  is correct everywhere it was checked, but it is a deliberate design choice
  worth your own look rather than a silent one.
- **A footway or sidewalk the app excludes shows as kilometres removed in
  the results screen's cleaning report, not as its own mark on the cleanup
  map or the printed atlas.** The engine does not currently record WHERE
  each exclusion happened (only the R-AREA square outcomes carry a
  position) — a `core/ss-core` change, not something the app side could
  reach this round.
- **Older builds and iCloud.** A walkable pin synced to a build 38 device
  lands in its own folder and is never mistaken for a vehicular one or
  overwritten — but if someone taps it there, that old build starts a new
  vehicular study at the same pin rather than opening the walkable one (old
  code cannot compute the walkable id). Not destructive, just confusing;
  the `studyw:` key change above is what stops the pin reaching that device
  at all once everyone is on build 40 or later.
- **Move pin and route tracing on a "Run as…" sibling's own screen are
  fully wired** (its own re-run, its own move-pin dialog, its own route
  graph) — this was the one piece flagged as missing after step 3 and is
  closed as of this stop.

Full technical detail: `docs/pedestrian-network-2026-09-20.md` (engine),
`docs/walkable-step3-2026-09.md` and `docs/walkable-step3b-and-4-2026-09.md`
(the app), and the 2026-09-20 entry in `docs/HANDOFF.md` §0a.
