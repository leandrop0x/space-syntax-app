//! Study outputs — spec §10 (v0.1: CSV, GeoJSON, SVG map, manifest, summary,
//! cleaning log; GPKG/DXF are tracked TODOs for the depthmapX hand-off).

use crate::analyze::{nach, nain, AnalysisOutput};
use crate::geo::{dist_to_ring, point_along, point_in_polygon, Pt, UtmZone};
use crate::model::{CleaningSummary, LogRow, Params};
use crate::segment::Segment;
use serde_json::{json, Value};
use std::fmt::Write as _;
use std::fs;
use std::path::Path;

/// The NAIN the exports' `NAIN_Rr` columns carry (owner ruling 2026-09-24,
/// P31): the paper's, `analyze::nain`.
pub const NAIN_FORMULA: &str = "(NC + 2)^1.2 / TD";
pub const NAIN_SOURCE: &str =
    "Hillier & Yang, JOSS 3(2) 2012, Appendix 2, eq. (3); no value where TD <= 0";

/// `NAIN_tk_Rr`: NC^1.2 / (TD + 2) — the QGIS Space Syntax Toolkit and the
/// training platform's convention, and the app's NAIN up to build 40. The
/// same expression `analyze::nain` had, so these columns equal the old NAIN
/// bit for bit.
pub fn nain_tk(node_count: f64, total_depth: f64) -> f64 {
    node_count.powf(1.2) / (total_depth + 2.0)
}

/// `NAIN_mt_Rr`: NC^1.2 / TD — the paper's main text (and depthmapX
/// docs/howdoi.md). No value where TD <= 0, as for NAIN.
pub fn nain_mt(node_count: f64, total_depth: f64) -> f64 {
    if total_depth <= 0.0 {
        return f64::NAN;
    }
    node_count.powf(1.2) / total_depth
}

/// A NAIN for the CSV: six decimals, or an empty cell where it has no value.
fn csv_nain(v: f64) -> String {
    if v.is_nan() { String::new() } else { format!("{v:.6}") }
}

pub fn radius_label(r: f64) -> String {
    if r.is_infinite() { "n".into() } else { format!("{}", r as i64) }
}

pub fn write_csv(
    path: &Path,
    segs: &[Segment],
    out: &AnalysisOutput,
    in_study: &[bool],
    variant: &str,
) -> std::io::Result<()> {
    // Streamed line by line: a metropolitan CSV is >100 MB and building it as
    // one String is exactly the kind of end-of-run spike that kills phones.
    use std::io::Write as IoWrite;
    let mut w = std::io::BufWriter::with_capacity(1 << 20, fs::File::create(path)?);
    let has_slope = segs.iter().any(|s| s.slope_pct > 0.0);
    let has_weight = segs.iter().any(|s| (s.weight - 1.0).abs() > 1e-12);
    let mut head =
        "segment_id,osm_way_ids,graph_variant,in_study_area,length_m,x1,y1,x2,y2".to_string();
    if has_slope {
        head.push_str(",slope_pct");
    }
    if has_weight {
        head.push_str(",weight");
    }
    for rr in &out.per_radius {
        let l = radius_label(rr.radius);
        write!(head, ",NC_R{l},TD_R{l},CH_R{l},NACH_R{l},NAIN_R{l},NAIN_tk_R{l},NAIN_mt_R{l}")
            .unwrap();
    }
    writeln!(w, "{head}")?;
    for (i, seg) in segs.iter().enumerate() {
        let ids = seg.way_ids.iter().map(|w| w.to_string()).collect::<Vec<_>>().join(";");
        let (a, b) = (seg.poly[0], *seg.poly.last().unwrap());
        write!(
            w,
            "{},{},{},{},{:.3},{:.3},{:.3},{:.3},{:.3}",
            seg.id, ids, variant, in_study[i], seg.len, a.x, a.y, b.x, b.y
        )?;
        if has_slope {
            write!(w, ",{:.2}", seg.slope_pct)?;
        }
        if has_weight {
            write!(w, ",{:.4}", seg.weight)?;
        }
        for rr in &out.per_radius {
            let (nc, td, ch) = (rr.node_count[i], rr.total_depth[i], rr.choice[i]);
            write!(
                w,
                ",{:.0},{:.6},{:.4},{:.6},{},{},{}",
                nc,
                td,
                ch,
                nach(ch, td),
                csv_nain(nain(nc, td)),
                csv_nain(nain_tk(nc, td)),
                csv_nain(nain_mt(nc, td))
            )?;
        }
        writeln!(w)?;
    }
    w.flush()
}

pub fn write_geojson(
    path: &Path,
    segs: &[Segment],
    out: &AnalysisOutput,
    in_study: &[bool],
    zone: UtmZone,
    variant: &str,
) -> std::io::Result<()> {
    // Streamed one feature at a time. Building the whole FeatureCollection as
    // a Value tree cost a measured ~12.7 GB peak on the 202k-segment Chicago
    // run — survivable on a Mac, fatal on any phone.
    use std::io::Write as IoWrite;
    let mut w = std::io::BufWriter::with_capacity(1 << 20, fs::File::create(path)?);
    write!(
        w,
        "{{\"type\":\"FeatureCollection\",\"name\":{},\"crs_note\":{},\"attribution\":{},\"features\":[",
        json!(format!("ss_results_{variant}")),
        json!(format!("coordinates WGS84; analysis in EPSG:{}", zone.epsg())),
        json!("(c) OpenStreetMap contributors, ODbL 1.0"),
    )?;
    for (i, seg) in segs.iter().enumerate() {
        let coords: Vec<Value> = seg
            .poly
            .iter()
            .map(|p| {
                let (lat, lon) = zone.unproject(*p);
                json!([(lon * 1e7).round() / 1e7, (lat * 1e7).round() / 1e7])
            })
            .collect();
        let mut props = serde_json::Map::new();
        props.insert("segment_id".into(), json!(seg.id));
        props.insert("name".into(), json!(seg.name));
        props.insert("length_m".into(), json!((seg.len * 1000.0).round() / 1000.0));
        props.insert("in_study_area".into(), json!(in_study[i]));
        if seg.slope_pct > 0.0 {
            props.insert("slope_pct".into(), json!((seg.slope_pct * 100.0).round() / 100.0));
        }
        if (seg.weight - 1.0).abs() > 1e-12 {
            props.insert("weight".into(), json!((seg.weight * 1e4).round() / 1e4));
        }
        for rr in &out.per_radius {
            let l = radius_label(rr.radius);
            let (nc, td, ch) = (rr.node_count[i], rr.total_depth[i], rr.choice[i]);
            props.insert(format!("NACH_R{l}"), json!((nach(ch, td) * 1e6).round() / 1e6));
            // NaN (no value) becomes null
            props.insert(format!("NAIN_R{l}"), json!((nain(nc, td) * 1e6).round() / 1e6));
            props.insert(format!("NAIN_tk_R{l}"), json!((nain_tk(nc, td) * 1e6).round() / 1e6));
            props.insert(format!("NAIN_mt_R{l}"), json!((nain_mt(nc, td) * 1e6).round() / 1e6));
            props.insert(format!("CH_R{l}"), json!(ch));
            props.insert(format!("TD_R{l}"), json!((td * 1e6).round() / 1e6));
            props.insert(format!("NC_R{l}"), json!(nc));
        }
        let feat = json!({"type": "Feature", "properties": props,
               "geometry": {"type": "LineString", "coordinates": coords}});
        if i > 0 {
            w.write_all(b",")?;
        }
        serde_json::to_writer(&mut w, &feat)
            .map_err(|e| std::io::Error::other(e.to_string()))?;
    }
    write!(w, "]}}")?;
    w.flush()
}

/// Quantile-classed dark map of one measure at one radius (classic 5-step ramp).
pub fn write_svg(
    path: &Path,
    segs: &[Segment],
    values: &[f64],
    in_study: &[bool],
    title: &str,
) -> std::io::Result<()> {
    const RAMP: [&str; 5] = ["#2E55D4", "#3FB3C6", "#3FB566", "#C9C83B", "#E23B2B"];
    let mut sorted: Vec<f64> = values
        .iter()
        .zip(in_study)
        .filter(|(v, &s)| s && v.is_finite())
        .map(|(v, _)| *v)
        .collect();
    sorted.sort_by(|a, b| a.total_cmp(b));
    let class = |v: f64| -> Option<usize> {
        if !v.is_finite() {
            return None;
        }
        if sorted.is_empty() {
            return Some(0);
        }
        let pos = sorted.partition_point(|&x| x <= v);
        Some(((pos * 5) / (sorted.len() + 1)).min(4))
    };
    let (mut minx, mut miny, mut maxx, mut maxy) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
    for (i, seg) in segs.iter().enumerate() {
        if !in_study[i] {
            continue;
        }
        for p in &seg.poly {
            minx = minx.min(p.x);
            miny = miny.min(p.y);
            maxx = maxx.max(p.x);
            maxy = maxy.max(p.y);
        }
    }
    if minx > maxx || miny > maxy {
        minx = 0.0;
        miny = 0.0;
        maxx = 100.0;
        maxy = 100.0;
    }
    let (w, h) = ((maxx - minx).max(1.0), (maxy - miny).max(1.0));
    let scale = 1200.0 / w.max(h);
    let (iw, ih) = (w * scale, h * scale);
    let esc_title = title
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;");
    let mut s = format!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {:.0} {:.0}\" style=\"background:#0C1015\">\n<rect width=\"100%\" height=\"100%\" fill=\"#0C1015\"/>\n",
        iw, ih + 40.0
    );
    // draw low classes first so the foreground network sits on top
    for want in 0..5 {
        for (i, seg) in segs.iter().enumerate() {
            if !in_study[i] || class(values[i]) != Some(want) {
                continue;
            }
            let pts: String = seg
                .poly
                .iter()
                .map(|p| format!("{:.1},{:.1}", (p.x - minx) * scale, (maxy - p.y) * scale))
                .collect::<Vec<_>>()
                .join(" ");
            let width = 1.2 + want as f64 * 0.45;
            write!(
                s,
                "<polyline points=\"{}\" fill=\"none\" stroke=\"{}\" stroke-width=\"{:.2}\" stroke-linecap=\"round\"/>\n",
                pts, RAMP[want], width
            )
            .unwrap();
        }
    }
    write!(
        s,
        "<text x=\"12\" y=\"{:.0}\" fill=\"#8B95A3\" font-family=\"monospace\" font-size=\"16\">{} - (c) OpenStreetMap contributors ODbL</text>\n</svg>\n",
        ih + 26.0, esc_title
    )
    .unwrap();
    fs::write(path, s)
}

/// Write the segment map as DXF LINE entities, in the study's own projected
/// metres, for hand-off to depthmapX (methods spec 12.1).
///
/// One LINE per segment, drawn between its endpoints. That matters: depthmapX's
/// segment map is made of STRAIGHT runs and it splits a polyline at every bend,
/// creating a segment and a node that this engine does not have (spec R7.1
/// keeps a polyline between junctions as one segment). So the two definitions
/// coincide only where segments are already straight, which is why this writes
/// chords and why `bent` is reported back: a fixture with bent segments cannot
/// give an exact comparison, and the rig must say so rather than quietly
/// produce a mismatch that looks like an arithmetic error.
///
/// Returns (segments written, segments whose geometry is not straight).
pub fn write_dxf(path: &Path, segs: &[crate::segment::Segment]) -> std::io::Result<(usize, usize)> {
    use std::io::Write;
    let mut f = std::fs::File::create(path)?;
    writeln!(f, "0\nSECTION\n2\nENTITIES")?;
    let mut bent = 0usize;
    for s in segs {
        let a = s.poly[0];
        let b = s.poly[s.poly.len() - 1];
        // how far the interior wanders from the chord it will be exported as
        if s.poly.len() > 2 {
            let chord = a.dist(&b);
            let mut dev: f64 = 0.0;
            for q in &s.poly[1..s.poly.len() - 1] {
                let (d, _, _, _) = crate::geo::project_to_polyline(*q, &[a, b]);
                dev = dev.max(d);
            }
            if dev > 0.05 && chord > 1e-6 {
                bent += 1;
            }
        }
        // Plain `{}` on an f64 prints the shortest decimal that round-trips
        // exactly, so depthmapX (whose Point2f is double) reconstructs the very
        // coordinates we hold. At `{:.6}` it was reconstructing them a micron
        // out, which is invisible until a segment sits on a radius boundary or
        // two routes tie on distance -- then it decides the tie the other way.
        writeln!(
            f,
            "0\nLINE\n8\n0\n10\n{}\n20\n{}\n30\n0.0\n11\n{}\n21\n{}\n31\n0.0",
            a.x, a.y, b.x, b.y
        )?;
    }
    writeln!(f, "0\nENDSEC\n0\nEOF")?;
    Ok((segs.len(), bent))
}

pub fn write_summary(path: &Path, out: &AnalysisOutput, in_study: &[bool]) -> std::io::Result<()> {
    let mut s = String::from("radius,segments,mean_NACH,max_NACH,mean_NAIN,max_NAIN\n");
    let cell4 = |v: Option<f64>| -> String {
        match v {
            Some(x) if x.is_finite() => format!("{x:.4}"),
            _ => String::new(),
        }
    };
    for rr in &out.per_radius {
        let mut vals: Vec<(f64, f64)> = Vec::new();
        for i in 0..rr.node_count.len() {
            if in_study[i] {
                vals.push((
                    nach(rr.choice[i], rr.total_depth[i]),
                    nain(rr.node_count[i], rr.total_depth[i]),
                ));
            }
        }
        let with_nach: Vec<f64> = vals.iter().map(|v| v.0).filter(|v| v.is_finite()).collect();
        let mean_nach = (!with_nach.is_empty())
            .then(|| with_nach.iter().sum::<f64>() / with_nach.len() as f64);
        let max_nach = with_nach.iter().copied().reduce(f64::max);
        // NAIN over the segments that have one (P31: none where TD <= 0)
        let with_nain: Vec<f64> = vals.iter().map(|v| v.1).filter(|v| v.is_finite()).collect();
        let mean_nain = (!with_nain.is_empty())
            .then(|| with_nain.iter().sum::<f64>() / with_nain.len() as f64);
        let max_nain = with_nain.iter().copied().reduce(f64::max);
        writeln!(
            s,
            "R{},{},{},{},{},{}",
            radius_label(rr.radius),
            vals.len(),
            cell4(mean_nach),
            cell4(max_nach),
            cell4(mean_nain),
            cell4(max_nain)
        )
        .unwrap();
    }
    fs::write(path, s)
}

pub fn write_cleaning_log(path: &Path, log: &[LogRow]) -> std::io::Result<()> {
    let mut s = String::from("rule_id,action,osm_way_ids,detail\n");
    for r in log {
        let ids = r.osm_way_ids.iter().map(|w| w.to_string()).collect::<Vec<_>>().join(";");
        writeln!(s, "{},{},{},\"{}\"", r.rule_id, r.action, ids, r.detail.replace('"', "'"))
            .unwrap();
    }
    fs::write(path, s)
}

/// Cleaning marks in a fixed order. The log they come from is built by
/// iterating hash maps, so its order differs from run to run; the marks are a
/// set, so write them sorted by position, then kind, rule and note. Two runs
/// of the same study then give a byte-identical `cleaning_marks.json`.
pub fn sort_marks(marks: &mut [Value]) {
    fn num(m: &Value, k: &str) -> f64 {
        m.get(k).and_then(Value::as_f64).unwrap_or(0.0)
    }
    fn text<'a>(m: &'a Value, k: &str) -> &'a str {
        m.get(k).and_then(Value::as_str).unwrap_or("")
    }
    marks.sort_by(|a, b| {
        num(a, "lat")
            .total_cmp(&num(b, "lat"))
            .then(num(a, "lon").total_cmp(&num(b, "lon")))
            .then_with(|| text(a, "kind").cmp(text(b, "kind")))
            .then_with(|| text(a, "rule").cmp(text(b, "rule")))
            .then_with(|| text(a, "note").cmp(text(b, "note")))
    });
}

#[allow(clippy::too_many_arguments)]
pub fn write_manifest(
    path: &Path,
    params: &Params,
    zone: UtmZone,
    pin: (f64, f64),
    study_radius_m: f64,
    fetch_radius_m: f64,
    radii: &[f64],
    summary: &CleaningSummary,
    osm_source: &str,
    osm_timestamp: &str,
    seg_count: usize,
) -> std::io::Result<()> {
    let m = json!({
        "format_version": "0.1",
        "engine": {"name": "streetgraph-core", "version": env!("CARGO_PKG_VERSION"),
                   "angular_model": "continuous",
                   "betweenness": "brandes-2001-fractional",
                   "weighting": "none"},
        "pin": {"lat": pin.0, "lon": pin.1},
        "study_radius_m": study_radius_m,
        "fetch_radius_m": fetch_radius_m,
        "buffer_factor": params.buffer_factor,
        "epsg": zone.epsg(),
        "graph_variant": params.variant.as_str(),
        "split_curved_roads": params.simplify_tolerance_m >= 0.0,
        "nain_formula": {"NAIN": NAIN_FORMULA, "source": NAIN_SOURCE,
                          "NAIN_tk": "NC^1.2 / (TD + 2)", "NAIN_mt": "NC^1.2 / TD"},
        "radii_m": radii.iter().map(|r| radius_label(*r)).collect::<Vec<_>>(),
        "ruleset_version": params.ruleset_version,
        "parameters": params,
        "cleaning_summary": summary,
        "segments": seg_count,
        "osm": {"source": osm_source, "timestamp": osm_timestamp,
                 "license": "ODbL 1.0", "attribution": "(c) OpenStreetMap contributors"},
    });
    fs::write(path, serde_json::to_string_pretty(&m).unwrap())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::GraphVariant;

    /// The coder's step-0 finding: `graph_variant` was hardcoded to
    /// `"vehicular"` regardless of the run, which would have mislabelled
    /// every pedestrian study from step 3 on. It must now say what the run
    /// actually was, taken from `params.variant` — the single source
    /// `GraphVariant::as_str` also serves.
    #[test]
    fn manifest_graph_variant_matches_params_not_a_literal() {
        let dir = std::env::temp_dir().join(format!("ssa-manifest-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for variant in [GraphVariant::Vehicular, GraphVariant::Pedestrian] {
            let params = crate::model::Params::for_variant(variant);
            let zone = UtmZone::for_pin(0.0, 101.0);
            let path = dir.join(format!("manifest_{}.json", variant.as_str()));
            write_manifest(
                &path, &params, zone, (0.0, 101.0), 500.0, 1000.0, &[400.0],
                &CleaningSummary::default(), "test", "-", 0,
            )
            .unwrap();
            let written: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
            assert_eq!(
                written["graph_variant"].as_str(),
                Some(variant.as_str()),
                "manifest must report the variant it was actually run with"
            );
            assert_eq!(written["split_curved_roads"].as_bool(), Some(false));

            let mut params_split = params.clone();
            params_split.simplify_tolerance_m = crate::model::Params::split_curves_tolerance_m(variant);
            write_manifest(
                &path, &params_split, zone, (0.0, 101.0), 500.0, 1000.0, &[400.0],
                &CleaningSummary::default(), "test", "-", 0,
            )
            .unwrap();
            let written_split: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
            assert_eq!(written_split["split_curved_roads"].as_bool(), Some(true));
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}

/// Study-area membership: segment midpoint within the study radius of the pin (R9.1).
pub fn in_study_flags(segs: &[Segment], pin: crate::geo::Pt, study_radius_m: f64) -> Vec<bool> {
    segs.iter()
        .map(|s| point_along(&s.poly, s.len / 2.0).dist(&pin) <= study_radius_m)
        .collect()
}

/// A region study's extent (P26): the downloaded region's own box, in
/// degrees. A pin study has none.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StudyBox {
    pub south: f64,
    pub west: f64,
    pub north: f64,
    pub east: f64,
}

/// Where a study's numbers are valid, in the study's own projected metres.
pub enum StudyArea {
    /// A pin study: the circle of `radius_m` around `pin` (R9.1) — exactly
    /// what `in_study_flags` has always tested.
    Circle { pin: Pt, radius_m: f64 },
    /// A region study (P26): the region's box, projected (`ring`), less a
    /// band `margin_m` wide inside its edge — the largest finite radius. A
    /// street closer to the edge than that has part of its catchment cut off
    /// by the edge, so it is shown faded, the way streets outside a pin
    /// study's circle are.
    Region { ring: Vec<Pt>, margin_m: f64 },
}

/// Points per box edge when projecting it. A line of constant latitude is
/// not straight in UTM; 64 steps along a region's edge (tens of km at most)
/// keep the projected ring within millimetres of the true edge.
const BOX_EDGE_STEPS: usize = 64;

impl StudyArea {
    /// The region's box in the study's projection, walked south-west,
    /// south-east, north-east, north-west.
    pub fn region(b: &StudyBox, zone: UtmZone, margin_m: f64) -> StudyArea {
        let corners = [
            (b.south, b.west),
            (b.south, b.east),
            (b.north, b.east),
            (b.north, b.west),
        ];
        let mut ring = Vec::with_capacity(4 * BOX_EDGE_STEPS);
        for k in 0..4 {
            let (lat0, lon0) = corners[k];
            let (lat1, lon1) = corners[(k + 1) % 4];
            for i in 0..BOX_EDGE_STEPS {
                let t = i as f64 / BOX_EDGE_STEPS as f64;
                ring.push(zone.project(lat0 + (lat1 - lat0) * t, lon0 + (lon1 - lon0) * t));
            }
        }
        StudyArea::Region { ring, margin_m }
    }

    /// In the study: a pin study's circle, or a region's box more than the
    /// largest radius from its edge.
    pub fn contains(&self, p: &Pt) -> bool {
        match self {
            StudyArea::Circle { pin, radius_m } => p.dist(pin) <= *radius_m,
            StudyArea::Region { ring, margin_m } => {
                point_in_polygon(*p, ring) && dist_to_ring(*p, ring) > *margin_m
            }
        }
    }

    /// Near enough to the study to keep (V1b, pedestrian pieces): a pin
    /// study's circle as before; for a region, anywhere inside its box — its
    /// faded edge band is still shown, so a piece there is kept too.
    pub fn touches(&self, p: &Pt) -> bool {
        match self {
            StudyArea::Circle { .. } => self.contains(p),
            StudyArea::Region { ring, .. } => point_in_polygon(*p, ring),
        }
    }
}

/// Study-area membership for either kind of study. A pin study goes through
/// `in_study_flags` itself, untouched, so its flags cannot change.
pub fn study_flags(segs: &[Segment], area: &StudyArea) -> Vec<bool> {
    match area {
        StudyArea::Circle { pin, radius_m } => in_study_flags(segs, *pin, *radius_m),
        StudyArea::Region { .. } => segs
            .iter()
            .map(|s| area.contains(&point_along(&s.poly, s.len / 2.0)))
            .collect(),
    }
}
