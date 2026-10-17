# Build 46 — change summary (for the owner's yes)

**What it is:** a full build, **1.0.0+46**, for iPhone/iPad, Mac and Android, so every platform runs the same code.
Code: `main` + branch `round46` at `89f5c0e` (reviewed; `docs/round46-brief.md`). The engine (`core/`) is unchanged.

**What changes, compared with build 45:**
1. **From patch 46a, now on iPhone, iPad and Mac too** (Android already has these):
   - a rare "engine: no session" failure when starting a run right after another one finished is fixed;
   - Wi-Fi receive gives up after 60 s of silence, deletes the partial file and says so;
   - the Overture Maps line is gone from Credits.
2. **Android:** the two unused permissions `USE_BIOMETRIC` and `USE_FINGERPRINT` (brought in by Google sign-in) are
   removed. The app's permissions become exactly: internet, precise and approximate location, camera, network state.
3. **Credits:** the engine entry now says it is *"a port, in Rust, of depthmapX's tulip-1024 angular segment analysis
   (salalib, GPLv3)"*, matching the public credits page.

**What your yes covers (builds only, nothing uploaded):**
- merge `round46` into `main`, version `1.0.0+45 → 1.0.0+46`;
- iOS IPA; Mac app + DMG, notarized and stapled;
- Android Play bundle via `shorebird release android` — this **creates Shorebird release 1.0.0+46** (the new base for
  future Android patches; `--no-confirm` allowed for this run) — and a test APK;
- everything at background priority, one at a time; then my checks of each signed file and an announced Mac launch check.

**Not covered — each its own yes afterwards:** TestFlight 46; `mac-46` + `mac-latest.json` (Macs then update
themselves); Play **internal testing**, then — after your Drive sign-in check on your phone — the closed test.
