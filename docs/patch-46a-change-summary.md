# Patch 46a — change summary (for the owner's yes)

**What it is:** the first over-the-air update to Android phones running build 45. It is a Shorebird patch:
Dart code only, downloaded by the app and applied the next time it starts. iPhone, iPad and Mac get the same
changes at build 46. Code: branch `round46a` at `4a6b555` (reviewed; see `docs/round46a-brief.md`).

**What changes for the analyst:**
1. **A rare failure goes away:** starting a new study run right after another one finished could fail with
   "engine: no session" (the motorway flake; a real race in the app). The app now waits for the old run to let go
   of the engine first.
2. **Wi-Fi receive no longer waits forever:** if the sending device goes silent for 60 seconds mid-transfer, the
   receiver stops, deletes the partial file and says *"The other device stopped sending, so nothing was kept. Try
   again."*
3. **Credits:** the Overture Maps line is gone (the app never used Overture).

**What does not change:** the engine (`core/`), results, permissions, the Android/iOS/Mac project files,
dependencies, version (stays 1.0.0+45). Shorebird refuses to build a patch with any native change.

**What your yes covers, in order:**
1. Merge `round46a` into `main` and push.
2. `tools/patch-android.sh 1.0.0+45` → Shorebird **staging** only (normal users do not get it).
3. Check on the emulator (announced; `shorebird preview --release-version 1.0.0+45 --track staging` installs
   build 45 listening to staging — to be confirmed against Shorebird's docs) that the patch arrives and the Credits
   screen has no Overture line.

**Not covered (a second yes):** promoting the patch to **stable** (all Android users). Rollback at any time:
`shorebird patches rollback` or Shorebird's console.
