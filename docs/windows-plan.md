# The Windows app: a plan

Architect, 15 Oct 2026, at the owner's request (*"map out how to create that
windows app"*). This plan starts after round 45. Facts marked *(lookup)* come
from a documentation lookup on 15 Oct and are checked again before the
relevant step.

## What it is

The same app as on the Mac: the same Flutter screens and the same Rust engine,
built for Windows 10 and 11 (x64). Results must be **byte-identical** to the
Mac's for the same study. That is the one thing that cannot bend, because the
app mirrors depthmapX.

## The decision that was blocking it: signing and distribution

Unsigned Windows apps trigger "Windows protected your PC" warnings. There were
two options:

- **Azure Trusted Signing (now Artifact Signing):** **not available to the
  owner.** Individuals must be in the US or Canada, and the Philippines is not
  on the organisation list *(lookup)*.
- **Microsoft Store: recommended, and now the only clean option.** The
  individual developer account is **free** *(lookup)*. The Store signs the
  app itself, so no certificate is needed, and it **updates installed apps
  automatically**. Registration uses a government ID and a selfie, done by
  the owner. Whether the Philippines is one of the "nearly 200 markets" is to
  be confirmed when he registers. The GPLv3 question is simpler than on Apple,
  but it is still part of the depthmapX/UCL clearance.

Over-the-air Dart updates (Shorebird) also support Windows *(lookup)*. With
Store auto-updates, they are optional there.

## What changes in the app

| Area | On Windows |
|---|---|
| Engine | Built as `ss_core.dll` (x64, MSVC). Same 9 exports. Loaded via `DynamicLibrary.open`. |
| Files, folders, PDF atlas, keep-awake, location | Supported by the packages already used *(lookup)*. |
| Send to another device | Share sheet works for files *(lookup)*; **Nearby (P35)** works by typed code. Windows can't scan the QR (`mobile_scanner` has no Windows support) *(lookup)*. |
| Pin sync | **None at first.** iCloud is Apple-only; `google_sign_in` has no Windows support, so P34's Drive sync can't simply be reused *(lookup)*. |
| Apple-only features (place search, AirDrop, Mac updater) | Hidden on Windows, the same way as on Android. |

## Where it gets built

Flutter cannot build Windows apps on a Mac, so the build runs on **GitHub
Actions' Windows machines**. That costs nothing extra while the repo is
private and within the free minutes (2,000 a month on the free plan; Windows
minutes cost about 1.7× Linux's) *(lookup)*. Once `core/` is opened under
GPLv3 and the repo is public, the minutes are free. Every build is still
approved by the owner, as now.

## The steps

0. **Owner:** register as a Microsoft Store developer (free, ID + selfie,
   contact bydesign@consilio.ltd). **A Windows machine is available for
   checks (owner, 15 Oct).** Still to settle: how the architect reaches it
   (it is on the same network as the Mac, normally switched off; SSH is the simplest; Remote
   Desktop for the visual check).
1. **Engine on Windows (Opus coder, one step):** the Rust engine builds and
   passes `cargo test` on a Windows runner. Then the **byte-identity proof**:
   the benchmark studies (vehicular and walkable, including Manila) run on
   Windows and on the Mac's `ss-cli` and produce identical files. If
   anything differs, the step stops there.
2. **The app on Windows (Sonnet coder):** add the Windows target, load the
   DLL, hide the Apple-only features, Nearby by typed code, and run the app
   suite on the Windows runner.
3. **Packaging:** an MSIX package for the Store, built by the same workflow.
   Store listing from the Play text (screenshots taken on Windows).
4. **Architect's check:** install on the Windows machine or VM, launch it, run
   a study, and compare results with the Mac. Then the owner approves
   submission to the Store, and the architect submits.
5. **Later:** pin sync on Windows (a desktop Google sign-in, or Drive sync
   through the Wi-Fi transfer instead), Windows on ARM, Shorebird.

**Size:** about one round (steps 1–2), plus Store review.
**Order:** after round 45 ships. Step 0 can start now.

## Owner's option (15 Oct): a coder window on the Windows machine itself

The owner can run Claude Code on the Windows machine, open on a briefing file
the architect writes. **Architect's view: better than GitHub Actions for the
building.** It builds natively, gives a fast turnaround, can open the app and
look at it, and doesn't compete with PlaceWright. What changes:
- That window clones the repo from GitHub (the owner signs in to `gh` there),
  works on its own branch, and pushes. The architect follows it by watching
  the branch on GitHub, not its transcript, which isn't on this Mac.
- The owner tells this seat when it stops (or it writes its report and pushes,
  and the architect's watch sees the commit).
- **Independence is kept:** the architect re-runs the byte-identity proof
  separately, on a GitHub Actions Windows runner or over SSH on the same
  machine in a separate checkout. The coder's own result is never taken as
  the proof.
- Same rules as every coder window: no uploads, no Store submission, no
  secrets, hand-off rules, and the owner's yes before anything ships.
