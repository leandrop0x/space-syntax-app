# Play Console — everything to paste, and how to answer

Assets in this folder: `icon-512.png`, `feature-graphic-1024x500.png`,
`screenshots/` (four, already padded to a ratio Play accepts).
The bundle to upload: `app/build/app/outputs/bundle/release/app-release.aab`.

---

## App details

- **App name** (30 max): `SpaceSyntaxApp`
- **Short description** (80 max):
  `Space syntax analysis on your phone — NACH and NAIN over satellite imagery.`
- **Category**: Maps & Navigation
- **Tags**: maps, urban planning, research
- **Contact email**: leandro.poco@gmail.com
- **Privacy policy URL**: wherever `privacy-policy.md` in this folder ends up
  published (it must be a public page — see the note at the bottom)

## Full description (paste as-is)

SpaceSyntaxApp runs space syntax analysis — the configurational method used in
urban research and planning practice — entirely on your phone.

Drop a pin anywhere in the world. The app fetches OpenStreetMap road centre
lines around it, cleans them automatically with a full audit log, and runs
angular segment analysis (tulip-1024) at radii from 400 m to 10 km, plus Rn.
Results are drawn over satellite imagery and can be exported as a printed
atlas.

WHAT IT COMPUTES

• NACH — normalised angular choice: through-movement potential, the streets
  that journeys pass through.
• NAIN — normalised angular integration: to-movement potential, the streets
  that are easiest to reach.
• The raw measures behind them — angular choice, total depth and node count —
  for the whole analysed network, so you can see how values behave out to the
  edge of the map as well as inside the study area.

CHECKED AGAINST THE REFERENCE

The analysis engine is an independent implementation held to exact agreement
with depthmapX, the program the field's published results were generated with:
node count matching as integers, total depth and choice within one part in ten
thousand, at finite radii as well as at Rn. Every study records the version it
was computed with.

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
`~/keys/spacesyntaxapp-upload.jks` is only the upload key. Losing the upload
key is recoverable through Play support; losing it is still a bad day, so back
it up.

## Note on hosting the privacy policy

Play requires the policy at a public URL. The app's own repository is private,
so the options are: publish it in the public `ss-extracts` repository and use
its GitHub URL; put it in a public GitHub Gist; or host it on any site you
own. It has to stay reachable for as long as the app is listed.
