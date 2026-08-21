//! Automatic RCL cleaning — spec §6, applied in order:
//! 6.1 roundabouts -> 6.2 dual carriageways -> 6.3 slip roads -> 6.4 stubs & consolidation.
//! Every action is logged (R6.5). Parameters come from Params only (spec §0.1).

use crate::geo::{ang_diff, bearing, point_along, Pt};
use crate::graph::{Edge, Net};
use crate::model::{CleaningSummary, GraphVariant, LogRow, Params};
use std::collections::HashMap;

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
    let mut log = Vec::new();
    let mut sum = CleaningSummary::default();
    remove_duplicates(net, params, &mut log, &mut sum);
    collapse_roundabouts(net, params, &mut log, &mut sum);
    if params.variant == GraphVariant::Vehicular {
        // pedestrian keeps twins (each carriageway side is a distinct walking
        // space) and slip roads are irrelevant to foot movement
        if params.merge_twins {
            merge_twins(net, params, &mut log, &mut sum);
        }
        remove_sliproads(net, params, &mut log, &mut sum);
    }
    heal_endpoints(net, params, &mut log, &mut sum);
    trim_stubs(net, params, &mut log, &mut sum);
    consolidate_junctions(net, params, &mut log, &mut sum);
    net.merge_degree2();
    sum.components_dropped += net.keep_largest_component();
    (log, sum)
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
        });
    }
}

/// R6.0 (after esstoolkit clean_dupl): parallel edges joining the same vertex
/// pair with near-equal length are digitisation duplicates - keep the shortest.
/// Distinct-length parallels (real loops, crescents) are kept.
fn remove_duplicates(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
    let mut by_pair: HashMap<(usize, usize), Vec<usize>> = HashMap::new();
    for (i, e) in net.alive_edges() {
        let key = (e.a.min(e.b), e.a.max(e.b));
        by_pair.entry(key).or_default().push(i);
    }
    for (_, group) in by_pair {
        if group.len() < 2 {
            continue;
        }
        let mut lens: Vec<(f64, usize)> =
            group.iter().map(|&i| (net.edges[i].len(), i)).collect();
        lens.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap());
        let min_len = lens[0].0;
        for &(len, i) in &lens[1..] {
            if (len - min_len).abs() <= p.snap_tolerance_m {
                sum.duplicates_removed += 1;
                log.push(LogRow {
                    rule_id: "R6.0".into(),
                    osm_way_ids: net.edges[i].way_ids.clone(),
                    action: "duplicate_removed".into(),
                    detail: format!("len_m={len:.1} kept_len_m={min_len:.1}"),
                });
                net.edges[i].alive = false;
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
        // welding to the far end of the dangle's own edge would self-loop it
        let own_other = net.edges[net.adj[v][0]].other(v);
        let q = net.verts[v];
        let (cx, cy) = ((q.x / cell) as i64, (q.y / cell) as i64);
        let mut best: Option<(usize, f64)> = None;
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &o in grid.get(&(cx + dx, cy + dy)).map(|g| g.as_slice()).unwrap_or(&[]) {
                    if o == v || o == own_other {
                        continue;
                    }
                    let d = net.verts[o].dist(&q);
                    if d <= r && best.map(|(_, bd)| d < bd).unwrap_or(true) {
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
    let mut groups: HashMap<usize, Vec<usize>> = HashMap::new();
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
        });
    }
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.4", log, sum);
}

/// R6.1: rings of junction=roundabout ways with diameter <= max collapse to their
/// centroid; larger rings (big rotundas) are kept and logged.
fn collapse_roundabouts(net: &mut Net, p: &Params, log: &mut Vec<LogRow>, sum: &mut CleaningSummary) {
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
    let mut groups: HashMap<usize, Vec<usize>> = HashMap::new();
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
        if diam <= p.roundabout_max_d_m {
            let cx = members.iter().map(|&v| net.verts[v].x).sum::<f64>() / members.len() as f64;
            let cy = members.iter().map(|&v| net.verts[v].y).sum::<f64>() / members.len() as f64;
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
            });
        } else {
            sum.roundabouts_kept_large += 1;
            log.push(LogRow {
                rule_id: "R6.1".into(),
                osm_way_ids: way_ids,
                action: "roundabout_kept_large".into(),
                detail: format!("diameter_m={:.1} > max {:.0}", diam, p.roundabout_max_d_m),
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
    let mut groups: HashMap<usize, Vec<usize>> = HashMap::new();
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
    let mut uf = Uf::new(net.verts.len());
    for &v in &junctions {
        let q = net.verts[v];
        let (cx, cy) = ((q.x / cell) as i64, (q.y / cell) as i64);
        for dx in -1..=1 {
            for dy in -1..=1 {
                for &o in grid.get(&(cx + dx, cy + dy)).map(|g| g.as_slice()).unwrap_or(&[]) {
                    if o > v && net.verts[o].dist(&q) <= r {
                        uf.union(v, o);
                    }
                }
            }
        }
    }
    let mut groups: HashMap<usize, Vec<usize>> = HashMap::new();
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
        });
    }
    let dropped = net.contract(&map);
    log_contract_drops(dropped, "R6.4", log, sum);
}
