# Play Console — everything to paste, and how to answer

Refreshed 8 October 2026 for build 43 (round 43, step A).
Assets in this folder: `icon-512.png`, `feature-graphic-1024x500.png`,
`screenshots/`: the four `android-*.png` are from the Android emulator,
padded (never cropped) to 9:16 (1350 x 2400). The older `1-…4-` files are
iPhone captures from build 37 and are superseded; do not upload both sets.
The bundle to upload: **not yet built** — it follows the new upload key
(`tools/build-android.sh play`). The 29 Aug bundle in `../SpaceSyntaxApp Play/`
is signed with the retired, exposed key: never upload it.

---

## App details

- **App name** (30 max): `SpaceSyntaxApp`
- **Short description** (80 max):
  `Space syntax analysis on your phone — NACH and NAIN over satellite imagery.`
- **Category**: Maps & Navigation
- **Tags**: maps, urban planning, research
- **Contact email**: bydesign@consilio.ltd
- **Privacy policy URL**: `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`
  — only once the owner has approved publishing it there (the file is
  prepared in a local clone, not pushed; see the note at the bottom)

## Full description (paste as-is)

SpaceSyntaxApp runs space syntax analysis — the configurational method used in
urban research and planning practice — entirely on your phone.

Drop a pin anywhere in the world. The app fetches OpenStreetMap road centre
lines around it, cleans them automatically with a full audit log, and runs
angular segment analysis (tulip-1024) at radii from 400 m to 10 km, plus Rn.
Results are drawn over satellite imagery and can be exported as a printed
atlas. A short tutorial walks a first-time user through a study of their own
streets (or a bundled sample, if they prefer not to share a location).

WHAT IT COMPUTES

• NACH — normalised angular choice: through-movement potential, the streets
  that journeys pass through.
• NAIN — normalised angular integration: to-movement potential, the streets
  that are easiest to reach.
• The raw measures behind them — angular choice, total depth and node count —
  for the whole analysed network, so you can see how values behave out to the
  edge of the map as well as inside the study area.

CHECKED AGAINST THE REFERENCE

The analysis engine is a port of the angular segment analysis in depthmapX,
the program the field's published results were generated with, created by
Alasdair Turner and maintained by Tasos Varoudis and the UCL Space Syntax
Laboratory (GPLv3). It is held to exact agreement with depthmapX: node count
matching as integers, total depth and choice within one part in ten thousand, at
finite radii as well as at Rn. Every study records the version it was computed
with. Full credits: github.com/leandrop0x/ss-extracts/blob/main/credits.md

BUILT FOR FIELDWORK

• Download a map region once and work offline inside it.
• A long analysis saves milestones as it goes and resumes if it is interrupted.
• Manual corrections — link, unlink, extend, straighten — and gates for
  private or gated streets. Everything is replayed on re-runs and written to
  an audit log.
• The foreground network filter keeps the streets that stay structurally
  important at every scale, not just the one on screen.
• Atlas PDF export: one map per measure and radius, with legends, scale bar,
  north arrow and full attribution.
• Walkable studies: a second network of streets, squares, footways and paths,
  with radii up to 2 km, and whole-region studies for a city.
• An option to leave out motorways, expressways and tollways from vehicular
  studies.
• Search for a street, a square or a place inside your downloaded maps.
• A legend with values, and screens that use the width of a tablet.

Street network data © OpenStreetMap contributors, licensed ODbL. Imagery ©
Esri and its data providers.

This is a research instrument, not a navigation app. It will not tell you
where to turn.

---

## App content declarations — recommended answers

You sign these, so here is the reasoning as well as the answer.

**Data safety → does the app collect or share user data?**
Recommended: **yes, Location (precise and approximate), and nothing else.**

Play counts data as *collected* when it leaves the device. Nothing about you
is stored anywhere by us — we run no servers — but when you use the location
button, the coordinate becomes the map area, and the requests for street data
and satellite tiles carry that area to OpenStreetMap and Esri. Declaring "no
data collected" would be arguable but not obviously true, and the honest
declaration costs nothing:

- Data type: **Location → Approximate location, Precise location**
- Collected: **yes**. Shared: **no** (the requests are the user's own action,
  and no third party receives data to use for its own purposes).
- Purpose: **App functionality** only.
- **Processed ephemerally** — tick this; the coordinate is used to build a
  request and never stored.
- **Not linked to a user identity** — there are no accounts.
- Users can request deletion: **not applicable / no data is retained.**

**Security practices**
- Encrypted in transit: **yes** (every endpoint is HTTPS).

**Other declarations**
- Ads: **no ads.**
- In-app purchases: **none.**
- Target audience: **18 and over** (a professional research tool; keeps the
  app out of the Families programme, which it does not belong in).
- Content rating questionnaire: category **Utility / Productivity**; answer no
  to every violence, sexual content, profanity, gambling and drugs question.
  Expect "Everyone" / PEGI 3.
- Government app: **no.** Financial features: **none.** Health: **no.**
  News: **no.**
- App access: **all functionality is available without an account** — say so;
  no test credentials are needed.
- Government-issued ID, biometrics, tracking: none.

### What's new in this release (Play "release notes", 500 characters max)

`Build 43: first-run tutorial with two bundled samples; walkable networks and whole-region studies; option to leave out motorways; faster large studies; legend with values; street and place search; layouts for tablets. NAIN now uses (NC+2)^1.2/TD, so its values differ from earlier builds.`

(Android had been on build 37 since 29 August; this is the catch-up.)

### Data safety and App-content answers for this release (changes marked)

- **Location**: still **yes — approximate and precise, collected, not shared,
  App functionality, processed ephemerally, not linked to identity.** What it
  is used for now includes the **tutorial's first study** ("Use where I am"),
  as well as the location button on the pin and region screens. The tutorial
  can be done on bundled samples instead, so location stays optional.
- **What leaves the device on Android: only the map and imagery requests** —
  OpenStreetMap extracts (GitHub) and public Overpass servers for street
  data, and Esri for satellite tiles. **There is no Apple search, no iCloud
  sync, and no update check on Android** (those exist on Apple platforms
  only). So no new data type is added to the form.
- **Permissions in the manifest**: INTERNET, ACCESS_FINE_LOCATION,
  ACCESS_COARSE_LOCATION. Nothing else.
- Privacy policy URL, once the owner approves publishing it:
  `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`
  (see the note at the bottom: it replaces the "wherever it ends up" line).
- Ads, in-app purchases, target audience, content rating, app access,
  government/financial/health/news: unchanged, as above.

---

## Internal testing

1. Create the app in Play Console (name `SpaceSyntaxApp`, language English
   (US), app not game, free).
2. Complete **App content** using the answers above.
3. **Testing → Internal testing → Create new release**, upload
   `app-release.aab`, write release notes, roll out.
4. Add testers by email in the internal testing list, then send yourself the
   opt-in link. Internal testing installs arrive through the Play Store app
   and update the way TestFlight builds do.

Play App Signing is on by default: Google holds the app signing key and
`~/keys/spacesyntaxapp-upload.jks` is only the upload key. (The old upload key
is exposed and is being replaced: `tools/make-android-key.sh --rotate`.) Losing the upload
key is recoverable through Play support; losing it is still a bad day, so back
it up.

## Where the privacy policy lives

Decided (owner, 8 October 2026): the policy lives in the public `ss-extracts`
repository, at
`https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`, and
that is the URL to give Play. It is published there only after the owner's
explicit yes; until then the file exists only as a local, uncommitted copy. It
has to stay reachable for as long as the app is listed.
