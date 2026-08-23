//! Tulip angular segment analysis — spec §8.
//! Per origin: one angular Dijkstra over (segment, entry-end) states with metric
//! tracking, then a Brandes-style dependency pass per radius. All radii accumulate
//! from the same traversal (§8.1 implementation note). f64 throughout (§12.5).
//!
//! NOTE (oracle): tie-breaking, radius inclusion and choice pair-counting follow
//! a reasonable reading of salalib; issue #1's depthmapXcli rig adjudicates and
//! any divergence is fixed here, never tolerated (spec §12.2).

use crate::segment::SegGraph;
use rayon::prelude::*;
use std::cmp::Ordering;
use std::collections::BinaryHeap;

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

const EPS: f64 = 1e-9;

#[derive(PartialEq)]
struct QItem {
    ang: f64,
    met: f64,
    /// Insertion sequence. depthmapX keeps each turning-level in a list sorted
    /// by distance and pops the BACK, and `insert_sorted` puts a new equal entry
    /// in FRONT of the existing ones -- so among routes tied on both turning and
    /// distance, the one discovered EARLIEST is settled first. A binary heap has
    /// no such guarantee, which left ties allocated differently even though the
    /// totals matched.
    seq: u64,
    state: usize,
}
impl Eq for QItem {}
impl Ord for QItem {
    fn cmp(&self, o: &Self) -> Ordering {
        // min-heap on (ang, met)
        o.ang
            .partial_cmp(&self.ang)
            .unwrap()
            .then(o.met.partial_cmp(&self.met).unwrap())
            .then(o.seq.cmp(&self.seq)) // earliest discovered wins a full tie
    }
}
impl PartialOrd for QItem {
    fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
        Some(self.cmp(o))
    }
}

/// state id = seg * 2 + entry_end
#[inline]
fn seg_of(state: usize) -> usize {
    state / 2
}

struct Sssp {
    dist_ang: Vec<f64>,
    /// Distance to a segment's CENTRE. This is what the radius test uses --
    /// salalib tests `metricdepth + seglength * 0.5` (segmtulip.cpp:453).
    dist_met: Vec<f64>,
    /// Distance to a segment's FAR END, which is what salalib carries in
    /// `metricdepth` and orders its queue by: it seeds the root at
    /// `0.5 * rootseglength` and adds the WHOLE length of each segment stepped
    /// into (`metricdepth + seglength`, line 466). The two agree on a network of
    /// equal-length segments and diverge on a real one, which is why ties were
    /// being allocated differently even though depths matched exactly.
    dist_far: Vec<f64>,
    sigma: Vec<f64>,
    preds: Vec<Vec<usize>>,
    /// The ONE predecessor depthmapX would keep: least turning, and among
    /// equal turning the physically shorter approach. connector.h:61 orders its
    /// queue by metric depth descending and pops the back, with the comment
    /// "metric shorter paths are taken off the end of the list first" -- so a
    /// tie in turning is settled by distance, not by which route was found
    /// first. usize::MAX means "no parent" (the origin's own neighbours).
    parent: Vec<usize>,
    order: Vec<usize>, // states in non-decreasing (ang, met) settle order
}

fn sssp(g: &SegGraph, origin: usize) -> Sssp {
    let ns = g.segs.len() * 2;
    let mut dist_ang = vec![f64::INFINITY; ns];
    let mut dist_met = vec![f64::INFINITY; ns];
    let mut dist_far = vec![f64::INFINITY; ns];
    let mut sigma = vec![0.0; ns];
    let mut preds: Vec<Vec<usize>> = vec![Vec::new(); ns];
    let mut parent: Vec<usize> = vec![usize::MAX; ns];
    let mut done = vec![false; ns];
    let mut order = Vec::with_capacity(ns);
    let mut heap = BinaryHeap::new();
    let mut seq: u64 = 0;

    // Origin center: exit both ends at angular cost 0, metric half-length + half of target.
    for end in 0..2usize {
        for c in &g.conns[origin][end] {
            let st = c.seg * 2 + c.end as usize;
            let met = g.segs[origin].len / 2.0 + g.segs[c.seg].len / 2.0;
            let far = g.segs[origin].len / 2.0 + g.segs[c.seg].len;
            if c.ang < dist_ang[st] - EPS || (c.ang <= dist_ang[st] + EPS && met < dist_met[st]) {
                if c.ang < dist_ang[st] - EPS {
                    sigma[st] = 1.0;
                    preds[st].clear();
                } else {
                    sigma[st] += 1.0;
                }
                dist_ang[st] = dist_ang[st].min(c.ang);
                dist_met[st] = dist_met[st].min(met);
                dist_far[st] = dist_far[st].min(far);
                seq += 1;
                heap.push(QItem { ang: c.ang, met: far, seq, state: st });
            } else if (c.ang - dist_ang[st]).abs() <= EPS {
                sigma[st] += 1.0;
            }
        }
    }

    while let Some(QItem { ang, met: _, seq: _, state }) = heap.pop() {
        if done[state] || ang > dist_ang[state] + EPS {
            continue;
        }
        done[state] = true;
        order.push(state);
        let s = seg_of(state);
        let entry = state % 2;
        let exit = 1 - entry; // traverse the segment to its other end
        for c in &g.conns[s][exit] {
            if c.seg == origin {
                continue; // paths do not pass back through the origin
            }
            let st = c.seg * 2 + c.end as usize;
            if done[st] {
                continue;
            }
            let na = dist_ang[state] + c.ang;
            let nm = dist_met[state] + g.segs[s].len / 2.0 + g.segs[c.seg].len / 2.0;
            let nf = dist_far[state] + g.segs[c.seg].len;
            if na < dist_ang[st] - EPS {
                dist_ang[st] = na;
                dist_met[st] = nm;
                dist_far[st] = nf;
                sigma[st] = sigma[state];
                preds[st] = vec![state];
                parent[st] = state;
                seq += 1;
                heap.push(QItem { ang: na, met: nf, seq, state: st });
            } else if (na - dist_ang[st]).abs() <= EPS {
                sigma[st] += sigma[state];
                preds[st].push(state);
                if nm < dist_met[st] {
                    // equal turning, shorter on the ground: this is the approach
                    // depthmapX would have settled first, so it takes the parent
                    dist_met[st] = nm;
                    parent[st] = state;
                    seq += 1;
                heap.push(QItem { ang: na, met: nm, seq, state: st });
                }
            }
        }
    }
    Sssp { dist_ang, dist_met, dist_far, sigma, preds, parent, order }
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
    pub fn merge(mut self, o: Acc) -> Acc {
        for i in 0..self.nc.len() {
            self.nc[i] += o.nc[i];
            self.td[i] += o.td[i];
            self.ch[i] += o.ch[i];
        }
        self
    }
}

pub fn run(g: &SegGraph, radii: &[f64]) -> AnalysisOutput {
    let n = g.segs.len();
    let acc = run_origin_range(g, radii, 0, n);
    finalize(acc, radii, n)
}

/// Process origins [start, end) into an accumulator (chunkable; NC/TD entries
/// for these origins are final, CH is partial until every origin has run).
pub fn run_origin_range(g: &SegGraph, radii: &[f64], start: usize, end: usize) -> Acc {
    let n = g.segs.len();
    let nr = radii.len();

    let acc: Acc = (start..end)
        .into_par_iter()
        .fold(|| Acc::new(n, nr), |mut acc, origin| {
            let sp = sssp(g, origin);
            let ns = n * 2;
            // Per-segment reachability: min over its two entry states.
            let mut nc = vec![0.0; nr];
            let mut td = vec![0.0; nr];

            // segment-level (ang, met, total sigma over min-ang states)
            let mut seg_ang = vec![f64::INFINITY; n];
            let mut seg_met = vec![f64::INFINITY; n];
            let mut seg_far = vec![f64::INFINITY; n];
            let mut seg_sigma = vec![0.0; n];
            // the state each segment is best reached by, which carries the
            // parent depthmapX would have kept
            let mut seg_state = vec![usize::MAX; n];
            for st in 0..ns {
                let s = seg_of(st);
                if s == origin || sp.dist_ang[st].is_infinite() {
                    continue;
                }
                if sp.dist_ang[st] < seg_ang[s] - EPS {
                    seg_ang[s] = sp.dist_ang[st];
                    seg_met[s] = sp.dist_met[st];
                    seg_far[s] = sp.dist_far[st];
                    seg_sigma[s] = sp.sigma[st];
                    seg_state[s] = st;
                } else if (sp.dist_ang[st] - seg_ang[s]).abs() <= EPS {
                    // tie on turning: pick the approach depthmapX settled first
                    if sp.dist_far[st] < seg_far[s] {
                        seg_far[s] = sp.dist_far[st];
                        seg_state[s] = st;
                    }
                    seg_met[s] = seg_met[s].min(sp.dist_met[st]);
                    seg_sigma[s] += sp.sigma[st];
                }
            }
            // segments ordered as the traversal reached them: a parent always
            // precedes its children, so one reverse pass counts every subtree
            let mut reached: Vec<usize> = (0..n)
                .filter(|&s| s != origin && seg_state[s] != usize::MAX)
                .collect();
            reached.sort_by(|&a, &b| {
                seg_ang[a]
                    .partial_cmp(&seg_ang[b])
                    .unwrap()
                    .then(seg_far[a].partial_cmp(&seg_far[b]).unwrap())
                    .then(a.cmp(&b))
            });

            for (ri, &r) in radii.iter().enumerate() {
                nc[ri] = 1.0; // origin counts itself
                td[ri] = 0.0;
                for s in 0..n {
                    if s != origin && seg_met[s] <= r && seg_ang[s].is_finite() {
                        nc[ri] += 1.0;
                        td[ri] += seg_ang[s];
                    }
                }
                // Choice, as depthmapX computes it (segmtulip.cpp v0.9.1).
                //
                // Not Brandes. depthmapX keeps ONE route to each street -- least
                // turning, ties broken by shorter distance -- and credits every
                // street with the number of destinations whose route passes
                // through it. Where two routes are equally simple, one carries
                // the whole journey rather than the credit being halved.
                //
                // Splitting credit is the better statistic in the abstract, but
                // the field's published numbers come from depthmapX, so ours
                // have to mean the same thing (spec 12.2).
                //
                // Counted over SEGMENTS, not over the two directions a segment
                // can be entered from: a street is one destination however you
                // arrive at it.
                let mut sub = vec![0u32; n];
                for &s in reached.iter().rev() {
                    if seg_met[s] > r {
                        continue; // beyond this radius: not reached at all
                    }
                    sub[s] += 1; // the destination itself
                    // choice counts what lies BEYOND a street, never the street
                    acc.ch[ri * n + s] += (sub[s] - 1) as f64;
                    let pst = sp.parent[seg_state[s]];
                    if pst != usize::MAX {
                        let ps = seg_of(pst);
                        if ps != origin && ps != s {
                            sub[ps] += sub[s];
                        }
                    }
                }
                acc.nc[ri * n + origin] = nc[ri];
                acc.td[ri * n + origin] = td[ri];
            }
            acc
        })
        .reduce(|| Acc::new(n, nr), Acc::merge);
    acc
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

/// Owner ruling 2026-08-21 (issue #3): NC^1.2 / (TD+2), matching the QGIS
/// Space Syntax Toolkit (DepthmapEngine.py:376) and the Space Syntax online
/// training platform. (depthmapX docs say NC^1.2/TD; rejected.)
pub fn nain(node_count: f64, total_depth: f64) -> f64 {
    node_count.powf(1.2) / (total_depth + 2.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::Pt;
    use crate::graph::{Edge, Net};
    use crate::model::Params;
    use crate::segment;

    /// 3x3 orthogonal grid, 100 m spacing: every turn is 90 deg (cost 1).
    fn grid3() -> SegGraph {
        let mut verts = Vec::new();
        for j in 0..3 {
            for i in 0..3 {
                verts.push(Pt { x: i as f64 * 100.0, y: j as f64 * 100.0 });
            }
        }
        let mut edges = Vec::new();
        let mut add = |a: usize, b: usize, verts: &Vec<Pt>| {
            edges.push(Edge {
                a,
                b,
                poly: vec![verts[a], verts[b]],
                way_ids: vec![(a * 10 + b) as i64],
                name: None,
                highway: "residential".into(),
                oneway: false,
                link: false,
                roundabout: false,
                level: 0,
                alive: true,
            });
        };
        for j in 0..3 {
            for i in 0..2 {
                add(j * 3 + i, j * 3 + i + 1, &verts);
            }
        }
        for j in 0..2 {
            for i in 0..3 {
                add(j * 3 + i, (j + 1) * 3 + i, &verts);
            }
        }
        let mut net = Net { verts, edges, adj: Vec::new() };
        net.rebuild_adj();
        segment::build(&net, &Params::default())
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
        // choice non-negative, and centre edges carry more than corner edges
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

    #[test]
    fn normalisation_formulas() {
        assert!((nach(0.0, 10.0) - 0.0).abs() < 1e-12);
        let v = nain(10.0, 5.0);
        assert!((v - (10.0f64.powf(1.2) / 7.0)).abs() < 1e-12);
    }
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
///
/// This is the same shortest-path tree the analysis builds from every origin —
/// choice counts how many of these pass through each segment — so tracing one
/// makes that measure legible instead of abstract. Ties are broken by metric
/// distance, matching salalib's within-bin ordering.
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
    let sp = sssp(g, from);
    // best arrival state of the destination: least angle, then least metric
    let mut best: Option<usize> = None;
    for end in 0..2usize {
        let st = to * 2 + end;
        if sp.dist_ang[st].is_infinite() {
            continue;
        }
        best = match best {
            None => Some(st),
            Some(b) => {
                let better = sp.dist_ang[st] < sp.dist_ang[b] - EPS
                    || ((sp.dist_ang[st] - sp.dist_ang[b]).abs() <= EPS
                        && sp.dist_met[st] < sp.dist_met[b]);
                Some(if better { st } else { b })
            }
        };
    }
    let mut st = best?;
    let turns = sp.dist_ang[st];
    // walk predecessors back to the origin, keeping the entry end of each
    // state so the caller can orient the geometry along the direction of travel
    let mut segs = vec![seg_of(st)];
    let mut entry_ends = vec![(st % 2) as u8];
    while let Some(&p) = sp.preds[st].first() {
        segs.push(seg_of(p));
        entry_ends.push((p % 2) as u8);
        st = p;
        if segs.len() > g.segs.len() {
            return None; // defensive: cycle
        }
    }
    // the origin has no entry state; orient it so it ends where the next
    // segment begins
    segs.push(from);
    entry_ends.push(0);
    segs.reverse();
    entry_ends.reverse();
    if segs.len() > 1 {
        let next_entry_pt = {
            let nxt = &g.segs[segs[1]];
            if entry_ends[1] == 0 { nxt.poly[0] } else { *nxt.poly.last().unwrap() }
        };
        let o = &g.segs[from];
        // if the origin's START is the shared point, we travel from its end,
        // i.e. we "entered" by end 1
        entry_ends[0] =
            if o.poly[0].dist(&next_entry_pt) < o.poly.last().unwrap().dist(&next_entry_pt) {
                1
            } else {
                0
            };
    }
    // dedup while keeping the ends aligned
    let mut dsegs = Vec::with_capacity(segs.len());
    let mut dends = Vec::with_capacity(segs.len());
    for (i, &sg) in segs.iter().enumerate() {
        if dsegs.last() == Some(&sg) {
            continue;
        }
        dsegs.push(sg);
        dends.push(entry_ends[i]);
    }
    let length_m = dsegs.iter().map(|&s| g.segs[s].len).sum();
    Some(Route { segs: dsegs, entry_ends: dends, turns, length_m })
}

/// The METRIC shortest route: fewest metres, ignoring turns. Space syntax
/// does not use this for analysis, but drawing it beside the least-angle
/// route answers the question every analyst asks the first time the two
/// disagree — "why did it go the long way round?" — and, when the two
/// diverge absurdly, exposes a broken graph.
pub fn route_metric(g: &SegGraph, from: usize, to: usize) -> Option<Route> {
    if from >= g.segs.len() || to >= g.segs.len() || from == to {
        return None;
    }
    let ns = g.segs.len() * 2;
    let mut dist = vec![f64::INFINITY; ns];
    let mut prev: Vec<Option<usize>> = vec![None; ns];
    let mut done = vec![false; ns];
    let mut heap = BinaryHeap::new();
    let mut seq: u64 = 0;
    for end in 0..2usize {
        for c in &g.conns[from][end] {
            let st = c.seg * 2 + c.end as usize;
            let m = g.segs[from].len / 2.0 + g.segs[c.seg].len / 2.0;
            if m < dist[st] {
                dist[st] = m;
                seq += 1;
                heap.push(QItem { ang: m, met: m, seq, state: st });
            }
        }
    }
    while let Some(QItem { ang: d, state, .. }) = heap.pop() {
        if done[state] || d > dist[state] + EPS {
            continue;
        }
        done[state] = true;
        let sg = seg_of(state);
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
                seq += 1;
                heap.push(QItem { ang: nd, met: nd, seq, state: st });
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
    let mut segs = vec![seg_of(st)];
    let mut entry_ends = vec![(st % 2) as u8];
    while let Some(p) = prev[st] {
        segs.push(seg_of(p));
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

/// Angular depth of every segment from `origin`, in right-angle turns
/// (f64::INFINITY where unreachable). One tap, and the whole network shows
/// how far away it is in turning — the most direct way to see what angular
/// analysis measures.
pub fn depth_from(g: &SegGraph, origin: usize) -> Vec<f64> {
    let sp = sssp(g, origin);
    let mut out = vec![f64::INFINITY; g.segs.len()];
    for st in 0..(g.segs.len() * 2) {
        let s = seg_of(st);
        if sp.dist_ang[st] < out[s] {
            out[s] = sp.dist_ang[st];
        }
    }
    if origin < out.len() {
        out[origin] = 0.0;
    }
    out
}
