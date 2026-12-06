# Note for the next builder — curve splitting becomes a study setting (owner's ruling, 6 Dec 2026)

**Status: NOT STARTED. Leave as a note until the owner opens the next build.** Background and measurements:
`docs/review-build50-depthmapx.md`.

**Ruling (Leandro Poco, 6 Dec 2026):** build 50's curve splitting ("depthmapX curve alignment", commit `9abbcfa`) becomes a
**study setting, OFF by default**, so a new study gives the same results as build 46. Do not re-ask.

## What to change

1. **Engine default (`core/ss-core/src/model.rs`).** `Params::default()` sets `simplify_tolerance_m: -1.0` (the existing
   "legacy unsplit polyline mode": `graph.rs` `simplify_and_split_bends` returns early); `for_variant(Pedestrian)` stops
   overriding it. The 3.0 m (vehicular) / 1.5 m (walkable) tolerances stay as the values used **when the setting is on**.
   `oracle_straight` is unchanged (the oracle rig must keep working exactly as now).
2. **The setting.** One per study, saved with the study's settings (the `CloudStudy` JSON, so it syncs like the rest), passed
   to the engine through the existing FFI key `simplify_tolerance_m` (`core/ss-ffi/src/lib.rs` ~l. 152): off → `-1.0`; on →
   3.0 vehicular / 1.5 walkable. Proposed label in study setup (advanced): **"Split curved roads at their bends (depthmapX
   style)"**, with one line under it: *"Curves become several straight segments, as depthmapX counts them. Results differ
   from studies made without it."* A study saved without the field means **off**.
3. **Record it.** Write the setting into the study manifest and every export, and show it with the study's results, so a
   reader can tell which rule produced the numbers. Studies computed in builds 47–50 had it **on**; release notes say so.
4. **Docs.** Methods spec §R7.1 and the user guide describe both rules and the default.

## Gate (re-run independently by the reviewer)

- `cargo test` (update the two tests asserting 3.0 / 1.5 as defaults in `model.rs` ~l. 724–728; add tests for off/on).
- **Off = build 46, byte for byte:** `ss-cli run` (no `--straight`, R800, study 1,200 m) on
  `~/dev/ssa-walkable-data/{venice,barcelona}.json`, walkable and vehicular — the four results CSVs identical to build
  46's (`7e3682f`, worktree `~/dev/ssa-round46`, `core/target/release/ss-cli`).
- **On = build 50, byte for byte:** the same four runs with `--simplify-m 3` (vehicular) / `1.5` (walkable) identical to
  build 50's (`ddb059d`).
- **depthmapX:** `tools/oracle-run.sh` the 9 benchmark runs in the review — 9/9 ACCEPTED.
- App suite green; a test that a study JSON without the field loads as off.

**Release:** engine change → a full store build on every platform, not a Shorebird patch.
