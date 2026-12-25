//! Segment graph construction with continuous angular turn costs.
//!
//! SPDX-License-Identifier: MIT OR Apache-2.0
//!
//! After network cleaning, each surviving edge becomes one undirected segment
//! with two entry ends (0 = polyline start, 1 = polyline end). Transitions at
//! shared junctions carry exact continuous angular deflection in right-angle
//! turn units: `theta_deg / 90.0` in `[0.0, 2.0]` (0.0 = straight through,
//! 1.0 = 90-degree turn, 2.0 = 180-degree reversal).

use crate::geo::{ang_diff, bearing, point_along, project_to_polyline, Pt, UtmZone};
use crate::graph::Net;
use crate::model::{Params, WeightMode};

#[derive(Clone, Debug)]
pub struct Segment {
    pub id: String,
    pub poly: Vec<Pt>,
    pub len: f64,
    pub name: Option<String>,
    pub highway: String,
    pub way_ids: Vec<i64>,
    /// v1.4b: optional origin/destination attraction weight (default 1.0).
    pub weight: f64,
    /// v1.4b: optional unsigned average grade in percent (`|dz|/len * 100`, default 0.0).
    pub slope_pct: f64,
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
            weight: 1.0,
            slope_pct: 0.0,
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

/// Waldo Tobler (1993) Hiking Function (UCSB NCGIA Technical Report 93-1,
/// public academic formula): walking speed in km/h on signed fractional grade
/// `s = dz / dx` (positive = uphill, negative = downhill).
/// Peaks at ~6.0 km/h on a gentle -5% downhill; flat (0%) is ~5.037 km/h.
#[inline]
pub fn tobler_speed_kmh(signed_grade: f64) -> f64 {
    6.0 * (-3.5 * (signed_grade + 0.05).abs()).exp()
}

/// Directed extra impedance (in right-angle turn equivalents) from climbing or
/// descending a segment of length `seg_len_m` at signed grade `dz / len`.
/// Zero when `strength <= 0` or on flat/gentle downhill (`effort <= 1.0`).
#[inline]
pub fn tobler_slope_penalty(signed_grade: f64, seg_len_m: f64, strength: f64) -> f64 {
    if strength <= 0.0 || seg_len_m <= 0.5 || !signed_grade.is_finite() {
        return 0.0;
    }
    let v_flat = tobler_speed_kmh(0.0);
    let v = tobler_speed_kmh(signed_grade.clamp(-0.6, 0.6));
    let effort = (v_flat / v).clamp(0.75, 5.0);
    if effort <= 1.0 {
        return 0.0;
    }
    let len_factor = (seg_len_m / 100.0).clamp(0.2, 3.0);
    strength * (effort - 1.0) * len_factor
}

/// Apply optional v1.4b Brandes segment weights (`WeightMode`) and Tobler (1993)
/// 3D slope penalties on directed half-edge transitions.
///
/// Fast no-op when `weight_mode == None` and `!slope.enabled`, guaranteeing
/// bit-for-bit identical graphs for all default runs.
pub fn apply_weights_and_slope(g: &mut SegGraph, zone: UtmZone, params: &Params) {
    let want_weights = params.weight_mode != WeightMode::None;
    let want_slope = params.slope.enabled
        && params.slope.strength > 0.0
        && !params.elevations.is_empty();
    if !want_weights && !want_slope {
        return;
    }

    let n = g.segs.len();
    if n == 0 {
        return;
    }

    // 1. Optional origin/destination weighting (Brandes 2001).
    if want_weights {
        match params.weight_mode {
            WeightMode::None => {}
            WeightMode::Length => {
                let total_len: f64 = g.segs.iter().map(|s| s.len.max(0.1)).sum();
                let mean_len = (total_len / n as f64).max(1.0);
                for s in g.segs.iter_mut() {
                    s.weight = (s.len / mean_len).clamp(0.05, 25.0);
                }
            }
            WeightMode::Transit | WeightMode::CustomPins => {
                for s in g.segs.iter_mut() {
                    s.weight = 1.0;
                }
                if params.weight_mode == WeightMode::Transit && params.anchor_pins.is_empty() {
                    // Built-in heuristic transit-hub boost when no explicit pins
                    // were supplied: boost streets named after stations/terminals.
                    const KEYWORDS: [&str; 8] = [
                        "station", "mrt", "lrt", "metro", "terminal", "bus", "ferry", "train",
                    ];
                    for s in g.segs.iter_mut() {
                        if let Some(name) = s.name.as_deref() {
                            let low = name.to_ascii_lowercase();
                            if KEYWORDS.iter().any(|k| low.contains(k)) {
                                s.weight += 3.0;
                            }
                        }
                    }
                }
                for pin in &params.anchor_pins {
                    if !pin.weight.is_finite() || pin.weight <= 0.0 {
                        continue;
                    }
                    let pt = zone.project(pin.lat, pin.lon);
                    let mut best: Option<(usize, f64)> = None;
                    for (si, s) in g.segs.iter().enumerate() {
                        let (d, _, _, _) = project_to_polyline(pt, &s.poly);
                        if best.map(|(_, bd)| d < bd).unwrap_or(true) {
                            best = Some((si, d));
                        }
                    }
                    if let Some((si, d)) = best {
                        if d <= 75.0 {
                            g.segs[si].weight += pin.weight.clamp(0.0, 100.0);
                        }
                    }
                }
            }
        }
    }

    // 2. Optional 3D slope impedance (Tobler 1993) on directed half-edges.
    if want_slope {
        const CELL: f64 = 100.0;
        let mut grid: std::collections::HashMap<(i64, i64), Vec<(Pt, f64)>> =
            std::collections::HashMap::new();
        for ev in &params.elevations {
            if !ev.z_m.is_finite() {
                continue;
            }
            let p = zone.project(ev.lat, ev.lon);
            let key = ((p.x / CELL).floor() as i64, (p.y / CELL).floor() as i64);
            grid.entry(key).or_default().push((p, ev.z_m));
        }

        let sample_z = |p: Pt| -> Option<f64> {
            let cx = (p.x / CELL).floor() as i64;
            let cy = (p.y / CELL).floor() as i64;
            let mut wsum = 0.0f64;
            let mut zsum = 0.0f64;
            for dx in -1..=1 {
                for dy in -1..=1 {
                    if let Some(bucket) = grid.get(&(cx + dx, cy + dy)) {
                        for &(q, z) in bucket {
                            let d = p.dist(&q);
                            if d < 0.5 {
                                return Some(z);
                            }
                            if d <= 150.0 {
                                let w = 1.0 / (d * d);
                                wsum += w;
                                zsum += w * z;
                            }
                        }
                    }
                }
            }
            if wsum > 0.0 { Some(zsum / wsum) } else { None }
        };

        // Per-segment endpoint elevations (z0 at poly[0], z1 at poly[last]).
        let mut end_z: Vec<Option<(f64, f64)>> = Vec::with_capacity(n);
        for s in g.segs.iter_mut() {
            let z0 = sample_z(s.poly[0]);
            let z1 = sample_z(*s.poly.last().unwrap());
            if let (Some(a), Some(b)) = (z0, z1) {
                s.slope_pct = if s.len > 1.0 {
                    (((b - a).abs() / s.len) * 100.0).min(60.0)
                } else {
                    0.0
                };
                end_z.push(Some((a, b)));
            } else {
                end_z.push(None);
            }
        }

        // Add asymmetric directed Tobler penalty onto every outgoing transition.
        let strength = params.slope.strength.clamp(0.0, 5.0);
        for ends in g.conns.iter_mut() {
            for list in ends.iter_mut() {
                for c in list.iter_mut() {
                    if let Some((z0, z1)) = end_z[c.seg] {
                        let seg_len = g.segs[c.seg].len;
                        if seg_len > 1.0 {
                            // Entering at end 0 traverses poly[0] -> poly[last].
                            // Entering at end 1 traverses poly[last] -> poly[0].
                            let dz = if c.end == 0 { z1 - z0 } else { z0 - z1 };
                            let signed_grade = dz / seg_len;
                            c.ang += tobler_slope_penalty(signed_grade, seg_len, strength);
                        }
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{AnchorPin, ElevSample, SlopeConfig};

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

    #[test]
    fn tobler_slope_is_asymmetric_uphill_vs_downhill() {
        let flat = tobler_speed_kmh(0.0);
        let gentle_down = tobler_speed_kmh(-0.05);
        let up15 = tobler_speed_kmh(0.15);
        let down15 = tobler_speed_kmh(-0.15);
        assert!((gentle_down - 6.0).abs() < 1e-9, "peaks at 6 km/h on -5%");
        assert!(flat > 5.0 && flat < 5.1);
        assert!(up15 < down15, "climbing +15% ({up15}) must be slower than descending -15% ({down15})");

        let pen_flat = tobler_slope_penalty(0.0, 100.0, 1.0);
        let pen_up = tobler_slope_penalty(0.15, 100.0, 1.0);
        let pen_down = tobler_slope_penalty(-0.15, 100.0, 1.0);
        assert_eq!(pen_flat, 0.0);
        assert!(pen_up > pen_down && pen_down > 0.0);
    }

    #[test]
    fn weights_and_slope_noop_when_disabled_and_active_when_enabled() {
        let zone = UtmZone::for_pin(14.55, 121.05);
        let p0 = zone.project(14.55, 121.05);
        let p1 = Pt { x: p0.x + 100.0, y: p0.y };
        let p2 = Pt { x: p0.x + 200.0, y: p0.y };
        let (la0, lo0) = zone.unproject(p0);
        let (la1, lo1) = zone.unproject(p1);
        let (la2, lo2) = zone.unproject(p2);

        let mk_graph = || SegGraph {
            segs: vec![
                Segment {
                    id: "s0".into(), poly: vec![p0, p1], len: 100.0,
                    name: Some("Flat".into()), highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 0.0,
                },
                Segment {
                    id: "s1".into(), poly: vec![p1, p2], len: 100.0,
                    name: Some("Hill".into()), highway: "residential".into(),
                    way_ids: vec![], weight: 1.0, slope_pct: 0.0,
                },
            ],
            conns: vec![
                [vec![], vec![Conn { seg: 1, end: 0, ang: 0.0 }]],
                [vec![Conn { seg: 0, end: 1, ang: 0.0 }], vec![]],
            ],
        };

        // Disabled -> zero changes
        let mut g0 = mk_graph();
        apply_weights_and_slope(&mut g0, zone, &Params::default());
        assert_eq!(g0.segs[0].weight, 1.0);
        assert_eq!(g0.conns[0][1][0].ang, 0.0);

        // Enabled -> custom anchor weight + uphill penalty on s0 -> s1
        let mut g1 = mk_graph();
        let mut params = Params::default();
        params.weight_mode = WeightMode::CustomPins;
        params.anchor_pins = vec![AnchorPin {
            lat: la2, lon: lo2, weight: 9.0, name: Some("Hub".into()),
        }];
        params.slope = SlopeConfig { enabled: true, strength: 1.0 };
        params.elevations = vec![
            ElevSample { lat: la0, lon: lo0, z_m: 10.0 },
            ElevSample { lat: la1, lon: lo1, z_m: 10.0 },
            ElevSample { lat: la2, lon: lo2, z_m: 25.0 }, // +15% grade on s1!
        ];
        apply_weights_and_slope(&mut g1, zone, &params);
        assert!((g1.segs[1].weight - 10.0).abs() < 1e-9);
        assert!((g1.segs[1].slope_pct - 15.0).abs() < 0.2);
        assert!(g1.conns[0][1][0].ang > 0.5, "climbing +15% adds strong Tobler penalty");
        assert_eq!(g1.conns[1][0][0].ang, 0.0, "entering flat s0 has zero slope penalty");
    }
}
