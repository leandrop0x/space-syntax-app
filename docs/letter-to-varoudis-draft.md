#LETTERHEAD Leandro Nicholas R. Poco
#LETTERSUB Consilio Operazioni Inc. · Metro Manila, Philippines · leandro.poco@gmail.com

#DATE 21 December 2026

#TO Dr Tasos Varoudis and Dr Petros Koutsolampros
#TOSUB Space Syntax Laboratory, The Bartlett, University College London

#SALUTATION Dear Tasos and Petros,

I am writing partly to ask you something, and partly because I think the rest of it may interest you both.

I am an MSc Space Syntax alumnus of the Bartlett — 2019, Metro Manila's enclaves and their surrounding fabric — and I have since practised as an architect and environmental planner in Manila, presenting at 13SSS in Bergen on suburban gated villages and induced demand. Over the past year I built *SpaceSyntaxApp*, a free, open-source application for iOS, iPadOS, Android, macOS, and Linux: drop a pin, and it fetches OpenStreetMap road and pedestrian centre lines, cleans them with a full audit log, runs tulip-1024 at radii from 200 m to 10,000 m and Rn on vehicular and walkable networks (handling public squares, shadow-footway filtering, divided-avenue crossings, and optional depthmapX-style bend splitting), maps NACH and NAIN over satellite imagery, and exports print-ready A4 atlases plus ready-to-open QGIS 3.x research packages (GeoJSON, WKT CSV, and per-radius summary statistics).

The reason for building it is local. The analysis is deeply useful in cities like mine — Metro Manila is a patchwork of privatised enclaves whose configurational logic repays exactly this kind of measurement — whilst the desktop GIS workflow the analysis normally presupposes is not something most practitioners, students, or local governments in this region have on hand. The application is free, it will stay free, and the source is open.

The engine is an independent Rust implementation rather than a wrapper around depthmapX, built to fit inside a phone's memory budget with resumable progress. Because an independent implementation is worth nothing until it demonstrably computes the same thing as the reference, I built an automated rig running my engine alongside `depthmapXcli` v0.9.1 over identical segment maps and holding them to exact agreement rather than mere correlation. Across nine real-world Venice and Barcelona benchmarks (vehicular and walkable, up to 35,416 segments, R400 to R2000), it passes nine of nine: exact integer node counts, choice within 5.9×10⁻⁸, total depth within six-decimal CSV rounding, and Spearman 1.0 across macOS, Linux, and Windows.

Getting there is where it became interesting. Early on, my engine was exact at Rn and wrong at every finite radius for eleven releases. I had been computing the least-turning route to each segment and then discarding destinations beyond r, whilst `segmtulip.cpp` carries a per-radius coverage mask through the traversal and finds the least-turning route *among only those routes that never leave r*. On a real 14,656-segment network at R1200 I was missing about 9 percent of reachable segments — lower on 13,390 of them, higher on none.

What makes it worth writing up is not the error itself, but the size of its consequence. The wrong and the corrected results correlate at 0.96 to 0.98, which would have passed any ordinary sanity check, whilst 19 percent of the top-decile NACH segments change at R400. Roughly one street in six moves into or out of the foreground network at pedestrian radii. It is small enough to survive casual inspection and large enough to alter urban design conclusions — and my own suburban retrofit arguments rest on precisely that measure, which concentrated the mind considerably.

Correcting it meant following `salalib/segmmodules/segmtulip.cpp` closely: the bucket queue, the coverage and uncovered masks, the audit-trail fields, the direction semantics, the within-bin ordering, and the leaf-walk for choice. My `analyze.rs` says so plainly in its own header, and the write-up says so too. Fixing the traversal also resolved angular choice, which had been running 1.60 times high on cyclic networks — the accumulation had been right all along and was simply being handed the wrong tree.

**So, the ask.** Because the analysis core closely ports GPLv3 code, the Rust engine is released under GPLv3 with full attribution headers crediting Alasdair Turner, both of you, and the UCL depthmapX team. That works seamlessly on Android (Google Play), macOS (notarized DMG), Linux, and iOS/iPadOS via TestFlight, where the app is already running. The one narrow place GPLv3 creates friction is public distribution on the Apple App Store: Apple's terms add usage restrictions that GPLv3 §7 does not permit a distributor to add — the well-known problem VLC ran into. The standard remedy is an additional-permission exception from the copyright holders.

I would be grateful to know whether you are both comfortable with what I have built and how it credits depthmapX, whether an App Store distribution exception is something you would consider for your respective contributions to `segmtulip.cpp`, and whether you have any advice on approaching UCL regarding Alasdair Turner's original copyright. If the answer is no, or not yet, that is entirely fine: the app remains freely available via TestFlight, desktop installers, Google Play, and open source either way. I would much rather ask openly than assume.

Separately, and with nothing attached to the ask: the enclosed write-up may be useful to you. It documents five conventions in `salalib` that are load-bearing for published results yet are stated nowhere in the literature — that tulip-1024 is actually 513 semicircle bins, that unweighted choice is not halved, that metric depth runs to the far end whilst the radius is tested at the centre, that three tie-break orderings together determine choice, and that a total depth of −1 is a sentinel rather than a depth. I am preparing it for a Space Syntax Symposium submission and would greatly welcome your corrections on anything I have characterised inaccurately. If any of it is useful as documentation, or the validation rig and benchmark fixtures useful as regression material for depthmapX itself, they are yours — the engine, fixtures, and comparison outputs are all open.

The application's credits name you both, and state plainly what you did: Tasos took on a program that had stopped, opened it up, and kept it alive for fifteen years; Petros (with Christian Sailer) built the modern depthmapX and `depthmapXcli` that now serve as the oracle on every single release. Without your work there would be nothing to check against, and no reason for anyone to trust the numbers.

With thanks and best wishes,

#SIGNOFF Leandro Nicholas R. Poco

#ENCL Enclosed: *Agreeing with the Oracle* — draft symposium paper. Source, validation rig, and comparison outputs: github.com/leandrop0x/space-syntax-app
