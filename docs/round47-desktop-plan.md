# Round 47 — Windows and Linux: the plan

Architect, 17 Oct 2026. **Owner:** *"plan Windows and Linux as one round after 46a, with a shared engine-proof step
first."* This plan builds on `docs/windows-plan.md` (15 Oct) and replaces its "steps" section for both systems.
Facts marked *(verify)* come from recall or a past lookup and are checked by the coder before they are relied on.
It is not a coder brief yet; the brief is written from it once step 0 is settled.

## What it is

The same app on Windows 10/11 (x64) and on desktop Linux (x64; Ubuntu 22.04+ as the reference): the same screens
and the same Rust engine. **Results must be byte-identical to the Mac's for the same study.** That is the gate for
everything after step 1.

## The main risk, named up front

The engine's maths calls the system's maths library for `ln`, `log` and `pow` (NACH, NAIN, Rn). macOS, Linux's
glibc and Windows' MSVC runtime are allowed to differ in the last bit of those results *(verify)*. If they do, a
value can round differently, and the files stop being byte-identical. Step 1 exists to find this out before any app
work. **If it fails, the fix is an engine change** (e.g. one pure-Rust maths library on every platform, which would
also have to keep the Mac's results and depthmapX agreement exactly as they are). That comes back to the owner as a
decision; nothing in `core/` changes without it. Step 1 also records whether Android (bionic) was ever proven
byte-identical; if not, it is added to the same proof.

## Step 0 — before any coder (owner and architect)

1. **Owner:** register as a Microsoft Store developer (free; government ID + selfie; contact
   **bydesign@consilio.ltd**). Confirm the Philippines is an accepted market at sign-up.
2. **Owner decides — where Windows is built.** Recommendation: **a Claude Code coder window on his Windows PC**
   (his option, 15 Oct): native builds, can open the app, does not load this Mac. The architect follows its branch on
   GitHub and re-runs the proof independently (GitHub Actions or a separate checkout over SSH). The alternative is
   GitHub Actions only.
3. **Owner decides — how Linux reaches people.** Recommendation: **an AppImage (plus a `.deb`) on `ss-extracts`
   releases**, like the Mac DMG: no account, no store review, a published sha256. Flathub (store-like, auto-updates)
   later, once `core/` is open under GPLv3, since it builds from public source *(verify)*.
4. **Architect:** a GitHub Actions workflow with Windows and Ubuntu x64 runners (repo private: 2,000 free minutes a
   month, Windows minutes cost more *(verify)*; free once public). For the Linux visual check, **WSL2 on the Windows
   PC** (WSLg shows Linux windows) *(verify)*, so one machine covers both checks and nothing heavy runs on this Mac.

## Step 1 — the engine proof on Windows and Linux (Opus coder, high effort)

- `core/` builds as `ss_core.dll` (Windows, MSVC) and `libss_core.so` (Linux, gnu), the same 9 exports; `cargo
  test` passes on both runners and on the Mac's two slices.
- **Byte-identity:** the benchmark studies (vehicular and walkable, Manila included, plus one region study) run with
  `ss-cli` on Windows, Linux and the Mac. Every output file is compared by sha256. Any difference: the step stops and
  reports which values differ and by how much (in ulps). No fix without the owner's decision.
- The architect re-runs the proof on its own (separate runner job / checkout); the coder's result is never the proof.

## Step 2 — the app on Windows and Linux (Sonnet coder)

`flutter create --platforms=windows,linux` in `app/`; `engine.dart` opens the `.dll` / `.so`; the suite passes on
both runners. What each feature does:

| Feature | Windows | Linux |
|---|---|---|
| Files, folders (`file_selector`), PDF atlas (`pdf`), keep-awake (`wakelock_plus`), `path_provider` | yes *(verify)* | yes *(verify)* |
| Location (`geolocator`) | yes *(verify)* | **no official support** *(verify)*: hide "use my location" |
| Share sheet (`share_plus`) | yes *(verify)* | limited *(verify)*: "Save as…" instead if needed |
| Nearby send/receive (P35) | typed code only (`mobile_scanner` has no desktop-Windows/Linux support *(verify)*) | same |
| Pin sync | none at first | none at first |
| Apple-only (place search, AirDrop, Mac updater) | hidden | hidden |
| Over-the-air (Shorebird) | not at first | not at first |

## Step 3 — packaging (same coder)

Windows: an **MSIX** for the Store (the Store signs it). Linux: **AppImage + `.deb`**, unsigned, sha256 published.
Both built by the workflow; nothing uploaded. Store listing and screenshots from the Play text. The privacy policy
gains a desktop paragraph (no location on Linux; Nearby; no sync).

## Step 4 — architect's check, then the owner's yes

Install on the Windows PC and under WSL2, launch, run one study each, compare with the Mac by sha256. Change
summary to the owner; with his yes, the architect submits the MSIX to the Store and publishes the Linux files on
`ss-extracts`.

## Size and order

About one round for steps 1–3, plus the Store's review. After 46a. It runs off this Mac (PC + runners), so it can
overlap build 46 and the App Store submission without competing with PlaceWright.
