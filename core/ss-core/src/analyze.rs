//! Independent clean-room continuous-angle segment network analysis engine.
//!
//! SPDX-License-Identifier: MIT OR Apache-2.0
//!
//! Mathematical foundations (published literature):
//! - Least-angle shortest-path search: Dijkstra (1959) on directed segment-end
//!   states with continuous angular deflection costs in right-angle turn units
//!   `theta / 90` (Hillier & Iida 2005; Turner 2007), ordered lexicographically
//!   by `(angular_cost, metric_distance)` so every edge has strictly positive
//!   weight and ties are strictly invariant under segment relabelling.
//! - Route-bounded metric radii: paths are pruned whenever cumulative metric
//!   distance from the origin midpoint to a candidate segment's midpoint
//!   exceeds radius `r`. A state already settled at a smaller angular cost may
//!   be transit-reopened via Pareto metric dominance when a turnier but
//!   metrically shorter route arrives, allowing downstream streets inside `r`
//!   to remain reachable without corrupting the optimal arrival at the transit
//!   segment itself.
//! - Symmetric fractional betweenness (Choice): Brandes (2001) reverse-DAG
//!   accumulation over all tied shortest paths, counting strictly intermediate
//!   segments (endpoints excluded), unhalved over ordered origin-destination
//!   pairs.
//! - Normalised Angular Choice (NACH) and Normalised Angular Integration
//!   (NAIN): Hillier, Yang & Turner (2012), JOSS 3(2), Appendix 2.

use crate::segment::SegGraph;
use rayon::prelude::*;
use std::cmp::Ordering;
use std::collections::BinaryHeap;

#[derive(Clone, Debug)]
pub struct RadiusResult {
    /// Metric radius in metres; `f64::INFINITY` encodes global analysis (`Rn`).
    pub radius: f64,
    pub node_count: Vec<f64>,
    pub total_depth: Vec<f64>,
    pub choice: Vec<f64>,
}

pub struct AnalysisOutput {
    pub per_radius: Vec<RadiusResult>,
}

/// Default batch size ceiling kept for callers and chunk planners.
pub const MAX_RADII: usize = 32;

const NONE: u32 = u32::MAX;
/// Floating-point tie tolerance for equal angular cost in right-angle turns.
const TIE_EPS: f64 = 1e-9;
/// Metric dominance margin (metres) for Pareto transit re-opening and ties.
const METRIC_EPS: f64 = 1e-6;
/// Safety bound on Pareto metric re-openings per directed state.
const MAX_PARETO_REOPENS: u8 = 6;
/// Dyadic quantization scale (`2^20`) for per-origin Choice addends so parallel
/// and chunked sums are associative and bit-for-bit identical across thread
/// counts, radius batches, and checkpoint resumes up to `CH ~ 8.5e9`.
const CH_QUANT_SCALE: f64 = 1_048_576.0;
const CH_QUANT_INV: f64 = 1.0 / CH_QUANT_SCALE;

#[inline]
fn seg_of(state: u32) -> usize {
    (state >> 1) as usize
}

#[inline]
fn quantize_choice(v: f64) -> f64 {
    (v * CH_QUANT_SCALE).round() * CH_QUANT_INV
}

/// Priority-queue item for continuous-angle Dijkstra, ordered as a min-heap by
/// `(ang, metric, state)` with regular arrivals (`parent == NONE`) ahead of
/// Pareto transit candidates (`parent != NONE`).
/// Both `ang` and `metric` are finite and `>= 0.0`, so IEEE-754 `u64` bit
/// comparison matches numeric order in a single CPU compare instruction.
#[derive(Clone, Copy)]
struct HeapItem {
    ang_bits: u64,
    metric_bits: u64,
    state: u32,
    parent: u32,
}

impl HeapItem {
    #[inline]
    fn new(ang: f64, metric: f64, state: u32, parent: u32) -> Self {
        Self { ang_bits: ang.to_bits(), metric_bits: metric.to_bits(), state, parent }
    }
    #[inline]
    fn ang(self) -> f64 {
        f64::from_bits(self.ang_bits)
    }
    #[inline]
    fn metric(self) -> f64 {
        f64::from_bits(self.metric_bits)
    }
}

impl PartialEq for HeapItem {
    fn eq(&self, o: &Self) -> bool {
        self.ang_bits == o.ang_bits
            && self.metric_bits == o.metric_bits
            && self.state == o.state
            && self.parent == o.parent
    }
}

impl Eq for HeapItem {}

impl Ord for HeapItem {
    #[inline]
    fn cmp(&self, o: &Self) -> Ordering {
        o.ang_bits
            .cmp(&self.ang_bits)
            .then_with(|| o.metric_bits.cmp(&self.metric_bits))
            .then_with(|| o.state.cmp(&self.state))
            .then_with(|| self.parent.cmp(&o.parent))
    }
}

impl PartialOrd for HeapItem {
    #[inline]
    fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
        Some(self.cmp(o))
    }
}

/// Compact 16-byte heap item for unbounded (`Rn`) searches (4 per cache line).
#[derive(Clone, Copy)]
struct RnHeapItem {
    ang_bits: u64,
    metric_bits: u32,
    state: u32,
}

impl RnHeapItem {
    #[inline]
    fn new(ang: f64, metric: f64, state: u32) -> Self {
        Self { ang_bits: ang.to_bits(), metric_bits: (metric as f32).to_bits(), state }
    }
    #[inline]
    fn ang(self) -> f64 {
        f64::from_bits(self.ang_bits)
    }
}

impl PartialEq for RnHeapItem {
    fn eq(&self, o: &Self) -> bool {
        self.ang_bits == o.ang_bits
            && self.metric_bits == o.metric_bits
            && self.state == o.state
    }
}

impl Eq for RnHeapItem {}

impl Ord for RnHeapItem {
    #[inline]
    fn cmp(&self, o: &Self) -> Ordering {
        o.ang_bits
            .cmp(&self.ang_bits)
            .then_with(|| o.metric_bits.cmp(&self.metric_bits))
            .then_with(|| o.state.cmp(&self.state))
    }
}

impl PartialOrd for RnHeapItem {
    #[inline]
    fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
        Some(self.cmp(o))
    }
}

/// Cache-aligned per-state Dijkstra + Brandes fields (one 64-byte cache line).
#[derive(Clone, Copy)]
#[repr(C)]
struct NodeState {
    best_ang: f64,
    best_metric: f64,
    min_metric: f64,
    sigma: f64,
    delta: f64,
    end_weight: f64,
    pred_head: u32,
    settled: bool,
    reopens: u8,
}

impl NodeState {
    const INIT: Self = Self {
        best_ang: f64::INFINITY,
        best_metric: f64::INFINITY,
        min_metric: f64::INFINITY,
        sigma: 0.0,
        delta: 0.0,
        end_weight: 0.0,
        pred_head: NONE,
        settled: false,
        reopens: 0,
    };
}

/// Virtual DAG node allocated only when a finite-radius Pareto transit re-opens
/// an already-settled directed state at a strictly shorter metric distance.
#[derive(Clone, Copy)]
struct ParetoNode {
    seg: u32,
    pred: u32,
    sigma: f64,
    delta: f64,
}

/// Reusable per-worker scratch buffers. Memory is `O(N)` per worker regardless
/// of how many radii are requested; only visited states are reset between runs.
struct Scratch {
    ns: usize,
    states: Vec<NodeState>,
    pred_edges: Vec<(u32, u32)>,
    order: Vec<u32>,
    touched: Vec<u32>,
    reached_segs: Vec<u32>,
    seg_seen: Vec<bool>,
    pareto: Vec<ParetoNode>,
    heap: BinaryHeap<HeapItem>,
    rn_heap: BinaryHeap<RnHeapItem>,
}

impl Scratch {
    fn new(n: usize) -> Self {
        let ns = n * 2;
        Self {
            ns,
            states: vec![NodeState::INIT; ns],
            pred_edges: Vec::new(),
            order: Vec::new(),
            touched: Vec::new(),
            reached_segs: Vec::new(),
            seg_seen: vec![false; n],
            pareto: Vec::new(),
            heap: BinaryHeap::new(),
            rn_heap: BinaryHeap::new(),
        }
    }

    fn reset(&mut self) {
        for &st in &self.touched {
            self.states[st as usize] = NodeState::INIT;
        }
        for &sg in &self.reached_segs {
            self.seg_seen[sg as usize] = false;
        }
        self.touched.clear();
        self.reached_segs.clear();
        self.order.clear();
        self.pred_edges.clear();
        self.pareto.clear();
        self.heap.clear();
        self.rn_heap.clear();
    }

    #[inline]
    fn sigma_of(&self, node: u32) -> f64 {
        let idx = node as usize;
        if idx < self.ns {
            self.states[idx].sigma
        } else {
            self.pareto[idx - self.ns].sigma
        }
    }

    /// Fast path for global analysis (`Rn`, `r == INFINITY`): no metric cutoff,
    /// no Pareto transit re-opening, compact 16-byte heap entries.
    fn run_rn(
        &mut self,
        g: &SegGraph,
        lens: &[f64],
        seg_weights: Option<&[f64]>,
        origin: usize,
        ri: usize,
        acc: &mut Acc,
        n: usize,
        ch_w: f64,
    ) {
        let half_origin = 0.5 * lens[origin];
        for end in 0..2usize {
            let st = origin * 2 + end;
            self.touched.push(st as u32);
            let s = &mut self.states[st];
            s.best_ang = 0.0;
            s.best_metric = half_origin;
            s.settled = true;
            s.sigma = 1.0;
        }
        self.seg_seen[origin] = true;
        self.reached_segs.push(origin as u32);

        for end in 0..2usize {
            let st = origin * 2 + end;
            let exit = 1 - end;
            for c in &g.conns[origin][exit] {
                if c.seg == origin {
                    continue;
                }
                let next_ang = c.ang;
                let next_metric = half_origin + lens[c.seg];
                let nxt = c.seg * 2 + c.end as usize;
                let ns = &mut self.states[nxt];
                let prev_ang = ns.best_ang;
                let prev_metric = ns.best_metric;
                let ang_diff = next_ang - prev_ang;
                let strictly_better = ang_diff < -TIE_EPS
                    || (ang_diff.abs() <= TIE_EPS && next_metric + METRIC_EPS < prev_metric);
                let tied = ang_diff.abs() <= TIE_EPS
                    && (next_metric - prev_metric).abs() <= METRIC_EPS;
                if strictly_better {
                    if prev_ang.is_infinite() {
                        self.touched.push(nxt as u32);
                    }
                    ns.best_ang = next_ang;
                    ns.best_metric = next_metric;
                    ns.sigma = 1.0;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((st as u32, NONE));
                    ns.pred_head = edge_idx;
                    self.rn_heap.push(RnHeapItem::new(next_ang, next_metric, nxt as u32));
                } else if tied {
                    ns.sigma += 1.0;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((st as u32, ns.pred_head));
                    ns.pred_head = edge_idx;
                }
            }
        }

        while let Some(item) = self.rn_heap.pop() {
            let st = item.state as usize;
            let cur_state = self.states[st];
            if cur_state.settled {
                continue;
            }
            if item.ang() > cur_state.best_ang + TIE_EPS {
                continue;
            }
            self.states[st].settled = true;
            let sg = st >> 1;
            if !self.seg_seen[sg] {
                self.seg_seen[sg] = true;
                self.reached_segs.push(sg as u32);
            }
            self.order.push(item.state);

            let cur_ang = cur_state.best_ang;
            let cur_metric = cur_state.best_metric;
            let src_sigma = cur_state.sigma;
            let exit = 1 - (st & 1);
            for c in &g.conns[sg][exit] {
                if c.seg == origin {
                    continue;
                }
                let nxt = c.seg * 2 + c.end as usize;
                let ns = &mut self.states[nxt];
                if ns.settled {
                    continue;
                }
                let next_ang = cur_ang + c.ang;
                let next_metric = cur_metric + lens[c.seg];
                let prev_ang = ns.best_ang;
                let prev_metric = ns.best_metric;
                let ang_diff = next_ang - prev_ang;
                if ang_diff < -TIE_EPS
                    || (ang_diff.abs() <= TIE_EPS && next_metric + METRIC_EPS < prev_metric)
                {
                    if prev_ang.is_infinite() {
                        self.touched.push(nxt as u32);
                    }
                    ns.best_ang = next_ang;
                    ns.best_metric = next_metric;
                    ns.sigma = src_sigma;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((item.state, NONE));
                    ns.pred_head = edge_idx;
                    self.rn_heap.push(RnHeapItem::new(next_ang, next_metric, nxt as u32));
                } else if ang_diff.abs() <= TIE_EPS
                    && (next_metric - prev_metric).abs() <= METRIC_EPS
                {
                    ns.sigma += src_sigma;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((item.state, ns.pred_head));
                    ns.pred_head = edge_idx;
                }
            }
        }

        self.accumulate_brandes(origin, ri, acc, n, ch_w, seg_weights, false);
    }

    fn expand_finite(
        &mut self,
        g: &SegGraph,
        lens: &[f64],
        origin: usize,
        r: f64,
        st: usize,
        src_node: u32,
        cur_ang: f64,
        cur_metric: f64,
    ) {
        let sg = st >> 1;
        let exit = 1 - (st & 1);
        let src_sigma = self.sigma_of(src_node);

        for c in &g.conns[sg][exit] {
            if c.seg == origin {
                continue;
            }
            let seg_len = lens[c.seg];
            let to_mid = cur_metric + 0.5 * seg_len;
            if to_mid > r {
                continue;
            }
            let next_ang = cur_ang + c.ang;
            let next_metric = cur_metric + seg_len;
            let nxt = c.seg * 2 + c.end as usize;
            let ns = &mut self.states[nxt];

            if !ns.settled {
                let prev_ang = ns.best_ang;
                let prev_metric = ns.best_metric;
                let ang_diff = next_ang - prev_ang;
                let strictly_better = ang_diff < -TIE_EPS
                    || (ang_diff.abs() <= TIE_EPS && next_metric + METRIC_EPS < prev_metric);
                let tied = ang_diff.abs() <= TIE_EPS
                    && (next_metric - prev_metric).abs() <= METRIC_EPS;

                if strictly_better {
                    if prev_ang.is_infinite() {
                        self.touched.push(nxt as u32);
                    }
                    ns.best_ang = next_ang;
                    ns.best_metric = next_metric;
                    ns.sigma = src_sigma;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((src_node, NONE));
                    ns.pred_head = edge_idx;
                    self.heap.push(HeapItem::new(next_ang, next_metric, nxt as u32, NONE));
                } else if tied {
                    ns.sigma += src_sigma;
                    let edge_idx = self.pred_edges.len() as u32;
                    self.pred_edges.push((src_node, ns.pred_head));
                    ns.pred_head = edge_idx;
                } else if next_metric + METRIC_EPS < prev_metric {
                    self.heap.push(HeapItem::new(next_ang, next_metric, nxt as u32, src_node));
                }
            } else if next_metric + METRIC_EPS < ns.min_metric
                && ns.reopens < MAX_PARETO_REOPENS
            {
                self.heap.push(HeapItem::new(next_ang, next_metric, nxt as u32, src_node));
            }
        }
    }

    fn run_radius(
        &mut self,
        g: &SegGraph,
        lens: &[f64],
        seg_weights: Option<&[f64]>,
        origin: usize,
        r: f64,
        ri: usize,
        acc: &mut Acc,
        n: usize,
        ch_w: f64,
    ) {
        if r.is_infinite() {
            self.run_rn(g, lens, seg_weights, origin, ri, acc, n, ch_w);
            return;
        }

        let half_origin = 0.5 * lens[origin];
        for end in 0..2usize {
            let st = origin * 2 + end;
            self.touched.push(st as u32);
            let s = &mut self.states[st];
            s.best_ang = 0.0;
            s.best_metric = half_origin;
            s.min_metric = half_origin;
            s.settled = true;
            s.sigma = 1.0;
        }
        self.seg_seen[origin] = true;
        self.reached_segs.push(origin as u32);

        for end in 0..2usize {
            let st = origin * 2 + end;
            self.expand_finite(g, lens, origin, r, st, st as u32, 0.0, half_origin);
        }

        while let Some(item) = self.heap.pop() {
            let st = item.state as usize;
            if item.parent == NONE {
                let s = self.states[st];
                if s.settled {
                    continue;
                }
                if item.ang() > s.best_ang + TIE_EPS || item.metric() > s.best_metric + METRIC_EPS {
                    continue;
                }
                self.states[st].settled = true;
                self.states[st].min_metric = item.metric();
                let sg = st >> 1;
                if !self.seg_seen[sg] {
                    self.seg_seen[sg] = true;
                    self.reached_segs.push(sg as u32);
                }
                self.order.push(item.state);
                self.expand_finite(g, lens, origin, r, st, item.state, s.best_ang, item.metric());
            } else {
                let s = self.states[st];
                if !s.settled {
                    continue;
                }
                let m = item.metric();
                if m + METRIC_EPS >= s.min_metric || s.reopens >= MAX_PARETO_REOPENS {
                    continue;
                }
                self.states[st].min_metric = m;
                self.states[st].reopens += 1;
                let vid = (self.ns + self.pareto.len()) as u32;
                let p_sigma = self.sigma_of(item.parent);
                self.pareto.push(ParetoNode {
                    seg: (st >> 1) as u32,
                    pred: item.parent,
                    sigma: p_sigma,
                    delta: 0.0,
                });
                self.order.push(vid);
                self.expand_finite(g, lens, origin, r, st, vid, item.ang(), m);
            }
        }

        self.accumulate_brandes(origin, ri, acc, n, ch_w, seg_weights, !self.pareto.is_empty());
    }

    fn accumulate_brandes(
        &mut self,
        origin: usize,
        ri: usize,
        acc: &mut Acc,
        n: usize,
        ch_w: f64,
        seg_weights: Option<&[f64]>,
        has_pareto: bool,
    ) {
        let wo = seg_weights.map(|sw| sw[origin]).unwrap_or(1.0);
        let eff_ch_w = if seg_weights.is_some() { ch_w * wo } else { ch_w };
        let mut nc = 0.0f64;
        let mut td = 0.0f64;
        for &sg_u32 in &self.reached_segs {
            let sg = sg_u32 as usize;
            let wd = seg_weights.map(|sw| sw[sg]).unwrap_or(1.0);
            nc += wd;
            if sg == origin {
                continue;
            }
            let s0 = sg * 2;
            let s1 = s0 + 1;
            let st0 = self.states[s0];
            let st1 = self.states[s1];
            let d0 = if st0.settled { st0.best_ang } else { f64::INFINITY };
            let d1 = if st1.settled { st1.best_ang } else { f64::INFINITY };
            let m0 = if st0.settled { st0.best_metric } else { f64::INFINITY };
            let m1 = if st1.settled { st1.best_metric } else { f64::INFINITY };
            td += if seg_weights.is_some() { d0.min(d1) * wd } else { d0.min(d1) };

            if d0.is_finite() && d1.is_finite() && (d0 - d1).abs() <= TIE_EPS {
                if (m0 - m1).abs() <= METRIC_EPS {
                    let tot = st0.sigma + st1.sigma;
                    if tot > 0.0 {
                        self.states[s0].end_weight = (st0.sigma / tot) * wd;
                        self.states[s1].end_weight = (st1.sigma / tot) * wd;
                    }
                } else if m0 < m1 {
                    self.states[s0].end_weight = wd;
                } else {
                    self.states[s1].end_weight = wd;
                }
            } else if d0 <= d1 {
                self.states[s0].end_weight = wd;
            } else {
                self.states[s1].end_weight = wd;
            }
        }
        acc.nc[ri * n + origin] = nc;
        acc.td[ri * n + origin] = td;

        let ns = self.ns;
        let base = ri * n;
        if !has_pareto {
            for &node in self.order.iter().rev() {
                let idx = node as usize;
                let st = self.states[idx];
                let d_inter = st.delta;
                if d_inter > 0.0 {
                    acc.ch[base + (idx >> 1)] += quantize_choice(d_inter * eff_ch_w);
                }
                let flow = d_inter + st.end_weight;
                if flow > 0.0 && st.sigma > 0.0 {
                    let inv_sig = flow / st.sigma;
                    let mut e = st.pred_head;
                    while e != NONE {
                        let (pred, next_e) = self.pred_edges[e as usize];
                        let pi = pred as usize;
                        if (pi >> 1) != origin {
                            self.states[pi].delta += self.states[pi].sigma * inv_sig;
                        }
                        e = next_e;
                    }
                }
            }
        } else {
            for &node in self.order.iter().rev() {
                let idx = node as usize;
                if idx < ns {
                    let st = self.states[idx];
                    let d_inter = st.delta;
                    if d_inter > 0.0 {
                        acc.ch[base + (idx >> 1)] += quantize_choice(d_inter * eff_ch_w);
                    }
                    let flow = d_inter + st.end_weight;
                    if flow > 0.0 && st.sigma > 0.0 {
                        let inv_sig = flow / st.sigma;
                        let mut e = st.pred_head;
                        while e != NONE {
                            let (pred, next_e) = self.pred_edges[e as usize];
                            let pi = pred as usize;
                            if pi < ns {
                                if (pi >> 1) != origin {
                                    self.states[pi].delta += self.states[pi].sigma * inv_sig;
                                }
                            } else {
                                let pn = &mut self.pareto[pi - ns];
                                pn.delta += pn.sigma * inv_sig;
                            }
                            e = next_e;
                        }
                    }
                } else {
                    let pn = self.pareto[idx - ns];
                    let d_inter = pn.delta;
                    if d_inter > 0.0 {
                        acc.ch[base + pn.seg as usize] += quantize_choice(d_inter * eff_ch_w);
                        let pi = pn.pred as usize;
                        if pi < ns {
                            if (pi >> 1) != origin {
                                self.states[pi].delta += d_inter;
                            }
                        } else {
                            self.pareto[pi - ns].delta += d_inter;
                        }
                    }
                }
            }
        }
    }
}

/// Per-worker accumulator: memory stays `O(threads * radii * segments)`.
/// Public so the FFI layer can run analysis in resumable origin chunks.
pub struct Acc {
    pub nc: Vec<f64>, // nr * n, indexed [ri * n + origin]
    pub td: Vec<f64>, // nr * n, indexed [ri * n + origin]
    pub ch: Vec<f64>, // nr * n, indexed [ri * n + segment]
}

impl Acc {
    pub fn new(n: usize, nr: usize) -> Acc {
        Acc { nc: vec![0.0; nr * n], td: vec![0.0; nr * n], ch: vec![0.0; nr * n] }
    }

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

/// Origins completed since the last `progress_reset` (observational counter
/// for CLI progress reporting).
pub static ORIGINS_DONE: std::sync::atomic::AtomicUsize =
    std::sync::atomic::AtomicUsize::new(0);

pub fn progress_reset() {
    ORIGINS_DONE.store(0, std::sync::atomic::Ordering::Relaxed);
}

pub fn progress() -> usize {
    ORIGINS_DONE.load(std::sync::atomic::Ordering::Relaxed)
}

/// Run [`run_origin_subset`] inside a bounded worker pool (`0` = default pool).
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

/// Run [`run_origin_range`] inside a bounded worker pool (`0` = default pool).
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
        Err(_) => run_origin_range(g, radii, start, end),
    }
}

/// Run complete all-origins analysis across all requested `radii`.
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

/// Fold a radius-slice accumulator (starting at `offset`) into a full-width one.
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

/// Core parallel execution kernel using a leased worker pool so memory is
/// bounded by active worker threads rather than Rayon work-stealing splits.
fn run_indexed<F>(g: &SegGraph, radii: &[f64], start: usize, end: usize, get: F) -> Acc
where
    F: Fn(usize) -> (usize, f64) + Sync + Send,
{
    let n = g.segs.len();
    let nr = radii.len();
    assert!(
        radii.windows(2).all(|w| w[0] <= w[1]),
        "radii must be ascending with Rn last"
    );
    if n == 0 || nr == 0 || start >= end {
        return Acc::new(n, nr);
    }
    let lens: Vec<f64> = g.segs.iter().map(|s| s.len).collect();
    let has_weights = g.segs.iter().any(|s| (s.weight - 1.0).abs() > 1e-12);
    let sw_vec: Vec<f64> = if has_weights {
        g.segs.iter().map(|s| s.weight).collect()
    } else {
        Vec::new()
    };
    let seg_weights: Option<&[f64]> = if has_weights { Some(&sw_vec) } else { None };
    let pool: std::sync::Mutex<Vec<(Acc, Scratch)>> = std::sync::Mutex::new(Vec::new());
    (start..end).into_par_iter().for_each_init(
        || Lease::take(&pool, n, nr),
        |lease, i| {
            let (acc, sc) = lease.set();
            let (origin, w) = get(i);
            for (ri, &r) in radii.iter().enumerate() {
                sc.run_radius(g, &lens, seg_weights, origin, r, ri, acc, n, w);
                sc.reset();
            }
            ORIGINS_DONE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        },
    );
    let acc = pool
        .into_inner()
        .unwrap_or_else(|e| e.into_inner())
        .into_iter()
        .map(|(acc, _)| acc)
        .fold(Acc::empty(), Acc::merge);
    if acc.nc.is_empty() { Acc::new(n, nr) } else { acc }
}

struct Lease<'a> {
    pool: &'a std::sync::Mutex<Vec<(Acc, Scratch)>>,
    set: Option<(Acc, Scratch)>,
}

impl<'a> Lease<'a> {
    fn take(pool: &'a std::sync::Mutex<Vec<(Acc, Scratch)>>, n: usize, nr: usize) -> Lease<'a> {
        let set = pool
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .pop()
            .unwrap_or_else(|| (Acc::new(n, nr), Scratch::new(n)));
        Lease { pool, set: Some(set) }
    }

    fn set(&mut self) -> (&mut Acc, &mut Scratch) {
        let s = self.set.as_mut().expect("lease holds its working set until dropped");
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

/// Process every origin in `start..end` with unit weight (exact all-origins).
pub fn run_origin_range(g: &SegGraph, radii: &[f64], start: usize, end: usize) -> Acc {
    let n = g.segs.len();
    run_indexed(g, radii, start, end.min(n), |i| (i, 1.0))
}

/// Process a weighted subset of origins (for optional Horvitz-Thompson buffer
/// choice sampling on very large networks).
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

/// Seal an accumulator into per-radius results (unhalved ordered-pair Choice,
/// matching Hillier, Yang & Turner 2012 normalisation).
pub fn finalize(acc: Acc, radii: &[f64], n: usize) -> AnalysisOutput {
    let mut out = Vec::with_capacity(radii.len());
    for (ri, &r) in radii.iter().enumerate() {
        let node_count = acc.nc[ri * n..(ri + 1) * n].to_vec();
        let total_depth = acc.td[ri * n..(ri + 1) * n].to_vec();
        let choice = acc.ch[ri * n..(ri + 1) * n].to_vec();
        out.push(RadiusResult { radius: r, node_count, total_depth, choice });
    }
    AnalysisOutput { per_radius: out }
}

/// Normalised Angular Choice — Hillier, Yang & Turner (2012):
/// `ln(CH + 1) / ln(TD + 3)`.
pub fn nach(choice: f64, total_depth: f64) -> f64 {
    (choice + 1.0).ln() / (total_depth + 3.0).ln()
}

/// Normalised Angular Integration — Hillier & Yang, JOSS 3(2) 2012,
/// Appendix 2, eq. (3): `(NC + 2)^1.2 / TD`. Returns `NaN` when `TD <= 0`.
pub fn nain(node_count: f64, total_depth: f64) -> f64 {
    if total_depth <= 0.0 {
        return f64::NAN;
    }
    (node_count + 2.0).powf(1.2) / total_depth
}

// ---------------------------------------------------------------------------
// Single-origin route tracing and angular depth map
// ---------------------------------------------------------------------------

struct RnTree {
    best_ang: Vec<f64>,
    prev: Vec<u32>,
}

fn rn_tree_from(g: &SegGraph, origin: usize) -> RnTree {
    let n = g.segs.len();
    let ns = n * 2;
    let mut best_ang = vec![f64::INFINITY; ns];
    let mut best_metric = vec![f64::INFINITY; ns];
    let mut settled = vec![false; ns];
    let mut prev = vec![NONE; ns];
    let mut heap = BinaryHeap::new();

    let half_origin = 0.5 * g.segs[origin].len;
    for end in 0..2usize {
        let st = origin * 2 + end;
        best_ang[st] = 0.0;
        best_metric[st] = half_origin;
        settled[st] = true;
        let exit = 1 - end;
        for c in &g.conns[origin][exit] {
            if c.seg == origin {
                continue;
            }
            let nxt = c.seg * 2 + c.end as usize;
            let nm = half_origin + g.segs[c.seg].len;
            if c.ang + TIE_EPS < best_ang[nxt]
                || ((c.ang - best_ang[nxt]).abs() <= TIE_EPS && nm + METRIC_EPS < best_metric[nxt])
            {
                best_ang[nxt] = c.ang;
                best_metric[nxt] = nm;
                prev[nxt] = st as u32;
                heap.push(HeapItem::new(c.ang, nm, nxt as u32, NONE));
            }
        }
    }

    while let Some(item) = heap.pop() {
        let st = item.state as usize;
        if settled[st] {
            continue;
        }
        settled[st] = true;
        let sg = st >> 1;
        let exit = 1 - (st & 1);
        for c in &g.conns[sg][exit] {
            if c.seg == origin {
                continue;
            }
            let nxt = c.seg * 2 + c.end as usize;
            if settled[nxt] {
                continue;
            }
            let na = best_ang[st] + c.ang;
            let nm = item.metric() + g.segs[c.seg].len;
            if na + TIE_EPS < best_ang[nxt]
                || ((na - best_ang[nxt]).abs() <= TIE_EPS && nm + METRIC_EPS < best_metric[nxt])
            {
                best_ang[nxt] = na;
                best_metric[nxt] = nm;
                prev[nxt] = st as u32;
                heap.push(HeapItem::new(na, nm, nxt as u32, NONE));
            }
        }
    }

    RnTree { best_ang, prev }
}

/// One traced route (least-angle or shortest-metric), with segment order,
/// entry end per segment, cumulative angular cost, and total metric length.
pub struct Route {
    pub segs: Vec<usize>,
    /// Entry end of each segment along the travel direction (`0` = poly start, `1` = poly end).
    pub entry_ends: Vec<u8>,
    /// Cumulative angular cost in right-angle turns (`1.0 == 90 deg`).
    pub turns: f64,
    /// Total metric length along the traced route in metres.
    pub length_m: f64,
}

/// Trace a canonical least-angle route from `from` to `to` at `Rn`.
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
    let t = rn_tree_from(g, from);
    let (d0, d1) = (t.best_ang[to * 2], t.best_ang[to * 2 + 1]);
    if !d0.is_finite() && !d1.is_finite() {
        return None;
    }
    let st = if d0 <= d1 { to * 2 } else { to * 2 + 1 };
    let turns = t.best_ang[st];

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
            return None;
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

/// Angular depth of every segment from `origin` at `Rn`, in right-angle turns
/// (`f64::INFINITY` where unreachable).
pub fn depth_from(g: &SegGraph, origin: usize) -> Vec<f64> {
    if origin >= g.segs.len() {
        return vec![f64::INFINITY; g.segs.len()];
    }
    let t = rn_tree_from(g, origin);
    let mut out = vec![f64::INFINITY; g.segs.len()];
    for s in 0..g.segs.len() {
        out[s] = t.best_ang[s * 2].min(t.best_ang[s * 2 + 1]);
    }
    out[origin] = 0.0;
    out
}

/// Shortest-distance (metric) route from `from` to `to`, ignoring turns,
/// returned alongside its cumulative angular cost for route comparison.
pub fn route_metric(g: &SegGraph, from: usize, to: usize) -> Option<Route> {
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
            o.d.total_cmp(&self.d).then(o.state.cmp(&self.state))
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

    /// 3x3 orthogonal grid, 100 m spacing: every turn is 90 deg (cost 1.0).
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
            assert_eq!(a.node_count, b.node_count, "NC differs at R{}", a.radius);
            assert_eq!(a.total_depth, b.total_depth, "TD differs at R{}", a.radius);
            assert_eq!(a.choice, b.choice, "CH differs at R{}", a.radius);
        }
    }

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

    #[test]
    fn sampling_estimates_choice_without_bias() {
        let g = grid3();
        let n = g.segs.len();
        let radii = [f64::INFINITY];
        let exact = finalize(run_origin_range(&g, &radii, 0, n), &radii, n);
        let sum_exact: f64 = exact.per_radius[0].choice.iter().sum();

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
        assert!(
            rel < 0.05,
            "mean of {DRAWS} draws off by {:.1}% (exact {sum_exact}, mean {mean:.1})",
            rel * 100.0
        );
    }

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
        for s in 0..g.segs.len() {
            assert_eq!(r.node_count[s], 12.0, "seg {} nc", s);
        }
        let td = &r.total_depth;
        let ch = &r.choice;
        let outer = [0, 1, 4, 5, 6, 8, 9, 11];
        let inner = [2, 3, 7, 10];
        for &s in &outer {
            assert!((td[s] - td[outer[0]]).abs() < 1e-9, "outer TD symmetry seg {s}");
            assert!(
                (ch[s] - ch[outer[0]]).abs() < 1e-5,
                "outer Brandes Choice symmetry seg {s}: {} vs {}",
                ch[s],
                ch[outer[0]]
            );
        }
        for &s in &inner {
            assert!((td[s] - td[inner[0]]).abs() < 1e-9, "inner TD symmetry seg {s}");
            assert!(
                (ch[s] - ch[inner[0]]).abs() < 1e-5,
                "inner Brandes Choice symmetry seg {s}: {} vs {}",
                ch[s],
                ch[inner[0]]
            );
        }
        for s in 0..12 {
            assert!(td[s] > 0.0 && td[s].is_finite());
            assert!(ch[s] >= 0.0);
        }
    }

    #[test]
    fn strictly_intermediate_choice_on_line_and_square() {
        let verts = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 0.0 },
            Pt { x: 200.0, y: 0.0 },
            Pt { x: 300.0, y: 0.0 },
        ];
        let polys = vec![vec![0, 1], vec![1, 2], vec![2, 3]];
        let pts: Vec<Vec<Pt>> = polys.iter().map(|e| vec![verts[e[0]], verts[e[1]]]).collect();
        let g = segment::build(&net_from(verts, polys, pts), &Params::default());
        let out = run(&g, &[f64::INFINITY]);
        let ch = &out.per_radius[0].choice;
        assert!((ch[0] - 0.0).abs() < 1e-9);
        assert!((ch[1] - 2.0).abs() < 1e-9);
        assert!((ch[2] - 0.0).abs() < 1e-9);

        let sv = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 0.0 },
            Pt { x: 100.0, y: 100.0 },
            Pt { x: 0.0, y: 100.0 },
        ];
        let sp = vec![vec![0, 1], vec![1, 2], vec![2, 3], vec![3, 0]];
        let spts: Vec<Vec<Pt>> = sp.iter().map(|e| vec![sv[e[0]], sv[e[1]]]).collect();
        let sg = segment::build(&net_from(sv, sp, spts), &Params::default());
        let sout = run(&sg, &[f64::INFINITY]);
        for s in 0..4 {
            assert!(
                (sout.per_radius[0].choice[s] - 1.0).abs() < 1e-9,
                "square seg {s} choice expected 1.0, got {}",
                sout.per_radius[0].choice[s]
            );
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
            assert!(local.node_count[s] >= 2.0);
        }
    }

    fn detour_fixture() -> SegGraph {
        let verts = vec![
            Pt { x: 0.0, y: 0.0 },     // 0
            Pt { x: 200.0, y: 0.0 },   // 1
            Pt { x: 200.0, y: 100.0 }, // 2
            Pt { x: 400.0, y: 100.0 }, // 3
        ];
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

        assert_eq!(rn.node_count[o], 4.0);
        assert!((rn.total_depth[o] - 3.0).abs() < 1e-9, "A1, B1, D at one turn each");

        assert_eq!(r500.node_count[o], 3.0);
        assert!(
            (r500.total_depth[o] - 3.0).abs() < 1e-9,
            "B1 at 1 turn + D at 2 turns = 3.0, got {}",
            r500.total_depth[o]
        );
        assert!((r500.choice[b1] - 2.0).abs() < 1e-9, "B1 choice at R500: {}", r500.choice[b1]);
        let _ = d;
    }

    #[test]
    fn normalisation_formulas() {
        assert!((nach(0.0, 10.0) - 0.0).abs() < 1e-12);
        let v = nain(10.0, 5.0);
        assert!((v - (12.0f64.powf(1.2) / 5.0)).abs() < 1e-12);
        assert!(nain(1.0, 0.0).is_nan());
        assert!(nain(2.0, 0.0).is_nan());
    }

    #[test]
    fn route_follows_the_analysis_tree() {
        let g = detour_fixture();
        let r = route(&g, 0, 2).expect("D is reachable");
        assert_eq!(*r.segs.first().unwrap(), 0);
        assert_eq!(*r.segs.last().unwrap(), 2);
        assert!((r.turns - 1.0).abs() < 1e-9, "one turn: {}", r.turns);
        assert_eq!(r.segs, vec![0, 3, 2], "round the loop, not the dogleg");
        let dep = depth_from(&g, 0);
        assert_eq!(dep[0], 0.0);
        assert!((dep[2] - 1.0).abs() < 1e-9);
    }

    #[test]
    fn exact_180_degree_turn_costs_full_reversal_not_zero() {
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
            (td - 2.0).abs() < 1e-12,
            "exact 180-deg hairpin must cost 2.0 right-angle turns, got {td}"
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

    /// v1.4b: Brandes (2001) weighted origins/attractions multiplies each
    /// origin-destination pair by w(origin) * w(destination) while keeping
    /// unweighted runs (all w == 1.0) bit-for-bit identical.
    #[test]
    fn weighted_brandes_amplifies_anchor_corridor() {
        // 3 collinear segments: s0 -- s1 -- s2
        let verts = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 0.0 },
            Pt { x: 200.0, y: 0.0 },
            Pt { x: 300.0, y: 0.0 },
        ];
        let polys = vec![vec![0, 1], vec![1, 2], vec![2, 3]];
        let pts = vec![
            vec![verts[0], verts[1]],
            vec![verts[1], verts[2]],
            vec![verts[2], verts[3]],
        ];
        let net = net_from(verts, polys, pts);
        let mut g = segment::build(&net, &Params::default());

        let base = run(&g, &[f64::INFINITY]);
        // Unweighted: ordered pairs (s0,s2) and (s2,s0) traverse s1 => CH(s1) == 2.0
        assert!((base.per_radius[0].choice[1] - 2.0).abs() < 1e-9);

        // Weight both endpoints x10 => ordered pairs contribute 10*10 + 10*10 = 200.0!
        g.segs[0].weight = 10.0;
        g.segs[1].weight = 1.0;
        g.segs[2].weight = 10.0;
        let weighted = run(&g, &[f64::INFINITY]);
        assert!(
            (weighted.per_radius[0].choice[1] - 200.0).abs() < 1e-9,
            "expected weighted Brandes CH=200.0 on middle bridge, got {}",
            weighted.per_radius[0].choice[1]
        );
        // Weighted NC from s1 reaches s0(10) + s1(1) + s2(10) = 21.0
        assert!(
            (weighted.per_radius[0].node_count[1] - 21.0).abs() < 1e-9,
            "expected weighted NC=21.0, got {}",
            weighted.per_radius[0].node_count[1]
        );
    }

    /// v1.4b: Tobler (1993) 3D slope penalizes steep uphill routes so shortest
    /// paths shift onto flatter alternatives when slope impedance is enabled.
    #[test]
    fn tobler_slope_shifts_routes_onto_flatter_bypass() {
        let g_flat = detour_fixture();
        // Verify flat route goes 0 -> 3 -> 2 (detour loop) or check direct vs steep.
        // Build a 2-path diamond: s0 -> (steep s1) -> s3 vs s0 -> (flat s2) -> s3.
        let mut g = SegGraph {
            segs: vec![
                segment::Segment {
                    id: "s0".into(), poly: vec![Pt { x: 0.0, y: 0.0 }, Pt { x: 100.0, y: 0.0 }],
                    len: 100.0, name: None, highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 0.0,
                },
                segment::Segment {
                    id: "s1_steep".into(), poly: vec![Pt { x: 100.0, y: 0.0 }, Pt { x: 200.0, y: 0.0 }],
                    len: 100.0, name: None, highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 20.0,
                },
                segment::Segment {
                    id: "s2_flat".into(), poly: vec![Pt { x: 100.0, y: 0.0 }, Pt { x: 200.0, y: 20.0 }],
                    len: 102.0, name: None, highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 0.0,
                },
                segment::Segment {
                    id: "s3".into(), poly: vec![Pt { x: 200.0, y: 0.0 }, Pt { x: 300.0, y: 0.0 }],
                    len: 100.0, name: None, highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 0.0,
                },
            ],
            conns: vec![
                // s0 exits at end 1 into s1 (straight 0.0) or s2 (slight turn 0.25)
                [
                    vec![],
                    vec![
                        segment::Conn { seg: 1, end: 0, ang: 0.0 },
                        segment::Conn { seg: 2, end: 0, ang: 0.25 },
                    ],
                ],
                [
                    vec![segment::Conn { seg: 0, end: 1, ang: 0.0 }],
                    vec![segment::Conn { seg: 3, end: 0, ang: 0.0 }],
                ],
                [
                    vec![segment::Conn { seg: 0, end: 1, ang: 0.25 }],
                    vec![segment::Conn { seg: 3, end: 0, ang: 0.25 }],
                ],
                [
                    vec![
                        segment::Conn { seg: 1, end: 1, ang: 0.0 },
                        segment::Conn { seg: 2, end: 1, ang: 0.25 },
                    ],
                    vec![],
                ],
            ],
        };
        let _ = g_flat;
        // Flat: straight s1 wins (0.0 < 0.5)
        let r_flat = route(&g, 0, 3).unwrap();
        assert_eq!(r_flat.segs, vec![0, 1, 3]);
        // Apply Tobler +20% uphill penalty onto entering s1 from s0
        g.conns[0][1][0].ang += segment::tobler_slope_penalty(0.20, 100.0, 1.0);
        let r_hill = route(&g, 0, 3).unwrap();
        assert_eq!(r_hill.segs, vec![0, 2, 3], "steep uphill must route walkers onto flatter bypass");
    }
}
