//! Automatic RCL cleaning — spec §6, applied in order:
//! 6.1 roundabouts -> 6.2 dual carriageways -> 6.3 slip roads -> 6.4 stubs & consolidation.
//! Every action is logged (R6.5). Parameters come from Params only (spec §0.1).

use crate::geo::{ang_diff, bearing, point_along, project_to_polyline, split_polyline, Pt};
use crate::graph::{Edge, Net};
use crate::model::{CleaningSummary, CleanupPreset, GraphVariant, LogRow, Params};
use std::collections::{BTreeMap, HashMap};

struct Uf {
    parent: Vec<usize>,
}
impl Uf {
    fn new(n: usize) -> Uf {
        Uf { parent: (0..n).collect() }
    }
    fn find(&mut self, x: usize) -> usize {
        // iterative with path compression: deep recursion would overflow the
        // smaller default stacks of iOS worker threads
        let mut root = x;
        while self.parent[root] != root {
            root = self.parent[root];
        }
        let mut cur = x;
        while self.parent[cur] != root {
            let next = self.parent[cur];
            self.parent[cur] = root;
            cur = next;
        }
        root
    }
    fn union(&mut self, a: usize, b: usize) {
        let (ra, rb) = (self.find(a), self.find(b));
        if ra != rb {
            self.parent[ra] = rb;
        }
    }
}

pub fn clean(net: &mut Net, params: &Params) -> (Vec<LogRow>, CleaningSummary) {
    clean_with(net, params, &[], &Default::default())
}

/// [`clean`], plus roundabouts the analyst has asked to keep (L7). Points are
/// in projected metres; a roundabout is spared when its centre lies within its
/// own radius plus a tap's tolerance of one of them. `sidewalk_orphan_verts`
/// is fix 6b's set (`BuildStats`, from the graph build) — kept off `Net`
/// itself so `analyze.rs`'s own `Net` fixture never has to know it exists.
pub fn clean_with(
    net: &mut Net,
    params: &Params,
    keep_roundabouts: &[crate::geo::Pt],
    sidewalk_orphan_verts: &std::collections::HashSet<usize>,
) -> (Vec<LogRow>, CleaningSummary) {
    let mut log = Vec::new();
    let mut sum = CleaningSummary::default();
    // Preset gate (owner ruling, issue #9): Conservative = topological
    // honesty only (duplicates, induced T-junctions, healing). Simplified =
    // the full v1 ruleset, opt-in until rebuilt per the corpus survey.
    let aggressive = params.preset == CleanupPreset::Simplified;
    remove_duplicates(net, params, &mut log, &mut sum);
    induce_junctions(net, params, sidewalk_orphan_verts, &mut log, &mut sum);
    if aggressive {
        collapse_roundabouts(net, params, keep_roundabouts, &mut log, &mut sum);
        if params.variant == GraphVariant::Vehicular {
            // pedestrian keeps twins (each carriageway side is a distinct
            // walking space); slip roads are irrelevant to foot movement
            if params.merge_twins {
                merge_twins(net, params, &mut log, &mut sum);
            }
            remove_sliproads(net, params, &mut log, &mut sum);
        }
    }
    heal_endpoints(net, params, &mut log, &mut sum);
    if aggressive {
        trim_stubs(net, params, &mut log, &mut sum);
        consolidate_junctions(net, params, &mut log, &mut sum);
    }
    net.merge_degree2();
    // NOTE: smaller components are NOT dropped here. The analyst's manual
    // corrections (links) must be able to rescue a fragment the automatic
    // rules left stranded - you cannot reconnect what has already been
    // deleted. Callers run finalize_topology() after applying edits/gates.
    (log, sum)
}

/// Close the topology after cleaning AND manual corrections. Vehicular keeps
/// only the largest connected piece (R5.4), unchanged. Pedestrian (V1) keeps
/// every piece at or above `min_piece_len_m` — Venice's islands are separate
/// pieces, not stray fragments — AND (V1b) touching the study: a piece with
/// no edge near the study (`StudyArea::touches`) cannot change any in-study
/// number (it has no path to one), so it is dropped too and reported
/// separately from the short-piece count. Both variants now report the km
/// they drop, not just a piece count (the coder's step-0 finding).
pub fn finalize_topology(
    net: &mut Net,
    params: &Params,
    study: &crate::export::StudyArea,
    sum: &mut CleaningSummary,
) {
    if params.variant == GraphVariant::Pedestrian {
        let r = net.keep_pieces_by_length(params.min_piece_len_m, Some(study));
        sum.components_kept += r.kept;
        sum.components_dropped += r.dropped_short;
        sum.components_dropped_length_m += r.dropped_short_len_m;
        sum.components_outside_study += r.dropped_outside_study;
        sum.components_outside_study_length_m += r.dropped_outside_study_len_m;
    } else {
        let (dropped, dropped_len) = net.keep_largest_component();
        sum.components_kept += usize::from(net.edges.iter().any(|e| e.alive));
        sum.components_dropped += dropped;
        sum.components_dropped_length_m += dropped_len;
    }
}

/// R5.2: a dead-end way endpoint within `induce_junction_r_m` of another
/// edge's interior, on the same vertical level (no bridge/tunnel/layer
/// mismatch), is welded in as an induced T-junction: the target edge is
/// split at the projection point and the dangle's endpoint moves there.
/// Repairs OSM's missing shared nodes — the dominant cause of "street stops
/// before the intersection" (issue #9 field evidence: 176 endpoints within
/// 5 m in the Alabang extract alone).
/// Fix 6b: a dead end left on a node that belonged to an excluded
/// sidewalk/crossing (fix 1) searches this much wider than the mode's normal
/// induce radius — it lost its only connection to a line that no longer
/// exists, 4-12 m short of the street it served, not a fresh OSM gap.
const SIDEWALK_ORPHAN_R_M: f64 = 15.0;

fn induce_junctions(
    net: &mut Net,
    p: &Params,
    sidewalk_orphan_verts: &std::collections::HashSet<usize>,
    log: &mut Vec<LogRow>,
    sum: &mut CleaningSummary,
) {
    let r = p.induce_junction_r_m;
    if r <= 0.0 {
        return;
    }
    // Search buffer must cover the widest radius ANY dead end may use — an
    // orphan (fix 6b) may search 15 m even when the mode's own r is smaller.
    // Vehicular never has orphans (fix 1 never runs there), so its grid
    // construction is untouched — byte-identical audit log included.
    let r_max = if sidewalk_orphan_verts.is_empty() { r } else { r.max(SIDEWALK_ORPHAN_R_M) };
    let cell = 50.0f64.max(r_max);
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for (i, e) in net.alive_edges() {
        let (mut x0, mut y0) = (f64::MAX, f64::MAX);
        let (mut x1, mut y1) = (f64::MIN, f64::MIN);
        for q in &e.poly {
            x0 = x0.min(q.x);
            y0 = y0.min(q.y);
            x1 = x1.max(q.x);
            y1 = y1.max(q.y);
        }
        for cx in (((x0 - r_max) / cell) as i64)..=(((x1 + r_max) / cell) as i64) {
            for cy in (((y0 - r_max) / cell) as i64)..=(((y1 + r_max) / cell) as i64) {
                grid.entry((cx, cy)).or_default().push(i);
            }
        }
    }
    let deadends: Vec<usize> = (0..net.verts.len()).filter(|&v| net.adj[v].len() == 1).collect();
    let mut changed = false;
    for v in deadends {
        if net.adj[v].len() != 1 {
            continue;
        }
        let own = net.adj[v][0];
        if !net.edges[own].alive {
            continue;
        }
        let own_level = net.edges[own].level;
        let own_other = net.edges[own].other(v);
        let q = net.verts[v];
        // Outgoing bearing of the dangle at its dead end: OSM maps wide
        // roads as centerlines, so real broken T-junctions sit 5-15 m short
        // of the target line. To use a radius that large safely (gated
        // village walls!), we require the dangle to POINT AT the weld point:
        // angle between its end bearing and the gap direction <= 30 deg
        // (momepy extend_lines semantics). Sub-2 m gaps weld regardless.
        let own_poly = &net.edges[own].poly;
        let end_dir = if net.edges[own].b == v {
            let n = own_poly.len();
            (own_poly[n - 1].x - own_poly[n - 2].x, own_poly[n - 1].y - own_poly[n - 2].y)
        } else {
            (own_poly[0].x - own_poly[1].x, own_poly[0].y - own_poly[1].y)
        };
        let end_len = (end_dir.0 * end_dir.0 + end_dir.1 * end_dir.1).sqrt();
        let (cx, cy) = ((q.x / cell) as i64, (q.y / cell) as i64);
        // Fix 6b: this dead end's own effective radius — wider only if it
        // sits on a node an excluded sidewalk/crossing used to serve.
        let is_orphan = sidewalk_orphan_verts.contains(&v);
        let r_v = if is_orphan { SIDEWALK_ORPHAN_R_M } else { r };
        // best candidate: (edge, dist, seg index, projected point)
        let mut best: Option<(usize, f64, usize, Pt)> = None;
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &ei in grid.get(&(cx + dx, cy + dy)).map(|g| g.as_slice()).unwrap_or(&[]) {
                    let e = &net.edges[ei];
                    if !e.alive || ei == own || e.a == v || e.b == v {
                        continue;
                    }
                    if e.level != own_level {
                        continue; // overpass/underpass, not a T-junction
                    }
                    let (d, seg, _t, pt) = project_to_polyline(q, &e.poly);
                    if d > r_v {
                        continue;
                    }
                    if d > 2.0 && end_len > 1e-6 {
                        let cosang = (end_dir.0 * (pt.x - q.x) + end_dir.1 * (pt.y - q.y))
                            / (end_len * d);
                        if cosang < 0.866 {
                            continue; // dangle not aimed at the target (>30 deg)
                        }
                    }
                    if best.map(|(_, bd, _, _)| d < bd).unwrap_or(true) {
                        best = Some((ei, d, seg, pt));
                    }
                }
            }
        }
        let Some((ei, d, seg, pt)) = best else { continue };
        // If the projection lands on one of the target's endpoints, weld to
        // that vertex instead of splitting (healing semantics).
        let (ta, tb) = (net.edges[ei].a, net.edges[ei].b);
        let target_vertex = if pt.dist(&net.verts[ta]) <= 0.5 {
            Some(ta)
        } else if pt.dist(&net.verts[tb]) <= 0.5 {
            Some(tb)
        } else {
            None
        };
        let w = match target_vertex {
            Some(tv) => {
                if tv == own_other {
                    continue; // would fold the dangle's own edge into a loop
                }
                tv
            }
            None => {
                // split target edge at the projection point
                let (p1, p2) = split_polyline(&net.edges[ei].poly, seg, pt);
                if p1.len() < 2 || p2.len() < 2 {
                    continue;
                }
                let w = net.verts.len();
                net.verts.push(pt);
                net.adj.push(Vec::new());
                let old_b = net.edges[ei].b;
                net.edges[ei].b = w;
                net.edges[ei].poly = p1;
                let tpl = &net.edges[ei];
                let new_edge = Edge {
                    a: w,
                    b: old_b,
                    poly: p2,
                    way_ids: tpl.way_ids.clone(),
                    name: tpl.name.clone(),
                    highway: tpl.highway.clone(),
                    oneway: tpl.oneway,
                    link: tpl.link,
                    roundabout: tpl.roundabout,
                    level: tpl.level,
                    alive: true,
                };
                let new_ei = net.edges.len();
                let (mut x0, mut y0) = (f64::MAX, f64::MAX);
                let (mut x1, mut y1) = (f64::MIN, f64::MIN);
                for qp in &new_edge.poly {
                    x0 = x0.min(qp.x);
                    y0 = y0.min(qp.y);
                    x1 = x1.max(qp.x);
                    y1 = y1.max(qp.y);
                }
                net.edges.push(new_edge);
                for gx in (((x0 - r_max) / cell) as i64)..=(((x1 + r_max) / cell) as i64) {
                    for gy in (((y0 - r_max) / cell) as i64)..=(((y1 + r_max) / cell) as i64) {
                        grid.entry((gx, gy)).or_default().push(new_ei);
                    }
                }
                w
            }
        };
        // re-point the dangle's edge endpoint from v to w, snapping geometry
        let target_pos = net.verts[w];
        let e = &mut net.edges[own];
        if e.a == v {
            e.a = w;
            if let Some(p0) = e.poly.first_mut() {
                *p0 = target_pos;
            }
        } else {
            e.b = w;
            if let Some(pl) = e.poly.last_mut() {
                *pl = target_pos;
            }
        }
        sum.junctions_induced += 1;
        if is_orphan {
            sum.sidewalk_orphans_welded += 1;
        }
        let mut way_ids = net.edges[own].way_ids.clone();
        way_ids.extend_from_slice(&net.edges[ei].way_ids);
        way_ids.sort_unstable();
        way_ids.dedup();
        log.push(LogRow {
            rule_id: "R5.2".into(),
            osm_way_ids: way_ids,
            action: "junction_induced".into(),
            detail: if is_orphan {
                format!("sidewalk_orphan gap_m={d:.1}")
            } else {
                format!("gap_m={d:.1}")
            },
            at: Some((target_pos.x, target_pos.y)),
        });
        changed = true;
        // P30: only the vertices this weld touched change their incidence
        // (the dangle's old end v, the weld point w, the target's ends, and
        // the far end of a split). Rebuild just their lists, exactly as
        // `rebuild_adj` would — every alive incident edge, once, in edge
        // order — instead of the whole network's after every weld.
        refresh_adj(net, &[v, w, ta, tb, own_other], &[own, ei, net.edges.len() - 1]);
    }
    if changed {
        net.rebuild_adj();
    }
}

/// P30: recompute `adj` for `verts` only, as `Net::rebuild_adj` would build
/// it: each alive edge incident to the vertex, once (a loop counts once), in
/// ascending edge order. Every edge that can be incident to one of them after
/// a local change is either already in one of their lists or in `extra`.
fn refresh_adj(net: &mut Net, verts: &[usize], extra: &[usize]) {
    let mut cand: Vec<usize> = extra.to_vec();
    for &u in verts {
        cand.extend_from_slice(&net.adj[u]);
    }
    cand.sort_unstable();
    cand.dedup();
    for &u in verts {
        let list: Vec<usize> = cand
            .iter()
            .copied()
            .filter(|&ei| {
                let e = &net.edges[ei];
                e.alive && (e.a == u || e.b == u)
            })
            .collect();
        net.adj[u] = list;
    }
}

/// Log self-loop drops from a contraction under the rule that caused them
/// (spec R6.5: no silent removals).
fn log_contract_drops(
    dropped: Vec<(Vec<i64>, f64)>,
    rule_id: &str,
    log: &mut Vec<LogRow>,
    sum: &mut CleaningSummary,
) {
    for (way_ids, len) in dropped {
        sum.internal_edges_dropped += 1;
        sum.internal_length_dropped_m += len;
        log.push(LogRow {
            rule_id: rule_id.into(),
            osm_way_ids: way_ids,
            action: "internal_edge_dropped".into(),
            detail: format!("len_m={len:.1} (self-loop after contraction)"),
            at: None,
        });
    }
}

/// R6.0 (after esstoolkit clean_dupl): parallel edges joining the same vertex
/// pair with near-equal length AND coincident midpoints are digitisation
/// duplicates - keep the shortest. Distinct-length parallels (real loops,
/// crescents) and spatially separated dual carriageways (medians) are kept.
fn remove_duplicates(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    let mut by_pair: BTreeMap<(usize, usize, i8), Vec<usize>> = BTreeMap::new();
    for (i, e) in net.alive_edges() {
        let key = (e.a.min(e.b), e.a.max(e.b), e.level);
        by_pair.entry(key).or_default().push(i);
    }
    let mid_tol = p.snap_tolerance_m.max(2.0);
    for (_, group) in by_pair {
        if group.len() < 2 {
            continue;
        }
        let mut lens: Vec<(f64, usize)> =
            group.iter().map(|&i| (net.edges[i].len(), i)).collect();
        lens.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        let mut kept: Vec<(f64, Pt)> = Vec::new();
        for &(len, i) in &lens {
            let mid = point_along(&net.edges[i].poly, len / 2.0);
            if let Some(&(klen, _)) = kept.iter().find(|&&(klen, kmid)| {
                (len - klen).abs() <= p.snap_tolerance_m && mid.dist(&kmid) <= mid_tol
            }) {
                sum.duplicates_removed += 1;
                log.push(LogRow {
                    rule_id: "R6.0".into(),
                    osm_way_ids: net.edges[i].way_ids.clone(),
                    action: "duplicate_removed".into(),
                    detail: format!("len_m={len:.1} kept_len_m={klen:.1}"),
                    at: net.edges[i].poly.first().map(|q| (q.x, q.y)),
                });
                net.edges[i].alive = false;
            } else {
                kept.push((len, mid));
            }
        }
    }
    net.rebuild_adj();
}

/// R6.4c (after esstoolkit snap_endpoints): a dead-end vertex within the heal
/// radius of another vertex is welded to it - digitisation gaps become
/// connections instead of being trimmed later. Junctions keep their position;
/// two dead-ends meet at their midpoint.
fn heal_endpoints(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    let r = p.snap_heal_r_m;
    if r <= 0.0 {
        return;
    }
    let cell = r.max(1.0);
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for v in 0..net.verts.len() {
        if net.adj[v].is_empty() {
            continue;
        }
        let q = net.verts[v];
        grid.entry(((q.x / cell) as i64, (q.y / cell) as i64)).or_default().push(v);
    }
    let mut uf = Uf::new(net.verts.len());
    let mut healed: Vec<(usize, usize, f64)> = Vec::new();
    for v in 0..net.verts.len() {
        if net.adj[v].len() != 1 {
            continue; // only dead-ends get healed
        }
        let own_edge = &net.edges[net.adj[v][0]];
        if !own_edge.alive {
            continue;
        }
        let own_level = own_edge.level;
        // welding to the far end of the dangle's own edge would self-loop it
        let own_other = own_edge.other(v);
        let q = net.verts[v];
        let (cx, cy) = ((q.x / cell) as i64, (q.y / cell) as i64);
        let mut best: Option<(usize, f64)> = None;
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &o in grid.get(&(cx + dx, cy + dy)).map(|g| g.as_slice()).unwrap_or(&[]) {
                    if o == v || o == own_other {
                        continue;
                    }
                    // vertical level guard: never weld a ground dead-end onto a bridge/tunnel
                    if !net.adj[o].iter().any(|&ei| net.edges[ei].alive && net.edges[ei].level == own_level) {
                        continue;
                    }
                    let d = net.verts[o].dist(&q);
                    if d <= r && best.map(|(bo, bd)| d < bd || (d == bd && o < bo)).unwrap_or(true) {
                        best = Some((o, d));
                    }
                }
            }
        }
        if let Some((o, d)) = best {
            // mutual dead-end pairs find each other twice - weld & log once
            if uf.find(v) != uf.find(o) {
                uf.union(v, o);
                healed.push((v, o, d));
            }
        }
    }
    if healed.is_empty() {
        return;
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for v in 0..net.verts.len() {
        groups.entry(uf.find(v)).or_default().push(v);
    }
    let mut map: HashMap<usize, usize> = HashMap::new();
    for (_, members) in groups {
        if members.len() < 2 {
            continue;
        }
        // anchor on a junction if the group has one (its position holds);
        // otherwise dead-ends meet at their centroid
        let rep = *members
            .iter()
            .max_by_key(|&&v| net.adj[v].len())
            .unwrap();
        if net.adj[rep].len() <= 1 {
            let cx = members.iter().map(|&v| net.verts[v].x).sum::<f64>() / members.len() as f64;
            let cy = members.iter().map(|&v| net.verts[v].y).sum::<f64>() / members.len() as f64;
            net.verts[rep] = Pt { x: cx, y: cy };
        }
        for &v in &members {
            if v != rep {
                map.insert(v, rep);
            }
        }
    }
    for &(v, o, d) in &healed {
        sum.endpoints_healed += 1;
        let mut way_ids = net.edges[net.adj[v][0]].way_ids.clone();
        if let Some(&e) = net.adj[o].first() {
            way_ids.extend_from_slice(&net.edges[e].way_ids);
        }
        way_ids.sort_unstable();
        way_ids.dedup();
        log.push(LogRow {
            rule_id: "R6.4".into(),
            osm_way_ids: way_ids,
            action: "endpoint_healed".into(),
            detail: format!("gap_m={d:.1}"),
            at: Some((net.verts[v].x, net.verts[v].y)),
        });
    }
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.4", log, sum);
}

/// R6.1: rings of junction=roundabout ways with diameter <= max collapse to their
/// centroid; larger rings (big rotundas) are kept and logged.
fn collapse_roundabouts(
    net: &mut Net,
    p: &Params,
    keep: &[crate::geo::Pt],
    log: &mut Vec<LogRow>,
    sum: &mut CleaningSummary,
) {
    let n = net.verts.len();
    let mut uf = Uf::new(n);
    let mut in_ring = vec![false; n];
    for (_, e) in net.alive_edges() {
        if e.roundabout {
            uf.union(e.a, e.b);
            in_ring[e.a] = true;
            in_ring[e.b] = true;
        }
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for v in 0..n {
        if in_ring[v] {
            let r = uf.find(v);
            groups.entry(r).or_default().push(v);
        }
    }
    let mut map: HashMap<usize, usize> = HashMap::new();
    for (_, members) in groups {
        let (mut minx, mut miny, mut maxx, mut maxy) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        for &v in &members {
            let q = net.verts[v];
            minx = minx.min(q.x);
            miny = miny.min(q.y);
            maxx = maxx.max(q.x);
            maxy = maxy.max(q.y);
        }
        let diam = ((maxx - minx).powi(2) + (maxy - miny).powi(2)).sqrt();
        let way_ids: Vec<i64> = net
            .alive_edges()
            .filter(|(_, e)| e.roundabout && members.contains(&e.a))
            .flat_map(|(_, e)| e.way_ids.clone())
            .collect();
        let cx = members.iter().map(|&v| net.verts[v].x).sum::<f64>() / members.len() as f64;
        let cy = members.iter().map(|&v| net.verts[v].y).sum::<f64>() / members.len() as f64;
        // L7: the analyst asked for this one to stay
        let tol = diam / 2.0 + 25.0;
        let spared = keep
            .iter()
            .any(|k| ((k.x - cx).powi(2) + (k.y - cy).powi(2)).sqrt() <= tol);
        if spared {
            log.push(LogRow {
                rule_id: "R6.1".into(),
                action: "roundabout_kept".into(),
                osm_way_ids: way_ids.clone(),
                detail: "kept at the analyst's request".into(),
                at: Some((cx, cy)),
            });
            continue;
        }
        if diam <= p.roundabout_max_d_m {
            let rep = members[0];
            net.verts[rep] = Pt { x: cx, y: cy };
            for &v in &members {
                if v != rep {
                    map.insert(v, rep);
                }
            }
            sum.roundabouts_collapsed += 1;
            log.push(LogRow {
                rule_id: "R6.1".into(),
                osm_way_ids: way_ids,
                action: "roundabout_collapsed".into(),
                detail: format!("diameter_m={:.1} members={}", diam, members.len()),
                at: Some((cx, cy)),
            });
        } else {
            sum.roundabouts_kept_large += 1;
            log.push(LogRow {
                rule_id: "R6.1".into(),
                osm_way_ids: way_ids,
                action: "roundabout_kept_large".into(),
                detail: format!("diameter_m={:.1} > max {:.0}", diam, p.roundabout_max_d_m),
                at: members.first().map(|&v| (net.verts[v].x, net.verts[v].y)),
            });
        }
    }
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.1", log, sum);
}

/// R6.2: opposing one-way parallel pairs sharing a name/ref merge to a centreline.
/// The name condition protects service roads (EDSA pattern) and fine parallel grids.
fn merge_twins(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    // spatial hash of candidate edge midpoints
    let cell = (p.twin_max_width_m * 4.0).max(50.0);
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    let cands: Vec<usize> = net
        .alive_edges()
        .filter(|(_, e)| e.oneway && !e.roundabout && !e.link && e.len() > 5.0)
        .map(|(i, _)| i)
        .collect();
    let mid = |e: &Edge| point_along(&e.poly, e.len() / 2.0);
    for &i in &cands {
        let m = mid(&net.edges[i]);
        grid.entry(((m.x / cell) as i64, (m.y / cell) as i64)).or_default().push(i);
    }
    let mut used = vec![false; net.edges.len()];
    let mut pairs: Vec<(usize, usize)> = Vec::new();
    for &i in &cands {
        if used[i] {
            continue;
        }
        let ei = &net.edges[i];
        let (li, mi) = (ei.len(), mid(ei));
        let bi = bearing(ei.poly[0], *ei.poly.last().unwrap());
        let (cx, cy) = ((mi.x / cell) as i64, (mi.y / cell) as i64);
        let mut best: Option<(usize, f64)> = None;
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &j in grid.get(&(cx + dx, cy + dy)).map(|v| v.as_slice()).unwrap_or(&[]) {
                    if j == i || used[j] || used[i] {
                        continue;
                    }
                    let ej = &net.edges[j];
                    let lj = ej.len();
                    let ratio = li.min(lj) / li.max(lj);
                    if ratio < p.twin_min_overlap {
                        continue;
                    }
                    let bj = bearing(ej.poly[0], *ej.poly.last().unwrap());
                    if ang_diff(bi, bj) < 180.0 - p.twin_max_bearing_diff_deg {
                        continue; // must be antiparallel
                    }
                    let sep = mid(ej).dist(&mi);
                    if sep > p.twin_max_width_m {
                        continue;
                    }
                    let name_match = match (&ei.name, &ej.name) {
                        (Some(a), Some(b)) => a == b,
                        (None, None) => ei.highway == ej.highway,
                        _ => false,
                    };
                    if !name_match {
                        continue;
                    }
                    if best.map(|(_, s)| sep < s).unwrap_or(true) {
                        best = Some((j, sep));
                    }
                }
            }
        }
        if let Some((j, _)) = best {
            used[i] = true;
            used[j] = true;
            pairs.push((i, j));
        }
    }

    if pairs.is_empty() {
        return;
    }
    // Merge endpoints: i runs a->b, j runs (antiparallel) so j.a pairs with i.b.
    let mut uf = Uf::new(net.verts.len());
    for &(i, j) in &pairs {
        let (ea, eb) = (&net.edges[i], &net.edges[j]);
        uf.union(ea.a, eb.b);
        uf.union(ea.b, eb.a);
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for v in 0..net.verts.len() {
        let r = uf.find(v);
        groups.entry(r).or_default().push(v);
    }
    let mut map: HashMap<usize, usize> = HashMap::new();
    for (rep, members) in groups {
        if members.len() < 2 {
            continue;
        }
        let cx = members.iter().map(|&v| net.verts[v].x).sum::<f64>() / members.len() as f64;
        let cy = members.iter().map(|&v| net.verts[v].y).sum::<f64>() / members.len() as f64;
        net.verts[rep] = Pt { x: cx, y: cy };
        for &v in &members {
            if v != rep {
                map.insert(v, rep);
            }
        }
    }
    // Build centrelines, retire the twins.
    let mut new_edges = Vec::new();
    for &(i, j) in &pairs {
        let (li, lj) = (net.edges[i].len(), net.edges[j].len());
        let nsamp = 8.max(net.edges[i].poly.len());
        let poly: Vec<Pt> = (0..nsamp)
            .map(|k| {
                let f = k as f64 / (nsamp - 1) as f64;
                let pi = point_along(&net.edges[i].poly, li * f);
                let pj = point_along(&net.edges[j].poly, lj * (1.0 - f));
                Pt { x: (pi.x + pj.x) / 2.0, y: (pi.y + pj.y) / 2.0 }
            })
            .collect();
        let mut way_ids = net.edges[i].way_ids.clone();
        way_ids.extend_from_slice(&net.edges[j].way_ids);
        way_ids.sort_unstable();
        way_ids.dedup();
        sum.twin_pairs_merged += 1;
        sum.twin_length_merged_m += li + lj;
        log.push(LogRow {
            rule_id: "R6.2".into(),
            osm_way_ids: way_ids.clone(),
            action: "twins_merged".into(),
            detail: format!(
                "name={:?} len_a={:.0} len_b={:.0}",
                net.edges[i].name.as_deref().unwrap_or("-"),
                li,
                lj
            ),
            at: net.edges[i].poly.first().map(|q| (q.x, q.y)),
        });
        new_edges.push(Edge {
            a: net.edges[i].a,
            b: net.edges[i].b,
            poly,
            way_ids,
            name: net.edges[i].name.clone(),
            highway: net.edges[i].highway.clone(),
            oneway: false,
            link: false,
            roundabout: false,
            level: 0,
            alive: true,
        });
        net.edges[i].alive = false;
        net.edges[j].alive = false;
    }
    net.edges.extend(new_edges);
    net.rebuild_adj();
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.2", log, sum);
}

/// R6.3: a short *_link is removed iff its two ends are also connected by a
/// short non-link path (the turn already exists after simplification).
fn remove_sliproads(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    let links: Vec<usize> = net
        .alive_edges()
        .filter(|(_, e)| e.link && e.len() < p.slip_max_len_m)
        .map(|(i, _)| i)
        .collect();
    for li in links {
        if !net.edges[li].alive {
            continue;
        }
        let (a, b) = (net.edges[li].a, net.edges[li].b);
        // Dijkstra-lite from a to b over non-link alive edges, budget 2 * context radius.
        let budget = 2.0 * p.slip_context_r_m;
        let mut dist: HashMap<usize, f64> = HashMap::new();
        dist.insert(a, 0.0);
        let mut frontier = vec![a];
        let mut reachable = false;
        while let Some(v) = frontier.pop() {
            let dv = dist[&v];
            for &ei in &net.adj[v] {
                if ei == li || !net.edges[ei].alive || net.edges[ei].link {
                    continue;
                }
                let o = net.edges[ei].other(v);
                let nd = dv + net.edges[ei].len();
                if nd <= budget && dist.get(&o).map(|&d| nd < d).unwrap_or(true) {
                    dist.insert(o, nd);
                    if o == b {
                        reachable = true;
                    }
                    frontier.push(o);
                }
            }
            if reachable {
                break;
            }
        }
        if reachable {
            sum.slip_roads_removed += 1;
            log.push(LogRow {
                rule_id: "R6.3".into(),
                osm_way_ids: net.edges[li].way_ids.clone(),
                action: "slip_road_removed".into(),
                detail: format!("len_m={:.0}", net.edges[li].len()),
                at: net.edges[li].poly.first().map(|q| (q.x, q.y)),
            });
            net.edges[li].alive = false;
        }
    }
    net.rebuild_adj();
}

/// R6.4a: iteratively trim dangling ends shorter than the threshold.
/// Real culs-de-sac (>= threshold) survive by construction.
fn trim_stubs(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    loop {
        let mut removed = false;
        for v in 0..net.verts.len() {
            if net.adj[v].len() != 1 {
                continue;
            }
            let ei = net.adj[v][0];
            if net.edges[ei].alive && net.edges[ei].len() < p.stub_max_len_m {
                sum.stubs_trimmed += 1;
                log.push(LogRow {
                    rule_id: "R6.4".into(),
                    osm_way_ids: net.edges[ei].way_ids.clone(),
                    action: "stub_trimmed".into(),
                    detail: format!("len_m={:.1}", net.edges[ei].len()),
                    at: Some((net.verts[v].x, net.verts[v].y)),
                });
                net.edges[ei].alive = false;
                removed = true;
            }
        }
        if !removed {
            break;
        }
        net.rebuild_adj();
    }
}

/// R6.4b: junction clusters (traffic-island confetti) within radius merge to centroid.
fn consolidate_junctions(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    let r = p.node_consolidate_r_m;
    let cell = r.max(1.0);
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    let junctions: Vec<usize> = (0..net.verts.len()).filter(|&v| net.adj[v].len() >= 3).collect();
    for &v in &junctions {
        let q = net.verts[v];
        grid.entry(((q.x / cell) as i64, (q.y / cell) as i64)).or_default().push(v);
    }
    let shares_level = |a: usize, b: usize| -> bool {
        net.adj[a]
            .iter()
            .filter(|&&ei| net.edges[ei].alive)
            .any(|&ea| {
                let la = net.edges[ea].level;
                net.adj[b].iter().any(|&eb| net.edges[eb].alive && net.edges[eb].level == la)
            })
    };
    let mut uf = Uf::new(net.verts.len());
    for &v in &junctions {
        let q = net.verts[v];
        let (cx, cy) = ((q.x / cell) as i64, (q.y / cell) as i64);
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &o in grid.get(&(cx + dx, cy + dy)).map(|g| g.as_slice()).unwrap_or(&[]) {
                    if o > v && net.verts[o].dist(&q) <= r && shares_level(v, o) {
                        uf.union(v, o);
                    }
                }
            }
        }
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for &v in &junctions {
        groups.entry(uf.find(v)).or_default().push(v);
    }
    let mut map: HashMap<usize, usize> = HashMap::new();
    for (_, members) in groups {
        if members.len() < 2 {
            continue;
        }
        let cx = members.iter().map(|&v| net.verts[v].x).sum::<f64>() / members.len() as f64;
        let cy = members.iter().map(|&v| net.verts[v].y).sum::<f64>() / members.len() as f64;
        let rep = members[0];
        net.verts[rep] = Pt { x: cx, y: cy };
        for &v in &members {
            if v != rep {
                map.insert(v, rep);
            }
        }
        sum.junction_clusters_consolidated += 1;
        log.push(LogRow {
            rule_id: "R6.4".into(),
            osm_way_ids: vec![],
            action: "junction_consolidated".into(),
            detail: format!("members={}", members.len()),
            at: Some((net.verts[rep].x, net.verts[rep].y)),
        });
    }
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.4", log, sum);
}
