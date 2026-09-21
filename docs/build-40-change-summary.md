# Build 40 change summary — the walkable network and the Mac update notice

For your review before anything is cut or uploaded. This does not authorise a
build — it is the plain-language account the standing rule asks for first.

**Revised 21 September**, after your approval of the walkable-network-only
version below: the Mac update notice (P22) was designed and added the same
day, at your request. Everything under "the walkable network" is unchanged
from what you already approved; everything about the update notice is new
since then and needs its own look — see the ship-gate list.

**Revised again the same day**, after independent review of the update
notice found two gaps before anything could be signed: the Download button
would have opened whatever URL the manifest said, unchecked, and the
sha256 the manifest already carries was parsed but never shown. Both are
fixed below and the whole notice was rebuilt and re-gated a third time.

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

**Also new, added after your review of this summary the first time round:
the Mac app now tells you when it is out of date (P22, your request today,
"i want the mac app to update automatically").** iPhone and iPad already
update themselves through TestFlight; the Mac app had no way to do this at
all until now. On launch, at most once a day, it quietly asks a small file
on GitHub whether a newer build exists. If one does, the Library screen
shows a banner: the new build number, a one-line note, its **sha256** in the
same short monospace form the release notes already use — so you can check
what you downloaded against it, the project's own rule for identifying a
Mac build — a **Download** button that opens the download page in your
browser, and **Skip this build** if you'd rather not be asked again about
that particular one (a later build still tells you). Offline, or if
anything about the check goes wrong, it says nothing at all — this must
never look like an error or get in your way.

**The Download button only ever opens a link to this project's own releases.**
The manifest is a remote file, and its `url` was originally going to be
handed straight to the command that opens it — a wrong host, a non-`https`
link, or a value crafted to be misread as a command flag would all have
gone through unchecked. It now has to be an `https` link to `github.com`
under this project's own `ss-extracts` releases before the button appears
at all; anything else and the rest of the banner still shows (the build
number, the note, Skip), just with no Download button, silently, the same
as any other failure this notice is built to shrug off.

**It does not install anything for you, on purpose.** The banner only opens
the download page; you still drag the app to Applications yourself, exactly
as today. Writing into Applications needs privileges this app deliberately
does not ask for, and an automatic install that failed half way would leave
you with a broken copy instead of your working one. Sparkle, the standard
tool for a dragless install, was considered and set aside for this build —
it would add a third signing secret to a project that has already lost one
and burned another, for a benefit smaller than just telling you.

**One gap, by design, until whatever build ships after this one:** build 40
itself has nothing to check against yet — the small manifest file is only
uploaded after a DMG is published (see "Publishing" below), so build 40's
own check finds nothing, silently, exactly like being offline. From the next
published build onward, every build finds out about the one after it
automatically.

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
- **The update notice needed no native code and no new package.** It reads
  the app's own bundle version from the `Info.plist` beside the executable,
  the same bundle-relative path `engine.dart` already uses to find the
  engine library, and it is the first place in the app to shell out to
  macOS's own `open` command for the Download button — both plain `dart:io`,
  no `url_launcher`, no `package_info_plus`. Pure Dart, in
  `app/lib/mac_update.dart`.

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
- **The Mac app and the iOS archive, three times over.** Once for the
  walkable merge, again once the update notice was added, and a third time
  once independent review found the two gaps fixed above — each time
  because the change lives in shared Dart, not because the engine changed.
  The engine library itself never needed rebuilding after the merge —
  `cargo build` confirmed nothing under `core/` changed on either later
  round, so the same engine binary is embedded in all three.

## The ship-gate list

- [x] Merge `walkable` into `main` — `a40fdac`, pushed along with the review
      commits already sitting on `main`
- [x] `pubspec.yaml`: `1.0.0+38` → `1.0.0+40` (there is no build 39; nothing
      is cut at 39) — `95ae2cf`
- [x] Engine: 94 tests, native and the Intel slice (`--target
      x86_64-apple-darwin`) — reconfirmed on every later rebuild; `cargo
      build` shows nothing under `core/` changed since the merge, so this
      is the same engine binary all three times
- [x] `git diff` against the build-38 commit itself (not just pre-merge
      `main`) on `core/ss-core/src/analyze.rs`: 0 lines — the strongest form
      of the guarantee: the analysis code shipping in 40 is the code already
      on TestFlight
- [x] Vehicular byte-identity: Singapore and Barcelona, `ss-cli` output
      identical to pre-feature `main`
- [x] `pubspec.yaml`, `ios/`, `macos/`, `android/`, `tools/build-*`
      untouched, except the two named Swift lines — true of the walkable
      merge and still true after the update notice, which is Dart-only
- [x] Rebuild and relink the engine libraries (iOS, Mac) from the merged
      tree — done once for the merge; not repeated for the update notice
      since nothing engine-side changed
- [x] `flutter analyze`: clean
- [x] `flutter test`: **130 passed** / 7 pre-existing skips (fixture gaps,
      unchanged), three runs, no flakes. 24 of the 130 are the update
      notice's own, all offline: reading the app's own build number from a
      real-shaped `Info.plist`; a manifest with a higher / equal / lower
      build than installed; truncated JSON, a mistyped key and a
      non-numeric `build` all ignored with no crash; a missing `sha256`
      still parses, just empty; no network handled silently; *Skip this
      build* suppressing only that build and not a later one; the 24-hour
      throttle; and, for the two fixes below, a genuine release URL trusted
      while an `http` link, a `file://` link, a look-alike host, a
      different repo on the right host, and a value starting with `-` are
      all rejected with no button and no crash.
- [x] A real device build (not just typechecked) with the two Swift lines
      in, rebuilt twice more as the update notice was added and then fixed:
      Mac universal dylib `x86_64 arm64`, 9/9 symbols on each slice each
      time, embedded copy also `x86_64 arm64`; iOS archive
      `CFBundleVersion` 40, ship gate `xcrun dyld_info -exports` = 9/9
      named symbols, every time. `strings` on the final build confirms the
      update notice's own text lives in the Mac binary and not the iOS one.
- [x] **Your review of this revised summary and the go-ahead to cut the
      build — approved 21 September**, covering the walkable network, the
      update notice, and both fixes to it.
- [x] Click-through on a real device — **waived by you, 21 September**
      ("ship it, no more stopping between steps... skip the click-through
      entirely; that is his decision"), not performed.
- [x] Mac signed, notarized, stapled, DMG built and independently
      re-verified: `SpaceSyntaxApp-40.dmg`, sha256
      `79080a6118535d3186d0cae7a680a95c7570626f725439707ead83e0ff84e576`,
      25,614,949 bytes; `lipo -archs` `x86_64 arm64`; `spctl` accepted
      (Notarized Developer ID); `stapler validate` passes on the DMG and
      the app inside. Launched the stapled app and read the amfid log
      fresh: 80 lines, 0 containing 413/denied/reject/fail/error.
- [x] iOS archive exported and uploaded to App Store Connect; **build 40 is
      VALID on TestFlight**, confirmed with `tools/asc-status.py 40`
      against the raw API response (its display truncates Apple's
      timezone-offset timestamp, which made a fresh upload look 7 hours
      old until checked properly — noted in HANDOFF, not fixed this round).
- [x] **Published, on your explicit separate confirmation.** DMG:
      https://github.com/leandrop0x/ss-extracts/releases/tag/mac-40 —
      `gh release view mac-40 --json assets` confirms the live asset's own
      digest (`79080a6118535d3186d0cae7a680a95c7570626f725439707ead83e0ff84e576`)
      and size (25,614,949 bytes) match what was verified above, not just
      asserted. The `extracts-b5`/`-b10`/`-b15`/`extracts`/`extracts-overture`
      tags are untouched — checked before and after. Manifest:
      https://github.com/leandrop0x/ss-extracts/releases/tag/mac-latest,
      `mac-latest.json` built from that same verified digest and fetched
      back end-to-end from the real URL the app uses, byte-identical to
      what was published. One cosmetic slip caught and fixed: creating the
      `mac-latest` release took over GitHub's own "Latest" badge from
      `mac-40` on the releases page (no effect on the app, which reads
      fixed tags, but confusing for a person browsing there) — reset with
      `gh release edit mac-40 --latest`.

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
- **The update notice cannot install anything, by design, not by
  omission** — see "It does not install anything for you" above. If you
  want a true one-click, silent install later, Sparkle is still the
  standard answer; it stays on the punchlist as a later option, not
  something this build attempts a lighter version of.
- **Publishing gains one step, done for the first time with this build.**
  `mac-latest.json` is now live, uploaded after the DMG with a `sha256`
  checked against the published asset's own digest rather than asserted
  (see the ship-gate line above). The same step applies to every build
  after this one: nobody sees a banner until the next `mac-latest.json`
  points past whatever they already have.

Full technical detail: `docs/pedestrian-network-2026-09-20.md` (engine),
`docs/walkable-step3-2026-09.md` and `docs/walkable-step3b-and-4-2026-09.md`
(the app), `docs/mac-auto-update-2026-09-21.md` (the update notice, P22),
and the 2026-09-20 entry in `docs/HANDOFF.md` §0a.
