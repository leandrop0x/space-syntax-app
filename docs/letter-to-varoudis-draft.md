#LETTERHEAD Leandro Nicholas R. Poco
#LETTERSUB Consilio Operazioni Inc. · Metro Manila, Philippines · leandro.poco@gmail.com

#DATE 23 August 2026

#TO Dr Tasos Varoudis
#TOSUB Space Syntax Laboratory, The Bartlett, University College London

#SALUTATION Dear Tasos,

I am writing partly to ask you something, and partly because I think the rest of it might interest you.

I am an MSc Space Syntax alumnus of the Bartlett — 2019, Metro Manila's enclaves and their surrounding fabric — and I have since been practising as an architect and environmental planner here in Manila, presenting at 13SSS in Bergen on suburban gated villages and induced demand. Over the past months I have built a free application called *SpaceSyntaxApp*: drop a pin, and it fetches OpenStreetMap road centre lines, cleans them automatically with a full audit log, runs tulip-1024 at radii from 400 metres to 5,000 metres and Rn, and draws NACH and NAIN over satellite imagery. All of it on a phone.

The reason for building it is local. The analysis is useful in cities like mine — Metro Manila is a patchwork of privatised enclaves whose configurational logic repays exactly this kind of measurement — whilst the desktop GIS workflow the analysis normally presupposes is not something most practitioners in this region have. The application is free, it will stay free, and the source is open.

The engine is an independent implementation in Rust rather than a wrapper around depthmapX, because it has to fit inside a phone's memory budget with resumable progress. But an independent implementation is worth nothing to anybody until it demonstrably computes the same thing as the reference. So I built a rig that runs my engine and `depthmapXcli` v0.9.1 over identical segment maps and holds the two to exact agreement — node count matching as integers, total depth and choice within 1×10⁻⁴, Spearman 1.0 — rather than to correlation.

That is where it became interesting. My engine was exact at Rn and wrong at every finite radius, and had been for eleven releases. I had been computing the least-turning route to each segment and then discarding the destinations beyond r, whilst `segmtulip.cpp` carries a per-radius coverage mask through the traversal and finds the least-turning route *among only those routes that never leave r*. On a real 14,656-segment network at R1200 I was missing about 9 percent of reachable segments — lower on 13,390 of them, higher on none.

What makes it worth writing up is not the error but the size of its consequence. The wrong and the corrected results correlate at 0.96 to 0.98, which would have passed any sanity check I was in a position to apply, whilst 19 percent of the top-decile NACH segments change at R400. One street in six moves into or out of the foreground network at pedestrian radii. It is exactly small enough to survive and large enough to matter — and my own suburban retrofit arguments rest on precisely that measure, which concentrated the mind considerably.

Correcting it meant following your traversal closely: the bucket queue, the coverage and uncovered masks, the audit-trail fields, the direction semantics, the within-bin ordering, the leaf-walk for choice. My `analyze.rs` says so in its own header, and the write-up says so too. Fixing the traversal also fixed angular choice, which had been running 1.60 times high and had never once matched on a network containing a cycle. The accumulation had been right all along and was simply being handed the wrong tree.

**So, the ask.** Because the analysis code is a port of GPLv3 code, the engine is released under GPLv3, which is what I would have wanted regardless. The one place this creates friction is the App Store: Apple's terms add usage restrictions that GPLv3 §7 does not permit a distributor to add, which is the problem VLC ran into. The usual remedy is an additional-permission exception from the copyright holders.

I would be grateful to know whether you are comfortable with what I have done, and whether an App Store distribution exception is something you would consider — for your own contributions, and with any thoughts you have on approaching UCL and Petros Koutsolampros for theirs. If the answer is no, or not yet, that is entirely fine: I will distribute outside the App Store, and the source stays open and buildable either way. I would much rather ask than assume.

Separately, and with nothing attached to it: the write-up may be of use to you. It documents five conventions in salalib that are load-bearing and are stated nowhere in the literature — that tulip-1024 is really 513 bins, that unweighted choice is not halved, that metric depth runs to the far end whilst the radius is tested at the centre, that three tie-break orderings between them determine choice, and that a total depth of −1 is a sentinel rather than a depth. I am preparing it for a Space Syntax Symposium submission and would welcome your corrections on anything I have characterised wrongly. If any of it is useful as documentation, or the rig useful as test material for depthmapX itself, it is yours; the engine, the fixtures and the comparison outputs are all open.

The application's credits name you, and say what you actually did: took on a program that had stopped, opened it up, and kept it alive for fifteen years. Every number my app reports is checked against your work. Without it there would be nothing to check against, and no reason for anybody to believe me.

With thanks and best wishes,

#SIGNOFF Leandro Nicholas R. Poco

#ENCL Enclosed: *Agreeing with the Oracle* — draft symposium paper. Source and validation outputs: github.com/leandrop0x/space-syntax-app
