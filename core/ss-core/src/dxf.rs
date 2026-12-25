//! Clean-room ASCII DXF centerline parser and 2-point similarity aligner (v1.4a).
//!
//! SPDX-License-Identifier: MIT OR Apache-2.0
//!
//! Reads public ASCII DXF `ENTITIES` sections (`LINE`, `LWPOLYLINE`, and legacy
//! `POLYLINE`/`VERTEX`/`SEQEND`) grouped by layer name (group code `8`).
//! Includes a standard 2D similarity transform (Helmert 4-parameter: scale,
//! rotation, translation) so unreferenced local `(0,0)` CAD masterplans can be
//! placed accurately onto any UTM or WGS84 map via 2 control points.

use crate::geo::Pt;
use std::collections::BTreeMap;

/// One extracted polyline centerline from a DXF file.
#[derive(Clone, Debug)]
pub struct DxfPolyline {
    pub layer: String,
    pub points: Vec<Pt>,
    pub closed: bool,
}

/// Summary of an imported DXF file: extracted polylines plus per-layer counts.
#[derive(Clone, Debug)]
pub struct DxfDocument {
    pub polylines: Vec<DxfPolyline>,
    pub layer_counts: BTreeMap<String, usize>,
}

/// Parse an ASCII DXF string into `LINE`, `LWPOLYLINE`, and `POLYLINE` paths.
pub fn parse_ascii_dxf(text: &str) -> Result<DxfDocument, String> {
    let lines: Vec<&str> = text.lines().collect();
    if lines.len() < 4 {
        return Err("file is too short to be a valid ASCII DXF".into());
    }
    let mut pairs: Vec<(i32, &str)> = Vec::with_capacity(lines.len() / 2);
    let mut i = 0usize;
    while i + 1 < lines.len() {
        let code = lines[i].trim().parse::<i32>().map_err(|_| {
            format!("invalid DXF group code at line {} (binary DXF is not supported)", i + 1)
        })?;
        let val = lines[i + 1].trim();
        pairs.push((code, val));
        i += 2;
    }

    let mut polylines: Vec<DxfPolyline> = Vec::new();
    let mut layer_counts: BTreeMap<String, usize> = BTreeMap::new();
    let mut idx = 0usize;

    let mut push_poly = |layer: String, mut pts: Vec<Pt>, closed: bool| {
        if closed && pts.len() >= 2 && pts.first().unwrap().dist(pts.last().unwrap()) > 1e-6 {
            let first = pts[0];
            pts.push(first);
        }
        if pts.len() >= 2 {
            *layer_counts.entry(layer.clone()).or_insert(0) += 1;
            polylines.push(DxfPolyline { layer, points: pts, closed });
        }
    };

    while idx < pairs.len() {
        let (code, val) = pairs[idx];
        if code != 0 {
            idx += 1;
            continue;
        }
        match val.to_ascii_uppercase().as_str() {
            "LINE" => {
                idx += 1;
                let mut layer = "0".to_string();
                let (mut x1, mut y1, mut x2, mut y2) = (None, None, None, None);
                while idx < pairs.len() && pairs[idx].0 != 0 {
                    let (c, v) = pairs[idx];
                    match c {
                        8 => layer = v.to_string(),
                        10 => x1 = v.parse::<f64>().ok(),
                        20 => y1 = v.parse::<f64>().ok(),
                        11 => x2 = v.parse::<f64>().ok(),
                        21 => y2 = v.parse::<f64>().ok(),
                        _ => {}
                    }
                    idx += 1;
                }
                if let (Some(x1), Some(y1), Some(x2), Some(y2)) = (x1, y1, x2, y2) {
                    push_poly(layer, vec![Pt { x: x1, y: y1 }, Pt { x: x2, y: y2 }], false);
                }
            }
            "LWPOLYLINE" => {
                idx += 1;
                let mut layer = "0".to_string();
                let mut closed = false;
                let mut pts: Vec<Pt> = Vec::new();
                let mut cur_x: Option<f64> = None;
                while idx < pairs.len() && pairs[idx].0 != 0 {
                    let (c, v) = pairs[idx];
                    match c {
                        8 => layer = v.to_string(),
                        70 => {
                            if let Ok(flags) = v.parse::<i32>() {
                                closed = (flags & 1) != 0;
                            }
                        }
                        10 => {
                            cur_x = v.parse::<f64>().ok();
                        }
                        20 => {
                            if let (Some(x), Ok(y)) = (cur_x.take(), v.parse::<f64>()) {
                                pts.push(Pt { x, y });
                            }
                        }
                        _ => {}
                    }
                    idx += 1;
                }
                push_poly(layer, pts, closed);
            }
            "POLYLINE" => {
                idx += 1;
                let mut layer = "0".to_string();
                let mut closed = false;
                while idx < pairs.len() && pairs[idx].0 != 0 {
                    let (c, v) = pairs[idx];
                    match c {
                        8 => layer = v.to_string(),
                        70 => {
                            if let Ok(flags) = v.parse::<i32>() {
                                closed = (flags & 1) != 0;
                            }
                        }
                        _ => {}
                    }
                    idx += 1;
                }
                let mut pts: Vec<Pt> = Vec::new();
                while idx < pairs.len() {
                    if pairs[idx].0 == 0 && pairs[idx].1.eq_ignore_ascii_case("VERTEX") {
                        idx += 1;
                        let (mut x, mut y) = (None, None);
                        while idx < pairs.len() && pairs[idx].0 != 0 {
                            match pairs[idx].0 {
                                10 => x = pairs[idx].1.parse::<f64>().ok(),
                                20 => y = pairs[idx].1.parse::<f64>().ok(),
                                _ => {}
                            }
                            idx += 1;
                        }
                        if let (Some(x), Some(y)) = (x, y) {
                            pts.push(Pt { x, y });
                        }
                    } else if pairs[idx].0 == 0 && pairs[idx].1.eq_ignore_ascii_case("SEQEND") {
                        idx += 1;
                        break;
                    } else {
                        break;
                    }
                }
                push_poly(layer, pts, closed);
            }
            _ => {
                idx += 1;
            }
        }
    }

    Ok(DxfDocument { polylines, layer_counts })
}

/// 2D Helmert similarity transform (uniform scale, rotation, translation):
/// `x' = a*x - b*y + tx`, `y' = b*x + a*y + ty`.
#[derive(Clone, Copy, Debug)]
pub struct Similarity2D {
    pub a: f64,
    pub b: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Similarity2D {
    /// Fit an exact similarity transform mapping `src_a -> dst_a` and `src_b -> dst_b`.
    pub fn from_two_points(src_a: Pt, src_b: Pt, dst_a: Pt, dst_b: Pt) -> Result<Self, String> {
        let (sx, sy) = (src_b.x - src_a.x, src_b.y - src_a.y);
        let denom = sx * sx + sy * sy;
        if denom < 1e-12 {
            return Err("source alignment points must be distinct".into());
        }
        let (dx, dy) = (dst_b.x - dst_a.x, dst_b.y - dst_a.y);
        let a = (dx * sx + dy * sy) / denom;
        let b = (dy * sx - dx * sy) / denom;
        let tx = dst_a.x - (a * src_a.x - b * src_a.y);
        let ty = dst_a.y - (b * src_a.x + a * src_a.y);
        Ok(Similarity2D { a, b, tx, ty })
    }

    #[inline]
    pub fn apply(&self, p: Pt) -> Pt {
        Pt {
            x: self.a * p.x - self.b * p.y + self.tx,
            y: self.b * p.x + self.a * p.y + self.ty,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_lines_and_lwpolylines_by_layer() {
        let dxf = "\
0\nSECTION\n2\nENTITIES\n\
0\nLINE\n8\nROADS\n10\n0.0\n20\n0.0\n11\n100.0\n21\n0.0\n\
0\nLWPOLYLINE\n8\nPATHS\n70\n1\n10\n0.0\n20\n0.0\n10\n10.0\n20\n0.0\n10\n10.0\n20\n10.0\n\
0\nENDSEC\n0\nEOF\n";
        let doc = parse_ascii_dxf(dxf).expect("valid ASCII DXF");
        assert_eq!(doc.polylines.len(), 2);
        assert_eq!(doc.layer_counts.get("ROADS"), Some(&1));
        assert_eq!(doc.layer_counts.get("PATHS"), Some(&1));
        assert_eq!(doc.polylines[0].points.len(), 2);
        assert_eq!(doc.polylines[1].points.len(), 4, "closed LWPOLYLINE repeats start point");
    }

    #[test]
    fn two_point_similarity_maps_control_points_exactly() {
        let t = Similarity2D::from_two_points(
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 100.0, y: 0.0 },
            Pt { x: 500.0, y: 1000.0 },
            Pt { x: 500.0, y: 1200.0 }, // 90 deg CCW + 2x scale
        )
        .unwrap();
        let p0 = t.apply(Pt { x: 0.0, y: 0.0 });
        let p1 = t.apply(Pt { x: 100.0, y: 0.0 });
        let p2 = t.apply(Pt { x: 0.0, y: 50.0 });
        assert!(p0.dist(&Pt { x: 500.0, y: 1000.0 }) < 1e-9);
        assert!(p1.dist(&Pt { x: 500.0, y: 1200.0 }) < 1e-9);
        assert!(p2.dist(&Pt { x: 400.0, y: 1000.0 }) < 1e-9);
    }
}
