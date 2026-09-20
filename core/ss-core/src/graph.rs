//! Network graph built from shared OSM nodes only — spec §5.
//! No planarization ever: two ways connect iff they share a node (R5.1).

use crate::geo::{polyline_len, Pt, UtmZone};
use crate::model::{Extract, Params, RawWay};
use crate::osm::{self, Selection};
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
    pub epsg: u32,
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

impl Net {
    /// ORACLE RIG ONLY: cut every edge at each of its bends, so the network is
    /// made of straight legs.
    ///
    /// This adopts depthmapX's segment definition for the duration of a
    /// validation run. depthmapX splits a polyline at every vertex, creating a
    /// segment and a node there; spec R7.1 deliberately does not, keeping a
    /// polyline between junctions as one segment. On real OSM data that is not a
    /// detail -- 2,422 of Alabang's 5,137 segments are bent.
    ///
    /// The previous approach went the other way, flattening our polylines to
    /// chords, and that destroyed real information: 105 pairs of streets that
    /// bow apart became coincident lines, and 30 closed loops became
    /// zero-length. Splitting up loses nothing.
    pub fn split_at_bends(&mut self) {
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
        // happened to share one. depthmapX collapses coincident lines on import,
        // so leaving them would give us one segment more than the oracle -- which
        // is exactly the residual difference the rig reported.
        let mut seen: std::collections::HashSet<(i64, i64, i64, i64)> =
            std::collections::HashSet::new();
        let q = |v: f64| (v * 100.0).round() as i64; // centimetre grid
        for ei in 0..self.edges.len() {
            if !self.edges[ei].alive {
                continue;
            }
            let p = &self.edges[ei].poly;
            let (a, b) = (p[0], p[p.len() - 1]);
            let mut k = (q(a.x), q(a.y), q(b.x), q(b.y));
            if (k.0, k.1) > (k.2, k.3) {
                k = (k.2, k.3, k.0, k.1);
            }
            if !seen.insert(k) {
                self.edges[ei].alive = false;
            }
        }
        self.rebuild_adj();
    }

    pub fn from_extract(ex: &Extract, params: &Params, zone: UtmZone) -> (Net, BuildStats) {
        let node_pos: HashMap<i64, Pt> =
            ex.nodes.iter().map(|n| (n.id, zone.project(n.lat, n.lon))).collect();
        Net::from_ways(node_pos, params, zone, |cb| {
            for w in &ex.ways {
                cb(w);
            }
        })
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
        let meta = stream_extract(
            path,
            |n| {
                node_pos.insert(n.id, zone.project(n.lat, n.lon));
            },
            |_w| {},
        )?;
        let mut err: Option<String> = None;
        let (net, stats) = Net::from_ways(node_pos, params, zone, |cb| {
            if let Err(e) = stream_extract(path, |_n| {}, |w| cb(&w)) {
                err = Some(e);
            }
        });
        match err {
            Some(e) => Err(e),
            None => Ok((net, stats, meta)),
        }
    }

    /// The shared builder. `ways` is called once per pass and must present the
    /// same ways each time; it is invoked twice, because deciding where to cut
    /// a way into edges needs the whole network's node-sharing counts first.
    fn from_ways(
        node_pos: HashMap<i64, Pt>,
        params: &Params,
        zone: UtmZone,
        mut ways: impl FnMut(&mut dyn FnMut(&RawWay)),
    ) -> (Net, BuildStats) {
        // Pass 1: classify ways, count node usage across included ways.
        let mut usage: HashMap<i64, u32> = HashMap::new();
        let mut private_len = 0.0;
        let mut included_len = 0.0;
        let mut other_excluded = 0usize;
        let mut sidewalk_excluded_len = 0.0;
        // Fix 6b: nodes that belonged to an excluded sidewalk/crossing, so a
        // kept dead end left there can get the wider 15 m orphan search.
        let mut sidewalk_orphan_nodes: std::collections::HashSet<i64> = std::collections::HashSet::new();
        ways(&mut |w: &RawWay| match osm::classify(w, params) {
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
            Selection::ExcludedOther => other_excluded += 1,
        });

        // Pass 2: vertices = shared nodes (usage >= 2) or way endpoints; edges =
        // way spans between consecutive vertices, carrying full polyline geometry.
        let mut vert_of: HashMap<i64, usize> = HashMap::new();
        let mut verts: Vec<Pt> = Vec::new();
        let mut edges: Vec<Edge> = Vec::new();
        let mut orphan_verts: std::collections::HashSet<usize> = std::collections::HashSet::new();
        ways(&mut |w: &RawWay| {
            if osm::classify(w, params) != Selection::Include {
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
        // Smaller components are NOT dropped here: endpoint healing (R6.4c)
        // must get its chance to weld digitisation gaps first. clean() ends
        // with finalize_topology, so analysis sees the pieces the variant keeps.
        let stats = BuildStats {
            included_len_m: included_len,
            private_excluded_len_m: private_len,
            other_excluded_ways: other_excluded,
            components_dropped: 0,
            sidewalks_excluded_len_m: sidewalk_excluded_len,
            sidewalk_orphan_verts: orphan_verts,
            epsg: zone.epsg(),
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
    /// study (`study = Some((pin, study_radius_m))`, tested the same way
    /// `export::in_study_flags` tests a segment: midpoint within radius of
    /// the pin) cannot change any in-study number — it has no path to one —
    /// so it is dropped too, reported separately as "outside the study"
    /// rather than folded into the short-piece count. `study = None` (or the
    /// vehicular caller, which never passes it) keeps V1b out of the count
    /// entirely, matching pre-V1b behaviour.
    pub fn keep_pieces_by_length(&mut self, min_len_m: f64, study: Option<(Pt, f64)>) -> PieceKeepResult {
        let (comp, ncomp) = self.connected_components();
        if ncomp == 0 {
            return PieceKeepResult::default();
        }
        let mut lens = vec![0.0f64; ncomp];
        let mut touches_study = vec![study.is_none(); ncomp];
        for e in self.edges.iter().filter(|e| e.alive) {
            let c = comp[e.a];
            lens[c] += e.len();
            if let Some((pin, r)) = study {
                if !touches_study[c] {
                    let mid = crate::geo::point_along(&e.poly, e.len() / 2.0);
                    touches_study[c] = mid.dist(&pin) <= r;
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
                if let Some(p) = e.poly.first_mut() {
                    *p = self.verts[na];
                }
            }
            if let Some(&nb) = map.get(&e.b) {
                e.b = nb;
                remapped = true;
                if let Some(p) = e.poly.last_mut() {
                    *p = self.verts[nb];
                }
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
