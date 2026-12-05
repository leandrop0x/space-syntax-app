> **WORKSPACE MOVED, 20 November 2026.** The workspace is now `Dropbox/SoftwareDevelopment/Space Syntax App` on the dock (this repo, `ss-extracts`, `ss-wiki`, `SpaceSyntaxApp Docs`, `SpaceSyntaxApp Play`, same layout). **Work from the no-space shortcut `~/SpaceSyntaxApp/space-syntax-app-v2`**; `~/Dropbox/LRP48GBMiniWorking` is retired and every older path below means the new one. External worktrees (`~/dev/ssa-r45-audit`, `ssa-round46`, `ssa-walkable`) were repaired to this repo. Claude sessions opened at the new folder record transcripts under `~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App` (the watch tools' default `PROJ_DIR`). Verified rollback copy (outside Dropbox): `Working Projects/SpaceSyntaxApp-migration-rollback-2026-11-20` — deleting it needs the owner's yes. First build after the move: watch for space-in-path failures.
>
> **READ THIS BOX FIRST — EIGHTH HANDOFF STATE, 17 October 2026. It supersedes every box below it.**
>
> **ROUND 45 / BUILD 45 SHIPPED.** Full record: `docs/round45-brief.md` (steps 0, 1, 1b, 2, 2b, 3, all reviews, the
> build, ship notes). `main` at `6e7d96b`+ (version 1.0.0+45; app/lib and core equal to the accepted `3669b9b`).
> - **New in 45:** P35 Nearby Wi-Fi transfer (all platforms, QR or typed code); P34 Android pin sync via the user's own
>   Google Drive (off by default; Android-only sign-in package, the Apple apps untouched); Shorebird over-the-air
>   updates on Android (release 1.0.0+45 **active**, Flutter 3.47.7; iOS and Mac are on 3.47.1).
> - **Mac:** `mac-45` published, Latest, `mac-latest.json` → 45 (fetched back, sha256 `e65afd05…`).
>   Link: https://github.com/leandrop0x/ss-extracts/releases/download/mac-45/SpaceSyntaxApp-45.dmg
> - **TestFlight:** 45 uploaded 16 Oct (delivery `750ae41d…`). **Confirm VALID** (App Store Connect API: `tools/asc-api.py`'s
>   `call()` takes paths WITHOUT `/v1`, e.g. `/apps?filter[bundleId]=…`, then `/builds?filter[app]=<id>&sort=-uploadedDate`).
> - **Play:** internal testing = 45 live (17 Oct). Closed test ("Closed testing - Alpha") = 45 **sent for review** 17 Oct.
>   Listing reworded ("a port of … depthmapX … GPLv3" + credits link) and the new Data safety form are published
>   (Last published 17 Oct). All six listing images are declared AI-made (owner). Testers on the closed test: 3 of 12.
> - **Public docs (`ss-extracts`):** privacy policy rewritten for 45 (`3566929`); **credits.md** published (`7fc2839`);
>   the policy footer links to it.
> - **Google Cloud project `spacesyntaxapp`** (owner's leandro.poco@gmail.com; never shown): Drive API, consent screen
>   **In production**, scope drive.appdata only (non-sensitive), support email spacesyntaxapp-support@googlegroups.com,
>   5 Android OAuth clients (Play current + 2 earlier keys, upload, debug). No Web client (not needed: authorise-only).
> - **Shorebird:** CLI at `~/.shorebird/bin/shorebird` (not on PATH), owner signed in. `tools/build-android.sh play`
>   releases with Shorebird (`FLUTTER_PIN=3.47.7` override); `tools/patch-android.sh <1.0.0+NN> [staging|stable]`, which
>   has never been run.
>
> **Windows open:** none working. Archive with the owner's ok: "Round 45 Step 1: Local Wi-Fi study transfer" (coder,
> `local_1499cfcf…`, transcript `f3d83b7f…`, ON HOLD with stale queued instructions; do NOT resume it); "Fix the
> intermittent motorway-switch test failure" (`local_3d699fb0…`, done); this architect (`aa92d2c7…`).
>
> **Next, in order (the owner has the list as `docs/next-steps-2026-10-17.pdf`):**
> 1. **Owner:** device check of 45 (Nearby phone↔Mac, Drive sync on two Androids, prompts) plus 44's three open
>    items; **recruit closed testers** (12 for 14 days; opt-in https://play.google.com/apps/testing/dev.leandrop0x.foreground);
>    **the Varoudis letter** (`docs/letter-to-varoudis-draft.md`, swap its Gmail for bydesign) and open `core/` under
>    GPLv3. Both are more pressing now that the credits say "port".
> 2. **Round 46a, the first Shorebird patch (Dart only, staging first, the owner's yes):** merge branch
>    `flake-motorway-test` (`09717af`, ACCEPTED, a real engine-free race); the Nearby receiver **idle timeout**
>    (60 s, brief note in round45-brief); remove the **Overture** line from the Credits screen (no Overture code
>    exists). Then check the patch reaches a phone via staging.
> 3. **Build 46 (store release):** remove `USE_BIOMETRIC` / `USE_FINGERPRINT` (pulled in by google_sign_in_android;
>    `tools:node="remove"`) after Drive sign-in is proven on a device.
> 4. **App Store submission** (never done; no 14-day rule): listing, screenshots, privacy answers, for the owner.
> 5. Windows (`docs/windows-plan.md`: Microsoft Store; Claude Code on his Windows PC; byte-identity proof first);
>    Linux package/prompts for DeepSeek/ChatGPT (cleaned of secrets and docs) on request; P27; region mode to 2 km;
>    a public app name; G2 Developer ID before 1 Feb 2027.
>
> **Lessons from round 45 (keep):** (a) **never `git commit -a`** in the Dropbox tree; commit docs by path (a side
> session's code was swept into main and into a Mac build). (b) **One heavy job at a time** on this Mac: three suites
> at once stalled loopback tests and misled everyone. (c) **Verify the signed artifact, not the config file**:
> `build-macos.sh` signed with a hard-coded entitlement list that step 1 never updated (now gated). (d) Side
> sessions: `use_worktree: true`, told never to edit the Dropbox tree, told to stay idle with no check-ins.
> (e) Messages queued in a stopped window run when it next wakes, so say "hold" explicitly. (f) The watch's
> `BREACH?` fires on report heredocs and on reading or editing `build-android.sh`: read, then re-arm.
> (g) The owner wants short updates, no chatter from side sessions, and download links as plain links.
>
> **READ THIS BOX FIRST — SEVENTH HANDOFF STATE, 15 October 2026 (evening). It supersedes every box below it.**
>
> **BUILD 44 IS SHIPPED AND THE ROUND IS CLOSED.** `main` `ad9c67d`+ (merge `b341e65`, 1.0.0+44 at `d916a1d`).
> Every artifact verified by this seat (`docs/round43-brief.md`, "Build 44 — verified" and the ship notes after it).
> **Mac:** `mac-44` published, Latest, public DMG byte-identical to the launch-checked file; `mac-latest.json` → 44.
> **TestFlight:** 44 VALID (invite https://testflight.apple.com/join/PHDjM1YS). **Play:** app created in the personal
> account "PlaceWright" (8694082833866576215, app 4976474066540588958, package `dev.leandrop0x.foreground`); internal
> testing live; **closed test APPROVED 15 Oct**, 178 countries, lists "Consilio + Core" (16) and "external testers" (22,
> shared with PlaceWright); **3 testers opted in** at handoff — needs 12 for 14 consecutive days before production.
> Opt-in: https://play.google.com/apps/testing/dev.leandrop0x.foreground. Store listing, all 10 App content
> declarations, content rating (Everyone / PEGI 3) done.
>
> **How uploads work now (owner, 15 Oct: "you are the architect- i should be coordinating with you"):** the owner
> approves uploads/publishes in THIS window and the architect runs them itself after verifying the exact files —
> Mac: `gh release create mac-NN` + `mac-latest.json` (`--clobber`), fetch both back, compare sha256; TestFlight:
> `xcrun altool --upload-app` on the verified IPA (key ids read as `tools/upload-ios.sh` lines 12–13 do, never printed;
> NEVER run upload-ios.sh, it re-exports); Play: Claude in Chrome (signed in; the in-app browser cannot upload files,
> Chrome's upload tool caps at 10 MB, so a 68 MB bundle needs the owner's one drag). Coders build only. Never send
> the owner to a coder window to re-approve. Public contact email is **bydesign@consilio.ltd**, never his Gmail
> (listing and live privacy policy switched 15 Oct, ss-extracts `d57b088`).
>
> **No coder window is open.** "SS Builder 44" (`local_48e9f638…`, transcript `858fdaf7…`) is finished — archive it.
> **Next, in order (full list: memory `project-launch-roadmap`):** (1) watch the opt-in count; (2) the
> **depthmapX/UCL clearance BEFORE any production application** — open `core/` under GPLv3 (binaries already ship
> from a private repo with no LICENSE), reword the listing's "independent implementation" line (it is a port), send
> the Varoudis letter (`docs/letter-to-varoudis-draft.md`; swap its Gmail for bydesign) — owner said "not now, keep it
> on the list" on 15 Oct, raise it again at production time; (3) App Store submission (never submitted) — can run in
> parallel; (4) build 45: **P34** Android pin sync via Google Drive, **P35** nearby Wi-Fi study transfer (punchlist);
> (5) Windows port, waiting on his signing choice (Store vs Trusted Signing); (6) a better public app name.
> **ROUND 45 BRIEFED (15 Oct, evening):** `docs/round45-brief.md`. Step 1 is P35 (nearby Wi-Fi transfer). Step 2 is
> P34 (Drive pin sync), held until step 0 is done: the owner picks the Google account, then the architect sets up the
> Cloud project and OAuth client. Next: the owner opens a coder window (Sonnet 5.5, medium), branch `round45`, worktree
> `~/dev/ssa-round45`. Arm `watch_step.py` on it.
> Owner's device check of 44 still open (grey NAIN streets, atlas foreground pages, Android→Android study transfer).
>
> **READ THIS BOX FIRST — SIXTH HANDOFF STATE, 15 October 2026. It supersedes every box below it.**
>
> **Handoff rule (owner, 15 Oct):** every window hands off at the END OF EACH ROUND OR BUILD, BEFORE ANY PAUSE LONGER
> THAN A DAY, or at 90% of its context — whichever comes first. Why and how: `docs/handover-prompts.md`.
> `python3 tools/architect/context_pct.py` shows each window's fill. Economy: wake only on watch verdicts; haiku for
> documentation-lookup subagents; fast mode off. Optional cheap fix: the watches raise "BREACH?" on forbidden words
> inside documents the coder writes (`cat > *.md <<EOF` bodies — ~6 false wakes in round 43); narrow that ONLY for
> `cat > <file>.md` heredocs (a `python3 - <<EOF` body is executed and must stay checked).
>
> **Windows (opened 15 Oct, folder `~/Dropbox/LRP48GBMiniWorking` for both, so transcripts land in this project):**
> **"SS Architect 44"** — Opus 5.5, effort medium, fast mode off. **"SS Builder 44"** — Sonnet 5.5, effort medium, fast
> mode off. The architect sends the coder every instruction itself (`list_sessions` → `send_message` to its
> `local_…` id; match it to its transcript with `context_pct.py`); the owner answers decisions only. Retired, to be
> archived: the 8 Oct architect (transcript `660f74cb…`) and the old "SS Builder" (`local_812b71dd…`, `b82ffc4e…`).
>
> **BUILD 44 — APPROVED by the owner, 15 Oct** ("yes" to "go ahead with build 44 now", on
> `docs/build-44-change-summary.md`, `round43` `a721dde`). Covered: merge `round43` into `main`, `1.0.0+43 →
> 1.0.0+44`, engine rebuilt, iOS IPA (`tools/build-ios.sh`), Mac app + DMG notarized and stapled as in build 43
> (`tools/build-macos.sh`, `tools/notarize-macos.sh`), Android Play bundle (`tools/build-android.sh play`) and a test
> APK (`tools/build-android.sh`) — everything at `taskpolicy -b`, Android with `GRADLE_OPTS="-Dorg.gradle.daemon=false"`,
> from the `~/Dropbox/…` path on `main`. **NOT covered — each needs its own yes:** the TestFlight upload, publishing
> `mac-44` / `mac-latest.json`, anything in Play Console.
> **Architect's check (the build-43 recipe, `docs/round42-brief.md` "Build 43 — verified"):** IPA — build 44, 9 engine
> exports, Apple Distribution, App Store profile, get-task-allow false. DMG — build 44, notarized and stapled (DMG and
> app), engine `x86_64 arm64` with 9 exports each, launched from the read-only mount ~20 s **announced to the owner
> first**, quits cleanly, no crash report. AAB — versionCode 44, signer = the NEW upload key (anything with SHA-256
> `000af073…6b3e` is the RETIRED key: stop), permissions INTERNET + fine/coarse location only, 9 exports per ABI
> (`llvm-nm -D`: packaged libraries are stripped). Then report to the owner and ask for each upload.
> Watch for build stages: `PROJ_DIR=~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-LRP48GBMiniWorking
> CODER_TRANSCRIPT=<coder .jsonl> python3 tools/architect/watch_ship.py 60 8` (Bash, `run_in_background`).
>
> **After the build:** the emulator checks on the build-44 test APK (tutorial with a set location, a region study, the
> motorway switch; headless, background priority) and new Play screenshots (padded 9:16, one coloured results map) —
> only when PlaceWright is quiet: ask the current PlaceWright architect window (titled "PlaceWright architect session
> NN"; 86 on 8 Oct) to message this seat, confirm with `uptime` and `list_sessions`, check no other Android emulator
> runs, pause with `kill -STOP` if PlaceWright resumes. Then tell the owner the Android bundle is ready and walk him
> through Play Console (first: personal or organization developer account — a personal account made after Nov 2023
> needs a 12-tester, 14-day closed test before production; internal testing works at once).
>
> **Open, lower priority:** the owner's device check (grey no-value NAIN streets; atlas foreground pages, ">=");
> one intermittent app-suite failure (2 of 23 runs, round 43 step 1 only, cause unknown); P27 natural boundary
> (queued); vehicular region mode up to 2 km and Pasig bridge testing (`docs/region-mode-vehicular-briefing-2026-10.md`);
> the licence letter; the G2 Developer ID before 1 Feb 2027.
>
> **FIFTH HANDOFF STATE, 8 October 2026** (superseded by the box above).
>
> **OWNER'S RULE (8 Oct): every window — architect and coders — hands off at 90% of its context.** Each window has
> ~1,000,000 tokens; `python3 tools/architect/context_pct.py` shows every window's percentage from its transcript;
> `watch_step.py` stops with `HANDOFF_DUE` when the watched coder reaches 90%. Procedure and both opening prompts:
> `docs/handover-prompts.md`.
>
> **Round 43** (brief `docs/round43-brief.md`, every review at its end). Branch `round43` at `a721dde`, worktree
> `~/dev/ssa-round43`. **All of round 43's code is ACCEPTED** (A, A2, 1, 2, 2b). Done with the owner on 8 Oct: key
> rotated (he ran it), privacy policy published on `ss-extracts` (`3dcb02a`, verified live), Android ships as **44 with
> iPhone/Mac**, the atlas prints no foreground without the slider and ">=" for "≥". **Build-44 change summary**
> (`docs/build-44-change-summary.md` on `round43`, reviewed and corrected) **sent to the owner — he HOLDS build 44
> until the weekend (Sunday 11 Oct); ask him then.** On his yes: coder merges, bumps to `1.0.0+44`, builds iOS, Mac and
> Android (`build-android.sh play` + a test APK, Gradle daemon off) at background priority; architect verifies every
> file (Android signer = the NEW key, not `000af073…`), launch-checks the Mac app (announced); uploads are separate yeses.
> Then tell him the Android bundle is ready and walk him through Play Console (personal vs organization account first).
> **Emulator checks** (tutorial with a set location, region study, motorway switch) + new Play screenshots with a
> coloured results map: **ON HOLD with build 44 until the weekend (owner, 8 Oct evening)**; then run when PlaceWright
> is quiet; **PlaceWright architect session 86**
> (`local_a051f2c9-…`) was asked to message this seat when its windows are done or waiting on him; confirm with
> `uptime` and `list_sessions` before starting; pause with `kill -STOP` if PlaceWright resumes. Check no other Android
> emulator is running (an "Android screenshot annotation" project exists on this Mac). Open: one intermittent app-suite
> failure (2 of 23 runs, step 1 only, cause unknown).
>
> **Watch command (last used for the change summary; adapt BASE/MUST_TOUCH):** `PROJ_DIR=~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-LRP48GBMiniWorking
> CODER_TRANSCRIPT=b82ffc4e-….jsonl MAIN_CODER_TRANSCRIPT=<same> WORKTREE=~/dev/ssa-round43 BRANCH=round43
> APP_ALLOWED='^app/((lib|test)/[A-Za-z0-9_./-]+|android/\.kotlin/|android/\.gitignore)$' python3
> tools/architect/watch_step.py b6c0c89 docs/round43-step1.md 10 none 60` (Bash, `run_in_background`). False alarms
> seen: the words `keys/` and `build-android.sh` inside documents the coder writes; `app/android/.kotlin/` (a build
> by-product). The relaxed `ALLOW_ANDROID=1` flag (`33e667b`) was refused by the session's safety check — unused.
> Android builds run with `GRADLE_OPTS="-Dorg.gradle.daemon=false"` (Gradle's daemon escaped `taskpolicy -b`).
>
> **FOURTH HANDOFF STATE, 2 October 2026** (superseded by the box above).
>
> **Shipped:** build 41 (24–25 Sep), build 42 (1 Oct: P32) and **BUILD 43 (2 Oct: P33 motorway switch + P30 faster
> whole-region studies, 47.6 → 4.1 min on Paris walkable, byte-identical) — TestFlight 43 VALID, `mac-43` published.**
> Build 42 (1 Oct: P32, a walkable copy at the walkable scale) — TestFlight
> VALID and Mac `mac-42` published, `mac-latest.json` → 42, all verified from outside. **Now: round 42 → build 43**,
> brief `docs/round42-brief.md` (steps, rulings and every review at its end). Branch `round42`, worktree
> `~/dev/ssa-round42`. **Step 0 (P32) shipped in 42; step 1 (P33, "Leave out motorways, expressways, tollways") ACCEPTED
> at `11cd5f5`** — rule: motorway/motorway_link, trunk closed to BOTH walkers and cyclists (foot=no AND bicycle=no — the
> owner's ruling; plain foot=no took 15 km of EDSA), motorroad/expressway/toll=yes; Paris Rn top 1% motorway/trunk 59% →
> 0%. **Step 2 (P30, faster cleaning, byte-identical) IN PROGRESS** on Opus in the coder window; early claim: Paris
> region pre-analysis ~14 s instead of minutes — unproven until the byte-identity proof. **Then:** build-43 change
> summary → owner's approval → merge, build (from the `~/Dropbox/…` path — Xcode fails on the external drive's
> spaced path), architect verifies the exact files and launch-checks the Mac app (announced), upload, publish (the owner
> approved Mac publication for 42; ask again for 43). **P27 (natural boundary) stays queued after build 43.**
>
> **OWNER'S STANDING RULE (2 Oct): never compete with PlaceWright** (another project on this Mac). Every heavy command
> runs under `taskpolicy -b` (efficiency cores; children inherit it; ~5–40× slower — use `flutter test
> --ignore-timeouts`). `gate_wt.sh` and `vehicular_proof.sh` self-wrap. Pause a runaway job with `kill -STOP`, resume
> with `kill -CONT`, move one to background with `taskpolicy -b -p PID`. Offer cheap fixes like this first.
>
> **Paths changed 30 Sep:** Dropbox moved to the external drive; `~/Dropbox` is a symlink to `/Volumes/LRP 48GB M4Pro
> Dock/Dropbox`. Sessions now live under `~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-LRP48GBMiniWorking/`
> (memory copied there). The coder window is **"SS Coder (fork)"**, transcript `68739765-48e1-4fce-be3d-3d6e26da0f67.jsonl`.
> Watches: `PROJ_DIR=<that dir> CODER_TRANSCRIPT=… WORKTREE=~/dev/ssa-round42 BRANCH=round42 python3
> tools/architect/watch_step.py BASE MUST_TOUCH HOURS none STALL` (`none`: `analyze.rs` must equal `main`);
> `watch_ship.py` for build stages (`ALLOW_ALTOOL=1` for the approved upload). A coder turn that ends while it waits on
> a background job looks like a stop — read its last message before acting.
>
> **8 Oct — both seats handed over** (architect at 78%, coder at 81%). **Round 43 has not started**: no fresh coder window
> was opened. Order now: **step A, the Android catch-up FIRST** (owner, 8 Oct; privacy policy to live on the public
> `ss-extracts` repo — prepared, pushed only on his yes), then step 1, then step 2 (atlas foreground follows the
> slider; 'Foreground only'). Open with the owner: vehicular region mode up to 2 km (his spec: gated streets and
> expressways in) and bridge testing (Link edits on region studies + a before/after difference map) for pedestrian
> bridges across the Pasig — briefing `docs/region-mode-vehicular-briefing-2026-10.md`; the walkable Metro Manila
> region already works on build 43. Android key: the old upload key is EXPOSED — retire, never use; the owner types
> the new key's password himself.
>
> **Round 43 (from 2 Oct):** brief `docs/round43-brief.md`; step 1 = four small fixes (deterministic cleanup marks,
> the estimate knows the switch, the cleanup report names left-out roads, grey for no-value NAIN), in a FRESH coder
> window (the old one hit 81%). Branch `round43`, worktree `~/dev/ssa-round43`.
>
> **Open with the owner:** whole-region vehicular mode (radii to ~5 km, no Rn) as a round-43 candidate; splicing tiles
> only for metropolis scale; the privacy policy's home; the licence letter; Android; G2 Developer ID before 1 Feb 2027.
> The owner works on efficiency: short answers, the coder does the work, Sonnet for small steps, Opus for engine work.
>
> **READ THIS BOX FIRST — THIRD HANDOFF, 24 September 2026 ~18:15. It supersedes every box below it.**
>
> **Round 41 (target build 41)** — brief `docs/review-round-2026-09-24.md` (the owner's nine testing notes, P23–P31,
> every review so far at its end). Branch `round41`, worktree `~/dev/ssa-round41`. **Last reviewed and accepted:
> `31021b1` (step 4, the P27 design — review at the brief's end; `da79068` was step 3c).** Accepted so far: step 0 (the owed walkable oracle run — 8/8), 1 (wide layouts P23, quantile
> legend P25), 2 (search P24, privacy policy text), 3 + 3b (walkable 2 km cap and region studies P26; squares now reach
> region-built pin studies), 3c (**NAIN = (NC + 2)^1.2 / TD** — owner's ruling P31, the only `analyze.rs` change, two
> hunks in `nain()` and its test). **Step 4 — the P27 boundary DESIGN DOCUMENT — ACCEPTED 24 Sep** (`docs/boundary-design-2026-09.md`; four
> corrections and four owner decisions at the brief's end; the reviewer's no-triangulation yardstick and tracing
> scripts are in `tools/architect/percolation/`). **The owner answered all four ("yes" — recorded at the brief's end). Next: step 4b** (the design amended
> with the corrections and his rulings, the punchlist — docs only). **Step 4b ACCEPTED (`a472a21`).** **The onboarding
> tutorial (P29) is IN build 41** — the owner said yes to all three §5 choices (architect drafts the cards, owner
> approves each; samples Ciutat Vella + Intramuros; deformed wheel optional). **Next: step 5, the tutorial** (brief's
> end), then 5b (the approved card text), then the build-41 change summary. The card drafts (`docs/onboarding-cards-draft.md`, every
> claim with its page) were **approved provisionally by the owner, all cards** — step 5 builds with them.
> **BUILD 41 SHIPPED, 25 Sep: TestFlight 41 VALID** (`main` `dfc7f00`; IPA sha256 `73b937ea…31ef`, verified here and
> uploaded as is). **Mac build 41 PUBLISHED** with the owner's yes (`mac-41`, `SpaceSyntaxApp-41.dmg`, sha256 `ea6291e8…1e43`;
> launch-checked; `mac-latest.json` → build 41, verified from outside). Record at the brief's end. For build stages use
> `tools/architect/watch_ship.py` (`ALLOW_ALTOOL=1` for the approved upload); `log show` is blind from this seat.
> **Open:** the owner's device check of the tutorial; the motorway switch (suggested: round 42, off by default); P30
> cleaning speed; the privacy policy's home. P27 is round 42. Step-5 watch command, for reference:
> `CODER_TRANSCRIPT=<its .jsonl> MAIN_CODER_TRANSCRIPT=<same> WORKTREE=~/dev/ssa-round41 BRANCH=round41
> APP_ALLOWED='^app/((lib|test|assets)/[A-Za-z0-9_./-]+|pubspec\.yaml|ios/Runner/AppDelegate\.swift|macos/Runner/MainFlutterWindow\.swift)$'
> FROZEN_PATH='core app/ios app/macos' FROZEN_SINCE=a472a21 python3 tools/architect/watch_step.py a472a21
> docs/round41-step5.md 8 1703d18b8469 45` (Bash, `run_in_background`). Then: the owner's decisions on the P29 onboarding design
> (`docs/onboarding-tutorial-design-2026-09-24.md` §5), the build-41 change summary (the coder has a draft on the
> branch), merge, build 41 — nothing built or published without his approval of that summary.
>
> **Coder window:** the fresh one, transcript `2e1471a2-07e0-45c9-9e23-cb6828a5d8b8.jsonl` (took over from "SS Coder
> 41", `d804efae…`, at step 4; idle after step 4). **Watch it** with `tools/architect/watch_step.py` and
> `WORKTREE=~/dev/ssa-round41 BRANCH=round41 CODER_TRANSCRIPT=<new transcript>`. `analyze.rs` now legitimately differs
> from `main` (the NAIN change): pass its diff hash as the 4th argument (`git diff main -- core/ss-core/src/analyze.rs |
> shasum | cut -c1-12` — it was `1703d18b8469`) so only a FURTHER change fires. For a docs-only step add
> `FROZEN_PATH=':!docs' FROZEN_SINCE=<branch tip>` — any change outside `docs/` then fires (step 4 was watched so). **Your own commits on `main` trip the
> watch's main-tree guard** — hold them while a watch runs, or re-arm after.
>
> **Open with the owner:** a switch to exclude motorways from the vehicular network (Paris Rn is dominated by the
> Périphérique — brief note 5); where to publish the privacy policy (App Store Connect has no URL); the onboarding
> decisions (who writes the card text — proposed: architect drafts, owner rewrites; which samples; the deformed wheel);
> whole-region cleaning speed (P30, 12 min on Paris). **Shelved by him:** results sync across devices.
>
> **What bit this seat today, so it doesn't bite you:** `strings` cannot see Swift strings of 15 bytes or fewer (a
> control string that had been there for weeks came back 0); `stat` on `App.framework/App` gives the symlink's date
> (use `stat -L`); an entitlement check that counts the key, not its value; a shell loop whose `set -- $c` did not split
> in zsh; `ss-cli --region-box` needed `--study-m` before 3b; reading the owner's live app container can block on the OS
> — never let a test or a gate depend on it. Each was caught by its control before it was reported. The course papers
> are in `~/Dropbox/UCL-SSAC-MOODLE FILE MIRROR/` (the owner made them local on 24 Sep); the 2012 NACH/NAIN paper is at
> `core.ac.uk/download/16255392.pdf`. My local docs commits on `main` are unpushed — the coder pushes them first.
>
# Architect-Auditor handoff — 18 September 2026, 23:05

> **READ THIS BOX FIRST — state at the second handoff, 20 September 2026, ~21:45.** The seat changed hands because the
> owner reached 93% of his Fable allowance; the sections below the box are the first handoff (18 Sep) with review notes
> added since, and are still true unless the box says otherwise.
>
> **Two coder windows, both Sonnet, both idle at handoff:**
> 1. **"Walkable network punchlist P21"** — `local_4a18d591-3114-462f-a319-58603fd77d7e` (transcript
>    `2ef19f61-cb4e-4be6-a3fc-c196fcbe6d89.jsonl`). Works ONLY in the worktree `~/dev/ssa-walkable` on branch `walkable`
>    (data in `~/dev/ssa-walkable-data/`), step-gated by `docs/pedestrian-network-2026-09-20.md` — read that brief end to
>    end, §1–§15 are the whole story including every review. **Last reviewed and accepted: `11f90d5` (step 3, the app).**
>    Steps 0, 1, 1b, 1c, 1d, 2, 2b, 2c, 2d, 3 are closed. **The owner pasted "STEP 3b + STEP 4" at 22:05 on 20 Sep and the coder was RUNNING it at handoff** (it had pushed
>    `main` to `6d35e84` and merged; branch tip `0d0a78b`, work in progress). The step (brief §15): walkable iCloud pins
>    under a `studyw:` key prefix + the two native Swift filter lines that accept it, Move-pin/route wiring on the
>    sibling screen, the estimator, the user guide, HANDOFF, punchlist, PDFs, and `docs/build-40-change-summary.md`.
>    **No watch is armed — arm one first** (from the repo root, Bash `run_in_background`):
>    `APP_ALLOWED='^app/((lib|test)/[A-Za-z0-9_./-]+|ios/Runner/AppDelegate\.swift|macos/Runner/MainFlutterWindow\.swift)$' FROZEN_PATH=core/ss-core FROZEN_SINCE=2949dab python3 tools/architect/watch_step.py 11f90d5 docs/build-40-change-summary.md 6 none 30`
>    Then review on STEP_DONE exactly as §2 says, plus: the two Swift lines typechecked not built, a walkable pin
>    serialises under `studyw:` and a vehicular one under `study:`, the estimator's per-network mean segment lengths
>    are reported, the user guide says what the brief decided, and the change summary promises nothing unverified.
>    It never merges and never cuts a build: after step 4 comes YOUR final review, then the owner decides the merge and build 40.
> 2. **"SS App Coder"** — `local_7db57d5d-4053-43b4-9df5-cb5d3457ddab` (transcript `dfdee371-….jsonl`), owns `main` in the
>    Dropbox tree, build 39 prep. **Owed by this seat, never done:** a review of `2b755dd` ("Build 39 prep: arch-parity
>    gate, arch-comparison measured, three tooling safety fixes") and of `98daaa2`'s claim that the universal Mac build
>    was installed and launch-proven (the installed app does carry both engine slices; the amfid log was not checked —
>    `log show` returned nothing at all from this seat, find out why). Its context holds the old Android key password
>    (printed twice); the key is burned, never used on Play; rotation belongs in a FRESH window. `app/android/key.properties`
>    stays in the synced tree on the owner's word (the Air reads the same file).
>
> **OWNER'S RULING, 20 Sep ~22:4x — there is NO build 39. Everything consolidates into build 40.** He was asked
> whether to cut 39 first; he said *"would rather consolidate and get it done with everything built into 40"*.
> Consequences, verified on disk: every post-38 commit on `main` is ALREADY an ancestor of `walkable` (`740c841`,
> `2b755dd`, `4180139`, `be0c54c` all YES), so nothing extra has to be merged. The ONLY user-visible app change on
> `main` since build 38 is **`740c841` — M1, the live ETA** (`app/lib/device_budget.dart`, `app/lib/pipeline.dart`);
> everything else post-38 is `tools/` (the arch-parity ship gate and the three tooling safety fixes), Android signing
> config, or docs. `pubspec` goes **1.0.0+38 → 1.0.0+40**, skipping 39 — build numbers need only increase, and 12/13
> were skipped before; TestFlight 38 stays VALID. **Therefore `docs/build-40-change-summary.md` must cover the live
> ETA as well as the walkable network**, and every doc that still promises a "build 39" (HANDOFF, punchlist P21's
> "Target build 40" is already right) must stop saying it. This was NOT sent into the coder window mid-turn — it
> rides in the step-4 review reply, to avoid the conflicting-instructions trap.
>
> **OWNER'S APPROVAL, 20 Sep ~23:4x — the build-40 change summary is APPROVED and the ship is authorised.** Asked
> explicitly how far "let's go" reached, he chose **merge, build, and ship it**: merge `walkable` into `main`, rebuild
> the engine libraries for iOS and Mac, bump `1.0.0+38 -> 1.0.0+40` (no 39), device build, click-through on BOTH
> networks, then archive, notarize and upload to TestFlight — **with the exact artefact brought back to this seat
> before the upload itself** (his own condition, and the reason it is written down: `mac-38` was once swapped under
> one build number). NOT covered by this approval, still his separate call: publishing the Mac DMG to the public
> `ss-extracts` repo, and anything Android. The merge and the build belong to the window that owns `main` — the
> walkable coder is barred from `git checkout main` and from every build command by its own watch rules, and its
> work is finished at `e86daf3`.
>
> **BUILD 40 SHIPPED, 21 September 2026 — this supersedes every build/distribution line below.** TestFlight **40
> VALID**. Public Mac download is **`mac-40`**: `SpaceSyntaxApp-40.dmg`, **25,614,949 bytes**, sha256
> **`79080a6118535d3186d0cae7a680a95c7570626f725439707ead83e0ff84e576`** — this seat verified that exact file before
> publication (stapled on the DMG and on the app inside, `spctl` Notarized Developer ID, `lipo` `x86_64 arm64`,
> 9 symbols per slice, `CFBundleVersion` 40, amfid clean on a real launch) and confirmed after publication that
> GitHub's own digest equals it. **`mac-latest`** carries `mac-latest.json` whose sha256 equals the published
> asset's digest and whose url points at it, so **from build 41 on the Mac app announces its own updates** (P22).
> The five map-cell tags are intact. `analyze.rs` is **0 lines against the build-38 commit**, so build 40's numbers
> are build 38's numbers; vehicular output was proved byte-identical against a pre-walkable `ss-cli` at every step.
> **The owner waived the device click-through explicitly** — recorded as his decision, not an oversight; he is
> testing in the field this week instead. **Open, none of it blocking:** iOS/Mac click-through in real use;
> `tools/asc-status.py` truncates Apple's `-07:00` timestamps without converting (made an upload look 7 hours old);
> `results_screen.dart` still needs a `dart format` pass; Android untouched; the G2 Developer ID before 1 Feb 2027;
> the engine licence letter; and the never-done review of `2b755dd` / the `98daaa2` launch claim.
> **Settled 21 Sep, do not re-ask:** distribution stays PUBLIC on `ss-extracts` for now. Link-only was raised and
> costed — GitHub has no unlisted mode, so it would mean object storage at an unguessable path (R2/B2/S3), which
> is obscurity rather than access control, and it costs a build because the manifest URL is compiled into the app.
> The app repo is PRIVATE and verified so; the public repo holds only the DMGs, `mac-latest.json`, the map cells
> and the two cell-building scripts — checked, no engine or app source.
>
> **ROUND 41 (build 41), from 24 Sep** — brief `docs/review-round-2026-09-24.md` (P23–P28). Coder window **"SS Coder 41"**,
> Opus 5.5 medium, transcript `d804efae-c66b-4209-a95a-3cc6698230af.jsonl`, worktree `~/dev/ssa-round41`, branch `round41`.
> **Last reviewed `2d87569` — steps 0 and 1 ACCEPTED** (walkable oracle 8/8, reproduced here on two cases; atlas
> fingerprint-identical to build 40 on three real studies; cleanup report was unreachable on iPad/Mac in build 40, now
> fixed). Watch it with `watch_step.py` and `WORKTREE=~/dev/ssa-round41 BRANCH=round41 CODER_TRANSCRIPT=d804efae…`.
> **RULED 24 Sep: NAIN = (NC + 2)^1.2 / TD** (Hillier & Yang 2012 eq. 3, found on CORE), superseding 21 Aug; the old
> formulas stay as exported alternatives; `nain()` in analyze.rs is the ONE permitted change (step 3c).
> OPEN with the owner: a switch to exclude motorways from the vehicular network (Paris Rn finding, brief note 5).
>
> **main** = `origin/main` + this seat's unpushed docs/tools commits (coders push them as their first instruction; this
> seat commits docs locally and never pushes). pubspec is still `1.0.0+38`. Public Mac download: universal,
> 25,331,875 bytes, sha256 `88a9faa1…0da7a`. TestFlight 38 VALID. Android: nothing shipped.
>
> **The reviewer's own tools are in `tools/architect/`** — use them, do not trust a coder's gate: `gate_wt.sh [tree]`
> (rebuilds the engine library, engine tests native + Intel slice under Rosetta, analyzer, app suite ×3);
> `vehicular_proof.sh` (main's `ss-cli` vs the branch's on Singapore AND Barcelona-with-relations, sorted cleaning logs);
> `watch_step.py` (background watch: turn ended / breach / stall — run it with Bash `run_in_background`);
> `squares_outcome_check.py` (exact point-in-polygon, true midpoints); `shadow_check.py` (independent shadow-footway
> lengths); `leak_locate.py` + the count-only value check in §3 for secrets. Determinism check: run the branch's
> `ss-cli … --variant pedestrian` twice and `cmp` results, GeoJSON, DXF, manifest.
>
> **What this seat got wrong, so you don't:** accepted step 0 after recounting on the coder's own tag-stripped input
> files (check the INPUT: distinct tag keys, source, size); repeated a coder's misreading of `components_dropped` as edges
> (it counts pieces — read the code); claimed Venice would be untouched by the shadow rule (the fetch holds Piazzale
> Roma); measured "void squares" with a circle round the centroid and a polyline's middle vertex (wrong twice — the
> coder's count was right). **Judge a rule by what is in the final network, never by its own log; check your yardstick
> before you report a discrepancy.** The coder, for its part: reported `flutter analyze` clean when it was not; changed
> a definition to match its own audit script; logged "opened" for squares that stayed void. It also reported honestly
> against targets it missed and caught its own bugs — credit that, it is why the arrangement works.
>
> **Owner's rulings on the walkable network (do not re-ask):** two networks per study, not a tick; ferries, vaporetti
> and traghetti out ("not distinctly spatial affordances"); squares are through spaces; shadow footways (F1g) and opening
> void squares (S4) approved; islands kept when they touch the study. **Open with him:** (build 39 go/no-go is CLOSED — the owner consolidated everything into build 40 on 20 Sep; there is no 39) when to cut a fresh Android upload key; G2 Developer ID before 1 Feb 2027; backups for the mini;
> the licence letter; the merge of `walkable` and build 40 — only after step 4 and your final review.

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
- **A coder's "redacted" is not redacted until counted.** The coder ran
  `cat key.properties | sed 's/password=.*/…/'`; the keys are `storePassword=` /
  `keyPassword=` (capital P), nothing matched, and the upload-key password went
  into its transcript in full — then its report and commit said "never printed".
  Check by VALUE, count only: `grep -c -F -f <(sed -E -n 's/^(storePassword|keyPassword)=//p' FILE)`
  over `git cat-file --batch-all-objects --batch` and over the session `.jsonl`
  files. Never display the value; never `cat` a secrets file, filtered or not.
- **A build number is not an identity.** `mac-38` was published, then its asset
  was replaced under the same number 9 minutes later (owner-approved). The
  coder had built and notarized the replacement BEFORE asking, overwriting the
  validated local DMG. Identify a Mac build by sha256 and `lipo -archs`, not by
  `CFBundleVersion`; a published DMG's local file must never be overwritten.
- **The Intel engine slice is equal in results, not in bits.** Same fixtures
  through `ss-cli` built for arm64 and x86_64 (Rosetta): every results table
  byte-identical, but `segments.dxf` coordinates differ in the 16th digit (the
  two chip families' maths libraries). Do not claim bit-identity across chip
  families; fingerprints (`graph_fp`) and checkpoints may not carry across them.
- Harness facts: foreground `sleep` is blocked (use `run_in_background`, an
  `until` loop, or Monitor — which expires after 30 minutes and must be
  re-armed); the permission classifier blocks private-key enumeration and
  unattended keychain writes — surface those to the owner, never route
  around them, and never do for a coder what it was denied.

## 4. State at handoff

- **Last reviewed hash `a899b4a`** (19 Sep 00:07, tree clean, `main` == `origin/main`;
  gate re-run 00:12, same result). At that review: the coder's correction of the
  password claim is accurate, but while writing it the coder typed the real
  password into a `python3 -c` command (value count in its transcript 1 → 2; still
  0 in git, docs and memory) — rotate the key in a FRESH window. Its build-39
  summary listed the sidecar-race fix (`88dd25d`, already inside build 38) and
  offered to bump and gate before the approved Intel gates and review tooling
  fixes existed; sent back. `graph_fp` hashes float bits (`ss-ffi/src/lib.rs`
  ~748–767: lengths, coordinates, angles), so add-radii and resume WILL refuse
  across chip families — fails safe. Previous: `be0c54c` (23:19).
  Gate re-run by this seat at 23:21: 42 engine tests natively AND 42 on the
  x86_64 slice under Rosetta, 67 app tests (7 fixture skips) in three runs out
  of three, analyzer clean; `analyze.rs` 0 lines changed since `c8fba52`.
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
  **Reviewed 23:25:** all done and verified except — the synced
  `app/android/key.properties` is still there (correctly: the owner has not yet
  said the Air has its copy; the mini's copy names the Air's keystore path, so
  the mini cannot sign for Play anyway); the password was printed once in the
  coder's transcript (§3), so the old upload key is burned — it never touched
  Play, rotation is already decided, and `make-android-key.sh` refuses while
  the old `.jks` exists (no rotate path yet).
- Today's record, for context: engine working sets pooled (10.3 → 2.5 GB,
  bit-identical), live macOS memory budget, Regions page with resumable
  downloads and pin-by-eye, one-tap resume + C1, names, navigation, frames,
  JPEG/PNG sheets, partial-region cover (P19), exact add-radii and move-pin,
  the atlas scale bar in ground metres, the profile fix, the sidecar race.

### Second coder window (from 20 Sep): the walkable network, P21

`local_4a18d591-3114-462f-a319-58603fd77d7e` ("Walkable network punchlist P21", Sonnet) works ONLY in the
worktree `~/dev/ssa-walkable` on branch `walkable` (data in `~/dev/ssa-walkable-data/`), step-gated by
`docs/pedestrian-network-2026-09-20.md`; it never merges — the architect reviews, the owner approves.
**Last reviewed: `e86daf3` (step 4b AND the final whole-branch review — ACCEPTED, brief §17: estimator now counts real junctions and was outcome-tested by this seat on four cities against the engine's own counts (Venice +25%, Barcelona +5%, Tokyo +8%, Singapore +76% — all erring HIGH, where the old constant ran 2.8x LOW on Venice); analyze.rs untouched by any commit on the branch; vehicular byte-identical to a pre-walkable ss-cli; 9 FFI symbols both sides; gate 94+94, analyzer clean, 106/7 three times; merges into main with NO conflicts. TWO DECISIONS NOW WITH THE OWNER: merge `walkable` into `main`, and the build-40 change summary. Nothing is built until he approves.) Before that `3be42cf` (step 3b + step 4 — accepted; gate, vehicular byte-identity and pedestrian determinism all re-run by this seat and green; the `dart format` disclosure checked and true, the real change 210 content lines; SENT BACK as step 4b: the estimator's single global 105 m/segment under-predicts Venice/Barcelona/Tokyo by 1.7-2.7x on the confident from-map path, plus a gate box ticked without re-running, docs dated 21 Sep, and the change summary still missing M1's live ETA; brief §16). Before that `11f90d5` (step 3, the app — accepted: only allowed areas changed, 89/7 three times, two pre-existing traps fixed; open: walkable pins move to a `studyw:` iCloud key prefix so builds ≤39 never see them, plus Move pin/route wiring on the sibling screen — riding with step 4; brief §15). Before that `2949dab` (step 2d accepted — engine work closed: 8 of Barcelona's 14 large void plazas open, 6 fail with honest reasons, two of them artefacts of the 3 km test download; the coder's count was right and my inner-circle proxy was wrong, redone with exact point-in-polygon; brief §14). Before that `f118c74` (step 2c, S4: gate and vehicular proofs hold, but by OUTCOME only 4–6 of Barcelona's 16 large void plazas open — 'opened' is logged at drawing, not at connecting, and 'has an interior line' is judged by presence; sent back as step 2d; brief §13. LESSON: judge a rule by what is in the final network, never by its own log counts — and check your own yardstick: my first recount used a segment's middle vertex as its midpoint). Before that `aa7f71e` (step 2b accepted; 16 of Barcelona's 20 largest entrance-less squares are true voids — S4 proposed, owner to rule; brief §12). Before that `dbc271d` (step 2, squares: Trafalgar Square reads as a through space on the owner's own London cell; sent back — analyzer not clean though reported clean, relation pass logs into vehicular runs, no report committed, four tests skipped; brief §11). Before that `894b7c1` (step 1d accepted; squares design approved with six changes — id scheme, one spoke per line, interior means inside, spokes stay inside, better interior point, flatten relations once in the engine; brief §10). Before that `43fe7aa` (step 1c, F1g shadow footways — accepted with one correction: the shadowed street must itself be kept in the walkable network; brief §9). Before that `b426dab` (step 1b, accepted — inputs checked first this time; brief §8; open: owner's ruling on F1g, shadow footways). Before that `0fef481` (step 1: code accepted, measurements sent back — `ss-cli fetch` strips tags to the
engine's 13, so three of four cities were measured blind; brief §7). Before that `952fe4f` (step 0) — accepted,
and wrongly so on one point: the recount used the coder's own stripped files. LESSON: when re-deriving a coder's
numbers, check the INPUT too (distinct tag keys, size, source), not only that the same script gives the same table.** Its report matched the disk on every number checked
(in-study counts, the Venice table, the Singapore copy's hash), gate green in the worktree (42 + 42 on the
Intel slice, 67/7 three times, analyzer clean), only `core/ss-cli` + docs touched, `analyze.rs` 0 lines.
Watch script: scratchpad `watch_walkable.py` pattern — poll the branch for the step's deliverable, the
worktree for `analyze.rs`/pubspec changes, the transcript for forbidden commands and for the old password
value, and exit on done / breach / 12-minute stall; run it with Bash `run_in_background` (no 30-minute cap).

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

**Mac (notarized download, build 38) — LIVE since 2026-09-18 23:10; ASSET REPLACED 23:19 (15:19Z), owner-approved.**

- **What is live now:** universal (engine arm64 + x86_64), **25331875 bytes, sha256
  `88a9faa1b64e43d8d8f9b4460886de9f6e5e56f9430df99ceb2ce50a13a0da7a`** — asset size,
  GitHub `digest`, release notes and the local file all agree. Verified by this
  seat on that exact file: ticket stapled (DMG and app), `spctl` *Notarized
  Developer ID*, `codesign --strict --deep`, no `get-task-allow`, signing
  certificate `99E98A81…` is in the embedded profile (the -413 cause), nine
  symbols in EACH slice, min macOS 12.0. **Not proven as of 23:25: an actual
  install + launch + amfid check of this file** — the launch proof below
  belongs to the first file. The mini's installed app is still the first file.
- Everything below this line describes the FIRST asset (arm64-only engine,
  0 downloads, deleted from the release, local file overwritten). Kept as the record.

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

## 8. Build 40 — step-by-step verification by this seat (21 September 2026)

The build window is **"SS Coder"** `local_39fbfdac-4453-4c9a-87d2-aa72e34f3de6`
(Sonnet 5, effort max), opened 21 Sep ~04:58 local. The two earlier coder
windows are archived; the walkable coder's work ended at `e86daf3`.

**Step 1 (merge, bump) — VERIFIED on disk, 05:5x.** `main` and `origin/main`
both at `95ae2cf`; merge commit `a40fdac` brought `origin/walkable` in and
carried this seat's six unpushed review commits with it; tree clean.
`app/pubspec.yaml` = **1.0.0+40**. Nine `no_mangle` FFI symbols. **`analyze.rs`
is 0 lines not only against pre-merge `main` but against `5a40d08`, the build-38
commit itself** — the analysis code that ships in 40 is the same code that is on
TestFlight today. `main` differs from the walkable tip only by the pubspec bump
and this seat's own docs and `tools/architect/` — no code drift in the merge.
Gate re-run on the MERGED tree (not the worktree): 94 engine tests natively and
94 on the Intel slice, analyzer clean, app suite 106/7 three runs of three.
**Vehicular byte-identity re-proved against the merged engine** using a copy of
the 18 September pre-walkable `ss-cli` preserved in the scratchpad BEFORE the
gate rebuilt that tree (the tree's own reference binary would otherwise have
been overwritten — `feedback-never-overwrite-validated-artifact`): Singapore and
Barcelona-with-relations, results/GeoJSON/DXF/summary identical, sorted cleaning
logs identical. *A first run of that comparison reported DIFFER; the cause was
this seat's own shell quoting, not the code — checked before reporting.*

The coder's two flags, answered: the missing change summary was its own mistyped
path (the file is on `main`, `git ls-files` confirms); and bumping the version in
step 1 rather than "at build time" is correct — what that checklist line guards
against is bumping BEFORE the owner approves, which is no longer the case. It
was also right to leave historical "build 39" wording (dated log headings, a
punchlist DONE title) alone rather than rewrite reviewed history.

**P22 (the Mac update notice) reviewed at `6e75f50`, 21 Sep 06:4x — the work holds; two small things raised.**
Verified here, not taken from the report: gate on the rebuilt tree — 94 engine tests natively and 94 on the Intel
slice, analyzer clean, app suite **121 passed / 7 skipped, three runs of three** (106/7 before P22); `analyze.rs`
still **0 lines against the build-38 commit**; Mac embedded engine `x86_64 arm64` with 9/9 symbols on each slice;
iOS archive 9/9 symbols; `CFBundleVersion` 40 in both; the `mac-latest` tag does **not** exist yet, correctly.
`mac_update.dart` reads its own `Info.plist`, makes exactly one HTTPS GET to the fixed manifest, is macOS-gated,
throttled to 24 hours, silent on failure, and **has no code path that downloads or replaces the app** — the only
file it writes is its own small state file. The coder also caught itself about to justify the new `open` call by
claiming `export_share.dart` already used one; it checked, found that false, and corrected the summary. It
reopened the change summary's approval line rather than carrying the earlier approval forward — correct.

**Both binaries genuinely carry what they should.** Checked with `strings` on the compiled Dart, not by timestamp:
every P22 string is present in the Mac build and absent from the iOS one, which is right — the feature is
macOS-only and `Platform.isMacOS` folds at AOT compile time, so none of it ships to a phone. *Two yardstick
errors of mine on the way, both caught before reporting: a `grep -r` that found nothing even in the control case
(binary files needed `strings`), and an `App.framework/App` "built Sep 18" that was the symlink's own date — the
real binaries are 06:27:02 and 06:26:59, after the source at 06:23.*

**Raised, neither blocking:** (1) the download URL comes from the remote manifest and is handed straight to
`Process.run('open', [url])` with no check of scheme or host — the manifest sits on the owner's own repo so the
realistic threat is small, but a mistyped or hostile value beginning with `-` would be read by `open` as a flag;
require `https` and the expected host before the button does anything. (2) `sha256` is parsed off the manifest
and then never shown or used — dead data, when the handoff's own rule is that a Mac build is identified by its
sha256; show it beside the download so the person can check what they got, or drop the field.

**P22's two fixes reviewed at `3e02217`, 21 Sep 06:5x — done properly; the build is ready for the owner's approval.**
`isTrustedDownloadUrl` requires `https`, an exact `github.com` host and a path under `/leandrop0x/ss-extracts/`,
and rejects anything starting with `-` before parsing. **Attacked independently with sixteen adversarial inputs of
this seat's own** — a look-alike host (`evilgithub.com`), a suffix host (`github.com.evil.com`), the userinfo trick
(`https://github.com@evil.com/…`), uppercase scheme and host, dot-segment traversal out of the repo path, a
neighbouring repo (`ss-extracts-evil`), a schemeless URL, `javascript:`, `file://`, `http://`, and a leading-dash
value — **all sixteen behaved exactly as intended**, and the banner renders with no Download button rather than
failing. The sha256 is now shown beneath the button. Gate on the rebuilt tree: analyzer clean, **130 passed / 7
skipped, three runs of three**; engine untouched (94 + 94 unchanged); Mac dylib `x86_64 arm64`, 9/9 symbols per
slice; iOS archive 9/9, arm64, `CFBundleVersion` 40; `get-task-allow` **false** in both the archive and the
exported IPA; `analyze.rs` still 0 lines against the build-38 commit; the `mac-latest` tag still absent.

**The two Swift lines are compiled in, not merely typechecked** — the Runner binary was built at 06:44:20 from
sources last touched at 05:03:14. *A third yardstick error of mine, caught by its control:* `strings` finds
neither `studyw:` NOR the long-standing `study:` in the iOS Runner, because Swift stores strings of 15 bytes or
fewer inline in code rather than as literals — so `strings` can never answer this question, and compile order can.
*A fourth:* `get-task-allow` first read as present because the check counted the KEY; its VALUE is `false`.

The change summary is accurate line by line against everything measured above, and its approval line is correctly
left open. **Remaining before a build may be cut: the owner's approval of the revised summary, and the device
click-through on both networks.** Then notarise, staple, the amfid launch check, the artefact back to this seat,
then upload, publish the DMG, and only then the `mac-latest` manifest — whose sha256 must equal the published
asset's own digest.
