//! Segment map construction — spec §7. After cleaning, every alive edge is one
//! segment; inter-segment angular cost is tulip-discretized (§7.2, R7.2).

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
    /// end of the *target* segment being entered (0 = its poly start, 1 = its poly end)
    pub end: u8,
    /// tulip-discretized angular cost (1.0 == 90 degrees)
    pub ang: f64,
}

pub struct SegGraph {
    pub segs: Vec<Segment>,
    /// conns[s][e] = connections available when *exiting* segment s at its end e
    pub conns: Vec<[Vec<Conn>; 2]>,
}

/// FNV-1a over way ids + rounded endpoints: deterministic across runs (R7.3).
fn seg_id(way_ids: &[i64], a: Pt, b: Pt) -> String {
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
    format!("{:016x}", h)
}

/// Departure bearing from a segment end, sampled a few metres in (jitter-resistant).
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

/// Tulip discretization, mirroring salalib exactly (segmtulip.cpp): the
/// working bin count is bins/2 + 1 (semicircle + 1); depth per turn is
/// floor(x * working_bins * 0.5) with x = theta/90, and salalib converts
/// depth back to angle dividing by (working_bins - 1) * 0.5. For 1024 bins:
/// cost = floor(x * 256.5) / 256. Note the deliberate 256.5-in / 256-out
/// asymmetry — it is the oracle's convention, not a bug here.
pub fn tulip_cost(theta_deg: f64, bins: u32) -> f64 {
    let t = (bins / 2 + 1) as f64;
    let x = theta_deg / 90.0;
    (x * t * 0.5).floor() / ((t - 1.0) * 0.5)
}

pub fn build(net: &Net, params: &Params) -> SegGraph {
    let alive: Vec<usize> = net.alive_edges().map(|(i, _)| i).collect();
    let mut seg_of_edge = vec![usize::MAX; net.edges.len()];
    let mut segs = Vec::with_capacity(alive.len());
    for (si, &ei) in alive.iter().enumerate() {
        let e = &net.edges[ei];
        seg_of_edge[ei] = si;
        // rig mode: analyse the chord, which is what depthmapX will receive
        let poly = if params.oracle_straight && e.poly.len() > 2 {
            vec![e.poly[0], *e.poly.last().unwrap()]
        } else {
            e.poly.clone()
        };
        segs.push(Segment {
            id: seg_id(&e.way_ids, e.poly[0], *e.poly.last().unwrap()),
            poly,
            len: e.len(),
            name: e.name.clone(),
            highway: e.highway.clone(),
            way_ids: e.way_ids.clone(),
        });
    }

    let mut conns: Vec<[Vec<Conn>; 2]> = vec![[Vec::new(), Vec::new()]; segs.len()];
    for v in 0..net.verts.len() {
        // (segment, end-at-this-vertex, departure bearing)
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
                let (si, _ei_end, bi) = incid[i];
                let (sj, ej_end, bj) = incid[j];
                if si == sj {
                    continue; // no U-turn back into the same segment
                }
                // arriving along i (heading = reverse of departure), leaving along j
                let theta = ang_diff((bi + 180.0) % 360.0, bj);
                let cost = tulip_cost(theta, params.tulip_bins);
                // exiting si at the end that touches v == incid[i].1
                conns[si][incid[i].1 as usize].push(Conn { seg: sj, end: ej_end, ang: cost });
            }
        }
    }
    SegGraph { segs, conns }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tulip_quantization() {
        // 1024 bins -> working bins 513, floor(x*256.5)/256 (salalib exact)
        assert_eq!(tulip_cost(0.0, 1024), 0.0);
        assert!((tulip_cost(90.0, 1024) - 1.0).abs() < 1e-12);
        // U-turn: floor(2*256.5)=513 -> 513/256 (salalib's own asymmetry)
        assert!((tulip_cost(180.0, 1024) - 513.0 / 256.0).abs() < 1e-12);
        // one step
        let one = tulip_cost(180.0 / 512.0, 1024);
        assert!((one - 1.0 / 256.0).abs() < 1e-12);
        // rounding to nearest bin
        assert_eq!(tulip_cost(0.1, 1024), 0.0);
    }
}
