//! Manual corrections to the cleaned graph — spec §6.7 (R-EDIT).
//!
//! The automatic ruleset is never perfect on real OSM data, so the analyst
//! must be able to correct it: connect a junction the data missed, continue a
//! street across a gap, sever a crossing that is really a flyover, or gate a
//! street that is closed in reality. Every correction is an explicit,
//! audit-logged, replayable object stored with the study — the manual
//! equivalent of depthmapX's unlink tool, but recorded rather than hidden.
//!
//! Kinds:
//! - `link`   two taps -> a new straight edge joins the two nearest network
//!            points (splitting an edge if a tap lands mid-line).
//! - `unlink` one tap -> at the nearest junction, the straightest through-pair
//!            is separated from the rest: the streets cross without connecting
//!            (depthmapX unlink semantics; use for flyovers/underpasses).
//! - `gate`   one tap -> the edge is cut in two at that point, severing
//!            movement (guardhouse, resident-only exit).

use crate::geo::{
    ang_diff, bearing, point_along, point_in_polygon, polyline_len, project_to_polyline,
    split_polyline, Pt, UtmZone,
};
use crate::graph::{Edge, Net};
use crate::model::{CleaningSummary, Edit, EditKind, LogRow};

/// An edit after snapping: where it landed, and whether it applied.
#[derive(Clone, Debug)]
pub struct AppliedEdit {
    pub kind: EditKind,
    pub lat: f64,
    pub lon: f64,
    pub applied: bool,
    pub note: String,
}

const SNAP_MAX_M: f64 = 60.0;

/// Nearest network position to `p`: either an existing vertex or a point on an
/// edge (which is split to create a vertex). Returns the vertex id.
fn snap_to_vertex(net: &mut Net, p: Pt, max_d: f64) -> Option<(usize, f64)> {
    // existing vertex first (cheap, avoids needless splits)
    let mut best_v: Option<(usize, f64)> = None;
    for v in 0..net.verts.len() {
        if net.adj[v].is_empty() {
            continue;
        }
        let d = net.verts[v].dist(&p);
        if best_v.map(|(_, bd)| d < bd).unwrap_or(true) {
            best_v = Some((v, d));
        }
    }
    if let Some((v, d)) = best_v {
        if d <= 8.0 {
            return Some((v, d));
        }
    }
    // otherwise project onto the nearest edge and split it there
    let mut best: Option<(usize, f64, usize, Pt)> = None;
    for (ei, e) in net.alive_edges() {
        let (d, seg, _t, q) = project_to_polyline(p, &e.poly);
        if best.map(|(_, bd, _, _)| d < bd).unwrap_or(true) {
            best = Some((ei, d, seg, q));
        }
    }
    let (ei, d, seg, q) = best?;
    if d > max_d {
        return match best_v {
            Some((v, dv)) if dv <= max_d => Some((v, dv)),
            _ => None,
        };
    }
    // split the edge at q
    let (p1, p2) = split_polyline(&net.edges[ei].poly, seg, q);
    if p1.len() < 2 || p2.len() < 2 {
        // too close to an end: use that end vertex
        let (a, b) = (net.edges[ei].a, net.edges[ei].b);
        let v = if q.dist(&net.verts[a]) <= q.dist(&net.verts[b]) { a } else { b };
        return Some((v, d));
    }
    let w = net.verts.len();
    net.verts.push(q);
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
    net.edges.push(new_edge);
    net.rebuild_adj();
    Some((w, d))
}

/// R-LINK: join two network positions with a new straight edge.
fn apply_link(net: &mut Net, a: Pt, b: Pt) -> Result<(usize, usize), String> {
    let (va, _) = snap_to_vertex(net, a, SNAP_MAX_M).ok_or("no street near the first point")?;
    let (vb, _) = snap_to_vertex(net, b, SNAP_MAX_M).ok_or("no street near the second point")?;
    if va == vb {
        return Err("both points snapped to the same junction".into());
    }
    let (pa, pb) = (net.verts[va], net.verts[vb]);
    net.edges.push(Edge {
        a: va,
        b: vb,
        poly: vec![pa, pb],
        way_ids: vec![],
        name: Some("(manual link)".into()),
        highway: "manual_link".into(),
        oneway: false,
        link: false,
        roundabout: false,
        level: 0,
        alive: true,
    });
    net.rebuild_adj();
    Ok((va, vb))
}

/// R-UNLINK: at the junction nearest `p`, separate the straightest through
/// pair from the remaining arms — the streets cross without connecting.
fn apply_unlink(net: &mut Net, p: Pt) -> Result<(Pt, usize), String> {
    let mut best: Option<(usize, f64)> = None;
    for v in 0..net.verts.len() {
        if net.adj[v].len() < 3 {
            continue;
        }
        let d = net.verts[v].dist(&p);
        if best.map(|(_, bd)| d < bd).unwrap_or(true) {
            best = Some((v, d));
        }
    }
    let (v, d) = best.ok_or("no junction within reach")?;
    if d > SNAP_MAX_M {
        return Err("no junction within reach".into());
    }
    // bearing of each incident edge as it leaves v
    let incident: Vec<usize> = net.adj[v].clone();
    let bear = |net: &Net, ei: usize| -> f64 {
        let e = &net.edges[ei];
        let poly = &e.poly;
        if e.a == v {
            bearing(poly[0], poly[1])
        } else {
            bearing(poly[poly.len() - 1], poly[poly.len() - 2])
        }
    };
    // straightest pair = closest to 180 deg apart (continuation through v)
    let mut pair: Option<(usize, usize, f64)> = None;
    for i in 0..incident.len() {
        for j in (i + 1)..incident.len() {
            let (bi, bj) = (bear(net, incident[i]), bear(net, incident[j]));
            let straightness = ang_diff(bi, bj); // 180 == perfectly straight
            if pair.map(|(_, _, s)| straightness > s).unwrap_or(true) {
                pair = Some((incident[i], incident[j], straightness));
            }
        }
    }
    let (e1, e2, _) = pair.ok_or("junction has too few arms")?;
    // move the through pair onto a new coincident-but-separate vertex
    let pt = net.verts[v];
    let arms = incident.len();
    let w = net.verts.len();
    net.verts.push(pt);
    net.adj.push(Vec::new());
    for ei in [e1, e2] {
        let e = &mut net.edges[ei];
        if e.a == v {
            e.a = w;
        } else {
            e.b = w;
        }
    }
    net.rebuild_adj();
    // Merge any degree-2 non-loop continuation left at `w` or `v` so a
    // separated flyover / ground road becomes a single continuous street
    // rather than staying broken at the former junction.
    merge_degree2_at(net, w);
    merge_degree2_at(net, v);
    Ok((pt, arms))
}

fn merge_degree2_at(net: &mut Net, u: usize) {
    if net.adj.get(u).map(|a| a.len()).unwrap_or(0) != 2 {
        return;
    }
    let (ea_idx, eb_idx) = (net.adj[u][0], net.adj[u][1]);
    if ea_idx == eb_idx {
        return;
    }
    let (va, vb) = (net.edges[ea_idx].other(u), net.edges[eb_idx].other(u));
    if va == vb {
        return; // pure 2-edge ring: keep as-is
    }
    let mut p1 = net.edges[ea_idx].poly.clone();
    if net.edges[ea_idx].a == u {
        p1.reverse(); // va -> u
    }
    let mut p2 = net.edges[eb_idx].poly.clone();
    if net.edges[eb_idx].b == u {
        p2.reverse(); // u -> vb
    }
    let mut poly = p1;
    poly.extend_from_slice(&p2[1..]);
    let mut way_ids = net.edges[ea_idx].way_ids.clone();
    way_ids.extend_from_slice(&net.edges[eb_idx].way_ids);
    way_ids.sort_unstable();
    way_ids.dedup();
    let name = net.edges[ea_idx].name.clone().or_else(|| net.edges[eb_idx].name.clone());
    let highway = net.edges[ea_idx].highway.clone();
    let oneway = net.edges[ea_idx].oneway && net.edges[eb_idx].oneway;
    let link = net.edges[ea_idx].link && net.edges[eb_idx].link;
    let level = net.edges[ea_idx].level;
    net.edges[ea_idx].alive = false;
    net.edges[eb_idx].alive = false;
    net.edges.push(Edge {
        a: va,
        b: vb,
        poly,
        way_ids,
        name,
        highway,
        oneway,
        link,
        roundabout: false,
        level,
        alive: true,
    });
    net.rebuild_adj();
}

/// R-EXTEND: continue the cut-off street nearest `p` along its own bearing
/// until it meets another street, then connect there (splitting the target).
/// One tap, no kink — the street carries on exactly the way it was heading.
fn apply_extend(net: &mut Net, p: Pt, max_m: f64) -> Result<(f64, Pt), String> {
    // nearest dead-end vertex to the tap
    let mut best: Option<(usize, f64)> = None;
    for v in 0..net.verts.len() {
        if net.adj[v].len() != 1 {
            continue;
        }
        let d = net.verts[v].dist(&p);
        if best.map(|(_, bd)| d < bd).unwrap_or(true) {
            best = Some((v, d));
        }
    }
    let (v, d) = best.ok_or("no cut-off street end within reach")?;
    if d > SNAP_MAX_M {
        return Err("no cut-off street end within reach".into());
    }
    let own = net.adj[v][0];
    let own_level = net.edges[own].level;
    let q = net.verts[v];
    // outgoing direction at the dead end (last drawn segment of the street)
    let poly = &net.edges[own].poly;
    let dir = if net.edges[own].b == v {
        let n = poly.len();
        Pt { x: poly[n - 1].x - poly[n - 2].x, y: poly[n - 1].y - poly[n - 2].y }
    } else {
        Pt { x: poly[0].x - poly[1].x, y: poly[0].y - poly[1].y }
    };
    let dl = (dir.x * dir.x + dir.y * dir.y).sqrt();
    if dl < 1e-6 {
        return Err("street end has no direction to follow".into());
    }
    let (dx, dy) = (dir.x / dl, dir.y / dl);
    // first intersection of the ray with any other alive edge on the same level
    let mut hit: Option<(usize, f64, usize, Pt)> = None; // (edge, t, seg, point)
    for (ei, e) in net.alive_edges() {
        if ei == own || e.level != own_level {
            continue;
        }
        for si in 0..e.poly.len().saturating_sub(1) {
            let (a, b) = (e.poly[si], e.poly[si + 1]);
            let (ex, ey) = (b.x - a.x, b.y - a.y);
            let den = dx * ey - dy * ex;
            if den.abs() < 1e-12 {
                continue; // parallel
            }
            let t = ((a.x - q.x) * ey - (a.y - q.y) * ex) / den;
            let sgm = ((a.x - q.x) * dy - (a.y - q.y) * dx) / den;
            if t > 0.5 && t <= max_m && (0.0..=1.0).contains(&sgm) {
                if hit.map(|(_, bt, _, _)| t < bt).unwrap_or(true) {
                    hit = Some((ei, t, si, Pt { x: q.x + dx * t, y: q.y + dy * t }));
                }
            }
        }
    }
    let (ei, t, seg, at) = hit.ok_or("nothing to connect to along that street's direction")?;
    // split the target edge at the meeting point
    let (p1, p2) = split_polyline(&net.edges[ei].poly, seg, at);
    let w = if p1.len() < 2 || p2.len() < 2 {
        let (a, b) = (net.edges[ei].a, net.edges[ei].b);
        if at.dist(&net.verts[a]) <= at.dist(&net.verts[b]) { a } else { b }
    } else {
        let w = net.verts.len();
        net.verts.push(at);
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
        net.edges.push(new_edge);
        w
    };
    // grow the street's own geometry to the meeting point
    let target_pos = net.verts[w];
    let e = &mut net.edges[own];
    if e.b == v {
        e.poly.push(target_pos);
        e.b = w;
    } else {
        e.poly.insert(0, target_pos);
        e.a = w;
    }
    net.rebuild_adj();
    Ok((t, target_pos))
}

/// R-GATE: cut the nearest edge in two at the tapped point.
/// Replace a street's interior geometry with the straight line between its
/// endpoints (R-STRAIGHTEN).
///
/// Refuses when the street genuinely curves. The test is how far the interior
/// wanders from the straight chord: a drafting kink is a small excursion on an
/// otherwise straight line, whereas a real curve leaves the chord by a large
/// fraction of its own length. Straightening the latter would be inventing
/// geometry, so we decline and say why.
///
/// Endpoints are shared vertices, so they never move: topology is unchanged and
/// only the shape between them is redrawn.
fn apply_straighten(net: &mut Net, p: Pt) -> Result<(f64, f64), String> {
    let mut best: Option<(usize, f64)> = None;
    for (ei, e) in net.alive_edges() {
        let (d, _, _, _) = project_to_polyline(p, &e.poly);
        if best.map(|(_, bd)| d < bd).unwrap_or(true) {
            best = Some((ei, d));
        }
    }
    let (ei, d) = best.ok_or("no street near that point")?;
    if d > SNAP_MAX_M {
        return Err("no street near that point".into());
    }

    let poly = net.edges[ei].poly.clone();
    if poly.len() <= 2 {
        return Err("that street is already straight".into());
    }
    let (a, b) = (poly[0], poly[poly.len() - 1]);
    let chord = a.dist(&b);
    if chord < 1e-6 {
        return Err("that street forms a loop and cannot be straightened".into());
    }

    // furthest interior departure from the straight chord
    let chord_line = [a, b];
    let mut max_dev: f64 = 0.0;
    for q in &poly[1..poly.len() - 1] {
        let (d, _, _, _) = project_to_polyline(*q, &chord_line);
        max_dev = max_dev.max(d);
    }
    // A kink is a small excursion; a curve is a large one. 15% of the chord,
    // capped at 10 m, keeps genuine bends (and every roundabout arc) safe.
    let limit = (0.15 * chord).min(10.0);
    if max_dev > limit {
        return Err(format!(
            "that street really curves ({max_dev:.0} m off the straight line) — \
             straightening it would misreport its shape"
        ));
    }

    // how much turning this actually removes, measured the way the analysis
    // measures it: the departure bearing sampled a few metres in from each end
    let before_0 = probe_bearing(&poly, false);
    let before_1 = probe_bearing(&poly, true);
    let straight = vec![a, b];
    let turned = ang_diff(before_0, probe_bearing(&straight, false)).abs()
        + ang_diff(before_1, probe_bearing(&straight, true)).abs();

    // length is derived from the geometry, so replacing the polyline is enough
    net.edges[ei].poly = straight;
    Ok((max_dev, turned))
}

/// Bearing a few metres in from one end, mirroring segment::departure_bearing.
fn probe_bearing(poly: &[Pt], from_far_end: bool) -> f64 {
    let len: f64 = poly.windows(2).map(|w| w[0].dist(&w[1])).sum();
    let probe = (len / 2.0).clamp(0.5, 15.0);
    if from_far_end {
        let rev: Vec<Pt> = poly.iter().rev().copied().collect();
        bearing(rev[0], point_along(&rev, probe))
    } else {
        bearing(poly[0], point_along(poly, probe))
    }
}

fn apply_gate(net: &mut Net, p: Pt) -> Result<Pt, String> {
    let mut best: Option<(usize, f64, f64)> = None; // (edge, dist, t)
    for (ei, e) in net.alive_edges() {
        let len = e.len();
        if len < 4.0 {
            continue;
        }
        let steps = (len / 5.0).ceil().max(2.0) as usize;
        for k in 0..=steps {
            let t = k as f64 / steps as f64;
            let q = point_along(&e.poly, len * t);
            let d = q.dist(&p);
            if best.map(|(_, bd, _)| d < bd).unwrap_or(true) {
                best = Some((ei, d, t));
            }
        }
    }
    let (ei, d, t) = best.ok_or("no street within reach")?;
    if d > SNAP_MAX_M {
        return Err("no street within reach".into());
    }
    let t = t.clamp(0.05, 0.95);
    let e = net.edges[ei].clone();
    let len = e.len();
    let cut = point_along(&e.poly, len * t);
    let (mut p1, mut p2) = (Vec::new(), vec![cut]);
    let mut acc = 0.0;
    let target = len * t;
    for w in e.poly.windows(2) {
        if p1.is_empty() {
            p1.push(w[0]);
        }
        let seg = w[0].dist(&w[1]);
        if acc + seg < target {
            p1.push(w[1]);
        } else if acc <= target {
            p1.push(cut);
        }
        if acc >= target {
            p2.push(w[1]);
        } else if acc + seg > target && *p2.last().unwrap() != w[1] {
            p2.push(w[1]);
        }
        acc += seg;
    }
    let dedupe = |v: Vec<Pt>| -> Vec<Pt> {
        let mut out: Vec<Pt> = Vec::with_capacity(v.len());
        for pt in v {
            if out.last().map(|l| l.dist(&pt) > 1e-6).unwrap_or(true) {
                out.push(pt);
            }
        }
        out
    };
    p1 = dedupe(p1);
    p2 = dedupe(p2);
    if p1.len() < 2 || p2.len() < 2 {
        return Err("street too short to gate".into());
    }
    let va = net.verts.len();
    net.verts.push(cut);
    let vb = net.verts.len();
    net.verts.push(cut);
    net.adj.push(Vec::new());
    net.adj.push(Vec::new());
    let mut e1 = e.clone();
    e1.b = va;
    e1.poly = p1;
    let mut e2 = e.clone();
    e2.a = vb;
    e2.poly = p2;
    net.edges[ei].alive = false;
    net.edges.push(e1);
    net.edges.push(e2);
    net.rebuild_adj();
    Ok(cut)
}

/// Which corrections to apply in this pass.
///
/// Order matters and is load-bearing:
/// 1. `Structural` (links/unlinks) runs BEFORE the largest-component filter,
///    so a manual link can rescue a stranded fragment.
/// 2. `Gates` runs AFTER it, so deliberately severed areas (a gated village
///    cut off at its entrance) STAY on the map as unreachable network — the
///    whole point of the gates-on/off comparison — instead of being deleted
///    as a smaller component.
#[derive(Clone, Copy, PartialEq)]
pub enum EditPhase {
    Structural,
    Gates,
}

/// Proper segment-segment intersection in 2D. Returns `Some((t, u, pt))` where
/// `t in (eps, 1-eps)` on segment `a1..a2` and `u in [0, 1]` on segment `b1..b2`.
fn seg_cross(a1: Pt, a2: Pt, b1: Pt, b2: Pt) -> Option<(f64, f64, Pt)> {
    let (r_x, r_y) = (a2.x - a1.x, a2.y - a1.y);
    let (s_x, s_y) = (b2.x - b1.x, b2.y - b1.y);
    let denom = r_x * s_y - r_y * s_x;
    if denom.abs() < 1e-10 {
        return None;
    }
    let (qp_x, qp_y) = (b1.x - a1.x, b1.y - a1.y);
    let t = (qp_x * s_y - qp_y * s_x) / denom;
    let u = (qp_x * r_y - qp_y * r_x) / denom;
    if t > 1e-4 && t < 1.0 - 1e-4 && u >= -1e-6 && u <= 1.0 + 1e-6 {
        let u = u.clamp(0.0, 1.0);
        Some((t, u, Pt { x: a1.x + t * r_x, y: a1.y + t * r_y }))
    } else {
        None
    }
}

/// R-CLEAR (v1.3a): clear existing streets inside a closed redevelopment site
/// polygon. Edges wholly inside (or with midpoint inside) are removed cleanly
/// so a new masterplan network can be sketched or imported inside the parcel.
fn apply_clear_polygon(net: &mut Net, ring: &[Pt]) -> Result<usize, String> {
    if ring.len() < 3 {
        return Err("site polygon needs at least 3 points".into());
    }
    let mut removed = 0usize;
    let n_edges = net.edges.len();
    for ei in 0..n_edges {
        if !net.edges[ei].alive {
            continue;
        }
        let len = net.edges[ei].len();
        if len <= 1e-6 {
            continue;
        }
        let mid = point_along(&net.edges[ei].poly, len * 0.5);
        let a_in = point_in_polygon(net.edges[ei].poly[0], ring);
        let b_in = point_in_polygon(*net.edges[ei].poly.last().unwrap(), ring);
        let mid_in = point_in_polygon(mid, ring);
        if mid_in || (a_in && b_in) {
            net.edges[ei].alive = false;
            removed += 1;
        }
    }
    if removed > 0 {
        net.rebuild_adj();
    }
    Ok(removed)
}

/// Snap a point to an existing vertex or split an existing edge within `max_d`,
/// or create a brand-new standalone vertex if nothing is within `max_d`.
fn snap_or_add_vertex(net: &mut Net, p: Pt, max_d: f64) -> usize {
    if max_d > 0.0 {
        if let Some((v, _)) = snap_to_vertex(net, p, max_d) {
            return v;
        }
    }
    let v = net.verts.len();
    net.verts.push(p);
    net.adj.push(Vec::new());
    v
}

/// R-DRAW (v1.3a / v1.4a): insert a proposed multi-point street polyline with
/// the Proposal Sanitiser:
/// 1. Dedupe consecutive vertices closer than 0.5 m; drop stubs < 1.0 m.
/// 2. Split any existing alive edge crossed by the drawn polyline and break
///    the drawn polyline at every crossing so planar intersections connect.
/// 3. Snap start and end (and vertices within `snap_m`, default 12 m) onto
///    the existing network via `snap_to_vertex`.
fn apply_draw_street(
    net: &mut Net,
    raw_pts: &[Pt],
    name: Option<&str>,
    snap_m: f64,
) -> Result<(usize, f64), String> {
    if raw_pts.len() < 2 {
        return Err("drawn street needs at least 2 points".into());
    }
    // 1. Dedupe consecutive vertices < 0.5 m apart.
    let mut clean_pts: Vec<Pt> = Vec::with_capacity(raw_pts.len());
    for &p in raw_pts {
        if clean_pts.last().map(|l| l.dist(&p) >= 0.5).unwrap_or(true) {
            clean_pts.push(p);
        }
    }
    if clean_pts.len() < 2 || polyline_len(&clean_pts) < 1.0 {
        return Err("drawn street is shorter than 1 m".into());
    }

    let snap_r = snap_m.clamp(0.0, 50.0);
    let label = name
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .unwrap_or("(drawn street)")
        .to_string();

    // 2. Break each chord of the drawn polyline at planar crossings against
    //    existing alive level-0 edges, collecting ordered sub-chains.
    let mut sub_edges: Vec<Vec<Pt>> = Vec::new();
    let mut current: Vec<Pt> = vec![clean_pts[0]];
    for chord in clean_pts.windows(2) {
        let (a, b) = (chord[0], chord[1]);
        let mut hits: Vec<(f64, Pt)> = Vec::new();
        for (_, e) in net.alive_edges() {
            if e.level != 0 {
                continue;
            }
            for seg in e.poly.windows(2) {
                if let Some((t, _u, pt)) = seg_cross(a, b, seg[0], seg[1]) {
                    if pt.dist(&a) > 0.5 && pt.dist(&b) > 0.5 {
                        hits.push((t, pt));
                    }
                }
            }
        }
        hits.sort_by(|x, y| x.0.total_cmp(&y.0));
        // Dedupe coincident hits (e.g. crossing right through an existing vertex).
        let mut uniq_hits: Vec<Pt> = Vec::new();
        for (_, pt) in hits {
            if uniq_hits.last().map(|l| l.dist(&pt) >= 0.5).unwrap_or(true) {
                uniq_hits.push(pt);
            }
        }
        for hp in uniq_hits {
            current.push(hp);
            if current.len() >= 2 && polyline_len(&current) >= 0.5 {
                sub_edges.push(current);
            }
            current = vec![hp];
        }
        current.push(b);
    }
    if current.len() >= 2 && polyline_len(&current) >= 0.5 {
        sub_edges.push(current);
    }

    if sub_edges.is_empty() {
        return Err("drawn street produced no valid segments".into());
    }

    let mut added_segs = 0usize;
    let mut total_len = 0.0f64;
    let n_sub = sub_edges.len();
    for (idx, mut poly) in sub_edges.into_iter().enumerate() {
        let p_start = poly[0];
        let p_end = *poly.last().unwrap();
        // Snap endpoints (and crossing points) onto existing network vertices/edges.
        let start_snap = if idx == 0 { snap_r } else { 2.0 };
        let end_snap = if idx + 1 == n_sub { snap_r } else { 2.0 };
        let va = snap_or_add_vertex(net, p_start, start_snap);
        let vb = snap_or_add_vertex(net, p_end, end_snap);
        if va == vb {
            continue;
        }
        poly[0] = net.verts[va];
        let last = poly.len() - 1;
        poly[last] = net.verts[vb];
        let len = polyline_len(&poly);
        if len < 0.5 {
            continue;
        }
        net.edges.push(Edge {
            a: va,
            b: vb,
            poly,
            way_ids: vec![],
            name: Some(label.clone()),
            highway: "proposed".into(),
            oneway: false,
            link: false,
            roundabout: false,
            level: 0,
            alive: true,
        });
        net.rebuild_adj();
        added_segs += 1;
        total_len += len;
    }

    if added_segs == 0 {
        return Err("drawn street collapsed to a single junction".into());
    }
    Ok((added_segs, total_len))
}

/// Apply the analyst's corrections in order, logging every one (R6.5).
pub fn apply_edits(
    net: &mut Net,
    edits: &[Edit],
    zone: UtmZone,
    log: &mut Vec<LogRow>,
    summary: &mut CleaningSummary,
    phase: EditPhase,
    max_extend: f64,
) -> Vec<AppliedEdit> {
    // Within Structural phase, apply ClearPolygon first (clearing existing
    // streets inside a site parcel), then DrawStreet (inserting proposed
    // streets), then all other structural edits in analyst order.
    let mut ordered: Vec<&Edit> = Vec::with_capacity(edits.len());
    if phase == EditPhase::Structural {
        for ed in edits {
            if ed.kind == EditKind::ClearPolygon {
                ordered.push(ed);
            }
        }
        for ed in edits {
            if ed.kind == EditKind::DrawStreet {
                ordered.push(ed);
            }
        }
        for ed in edits {
            if !matches!(ed.kind, EditKind::Gate | EditKind::ClearPolygon | EditKind::DrawStreet) {
                ordered.push(ed);
            }
        }
    } else {
        for ed in edits {
            if ed.kind == EditKind::Gate {
                ordered.push(ed);
            }
        }
    }

    let mut out = Vec::with_capacity(ordered.len());
    for ed in ordered {
        let p = if !ed.points.is_empty() {
            zone.project(ed.points[0][0], ed.points[0][1])
        } else {
            zone.project(ed.lat, ed.lon)
        };
        let (applied, note, rule, action) = match ed.kind {
            // L7: handled inside cleaning, before this phase runs — the rule
            // is told to spare that roundabout rather than anything being
            // undone here. Recorded so the audit log still shows the ask.
            EditKind::KeepRoundabout => (
                true,
                "roundabout kept at the analyst's request".to_string(),
                "R6.1",
                "roundabout_kept",
            ),
            EditKind::ClearPolygon => {
                let ring: Vec<Pt> =
                    ed.points.iter().map(|ll| zone.project(ll[0], ll[1])).collect();
                match apply_clear_polygon(net, &ring) {
                    Ok(removed) => {
                        summary.parcels_cleared += 1;
                        (
                            true,
                            format!("cleared {removed} street(s) inside site parcel"),
                            "R-CLEAR",
                            "parcel_cleared",
                        )
                    }
                    Err(e) => (false, e, "R-CLEAR", "clear_failed"),
                }
            }
            EditKind::DrawStreet => {
                let pts: Vec<Pt> =
                    ed.points.iter().map(|ll| zone.project(ll[0], ll[1])).collect();
                let snap_m = ed.snap_m.unwrap_or(12.0);
                match apply_draw_street(net, &pts, ed.name.as_deref(), snap_m) {
                    Ok((segs, len_m)) => {
                        summary.streets_drawn += 1;
                        (
                            true,
                            format!("drawn street added ({segs} seg(s), {len_m:.0} m)"),
                            "R-DRAW",
                            "street_drawn",
                        )
                    }
                    Err(e) => (false, e, "R-DRAW", "draw_failed"),
                }
            }
            EditKind::Link => {
                let b = match (ed.lat2, ed.lon2) {
                    (Some(la), Some(lo)) => zone.project(la, lo),
                    _ => {
                        out.push(AppliedEdit {
                            kind: ed.kind,
                            lat: ed.lat,
                            lon: ed.lon,
                            applied: false,
                            note: "link needs two points".into(),
                        });
                        continue;
                    }
                };
                match apply_link(net, p, b) {
                    Ok(_) => {
                        summary.links_added += 1;
                        (true, "connected".to_string(), "R-LINK", "link_added")
                    }
                    Err(e) => (false, e, "R-LINK", "link_failed"),
                }
            }
            EditKind::Unlink => match apply_unlink(net, p) {
                Ok((_, arms)) => {
                    summary.unlinks_applied += 1;
                    (true, format!("crossing separated ({arms} arms)"), "R-UNLINK", "unlink_applied")
                }
                Err(e) => (false, e, "R-UNLINK", "unlink_failed"),
            },
            EditKind::Extend => match apply_extend(net, p, max_extend) {
                Ok((len, _)) => {
                    summary.extends_applied += 1;
                    (true, format!("continued {len:.0} m to the next street"),
                        "R-EXTEND", "street_extended")
                }
                Err(e) => (false, e, "R-EXTEND", "extend_failed"),
            },
            EditKind::Straighten => match apply_straighten(net, p) {
                Ok((dev, turned)) => {
                    summary.straightens_applied += 1;
                    (true,
                        format!("kink removed ({dev:.1} m off line, {turned:.0}° of turning)"),
                        "R-STRAIGHTEN", "street_straightened")
                }
                Err(e) => (false, e, "R-STRAIGHTEN", "straighten_failed"),
            },
            EditKind::Gate => match apply_gate(net, p) {
                Ok(_) => {
                    summary.gates_applied += 1;
                    (true, "street severed".to_string(), "R-GATE", "gate_cut")
                }
                Err(e) => (false, e, "R-GATE", "gate_failed"),
            },
        };
        let (rep_lat, rep_lon) = if !ed.points.is_empty() {
            (ed.points[0][0], ed.points[0][1])
        } else {
            (ed.lat, ed.lon)
        };
        log.push(LogRow {
            rule_id: rule.into(),
            osm_way_ids: vec![],
            action: action.into(),
            detail: format!("{rep_lat:.6},{rep_lon:.6} — {note}"),
            at: Some((p.x, p.y)),
        });
        out.push(AppliedEdit { kind: ed.kind, lat: rep_lat, lon: rep_lon, applied, note });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn edge(poly: Vec<Pt>) -> Edge {
        Edge {
            a: 0,
            b: 1,
            poly,
            way_ids: vec![],
            name: None,
            highway: "residential".into(),
            oneway: false,
            link: false,
            roundabout: false,
            level: 0,
            alive: true,
        }
    }

    fn net_with(poly: Vec<Pt>) -> Net {
        let (a, b) = (poly[0], poly[poly.len() - 1]);
        Net { verts: vec![a, b], edges: vec![edge(poly)], adj: vec![vec![0], vec![0]] }
    }

    /// A 200 m street carrying a 2 m drafting kink: straightened, endpoints kept.
    #[test]
    fn straighten_removes_a_drafting_kink() {
        let mut net = net_with(vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 2.0 }, // the kink
            Pt { x: 200.0, y: 0.0 },
        ]);
        let (dev, turned) = apply_straighten(&mut net, Pt { x: 100.0, y: 2.0 })
            .expect("a 2 m kink on a 200 m street should straighten");
        assert!((dev - 2.0).abs() < 0.01, "deviation reported as {dev}");
        assert!(turned > 0.0, "straightening should remove some turning");
        assert_eq!(net.edges[0].poly.len(), 2, "interior vertices should be gone");
        assert_eq!(net.edges[0].poly[0], Pt { x: 0.0, y: 0.0 }, "start must not move");
        assert_eq!(net.edges[0].poly[1], Pt { x: 200.0, y: 0.0 }, "end must not move");
    }

    /// A genuine curve is refused rather than misreported as a straight line.
    #[test]
    fn straighten_refuses_a_real_curve() {
        // quarter arc, radius 100: departs its chord by ~29 m
        let poly: Vec<Pt> = (0..=8)
            .map(|i| {
                let t = i as f64 / 8.0 * std::f64::consts::FRAC_PI_2;
                Pt { x: 100.0 * t.sin(), y: 100.0 * (1.0 - t.cos()) }
            })
            .collect();
        let mut net = net_with(poly);
        let err = apply_straighten(&mut net, Pt { x: 70.0, y: 30.0 })
            .expect_err("a real curve must not be straightened");
        assert!(err.contains("really curves"), "unexpected message: {err}");
        assert!(net.edges[0].poly.len() > 2, "geometry must be left alone");
    }

    /// Nothing to do on a street that is already two points.
    #[test]
    fn straighten_declines_an_already_straight_street() {
        let mut net = net_with(vec![Pt { x: 0.0, y: 0.0 }, Pt { x: 50.0, y: 0.0 }]);
        let err = apply_straighten(&mut net, Pt { x: 25.0, y: 0.0 }).expect_err("no-op");
        assert!(err.contains("already straight"), "unexpected message: {err}");
    }

    /// v1.3a: ClearPolygon removes existing roads inside a site parcel while
    /// leaving surrounding streets untouched, and DrawStreet stitches a new
    /// road across an existing street, splitting both at the planar crossing.
    #[test]
    fn clear_polygon_and_draw_street_stitch_cleanly() {
        let mut net = Net {
            verts: vec![
                Pt { x: 0.0, y: 0.0 },
                Pt { x: 200.0, y: 0.0 },
                Pt { x: 100.0, y: 10.0 },
                Pt { x: 100.0, y: 90.0 },
            ],
            edges: vec![
                Edge {
                    a: 0,
                    b: 1,
                    poly: vec![Pt { x: 0.0, y: 0.0 }, Pt { x: 200.0, y: 0.0 }],
                    way_ids: vec![1],
                    name: Some("Main St".into()),
                    highway: "residential".into(),
                    oneway: false,
                    link: false,
                    roundabout: false,
                    level: 0,
                    alive: true,
                },
                Edge {
                    a: 2,
                    b: 3,
                    poly: vec![Pt { x: 100.0, y: 10.0 }, Pt { x: 100.0, y: 90.0 }],
                    way_ids: vec![2],
                    name: Some("Old Alley".into()),
                    highway: "residential".into(),
                    oneway: false,
                    link: false,
                    roundabout: false,
                    level: 0,
                    alive: true,
                },
            ],
            adj: vec![vec![0], vec![0], vec![1], vec![1]],
        };
        // Clear polygon covering Old Alley (y in 5..95) but NOT Main St (y = 0)
        let ring = vec![
            Pt { x: 50.0, y: 5.0 },
            Pt { x: 150.0, y: 5.0 },
            Pt { x: 150.0, y: 95.0 },
            Pt { x: 50.0, y: 95.0 },
        ];
        let cleared = apply_clear_polygon(&mut net, &ring).unwrap();
        assert_eq!(cleared, 1, "only Old Alley should be cleared");
        assert!(net.edges[0].alive, "Main St outside parcel stays alive");
        assert!(!net.edges[1].alive, "Old Alley inside parcel is cleared");

        // Draw a new street crossing Main St from (100, -50) to (100, 80)
        let (segs, len) = apply_draw_street(
            &mut net,
            &[Pt { x: 100.0, y: -50.0 }, Pt { x: 100.0, y: 80.0 }],
            Some("New Spine"),
            10.0,
        )
        .unwrap();
        assert_eq!(segs, 2, "crossing Main St splits drawn street into 2 segments");
        assert!((len - 130.0).abs() < 1.0, "total drawn length ~130 m, got {len}");
        // Main St should also be split at (100, 0), giving a degree-4 crossroads!
        let has_deg4 = net.adj.iter().any(|a| a.len() == 4);
        assert!(has_deg4, "drawn street must form a connected 4-way junction with Main St");
    }
}
