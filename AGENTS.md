# AGENTS.md — start here (any agent: Claude, Gemini, Codex, …)

Short orientation for a fresh session. The deep history is `docs/HANDOFF.md`
(1,700+ lines, newest summary at the top). This file wins over guesses; the
code wins over this file.

## What this is

SpaceSyntaxApp: a free, open-source, on-device space syntax app (angular
segment analysis, tulip-1024) for the space syntax community. It runs on
OpenStreetMap street and walkable networks and is held to exact agreement with
UCL `depthmapX` v0.9.1. Rust engine in `core/` (GPL-3.0-or-later), Flutter app
in `app/`.

**Owner:** Leandro Poco. Urbanist and space syntax expert, not a systems
programmer. Explain in plain English, short and scannable.

## Live state (updated 21 Dec 2026, Build 55 shipped)

- **Live build:** `1.1.0+55` (Build 55), `main` at `4c4650a`.
- **Build 55 adds:** Full UI wrapping/truncation/overlap polish across all screens, **Your location** button + live blue GPS dot on Results, Network Inspector, Pin, and Region maps, plus two engine fixes (R6.0 duplicate-line midpoint guard so median-separated dual carriageways survive, and pedestrian rescue of tagged sidewalks/crossings serving excluded `foot=no` avenues like Orchard Road; 9/9 `depthmapX` ACCEPTED, bundled tutorial samples regenerated).

| Platform | Where it is | How it is built |
|---|---|---|
| macOS (universal) | `mac-55` + `mac-latest.json` on `leandrop0x/ss-extracts` | `tools/build-macos.sh`, `tools/notarize-macos.sh` |
| iOS / iPadOS | TestFlight, build 55 VALID | `tools/build-ios.sh`, `tools/upload-ios.sh`, `tools/asc-status.py 55` |
| Android | Shorebird-enabled `SpaceSyntaxApp-55.aab` ready in `SpaceSyntaxApp Play/` (for Play Console upload) | `tools/build-android.sh play` (Shorebird OTA patches enabled from `1.1.0+55`) |
| Linux x64 | `linux-55` + `linux-latest` on `ss-extracts` (mirrored by hand: no `SS_EXTRACTS_TOKEN` secret) | `.github/workflows/linux-release.yml`, `tools/build-linux.sh` |
| Windows x64 | CI engine parity only, no public installer yet | `.github/workflows/windows-release.yml`, `tools/build-windows.ps1` |

**Active plan:** `SpaceSyntaxApp Docs/SpaceSyntaxApp - Audit Roadmap &
Execution Ledger (Post-Build 51).pdf` (one level above this repo).
- L0: these pointer files and a status refresh.
- L1, Build 52: SHIPPED 13 Dec.
- L2 + L3, Build 53: SHIPPED 13 Dec (bundled IBM Plex fonts + Unicode PDFs + 5-platform Google Drive sync + tombstones + iCloud 1 MB quota guard).
- L4 (Optional): on-demand full study `.zip` bundle backup to Google Drive.

## Never do these

1. **Never change the store ID `dev.leandrop0x.foreground`.** That covers the
   bundle ID, Android `applicationId`, the macOS container and the iCloud KVS
   ID `34HB2Y7F9A.dev.leandrop0x.foreground`. Changing it breaks store
   upgrades and existing users' synced pins.
2. **Never stage, edit or revert these 4 uncommitted Windows files** (they
   belong to another session):
   `app/windows/runner/resources/app_icon.ico`,
   `tools/build-windows-installer.ps1`, `tools/sign-windows.ps1`,
   `tools/windows-installer.iss`. Stage by explicit path, never `git add -A`.
3. **Never touch `../space-syntax-app/` (v1)**. It is retired.
4. **Never read or print secrets:** `~/keys/…`, `key.properties`, `*.jks`,
   `*.p8`, `~/.appstoreconnect/…`.
5. **Never bump the version or upload or publish anything** (TestFlight, Play,
   `gh release`, `mac-latest`, `linux-latest`) without the owner's explicit
   yes for that build. Send a plain-English change summary first.
6. **No commercial studio branding.** The app stays independent of the
   Consilio / PlaceWright studio suite (owner ruling, 11 Dec 2026).
7. Never use `git push --force`, `--no-verify`, `git reset --hard` or
   `git branch -D`.

## Ship gates (every build)

- Engine: `cargo test` passes on both Mac slices (`aarch64` + `x86_64-apple-darwin`).
- If `core/` changed: `tools/oracle-run.sh` against `depthmapXcli` v0.9.1
  gives **9/9 ACCEPTED**. Also CSV parity against the previous build where
  results are meant to be unchanged.
- App: `flutter analyze` 0 issues; `flutter test` all pass.
- Binaries: 9/9 exported `ss_*` symbols per slice (Mac universal, iOS archive,
  Android 3 ABIs, Linux ELF, Windows DLL).
- macOS: notarized and stapled; launch it and read the `amfid` log for `-413`.
  `codesign`/`spctl` alone cannot catch this.
- Engine changes ship as full store builds. Dart-only changes may go to
  Android as a Shorebird patch.

## How to run heavy jobs on this Mac

- One heavy job at a time: `nice -n 10`, `flutter test --concurrency=2`,
  `CARGO_BUILD_JOBS=4`, `GRADLE_OPTS="-Dorg.gradle.daemon=false"`.
- Do not use `taskpolicy -b` for Gradle; it stalls.
- Flutter: `~/dev/flutter/bin/flutter`. A no-space shortcut to this repo:
  `~/SpaceSyntaxApp/space-syntax-app-v2`.
- Widget tests that start isolates or file writes must escape `FakeAsync`
  (see `Zone.root.run` in `app/lib/pipeline.dart`). Linux/Windows CI has no
  `path_provider`; set `containerRoot` to a temp dir in tests.

## Two-seat working (Claude)

An architect seat reviews; a builder seat writes code. Architect watch scripts
in `tools/architect/` (`watch_build.py`, `watch_ship.py`, `watch_step.py`)
tail the builder's transcript. They stop the run on anything that leaves the
machine (upload, publish, push to `ss-extracts`, Android build), on key or
secret access, and on GUI launches.

## Owner's document rule

**The owner does not read Markdown.** Anything meant for him goes out as a
**PDF** in `SpaceSyntaxApp Docs/` (`tools/md2pdf.py` or reportlab), with a
short plain-English summary in chat. `.md` files are for agents only.

## Where things are

- `docs/HANDOFF.md`: deep history and lessons (do not delete old entries).
- `docs/punchlist.md`: plain-English list of what each build did.
- `docs/methods-spec.md`, `docs/user-guide.md`: method and user docs. Keep
  them in step with method changes.
- `docs/review-build50-depthmapx.md`: latest oracle review.
- `core/ss-core`, `core/ss-ffi`, `core/ss-cli`: engine, C ABI, CLI.
- `app/lib/`: Flutter app. Search is in `screens/place_search_field.dart`;
  extracts in `extracts.dart`; sync in `cloud_sync.dart` / `drive_sync.dart`.
