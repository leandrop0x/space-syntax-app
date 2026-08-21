//! Network graph built from shared OSM nodes only — spec §5.
//! No planarization ever: two ways connect iff they share a node (R5.1).

use crate::geo::{polyline_len, Pt, UtmZone};
use crate::model::{Extract, Params};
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
    pub epsg: u32,
}

impl Net {
    pub fn from_extract(ex: &Extract, params: &Params, zone: UtmZone) -> (Net, BuildStats) {
        let node_pos: HashMap<i64, Pt> =
            ex.nodes.iter().map(|n| (n.id, zone.project(n.lat, n.lon))).collect();

        // Pass 1: classify ways, count node usage across included ways.
        let mut usage: HashMap<i64, u32> = HashMap::new();
        let mut included = Vec::new();
        let mut private_len = 0.0;
        let mut included_len = 0.0;
        let mut other_excluded = 0usize;
        for w in &ex.ways {
            match osm::classify(w, params) {
                Selection::Include => {
                    for nid in &w.nodes {
                        *usage.entry(*nid).or_insert(0) += 1;
                    }
                    included.push(w);
                }
                Selection::ExcludedPrivate => {
                    let pts: Vec<Pt> =
                        w.nodes.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                    private_len += polyline_len(&pts);
                }
                Selection::ExcludedOther => other_excluded += 1,
            }
        }

        // Pass 2: vertices = shared nodes (usage >= 2) or way endpoints; edges =
        // way spans between consecutive vertices, carrying full polyline geometry.
        let mut vert_of: HashMap<i64, usize> = HashMap::new();
        let mut verts: Vec<Pt> = Vec::new();
        let mut edges: Vec<Edge> = Vec::new();
        for w in included {
            let mut nodes = w.nodes.clone();
            if osm::oneway_reversed(&w.tags) {
                nodes.reverse();
            }
            let n = nodes.len();
            if n < 2 {
                continue;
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
                        *vert_of.entry(nid).or_insert_with(|| {
                            verts.push(p);
                            verts.len() - 1
                        })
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
        }

        let mut net = Net { verts, edges, adj: Vec::new() };
        net.rebuild_adj();
        // Smaller components are NOT dropped here: endpoint healing (R6.4c)
        // must get its chance to weld digitisation gaps first. clean() ends
        // with keep_largest_component, so analysis still sees one component.
        let stats = BuildStats {
            included_len_m: included_len,
            private_excluded_len_m: private_len,
            other_excluded_ways: other_excluded,
            components_dropped: 0,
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

    /// R5.4: keep only the largest connected component. Returns dropped count.
    pub fn keep_largest_component(&mut self) -> usize {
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
        if ncomp <= 1 {
            return 0;
        }
        let mut sizes = vec![0usize; ncomp];
        for e in self.edges.iter().filter(|e| e.alive) {
            sizes[comp[e.a]] += 1;
        }
        let best = sizes.iter().enumerate().max_by_key(|(_, s)| **s).map(|(i, _)| i).unwrap();
        for e in self.edges.iter_mut() {
            if e.alive && comp[e.a] != best {
                e.alive = false;
            }
        }
        self.rebuild_adj();
        ncomp - 1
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
