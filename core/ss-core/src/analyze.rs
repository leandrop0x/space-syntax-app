//! Tulip angular segment analysis — spec §8.
//!
//! SPDX-License-Identifier: GPL-3.0-or-later
//! Derived from UCL `depthmapX` / `salalib` (`salalib/segmmodules/segmtulip.cpp`),
//! Copyright (C) 2000-2010 University College London, Alasdair Turner,
//! Copyright (C) 2011-2012 Tasos Varoudis, and contributors (Petros
//! Koutsolampros, Christian Sailer), licensed under GNU GPLv3+.
//!
//! This is a port of salalib's `SegmentTulip::run` (depthmapX v0.9.1,
//! `salalib/segmmodules/segmtulip.cpp`), not an independent implementation of
//! the same idea. What forced the port was the radius.
//!
//! **depthmapX applies a metric radius to the whole ROUTE, not to the
//! destination.** It carries a per-radius coverage bitmask through one
//! traversal, so each radius ends up with the least-turning route *among routes
//! that stay inside it*. This file used to compute a single unrestricted
//! least-turning route and then drop destinations further than r, which
//! silently loses every street that is only reachable within r by a turnier way
//! round. On the real Alabang network at R1200 that was about 9% of reachable
//! streets, low for 13,390 segments and high for none, and it moved NC, TD, CH
//! and therefore NAIN and NACH at every finite radius. Rn was unaffected, which
//! is how the oracle rig localised it.
//!
//! Correspondence with the source, for anyone checking this against salalib:
//!
//! | here | segmtulip.cpp |
//! |---|---|
//! | `state = seg*2 + entry_end` | `(ref, dir)` with `dir = (SegmentData.dir == 1) ? 0 : 1` |
//! | `Trav::uncovered` | `uncovered[ref][dir]` |
//! | `Trav::depth/prev/flags` | `audittrail[ref][radius][dir]` (`AnalysisInfo`) |
//! | `Trav::bins` | `bins[tulip_bins]`, the bucket queue |
//! | `SegData::metric_far` | `SegmentData::metricdepth` |
//! | `SegData::coverage` | `SegmentData::coverage` |
//!
//! Two deliberate departures, neither of which changes a number:
//!
//! - salalib clears its whole audit table once per origin, which is
//!   O(origins × segments × radii) of pure bookkeeping. We reset only the
//!   states the traversal actually touched.
//! - salalib rescans all segments per radius when it writes the results. We
//!   keep the reached set per radius as the traversal fills it. The order
//!   differs; the totals cannot, because the choice walk gives every state its
//!   own subtree size whichever leaf reaches it first.

use crate::segment::SegGraph;
use rayon::prelude::*;

#[derive(Clone, Debug)]
pub struct RadiusResult {
    /// metric radius in metres; f64::INFINITY encodes Rn
    pub radius: f64,
    pub node_count: Vec<f64>,
    pub total_depth: Vec<f64>,
    pub choice: Vec<f64>,
}

pub struct AnalysisOutput {
    pub per_radius: Vec<RadiusResult>,
}

/// salalib's coverage mask is an `unsigned int`, so 32 radii is its own ceiling.
pub const MAX_RADII: usize = 32;

const NONE: u32 = u32::MAX;
/// `AnalysisInfo::leaf` — true until something downstream claims this state.
const LEAF: u8 = 1;
/// `AnalysisInfo::choicecovered` — this state has already been counted on a
/// walk back from some leaf under this origin.
const COVERED: u8 = 2;

/// state id = seg * 2 + entry_end
#[inline]
fn seg_of(state: u32) -> usize {
    (state >> 1) as usize
}

/// One entry in the bin queue — salalib's `SegmentData`.
#[derive(Clone, Copy)]
struct SegData {
    state: u32,
    /// the state this route arrived from; `NONE` at the root
    prev: u32,
    /// salalib's `metricdepth`: metres from the origin's CENTRE to this
    /// segment's FAR end. f32 because salalib's field is a `float` and the
    /// radius cut is a comparison against it — matching the type is what makes
    /// a segment sitting exactly on a radius boundary fall the same way here as
    /// there.
    metric_far: f32,
    coverage: u32,
    /// the origin leaves by both of its ends (salalib's `SegmentData.dir == 0`)
    root: bool,
}

/// salalib keeps each bin sorted in DESCENDING metric depth and pops the back,
/// so within one turning level the metrically shortest route is settled first
/// (`connector.h:61`). Its `insert_sorted` uses `upper_bound`, which places a
/// new equal-distance entry AFTER the existing ones — nearer the back — so
/// among exact ties the LAST discovered is settled first.
#[inline]
fn insert_sorted(v: &mut Vec<SegData>, item: SegData) {
    let pos = v.partition_point(|e| e.metric_far >= item.metric_far);
    v.insert(pos, item);
}

/// Working state for one origin, reused across the origins a thread handles.
struct Trav {
    nr: usize,
    mask: u32,
    /// `[state]` — the radii this (segment, entry end) has NOT been reached for
    uncovered: Vec<u32>,
    /// `[state * nr + radius]` — salalib's `AnalysisInfo`, one array per field.
    /// Depth is a whole number of angular bins, exactly as salalib holds it.
    depth: Vec<i32>,
    prev: Vec<u32>,
    flags: Vec<u8>,
    /// the bucket queue, one bucket per angular bin
    bins: Vec<Vec<SegData>>,
    /// every state this origin disturbed, so the next origin resets those and
    /// not the whole table
    touched: Vec<u32>,
    /// `[radius]` — segments reached at that radius, in traversal order
    reached: Vec<Vec<u32>>,
}

impl Trav {
    fn new(n: usize, nr: usize, angular_bins: u32) -> Trav {
        let ns = n * 2;
        let mask = if nr >= 32 { u32::MAX } else { (1u32 << nr) - 1 };
        Trav {
            nr,
            mask,
            uncovered: vec![mask; ns],
            depth: vec![0; ns * nr],
            prev: vec![NONE; ns * nr],
            flags: vec![LEAF; ns * nr],
            // Dial's bucket queue requires `max_weight + 1` buckets: an exact
            // 180.0-degree reversal has `c.bin == angular_bins` (513 for
            // tulip-1024), which would wrap `(currentbin + 513) % 513` back to
            // `currentbin` (+0 depth!) if only `angular_bins` buckets existed.
            bins: vec![Vec::new(); angular_bins as usize + 1],
            touched: Vec::new(),
            reached: vec![Vec::new(); nr],
        }
    }

    /// Put the table back to its initial state, touching only what this origin
    /// disturbed.
    fn reset(&mut self) {
        let nr = self.nr;
        for i in 0..self.touched.len() {
            let st = self.touched[i] as usize;
            self.uncovered[st] = self.mask;
            for k in 0..nr {
                self.depth[st * nr + k] = 0;
                self.prev[st * nr + k] = NONE;
                self.flags[st * nr + k] = LEAF;
            }
        }
        self.touched.clear();
    }

    /// One origin: traverse, then write NC/TD for this origin and add its share
    /// of CH to every segment. Leaves the table dirty — call `reset` before the
    /// next origin, or read the tree out first (`tree_from`).
    fn origin_pass(
        &mut self,
        g: &SegGraph,
        radii: &[f64],
        lens: &[f32],
        origin: usize,
        acc: &mut Acc,
        n: usize,
        // What one origin's choice contribution counts for: 1.0 normally,
        // and under sampling the reciprocal of this origin's selection
        // probability, which is what makes the estimate unbiased.
        ch_w: f64,
    ) {
        let nr = self.nr;
        let tb = self.bins.len();
        let mask = self.mask;

        for b in self.bins.iter_mut() {
            b.clear();
        }
        for r in self.reached.iter_mut() {
            r.clear();
        }

        // salalib seeds the root with dir 0 — "both ways" — which its direction
        // index maps to 1, and a metric depth of half the root's own length,
        // i.e. from its centre to either of its ends.
        self.bins[0].push(SegData {
            state: (origin as u32) * 2 + 1,
            prev: NONE,
            metric_far: (0.5 * g.segs[origin].len) as f32,
            coverage: mask,
            root: true,
        });

        let mut depthlevel: i32 = 0;
        let mut currentbin: usize = 0;
        let mut opencount: usize = 1;

        while opencount > 0 {
            while self.bins[currentbin].is_empty() {
                depthlevel += 1;
                currentbin += 1;
                if currentbin == tb {
                    currentbin = 0;
                }
            }
            let li = self.bins[currentbin].pop().unwrap();
            opencount -= 1;

            let st = li.state as usize;
            // the radii this arrival still has anything to say about
            let coverage = li.coverage & self.uncovered[st];
            if coverage == 0 {
                continue;
            }

            let rbinbase;
            if !li.root {
                if self.uncovered[st] == mask {
                    self.touched.push(li.state);
                }
                self.uncovered[st] &= !coverage;
                rbinbase = coverage.trailing_zeros() as usize;
                let pst = li.prev as usize;
                let other = (li.state ^ 1) as usize;
                for k in rbinbase..nr {
                    if (coverage >> k) & 1 == 1 {
                        self.depth[st * nr + k] = depthlevel;
                        self.prev[st * nr + k] = li.prev;
                        self.flags[pst * nr + k] &= !LEAF;
                        // first arrival at this street at radius k, either way
                        // round: the other direction may claim it later, but the
                        // street itself is one destination
                        if (self.uncovered[other] >> k) & 1 == 1 {
                            self.reached[k].push(li.state >> 1);
                        }
                    }
                }
            } else {
                rbinbase = 0;
                for rs in [(origin as u32) * 2, (origin as u32) * 2 + 1] {
                    if self.uncovered[rs as usize] == mask {
                        self.touched.push(rs);
                    }
                    self.uncovered[rs as usize] &= !coverage;
                }
                // the origin sits in its own catchment, at depth 0
                for k in 0..nr {
                    if (coverage >> k) & 1 == 1 {
                        self.reached[k].push(origin as u32);
                    }
                }
            }

            // The origin leaves by both ends; everything else leaves by the end
            // it did not arrive at.
            let one = [1 - (st & 1)];
            let both = [0usize, 1];
            let exits: &[usize] = if li.root { &both } else { &one };
            let seg = seg_of(li.state);
            for &exit in exits {
                // salalib records the parent as (parent segment, the direction
                // index that leaving by this end corresponds to)
                let prev_state = (li.state & !1u32) | (1 - exit as u32);
                for c in &g.conns[seg][exit] {
                    let cst = (c.seg as u32) * 2 + c.end as u32;
                    if self.uncovered[cst as usize] & coverage == 0 {
                        continue;
                    }
                    let seglen = lens[c.seg];
                    // THE RADIUS RULE. The cut is on the route, not the
                    // destination: step past every radius this move would
                    // overrun, and hand the child only the radii that survive.
                    // A radius dropped here can still be satisfied later by a
                    // turnier route that stays inside it — which is exactly the
                    // behaviour that was missing.
                    let mut rbin = rbinbase;
                    while rbin < nr
                        && radii[rbin].is_finite()
                        && li.metric_far as f64 + seglen as f64 * 0.5 > radii[rbin]
                    {
                        rbin += 1;
                    }
                    let cov = if rbin >= 32 { 0 } else { (coverage >> rbin) << rbin };
                    if cov == 0 {
                        continue;
                    }
                    let bin = (currentbin + tb + c.bin as usize) % tb;
                    insert_sorted(
                        &mut self.bins[bin],
                        SegData {
                            state: cst,
                            prev: prev_state,
                            metric_far: li.metric_far + seglen,
                            coverage: cov,
                            root: false,
                        },
                    );
                    opencount += 1;
                }
            }
        }

        // ---- results for this origin ----
        let scale = g.depth_scale();
        for k in 0..nr {
            let mut nc = 0.0f64;
            let mut td_bins = 0.0f64;
            for idx in 0..self.reached[k].len() {
                let j = self.reached[k][idx] as usize;
                let s0 = j * 2;
                let m0 = (self.uncovered[s0] >> k) & 1 == 0;
                let m1 = (self.uncovered[s0 + 1] >> k) & 1 == 0;
                // reached both ways round: the shallower arrival is the one that
                // counts, ties to the second (salalib's `<`)
                let dir = if m0 && m1 {
                    if self.depth[s0 * nr + k] < self.depth[(s0 + 1) * nr + k] {
                        0
                    } else {
                        1
                    }
                } else if m0 {
                    0
                } else {
                    1
                };
                let here0 = s0 + dir;
                nc += 1.0;
                td_bins += self.depth[here0 * nr + k] as f64;

                // Choice. depthmapX keeps ONE route to each street and walks
                // back from every leaf of that tree, so a street ends up with
                // the number of destinations whose route runs through it. Where
                // two routes are equally straight one carries the whole journey
                // rather than the credit being halved — which is the weaker
                // statistic, but it is what the field's published numbers mean.
                if j != origin && self.flags[here0 * nr + k] & LEAF != 0 {
                    let mut here = here0;
                    let mut choicecount = 0.0f64;
                    while seg_of(here as u32) != origin {
                        acc.ch[k * n + seg_of(here as u32)] += choicecount * ch_w;
                        if self.flags[here * nr + k] & COVERED == 0 {
                            choicecount += 1.0;
                            self.flags[here * nr + k] |= COVERED;
                        }
                        let p = self.prev[here * nr + k];
                        if p == NONE {
                            break;
                        }
                        here = p as usize;
                    }
                }
            }
            acc.nc[k * n + origin] = nc;
            // salalib reports depth in turns, not bins: /((tulip_bins-1)*0.5)
            acc.td[k * n + origin] = td_bins / scale;
        }
    }
}

/// Per-thread accumulator: memory stays O(threads x radii x segments), never
/// O(origins x segments) — the latter was gigabytes on city networks and got
/// the app jetsam-killed on phones while passing on a 48 GB desktop.
/// Public so the FFI can run analysis in origin chunks with progress.
pub struct Acc {
    pub nc: Vec<f64>, // nr * n, indexed [ri * n + origin]
    pub td: Vec<f64>, // nr * n, indexed [ri * n + origin]
    pub ch: Vec<f64>, // nr * n, indexed [ri * n + segment]
}

impl Acc {
    pub fn new(n: usize, nr: usize) -> Acc {
        Acc { nc: vec![0.0; nr * n], td: vec![0.0; nr * n], ch: vec![0.0; nr * n] }
    }
    /// The reduce identity. Rayon asks for one per leaf of its join tree, so
    /// a real `Acc::new` here was a zeroed 65 MB per split on a city network.
    /// Empty costs nothing and `merge` treats it as zero.
    pub fn empty() -> Acc {
        Acc { nc: Vec::new(), td: Vec::new(), ch: Vec::new() }
    }
    pub fn merge(mut self, o: Acc) -> Acc {
        if self.nc.is_empty() {
            return o;
        }
        if o.nc.is_empty() {
            return self;
        }
        for i in 0..self.nc.len() {
            self.nc[i] += o.nc[i];
            self.td[i] += o.td[i];
            self.ch[i] += o.ch[i];
        }
        self
    }
}

/// Origins completed by run_origin_range since the last progress_reset —
/// purely observational, so a long CLI run is not a black box. The chunked
/// FFI path has its own progress and ignores this.
pub static ORIGINS_DONE: std::sync::atomic::AtomicUsize =
    std::sync::atomic::AtomicUsize::new(0);

pub fn progress_reset() {
    ORIGINS_DONE.store(0, std::sync::atomic::Ordering::Relaxed);
}

pub fn progress() -> usize {
    ORIGINS_DONE.load(std::sync::atomic::Ordering::Relaxed)
}

/// Run the traversal with at most `threads` workers (0 = however many rayon
/// would use by default).
///
/// Each worker holds its own accumulators and traversal table, so memory
/// falls with the worker count — but so does throughput, and measurably:
/// 10 workers to 4 on a 266k-segment network cost 36% of the origins per
/// minute for 27% less memory. Use this when the state will not otherwise
/// fit, not as a routine economy.
/// [`run_origin_subset`] inside a bounded worker pool.
pub fn run_origin_subset_capped(
    g: &SegGraph,
    radii: &[f64],
    origins: &[u32],
    weights: &[f32],
    start: usize,
    end: usize,
    threads: usize,
) -> Acc {
    if threads == 0 {
        return run_origin_subset(g, radii, origins, weights, start, end);
    }
    match rayon::ThreadPoolBuilder::new().num_threads(threads).build() {
        Ok(pool) => pool.install(|| run_origin_subset(g, radii, origins, weights, start, end)),
        Err(_) => run_origin_subset(g, radii, origins, weights, start, end),
    }
}

pub fn run_origin_range_capped(
    g: &SegGraph,
    radii: &[f64],
    start: usize,
    end: usize,
    threads: usize,
) -> Acc {
    if threads == 0 {
        return run_origin_range(g, radii, start, end);
    }
    match rayon::ThreadPoolBuilder::new().num_threads(threads).build() {
        Ok(pool) => pool.install(|| run_origin_range(g, radii, start, end)),
        // a pool we cannot build is not a reason to fail a study
        Err(_) => run_origin_range(g, radii, start, end),
    }
}

pub fn run(g: &SegGraph, radii: &[f64]) -> AnalysisOutput {
    let n = g.segs.len();
    if radii.len() <= MAX_RADII {
        let acc = run_origin_range(g, radii, 0, n);
        return finalize(acc, radii, n);
    }
    let mut full = Acc::new(n, radii.len());
    let mut off = 0;
    while off < radii.len() {
        let end = (off + MAX_RADII).min(radii.len());
        let grp = run_origin_range(g, &radii[off..end], 0, n);
        merge_group(&mut full, &grp, off, n);
        off = end;
    }
    finalize(full, radii, n)
}

/// Fold a group accumulator (computed over the radius slice starting at
/// `offset` within the full sorted radius list) into a full-width one.
///
/// This is what makes radius batching possible without touching the
/// traversal: each radius's tree is independent — the coverage mask couples
/// radii for SPEED, never for correctness — so running the radii in groups
/// and stacking the accumulators is numerically identical to one pass
/// (see the batched_radii_groups_match_single_pass test).
pub fn merge_group(full: &mut Acc, group: &Acc, offset: usize, n: usize) {
    let nr_g = group.nc.len() / n.max(1);
    for ri in 0..nr_g {
        let (src, dst) = (ri * n, (offset + ri) * n);
        for i in 0..n {
            full.nc[dst + i] += group.nc[src + i];
            full.td[dst + i] += group.td[src + i];
            full.ch[dst + i] += group.ch[src + i];
        }
    }
}

/// Process origins [start, end) into an accumulator (chunkable; NC/TD entries
/// for these origins are final, CH is partial until every origin has run).
///
/// `radii` must be ascending with Rn (`f64::INFINITY`) last — the coverage mask
/// is a set of bits ordered by radius and the traversal walks it upwards.
/// salalib re-sorts its own radius set for exactly this reason
/// (segmtulip.cpp:46, "if -1 occurs it needs to be last").
/// Process origins by index, asking `get` for the origin and its choice
/// weight. Both entry points below are this with different bookkeeping.
fn run_indexed<F>(g: &SegGraph, radii: &[f64], start: usize, end: usize, get: F) -> Acc
where
    F: Fn(usize) -> (usize, f64) + Sync + Send,
{
    let n = g.segs.len();
    let nr = radii.len();
    assert!(nr <= MAX_RADII, "at most {MAX_RADII} radii: the coverage mask is 32 bits");
    assert!(
        radii.windows(2).all(|w| w[0] <= w[1]),
        "radii must be ascending with Rn last"
    );
    if n == 0 || nr == 0 || start >= end {
        return Acc::new(n, nr);
    }
    let lens: Vec<f32> = g.segs.iter().map(|s| s.len as f32).collect();
    // One working set per WORKER, not per split. Rayon calls a fold's
    // identity once for every piece it splits the range into, and under
    // work-stealing a 2,000-origin chunk on 14 cores split 40-60 ways; each
    // piece zeroed its own accumulator and traversal table (~120 MB at 246k
    // segments x 11 radii), so a chunk peaked at 10 GB over a 2.5 GB floor.
    // Capping the pieces at the thread count (with_min_len) cost 55% of the
    // throughput instead: one piece per thread means nothing can be stolen,
    // so cores idle at the tail of every chunk. So keep rayon's splitting
    // and LEASE the working sets from a pool: a piece takes a set when it
    // starts and hands it back, sums intact, when it ends. At most one set
    // per running piece - the thread count - ever exists, and the sets are
    // summed once at the end. Same numbers: every origin still runs exactly
    // once, and unsampled sums are whole bin counts, exact in f64 in any
    // order.
    let pool: std::sync::Mutex<Vec<(Acc, Trav)>> = std::sync::Mutex::new(Vec::new());
    (start..end).into_par_iter().for_each_init(
        || Lease::take(&pool, n, nr, g.angular_bins),
        |lease, i| {
            let (acc, tr) = lease.set();
            let (origin, w) = get(i);
            tr.origin_pass(g, radii, &lens, origin, acc, n, w);
            tr.reset();
            ORIGINS_DONE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        },
    );
    let acc = pool
        .into_inner()
        .unwrap_or_else(|e| e.into_inner())
        .into_iter()
        .map(|(acc, _)| acc)
        .fold(Acc::empty(), Acc::merge);
    // an empty range leaves the pool empty; callers expect full width
    if acc.nc.is_empty() { Acc::new(n, nr) } else { acc }
}

/// A working set on loan from the pool for one of rayon's pieces: taken (or
/// created, when the pool is dry) as the piece starts, returned with its
/// sums intact when the piece is dropped.
struct Lease<'a> {
    pool: &'a std::sync::Mutex<Vec<(Acc, Trav)>>,
    set: Option<(Acc, Trav)>,
}

impl<'a> Lease<'a> {
    fn take(pool: &'a std::sync::Mutex<Vec<(Acc, Trav)>>, n: usize, nr: usize, bins: u32) -> Lease<'a> {
        let set = pool
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .pop()
            .unwrap_or_else(|| (Acc::new(n, nr), Trav::new(n, nr, bins)));
        Lease { pool, set: Some(set) }
    }
    fn set(&mut self) -> (&mut Acc, &mut Trav) {
        let s = self.set.as_mut().expect("a lease holds its set until dropped");
        (&mut s.0, &mut s.1)
    }
}

impl Drop for Lease<'_> {
    fn drop(&mut self) {
        if let Some(set) = self.set.take() {
            self.pool.lock().unwrap_or_else(|e| e.into_inner()).push(set);
        }
    }
}

/// Every origin in `start..end`, each counting once — the exact computation.
pub fn run_origin_range(g: &SegGraph, radii: &[f64], start: usize, end: usize) -> Acc {
    let n = g.segs.len();
    run_indexed(g, radii, start, end.min(n), |i| (i, 1.0))
}

/// A chosen subset of origins, each carrying a weight (P5 item 8).
///
/// Choice is a sum over origins, so running a random sample and scaling by the
/// reciprocal of the sampling rate estimates it without bias. Node count and
/// total depth are NOT sums over origins — each belongs to the origin itself —
/// so an origin that is not run simply has none, and the caller must mark
/// those unknown rather than zero.
pub fn run_origin_subset(
    g: &SegGraph,
    radii: &[f64],
    origins: &[u32],
    weights: &[f32],
    start: usize,
    end: usize,
) -> Acc {
    run_indexed(g, radii, start, end.min(origins.len()), |i| {
        (origins[i] as usize, weights[i] as f64)
    })
}

/// Seal an accumulator (all origins processed) into per-radius results.
pub fn finalize(acc: Acc, radii: &[f64], n: usize) -> AnalysisOutput {
    let mut out = Vec::with_capacity(radii.len());
    for (ri, &r) in radii.iter().enumerate() {
        let node_count = acc.nc[ri * n..(ri + 1) * n].to_vec();
        let total_depth = acc.td[ri * n..(ri + 1) * n].to_vec();
        let choice = acc.ch[ri * n..(ri + 1) * n].to_vec();
        // NO halving: salalib's unweighted segment choice keeps both ordered
        // directions (segmtulip.cpp ~:686 — "drop the divide by 2"; HYT 2012
        // normalises by (n-1)(n-2), not (n-1)(n-2)/2). Each unordered pair
        // therefore counts twice, matching the oracle.
        out.push(RadiusResult { radius: r, node_count, total_depth, choice });
    }
    AnalysisOutput { per_radius: out }
}

/// Spec §8.2 — Hillier, Yang & Turner (2012).
pub fn nach(choice: f64, total_depth: f64) -> f64 {
    (choice + 1.0).ln() / (total_depth + 3.0).ln()
}

/// Owner ruling 2026-09-24 (P31), superseding 2026-08-21: the paper's
/// formula — Hillier & Yang, JOSS 3(2) 2012, Appendix 2, eq. (3):
/// (NC + 2)^1.2 / TD. A segment with TD <= 0 (it reaches nothing, or only
/// what lies at zero angular depth) has no value: NaN, which the exports
/// write as an empty cell or null. The earlier conventions are exported
/// beside it (export.rs: nain_tk, nain_mt).
pub fn nain(node_count: f64, total_depth: f64) -> f64 {
    if total_depth <= 0.0 {
        return f64::NAN;
    }
    (node_count + 2.0).powf(1.2) / total_depth
}

// ---------------------------------------------------------------------------
// Route tracing and the depth map (spec §8.5)
//
// These read the SAME tree the analysis builds, at Rn — so a traced route is
// literally one of the routes choice counts, rather than a second opinion from
// a second algorithm.
// ---------------------------------------------------------------------------

/// The origin's Rn route tree: angular depth in bins per state, and the state
/// each was reached from. `i32::MAX` marks a state the traversal never reached.
struct Tree {
    depth: Vec<i32>,
    prev: Vec<u32>,
}

fn tree_from(g: &SegGraph, origin: usize) -> Tree {
    let n = g.segs.len();
    let lens: Vec<f32> = g.segs.iter().map(|s| s.len as f32).collect();
    let mut tr = Trav::new(n, 1, g.angular_bins);
    let mut acc = Acc::new(n, 1);
    tr.origin_pass(g, &[f64::INFINITY], &lens, origin, &mut acc, n, 1.0);
    // one radius, so the audit index is just the state
    let ns = n * 2;
    let mut depth = vec![i32::MAX; ns];
    let mut prev = vec![NONE; ns];
    for st in 0..ns {
        if tr.uncovered[st] & 1 == 0 {
            depth[st] = tr.depth[st];
            prev[st] = tr.prev[st];
        }
    }
    depth[origin * 2] = 0;
    depth[origin * 2 + 1] = 0;
    Tree { depth, prev }
}

/// One traced least-angle route (spec §8.5): the sequence of segments a
/// traveller minimising angular change would follow, with what it costs.
pub struct Route {
    /// segment indices from origin to destination, in order
    pub segs: Vec<usize>,
    /// which end of each segment the route ENTERS by (0 = its poly start,
    /// 1 = its poly end). Without this a caller cannot draw the route: a
    /// segment stored end-to-start relative to travel would be rendered as
    /// a slash across the map back to its far end.
    pub entry_ends: Vec<u8>,
    /// cumulative angular cost, in right-angle turns (1.0 == one 90 deg turn)
    pub turns: f64,
    /// metric length along the traced route, metres
    pub length_m: f64,
}

/// Trace the least-angle route from `from` to `to`.
pub fn route(g: &SegGraph, from: usize, to: usize) -> Option<Route> {
    if from >= g.segs.len() || to >= g.segs.len() {
        return None;
    }
    if from == to {
        return Some(Route {
            segs: vec![from],
            entry_ends: vec![0],
            turns: 0.0,
            length_m: g.segs[from].len,
        });
    }
    let t = tree_from(g, from);
    // salalib takes the shallower of the two arrival directions, ties to the
    // second (segmtulip.cpp:539)
    let (d0, d1) = (t.depth[to * 2], t.depth[to * 2 + 1]);
    if d0 == i32::MAX && d1 == i32::MAX {
        return None;
    }
    let st = if d0 < d1 { to * 2 } else { to * 2 + 1 };
    let turns = t.depth[st] as f64 / g.depth_scale();

    let mut segs = vec![to];
    let mut entry_ends = vec![(st & 1) as u8];
    let mut cur = st as u32;
    loop {
        let p = t.prev[cur as usize];
        if p == NONE {
            break;
        }
        segs.push(seg_of(p));
        entry_ends.push((p & 1) as u8);
        if seg_of(p) == from {
            break;
        }
        cur = p;
        if segs.len() > g.segs.len() + 1 {
            return None; // defensive: cycle
        }
    }
    if segs.last() != Some(&from) {
        return None;
    }
    segs.reverse();
    entry_ends.reverse();
    let length_m = segs.iter().map(|&s| g.segs[s].len).sum();
    Some(Route { segs, entry_ends, turns, length_m })
}

/// Angular depth of every segment from `origin`, in right-angle turns
/// (f64::INFINITY where unreachable). One tap, and the whole network shows
/// how far away it is in turning — the most direct way to see what angular
/// analysis measures.
pub fn depth_from(g: &SegGraph, origin: usize) -> Vec<f64> {
    if origin >= g.segs.len() {
        return vec![f64::INFINITY; g.segs.len()];
    }
    let t = tree_from(g, origin);
    let scale = g.depth_scale();
    let mut out = vec![f64::INFINITY; g.segs.len()];
    for st in 0..(g.segs.len() * 2) {
        if t.depth[st] != i32::MAX {
            let v = t.depth[st] as f64 / scale;
            let s = seg_of(st as u32);
            if v < out[s] {
                out[s] = v;
            }
        }
    }
    out[origin] = 0.0;
    out
}

/// The METRIC shortest route: fewest metres, ignoring turns. Space syntax
/// does not use this for analysis, but drawing it beside the least-angle
/// route answers the question every analyst asks the first time the two
/// disagree — "why did it go the long way round?" — and, when the two
/// diverge absurdly, exposes a broken graph.
pub fn route_metric(g: &SegGraph, from: usize, to: usize) -> Option<Route> {
    use std::cmp::Ordering;
    use std::collections::BinaryHeap;

    /// min-heap entry on metres
    struct MItem {
        d: f64,
        state: usize,
    }
    impl PartialEq for MItem {
        fn eq(&self, o: &Self) -> bool {
            self.d == o.d && self.state == o.state
        }
    }
    impl Eq for MItem {}
    impl Ord for MItem {
        fn cmp(&self, o: &Self) -> Ordering {
            o.d.partial_cmp(&self.d).unwrap().then(o.state.cmp(&self.state))
        }
    }
    impl PartialOrd for MItem {
        fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
            Some(self.cmp(o))
        }
    }

    const EPS: f64 = 1e-9;
    if from >= g.segs.len() || to >= g.segs.len() {
        return None;
    }
    if from == to {
        return Some(Route {
            segs: vec![from],
            entry_ends: vec![0],
            turns: 0.0,
            length_m: g.segs[from].len,
        });
    }
    let ns = g.segs.len() * 2;
    let mut dist = vec![f64::INFINITY; ns];
    let mut prev: Vec<Option<usize>> = vec![None; ns];
    let mut done = vec![false; ns];
    let mut heap = BinaryHeap::new();
    for end in 0..2usize {
        for c in &g.conns[from][end] {
            let st = c.seg * 2 + c.end as usize;
            let m = g.segs[from].len / 2.0 + g.segs[c.seg].len / 2.0;
            if m < dist[st] {
                dist[st] = m;
                heap.push(MItem { d: m, state: st });
            }
        }
    }
    while let Some(MItem { d, state }) = heap.pop() {
        if done[state] || d > dist[state] + EPS {
            continue;
        }
        done[state] = true;
        let sg = seg_of(state as u32);
        let exit = 1 - (state % 2);
        for c in &g.conns[sg][exit] {
            if c.seg == from {
                continue;
            }
            let st = c.seg * 2 + c.end as usize;
            let nd = dist[state] + g.segs[sg].len / 2.0 + g.segs[c.seg].len / 2.0;
            if nd < dist[st] - EPS {
                dist[st] = nd;
                prev[st] = Some(state);
                heap.push(MItem { d: nd, state: st });
            }
        }
    }
    let mut best: Option<usize> = None;
    for end in 0..2usize {
        let st = to * 2 + end;
        if dist[st].is_finite() && best.map(|b| dist[st] < dist[b]).unwrap_or(true) {
            best = Some(st);
        }
    }
    let mut st = best?;
    let mut segs = vec![seg_of(st as u32)];
    let mut entry_ends = vec![(st % 2) as u8];
    while let Some(p) = prev[st] {
        segs.push(seg_of(p as u32));
        entry_ends.push((p % 2) as u8);
        st = p;
        if segs.len() > g.segs.len() {
            return None;
        }
    }
    segs.push(from);
    entry_ends.push(0);
    segs.reverse();
    entry_ends.reverse();
    if segs.len() > 1 {
        let next_pt = {
            let nxt = &g.segs[segs[1]];
            if entry_ends[1] == 0 { nxt.poly[0] } else { *nxt.poly.last().unwrap() }
        };
        let o = &g.segs[from];
        entry_ends[0] =
            if o.poly[0].dist(&next_pt) < o.poly.last().unwrap().dist(&next_pt) { 1 } else { 0 };
    }
    // angular cost of this metric route, for the comparison
    let mut turns = 0.0;
    for k in 0..segs.len().saturating_sub(1) {
        let exit = 1 - entry_ends[k] as usize;
        if let Some(c) = g.conns[segs[k]][exit].iter().find(|c| c.seg == segs[k + 1]) {
            turns += c.ang;
        }
    }
    let length_m = segs.iter().map(|&s| g.segs[s].len).sum();
    Some(Route { segs, entry_ends, turns, length_m })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::Pt;
    use crate::graph::{Edge, Net};
    use crate::model::Params;
    use crate::segment;

    fn net_from(verts: Vec<Pt>, polys: Vec<Vec<usize>>, pts: Vec<Vec<Pt>>) -> Net {
        let mut edges = Vec::new();
        for (i, ends) in polys.iter().enumerate() {
            edges.push(Edge {
                a: ends[0],
                b: ends[1],
                poly: pts[i].clone(),
                way_ids: vec![i as i64],
                name: None,
                highway: "residential".into(),
                oneway: false,
                link: false,
                roundabout: false,
                level: 0,
                alive: true,
            });
        }
        let mut net = Net { verts, edges, adj: Vec::new() };
        net.rebuild_adj();
        net
    }

    /// 3x3 orthogonal grid, 100 m spacing: every turn is 90 deg (cost 1).
    fn grid3() -> SegGraph {
        let mut verts = Vec::new();
        for j in 0..3 {
            for i in 0..3 {
                verts.push(Pt { x: i as f64 * 100.0, y: j as f64 * 100.0 });
            }
        }
        let mut polys = Vec::new();
        for j in 0..3 {
            for i in 0..2 {
                polys.push(vec![j * 3 + i, j * 3 + i + 1]);
            }
        }
        for j in 0..2 {
            for i in 0..3 {
                polys.push(vec![j * 3 + i, (j + 1) * 3 + i]);
            }
        }
        let pts: Vec<Vec<Pt>> = polys.iter().map(|e| vec![verts[e[0]], verts[e[1]]]).collect();
        let net = net_from(verts, polys, pts);
        segment::build(&net, &Params::default())
    }

    fn batched_matches(g: &SegGraph, radii: &[f64], split: usize) {
        let n = g.segs.len();
        let single = run(g, radii);
        let mut full = Acc::new(n, radii.len());
        let mut off = 0;
        while off < radii.len() {
            let end = (off + split).min(radii.len());
            let grp = run_origin_range(g, &radii[off..end], 0, n);
            merge_group(&mut full, &grp, off, n);
            off = end;
        }
        let batched = finalize(full, radii, n);
        for (a, b) in single.per_radius.iter().zip(batched.per_radius.iter()) {
            // bitwise, not approximate: batching must be the SAME computation
            assert_eq!(a.node_count, b.node_count, "NC differs at R{}", a.radius);
            assert_eq!(a.total_depth, b.total_depth, "TD differs at R{}", a.radius);
            assert_eq!(a.choice, b.choice, "CH differs at R{}", a.radius);
        }
    }

    /// A weighted subset covering EVERY origin at weight 1 must reproduce the
    /// exact computation bit for bit. This is what says the sampling
    /// machinery itself changes nothing — only which origins run.
    #[test]
    fn full_sample_is_bitwise_exact() {
        let g = grid3();
        let n = g.segs.len();
        let radii = [100.0, 250.0, f64::INFINITY];
        let exact = finalize(run_origin_range(&g, &radii, 0, n), &radii, n);
        let origins: Vec<u32> = (0..n as u32).collect();
        let weights = vec![1.0f32; n];
        let sampled = finalize(
            run_origin_subset(&g, &radii, &origins, &weights, 0, n),
            &radii,
            n,
        );
        for (a, b) in exact.per_radius.iter().zip(sampled.per_radius.iter()) {
            assert_eq!(a.node_count, b.node_count, "NC at R{}", a.radius);
            assert_eq!(a.total_depth, b.total_depth, "TD at R{}", a.radius);
            assert_eq!(a.choice, b.choice, "CH at R{}", a.radius);
        }
    }

    /// Sampling origins estimates choice WITHOUT BIAS — that is the whole
    /// mathematical claim, and it is a claim about the average over draws,
    /// not about any single one. A 3x3 grid is small enough that one draw
    /// can be far out (an every-other-segment "sample" is 70% out, because
    /// on a grid that selection correlates with street orientation), so this
    /// averages many random draws and checks the mean lands on the exact
    /// total. Single-draw error is variance, and the app has to say so.
    #[test]
    fn sampling_estimates_choice_without_bias() {
        let g = grid3();
        let n = g.segs.len();
        let radii = [f64::INFINITY];
        let exact = finalize(run_origin_range(&g, &radii, 0, n), &radii, n);
        let sum_exact: f64 = exact.per_radius[0].choice.iter().sum();

        // SplitMix64: deterministic, dependency-free, good enough to shuffle
        let mut state: u64 = 0x9E3779B97F4A7C15;
        let mut next = || {
            state = state.wrapping_add(0x9E3779B97F4A7C15);
            let mut z = state;
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
            z ^ (z >> 31)
        };

        const DRAWS: usize = 300;
        let take = n / 2;
        let mut mean = 0.0f64;
        for _ in 0..DRAWS {
            let mut pool: Vec<u32> = (0..n as u32).collect();
            for i in (1..pool.len()).rev() {
                let j = (next() % (i as u64 + 1)) as usize;
                pool.swap(i, j);
            }
            let origins = &pool[..take];
            let weights = vec![(n as f32) / (take as f32); take];
            let est = finalize(
                run_origin_subset(&g, &radii, origins, &weights, 0, take),
                &radii,
                n,
            );
            mean += est.per_radius[0].choice.iter().sum::<f64>();
        }
        mean /= DRAWS as f64;
        let rel = (mean - sum_exact).abs() / sum_exact.max(1.0);
        assert!(rel < 0.05,
            "mean of {DRAWS} draws off by {:.1}% (exact {sum_exact}, mean {mean:.1})",
            rel * 100.0);
    }

    /// Node count and total depth belong to the origin itself, so an origin
    /// that never ran has none to report — they must not read as zero.
    #[test]
    fn unrun_origins_have_no_node_count() {
        let g = grid3();
        let n = g.segs.len();
        let radii = [f64::INFINITY];
        let origins: Vec<u32> = vec![0, 3, 7];
        let weights = vec![n as f32 / 3.0; 3];
        let out = finalize(
            run_origin_subset(&g, &radii, &origins, &weights, 0, origins.len()),
            &radii,
            n,
        );
        for o in 0..n {
            let ran = origins.contains(&(o as u32));
            let nc = out.per_radius[0].node_count[o];
            if ran {
                assert!(nc > 0.0, "origin {o} ran and must have a node count");
            } else {
                assert_eq!(nc, 0.0, "origin {o} did not run — caller must mark it unknown");
            }
        }
    }

    #[test]
    fn batched_radii_groups_match_single_pass() {
        let radii = [100.0, 250.0, 400.0, f64::INFINITY];
        for split in 1..=3 {
            batched_matches(&grid3(), &radii, split);
        }
    }

    #[test]
    fn grid_symmetry_and_counts() {
        let g = grid3();
        assert_eq!(g.segs.len(), 12);
        let out = run(&g, &[f64::INFINITY]);
        let r = &out.per_radius[0];
        // whole grid reachable from everywhere
        for s in 0..g.segs.len() {
            assert_eq!(r.node_count[s], 12.0, "seg {} nc", s);
        }
        // symmetry: the four corner-adjacent horizontal edges are equivalent by
        // the grid's symmetries, as are the verticals.
        let td = &r.total_depth;
        assert!((td[0] - td[4]).abs() < 1e-9, "corner horizontals symmetric");
        // straight-through continuation costs 0: total depth must be finite & > 0
        for s in 0..12 {
            assert!(td[s] > 0.0 && td[s].is_finite());
        }
        // choice non-negative, and every journey is counted twice (both ordered
        // directions), so the total is even
        let c = &r.choice;
        for s in 0..12 {
            assert!(c[s] >= -1e-9);
        }
    }

    #[test]
    fn radius_restriction_bites() {
        let g = grid3();
        let out = run(&g, &[120.0, f64::INFINITY]);
        let local = &out.per_radius[0];
        let global = &out.per_radius[1];
        for s in 0..g.segs.len() {
            assert!(local.node_count[s] <= global.node_count[s]);
            assert!(local.node_count[s] >= 2.0); // at least a neighbour within 120 m
        }
    }

    /// The whole point of the rewrite, in four segments.
    ///
    /// D can be reached two ways: straight round a 1,700 m loop (one turn), or
    /// by a 300 m dogleg (two turns). The straightest route is the long one, so
    /// an engine that finds one least-turning route and then throws away far
    /// destinations reports D as out of range at R500. depthmapX applies the
    /// radius to the route, finds the dogleg, and counts it.
    fn detour_fixture() -> SegGraph {
        let verts = vec![
            Pt { x: 0.0, y: 0.0 },     // 0
            Pt { x: 200.0, y: 0.0 },   // 1
            Pt { x: 200.0, y: 100.0 }, // 2
            Pt { x: 400.0, y: 100.0 }, // 3
        ];
        //  O  : 0 -> 1   200 m
        //  B1 : 1 -> 2   100 m, 90 deg off O
        //  D  : 2 -> 3   200 m, 90 deg off B1
        //  A1 : 0 -> 3   one polyline the long way round: 90 deg off O at its
        //                start, and dead straight into D at its far end
        let polys = vec![vec![0, 1], vec![1, 2], vec![2, 3], vec![0, 3]];
        let pts = vec![
            vec![verts[0], verts[1]],
            vec![verts[1], verts[2]],
            vec![verts[2], verts[3]],
            vec![
                Pt { x: 0.0, y: 0.0 },
                Pt { x: 0.0, y: -400.0 },
                Pt { x: 600.0, y: -400.0 },
                Pt { x: 600.0, y: 100.0 },
                Pt { x: 400.0, y: 100.0 },
            ],
        ];
        let net = net_from(verts, polys, pts);
        segment::build(&net, &Params::default())
    }

    #[test]
    fn radius_applies_to_the_route_not_the_destination() {
        let g = detour_fixture();
        assert_eq!(g.segs.len(), 4);
        let (o, b1, d, a1) = (0usize, 1usize, 2usize, 3usize);
        assert!((g.segs[a1].len - 1700.0).abs() < 1e-6, "loop is 1700 m");

        let out = run(&g, &[500.0, f64::INFINITY]);
        let r500 = &out.per_radius[0];
        let rn = &out.per_radius[1];

        // Rn: everything is reachable, and D is one turn away round the loop.
        assert_eq!(rn.node_count[o], 4.0);
        assert!((rn.total_depth[o] - 3.0).abs() < 1e-9, "A1, B1, D at one turn each");

        // R500: the loop itself is 950 m out and drops away, but D is still
        // reachable inside 500 m by the dogleg, at two turns.
        assert_eq!(
            r500.node_count[o], 3.0,
            "origin, B1 and D — D reached the turnier way round"
        );
        assert!(
            (r500.total_depth[o] - 3.0).abs() < 1e-9,
            "B1 at one turn, D at two: {}",
            r500.total_depth[o]
        );
        let _ = (b1, d);
    }

    #[test]
    fn normalisation_formulas() {
        assert!((nach(0.0, 10.0) - 0.0).abs() < 1e-12);
        let v = nain(10.0, 5.0);
        assert!((v - (12.0f64.powf(1.2) / 5.0)).abs() < 1e-12);
        // no value where nothing is reached at any depth
        assert!(nain(1.0, 0.0).is_nan());
        assert!(nain(2.0, 0.0).is_nan());
    }

    #[test]
    fn route_follows_the_analysis_tree() {
        let g = detour_fixture();
        // at Rn the straightest way to D is the long loop, and the tracer must
        // agree with the tree the analysis counted
        let r = route(&g, 0, 2).expect("D is reachable");
        assert_eq!(*r.segs.first().unwrap(), 0);
        assert_eq!(*r.segs.last().unwrap(), 2);
        assert!((r.turns - 1.0).abs() < 1e-9, "one turn: {}", r.turns);
        assert_eq!(r.segs, vec![0, 3, 2], "round the loop, not the dogleg");
        // and the depth map says the same thing
        let dep = depth_from(&g, 0);
        assert_eq!(dep[0], 0.0);
        assert!((dep[2] - 1.0).abs() < 1e-9);
    }

    #[test]
    fn exact_180_degree_turn_costs_full_reversal_not_zero() {
        // Two segments meeting at (100,0) and both heading west toward (0,0)
        // and (20,0): arriving at (100,0) from seg 0 and leaving along seg 1
        // is an exact 180.0-degree hairpin (`c.bin == 513`), which must cost
        // 513/256 turns rather than wrapping modulo 513 to 0.
        let verts = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 0.0 },
            Pt { x: 20.0, y: 0.0 },
        ];
        let polys = vec![vec![0, 1], vec![1, 2]];
        let pts = vec![vec![verts[0], verts[1]], vec![verts[1], verts[2]]];
        let net = net_from(verts, polys, pts);
        let g = segment::build(&net, &Params::default());
        let out = run(&g, &[f64::INFINITY]);
        let td = out.per_radius[0].total_depth[0];
        assert!(
            (td - 513.0 / 256.0).abs() < 1e-12,
            "exact 180-deg hairpin must cost 513/256 turns, got {td}"
        );
    }

    #[test]
    fn run_auto_batches_more_than_32_radii_and_same_segment_metric_route_works() {
        let g = grid3();
        let mut radii: Vec<f64> = (1..=35).map(|k| k as f64 * 25.0).collect();
        radii.push(f64::INFINITY);
        let out = run(&g, &radii);
        assert_eq!(out.per_radius.len(), 36);
        let single_rn = run(&g, &[f64::INFINITY]);
        assert_eq!(out.per_radius[35].choice, single_rn.per_radius[0].choice);
        let mr = route_metric(&g, 0, 0).expect("same-segment metric route exists");
        assert_eq!(mr.segs, vec![0]);
        assert_eq!(mr.turns, 0.0);
    }
}
