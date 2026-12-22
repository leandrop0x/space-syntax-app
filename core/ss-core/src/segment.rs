//! Segment graph construction with continuous angular turn costs.
//!
//! SPDX-License-Identifier: MIT OR Apache-2.0
//!
//! After network cleaning, each surviving edge becomes one undirected segment
//! with two entry ends (0 = polyline start, 1 = polyline end). Transitions at
//! shared junctions carry exact continuous angular deflection in right-angle
//! turn units: `theta_deg / 90.0` in `[0.0, 2.0]` (0.0 = straight through,
//! 1.0 = 90-degree turn, 2.0 = 180-degree reversal).

use crate::geo::{ang_diff, bearing, point_along, Pt};
use crate::graph::Net;
use crate::model::Params;

#[derive(Clone, Debug)]
pub struct Segment {
    pub id: String,
    pub poly: Vec<Pt>,
    pub len: f64,
    pub name: Option<String>,
    pub highway: String,
    pub way_ids: Vec<i64>,
}

#[derive(Clone, Copy, Debug)]
pub struct Conn {
    pub seg: usize,
    /// End of the target segment being entered (0 = polyline start, 1 = polyline end).
    pub end: u8,
    /// Continuous angular deflection cost in right-angle turns (`1.0 == 90 deg`).
    pub ang: f64,
}

pub struct SegGraph {
    pub segs: Vec<Segment>,
    /// `conns[s][e]` holds outgoing transitions when exiting segment `s` at end `e`,
    /// sorted deterministically by `(target_seg, target_end)`.
    pub conns: Vec<[Vec<Conn>; 2]>,
}

/// Deterministic FNV-1a segment identifier over way IDs and rounded endpoints
/// (plus midpoint for closed loops).
fn seg_id(way_ids: &[i64], poly: &[Pt], a: Pt, b: Pt) -> String {
    let mut h: u64 = 0xcbf29ce484222325;
    let mut eat = |v: i64| {
        for byte in v.to_le_bytes() {
            h ^= byte as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
    };
    for &w in way_ids {
        eat(w);
    }
    eat((a.x * 10.0).round() as i64);
    eat((a.y * 10.0).round() as i64);
    eat((b.x * 10.0).round() as i64);
    eat((b.y * 10.0).round() as i64);
    if a.dist(&b) < 1e-3 {
        let len: f64 = poly.windows(2).map(|w| w[0].dist(&w[1])).sum();
        let mid = point_along(poly, len / 2.0);
        eat((mid.x * 10.0).round() as i64);
        eat((mid.y * 10.0).round() as i64);
    }
    format!("{:016x}", h)
}

/// Departure bearing from a segment end, sampled a short distance inward to
/// dampen single-vertex digitisation jitter.
fn departure_bearing(poly: &[Pt], end: u8, len: f64) -> f64 {
    let probe = (len / 2.0).min(15.0).max(0.5);
    match end {
        0 => bearing(poly[0], point_along(poly, probe)),
        _ => {
            let rev: Vec<Pt> = poly.iter().rev().copied().collect();
            bearing(rev[0], point_along(&rev, probe))
        }
    }
}

/// Continuous angular turn cost in right-angle turn units (`theta_deg / 90.0`).
///
/// - `0.0 deg`   -> `0.0` (straight continuation)
/// - `45.0 deg`  -> `0.5`
/// - `90.0 deg`  -> `1.0` (right angle)
/// - `180.0 deg` -> `2.0` (full hairpin reversal)
#[inline]
pub fn angular_turn_cost(theta_deg: f64) -> f64 {
    (theta_deg / 90.0).clamp(0.0, 2.0)
}

pub fn build(net: &Net, _params: &Params) -> SegGraph {
    let alive: Vec<usize> = net.alive_edges().map(|(i, _)| i).collect();
    let mut seg_of_edge = vec![usize::MAX; net.edges.len()];
    let mut segs = Vec::with_capacity(alive.len());
    let mut seen_ids: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    for (si, &ei) in alive.iter().enumerate() {
        let e = &net.edges[ei];
        seg_of_edge[ei] = si;
        let base_id = seg_id(&e.way_ids, &e.poly, e.poly[0], *e.poly.last().unwrap());
        let cnt = seen_ids.entry(base_id.clone()).or_insert(0);
        *cnt += 1;
        let id = if *cnt == 1 { base_id } else { format!("{base_id}_{cnt}") };
        segs.push(Segment {
            id,
            poly: e.poly.clone(),
            len: e.len(),
            name: e.name.clone(),
            highway: e.highway.clone(),
            way_ids: e.way_ids.clone(),
        });
    }

    let mut conns: Vec<[Vec<Conn>; 2]> = vec![[Vec::new(), Vec::new()]; segs.len()];
    for v in 0..net.verts.len() {
        let mut incid: Vec<(usize, u8, f64)> = Vec::new();
        for &ei in &net.adj[v] {
            let e = &net.edges[ei];
            if !e.alive {
                continue;
            }
            let si = seg_of_edge[ei];
            let s = &segs[si];
            if e.a == v {
                incid.push((si, 0, departure_bearing(&s.poly, 0, s.len)));
            }
            if e.b == v {
                incid.push((si, 1, departure_bearing(&s.poly, 1, s.len)));
            }
        }
        for i in 0..incid.len() {
            for j in 0..incid.len() {
                if i == j {
                    continue;
                }
                let (si, ei_end, bi) = incid[i];
                let (sj, ej_end, bj) = incid[j];
                if si == sj {
                    continue; // no U-turn back into the same segment
                }
                // Arriving along i (heading = reverse of departure), departing along j.
                let theta = ang_diff((bi + 180.0) % 360.0, bj);
                let ang = angular_turn_cost(theta);
                conns[si][ei_end as usize].push(Conn { seg: sj, end: ej_end, ang });
            }
        }
    }

    for c in conns.iter_mut() {
        for side in c.iter_mut() {
            side.sort_by(|a, b| a.seg.cmp(&b.seg).then(a.end.cmp(&b.end)));
        }
    }

    SegGraph { segs, conns }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn continuous_angular_turn_costs() {
        assert_eq!(angular_turn_cost(0.0), 0.0);
        assert!((angular_turn_cost(45.0) - 0.5).abs() < 1e-12);
        assert!((angular_turn_cost(60.0) - (2.0 / 3.0)).abs() < 1e-12);
        assert!((angular_turn_cost(90.0) - 1.0).abs() < 1e-12);
        assert!((angular_turn_cost(180.0) - 2.0).abs() < 1e-12);
        assert_eq!(angular_turn_cost(-5.0), 0.0);
        assert_eq!(angular_turn_cost(200.0), 2.0);
    }
}
