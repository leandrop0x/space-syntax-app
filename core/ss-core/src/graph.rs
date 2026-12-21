//! Network graph built from shared OSM nodes only — spec §5.
//! No planarization ever: two ways connect iff they share a node (R5.1).

use crate::geo::{point_seg_dist, polyline_len, Pt, UtmZone};
use crate::model::{Extract, GraphVariant, LogRow, Params, RawWay};
use crate::osm::{self, Selection};
use crate::squares;
use std::collections::HashMap;

#[derive(Clone, Debug)]
pub struct Edge {
    pub a: usize,
    pub b: usize,
    /// Geometry from vertex a to vertex b (projected metres).
    pub poly: Vec<Pt>,
    pub way_ids: Vec<i64>,
    pub name: Option<String>,
    pub highway: String,
    pub oneway: bool,
    pub link: bool,
    pub roundabout: bool,
    /// vertical level (layer/bridge/tunnel) — R5.2 weld guard
    pub level: i8,
    pub alive: bool,
}

impl Edge {
    pub fn len(&self) -> f64 {
        polyline_len(&self.poly)
    }
    pub fn other(&self, v: usize) -> usize {
        if self.a == v { self.b } else { self.a }
    }
}

pub struct Net {
    pub verts: Vec<Pt>,
    pub edges: Vec<Edge>,
    pub adj: Vec<Vec<usize>>,
}

pub struct BuildStats {
    pub included_len_m: f64,
    pub private_excluded_len_m: f64,
    pub other_excluded_ways: usize,
    pub components_dropped: usize,
    /// Fix 1 (pedestrian only): km of sidewalk/crossing duplicate excluded.
    pub sidewalks_excluded_len_m: f64,
    /// Fix 6b: vertex indices whose underlying OSM node belonged to a way
    /// excluded as a sidewalk/crossing duplicate (fix 1). A kept dead end
    /// found here gets a wider weld search (15 m) because fix 1 just took
    /// away the only line it used to connect through. Always empty for the
    /// vehicular variant, which never excludes anything this way. Carried on
    /// `BuildStats` rather than `Net` itself so `analyze.rs`'s own `Net`
    /// fixture (spec: 0 lines touched, ever) never has to know it exists.
    pub sidewalk_orphan_verts: std::collections::HashSet<usize>,
    /// F1g (pedestrian only): km / way count of untagged plain footway
    /// excluded because it shadows a kept motor street.
    pub shadow_footways_excluded_len_m: f64,
    pub shadow_footways_excluded_ways: usize,
    /// P33 report (vehicular, switch on): km the motorway switch left out, and
    /// the largest roads by name (longest first, at most 10). Empty / 0 when
    /// the switch is off.
    pub motorway_excluded_len_m: f64,
    pub motorway_excluded_top: Vec<(String, f64)>,
    /// ...and the km of left-out ways that carry no name or ref at all.
    pub motorway_excluded_unnamed_len_m: f64,
    pub epsg: u32,
    /// S1-S3/R-AREA (pedestrian only) — see `squares::SquaresResult` and
    /// `CleaningSummary`'s own copies of these same numbers, which
    /// `run_study_on` fills in from here (the BuildStats-not-Net pattern:
    /// this is per-build auxiliary data, `analyze.rs`'s `Net` fixture never
    /// has to know it exists).
    pub squares_found: usize,
    pub squares_zero_entries: usize,
    pub squares_sharing_an_edge: usize,
    pub square_entries_joined: usize,
    pub square_entries_unjoined: usize,
    /// S3/change H: relations that failed to chain into one closed ring.
    pub relations_unchainable: usize,
    /// S4 (step 2c) — see `squares::SquaresResult`.
    pub squares_opened_star: usize,
    pub squares_opened_spine: usize,
    pub squares_left_alone_interior_line: usize,
    pub squares_too_small: usize,
    /// Step 2d: ≥200 m^2, no entrance, no interior line, but S4 found
    /// nothing to draw (distinct from `squares_too_small`'s sub-200 m^2
    /// case).
    pub squares_s4_nothing_found: usize,
    /// R-AREA log rows (`square_entry_joined` / `_unjoined` /
    /// `relation_square_unchainable`) — appended onto the main cleaning log
    /// by `run_study_on`, same as every other rule's rows.
    pub square_log: Vec<LogRow>,
    /// Step 2b #5: MEASURE ONLY — per-square area/compactness/zero-entrance/
    /// edge-sharing/distance-to-nearest-kept-line, for a reporting tool.
    /// Never read by `run_study`/`run_study_on`, never a rule.
    pub square_census: Vec<squares::SquareCensusRow>,
    /// Step 2d #1: one record per square, for `run_study_on`'s own
    /// post-cleaning through/void classification and `square_opened`/
    /// `square_open_failed` logging.
    pub square_outcomes: Vec<squares::SquareOutcome>,
}

/// V1/V1b result: a piece survives only by clearing BOTH a length floor and
/// (pedestrian only) actually touching the study — see `keep_pieces_by_length`.
#[derive(Default, Debug, Clone, Copy)]
pub struct PieceKeepResult {
    pub kept: usize,
    pub dropped_short: usize,
    pub dropped_short_len_m: f64,
    pub dropped_outside_study: usize,
    pub dropped_outside_study_len_m: f64,
}

/// F1g: a spatial index of kept motor-street segments, level-aware, built
/// once before footways are classified (`classify()` itself stays
/// geometry-free — it never sees this). Mirrors
/// `tools/parallel-footway-audit.py`'s method exactly (5 m resampling, same
/// radius/fraction thresholds) so the engine and the audit script agree.
struct ShadowGrid {
    cell: f64,
    segs: HashMap<(i64, i64), Vec<usize>>,
    all: Vec<(Pt, Pt, i8)>,
}

/// The audit script's own sample spacing (`SAMPLE_STEP_M`); not a `Params`
/// field — the brief names only the radius, fraction and on/off switch.
const SHADOW_SAMPLE_STEP_M: f64 = 5.0;

impl ShadowGrid {
    fn new(cell: f64) -> Self {
        ShadowGrid { cell, segs: HashMap::new(), all: Vec::new() }
    }

    fn cell_of(&self, p: Pt) -> (i64, i64) {
        ((p.x / self.cell).floor() as i64, (p.y / self.cell).floor() as i64)
    }

    fn add_polyline(&mut self, pts: &[Pt], level: i8, pad: f64) {
        for w in pts.windows(2) {
            let (a, b) = (w[0], w[1]);
            let idx = self.all.len();
            self.all.push((a, b, level));
            let (x0, x1) = (a.x.min(b.x) - pad, a.x.max(b.x) + pad);
            let (y0, y1) = (a.y.min(b.y) - pad, a.y.max(b.y) + pad);
            let (cx0, cy0) = self.cell_of(Pt { x: x0, y: y0 });
            let (cx1, cy1) = self.cell_of(Pt { x: x1, y: y1 });
            for cx in cx0..=cx1 {
                for cy in cy0..=cy1 {
                    self.segs.entry((cx, cy)).or_default().push(idx);
                }
            }
        }
    }

    /// Nearest kept-street distance to `p`, restricted to segments at the
    /// SAME level as `level` — "a layer different from the street's" is
    /// exempt, so a different-level segment simply never counts as near.
    fn nearest_same_level(&self, p: Pt, level: i8) -> f64 {
        let (cx, cy) = self.cell_of(p);
        let mut best = f64::MAX;
        for dx in -1..=1 {
            for dy in -1..=1 {
                let Some(idxs) = self.segs.get(&(cx + dx, cy + dy)) else { continue };
                for &i in idxs {
                    let (a, b, lvl) = self.all[i];
                    if lvl != level {
                        continue;
                    }
                    let d = point_seg_dist(p, a, b);
                    if d < best {
                        best = d;
                        if best <= 0.0 {
                            return best;
                        }
                    }
                }
            }
        }
        best
    }

    /// Fraction of `poly` (resampled every `SHADOW_SAMPLE_STEP_M`) within
    /// `r` of a same-level kept street.
    fn shadow_fraction(&self, poly: &[Pt], level: i8, r: f64) -> f64 {
        let samples = resample(poly, SHADOW_SAMPLE_STEP_M);
        if samples.is_empty() {
            return 0.0;
        }
        let near = samples.iter().filter(|&&p| self.nearest_same_level(p, level) <= r).count();
        near as f64 / samples.len() as f64
    }
}

/// Points every `step` metres of arc length along `poly`, endpoints
/// included — matches `tools/parallel-footway-audit.py`'s own `resample`.
fn resample(poly: &[Pt], step: f64) -> Vec<Pt> {
    if poly.len() < 2 {
        return poly.to_vec();
    }
    let mut out = vec![poly[0]];
    let mut acc = 0.0;
    let mut target = step;
    for w in poly.windows(2) {
        let (a, b) = (w[0], w[1]);
        let seg_len = a.dist(&b);
        if seg_len == 0.0 {
            continue;
        }
        while acc + seg_len >= target {
            let t = (target - acc) / seg_len;
            out.push(Pt { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
            target += step;
        }
        acc += seg_len;
    }
    let last = *poly.last().unwrap();
    if out.last().unwrap().dist(&last) > 1e-6 {
        out.push(last);
    }
    out
}

impl Net {
    /// Simplify polylines using Kolovou et al. (2017) Ramer-Douglas-Peucker
    /// (`params.simplify_tolerance_m`) and split remaining interior bends so
    /// every segment in the analysed graph is straight and matches `depthmapX`
    /// natively.
    pub fn simplify_and_split_bends(&mut self, params: &Params) {
        if params.oracle_straight {
            self.split_bends_inner(true);
            return;
        }
        if params.simplify_tolerance_m < 0.0 {
            return;
        }
        if params.simplify_tolerance_m > 0.0 {
            let tol = params.simplify_tolerance_m;
            for e in self.edges.iter_mut() {
                if e.alive && e.poly.len() > 2 {
                    e.poly = crate::geo::simplify_polyline_dp(&e.poly, tol);
                }
            }
        }
        self.split_bends_inner(false);
    }

    /// Cut every edge at each of its interior bends so the network is made of
    /// straight 2-point legs (matching `depthmapX`'s segment map definition).
    pub fn split_at_bends(&mut self) {
        self.split_bends_inner(true);
    }

    fn split_bends_inner(&mut self, ignore_level_on_dedup: bool) {
        let original = self.edges.len();
        for ei in 0..original {
            if !self.edges[ei].alive || self.edges[ei].poly.len() <= 2 {
                continue;
            }
            let poly = self.edges[ei].poly.clone();
            let end_v = self.edges[ei].b;
            // a vertex for every interior bend
            let mut mids = Vec::with_capacity(poly.len() - 2);
            for p in &poly[1..poly.len() - 1] {
                mids.push(self.verts.len());
                self.verts.push(*p);
                self.adj.push(Vec::new());
            }
            // the original edge becomes the first leg
            self.edges[ei].poly = vec![poly[0], poly[1]];
            self.edges[ei].b = mids[0];
            let mut prev_v = mids[0];
            for i in 1..poly.len() - 1 {
                let to_v = if i == poly.len() - 2 { end_v } else { mids[i] };
                let tpl = &self.edges[ei];
                let leg = Edge {
                    a: prev_v,
                    b: to_v,
                    poly: vec![poly[i], poly[i + 1]],
                    way_ids: tpl.way_ids.clone(),
                    name: tpl.name.clone(),
                    highway: tpl.highway.clone(),
                    oneway: tpl.oneway,
                    link: tpl.link,
                    roundabout: tpl.roundabout,
                    level: tpl.level,
                    alive: true,
                };
                self.edges.push(leg);
                prev_v = to_v;
            }
        }
        self.rebuild_adj();

        // Splitting can produce two identical legs where two different streets
        // happened to share one. depthmapX collapses coincident lines on import;
        // remap the dropped leg's bend vertices onto the kept edge's endpoints
        // so adjacent legs remain connected.
        let mut seen: HashMap<(i8, i64, i64, i64, i64), (usize, usize, Pt)> = HashMap::new();
        let mut remap: HashMap<usize, usize> = HashMap::new();
        let q = |v: f64| (v * 100.0).round() as i64; // centimetre grid
        for ei in 0..self.edges.len() {
            if !self.edges[ei].alive {
                continue;
            }
            let p = &self.edges[ei].poly;
            let (a, b) = (p[0], p[p.len() - 1]);
            if a.dist(&b) < 1e-4 {
                self.edges[ei].alive = false;
                if self.edges[ei].a != self.edges[ei].b {
                    remap.insert(self.edges[ei].b, self.edges[ei].a);
                }
                continue;
            }
            let lvl = if ignore_level_on_dedup { 0 } else { self.edges[ei].level };
            let mut c = (q(a.x), q(a.y), q(b.x), q(b.y));
            if (c.0, c.1) > (c.2, c.3) {
                c = (c.2, c.3, c.0, c.1);
            }
            let key = (lvl, c.0, c.1, c.2, c.3);
            if let Some(&(ka, kb, ka_pt)) = seen.get(&key) {
                let (ea, eb) = (self.edges[ei].a, self.edges[ei].b);
                let (ta, tb) = if a.dist(&ka_pt) <= b.dist(&ka_pt) {
                    (ka, kb)
                } else {
                    (kb, ka)
                };
                if ea != ta {
                    remap.insert(ea, ta);
                }
                if eb != tb {
                    remap.insert(eb, tb);
                }
                self.edges[ei].alive = false;
            } else {
                seen.insert(key, (self.edges[ei].a, self.edges[ei].b, a));
            }
        }
        if !remap.is_empty() {
            // Chase chains in `remap` before contracting
            let keys: Vec<usize> = remap.keys().copied().collect();
            for k in keys {
                let mut cur = remap[&k];
                let mut guard = 0usize;
                while let Some(&nxt) = remap.get(&cur) {
                    if nxt == cur || guard > remap.len() {
                        break;
                    }
                    cur = nxt;
                    guard += 1;
                }
                if cur != k {
                    remap.insert(k, cur);
                } else {
                    remap.remove(&k);
                }
            }
            let _ = self.contract(&remap);
        } else {
            self.rebuild_adj();
        }
    }

    pub fn from_extract(ex: &Extract, params: &Params, zone: UtmZone) -> (Net, BuildStats) {
        let node_pos: HashMap<i64, Pt> =
            ex.nodes.iter().map(|n| (n.id, zone.project(n.lat, n.lon))).collect();
        // S3/change H, pedestrian only (step 2b #2): a square is a void for
        // cars, so a vehicular build must never even LOOK at `relations` —
        // not just skip the resulting Area ways in Pass 2, but skip
        // assembling them at all, so a malformed relation never produces an
        // `R-AREA relation_square_unchainable` row in a car study's log.
        if params.variant != GraphVariant::Pedestrian {
            return Net::from_ways(node_pos, params, zone, &[], |cb| {
                for w in &ex.ways {
                    cb(w);
                }
            });
        }
        // Flatten every multipolygon relation into synthetic ring ways,
        // once, here — nothing downstream (Pass 0/1/2, any fetch tool) ever
        // sees a relation, only the extra RawWays this produces.
        let needed = squares::needed_member_way_ids(&ex.relations);
        let way_nodes: HashMap<i64, Vec<i64>> = if needed.is_empty() {
            HashMap::new()
        } else {
            ex.ways
                .iter()
                .filter(|w| needed.contains(&w.id))
                .map(|w| (w.id, w.nodes.clone()))
                .collect()
        };
        let (synthetic, rel_log, unchainable) =
            squares::assemble_relations(&ex.relations, &way_nodes);
        let inner_rings = squares::assemble_inner_rings(&ex.relations, &way_nodes);
        let (net, mut stats) = Net::from_ways(node_pos, params, zone, &inner_rings, |cb| {
            for w in &ex.ways {
                cb(w);
            }
            for w in &synthetic {
                cb(w);
            }
        });
        stats.relations_unchainable = unchainable;
        stats.square_log.extend(rel_log);
        (net, stats)
    }

    /// Build from a file without ever holding its ways.
    ///
    /// Same algorithm as `from_extract` — it just gets its ways from disk twice
    /// instead of from a Vec that has to exist in full. At metropolitan size
    /// the ways are hundreds of megabytes that would otherwise be resident at
    /// the exact moment the graph is being built out of them (P5 item 2).
    pub fn from_extract_file(
        path: &std::path::Path,
        params: &Params,
        zone: UtmZone,
    ) -> Result<(Net, BuildStats, crate::model::ExtractMeta), String> {
        use crate::model::stream_extract;
        let mut node_pos: HashMap<i64, Pt> = HashMap::new();
        let ped = params.variant == GraphVariant::Pedestrian;
        let mut relations: Vec<crate::model::RawRelation> = Vec::new();
        let meta = stream_extract(
            path,
            |n| {
                node_pos.insert(n.id, zone.project(n.lat, n.lon));
            },
            |_w| {},
            // Step 2b #2: a vehicular build never even collects relations —
            // not just skips their Area ways later — so a malformed one can
            // never surface in a car study's log.
            |r| {
                if ped {
                    relations.push(r);
                }
            },
        )?;

        // S3/change H (pedestrian only): a second, cheap pass collects ONLY
        // the member ways a candidate square relation actually needs
        // (node-id lists, no coordinates) — everything else about relation
        // assembly happens once, right here, before the graph builder runs.
        let needed = squares::needed_member_way_ids(&relations);
        let mut way_nodes: HashMap<i64, Vec<i64>> = HashMap::new();
        if !needed.is_empty() {
            stream_extract(
                path,
                |_n| {},
                |w| {
                    if needed.contains(&w.id) {
                        way_nodes.insert(w.id, w.nodes.clone());
                    }
                },
                |_r| {},
            )?;
        }
        let (synthetic, rel_log, unchainable) = squares::assemble_relations(&relations, &way_nodes);
        let inner_rings = squares::assemble_inner_rings(&relations, &way_nodes);

        let mut err: Option<String> = None;
        let (net, mut stats) = Net::from_ways(node_pos, params, zone, &inner_rings, |cb| {
            if let Err(e) = stream_extract(path, |_n| {}, |w| cb(&w), |_r| {}) {
                err = Some(e);
            }
            for w in &synthetic {
                cb(w);
            }
        });
        stats.relations_unchainable = unchainable;
        stats.square_log.extend(rel_log);
        match err {
            Some(e) => Err(e),
            None => Ok((net, stats, meta)),
        }
    }

    /// The shared builder. `ways` is called once per pass and must present the
    /// same ways each time. Up to three passes: F1g's street index
    /// (pedestrian only — needs the whole network's kept-street geometry
    /// before a footway's fate can be decided, which is why this lives here
    /// and not in `classify()`), then the usual two (node-sharing counts,
    /// then edges).
    fn from_ways(
        node_pos: HashMap<i64, Pt>,
        params: &Params,
        zone: UtmZone,
        inner_rings: &[Vec<i64>],
        mut ways: impl FnMut(&mut dyn FnMut(&RawWay)),
    ) -> (Net, BuildStats) {
        // Pass 0 (F1g, pedestrian only): index motor-street segments by
        // level. `classify()` stays geometry-free; this is purely an extra
        // builder pass reading the same ways again.
        //
        // Step 1d correction (owner's ruling): "kept motor street" means a
        // street THIS BUILD actually keeps — `classify() == Include` (which
        // already respects `include_private_roads`) AND `is_motor_street`
        // (the tag-class list, to exclude footway/path/pedestrian/etc. from
        // counting as a "street" here). Step 1c tried the tag-class test
        // alone and called the `classify()`-gated version "undercounted"
        // against the audit script — wrong: most of that gap was the audit
        // script's own missing bridge/tunnel/layer exemption (fixed in step
        // 1c too), not the gating choice, which turned out to differ by only
        // a few percent once both sides measured the same thing (see the
        // report). A street this build EXCLUDES has no centreline in the
        // network to stand for its space — a motorway, a `foot=no` trunk, or
        // an `access=no` road (Piazzale Roma's own roadways) — and a
        // footway beside one of those is not a redundant duplicate, it IS
        // the walkable space there. Deleting it, as the tag-class version
        // did, leaves a real gateway to Venice as a void.
        let ped = params.variant == GraphVariant::Pedestrian;
        let shadow_active = ped && params.exclude_shadow_footways;
        let mut street_grid = ShadowGrid::new(50.0f64.max(params.shadow_footway_r_m));
        let mut excl_street_grid = ShadowGrid::new(50.0);
        let mut kept_motor_nodes: std::collections::HashSet<i64> = std::collections::HashSet::new();
        let mut excl_motor_nodes: std::collections::HashSet<i64> = std::collections::HashSet::new();
        if ped {
            ways(&mut |w: &RawWay| {
                if !osm::is_motor_street(&w.tags) {
                    return;
                }
                let pts: Vec<Pt> =
                    w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                let lvl = osm::level_of(&w.tags);
                if osm::classify(w, params) == Selection::Include {
                    street_grid.add_polyline(&pts, lvl, params.shadow_footway_r_m);
                    kept_motor_nodes.extend(w.nodes.iter().copied());
                } else {
                    excl_street_grid.add_polyline(&pts, lvl, 25.0);
                    excl_motor_nodes.extend(w.nodes.iter().copied());
                }
            });
        }

        // Pass 1: classify ways, count node usage across included ways. F1g
        // downgrades a footway `classify()` included to
        // `ExcludedShadowFootway` when it shadows a kept street it was never
        // tagged as belonging to; the geometric check runs once here and the
        // decision is reused by way id in Pass 2 (it is not free to repeat
        // on a 20 km fetch).
        let mut usage: HashMap<i64, u32> = HashMap::new();
        let mut private_len = 0.0;
        let mut included_len = 0.0;
        let mut other_excluded = 0usize;
        let mut sidewalk_excluded_len = 0.0;
        let mut shadow_excluded_len = 0.0;
        let mut shadow_excluded_ways = 0usize;
        // Fix 6b: nodes that belonged to an excluded sidewalk/crossing (fix
        // 1) or shadow footway (F1g), so a kept dead end left there can get
        // the wider 15 m orphan search.
        let mut sidewalk_orphan_nodes: std::collections::HashSet<i64> = std::collections::HashSet::new();
        let mut shadow_excluded_way_ids: std::collections::HashSet<i64> = std::collections::HashSet::new();
        let mut rescued_sidewalk_way_ids: std::collections::HashSet<i64> = std::collections::HashSet::new();
        let mut motorway_len = 0.0;
        let mut motorway_unnamed_len = 0.0;
        let mut motorway_by_name: std::collections::HashMap<String, f64> = std::collections::HashMap::new();
        // S1-S3/R-AREA (pedestrian only): squares collected here, processed
        // in Pass 3 below once the base network (verts+edges) exists — a
        // square's entries and interior lines need real edge geometry,
        // which does not exist until Pass 2 has built it.
        let mut areas: Vec<squares::AreaWay> = Vec::new();
        let is_shadowed = |w: &RawWay| -> bool {
            if !shadow_active || w.tags.highway.as_deref() != Some("footway") {
                return false;
            }
            if osm::level_of(&w.tags) != 0 {
                return false; // exempt: the footway itself is a bridge/tunnel
            }
            let pts: Vec<Pt> = w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if pts.len() < 2 {
                return false;
            }
            street_grid.shadow_fraction(&pts, 0, params.shadow_footway_r_m) > params.shadow_footway_frac
        };
        let is_rescued_sidewalk = |w: &RawWay| -> bool {
            if !ped {
                return false;
            }
            let pts: Vec<Pt> = w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if pts.len() < 2 {
                return false;
            }
            let lvl = osm::level_of(&w.tags);
            if w.tags.footway.as_deref() == Some("crossing") {
                if w.nodes.iter().any(|id| kept_motor_nodes.contains(id)) {
                    return false;
                }
                if w.nodes.iter().any(|id| excl_motor_nodes.contains(id)) {
                    return true;
                }
                let len = polyline_len(&pts);
                let mid = crate::geo::point_along(&pts, len / 2.0);
                excl_street_grid.nearest_same_level(mid, lvl) <= 15.0
                    && street_grid.nearest_same_level(mid, lvl) > 5.0
            } else {
                // sidewalk / traffic_island / access_aisle / link: rescue when
                // it serves an excluded motor street (e.g. foot=no avenue) and
                // does not duplicate a kept motor street.
                if street_grid.shadow_fraction(&pts, lvl, params.shadow_footway_r_m)
                    > params.shadow_footway_frac
                {
                    return false;
                }
                excl_street_grid.shadow_fraction(&pts, lvl, 25.0) > 0.5
            }
        };
        ways(&mut |w: &RawWay| {
            let mut sel = osm::classify(w, params);
            if sel == Selection::Include && is_shadowed(w) {
                sel = Selection::ExcludedShadowFootway;
                shadow_excluded_way_ids.insert(w.id);
            } else if sel == Selection::ExcludedSidewalk && is_rescued_sidewalk(w) {
                sel = Selection::Include;
                rescued_sidewalk_way_ids.insert(w.id);
            }
            match sel {
                Selection::Include => {
                    for nid in &w.nodes {
                        *usage.entry(*nid).or_insert(0) += 1;
                    }
                }
                Selection::ExcludedPrivate => {
                    let pts: Vec<Pt> =
                        w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                    private_len += polyline_len(&pts);
                }
                Selection::ExcludedSidewalk => {
                    let pts: Vec<Pt> =
                        w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                    sidewalk_excluded_len += polyline_len(&pts);
                    sidewalk_orphan_nodes.extend(w.nodes.iter().copied());
                    other_excluded += 1;
                }
                Selection::ExcludedShadowFootway => {
                    let pts: Vec<Pt> =
                        w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                    shadow_excluded_len += polyline_len(&pts);
                    shadow_excluded_ways += 1;
                    sidewalk_orphan_nodes.extend(w.nodes.iter().copied());
                    other_excluded += 1;
                }
                Selection::ExcludedOther => {
                    other_excluded += 1;
                    if osm::left_out_by_motorway_switch(w, params) {
                        let pts: Vec<Pt> =
                            w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                        let len = polyline_len(&pts);
                        motorway_len += len;
                        match osm::road_label(&w.tags) {
                            Some(name) => *motorway_by_name.entry(name).or_insert(0.0) += len,
                            None => motorway_unnamed_len += len,
                        }
                    }
                }
                Selection::Area => {
                    // A ring node counts as a candidate "entry" the moment
                    // ANY kept line touches it (S2's own definition) — even
                    // as a plain pass-through point of a single street,
                    // which on its own would never reach Pass 2's usual
                    // usage>=2 threshold for becoming a vertex there. Bump
                    // it here so that street's edge is split exactly at the
                    // ring node instead of running straight through it as
                    // one uninterrupted polyline point. The ring itself
                    // never becomes an edge (Pass 2 never sees `Area`), so
                    // this can only ever raise another way's own node to
                    // vertex status, never fabricate one from the ring
                    // alone (usage=1 stays under the >=2 threshold).
                    for nid in &w.nodes[..w.nodes.len().saturating_sub(1)] {
                        *usage.entry(*nid).or_insert(0) += 1;
                    }
                    areas.push(squares::AreaWay {
                        id: w.id,
                        ring: w.nodes.clone(),
                        inners: if w.id < 0 { inner_rings.to_vec() } else { Vec::new() },
                        name: w.tags.name.clone(),
                    });
                }
            }
        });

        // Pass 2: vertices = shared nodes (usage >= 2) or way endpoints; edges =
        // way spans between consecutive vertices, carrying full polyline geometry.
        let mut vert_of: HashMap<i64, usize> = HashMap::new();
        let mut verts: Vec<Pt> = Vec::new();
        let mut edges: Vec<Edge> = Vec::new();
        let mut orphan_verts: std::collections::HashSet<usize> = std::collections::HashSet::new();
        ways(&mut |w: &RawWay| {
            let sel = if shadow_excluded_way_ids.contains(&w.id) {
                Selection::ExcludedShadowFootway
            } else if rescued_sidewalk_way_ids.contains(&w.id) {
                Selection::Include
            } else {
                osm::classify(w, params)
            };
            if sel != Selection::Include {
                return;
            }
            let mut nodes = w.nodes.clone();
            if osm::oneway_reversed(&w.tags) {
                nodes.reverse();
            }
            let n = nodes.len();
            if n < 2 {
                return;
            }
            let is_vertex = |i: usize, nid: i64| -> bool {
                i == 0 || i == n - 1 || usage.get(&nid).copied().unwrap_or(0) >= 2
            };
            let mut start = 0usize;
            for i in 1..n {
                if !is_vertex(i, nodes[i]) {
                    continue;
                }
                let span = &nodes[start..=i];
                let poly: Vec<Pt> =
                    span.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                if poly.len() >= 2 {
                    let mut vid = |nid: i64, p: Pt| -> usize {
                        let idx = *vert_of.entry(nid).or_insert_with(|| {
                            verts.push(p);
                            verts.len() - 1
                        });
                        if sidewalk_orphan_nodes.contains(&nid) {
                            orphan_verts.insert(idx);
                        }
                        idx
                    };
                    let a = vid(span[0], poly[0]);
                    let b = vid(*span.last().unwrap(), *poly.last().unwrap());
                    let len = polyline_len(&poly);
                    if a != b || len > 1.0 {
                        included_len += len;
                        edges.push(Edge {
                            a,
                            b,
                            poly,
                            way_ids: vec![w.id],
                            name: w.tags.get("name").cloned().or_else(|| w.tags.get("ref").cloned()),
                            highway: w.tags.get("highway").cloned().unwrap_or_default(),
                            oneway: osm::is_oneway(&w.tags),
                            link: osm::is_link(&w.tags),
                            roundabout: osm::is_roundabout(&w.tags),
                            level: osm::level_of(&w.tags),
                            alive: true,
                        });
                    }
                }
                start = i;
            }
        });

        let mut net = Net { verts, edges, adj: Vec::new() };
        net.rebuild_adj();

        // Step 2d #2 (pedestrian only): a drawn path that stops at the
        // kerb of a square gets the same 15 m orphan chance fix 6b's own
        // sidewalk orphans get, before Pass 3 decides anything about that
        // square. Structural, and independent of what Pass 3 concludes.
        if params.variant == GraphVariant::Pedestrian {
            squares::register_kerb_stop_orphans(&net, &areas, &node_pos, &mut orphan_verts);
        }

        // Pass 3 (S1-S3/R-AREA, pedestrian only): join a square's own
        // unserved entrances now that real edge geometry exists to test
        // against. Every new pass here is pedestrian-only, so the
        // vehicular proof keeps holding untouched.
        let mut square_log: Vec<LogRow> = Vec::new();
        let (sq, square_census) = if params.variant == GraphVariant::Pedestrian {
            let sq = squares::process_squares(
                &mut net,
                &node_pos,
                &vert_of,
                &areas,
                &mut square_log,
                &mut orphan_verts,
            );
            // Step 2b #5: MEASURE ONLY — a reporting tool's own read of the
            // same entries/geometry process_squares just computed; nothing
            // here feeds back into the network or the log above.
            let census = squares::census(&net, &node_pos, &vert_of, &areas);
            (sq, census)
        } else {
            (squares::SquaresResult::default(), Vec::new())
        };

        // Smaller components are NOT dropped here: endpoint healing (R6.4c)
        // must get its chance to weld digitisation gaps first. clean() ends
        // with finalize_topology, so analysis sees the pieces the variant keeps.
        let mut motorway_top: Vec<(String, f64)> = motorway_by_name.into_iter().collect();
        // longest first; the name breaks ties so the order never varies
        motorway_top.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        motorway_top.truncate(10);
        let stats = BuildStats {
            included_len_m: included_len,
            private_excluded_len_m: private_len,
            other_excluded_ways: other_excluded,
            components_dropped: 0,
            sidewalks_excluded_len_m: sidewalk_excluded_len,
            sidewalk_orphan_verts: orphan_verts,
            shadow_footways_excluded_len_m: shadow_excluded_len,
            shadow_footways_excluded_ways: shadow_excluded_ways,
            motorway_excluded_len_m: motorway_len,
            motorway_excluded_top: motorway_top,
            motorway_excluded_unnamed_len_m: motorway_unnamed_len,
            epsg: zone.epsg(),
            squares_found: sq.squares_found,
            squares_zero_entries: sq.squares_zero_entries,
            squares_sharing_an_edge: sq.squares_sharing_an_edge,
            square_entries_joined: sq.entries_joined,
            square_entries_unjoined: sq.entries_unjoined,
            relations_unchainable: 0,
            squares_opened_star: sq.opened_star,
            squares_opened_spine: sq.opened_spine,
            squares_left_alone_interior_line: sq.left_alone_interior_line,
            squares_too_small: sq.too_small,
            squares_s4_nothing_found: sq.s4_nothing_found,
            square_log,
            square_census,
            square_outcomes: sq.outcomes,
        };
        (net, stats)
    }

    pub fn rebuild_adj(&mut self) {
        self.adj = vec![Vec::new(); self.verts.len()];
        for (i, e) in self.edges.iter().enumerate() {
            if e.alive {
                self.adj[e.a].push(i);
                if e.b != e.a {
                    self.adj[e.b].push(i);
                }
            }
        }
    }

    pub fn degree(&self, v: usize) -> usize {
        self.adj[v].len()
    }

    /// Union-find over alive edges: `comp[v] == usize::MAX` for a vertex with
    /// no alive edge (never a piece of its own). Shared by both component
    /// rules below so vehicular and pedestrian agree on what a "piece" is.
    fn connected_components(&self) -> (Vec<usize>, usize) {
        let n = self.verts.len();
        let mut comp = vec![usize::MAX; n];
        let mut ncomp = 0usize;
        for s in 0..n {
            if comp[s] != usize::MAX || self.adj[s].is_empty() {
                continue;
            }
            let mut stack = vec![s];
            comp[s] = ncomp;
            while let Some(v) = stack.pop() {
                for &ei in &self.adj[v] {
                    let o = self.edges[ei].other(v);
                    if comp[o] == usize::MAX {
                        comp[o] = ncomp;
                        stack.push(o);
                    }
                }
            }
            ncomp += 1;
        }
        (comp, ncomp)
    }

    /// R5.4 (vehicular): keep only the largest connected piece, by edge
    /// count — unchanged from before V1. Returns (pieces dropped, km dropped).
    pub fn keep_largest_component(&mut self) -> (usize, f64) {
        let (comp, ncomp) = self.connected_components();
        if ncomp <= 1 {
            return (0, 0.0);
        }
        let mut sizes = vec![0usize; ncomp];
        for e in self.edges.iter().filter(|e| e.alive) {
            sizes[comp[e.a]] += 1;
        }
        let best = sizes.iter().enumerate().max_by_key(|(_, s)| **s).map(|(i, _)| i).unwrap();
        let mut dropped_len = 0.0;
        for e in self.edges.iter_mut() {
            if e.alive && comp[e.a] != best {
                dropped_len += e.len();
                e.alive = false;
            }
        }
        self.rebuild_adj();
        (ncomp - 1, dropped_len)
    }

    /// V1 (pedestrian): keep EVERY piece with at least `min_len_m` of line —
    /// only the crumbs are dropped. Giudecca, Murano and San Giorgio are
    /// separate pieces a walker never crosses between; each is then analysed
    /// within itself, exactly as depthmapX treats a disconnected segment map
    /// (`analyze.rs` is untouched — a traversal already reaches only its own
    /// piece).
    ///
    /// V1b: a piece that clears `min_len_m` but has no edge anywhere near the
    /// study (`study = Some(area)`, tested with `StudyArea::touches`: for a
    /// pin study the same midpoint-within-radius test `export::in_study_flags`
    /// uses, for a region anywhere in its box) cannot change any in-study number — it has no path to one —
    /// so it is dropped too, reported separately as "outside the study"
    /// rather than folded into the short-piece count. `study = None` (or the
    /// vehicular caller, which never passes it) keeps V1b out of the count
    /// entirely, matching pre-V1b behaviour.
    pub fn keep_pieces_by_length(
        &mut self,
        min_len_m: f64,
        study: Option<&crate::export::StudyArea>,
    ) -> PieceKeepResult {
        let (comp, ncomp) = self.connected_components();
        if ncomp == 0 {
            return PieceKeepResult::default();
        }
        let mut lens = vec![0.0f64; ncomp];
        let mut touches_study = vec![study.is_none(); ncomp];
        for e in self.edges.iter().filter(|e| e.alive) {
            let c = comp[e.a];
            lens[c] += e.len();
            if let Some(area) = study {
                if !touches_study[c] {
                    let mid = crate::geo::point_along(&e.poly, e.len() / 2.0);
                    touches_study[c] = area.touches(&mid);
                }
            }
        }
        let mut r = PieceKeepResult::default();
        for c in 0..ncomp {
            if lens[c] < min_len_m {
                r.dropped_short += 1;
                r.dropped_short_len_m += lens[c];
            } else if !touches_study[c] {
                r.dropped_outside_study += 1;
                r.dropped_outside_study_len_m += lens[c];
            } else {
                r.kept += 1;
            }
        }
        for e in self.edges.iter_mut() {
            if e.alive {
                let c = comp[e.a];
                if lens[c] < min_len_m || !touches_study[c] {
                    e.alive = false;
                }
            }
        }
        self.rebuild_adj();
        r
    }

    /// Contract vertices per `map` (old -> new representative). Representatives'
    /// positions must already be set in `self.verts`. Drops resulting self-loops
    /// and returns them (way_ids, length) so callers can audit-log the removals
    /// (spec R6.5: every action logged).
    pub fn contract(&mut self, map: &HashMap<usize, usize>) -> Vec<(Vec<i64>, f64)> {
        let mut dropped = Vec::new();
        for e in self.edges.iter_mut() {
            if !e.alive {
                continue;
            }
            let mut remapped = false;
            if let Some(&na) = map.get(&e.a) {
                e.a = na;
                remapped = true;
            }
            if let Some(&nb) = map.get(&e.b) {
                e.b = nb;
                remapped = true;
            }
            // Always snap polyline endpoints to their vertex coordinates: a
            // cluster's representative `rep` may have moved to the centroid
            // without appearing as a key in `map`.
            let pa = self.verts[e.a];
            let pb = self.verts[e.b];
            if let Some(p) = e.poly.first_mut() {
                *p = pa;
            }
            if let Some(p) = e.poly.last_mut() {
                *p = pb;
            }
            // only drop loops CREATED by this contraction; pre-existing
            // self-loops (closed loop ways, kept roundabout rings) survive
            if remapped && e.a == e.b {
                e.alive = false;
                dropped.push((e.way_ids.clone(), e.len()));
            }
        }
        self.rebuild_adj();
        dropped
    }

    /// R6.4: merge degree-2 vertices, preserving polyline geometry.
    /// Single pass: walks each maximal degree-2 chain once and splices it into
    /// one edge, so city-scale networks merge in O(E).
    pub fn merge_degree2(&mut self) {
        self.rebuild_adj();
        let mut consumed = vec![false; self.edges.len()];
        let mut new_edges: Vec<Edge> = Vec::new();

        for start in 0..self.edges.len() {
            if !self.edges[start].alive || consumed[start] {
                continue;
            }
            // Grow the chain containing `start` in both directions.
            let mut chain: Vec<usize> = vec![start];
            let mut ends = [self.edges[start].a, self.edges[start].b];
            let mut cyclic = false;
            for side in 0..2 {
                loop {
                    let v = ends[side];
                    if self.adj[v].len() != 2 {
                        break;
                    }
                    let (e1, e2) = (self.adj[v][0], self.adj[v][1]);
                    let cur = *if side == 0 { chain.first() } else { chain.last() }.unwrap();
                    let next = if e1 == cur { e2 } else { e1 };
                    if next == cur || consumed[next] || chain.contains(&next) {
                        cyclic = chain.len() > 1 && chain.contains(&next);
                        break;
                    }
                    if side == 0 {
                        chain.insert(0, next);
                    } else {
                        chain.push(next);
                    }
                    ends[side] = self.edges[next].other(v);
                }
            }
            for &e in &chain {
                consumed[e] = true;
            }
            if chain.len() == 1 || cyclic {
                continue; // nothing to merge, or a pure ring: leave as-is
            }
            // Stitch geometry from ends[0] to ends[1].
            let mut poly: Vec<Pt> = Vec::new();
            let mut way_ids: Vec<i64> = Vec::new();
            let mut cursor = ends[0];
            let mut oneway = true;
            let mut link = true;
            let mut name: Option<String> = None;
            for &ei in &chain {
                let e = &self.edges[ei];
                let mut p = e.poly.clone();
                let nxt = if e.a == cursor {
                    e.b
                } else {
                    p.reverse();
                    e.a
                };
                if poly.is_empty() {
                    poly = p;
                } else {
                    poly.extend_from_slice(&p[1..]);
                }
                way_ids.extend_from_slice(&e.way_ids);
                oneway &= e.oneway;
                link &= e.link;
                if name.is_none() {
                    name = e.name.clone();
                }
                cursor = nxt;
            }
            way_ids.sort_unstable();
            way_ids.dedup();
            let highway = self.edges[chain[0]].highway.clone();
            for &ei in &chain {
                self.edges[ei].alive = false;
            }
            new_edges.push(Edge {
                a: ends[0],
                b: ends[1],
                poly,
                way_ids,
                name,
                highway,
                oneway,
                link,
                roundabout: false,
                level: self.edges[chain[0]].level,
                alive: true,
            });
        }
        self.edges.extend(new_edges);
        self.rebuild_adj();
    }

    pub fn alive_edges(&self) -> impl Iterator<Item = (usize, &Edge)> {
        self.edges.iter().enumerate().filter(|(_, e)| e.alive)
    }
}
