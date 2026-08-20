//! ss-core — on-device space syntax engine.
//! Pipeline (spec §3): S1 scope -> S2 acquire -> S3 topology -> S4 clean ->
//! S5 segment -> S6 analyse -> S7 normalise -> S8 output.
//! The methods contract is docs/methods-spec.md; depthmapXcli is the oracle.

pub mod analyze;
pub mod clean;
pub mod export;
pub mod geo;
pub mod graph;
pub mod model;
pub mod osm;
pub mod segment;

use geo::UtmZone;
use model::{CleaningSummary, Extract, LogRow, Params};

pub struct StudyConfig {
    pub pin_lat: f64,
    pub pin_lon: f64,
    pub study_radius_m: f64,
    /// finite radii in metres; Rn appended automatically when `include_rn`
    pub radii: Vec<f64>,
    pub include_rn: bool,
    pub params: Params,
}

impl StudyConfig {
    /// S1: fetch extent = study radius + buffer_factor x largest finite radius.
    pub fn fetch_radius_m(&self) -> f64 {
        let rmax = self.radii.iter().cloned().fold(0.0, f64::max);
        self.study_radius_m + self.params.buffer_factor * rmax
    }
}

pub struct StudyResult {
    pub zone: UtmZone,
    pub segs: Vec<segment::Segment>,
    pub analysis: analyze::AnalysisOutput,
    pub in_study: Vec<bool>,
    pub log: Vec<LogRow>,
    pub summary: CleaningSummary,
    pub build: graph::BuildStats,
}

pub fn run_study(extract: &Extract, cfg: &StudyConfig) -> StudyResult {
    let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
    let (mut net, build) = graph::Net::from_extract(extract, &cfg.params, zone);
    let (log, mut summary) = clean::clean(&mut net, &cfg.params);
    let total = build.included_len_m + build.private_excluded_len_m;
    summary.private_excluded_share =
        if total > 0.0 { build.private_excluded_len_m / total } else { 0.0 };
    let g = segment::build(&net, &cfg.params);
    let mut radii = cfg.radii.clone();
    radii.sort_by(|a, b| a.partial_cmp(b).unwrap());
    if cfg.include_rn {
        radii.push(f64::INFINITY);
    }
    let analysis = analyze::run(&g, &radii);
    let pin = zone.project(cfg.pin_lat, cfg.pin_lon);
    let in_study = export::in_study_flags(&g.segs, pin, cfg.study_radius_m);
    StudyResult { zone, segs: g.segs, analysis, in_study, log, summary, build }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::{RawNode, RawWay};

    fn tags(pairs: &[(&str, &str)]) -> model::Tags {
        pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
    }

    /// Synthetic fixture (spec §12.3.1): a crossroads whose junction is mapped as
    /// a small roundabout ring, plus a tiny stub. After cleaning: plain crossroads,
    /// 4 segments, stub gone, ring collapsed.
    #[test]
    fn roundabout_fixture_collapses() {
        // pin near 0,0 in a fake location (equator, zone picked from pin)
        let lat0 = 0.0;
        let lon0 = 101.0;
        let _z = UtmZone::for_pin(lat0, lon0);
        // metres-to-degrees helper around the pin (equator: ~111320 m/deg)
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let mut nodes = Vec::new();
        let mut nid = 0i64;
        let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            nid += 1;
            let (lat, lon) = ll(x, y);
            nodes.push(RawNode { id: nid, lat, lon });
            nid
        };
        // ring of 8 nodes, radius 15 m around origin
        let ring: Vec<i64> = (0..8)
            .map(|k| {
                let a = k as f64 / 8.0 * std::f64::consts::TAU;
                add_node(15.0 * a.cos(), 15.0 * a.sin(), &mut nodes)
            })
            .collect();
        // four approach endpoints 200 m out
        let e = add_node(200.0, 0.0, &mut nodes);
        let n_ = add_node(0.0, 200.0, &mut nodes);
        let w = add_node(-200.0, 0.0, &mut nodes);
        let s = add_node(0.0, -200.0, &mut nodes);
        // stub artifact: 5 m dangling from the east approach end
        let stub = add_node(205.0, 0.0, &mut nodes);
        let mut ring_nodes = ring.clone();
        ring_nodes.push(ring[0]);
        let ways = vec![
            RawWay { id: 1, nodes: ring_nodes, tags: tags(&[("highway", "residential"), ("junction", "roundabout")]) },
            RawWay { id: 2, nodes: vec![e, ring[0]], tags: tags(&[("highway", "residential"), ("name", "East St")]) },
            RawWay { id: 3, nodes: vec![n_, ring[2]], tags: tags(&[("highway", "residential"), ("name", "North St")]) },
            RawWay { id: 4, nodes: vec![w, ring[4]], tags: tags(&[("highway", "residential"), ("name", "West St")]) },
            RawWay { id: 5, nodes: vec![s, ring[6]], tags: tags(&[("highway", "residential"), ("name", "South St")]) },
            RawWay { id: 6, nodes: vec![e, stub], tags: tags(&[("highway", "residential")]) },
        ];
        let ex = Extract {
            source: "fixture".into(),
            timestamp: "-".into(),
            pin_lat: lat0,
            pin_lon: lon0,
            fetch_radius_m: 500.0,
            nodes,
            ways,
        };
        let cfg = StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 400.0,
            radii: vec![400.0],
            include_rn: true,
            params: Params::default(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.roundabouts_collapsed, 1);
        assert_eq!(res.summary.stubs_trimmed, 1);
        // 4 approach segments meeting at one node
        assert_eq!(res.segs.len(), 4, "segments: {:?}", res.segs.iter().map(|s| &s.name).collect::<Vec<_>>());
        // straight-through across the collapsed junction should cost ~0:
        // East–West are collinear -> angular depth East->West == 0 bins
        let rn = res.analysis.per_radius.last().unwrap();
        for i in 0..4 {
            assert_eq!(rn.node_count[i], 4.0);
            // TD = 0 (straight) + 1 (left) + 1 (right) = 2.0 for every arm
            assert!((rn.total_depth[i] - 2.0).abs() < 1e-9, "td={}", rn.total_depth[i]);
        }
    }

    /// Twin fixture: dual carriageway (two antiparallel oneways, same name, 20 m
    /// apart) between two cross streets merges into one centreline.
    #[test]
    fn twin_fixture_merges() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let mut nodes = Vec::new();
        let mut nid = 0i64;
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            nid += 1;
            let (lat, lon) = ll(x, y);
            nodes.push(RawNode { id: nid, lat, lon });
            nid
        };
        // two carriageways y=+10 (westbound) and y=-10 (eastbound), x 0..300
        let a1 = add_node(0.0, -10.0, &mut nodes);
        let a2 = add_node(300.0, -10.0, &mut nodes);
        let b1 = add_node(300.0, 10.0, &mut nodes);
        let b2 = add_node(0.0, 10.0, &mut nodes);
        // cross streets at both ends
        let c1 = add_node(0.0, -200.0, &mut nodes);
        let c2 = add_node(0.0, 200.0, &mut nodes);
        let c3 = add_node(300.0, -200.0, &mut nodes);
        let c4 = add_node(300.0, 200.0, &mut nodes);
        let ways = vec![
            RawWay { id: 10, nodes: vec![a1, a2], tags: tags(&[("highway", "primary"), ("name", "Avenue"), ("oneway", "yes")]) },
            RawWay { id: 11, nodes: vec![b1, b2], tags: tags(&[("highway", "primary"), ("name", "Avenue"), ("oneway", "yes")]) },
            RawWay { id: 12, nodes: vec![c1, a1, b2, c2], tags: tags(&[("highway", "residential"), ("name", "West Cross")]) },
            RawWay { id: 13, nodes: vec![c3, a2, b1, c4], tags: tags(&[("highway", "residential"), ("name", "East Cross")]) },
        ];
        let ex = Extract {
            source: "fixture".into(),
            timestamp: "-".into(),
            pin_lat: lat0,
            pin_lon: lon0,
            fetch_radius_m: 800.0,
            nodes,
            ways,
        };
        let cfg = StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 500.0,
            radii: vec![500.0],
            include_rn: false,
            params: Params::default(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.twin_pairs_merged, 1, "log: {:?}", res.log);
        // the merged avenue centreline should sit near y=0: find it by name
        let ave = res.segs.iter().find(|s| s.name.as_deref() == Some("Avenue")).expect("avenue survives");
        let midy = ave.poly[ave.poly.len() / 2].y;
        let pin_y = res.zone.project(lat0, lon0).y;
        assert!((midy - pin_y).abs() < 6.0, "centreline y offset {}", midy - pin_y);
    }
}
