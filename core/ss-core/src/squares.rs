//! Squares — spec §2 S1-S3, §6 V2/V3 (punchlist P21, step 2).
//!
//! S1 (keep every drawn path across a square) needs no code: once a
//! pedestrian area's ring exists in the graph at all, the ordinary
//! pedestrian selection already keeps any line crossing it. This module is
//! S2 (join a square's unserved entrances) and change H's relation-ring
//! assembly (S3) — the only place in the engine that does either. Pedestrian
//! branch only; a square is correctly a void for cars (`osm::classify`'s
//! own early return, unchanged).

use std::collections::{HashMap, HashSet};

use crate::geo::{
    point_in_polygon, point_seg_dist, polygon_centroid, polyline_len, ring_arc_dist,
    scanline_interior_point, strictly_inside, Pt,
};
use crate::graph::Net;
use crate::model::{LogRow, RawRelation, RawWay, Tags};

/// Change A's disjoint negative id spaces — never reachable by negating a
/// real (always positive) OSM id, unlike the withdrawn `-(-R) = +R` scheme.
const RELATION_RING_BASE: i64 = 1_000_000_000_000;
const WAY_SPOKE_BASE: i64 = 2_000_000_000_000;
const RELATION_SPOKE_BASE: i64 = 3_000_000_000_000;

/// Change C's interior buffer and change D's minimum useful spoke: a point
/// on the ring, or a hair's breadth inside it, is not "interior".
const INTERIOR_BUFFER_M: f64 = 0.5;
/// Change B: entries within this far apart, measured along the ring, are
/// one entry.
const ENTRY_GROUP_ARC_M: f64 = 5.0;
/// Change D: how many interior-line candidates a group tries before giving
/// up and logging `square_entry_unjoined`.
const MAX_SPOKE_RETRIES: usize = 3;

// ---------------------------------------------------------------------------
// S3 / change H: relation ring assembly — the ONLY place in the engine (or
// any fetch tool) that ever does this. Everything upstream (ss-cli,
// overpass.dart, build_cells.py) just carries raw relations + member ways
// through unassembled.
// ---------------------------------------------------------------------------

/// Every way id referenced as an `outer`/`inner` member of a candidate
/// multipolygon relation — callers (the streaming and in-memory loaders)
/// use this to know which ways' node lists they actually need to hold onto.
pub fn needed_member_way_ids(relations: &[RawRelation]) -> HashSet<i64> {
    relations
        .iter()
        .filter(|r| is_square_relation(r))
        .flat_map(|r| r.members.iter().filter(|m| m.type_ == "way").map(|m| m.ref_))
        .collect()
}

fn is_square_relation(r: &RawRelation) -> bool {
    match r.tags.r#type.as_deref() {
        Some("multipolygon") => true,
        Some(_) => false,
        // real data is not always perfectly tagged: an untyped relation is
        // still treated as a multipolygon if every member's role is one
        // this simple ring-assembly can handle
        None => !r.members.is_empty()
            && r.members.iter().all(|m| m.role == "outer" || m.role == "inner"),
    }
}

/// Step 2b #4: a relation's own id, offset per extra outer ring beyond the
/// first, so several disjoint outer rings in ONE relation (real OSM data —
/// an archipelago of paved areas grouped under one multipolygon) each get
/// their own disjoint synthetic id instead of colliding. `square_spoke_id`
/// recovers this same offset id from a ring's own (already-offset) id, so
/// nothing downstream needs to know a relation ever had more than one ring.
const MULTI_RING_STRIDE: i64 = 10_000_000_000;

/// S3/change H: flatten every multipolygon relation's `outer` members into
/// one synthetic, closed `RawWay` per CLOSED ring found (a relation with
/// several disjoint outer rings — step 2b #4 — produces several synthetic
/// ways, ids `-(10^12 + relation_id + ring_index * 10^10)`,
/// `highway=pedestrian`, `area=yes`), given the node lists of just the
/// member ways it needs (`way_nodes`, keyed by way id — callers build this
/// from `needed_member_way_ids`). Outer members are chained regardless of
/// which direction OSM happened to store them in (a piece is reversed
/// whenever that is what closes the ring). Whatever is left over after
/// every closable ring has been taken — a dangling chain, an isolated
/// member sharing no endpoint with anything else — is skipped and logged
/// with the specifics (how many outer members, how many rings closed, how
/// many pieces never found a partner), never guessed at.
pub fn assemble_relations(
    relations: &[RawRelation],
    way_nodes: &HashMap<i64, Vec<i64>>,
) -> (Vec<RawWay>, Vec<LogRow>, usize) {
    let mut synthetic = Vec::new();
    let mut log = Vec::new();
    let mut unchainable = 0usize;
    for rel in relations {
        if !is_square_relation(rel) {
            continue;
        }
        let outer_members: Vec<&Vec<i64>> = rel
            .members
            .iter()
            .filter(|m| m.type_ == "way" && m.role == "outer")
            .filter_map(|m| way_nodes.get(&m.ref_))
            .collect();
        if outer_members.is_empty() {
            continue; // nothing fetched for this relation yet; not an error
        }
        let (rings, leftover) = chain_rings(&outer_members);
        for (idx, ring) in rings.iter().enumerate() {
            let mut tags = Tags::default();
            tags.highway = Some("pedestrian".to_string());
            tags.area = Some("yes".to_string());
            if let Some(name) = rel.tags.name.clone() {
                tags.name = Some(name);
            }
            let effective_id = rel.id + idx as i64 * MULTI_RING_STRIDE;
            synthetic.push(RawWay {
                id: -(RELATION_RING_BASE + effective_id),
                nodes: ring.clone(),
                tags,
            });
        }
        if leftover > 0 {
            unchainable += 1;
            log.push(LogRow {
                rule_id: "R-AREA".into(),
                osm_way_ids: vec![rel.id],
                action: "relation_square_unchainable".into(),
                detail: format!(
                    "relation {}: {} outer member(s), {} ring(s) closed, {} piece(s) never found a matching endpoint",
                    rel.id, outer_members.len(), rings.len(), leftover
                ),
                at: None,
            });
        }
    }
    (synthetic, log, unchainable)
}

/// Chain a relation's outer-member node-id lists into as many closed rings
/// as they form, reversing a piece whenever that is what its neighbour
/// needs to close (OSM stores no direction convention for these). Greedy:
/// starts a ring from an unused piece and keeps extending it from whichever
/// remaining piece shares its open end, in either orientation, until it
/// closes or nothing more matches. Correct for the real shapes this sees —
/// one ring per relation (by far the common case) or a handful of
/// genuinely disjoint rings (an archipelago) — because pieces belonging to
/// different physical rings never share an endpoint with each other.
/// Returns (closed rings found, pieces left over that never closed).
fn chain_rings(members: &[&Vec<i64>]) -> (Vec<Vec<i64>>, usize) {
    let mut remaining: Vec<Vec<i64>> =
        members.iter().filter(|m| m.len() >= 2).map(|m| (*m).clone()).collect();
    let mut rings = Vec::new();
    let mut leftover = 0usize;
    while let Some(start) = remaining.pop() {
        let mut ring = start;
        loop {
            if ring.len() >= 4 && ring.first() == ring.last() {
                break;
            }
            let tail = *ring.last().unwrap();
            let Some(pos) = remaining
                .iter()
                .position(|m| *m.first().unwrap() == tail || *m.last().unwrap() == tail)
            else {
                break;
            };
            let mut next = remaining.remove(pos);
            if *next.first().unwrap() != tail {
                next.reverse();
            }
            ring.extend_from_slice(&next[1..]);
        }
        if ring.len() >= 4 && ring.first() == ring.last() {
            rings.push(ring);
        } else {
            leftover += 1;
        }
    }
    (rings, leftover)
}

// ---------------------------------------------------------------------------
// S2: joining a square's unserved entrances.
// ---------------------------------------------------------------------------

/// A pedestrian area collected during the builder's classification pass —
/// `id` is the (possibly synthetic, change H) way id, `ring` its closed
/// node-id sequence (first == last).
pub struct AreaWay {
    pub id: i64,
    pub ring: Vec<i64>,
    /// The way's (or, for a relation ring, the relation's own) `name` tag —
    /// carried through only for step 2b #5's census, so a human can look a
    /// square up on a map afterward. Never read by `process_squares` itself.
    pub name: Option<String>,
}

/// Tiny union-find, local to entry grouping (change B) — `clean.rs`'s own
/// `Uf` is private to that module and this is a different, smaller use.
struct Uf {
    parent: Vec<usize>,
}
impl Uf {
    fn new(n: usize) -> Uf {
        Uf { parent: (0..n).collect() }
    }
    fn find(&mut self, x: usize) -> usize {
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

struct Entry {
    ring_idx: usize,
    vert: usize,
    pt: Pt,
}

/// S2's own summary — folded into `CleaningSummary` by the caller (which
/// already owns the log and knows the rule ids), kept separate here so the
/// pure geometry/grouping logic has no dependency on the wider model.
#[derive(Default)]
pub struct SquaresResult {
    pub squares_found: usize,
    pub squares_zero_entries: usize,
    pub squares_sharing_an_edge: usize,
    pub entries_joined: usize,
    pub entries_unjoined: usize,
}

/// Runs after the base pedestrian network is built (`Net`'s vertices/edges
/// from ordinary `Include` ways) and `net.rebuild_adj()` has been called —
/// squares need real edge geometry to test interior-ness against (§3.1 of
/// the design), which does not exist until edges do.
///
/// `vert_of` maps every OSM node id that became a graph vertex to its index
/// — exactly the map the builder's Pass 2 already keeps.
pub fn process_squares(
    net: &mut Net,
    node_pos: &HashMap<i64, Pt>,
    vert_of: &HashMap<i64, usize>,
    areas: &[AreaWay],
    log: &mut Vec<LogRow>,
) -> SquaresResult {
    let mut result = SquaresResult::default();
    if areas.is_empty() {
        return result;
    }
    result.squares_found = areas.len();

    struct Square<'a> {
        id: i64,
        ring_ids: &'a [i64],
        ring_pts: Vec<Pt>,
        bbox: (f64, f64, f64, f64),
    }
    let squares: Vec<Square> = areas
        .iter()
        .filter_map(|a| {
            let ring_pts: Vec<Pt> = a.ring.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if ring_pts.len() < 4 {
                return None;
            }
            let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in &ring_pts {
                x0 = x0.min(p.x);
                y0 = y0.min(p.y);
                x1 = x1.max(p.x);
                y1 = y1.max(p.y);
            }
            Some(Square { id: a.id, ring_ids: &a.ring, ring_pts, bbox: (x0, y0, x1, y1) })
        })
        .collect();

    result.squares_sharing_an_edge = count_shared_edges(&squares.iter().map(|s| s.ring_pts.clone()).collect::<Vec<_>>());

    for sq in &squares {
        // Entries: ring node ids that are ALSO a graph vertex touched by
        // some kept edge. An Area way never calls `vid()` for its own
        // nodes (§ Pass 2), so a ring node only ever enters `vert_of` via a
        // DIFFERENT kept line — exactly the entry definition.
        let entries: Vec<Entry> = sq
            .ring_ids
            .iter()
            .take(sq.ring_ids.len().saturating_sub(1)) // skip the closing duplicate
            .enumerate()
            .filter_map(|(idx, nid)| {
                let &vi = vert_of.get(nid)?;
                if net.adj.get(vi).map(|a| a.is_empty()).unwrap_or(true) {
                    return None;
                }
                Some(Entry { ring_idx: idx, vert: vi, pt: sq.ring_pts[idx] })
            })
            .collect();
        if entries.is_empty() {
            result.squares_zero_entries += 1;
            continue;
        }

        let interior_verts = interior_line_vertices(net, &sq.ring_pts, sq.bbox);

        for group in group_entries(net, &entries, &sq.ring_pts) {
            let served = group.iter().any(|e| interior_verts.contains(&e.vert));
            if served {
                continue; // S1 already carries it
            }
            // representative: whichever group member ends up nearest the
            // chosen target, decided inside try_join
            match try_join(net, node_pos, &group, &interior_verts, &sq.ring_pts) {
                Some((rep, target_vert, target_pt, detail)) => {
                    let spoke_id = square_spoke_id(sq.id);
                    let len = rep.pt.dist(&target_pt);
                    let a = rep.vert;
                    let b = target_vert;
                    net.edges.push(crate::graph::Edge {
                        a,
                        b,
                        poly: vec![rep.pt, target_pt],
                        way_ids: vec![spoke_id],
                        name: None,
                        highway: "pedestrian".into(),
                        oneway: false,
                        link: false,
                        roundabout: false,
                        level: 0,
                        alive: true,
                    });
                    result.entries_joined += 1;
                    let mid = Pt { x: (rep.pt.x + target_pt.x) / 2.0, y: (rep.pt.y + target_pt.y) / 2.0 };
                    log.push(LogRow {
                        rule_id: "R-AREA".into(),
                        osm_way_ids: vec![spoke_id],
                        action: "square_entry_joined".into(),
                        detail: format!("{detail} gap_m={len:.1}"),
                        at: Some((mid.x, mid.y)),
                    });
                }
                None => {
                    result.entries_unjoined += 1;
                    let at = group[0].pt;
                    log.push(LogRow {
                        rule_id: "R-AREA".into(),
                        osm_way_ids: vec![sq.id],
                        action: "square_entry_unjoined".into(),
                        detail: "no candidate spoke stayed inside the square".into(),
                        at: Some((at.x, at.y)),
                    });
                }
            }
        }
    }
    net.rebuild_adj();
    result
}

/// Step 2b #5: MEASURE ONLY — characterises squares for the owner's own
/// review (area, compactness, distance to the nearest kept line, zero-
/// entrance and edge-sharing). Never consulted by `process_squares` itself
/// and never changes engine behaviour; only a reporting tool reads this.
/// Call with the `Net` `Net::from_extract`/`from_extract_file` already
/// returned — squares' own spokes, if any, exist as edges there already,
/// and are deliberately excluded from the "kept line" distance query below
/// (a square must never be measured as close to a line that is only its
/// own synthetic entrance).
#[derive(Debug, Clone)]
pub struct SquareCensusRow {
    pub id: i64,
    pub name: Option<String>,
    pub area_m2: f64,
    pub perimeter_m: f64,
    /// perimeter^2 / (4*pi*area): 1.0 for a circle, higher the more
    /// elongated or irregular the ring.
    pub compactness: f64,
    pub zero_entries: bool,
    pub shares_an_edge: bool,
    /// Metres from the ring's own boundary to the nearest ordinary kept
    /// line anywhere in the network (0.0 once an entry already shares a
    /// node with one — true of every non-zero-entrance square).
    pub dist_to_nearest_kept_line_m: f64,
    pub centroid: Pt,
}

pub fn census(
    net: &Net,
    node_pos: &HashMap<i64, Pt>,
    vert_of: &HashMap<i64, usize>,
    areas: &[AreaWay],
) -> Vec<SquareCensusRow> {
    struct R<'a> {
        id: i64,
        name: &'a Option<String>,
        pts: Vec<Pt>,
        ring_ids: &'a [i64],
        bbox: (f64, f64, f64, f64),
    }
    let rings: Vec<R> = areas
        .iter()
        .filter_map(|a| {
            let pts: Vec<Pt> = a.ring.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if pts.len() < 4 {
                return None;
            }
            let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in &pts {
                x0 = x0.min(p.x);
                y0 = y0.min(p.y);
                x1 = x1.max(p.x);
                y1 = y1.max(p.y);
            }
            Some(R { id: a.id, name: &a.name, pts, ring_ids: &a.ring, bbox: (x0, y0, x1, y1) })
        })
        .collect();

    // "Kept" = an ordinary mapped edge, never a square's own synthetic
    // spoke (always a single negative way id at this stage — merge_degree2,
    // the only thing that ever combines several way ids onto one edge,
    // hasn't run yet on the `Net` this is meant to be called with).
    let kept_edges: Vec<&crate::graph::Edge> = net
        .edges
        .iter()
        .filter(|e| e.alive && e.way_ids.first().copied().unwrap_or(-1) >= 0)
        .collect();

    rings
        .iter()
        .map(|r| {
            let perimeter = polyline_len(&r.pts);
            let area = shoelace_area(&r.pts);
            let compactness = if area > 1e-6 {
                (perimeter * perimeter) / (4.0 * std::f64::consts::PI * area)
            } else {
                f64::INFINITY
            };
            let zero_entries = !r
                .ring_ids
                .iter()
                .take(r.ring_ids.len().saturating_sub(1))
                .any(|nid| {
                    vert_of
                        .get(nid)
                        .map(|&vi| net.adj.get(vi).map(|a| !a.is_empty()).unwrap_or(false))
                        .unwrap_or(false)
                });
            let shares_an_edge =
                rings.iter().any(|o| o.id != r.id && rings_share_an_edge(&r.pts, &o.pts));
            let dist = if zero_entries {
                let (bx0, by0, bx1, by1) = r.bbox;
                let pad = 200.0; // generous local search radius, metres
                kept_edges
                    .iter()
                    .filter(|e| {
                        let (mut ex0, mut ey0, mut ex1, mut ey1) =
                            (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
                        for p in &e.poly {
                            ex0 = ex0.min(p.x);
                            ey0 = ey0.min(p.y);
                            ex1 = ex1.max(p.x);
                            ey1 = ey1.max(p.y);
                        }
                        !(ex1 < bx0 - pad || ex0 > bx1 + pad || ey1 < by0 - pad || ey0 > by1 + pad)
                    })
                    .flat_map(|e| e.poly.windows(2))
                    .map(|w| {
                        r.pts.iter().map(|&p| point_seg_dist(p, w[0], w[1])).fold(f64::MAX, f64::min)
                    })
                    .fold(f64::MAX, f64::min)
            } else {
                0.0
            };
            SquareCensusRow {
                id: r.id,
                name: r.name.clone(),
                area_m2: area,
                perimeter_m: perimeter,
                compactness,
                zero_entries,
                shares_an_edge,
                dist_to_nearest_kept_line_m: dist,
                centroid: polygon_centroid(&r.pts),
            }
        })
        .collect()
}

fn shoelace_area(ring: &[Pt]) -> f64 {
    let n = ring.len();
    let mut area = 0.0;
    let mut j = n - 1;
    for i in 0..n {
        area += ring[j].x * ring[i].y - ring[i].x * ring[j].y;
        j = i;
    }
    (area / 2.0).abs()
}

fn square_spoke_id(area_id: i64) -> i64 {
    if area_id < 0 {
        // a relation-derived ring: id = -(RELATION_RING_BASE + R)
        let r = -area_id - RELATION_RING_BASE;
        -(RELATION_SPOKE_BASE + r)
    } else {
        -(WAY_SPOKE_BASE + area_id)
    }
}

/// Change C: vertices belonging to an edge with at least one segment
/// midpoint strictly inside the ring (>= 0.5 m from it). A bbox pre-filter
/// keeps this affordable on a large network with few, small squares.
fn interior_line_vertices(net: &Net, ring: &[Pt], bbox: (f64, f64, f64, f64)) -> HashSet<usize> {
    let mut out = HashSet::new();
    let (bx0, by0, bx1, by1) = bbox;
    for e in net.edges.iter().filter(|e| e.alive) {
        let (mut ex0, mut ey0, mut ex1, mut ey1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        for p in &e.poly {
            ex0 = ex0.min(p.x);
            ey0 = ey0.min(p.y);
            ex1 = ex1.max(p.x);
            ey1 = ey1.max(p.y);
        }
        if ex1 < bx0 || ex0 > bx1 || ey1 < by0 || ey0 > by1 {
            continue;
        }
        let is_interior = e.poly.windows(2).any(|w| {
            let mid = Pt { x: (w[0].x + w[1].x) / 2.0, y: (w[0].y + w[1].y) / 2.0 };
            strictly_inside(mid, ring, INTERIOR_BUFFER_M)
        });
        if is_interior {
            out.insert(e.a);
            out.insert(e.b);
        }
    }
    out
}

/// Change B: union entries touched by the same kept way, or within 5 m of
/// each other along the ring — either relation merges two entries into one
/// group. Deterministic order (sorted by node id, per the brief).
fn group_entries<'a>(net: &Net, entries: &'a [Entry], ring: &[Pt]) -> Vec<Vec<&'a Entry>> {
    let n = entries.len();
    let touching: Vec<HashSet<i64>> = entries
        .iter()
        .map(|e| {
            net.adj[e.vert]
                .iter()
                .filter(|&&ei| net.edges[ei].alive)
                .flat_map(|&ei| net.edges[ei].way_ids.iter().copied())
                .collect()
        })
        .collect();
    let mut uf = Uf::new(n);
    for i in 0..n {
        for j in (i + 1)..n {
            let same_way = touching[i].intersection(&touching[j]).next().is_some();
            let close = ring_arc_dist(ring, entries[i].ring_idx, entries[j].ring_idx) <= ENTRY_GROUP_ARC_M;
            if same_way || close {
                uf.union(i, j);
            }
        }
    }
    let mut groups: HashMap<usize, Vec<&Entry>> = HashMap::new();
    for i in 0..n {
        let r = uf.find(i);
        groups.entry(r).or_default().push(&entries[i]);
    }
    let mut out: Vec<Vec<&Entry>> = groups.into_values().collect();
    out.sort_by_key(|g| g.iter().map(|e| e.pt.x.to_bits() ^ e.pt.y.to_bits()).min().unwrap_or(0));
    out
}

/// Change D: try the nearest interior-line node, then the next-nearest, up
/// to three, keeping only a candidate whose spoke (sampled at its quarter
/// points) stays inside the square the whole way. Falls back to the single
/// interior-point target (centroid, or change E's scanline point) when the
/// square has no interior line at all. Returns
/// (representative entry, target vertex, target point, log-detail mode).
fn try_join<'a>(
    net: &mut Net,
    node_pos: &HashMap<i64, Pt>,
    group: &[&'a Entry],
    interior_verts: &HashSet<usize>,
    ring: &[Pt],
) -> Option<(&'a Entry, usize, Pt, &'static str)> {
    if !interior_verts.is_empty() {
        // candidates: (vertex, point), sorted by distance to the group's
        // OWN nearest member (ties broken by vertex index for determinism)
        let mut candidates: Vec<(usize, Pt, f64, &Entry)> = interior_verts
            .iter()
            .filter_map(|&vi| {
                let p = net.verts[vi];
                let (rep, d) = group
                    .iter()
                    .map(|e| (*e, e.pt.dist(&p)))
                    .min_by(|a, b| a.1.partial_cmp(&b.1).unwrap())?;
                Some((vi, p, d, rep))
            })
            .collect();
        candidates.sort_by(|a, b| a.2.partial_cmp(&b.2).unwrap().then(a.0.cmp(&b.0)));
        for (vi, p, _d, rep) in candidates.into_iter().take(MAX_SPOKE_RETRIES) {
            if spoke_stays_inside(rep.pt, p, ring) {
                return Some((rep, vi, p, "star to interior node"));
            }
        }
        return None;
    }
    // no interior line: single target, the interior point (E)
    let (target, mode) = interior_point(ring);
    let rep = group
        .iter()
        .min_by(|a, b| a.pt.dist(&target).partial_cmp(&b.pt.dist(&target)).unwrap())
        .copied()?;
    if !spoke_stays_inside(rep.pt, target, ring) {
        return None;
    }
    // the interior point is not an existing OSM node - allocate a new vertex
    let vi = net.verts.len();
    net.verts.push(target);
    net.adj.push(Vec::new());
    let _ = node_pos; // kept in the signature for symmetry/future use
    Some((rep, vi, target, mode))
}

/// Change D: quarter-point sampling — a straight spoke that leaves the
/// square (a concave notch between the group and the target) fails here.
fn spoke_stays_inside(a: Pt, b: Pt, ring: &[Pt]) -> bool {
    for f in [0.25, 0.5, 0.75] {
        let p = Pt { x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f };
        if !point_in_polygon(p, ring) {
            return false;
        }
    }
    true
}

/// Change E: centroid first, then the scanline midpoint, then (last resort)
/// the ring node nearest the bbox centre.
fn interior_point(ring: &[Pt]) -> (Pt, &'static str) {
    let c = polygon_centroid(ring);
    if strictly_inside(c, ring, INTERIOR_BUFFER_M) {
        return (c, "star to centroid");
    }
    if let Some(p) = scanline_interior_point(ring) {
        if strictly_inside(p, ring, INTERIOR_BUFFER_M) {
            return (p, "star to scanline midpoint");
        }
    }
    let (mut y0, mut y1) = (f64::MAX, f64::MIN);
    for p in ring {
        y0 = y0.min(p.y);
        y1 = y1.max(p.y);
    }
    let bbox_c = Pt { x: (ring.iter().map(|p| p.x).fold(f64::MAX, f64::min)
        + ring.iter().map(|p| p.x).fold(f64::MIN, f64::max)) / 2.0, y: (y0 + y1) / 2.0 };
    let nearest = ring
        .iter()
        .min_by(|a, b| a.dist(&bbox_c).partial_cmp(&b.dist(&bbox_c)).unwrap())
        .copied()
        .unwrap_or(bbox_c);
    (nearest, "star to nearest ring node (scanline degenerate)")
}

/// Owner's own instruction (report only): squares sharing a ring edge with
/// another square — two boundaries running coincident, or a shared node
/// sequence of at least `ENTRY_GROUP_ARC_M`.
fn count_shared_edges(rings: &[Vec<Pt>]) -> usize {
    let mut shared = 0usize;
    for i in 0..rings.len() {
        for j in (i + 1)..rings.len() {
            if rings_share_an_edge(&rings[i], &rings[j]) {
                shared += 1;
            }
        }
    }
    shared
}

fn rings_share_an_edge(a: &[Pt], b: &[Pt]) -> bool {
    // coincident if any edge of `a` and any edge of `b` run within a few
    // centimetres of each other over a real span, not just touch at a point
    for wa in a.windows(2) {
        for wb in b.windows(2) {
            let d0 = point_seg_dist(wa[0], wb[0], wb[1]).min(point_seg_dist(wa[0], wb[1], wb[0]));
            let d1 = point_seg_dist(wa[1], wb[0], wb[1]).min(point_seg_dist(wa[1], wb[1], wb[0]));
            if d0 < 0.2 && d1 < 0.2 && polyline_len(wa) > 1.0 {
                return true;
            }
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::RelMember;

    fn member(type_: &str, ref_: i64, role: &str) -> RelMember {
        RelMember { type_: type_.to_string(), ref_, role: role.to_string() }
    }

    fn relation(id: i64, member_ids: &[i64]) -> RawRelation {
        let mut tags = Tags::default();
        tags.r#type = Some("multipolygon".to_string());
        RawRelation {
            id,
            tags,
            members: member_ids.iter().map(|&r| member("way", r, "outer")).collect(),
        }
    }

    /// Test 11: a relation's outer boundary split across two member ways
    /// meeting at one shared node chains into a single closed ring, not two
    /// disconnected fragments.
    #[test]
    fn s3_multi_way_outer_ring_chains_correctly() {
        let rel = relation(500, &[10, 11]);
        let way_nodes: HashMap<i64, Vec<i64>> =
            [(10, vec![1, 2, 3]), (11, vec![3, 4, 1])].into_iter().collect();
        let (synthetic, log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert_eq!(unchainable, 0, "log: {log:?}");
        assert_eq!(synthetic.len(), 1);
        let ring = &synthetic[0].nodes;
        assert_eq!(ring.first(), ring.last(), "chained ring must close: {ring:?}");
        assert_eq!(ring.len(), 5, "1-2-3-4-1: {ring:?}");
        assert_eq!(synthetic[0].id, -(RELATION_RING_BASE + 500));
    }

    /// Step 2b #4: an outer member stored in the "wrong" direction (both
    /// pieces happen to start at the same node) is reversed as needed to
    /// close the ring — chaining must not depend on OSM's storage order.
    #[test]
    fn s3_outer_member_stored_in_either_direction_still_closes() {
        let rel = relation(501, &[20, 21]);
        // piece 20 runs 1->2->3; piece 21 is stored 1->4->3 (same start
        // node as piece 20), so closing the ring 1-4-3-2-1 needs it
        // reversed to 3->4->1 before it can extend piece 20's tail (3).
        let way_nodes: HashMap<i64, Vec<i64>> =
            [(20, vec![1, 2, 3]), (21, vec![1, 4, 3])].into_iter().collect();
        let (synthetic, log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert_eq!(unchainable, 0, "log: {log:?}");
        assert_eq!(synthetic.len(), 1);
        let ring = &synthetic[0].nodes;
        assert_eq!(ring.first(), ring.last());
        assert_eq!(ring.len(), 5, "1-2-3-4-1 or its reverse: {ring:?}");
        let set: std::collections::HashSet<_> = ring.iter().copied().collect();
        assert_eq!(set, [1, 2, 3, 4].into_iter().collect());
    }

    /// Step 2b #4: a valid multipolygon may have several disjoint outer
    /// rings (an archipelago under one relation) — each closed ring becomes
    /// its own square, with disjoint ids (`MULTI_RING_STRIDE` apart).
    #[test]
    fn s3_relation_with_several_disjoint_outer_rings_makes_one_square_per_ring() {
        let rel = relation(502, &[30, 31]);
        // two entirely separate closed rings, sharing no node at all
        let way_nodes: HashMap<i64, Vec<i64>> =
            [(30, vec![1, 2, 3, 1]), (31, vec![101, 102, 103, 101])].into_iter().collect();
        let (synthetic, log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert_eq!(unchainable, 0, "every piece closed on its own: {log:?}");
        assert_eq!(synthetic.len(), 2, "one square per disjoint ring: {synthetic:?}");
        let ids: std::collections::HashSet<_> = synthetic.iter().map(|w| w.id).collect();
        assert_eq!(ids.len(), 2, "the two rings must not collide on id: {synthetic:?}");
        for w in &synthetic {
            assert!(w.id < 0);
        }
    }

    /// Step 2b #4: a relation with one ring that closes and one leftover
    /// piece that shares no endpoint with anything reports the leftover,
    /// specifically, alongside still emitting the ring that DID close.
    #[test]
    fn s3_partial_relation_emits_the_ring_that_closed_and_logs_the_rest() {
        let rel = relation(503, &[40, 41]);
        let way_nodes: HashMap<i64, Vec<i64>> =
            [(40, vec![1, 2, 3, 1]), (41, vec![999, 998])].into_iter().collect();
        let (synthetic, log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert_eq!(synthetic.len(), 1, "the ring that closed must still be used: {synthetic:?}");
        assert_eq!(unchainable, 1);
        assert_eq!(log.len(), 1);
        assert!(log[0].detail.contains("2 outer member"), "{:?}", log[0]);
        assert!(log[0].detail.contains("1 ring(s) closed"), "{:?}", log[0]);
        assert!(log[0].detail.contains("1 piece(s)"), "{:?}", log[0]);
    }

    /// Test 10 (byte-identical to a directly-mapped square): the flattened
    /// way carries the same closed ring a hand-drawn `area=yes` way would —
    /// same node sequence shape (allowing for the loader's own start point
    /// and direction), same tags a square needs (`highway=pedestrian`,
    /// `area=yes`).
    #[test]
    fn s3_relation_square_flattened_matches_a_directly_mapped_shape() {
        let rel = relation(7, &[71]);
        let way_nodes: HashMap<i64, Vec<i64>> = [(71, vec![1, 2, 3, 4, 1])].into_iter().collect();
        let (synthetic, _log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert_eq!(unchainable, 0);
        assert_eq!(synthetic.len(), 1);
        assert_eq!(synthetic[0].nodes, vec![1, 2, 3, 4, 1]);
        assert_eq!(synthetic[0].tags.highway.as_deref(), Some("pedestrian"));
        assert_eq!(synthetic[0].tags.area.as_deref(), Some("yes"));
    }

    /// Test 12: outer members that do NOT close into one ring are skipped
    /// and logged — never guessed at as a best-effort partial ring.
    #[test]
    fn s3_unchainable_relation_is_skipped_and_logged_not_guessed() {
        // two disjoint ways sharing no endpoint at all
        let rel = relation(9, &[91, 92]);
        let way_nodes: HashMap<i64, Vec<i64>> =
            [(91, vec![1, 2, 3]), (92, vec![40, 41, 42])].into_iter().collect();
        let (synthetic, log, unchainable) = assemble_relations(&[rel], &way_nodes);
        assert!(synthetic.is_empty(), "no best-guess ring: {synthetic:?}");
        assert_eq!(unchainable, 1);
        assert!(
            log.iter().any(|r| r.action == "relation_square_unchainable"),
            "must log the failure: {log:?}"
        );
    }

    /// Change A (test 17): every synthetic id, across the whole range of
    /// inputs including values straddling the 10^12/2e12/3e12 boundaries,
    /// is negative — and the three id spaces stay disjoint even when a
    /// way-square's own id numerically equals a relation id used elsewhere
    /// in the same fixture.
    #[test]
    fn s2_no_synthetic_id_is_ever_positive() {
        for area_id in [1i64, 999_999_999_999, 1_000_000_000_000, 5_000_000_000] {
            assert!(square_spoke_id(area_id) < 0, "way-square id {area_id}");
            assert!(
                square_spoke_id(-(RELATION_RING_BASE + area_id)) < 0,
                "relation-square id {area_id}"
            );
        }
        // disjoint-space property: a way-square whose OWN id equals a
        // relation id used elsewhere must not collide.
        let way_square_spoke = square_spoke_id(42);
        let relation_square_spoke = square_spoke_id(-(RELATION_RING_BASE + 42));
        assert_ne!(way_square_spoke, relation_square_spoke);
        assert_eq!(way_square_spoke, -(WAY_SPOKE_BASE + 42));
        assert_eq!(relation_square_spoke, -(RELATION_SPOKE_BASE + 42));
    }
}
