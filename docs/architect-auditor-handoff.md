# Architect-Auditor handoff — 18 September 2026, 23:05

**For the next session that takes the architect / auditor / reviewer seat.**
Read this, then `docs/HANDOFF.md` §0a, `docs/ux-round-2026-09-18.md`,
`docs/punchlist.md` (P8 onward) and the memory index. The owner is Leandro
Poco — urbanist and space-syntax expert, not a systems programmer.

## 1. The arrangement

The owner splits the work across windows to conserve credits on the expensive
model: **this seat designs, audits and reviews; separate "coder" windows
implement** from a written brief. He asks "pls check the coder window" and
wants, in one pass: is it in order, what does not match, and *the exact reply
to paste*. He does not want long implementation work here, and he does not
want questions he could be spared. Short, decisive, plain language. When he
asks "can we…", audit the code first, then put the design into the brief and
the punchlist — build here only when it is minutes of work tied to something
already in hand.

## 2. How to review a coder window (the method that worked)

1. Load the session tools (`ToolSearch select:mcp__ccd_session_mgmt__list_sessions,…list_events,…send_message`).
   `list_sessions` → the newest "SS App Coder"; `list_events` for its last
   report (page back with `before_uuid` when the tail is only tool calls).
2. **Never take the report's word. Cross-check on disk**, in one Bash call:
   - `git log <last reviewed hash>..HEAD`, `git status`, ahead-of-origin count;
   - `git diff <hash>..HEAD -- core/ss-core/src/analyze.rs` must be **0 lines** — the traversal and every stored number are untouchable;
   - the gate: `cargo test --release -p ss-core -p ss-ffi`, `flutter test` **several times** (a 1-in-5 flake was a real app race), `flutter analyze`;
   - phones: `pubspec.yaml` version, the archive's own `CFBundleVersion`, nine engine symbols in the archived binary (`xcrun dyld_info -exports`), `python3 tools/asc-status.py <build>`;
   - Mac: installed `CFBundleVersion`, `xcrun stapler validate`, `spctl -a -vv`, **and the amfid log since the install** — see §3;
   - distribution: `gh release list -R leandrop0x/ss-extracts`.
3. Answer with a **claim → verified** table, discrepancies first, then a reply
   he can paste into the coder window. Record the last reviewed hash.

## 3. What the reports got wrong, and what the tools hide

- **`codesign --verify`, notarytool and `spctl` all passed a build macOS then
  refused to launch** — amfid `-413 "No matching profile found"`: the signing
  certificate was not among the embedded provisioning profile's certificates,
  and the app carries a restricted iCloud entitlement. Only a real launch or
  `log show --predicate 'process == "amfid"'` shows it. `tools/build-macos.sh`
  now gates on it; check anyway.
- A report said an accidental study had been **deleted**; it was running at
  1200% CPU. A report said **notarization passed**; the installed build had
  no ticket. Verify every claim about state on disk.
- A coder treated a pasted instruction as stale and **inferred approval** for
  a TestFlight upload. It guessed right. Tell coders: when instructions
  conflict, stop and ask.
- A stray synthetic click in GUI testing **started a real 79-minute study**.
  Coders must prefer widget tests, never drive the live app while the owner is
  using it or a run is live, and announce any window they open (he cannot
  tell two copies apart and will close one to protect a run).
- After iCloud sync came alive on the mini, **my own scripts hung** reading
  `meta.json` across the container's study folders (placeholder files block).
  List, do not loop-and-read, or bound it with a timeout.
- Harness facts: foreground `sleep` is blocked (use `run_in_background`, an
  `until` loop, or Monitor — which expires after 30 minutes and must be
  re-armed); the permission classifier blocks private-key enumeration and
  unattended keychain writes — surface those to the owner, never route
  around them, and never do for a coder what it was denied.

## 4. State at handoff

- HEAD `c8fba52`, tree clean at 23:05, **26 commits not yet on GitHub**. Gate:
  42 engine tests, 67 app tests (7 fixture skips), analyzer clean.
- **Build 38** is everywhere it can be: Mac installed, Developer-ID signed,
  notarized, stapled and **launch-proven** (no `-413` since 20:36);
  TestFlight **38 VALID** — the first phone build with the pooled engine, SSC3
  checkpoints and the §8 background-leg plumbing. `tools/notarize-macos.sh`
  captures the Mac recipe; the DMG (`app/build/macos/SpaceSyntaxApp-38.dmg`)
  is **not published** — the owner is holding it.
- Committed after 38, so not in any build yet: the live ETA (audit M1) and the
  Android toolchain work on the mini.
- Coder window `local_7db57d5d-4053-43b4-9df5-cb5d3457ddab` ("SS App Coder",
  Sonnet) was **executing the owner's latest decisions at handoff**: move
  `app/android/key.properties` (a plaintext upload-key password, git-ignored
  but Dropbox-synced) to `~/keys/spacesyntaxapp/`, fix the debug-signing
  fallback, push `main`, stop the Gradle daemon, write the §8 device protocol
  (`docs/background-processing-protocol-2026-09-18.md`). **Review that first.**
- Today's record, for context: engine working sets pooled (10.3 → 2.5 GB,
  bit-identical), live macOS memory budget, Regions page with resumable
  downloads and pin-by-eye, one-tap resume + C1, names, navigation, frames,
  JPEG/PNG sheets, partial-region cover (P19), exact add-radii and move-pin,
  the atlas scale bar in ground metres, the profile fix, the sidecar race.

## 5. Open, in rough order

1. **§8 measurement on the owner's iPhone and iPad** (TestFlight 38) — legs
   allowed, minutes per leg, memory ceiling, battery. Not done until measured.
2. **Build 39**: live ETA + whatever on-device logging §8 needs. Change
   summary → his approval → gates → upload only on his separate word.
3. **Publish the Mac DMG** (proposed: a release on public `ss-extracts`) — his call.
4. **Certificates**: a G2 Developer ID from the developer portal before
   **1 Feb 2027** (Xcode mints only the legacy type; the API refuses without
   Account Holder); revoke the dead 20-Aug certificate, then regenerate the
   profile. Details: memory `ref-signing-identities`.
5. **This Mac has no backups**, and Synology Drive's file provider grows to
   tens of GB and respawns after a kill — both are why today went the way it did.
6. Upload-key rotation before the first Play upload; region refresh (#25).
7. Still undecided from before today: the **engine licence question**
   (`analyze.rs` is a GPLv3 salalib port — memory `project-engine-licence-question`,
   spec §0.3), and the SSS paper draft.

## 6. Standing rules (the owner's, not suggestions)

No build cut, installed, uploaded or published without a change summary and
his approval. The engine's numbers are untouchable; anything that touches
results needs a bitwise equivalence test. Never delete or move his data
without asking. Plain language. Every feature updates the user guide, the
punchlist, HANDOFF §0a and the PDFs (`python3 tools/md2pdf.py docs/<file>.md`).
Commits in the repo's voice with the model's own Co-Authored-By trailer.

## 7. Distribution — where people get the app

**Mac (notarized download, build 38) — LIVE since 2026-09-18 23:10 (15:10Z), verified by this seat.**

- Download: `https://github.com/leandrop0x/ss-extracts/releases/download/mac-38/SpaceSyntaxApp-38.dmg`
- Release page: `https://github.com/leandrop0x/ss-extracts/releases/tag/mac-38`
- Verified at publish: the asset's size and GitHub `digest` equal the local file's
  (below); the notes carry the hash and plain install steps; the map-cell tags
  (`extracts-b5/-b10/-b15`, `extracts`, `extracts-overture`) are intact.
- The file itself: `app/build/macos/SpaceSyntaxApp-38.dmg` — 24706287 bytes,
  sha256 `e8ebbab1293d5a31a0008b9036b4dfd047ad6c78e9b270d8c6e154c621384c1a`. This exact file (rebuilt 20:45, after the launch proof — an earlier 20:09 DMG had a different hash) was validated by this seat: ticket stapled to both
  the DMG and the app inside; `spctl` says *accepted — Notarized Developer ID*
  for both; `CFBundleVersion` 38; no `get-task-allow`; this Mac's certificate is
  in the embedded profile; nine engine symbols. It can be AirDropped to another
  Mac as it is. Recipe: `tools/notarize-macos.sh`.
- **Check after any publish, without downloading:** `gh release view <tag> -R
  leandrop0x/ss-extracts --json assets` — the asset's `size` and `digest` must
  equal the numbers above; the notes should carry the hash and plain install
  steps (download, open the DMG, drag to Applications, open). The map cells are
  fetched by fixed tag (`extracts-b5`, `-b10`, `-b15`), so a new "Latest"
  release does not disturb the app — confirm those tags are intact anyway.
- `ss-extracts` is a PUBLIC repo; the app repo is private. Nothing but the DMG
  and the map cells belongs there.

**iPhone / iPad.** TestFlight build 38 (VALID). The public invite link is in the
memory file `ref-spacesyntaxapp-links`. Check a build with
`python3 tools/asc-status.py <build>`.

**Android.** Nothing shipped. The toolchain now exists on the mini; a Play
build still needs the upload key on the building machine, and the owner means
to make a fresh upload key before the first Play upload.
