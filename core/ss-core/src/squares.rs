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
    dist_to_ring, point_in_polygon, point_seg_dist, polygon_centroid, polyline_len, ring_arc_dist,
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

/// S4 (step 2c): a square nobody drew a way into — no shared-node entrance
/// AND no interior line — smaller than this is a kerbside sliver the
/// street's own centreline already stands for, left alone.
const S4_MIN_AREA_M2: f64 = 200.0;
/// S4: compactness (perimeter^2 / 4*pi*area) at or under this is "compact"
/// (a star); above it is "long and thin" (a spine attempted first).
const S4_MAX_COMPACTNESS_FOR_STAR: f64 = 2.0;
/// S4 star: at most one spoke per 45-degree sector around the interior point.
const S4_SECTORS: usize = 8;
/// Step 2d #3: a candidate spoke target only counts if some kept line comes
/// this close to it (the star's own ring point, or a point on the spine) —
/// raised from the original design's 10 m to match the weld it is actually
/// trying to reach (clean.rs's own `SIDEWALK_ORPHAN_R_M`, 15 m): a tip
/// genuinely within weld range should not be rejected at draw time for a
/// narrower reason than the weld itself will ever apply.
const S4_KEPT_LINE_MAX_M: f64 = 15.0;
/// S4 spine: how far in from each end of the principal axis the drawn
/// spine itself stops short of the ring.
const S4_SPINE_END_INSET_M: f64 = 5.0;
/// S4: boundary/spine resampling step for sector and proximity sampling.
const S4_SAMPLE_STEP_M: f64 = 2.0;
/// S4: no two of a square's own spoke tips may land closer together than
/// this — the orphan weld's own 15 m radius (clean.rs's `SIDEWALK_ORPHAN_R_M`,
/// not imported here to keep this module's own dependency on clean.rs at
/// zero — the two are kept equal by convention, and a test guards it) —
/// otherwise R5.2 could weld two of this square's OWN tips to each other
/// instead of each separately reaching its own nearby street.
const S4_MIN_SPOKE_SEPARATION_M: f64 = 15.0;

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

/// Assemble closed `inner` hole rings (courtyards, monuments, canal islands
/// inside a multipolygon plaza) from candidate square relations. Each outer
/// square adopts the inner rings that lie inside its own boundary.
pub fn assemble_inner_rings(
    relations: &[RawRelation],
    way_nodes: &HashMap<i64, Vec<i64>>,
) -> Vec<Vec<i64>> {
    let mut holes = Vec::new();
    for rel in relations {
        if !is_square_relation(rel) {
            continue;
        }
        let inner_members: Vec<&Vec<i64>> = rel
            .members
            .iter()
            .filter(|m| m.type_ == "way" && m.role == "inner")
            .filter_map(|m| way_nodes.get(&m.ref_))
            .collect();
        if inner_members.is_empty() {
            continue;
        }
        let (rings, _leftover) = chain_rings(&inner_members);
        holes.extend(rings);
    }
    holes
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
    pub inners: Vec<Vec<i64>>,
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

/// Step 2d #1: what Pass 3 did with a square, BEFORE welding or the piece
/// filter have run — the starting point for `square_open_failed`'s own
/// reason if the square turns out void once cleaning is done (something
/// only `run_study_on`, working from the final segments, can tell).
/// `square_opened` is no longer logged here: drawing a spoke is not the
/// same as it surviving welding and the 500 m piece rule, so nothing here
/// counts as success until the outcome pass confirms it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum SquareCategory {
    /// A ring node is shared with a kept line — S2's own normal case.
    HasEntrance,
    /// No shared entrance, but a kept line's own segment midpoint sits
    /// inside the ring already (S1's own case).
    InteriorLineOnly,
    /// S4 drew a star or spine — `mode`/`spokes` for the log if it still
    /// turns out void.
    S4Attempted { mode: &'static str, spokes: usize },
    /// S4 was eligible (no entrance, no interior line, ≥200 m^2) but found
    /// no candidate that stayed inside the ring, or no kept line within
    /// reach at all.
    S4NothingFound,
    /// Under 200 m^2 — out of scope for the through/void classification
    /// entirely (a kerbside sliver the street's own centreline stands for).
    TooSmall,
}

/// One square's outcome-classification record — `run_study_on` uses this,
/// after the full pipeline, to decide through vs void by exact point-in-
/// polygon on the FINAL segments, and to log `square_opened` (confirmed)
/// or `square_open_failed` (with `category`'s own reason) accordingly.
pub struct SquareOutcome {
    pub id: i64,
    pub name: Option<String>,
    pub area_m2: f64,
    pub ring: Vec<Pt>,
    pub inners: Vec<Vec<Pt>>,
    pub category: SquareCategory,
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
    /// S4 (step 2c): squares with no entrance and no interior line where a
    /// star or spine was DRAWN — not necessarily welded or surviving the
    /// piece filter; see `outcomes` for the confirmed, post-cleaning count.
    pub opened_star: usize,
    pub opened_spine: usize,
    /// S4: zero-entrance but carries an interior line already (S1 makes it
    /// walkable on its own) — left alone at Pass 3 time, though the outcome
    /// pass may still find it void (a crumb the piece filter dropped).
    pub left_alone_interior_line: usize,
    /// Under 200 m^2 — a kerbside sliver, out of scope entirely.
    pub too_small: usize,
    /// ≥200 m^2, no entrance, no interior line, but S4 found nothing to
    /// draw at all (distinct from `too_small`, which is the sub-200 m^2
    /// case — step 2d separates them so the report can tell them apart).
    pub s4_nothing_found: usize,
    /// Step 2d #1: one record per square (of any category), for
    /// `run_study_on`'s own post-cleaning through/void classification.
    pub outcomes: Vec<SquareOutcome>,
}

/// Step 2d #2: a drawn path that stops at the kerb — a dead end of a kept
/// line lying within 2 m of ANY square's ring, inside it or on its own
/// boundary — gets the same chance fix 6b's own sidewalk orphans get:
/// registered for R5.2's existing 15 m weld, so a connection the mapper
/// drew most of but not quite all the way is not thrown away as a
/// disconnected crumb before it ever gets a chance to weld. Runs once,
/// right after Pass 2 builds the base edges, before Pass 3 touches
/// anything — a structural fact about the network, independent of what
/// Pass 3 later decides about any particular square.
pub fn register_kerb_stop_orphans(
    net: &Net,
    areas: &[AreaWay],
    node_pos: &HashMap<i64, Pt>,
    orphan_verts: &mut HashSet<usize>,
) -> usize {
    let rings: Vec<Vec<Pt>> = areas
        .iter()
        .filter_map(|a| {
            let pts: Vec<Pt> = a.ring.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if pts.len() < 4 {
                None
            } else {
                Some(pts)
            }
        })
        .collect();
    if rings.is_empty() {
        return 0;
    }
    // P30: a dead end can only be inside a ring, or within 2 m of it, if it
    // lies within the ring's bounding box grown by 2 m — so each dead end
    // tests only the rings whose (padded) box covers its grid cell, instead
    // of every ring in the region. The exact test below is unchanged, and
    // the answer is a yes/no over the same rings: the result is identical.
    // (Paris region walkable: this loop alone was most of the 12 minutes.)
    const PAD: f64 = 2.0 + 1.0; // the 2 m rule, plus a metre of slack
    const CELL: f64 = 200.0;
    let mut grid: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for (ri, ring) in rings.iter().enumerate() {
        let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        for q in ring {
            x0 = x0.min(q.x);
            y0 = y0.min(q.y);
            x1 = x1.max(q.x);
            y1 = y1.max(q.y);
        }
        for cx in ((x0 - PAD) / CELL).floor() as i64..=((x1 + PAD) / CELL).floor() as i64 {
            for cy in ((y0 - PAD) / CELL).floor() as i64..=((y1 + PAD) / CELL).floor() as i64 {
                grid.entry((cx, cy)).or_default().push(ri);
            }
        }
    }
    let mut added = 0;
    for (vi, adj) in net.adj.iter().enumerate() {
        if orphan_verts.contains(&vi) {
            continue;
        }
        let alive_degree = adj.iter().filter(|&&ei| net.edges[ei].alive).count();
        if alive_degree != 1 {
            continue; // a real dead end only
        }
        let p = net.verts[vi];
        let cell = ((p.x / CELL).floor() as i64, (p.y / CELL).floor() as i64);
        let near_a_square = grid.get(&cell).is_some_and(|cand| {
            cand.iter().any(|&ri| {
                let ring = &rings[ri];
                point_in_polygon(p, ring) || dist_to_ring(p, ring) <= 2.0
            })
        });
        if near_a_square {
            orphan_verts.insert(vi);
            added += 1;
        }
    }
    added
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
    orphan_verts: &mut HashSet<usize>,
) -> SquaresResult {
    let mut result = SquaresResult::default();
    if areas.is_empty() {
        return result;
    }
    result.squares_found = areas.len();

    struct Square<'a> {
        id: i64,
        name: &'a Option<String>,
        ring_ids: &'a [i64],
        ring_pts: Vec<Pt>,
        inners: Vec<Vec<Pt>>,
        bbox: (f64, f64, f64, f64),
    }
    let squares: Vec<Square> = areas
        .iter()
        .filter_map(|a| {
            let ring_pts: Vec<Pt> = a.ring.iter().filter_map(|id| node_pos.get(id).copied()).collect();
            if ring_pts.len() < 4 {
                return None;
            }
            let inners: Vec<Vec<Pt>> = a
                .inners
                .iter()
                .filter_map(|h| {
                    let pts: Vec<Pt> = h.iter().filter_map(|id| node_pos.get(id).copied()).collect();
                    if pts.len() >= 4 && point_in_polygon(pts[0], &ring_pts) {
                        Some(pts)
                    } else {
                        None
                    }
                })
                .collect();
            let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in &ring_pts {
                x0 = x0.min(p.x);
                y0 = y0.min(p.y);
                x1 = x1.max(p.x);
                y1 = y1.max(p.y);
            }
            Some(Square {
                id: a.id,
                name: &a.name,
                ring_ids: &a.ring,
                ring_pts,
                inners,
                bbox: (x0, y0, x1, y1),
            })
        })
        .collect();

    result.squares_sharing_an_edge = count_shared_edges(&squares.iter().map(|s| s.ring_pts.clone()).collect::<Vec<_>>());

    // P30: one spatial index of the edges, kept in step as spokes are added
    // (edges are only ever appended here, never changed), so each square
    // looks only at the edges near it instead of every edge in the region.
    let mut grid = EdgeGrid::new();
    for sq in &squares {
        grid.sync(net);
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
        let interior_verts = interior_line_vertices(net, &grid, &sq.ring_pts, &sq.inners, sq.bbox);
        let hole_area: f64 = sq.inners.iter().map(|h| shoelace_area(h)).sum();
        let area = (shoelace_area(&sq.ring_pts) - hole_area).max(0.0);
        let outcome = |category: SquareCategory| SquareOutcome {
            id: sq.id,
            name: sq.name.clone(),
            area_m2: area,
            ring: sq.ring_pts.clone(),
            inners: sq.inners.clone(),
            category,
        };

        if entries.is_empty() {
            result.squares_zero_entries += 1;
            if !interior_verts.is_empty() {
                // S1 already carries it: a line crosses the interior even
                // though it shares no node with the ring. Whether that
                // line actually SURVIVES cleaning (it may be a disconnected
                // crumb the piece filter drops — step 2d #1's own finding)
                // is for `run_study_on`'s outcome pass to decide, not here.
                result.left_alone_interior_line += 1;
                result.outcomes.push(outcome(SquareCategory::InteriorLineOnly));
                continue;
            }
            if area < S4_MIN_AREA_M2 {
                result.too_small += 1;
                result.outcomes.push(outcome(SquareCategory::TooSmall));
                continue;
            }
            let kept = kept_edges_near(net, &grid, sq.bbox, 200.0);
            match open_void_square(net, &sq.ring_pts, &sq.inners, sq.id, &kept, orphan_verts) {
                Some(open) => {
                    match open.mode {
                        "star" => result.opened_star += 1,
                        _ => result.opened_spine += 1,
                    }
                    result.outcomes.push(outcome(SquareCategory::S4Attempted {
                        mode: open.mode,
                        spokes: open.spokes,
                    }));
                }
                None => {
                    result.s4_nothing_found += 1;
                    result.outcomes.push(outcome(SquareCategory::S4NothingFound));
                }
            }
            continue;
        }
        result.outcomes.push(outcome(SquareCategory::HasEntrance));

        // Reuse a single shared hub vertex when multiple unserved entrance
        // groups join to the square's interior point (star to centroid /
        // scanline midpoint) so all spokes meet at one genuine junction.
        let mut shared_hub: Option<(usize, Pt, &'static str)> = None;
        for group in group_entries(net, &entries, &sq.ring_pts) {
            let served = group.iter().any(|e| interior_verts.contains(&e.vert));
            if served {
                continue; // S1 already carries it
            }
            // representative: whichever group member ends up nearest the
            // chosen target, decided inside try_join
            match try_join(net, node_pos, &group, &interior_verts, &sq.ring_pts, &sq.inners, &mut shared_hub) {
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

// ---------------------------------------------------------------------------
// S4 (step 2c): a square nobody drew a way into — no shared-node entrance
// AND no interior line, at least 200 m^2. Opened with a star (compact) or a
// spine (long and thin); the outer end of every spoke this creates is
// handed to the EXISTING 6b/R5.2 weld (`orphan_verts`, 15 m radius) — no
// new welding code, per the brief.
// ---------------------------------------------------------------------------

struct S4Open {
    mode: &'static str,
    spokes: usize,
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

fn ring_compactness(ring: &[Pt]) -> f64 {
    let area = shoelace_area(ring);
    if area <= 1e-6 {
        return f64::INFINITY;
    }
    let perimeter = polyline_len(ring);
    (perimeter * perimeter) / (4.0 * std::f64::consts::PI * area)
}

/// Points every `step` metres of arc length along a CLOSED ring (`ring`'s
/// own last point already duplicates its first — every square's ring is
/// built that way), matching `graph.rs`'s own `resample` for an open
/// polyline.
fn resample_ring(ring: &[Pt], step: f64) -> Vec<Pt> {
    if ring.len() < 2 {
        return ring.to_vec();
    }
    let mut out = vec![ring[0]];
    let mut acc = 0.0;
    let mut target = step;
    for w in ring.windows(2) {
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
    out
}

fn resample_line(a: Pt, b: Pt, step: f64) -> Vec<Pt> {
    let len = a.dist(&b);
    if len <= step {
        return vec![a, b];
    }
    let n = (len / step).ceil() as usize;
    (0..=n)
        .map(|i| {
            let t = i as f64 / n as f64;
            Pt { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }
        })
        .collect()
}

/// Kept edges (never a synthetic spoke — always a single negative way id at
/// this stage) whose own bbox overlaps `bbox` padded by `pad` metres —
/// S4's own local search, same bbox pre-filter `census`/`interior_line_vertices`
/// already use.
/// Owned, not borrowed: S4's own callers need `&mut Net` (to push new
/// vertices/edges) at the same time as this data, so a `&Edge` slice would
/// deadlock the borrow checker for no real benefit — a square-local search
/// is a handful of nearby edges, cheap to clone.
struct KeptEdge {
    poly: Vec<Pt>,
    way_id: i64,
}

/// P30: edges by grid cell of their bounding box. `candidates` returns, in
/// ascending edge order, every edge whose box overlaps the query box — a
/// superset of what any box test can accept — so a caller that applies its
/// own exact test to the candidates selects exactly what a scan of all
/// edges would have, in the same order.
pub(crate) struct EdgeGrid {
    cells: HashMap<(i64, i64), Vec<usize>>,
    done: usize,
}

impl EdgeGrid {
    const CELL: f64 = 100.0;

    pub(crate) fn new() -> Self {
        EdgeGrid { cells: HashMap::new(), done: 0 }
    }

    fn cell(v: f64) -> i64 {
        (v / Self::CELL).floor() as i64
    }

    /// Index every edge added since the last call.
    pub(crate) fn sync(&mut self, net: &Net) {
        for i in self.done..net.edges.len() {
            let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in &net.edges[i].poly {
                x0 = x0.min(p.x);
                y0 = y0.min(p.y);
                x1 = x1.max(p.x);
                y1 = y1.max(p.y);
            }
            if x0 > x1 || y0 > y1 {
                continue; // no geometry: no box test can accept it
            }
            for cx in Self::cell(x0)..=Self::cell(x1) {
                for cy in Self::cell(y0)..=Self::cell(y1) {
                    self.cells.entry((cx, cy)).or_default().push(i);
                }
            }
        }
        self.done = net.edges.len();
    }

    pub(crate) fn candidates(&self, x0: f64, y0: f64, x1: f64, y1: f64) -> Vec<usize> {
        let mut out = Vec::new();
        for cx in Self::cell(x0)..=Self::cell(x1) {
            for cy in Self::cell(y0)..=Self::cell(y1) {
                if let Some(v) = self.cells.get(&(cx, cy)) {
                    out.extend_from_slice(v);
                }
            }
        }
        out.sort_unstable();
        out.dedup();
        out
    }
}

fn kept_edges_near(net: &Net, grid: &EdgeGrid, bbox: (f64, f64, f64, f64), pad: f64) -> Vec<KeptEdge> {
    let (bx0, by0, bx1, by1) = bbox;
    grid.candidates(bx0 - pad, by0 - pad, bx1 + pad, by1 + pad)
        .into_iter()
        .map(|i| &net.edges[i])
        .filter(|e| e.alive && e.way_ids.first().copied().unwrap_or(-1) >= 0)
        .filter(|e| {
            let (mut ex0, mut ey0, mut ex1, mut ey1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in &e.poly {
                ex0 = ex0.min(p.x);
                ey0 = ey0.min(p.y);
                ex1 = ex1.max(p.x);
                ey1 = ey1.max(p.y);
            }
            !(ex1 < bx0 - pad || ex0 > bx1 + pad || ey1 < by0 - pad || ey0 > by1 + pad)
        })
        .map(|e| KeptEdge { poly: e.poly.clone(), way_id: e.way_ids[0] })
        .collect()
}

fn nearest_kept_edge_dist(p: Pt, kept_edges: &[KeptEdge]) -> f64 {
    kept_edges
        .iter()
        .flat_map(|e| e.poly.windows(2))
        .map(|w| point_seg_dist(p, w[0], w[1]))
        .fold(f64::MAX, f64::min)
}

fn nearest_point_on_ring(p: Pt, ring: &[Pt]) -> Pt {
    let mut best_d = f64::MAX;
    let mut best_pt = ring[0];
    for w in ring.windows(2) {
        let (a, b) = (w[0], w[1]);
        let (dx, dy) = (b.x - a.x, b.y - a.y);
        let t = if dx == 0.0 && dy == 0.0 {
            0.0
        } else {
            (((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0)
        };
        let q = Pt { x: a.x + t * dx, y: a.y + t * dy };
        let d = p.dist(&q);
        if d < best_d {
            best_d = d;
            best_pt = q;
        }
    }
    best_pt
}

/// Nearest intersection of the ray `origin + t*dir` (`t >= 0`) with the
/// ring's own boundary — used to continue a spine's own axis straight out
/// to the ring for its two end connectors.
fn ray_ring_intersection(origin: Pt, dir: Pt, ring: &[Pt]) -> Option<Pt> {
    let mut best_t = f64::MAX;
    let mut found = false;
    for w in ring.windows(2) {
        let (a, b) = (w[0], w[1]);
        let ex = b.x - a.x;
        let ey = b.y - a.y;
        let det = ex * dir.y - ey * dir.x;
        if det.abs() < 1e-9 {
            continue;
        }
        let fx = a.x - origin.x;
        let fy = a.y - origin.y;
        let t = (ex * fy - ey * fx) / det;
        let s = (dir.x * fy - dir.y * fx) / det;
        if t > 1e-6 && (0.0..=1.0).contains(&s) && t < best_t {
            best_t = t;
            found = true;
        }
    }
    if found {
        Some(Pt { x: origin.x + dir.x * best_t, y: origin.y + dir.y * best_t })
    } else {
        None
    }
}

fn push_vert(net: &mut Net, p: Pt) -> usize {
    let vi = net.verts.len();
    net.verts.push(p);
    net.adj.push(Vec::new());
    vi
}

fn s4_edge(a: usize, b: usize, pa: Pt, pb: Pt, spoke_id: i64) -> crate::graph::Edge {
    crate::graph::Edge {
        a,
        b,
        poly: vec![pa, pb],
        way_ids: vec![spoke_id],
        name: None,
        highway: "pedestrian".into(),
        oneway: false,
        link: false,
        roundabout: false,
        level: 0,
        alive: true,
    }
}

/// S4: compact (compactness <= 2.0) opens as a star straight away; long and
/// thin (> 2.0) tries a spine first and falls back to a star only if the
/// spine would leave the ring (a curved/bent long square). `None` if
/// neither mode finds anything to open — stays a genuine void.
fn open_void_square(
    net: &mut Net,
    ring: &[Pt],
    inners: &[Vec<Pt>],
    area_id: i64,
    kept_edges: &[KeptEdge],
    orphan_verts: &mut HashSet<usize>,
) -> Option<S4Open> {
    if ring_compactness(ring) > S4_MAX_COMPACTNESS_FOR_STAR {
        if let Some(open) = try_open_spine(net, ring, inners, area_id, kept_edges, orphan_verts) {
            return Some(open);
        }
        // the spine left the ring somewhere along its own axis (a curved
        // or bent long square) — treated as compact, per the brief.
    }
    try_open_star(net, ring, inners, area_id, kept_edges, orphan_verts)
}

/// S4 star: from the interior point, at most one spoke per 45-degree
/// sector, toward the ring point nearest a kept line within 10 m in that
/// sector. Every spoke shares the SAME interior-point vertex (a real
/// junction, matching what a star drawn by hand would be); its outer end
/// is a new vertex on the ring, registered as a 15 m orphan for R5.2.
fn try_open_star(
    net: &mut Net,
    ring: &[Pt],
    inners: &[Vec<Pt>],
    area_id: i64,
    kept_edges: &[KeptEdge],
    orphan_verts: &mut HashSet<usize>,
) -> Option<S4Open> {
    let (ip, _mode) = interior_point(ring, inners);
    let samples = resample_ring(ring, S4_SAMPLE_STEP_M);
    let sector_width = 360.0 / S4_SECTORS as f64;
    let mut best: Vec<Option<(f64, Pt)>> = vec![None; S4_SECTORS];
    for &p in &samples {
        let d = nearest_kept_edge_dist(p, kept_edges);
        if d > S4_KEPT_LINE_MAX_M {
            continue;
        }
        let brg = crate::geo::bearing(ip, p);
        let sector = ((brg / sector_width).floor() as usize).min(S4_SECTORS - 1);
        if best[sector].map(|(bd, _)| d < bd).unwrap_or(true) {
            best[sector] = Some((d, p));
        }
    }
    let mut candidates: Vec<(f64, Pt)> = best.into_iter().flatten().collect();
    candidates.retain(|&(_, p)| spoke_stays_inside(ip, p, ring, inners));
    candidates.sort_by(|a, b| a.0.total_cmp(&b.0));
    let mut targets: Vec<Pt> = Vec::new();
    for (_, p) in candidates {
        if targets.iter().all(|t: &Pt| t.dist(&p) >= S4_MIN_SPOKE_SEPARATION_M) {
            targets.push(p);
        }
    }
    if targets.is_empty() {
        return None;
    }
    let spoke_id = square_spoke_id(area_id);
    let ip_vi = push_vert(net, ip);
    for t in &targets {
        let t_vi = push_vert(net, *t);
        net.edges.push(s4_edge(ip_vi, t_vi, ip, *t, spoke_id));
        orphan_verts.insert(t_vi);
    }
    Some(S4Open { mode: "star", spokes: targets.len() })
}

/// S4 spine: one line along the ring's own principal axis (PCA on the
/// resampled boundary — robust to a ring's vertices being unevenly spaced
/// around its own perimeter, unlike using the raw vertices), 5 m in from
/// each end. Every sample along it must stay inside the ring or this
/// returns `None` (the caller falls back to a star). Both ends continue
/// straight out to the ring; any kept line ("side street") within 10 m of
/// some point on the spine also gets its own connector, from the spine's
/// nearest point to the nearest ring point — one per distinct street.
fn try_open_spine(
    net: &mut Net,
    ring: &[Pt],
    inners: &[Vec<Pt>],
    area_id: i64,
    kept_edges: &[KeptEdge],
    orphan_verts: &mut HashSet<usize>,
) -> Option<S4Open> {
    let samples = resample_ring(ring, S4_SAMPLE_STEP_M);
    if samples.len() < 3 {
        return None;
    }
    let n = samples.len() as f64;
    let (mx, my) = samples.iter().fold((0.0, 0.0), |(sx, sy), p| (sx + p.x, sy + p.y));
    let (mx, my) = (mx / n, my / n);
    let (mut sxx, mut sxy, mut syy) = (0.0, 0.0, 0.0);
    for p in &samples {
        let (dx, dy) = (p.x - mx, p.y - my);
        sxx += dx * dx;
        sxy += dx * dy;
        syy += dy * dy;
    }
    // principal eigenvector angle of the 2x2 covariance matrix
    let theta = 0.5 * (2.0 * sxy).atan2(sxx - syy);
    let dir = Pt { x: theta.cos(), y: theta.sin() };
    let (mut tmin, mut tmax) = (f64::MAX, f64::MIN);
    for p in &samples {
        let t = (p.x - mx) * dir.x + (p.y - my) * dir.y;
        tmin = tmin.min(t);
        tmax = tmax.max(t);
    }
    if tmax - tmin <= 2.0 * S4_SPINE_END_INSET_M + 1.0 {
        return None; // too short along its own axis to inset meaningfully
    }
    let at = |t: f64| Pt { x: mx + dir.x * t, y: my + dir.y * t };
    let e1 = at(tmin + S4_SPINE_END_INSET_M);
    let e2 = at(tmax - S4_SPINE_END_INSET_M);
    let spine_samples = resample_line(e1, e2, S4_SAMPLE_STEP_M);
    if !spine_samples.iter().all(|&p| in_walkable_surface(p, ring, inners)) {
        return None;
    }

    let spoke_id = square_spoke_id(area_id);
    let e1_vi = push_vert(net, e1);
    let e2_vi = push_vert(net, e2);
    net.edges.push(s4_edge(e1_vi, e2_vi, e1, e2, spoke_id));
    let mut count = 1usize;
    let mut ring_tips: Vec<Pt> = Vec::new();

    for (end_vi, end_pt, out_dir) in
        [(e1_vi, e1, Pt { x: -dir.x, y: -dir.y }), (e2_vi, e2, dir)]
    {
        if let Some(ring_pt) = ray_ring_intersection(end_pt, out_dir, ring) {
            if spoke_stays_inside(end_pt, ring_pt, ring, inners) {
                let rvi = push_vert(net, ring_pt);
                net.edges.push(s4_edge(end_vi, rvi, end_pt, ring_pt, spoke_id));
                orphan_verts.insert(rvi);
                ring_tips.push(ring_pt);
                count += 1;
            }
        }
    }

    // Side streets: group candidate kept edges by way id, one connector
    // per distinct street, from the spine's own nearest sample to that
    // street out to the nearest point on the ring.
    let mut by_way: HashMap<i64, (f64, Pt)> = HashMap::new();
    for e in kept_edges {
        let wid = e.way_id;
        for &sp in &spine_samples {
            let d = e.poly.windows(2).map(|w| point_seg_dist(sp, w[0], w[1])).fold(f64::MAX, f64::min);
            if d > S4_KEPT_LINE_MAX_M {
                continue;
            }
            let better = by_way.get(&wid).map(|&(bd, _)| d < bd).unwrap_or(true);
            if better {
                by_way.insert(wid, (d, sp));
            }
        }
    }
    let mut way_ids: Vec<i64> = by_way.keys().copied().collect();
    way_ids.sort_unstable(); // determinism: never iterate the HashMap directly
    for wid in way_ids {
        let (_, sp) = by_way[&wid];
        let ring_pt = nearest_point_on_ring(sp, ring);
        if ring_tips.iter().any(|t| t.dist(&ring_pt) < S4_MIN_SPOKE_SEPARATION_M) {
            continue;
        }
        if spoke_stays_inside(sp, ring_pt, ring, inners) {
            let sp_vi = push_vert(net, sp);
            let rp_vi = push_vert(net, ring_pt);
            net.edges.push(s4_edge(sp_vi, rp_vi, sp, ring_pt, spoke_id));
            orphan_verts.insert(rp_vi);
            ring_tips.push(ring_pt);
            count += 1;
        }
    }

    Some(S4Open { mode: "spine", spokes: count })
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
    /// The ring's own projected boundary — for a reporting tool that needs
    /// an exact point-in-polygon test rather than the radius approximation
    /// `area_m2`/`centroid` alone would give.
    pub ring: Vec<Pt>,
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
    // P30: spatial indexes, so each ring tests only the rings and kept edges
    // near it rather than all of them; every test applied to the candidates
    // is the original one, and the answers (an any, a min) do not depend on
    // the order they are taken in, so each row is exactly what it was.
    let mut grid = EdgeGrid::new();
    grid.sync(net);
    const SHARE_PAD: f64 = 0.2 + 1.0;
    const RCELL: f64 = 200.0;
    let mut ring_cells: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for (i, r) in rings.iter().enumerate() {
        let (x0, y0, x1, y1) = r.bbox;
        for cx in ((x0 - SHARE_PAD) / RCELL).floor() as i64..=((x1 + SHARE_PAD) / RCELL).floor() as i64 {
            for cy in ((y0 - SHARE_PAD) / RCELL).floor() as i64..=((y1 + SHARE_PAD) / RCELL).floor() as i64 {
                ring_cells.entry((cx, cy)).or_default().push(i);
            }
        }
    }
    let rings_near = |r: &R| -> Vec<usize> {
        let (x0, y0, x1, y1) = r.bbox;
        let mut out = Vec::new();
        for cx in ((x0 - SHARE_PAD) / RCELL).floor() as i64..=((x1 + SHARE_PAD) / RCELL).floor() as i64 {
            for cy in ((y0 - SHARE_PAD) / RCELL).floor() as i64..=((y1 + SHARE_PAD) / RCELL).floor() as i64 {
                if let Some(v) = ring_cells.get(&(cx, cy)) {
                    out.extend_from_slice(v);
                }
            }
        }
        out.sort_unstable();
        out.dedup();
        out
    };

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
            let shares_an_edge = rings_near(r).into_iter().any(|oi| {
                let o = &rings[oi];
                o.id != r.id && rings_share_an_edge(&r.pts, &o.pts)
            });
            let dist = if zero_entries {
                let (bx0, by0, bx1, by1) = r.bbox;
                let pad = 200.0; // generous local search radius, metres
                grid.candidates(bx0 - pad, by0 - pad, bx1 + pad, by1 + pad)
                    .into_iter()
                    .map(|i| &net.edges[i])
                    .filter(|e| e.alive && e.way_ids.first().copied().unwrap_or(-1) >= 0)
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
                ring: r.pts.clone(),
            }
        })
        .collect()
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

fn in_walkable_surface(p: Pt, ring: &[Pt], inners: &[Vec<Pt>]) -> bool {
    point_in_polygon(p, ring) && !inners.iter().any(|h| point_in_polygon(p, h))
}

fn strictly_in_walkable_surface(p: Pt, ring: &[Pt], inners: &[Vec<Pt>], min_dist_m: f64) -> bool {
    strictly_inside(p, ring, min_dist_m)
        && inners.iter().all(|h| !point_in_polygon(p, h) && dist_to_ring(p, h) >= min_dist_m)
}

/// Change C: vertices belonging to an edge with at least one segment
/// midpoint strictly inside the walkable square (>= 0.5 m from walls/holes).
fn interior_line_vertices(
    net: &Net,
    grid: &EdgeGrid,
    ring: &[Pt],
    inners: &[Vec<Pt>],
    bbox: (f64, f64, f64, f64),
) -> HashSet<usize> {
    let mut out = HashSet::new();
    let (bx0, by0, bx1, by1) = bbox;
    let cand = grid.candidates(bx0, by0, bx1, by1);
    for e in cand.iter().map(|&i| &net.edges[i]).filter(|e| e.alive) {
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
            strictly_in_walkable_surface(mid, ring, inners, INTERIOR_BUFFER_M)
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
    inners: &[Vec<Pt>],
    shared_hub: &mut Option<(usize, Pt, &'static str)>,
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
                    .min_by(|a, b| a.1.total_cmp(&b.1))?;
                Some((vi, p, d, rep))
            })
            .collect();
        candidates.sort_by(|a, b| a.2.total_cmp(&b.2).then(a.0.cmp(&b.0)));
        for (vi, p, _d, rep) in candidates.into_iter().take(MAX_SPOKE_RETRIES) {
            if spoke_stays_inside(rep.pt, p, ring, inners) {
                return Some((rep, vi, p, "star to interior node"));
            }
        }
        return None;
    }
    // no interior line: single shared hub target at the interior point (E)
    let (target, mode) = match *shared_hub {
        Some((_, pt, m)) => (pt, m),
        None => interior_point(ring, inners),
    };
    let rep = group
        .iter()
        .min_by(|a, b| a.pt.dist(&target).total_cmp(&b.pt.dist(&target)))
        .copied()?;
    if !spoke_stays_inside(rep.pt, target, ring, inners) {
        return None;
    }
    let vi = match *shared_hub {
        Some((existing_vi, _, _)) => existing_vi,
        None => {
            let new_vi = net.verts.len();
            net.verts.push(target);
            net.adj.push(Vec::new());
            *shared_hub = Some((new_vi, target, mode));
            new_vi
        }
    };
    let _ = node_pos; // kept in the signature for symmetry/future use
    Some((rep, vi, target, mode))
}

/// Change D: quarter-point sampling — a straight spoke that leaves the
/// square (a concave notch or inner courtyard hole between the group and
/// the target) fails here.
fn spoke_stays_inside(a: Pt, b: Pt, ring: &[Pt], inners: &[Vec<Pt>]) -> bool {
    for f in [0.25, 0.5, 0.75] {
        let p = Pt { x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f };
        if !in_walkable_surface(p, ring, inners) {
            return false;
        }
    }
    true
}

fn scanline_interior_with_holes(ring: &[Pt], inners: &[Vec<Pt>]) -> Option<Pt> {
    if inners.is_empty() {
        return scanline_interior_point(ring);
    }
    let n = ring.len();
    if n < 3 {
        return None;
    }
    let (mut y0, mut y1) = (f64::MAX, f64::MIN);
    for p in ring {
        y0 = y0.min(p.y);
        y1 = y1.max(p.y);
    }
    for frac in [0.5, 0.25, 0.75, 0.35, 0.65] {
        let y = y0 + (y1 - y0) * frac;
        let mut xs: Vec<f64> = Vec::new();
        for poly in std::iter::once(ring).chain(inners.iter().map(|v| v.as_slice())) {
            let m = poly.len();
            if m < 3 {
                continue;
            }
            let mut j = m - 1;
            for i in 0..m {
                let (a, b) = (poly[j], poly[i]);
                if (a.y <= y && b.y > y) || (b.y <= y && a.y > y) {
                    let t = (y - a.y) / (b.y - a.y);
                    xs.push(a.x + t * (b.x - a.x));
                }
                j = i;
            }
        }
        if xs.len() < 2 {
            continue;
        }
        xs.sort_by(|a, b| a.total_cmp(b));
        let mut best: Option<(f64, f64)> = None;
        let mut k = 0;
        while k + 1 < xs.len() {
            let (x0, x1) = (xs[k], xs[k + 1]);
            if best.map(|(bx0, bx1)| x1 - x0 > bx1 - bx0).unwrap_or(true) {
                best = Some((x0, x1));
            }
            k += 2;
        }
        if let Some((x0, x1)) = best {
            let cand = Pt { x: (x0 + x1) / 2.0, y };
            if strictly_in_walkable_surface(cand, ring, inners, INTERIOR_BUFFER_M) {
                return Some(cand);
            }
        }
    }
    None
}

/// Change E: centroid first, then the scanline midpoint, then (last resort)
/// the ring node nearest the bbox centre.
fn interior_point(ring: &[Pt], inners: &[Vec<Pt>]) -> (Pt, &'static str) {
    let c = polygon_centroid(ring);
    if strictly_in_walkable_surface(c, ring, inners, INTERIOR_BUFFER_M) {
        return (c, "star to centroid");
    }
    if let Some(p) = scanline_interior_with_holes(ring, inners) {
        if strictly_in_walkable_surface(p, ring, inners, INTERIOR_BUFFER_M) {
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
        .min_by(|a, b| a.dist(&bbox_c).total_cmp(&b.dist(&bbox_c)))
        .copied()
        .unwrap_or(bbox_c);
    (nearest, "star to nearest ring node (scanline degenerate)")
}

/// Owner's own instruction (report only): squares sharing a ring edge with
/// another square — two boundaries running coincident, or a shared node
/// sequence of at least `ENTRY_GROUP_ARC_M`.
fn count_shared_edges(rings: &[Vec<Pt>]) -> usize {
    // P30: two rings can only share an edge (within 0.2 m) if their boxes,
    // grown by 0.2 m, overlap — so only those pairs are tested, each once,
    // instead of every pair in the region. The count is the same.
    const PAD: f64 = 0.2 + 1.0;
    const CELL: f64 = 200.0;
    let boxes: Vec<(f64, f64, f64, f64)> = rings
        .iter()
        .map(|r| {
            let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
            for p in r {
                x0 = x0.min(p.x);
                y0 = y0.min(p.y);
                x1 = x1.max(p.x);
                y1 = y1.max(p.y);
            }
            (x0 - PAD, y0 - PAD, x1 + PAD, y1 + PAD)
        })
        .collect();
    let mut cells: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for (i, b) in boxes.iter().enumerate() {
        if b.0 > b.2 || b.1 > b.3 {
            continue; // an empty ring shares nothing
        }
        for cx in (b.0 / CELL).floor() as i64..=(b.2 / CELL).floor() as i64 {
            for cy in (b.1 / CELL).floor() as i64..=(b.3 / CELL).floor() as i64 {
                cells.entry((cx, cy)).or_default().push(i);
            }
        }
    }
    let mut pairs: HashSet<(usize, usize)> = HashSet::new();
    for list in cells.values() {
        for (k, &i) in list.iter().enumerate() {
            for &j in &list[k + 1..] {
                let (a, b) = (boxes[i], boxes[j]);
                if a.0 <= b.2 && b.0 <= a.2 && a.1 <= b.3 && b.1 <= a.3 {
                    pairs.insert((i.min(j), i.max(j)));
                }
            }
        }
    }
    pairs.into_iter().filter(|&(i, j)| rings_share_an_edge(&rings[i], &rings[j])).count()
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

    /// P30: the indexed `count_shared_edges` counts exactly the pairs the
    /// all-pairs scan did — on a field of squares packed edge to edge (most
    /// neighbours share an edge), with gaps, overlaps and far-apart ones.
    #[test]
    fn indexed_shared_edge_count_equals_all_pairs() {
        let sq = |x: f64, y: f64, w: f64| -> Vec<Pt> {
            vec![
                Pt { x, y },
                Pt { x: x + w, y },
                Pt { x: x + w, y: y + w },
                Pt { x, y: y + w },
                Pt { x, y },
            ]
        };
        let mut rings = Vec::new();
        let mut seed = 7u64;
        let mut rnd = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((seed >> 33) % 1000) as f64 / 1000.0
        };
        for i in 0..20 {
            for j in 0..20 {
                // edge to edge, a hair apart (within 0.2 m), or clear gaps
                let jitter = if rnd() < 0.3 { 0.15 } else if rnd() < 0.3 { 3.0 } else { 0.0 };
                rings.push(sq(i as f64 * 50.0 + jitter, j as f64 * 50.0, 50.0));
            }
        }
        rings.push(sq(10_000.0, 10_000.0, 30.0));
        rings.push(sq(-5_000.0, 300.0, 400.0)); // large, overlapping nothing
        let mut naive = 0;
        for i in 0..rings.len() {
            for j in (i + 1)..rings.len() {
                if rings_share_an_edge(&rings[i], &rings[j]) {
                    naive += 1;
                }
            }
        }
        assert!(naive > 100, "the test field must have many shared edges: {naive}");
        assert_eq!(count_shared_edges(&rings), naive);
    }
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
