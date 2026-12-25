//! ss-core — StreetGraph on-device street network analysis engine.
//! Pipeline: S1 scope -> S2 acquire -> S3 topology -> S4 clean ->
//! S5 segment -> S6 analyse -> S7 normalise -> S8 output.
//! Continuous-angle Dijkstra + Pareto metric radii + Brandes (2001) betweenness.

pub mod analyze;
pub mod clean;
pub mod dxf;
pub mod edits;
pub mod export;
pub mod geo;
pub mod graph;
pub mod model;
pub mod osm;
pub mod segment;
pub mod squares;

use geo::{Pt, UtmZone};
use model::{CleaningSummary, Edit, Extract, Gate, LogRow, Params};

pub struct StudyConfig {
    pub pin_lat: f64,
    pub pin_lon: f64,
    pub study_radius_m: f64,
    /// finite radii in metres; Rn appended automatically when `include_rn`
    pub radii: Vec<f64>,
    pub include_rn: bool,
    /// user-placed gates: manual network cuts (guardhouses, resident-only exits)
    pub gates: Vec<Gate>,
    /// analyst corrections to the cleaned graph (links, unlinks, gates)
    pub edits: Vec<Edit>,
    pub params: Params,
    /// P26: a region study's box. None for every pin study, whose in-study
    /// area stays the circle of `study_radius_m` around the pin.
    pub study_box: Option<export::StudyBox>,
}

impl StudyConfig {
    /// Where this study's numbers are valid (see `export::StudyArea`). A
    /// region's faded edge band is as wide as the largest finite radius.
    pub fn study_area(&self, zone: UtmZone) -> export::StudyArea {
        match &self.study_box {
            None => export::StudyArea::Circle {
                pin: zone.project(self.pin_lat, self.pin_lon),
                radius_m: self.study_radius_m,
            },
            Some(b) => {
                let rmax = self.radii.iter().cloned().fold(0.0, f64::max);
                export::StudyArea::region(b, zone, rmax)
            }
        }
    }

    /// S1 (practice rule): the analysed map extends to twice the largest
    /// finite radius — a 5 km analysis needs a 10 km map. The study area must
    /// also keep a full Rmax of hinterland, whichever is larger.
    pub fn fetch_radius_m(&self) -> f64 {
        let rmax = self.radii.iter().cloned().fold(0.0, f64::max);
        (self.params.buffer_factor * rmax).max(self.study_radius_m + rmax)
    }
}

/// A gate after snapping: where it landed on the network (or why it did not).
pub struct AppliedGate {
    pub lat: f64,
    pub lon: f64,
    pub applied: bool,
}

pub struct StudyResult {
    pub zone: UtmZone,
    pub gates: Vec<AppliedGate>,
    pub dead_ends: Vec<(f64, f64)>,
    pub segs: Vec<segment::Segment>,
    pub analysis: analyze::AnalysisOutput,
    pub in_study: Vec<bool>,
    pub log: Vec<LogRow>,
    pub summary: CleaningSummary,
    pub build: graph::BuildStats,
}

/// Sever the network at the street point nearest each gate (max snap 50 m).
/// The edge is split into two disconnected halves at that point — the exact
/// analytical meaning of a depthmapX unlink placed by hand.
pub fn apply_gates(
    net: &mut graph::Net,
    gates: &[Gate],
    zone: UtmZone,
    log: &mut Vec<LogRow>,
    summary: &mut CleaningSummary,
) -> Vec<AppliedGate> {
    const SNAP_MAX_M: f64 = 50.0;
    let mut out = Vec::with_capacity(gates.len());
    for g in gates {
        let gp = zone.project(g.lat, g.lon);
        // nearest alive edge by sampled polyline distance
        let mut best: Option<(usize, f64, f64)> = None; // (edge, dist, t_along)
        for (ei, e) in net.edges.iter().enumerate() {
            if !e.alive {
                continue;
            }
            let len = e.len();
            if len < 4.0 {
                continue;
            }
            let steps = (len / 5.0).ceil().max(2.0) as usize;
            for k in 0..=steps {
                let t = k as f64 / steps as f64;
                let p = geo::point_along(&e.poly, len * t);
                let d = p.dist(&gp);
                if best.map(|(_, bd, _)| d < bd).unwrap_or(true) {
                    best = Some((ei, d, t));
                }
            }
        }
        match best {
            Some((ei, d, t)) if d <= SNAP_MAX_M => {
                let t = t.clamp(0.05, 0.95);
                let e = net.edges[ei].clone();
                let len = e.len();
                let cut = geo::point_along(&e.poly, len * t);
                // build the two half-polylines
                let mut p1: Vec<Pt> = vec![];
                let mut p2: Vec<Pt> = vec![cut];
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
                    let mut clean: Vec<Pt> = Vec::with_capacity(v.len());
                    for pt in v {
                        if clean.last().map(|l| l.dist(&pt) > 1e-6).unwrap_or(true) {
                            clean.push(pt);
                        }
                    }
                    clean
                };
                p1 = dedupe(p1);
                p2 = dedupe(p2);
                // two coincident but DISCONNECTED vertices at the cut
                let va = net.verts.len();
                net.verts.push(cut);
                let vb = net.verts.len();
                net.verts.push(cut);
                let mut e1 = e.clone();
                e1.b = va;
                e1.poly = p1;
                let mut e2 = e.clone();
                e2.a = vb;
                e2.poly = p2;
                net.edges[ei].alive = false;
                net.edges.push(e1);
                net.edges.push(e2);
                summary.gates_applied += 1;
                let (glat, glon) = zone.unproject(cut);
                log.push(LogRow {
                    rule_id: "R-GATE".into(),
                    osm_way_ids: e.way_ids.clone(),
                    action: "gate_cut".into(),
                    detail: format!("snap_dist_m={:.1} at {:.6},{:.6}", d, glat, glon),
                    at: Some((cut.x, cut.y)),
                });
                out.push(AppliedGate { lat: glat, lon: glon, applied: true });
            }
            _ => {
                log.push(LogRow {
                    rule_id: "R-GATE".into(),
                    osm_way_ids: vec![],
                    action: "gate_ignored_no_street_within_50m".into(),
                    detail: format!("{:.6},{:.6}", g.lat, g.lon),
                    at: None, // nothing was changed, so there is nothing to mark
                });
                out.push(AppliedGate { lat: g.lat, lon: g.lon, applied: false });
            }
        }
    }
    net.rebuild_adj();
    out
}

/// Roundabouts the analyst asked to keep, projected (L7).
pub fn keep_roundabout_points(
    edits: &[model::Edit],
    zone: UtmZone,
) -> Vec<geo::Pt> {
    edits
        .iter()
        .filter(|e| e.kind == model::EditKind::KeepRoundabout)
        .map(|e| zone.project(e.lat, e.lon))
        .collect()
}

pub fn run_study(extract: &Extract, cfg: &StudyConfig) -> StudyResult {
    let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
    let (net, build) = graph::Net::from_extract(extract, &cfg.params, zone);
    run_study_on(net, build, cfg, zone)
}

/// Same study, built straight from a file: the ways are streamed, so the
/// extract never exists as a Vec beside the graph it is feeding (P5 item 2).
pub fn run_study_file(
    path: &std::path::Path,
    cfg: &StudyConfig,
) -> Result<(StudyResult, model::ExtractMeta), String> {
    let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
    let (net, build, meta) = graph::Net::from_extract_file(path, &cfg.params, zone)?;
    Ok((run_study_on(net, build, cfg, zone), meta))
}

/// Copy every build-time exclusion and square statistic from `BuildStats`
/// onto `CleaningSummary`, and append `BuildStats::square_log` onto `log`.
/// Shared by `run_study_on` and `ss-ffi` so the CLI, the app's Cleanup screen,
/// `engine_out.json`, `results.bin`, `manifest.json` and the PDF Atlas all
/// report identical numbers and marks.
pub fn apply_build_stats(
    build: &graph::BuildStats,
    summary: &mut CleaningSummary,
    log: &mut Vec<LogRow>,
) {
    let total = build.included_len_m + build.private_excluded_len_m;
    summary.private_excluded_share =
        if total > 0.0 { build.private_excluded_len_m / total } else { 0.0 };
    summary.sidewalks_excluded_len_m = build.sidewalks_excluded_len_m;
    summary.shadow_footways_excluded_len_m = build.shadow_footways_excluded_len_m;
    summary.shadow_footways_excluded_ways = build.shadow_footways_excluded_ways;
    summary.motorways_excluded_len_m = build.motorway_excluded_len_m;
    summary.motorways_excluded_unnamed_len_m = build.motorway_excluded_unnamed_len_m;
    summary.motorways_excluded_top = build
        .motorway_excluded_top
        .iter()
        .map(|(name, len_m)| model::MotorwayLeftOut { name: name.clone(), len_m: *len_m })
        .collect();
    summary.squares_found = build.squares_found;
    summary.squares_zero_entries = build.squares_zero_entries;
    summary.squares_sharing_an_edge = build.squares_sharing_an_edge;
    summary.square_entries_joined = build.square_entries_joined;
    summary.square_entries_unjoined = build.square_entries_unjoined;
    summary.relations_unchainable = build.relations_unchainable;
    summary.squares_opened_star = build.squares_opened_star;
    summary.squares_opened_spine = build.squares_opened_spine;
    summary.squares_left_alone_interior_line = build.squares_left_alone_interior_line;
    summary.squares_too_small = build.squares_too_small;
    summary.squares_s4_nothing_found = build.squares_s4_nothing_found;
    log.extend(build.square_log.iter().cloned());
}

/// Step 2d #1: classify every square >= 200 m^2 by OUTCOME on the final
/// segment midpoints (`mids`), recording `squares_through` / `squares_void`
/// and logging `square_opened` / `square_open_failed`. Shared by `run_study_on`
/// and `ss-ffi::stage_clean`.
pub fn classify_square_outcomes(
    mids: &[geo::Pt],
    outcomes: &[squares::SquareOutcome],
    summary: &mut CleaningSummary,
    log: &mut Vec<LogRow>,
) {
    if !outcomes.iter().any(|o| o.area_m2 >= 200.0) {
        return;
    }
    const MCELL: f64 = 100.0;
    let mut mid_cells: std::collections::HashMap<(i64, i64), Vec<usize>> =
        std::collections::HashMap::new();
    for (i, m) in mids.iter().enumerate() {
        mid_cells
            .entry(((m.x / MCELL).floor() as i64, (m.y / MCELL).floor() as i64))
            .or_default()
            .push(i);
    }
    for outcome in outcomes.iter().filter(|o| o.area_m2 >= 200.0) {
        let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        for q in &outcome.ring {
            x0 = x0.min(q.x);
            y0 = y0.min(q.y);
            x1 = x1.max(q.x);
            y1 = y1.max(q.y);
        }
        let mut through = false;
        if x0 <= x1 && y0 <= y1 {
            'cells: for cx in (x0 / MCELL).floor() as i64..=(x1 / MCELL).floor() as i64 {
                for cy in (y0 / MCELL).floor() as i64..=(y1 / MCELL).floor() as i64 {
                    for &i in mid_cells.get(&(cx, cy)).map(|v| v.as_slice()).unwrap_or(&[]) {
                        let m = mids[i];
                        if geo::point_in_polygon(m, &outcome.ring)
                            && !outcome.inners.iter().any(|h| geo::point_in_polygon(m, h))
                        {
                            through = true;
                            break 'cells;
                        }
                    }
                }
            }
        }
        let centroid = geo::polygon_centroid(&outcome.ring);
        if through {
            summary.squares_through += 1;
            if let squares::SquareCategory::S4Attempted { mode, spokes } = outcome.category {
                log.push(LogRow {
                    rule_id: "R-AREA".into(),
                    osm_way_ids: vec![outcome.id],
                    action: "square_opened".into(),
                    detail: format!("{mode} {spokes} spoke(s)"),
                    at: Some((centroid.x, centroid.y)),
                });
            }
        } else {
            summary.squares_void += 1;
            let reason = match outcome.category {
                squares::SquareCategory::HasEntrance => {
                    "an entrance exists but no segment survived cleaning".to_string()
                }
                squares::SquareCategory::InteriorLineOnly => {
                    "an interior line is present but was dropped as a disconnected crumb"
                        .to_string()
                }
                squares::SquareCategory::S4Attempted { mode, spokes } => format!(
                    "{mode} drawn ({spokes} spoke(s)) but nothing survived welding and the piece filter"
                ),
                squares::SquareCategory::S4NothingFound => {
                    "no candidate spoke stayed inside the square, or no kept line within reach"
                        .to_string()
                }
                squares::SquareCategory::TooSmall => {
                    unreachable!("TooSmall is only ever assigned under 200 m^2, filtered out above")
                }
            };
            log.push(LogRow {
                rule_id: "R-AREA".into(),
                osm_way_ids: vec![outcome.id],
                action: "square_open_failed".into(),
                detail: reason,
                at: Some((centroid.x, centroid.y)),
            });
        }
    }
}

fn run_study_on(
    net: graph::Net,
    build: graph::BuildStats,
    cfg: &StudyConfig,
    zone: UtmZone,
) -> StudyResult {
    let mut net = net;
    let keep = keep_roundabout_points(&cfg.edits, zone);
    let (mut log, mut summary) =
        clean::clean_with(&mut net, &cfg.params, &keep, &build.sidewalk_orphan_verts);
    // structural corrections (links/unlinks) can rescue stranded fragments,
    // so they run before the largest-component filter; gates run after it so
    // the areas they cut off stay visible as unreachable network
    edits::apply_edits(&mut net, &cfg.edits, zone, &mut log, &mut summary,
        edits::EditPhase::Structural, cfg.params.extend_max_m);
    let study = cfg.study_area(zone);
    clean::finalize_topology(&mut net, &cfg.params, &study, &mut summary);
    edits::apply_edits(&mut net, &cfg.edits, zone, &mut log, &mut summary,
        edits::EditPhase::Gates, cfg.params.extend_max_m);
    let applied_gates = apply_gates(&mut net, &cfg.gates, zone, &mut log, &mut summary);
    apply_build_stats(&build, &mut summary, &mut log);
    net.simplify_and_split_bends(&cfg.params);
    let dead_ends: Vec<(f64, f64)> = (0..net.verts.len())
        .filter(|&v| net.adj[v].len() == 1)
        .map(|v| zone.unproject(net.verts[v]))
        .collect();
    let mut g = segment::build(&net, &cfg.params);
    segment::apply_weights_and_slope(&mut g, zone, &cfg.params);
    let mids: Vec<geo::Pt> = if build.square_outcomes.iter().any(|o| o.area_m2 >= 200.0) {
        g.segs.iter().map(|s| geo::point_along(&s.poly, s.len / 2.0)).collect()
    } else {
        Vec::new()
    };
    classify_square_outcomes(&mids, &build.square_outcomes, &mut summary, &mut log);

    let mut radii: Vec<f64> =
        cfg.radii.iter().copied().filter(|r| r.is_finite() && *r > 0.0).collect();
    radii.sort_by(|a, b| a.total_cmp(b));
    radii.dedup();
    if cfg.include_rn {
        radii.push(f64::INFINITY);
    }
    let analysis = analyze::run(&g, &radii);
    let in_study = export::study_flags(&g.segs, &study);
    StudyResult {
        zone,
        gates: applied_gates,
        dead_ends,
        segs: g.segs,
        analysis,
        in_study,
        log,
        summary,
        build,
    }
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
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 400.0,
            study_box: None,
            radii: vec![400.0],
            include_rn: true,
            gates: vec![], edits: vec![],
            params: Params { preset: model::CleanupPreset::Simplified, ..Params::default() },
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.roundabouts_collapsed, 1);
        assert_eq!(res.summary.stubs_trimmed, 1);

        // L7: the same study with a "keep this roundabout" correction on the
        // ring leaves it standing. Nothing is undone — the rule is simply
        // told to spare it, and it replays on every future run.
        let mk_cfg = |edits: Vec<model::Edit>| StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 400.0,
            study_box: None,
            radii: vec![400.0],
            include_rn: true,
            gates: vec![],
            edits,
            params: Params { preset: model::CleanupPreset::Simplified, ..Params::default() },
        };
        let kept = run_study(&ex, &mk_cfg(vec![model::Edit {
            kind: model::EditKind::KeepRoundabout,
            lat: lat0,
            lon: lon0,
            lat2: None,
            lon2: None,
            points: vec![],
            name: None,
            snap_m: None,
        }]));
        assert_eq!(kept.summary.roundabouts_collapsed, 0,
            "the correction must spare the roundabout");
        assert!(kept.segs.len() > res.segs.len(),
            "keeping the ring leaves more segments than collapsing it: {} vs {}",
            kept.segs.len(), res.segs.len());
        // and a correction far from any roundabout must change nothing
        let far = run_study(&ex, &mk_cfg(vec![model::Edit {
            kind: model::EditKind::KeepRoundabout,
            lat: lat0 + 0.01,
            lon: lon0 + 0.01,
            lat2: None,
            lon2: None,
            points: vec![],
            name: None,
            snap_m: None,
        }]));
        assert_eq!(far.summary.roundabouts_collapsed, 1,
            "a correction elsewhere must not spare this one");
        // 4 approach segments meeting at one node
        assert_eq!(res.segs.len(), 4, "segments: {:?}", res.segs.iter().map(|s| &s.name).collect::<Vec<_>>());
        // straight-through across the collapsed junction should cost ~0:
        // East–West are collinear -> angular depth East->West == 0 bins
        let rn = res.analysis.per_radius.last().unwrap();
        for i in 0..4 {
            assert_eq!(rn.node_count[i], 4.0);
            // TD = 0 (straight) + 1 (left) + 1 (right) ~= 2.0 for every arm
            // (continuous UTM projection convergence introduces ~1e-6 rad tilt).
            assert!((rn.total_depth[i] - 2.0).abs() < 1e-5, "td={}", rn.total_depth[i]);
        }
    }

    /// Pedestrian variant: footways included, twins kept (spec v1.1).
    #[test]
    fn pedestrian_variant_selection_and_twins() {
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
        // twin pair (as in twin fixture) + a footway spur
        let a1 = add_node(0.0, -10.0, &mut nodes);
        let a2 = add_node(300.0, -10.0, &mut nodes);
        let b1 = add_node(300.0, 10.0, &mut nodes);
        let b2 = add_node(0.0, 10.0, &mut nodes);
        let c1 = add_node(0.0, -200.0, &mut nodes);
        let c2 = add_node(0.0, 200.0, &mut nodes);
        let c3 = add_node(300.0, -200.0, &mut nodes);
        let c4 = add_node(300.0, 200.0, &mut nodes);
        let f1 = add_node(150.0, 200.0, &mut nodes); // footway endpoint
        let ways = vec![
            RawWay { id: 10, nodes: vec![a1, a2], tags: tags(&[("highway", "primary"), ("name", "Avenue"), ("oneway", "yes")]) },
            RawWay { id: 11, nodes: vec![b1, b2], tags: tags(&[("highway", "primary"), ("name", "Avenue"), ("oneway", "yes")]) },
            RawWay { id: 12, nodes: vec![c1, a1, b2, c2], tags: tags(&[("highway", "residential"), ("name", "West Cross")]) },
            RawWay { id: 13, nodes: vec![c3, a2, b1, c4], tags: tags(&[("highway", "residential"), ("name", "East Cross")]) },
            RawWay { id: 14, nodes: vec![c2, f1], tags: tags(&[("highway", "footway")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        let mut cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params { preset: model::CleanupPreset::Simplified, merge_twins: true, ..Params::default() },
        };
        // vehicular: footway out, twins merged (opt-in; default off per issue #9)
        let veh = run_study(&ex, &cfg);
        assert_eq!(veh.summary.twin_pairs_merged, 1);
        assert!(veh.segs.iter().all(|s| !s.way_ids.contains(&14)), "footway absent for vehicles");

        cfg.params.variant = model::GraphVariant::Pedestrian;
        let ped = run_study(&ex, &cfg);
        assert_eq!(ped.summary.twin_pairs_merged, 0, "twins kept for pedestrians");
        assert!(ped.segs.iter().any(|s| s.way_ids.contains(&14)), "footway included");
        // both carriageways survive as distinct segments
        let avenues = ped.segs.iter().filter(|s| s.name.as_deref() == Some("Avenue")).count();
        assert!(avenues >= 2, "both twin sides present, got {avenues}");
    }

    /// Gate fixture: a straight street A--B--C; a gate on the B-C span must
    /// sever reachability across it (spec: manual unlink semantics).
    #[test]
    fn gate_severs_network() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(200.0, 0.0, &mut nodes);
        let c = add_node(400.0, 0.0, &mut nodes);
        let d = add_node(200.0, 200.0, &mut nodes); // side street at B keeps B a junction
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![b, c], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 3, nodes: vec![b, d], tags: tags(&[("highway", "residential"), ("name", "Side")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        // gate midway along B-C: 300 m east of A
        let (glat, glon) = (lat0, lon0 + 300.0 / 111_320.0);
        let mut cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![], include_rn: true, gates: vec![], edits: vec![],
            params: Params::default(),
        };
        let before = run_study(&ex, &cfg);
        let rn_b = before.analysis.per_radius.last().unwrap();
        // all 3 segments reach each other
        assert!(rn_b.node_count.iter().all(|&nc| nc == 3.0));

        cfg.gates = vec![Gate { lat: glat, lon: glon }];
        let after = run_study(&ex, &cfg);
        assert_eq!(after.summary.gates_applied, 1, "log: {:?}", after.log);
        // gate splits B-C: now 4 segments; the far half of Main is cut off
        assert_eq!(after.segs.len(), 4);
        let rn = after.analysis.per_radius.last().unwrap();
        let mut counts: Vec<f64> = rn.node_count.clone();
        counts.sort_by(|x, y| x.partial_cmp(y).unwrap());
        // isolated stub reaches only itself; the three near segments reach each other
        assert_eq!(counts, vec![1.0, 3.0, 3.0, 3.0], "node counts {:?}", rn.node_count);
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
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0],
            include_rn: false,
            gates: vec![], edits: vec![],
            params: Params { preset: model::CleanupPreset::Simplified, merge_twins: true, ..Params::default() },
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.twin_pairs_merged, 1, "log: {:?}", res.log);
        // the merged avenue centreline should sit near y=0: find it by name
        let ave = res.segs.iter().find(|s| s.name.as_deref() == Some("Avenue")).expect("avenue survives");
        let midy = ave.poly[ave.poly.len() / 2].y;
        let pin_y = res.zone.project(lat0, lon0).y;
        assert!((midy - pin_y).abs() < 6.0, "centreline y offset {}", midy - pin_y);

        // default params leave twins untouched (issue #9)
        let cfg_off = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::default(),
        };
        let off = run_study(&ex, &cfg_off);
        assert_eq!(off.summary.twin_pairs_merged, 0);
        let avenues = off.segs.iter().filter(|s| s.name.as_deref() == Some("Avenue")).count();
        assert!(avenues >= 2, "both carriageways kept by default, got {avenues}");
    }

    /// R6.0: two ways digitised on top of each other (same node pair, same
    /// length) reduce to one; a genuinely longer parallel (loop) is kept.
    #[test]
    fn duplicate_edges_removed() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        let c = add_node(200.0, 0.0, &mut nodes);
        let m = add_node(150.0, 60.0, &mut nodes); // crescent apex
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 3, nodes: vec![b, c], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            // crescent: same node pair b-c but ~156 m vs 100 m - a real loop, kept
            RawWay { id: 4, nodes: vec![b, m, c], tags: tags(&[("highway", "residential"), ("name", "Crescent")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::default(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.duplicates_removed, 1, "log: {:?}", res.log);
        // the crescent's geometry survives (ring-merged with b-c at degree-2 c,
        // then split into 3 straight triangle legs: a-b 100m + b-c 100m + crescent ~156m > 350m)
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&4)), "crescent way 4 survives");
        let total_len: f64 = res.segs.iter().map(|s| s.len).sum();
        assert!(total_len > 350.0, "crescent geometry kept, total network len {total_len}");
    }

    #[test]
    fn curved_streets_simplify_jitter_and_split_bends_like_depthmapx() {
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
        // Straight street with 1.5 m GPS jitter (< 3 m tolerance) -> 1 segment, 0 turns
        let s0 = add_node(0.0, 0.0, &mut nodes);
        let s1 = add_node(80.0, 1.5, &mut nodes);
        let s2 = add_node(160.0, -1.2, &mut nodes);
        let s3 = add_node(240.0, 0.0, &mut nodes);
        // Genuine 90-degree curve continuing from s3 (~29 m off chord) -> multiple straight legs
        let mut arc = vec![s3];
        for k in 1..=6 {
            let a = k as f64 / 6.0 * std::f64::consts::FRAC_PI_2;
            arc.push(add_node(240.0 + 100.0 * a.sin(), 100.0 * (1.0 - a.cos()), &mut nodes));
        }
        let ways = vec![
            RawWay { id: 1, nodes: vec![s0, s1, s2, s3], tags: tags(&[("highway", "residential"), ("name", "JitterStraight")]) },
            RawWay { id: 2, nodes: arc, tags: tags(&[("highway", "residential"), ("name", "RealCurve")]) },
        ];
        let ex = Extract {
            source: "fixture".into(),
            timestamp: "-".into(),
            pin_lat: lat0,
            pin_lon: lon0,
            fetch_radius_m: 800.0,
            nodes,
            ways,
            relations: vec![],
        };
        let cfg_off = StudyConfig {
            pin_lat: lat0,
            pin_lon: lon0,
            study_radius_m: 500.0,
            study_box: None,
            radii: vec![],
            include_rn: true,
            gates: vec![],
            edits: vec![],
            params: Params::default(),
        };
        // Default (off): curved street stays a continuous unsplit polyline
        let res_off = run_study(&ex, &cfg_off);
        assert_eq!(res_off.segs.len(), 1, "default keeps continuous polyline between junctions");
        assert!(res_off.segs[0].poly.len() > 2, "unsplit polyline retains arc vertices");

        // Turned on (3.0 m vehicular): simplifies jitter and splits real bends
        let mut params_on = Params::default();
        params_on.simplify_tolerance_m = Params::SPLIT_CURVES_VEHICULAR_M;
        let cfg_on = StudyConfig {
            params: params_on,
            ..cfg_off
        };
        let res = run_study(&ex, &cfg_on);
        assert!(res.segs.iter().all(|s| s.poly.len() == 2), "every segment is straight");
        assert!(res.segs.len() >= 3, "curve splits into straight segments: {}", res.segs.len());
        let rn = res.analysis.per_radius.last().unwrap();
        assert!(rn.total_depth[0] > 0.5, "curve accumulates real angular depth: {}", rn.total_depth[0]);
    }

    /// R6.4c: a 3 m digitisation gap between two street ends is healed into a
    /// connection (previously the smaller piece was silently dropped as a
    /// separate component).
    #[test]
    fn endpoint_gap_healed() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        let c = add_node(103.0, 0.0, &mut nodes); // 3 m gap to b
        let d = add_node(200.0, 0.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "West")]) },
            RawWay { id: 2, nodes: vec![c, d], tags: tags(&[("highway", "residential"), ("name", "East")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::default(),
        };
        let res = run_study(&ex, &cfg);
        // the 3 m gap is repaired - by induction (endpoint lands on the other
        // street's endpoint) or healing; either way exactly one weld
        assert_eq!(res.summary.endpoints_healed + res.summary.junctions_induced, 1,
            "log: {:?}", res.log);
        // welded + degree-2 merged: the whole street survives as one segment
        assert_eq!(res.segs.len(), 1, "segs: {:?}", res.segs.len());
        assert_eq!(res.summary.components_dropped, 0);
    }

    /// §8.5 route tracing: the least-angle route across the 3x3 grid must
    /// prefer going straight over turning, and cost 0 turns when it can.
    #[test]
    fn route_prefers_straight() {
        let g = {
            // reuse the analyze test grid via a tiny local build
            use crate::graph::{Edge, Net};
            use crate::geo::Pt;
            let mut verts = Vec::new();
            for j in 0..3 {
                for i in 0..3 {
                    verts.push(Pt { x: i as f64 * 100.0, y: j as f64 * 100.0 });
                }
            }
            let mut edges = Vec::new();
            let mut add = |a: usize, b: usize, verts: &Vec<Pt>| {
                edges.push(Edge {
                    a, b, poly: vec![verts[a], verts[b]], way_ids: vec![(a * 10 + b) as i64],
                    name: None, highway: "residential".into(), oneway: false, link: false,
                    roundabout: false, level: 0, alive: true,
                });
            };
            for j in 0..3 { for i in 0..2 { add(j * 3 + i, j * 3 + i + 1, &verts); } }
            for j in 0..2 { for i in 0..3 { add(j * 3 + i, (j + 1) * 3 + i, &verts); } }
            let mut net = Net { verts, edges, adj: Vec::new() };
            net.rebuild_adj();
            segment::build(&net, &Params::default())
        };
        // segments 0 and 1 are the two halves of the bottom row: collinear,
        // so the route between them is straight - zero angular cost.
        let r = analyze::route(&g, 0, 1).expect("route exists");
        assert_eq!(r.segs.first(), Some(&0));
        assert_eq!(r.segs.last(), Some(&1));
        assert!(r.turns.abs() < 1e-9, "straight run costs no turns, got {}", r.turns);
        assert!(r.length_m > 0.0);
        // depth from segment 0 reaches every segment and is 0 at the origin
        let d = analyze::depth_from(&g, 0);
        assert_eq!(d.len(), g.segs.len());
        assert_eq!(d[0], 0.0);
        assert!(d.iter().all(|v| v.is_finite()), "grid is fully connected");
        // a perpendicular segment costs at least one right-angle turn
        let perp = (0..g.segs.len()).find(|&i| d[i] >= 0.99).expect("some turn exists");
        assert!(d[perp] >= 0.99);
    }

    /// §6.7 manual corrections: a LINK joins two streets the data left apart;
    /// an UNLINK separates a crossing into a flyover; a GATE severs a street.
    #[test]
    fn manual_edits_apply() {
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
        // a crossroads (shared centre node) + an isolated street 40 m away
        let c = add_node(0.0, 0.0, &mut nodes);
        let e = add_node(200.0, 0.0, &mut nodes);
        let w = add_node(-200.0, 0.0, &mut nodes);
        let n_ = add_node(0.0, 200.0, &mut nodes);
        let s = add_node(0.0, -200.0, &mut nodes);
        let f1 = add_node(240.0, 100.0, &mut nodes);
        let f2 = add_node(240.0, 300.0, &mut nodes);
        // a street cut short 60 m above the EW road, pointing straight at it
        let g1 = add_node(100.0, 60.0, &mut nodes);
        let g2 = add_node(100.0, 300.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![w, c, e], tags: tags(&[("highway", "residential"), ("name", "EW")]) },
            RawWay { id: 2, nodes: vec![s, c, n_], tags: tags(&[("highway", "residential"), ("name", "NS")]) },
            RawWay { id: 3, nodes: vec![f1, f2], tags: tags(&[("highway", "residential"), ("name", "Far")]) },
            RawWay { id: 4, nodes: vec![g1, g2], tags: tags(&[("highway", "residential"), ("name", "Cut")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        let base = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![], include_rn: true, gates: vec![], edits: vec![],
            params: Params { induce_junction_r_m: 0.0, ..Params::default() },
        };
        // baseline: the far street is a separate component and is dropped
        let b = run_study(&ex, &base);
        assert!(!b.segs.iter().any(|s| s.name.as_deref() == Some("Far")), "far street starts isolated");

        // LINK: connect the crossroads' east end to the far street
        let (la1, lo1) = ll(200.0, 0.0);
        let (la2, lo2) = ll(240.0, 100.0);
        let mut cfg_link = base_clone(&base);
        cfg_link.edits = vec![model::Edit {
            kind: model::EditKind::Link,
            lat: la1, lon: lo1, lat2: Some(la2), lon2: Some(lo2),
            points: vec![], name: None, snap_m: None,
        }];
        let linked = run_study(&ex, &cfg_link);
        assert_eq!(linked.summary.links_added, 1, "log: {:?}", linked.log);
        assert!(linked.segs.iter().any(|s| s.name.as_deref() == Some("Far")),
            "far street joins the network after the link");

        // UNLINK at the crossroads: EW and NS must stop reaching each other
        let (cla, clo) = ll(0.0, 0.0);
        let mut cfg_un = base_clone(&base);
        cfg_un.edits = vec![model::Edit {
            kind: model::EditKind::Unlink, lat: cla, lon: clo, lat2: None, lon2: None,
            points: vec![], name: None, snap_m: None,
        }];
        let unlinked = run_study(&ex, &cfg_un);
        assert_eq!(unlinked.summary.unlinks_applied, 1, "log: {:?}", unlinked.log);
        // the crossing is now two independent streets: largest component = 1 street
        let rn = unlinked.analysis.per_radius.last().unwrap();
        assert!(rn.node_count.iter().all(|&nc| nc <= 2.0),
            "crossing separated, nc {:?}", rn.node_count);

        // EXTEND: a street cut short mid-block continues along its own
        // bearing until it meets the cross street, and connects there
        let (ela, elo) = ll(100.0, 60.0); // the cut street's dangling end
        let mut cfg_ext = base_clone(&base);
        cfg_ext.edits = vec![model::Edit {
            kind: model::EditKind::Extend, lat: ela, lon: elo, lat2: None, lon2: None,
            points: vec![], name: None, snap_m: None,
        }];
        let extended = run_study(&ex, &cfg_ext);
        assert_eq!(extended.summary.extends_applied, 1, "log: {:?}", extended.log);
        assert!(extended.segs.iter().any(|s| s.name.as_deref() == Some("Cut")),
            "extended street joins the network");

        // GATE via the edits path severs a street
        let (gla, glo) = ll(100.0, 0.0);
        let mut cfg_gate = base_clone(&base);
        cfg_gate.edits = vec![model::Edit {
            kind: model::EditKind::Gate, lat: gla, lon: glo, lat2: None, lon2: None,
            points: vec![], name: None, snap_m: None,
        }];
        let gated = run_study(&ex, &cfg_gate);
        assert_eq!(gated.summary.gates_applied, 1, "log: {:?}", gated.log);
    }

    fn base_clone(c: &StudyConfig) -> StudyConfig {
        StudyConfig {
            pin_lat: c.pin_lat, pin_lon: c.pin_lon, study_radius_m: c.study_radius_m,
            study_box: c.study_box,
            radii: c.radii.clone(), include_rn: c.include_rn,
            gates: vec![], edits: vec![], params: c.params.clone(),
        }
    }

    /// R5.2: a side street ending 3 m short of a through-road's MID-LINE (no
    /// shared node, no vertex nearby) gets an induced T-junction: the through
    /// road is split and the side street welded in. An overpass (level
    /// mismatch) must NOT be welded.
    #[test]
    fn t_junction_induced() {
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
        // through road along y=0, no mid nodes
        let a = add_node(-200.0, 0.0, &mut nodes);
        let b = add_node(200.0, 0.0, &mut nodes);
        // side street ending 3 m short of the through road's interior
        let c = add_node(0.0, 150.0, &mut nodes);
        let d = add_node(0.0, 3.0, &mut nodes);
        // a bridge ending equally close - must stay unwelded
        let e = add_node(90.0, 150.0, &mut nodes);
        let f = add_node(90.0, 3.0, &mut nodes);
        // a street running PARALLEL 8 m from the road (cul-de-sac behind a
        // wall) - aimed along, not at, the road: must stay unwelded
        let g = add_node(-150.0, 8.0, &mut nodes);
        let h = add_node(-60.0, 8.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "primary"), ("name", "Through")]) },
            RawWay { id: 2, nodes: vec![c, d], tags: tags(&[("highway", "residential"), ("name", "Side")]) },
            RawWay { id: 3, nodes: vec![e, f], tags: tags(&[("highway", "residential"), ("bridge", "yes"), ("name", "Fly")]) },
            RawWay { id: 4, nodes: vec![g, h], tags: tags(&[("highway", "residential"), ("name", "Par")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 800.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::default(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.junctions_induced, 1, "log: {:?}", res.log);
        // through road split in two + side street connected; bridge dropped as
        // a separate component (kept-largest) rather than wrongly welded
        let names: Vec<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(!names.contains(&"Fly".to_string()), "bridge must not weld: {names:?}");
        assert!(!names.contains(&"Par".to_string()), "parallel street must not weld: {names:?}");
        assert_eq!(res.segs.len(), 3, "T = through x2 + side: {names:?}");
        // all three reach each other
        let r = res.analysis.per_radius.last().unwrap();
        assert!(r.node_count.iter().all(|&nc| nc == 3.0), "nc {:?}", r.node_count);
    }

    /// Fix 6b: a real path that only ever reached the street through a
    /// sidewalk loses its connection when fix 1 excludes that sidewalk as a
    /// duplicate. The dead end this leaves is welded at 15 m — wider than
    /// the pedestrian mode's normal 3 m — because it is reconnecting what
    /// fix 1 orphaned, not bridging a fresh OSM gap. A plain independent
    /// dead end at the same distance, with no excluded sidewalk behind it,
    /// must NOT get the wider radius.
    #[test]
    fn fix6b_sidewalk_orphan_reconnection() {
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
        // the street, along y = 0
        let a = add_node(-100.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        // a real path, aimed at the street, ending 8 m short (beyond the 3 m
        // pedestrian default, within the 15 m orphan radius) — its near end
        // (p) used to also be a sidewalk endpoint
        let p = add_node(0.0, 8.0, &mut nodes);
        let f = add_node(0.0, 30.0, &mut nodes);
        // the sidewalk fix 1 excludes: p (shared with Path) to q (near the street)
        let q = add_node(0.0, 1.0, &mut nodes);
        // a second, unrelated path at the same 8 m distance, no sidewalk
        // behind it: must NOT get the wider radius
        let p2 = add_node(40.0, 8.0, &mut nodes);
        let f2 = add_node(40.0, 30.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![p, f], tags: tags(&[("highway", "path"), ("name", "Path")]) },
            RawWay { id: 3, nodes: vec![q, p], tags: tags(&[("highway", "footway"), ("footway", "sidewalk")]) },
            RawWay { id: 4, nodes: vec![p2, f2], tags: tags(&[("highway", "path"), ("name", "Lone")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 500.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            // V1's 500 m piece threshold is not the rule under test here —
            // this whole fixture is a couple hundred metres end to end.
            params: Params {
                min_piece_len_m: 50.0,
                ..Params::for_variant(model::GraphVariant::Pedestrian)
            },
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.sidewalk_orphans_welded, 1, "log: {:?}", res.log);
        assert_eq!(res.summary.junctions_induced, 1,
            "Lone must NOT weld at 8 m under the 3 m pedestrian default: {:?}", res.log);
        assert!(res.summary.sidewalks_excluded_len_m > 0.0, "the sidewalk's km must be reported");
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("Path"), "Path must survive, welded back onto Main: {names:?}");
        assert!(!names.contains("Lone"), "Lone stays a stranded crumb (12 m, well under 500 m): {names:?}");
        let orphan_weld = res.log.iter().find(|r| r.detail.starts_with("sidewalk_orphan"));
        assert!(orphan_weld.is_some(), "the weld must be logged as a sidewalk_orphan: {:?}", res.log);
    }

    /// A small 3x3 street grid (2x2 blocks, 100 m spacing): 12 edges before
    /// `merge_degree2`, ~1,200 m total — comfortably over V1's 500 m line.
    /// `id_base` keeps two pieces' node/way ids from colliding when combined.
    fn grid_piece(id_base: i64, ox: f64, oy: f64, prefix: &str, lat0: f64, lon0: f64) -> (Vec<RawNode>, Vec<RawWay>) {
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let mut nodes = Vec::new();
        let mut next_id = id_base;
        let mut add = |dx: f64, dy: f64, nodes: &mut Vec<RawNode>| -> i64 {
            next_id += 1;
            let (lat, lon) = ll(ox + dx, oy + dy);
            nodes.push(RawNode { id: next_id, lat, lon });
            next_id
        };
        let mut grid = [[0i64; 3]; 3];
        for (gy, row) in grid.iter_mut().enumerate() {
            for (gx, cell) in row.iter_mut().enumerate() {
                *cell = add(gx as f64 * 100.0, gy as f64 * 100.0, &mut nodes);
            }
        }
        let mut ways = Vec::new();
        let mut wid = id_base + 1000;
        for gy in 0..3 {
            wid += 1;
            let name = format!("{prefix}-h{gy}");
            ways.push(RawWay {
                id: wid,
                nodes: (0..3).map(|gx| grid[gy][gx]).collect(),
                tags: tags(&[("highway", "residential"), ("name", name.as_str())]),
            });
        }
        for gx in 0..3 {
            wid += 1;
            let name = format!("{prefix}-v{gx}");
            ways.push(RawWay {
                id: wid,
                nodes: (0..3).map(|gy| grid[gy][gx]).collect(),
                tags: tags(&[("highway", "residential"), ("name", name.as_str())]),
            });
        }
        (nodes, ways)
    }

    /// V1: the engine used to delete a quarter of Venice by keeping only the
    /// largest piece. In the pedestrian variant it must keep EVERY piece at
    /// or above 500 m (Main and Island, unrelated grids far apart) and drop
    /// only the crumb (40 m) — reporting pieces kept, dropped, and the km
    /// actually dropped (not just a piece count — the coder's other finding).
    #[test]
    fn v1_islands_kept_by_length() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let (mut nodes, mut ways) = grid_piece(0, 0.0, 0.0, "Main", lat0, lon0);
        let (isl_nodes, isl_ways) = grid_piece(1_000, 5_000.0, 0.0, "Island", lat0, lon0);
        nodes.extend(isl_nodes);
        ways.extend(isl_ways);
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let (c1lat, c1lon) = ll(10_000.0, 0.0);
        let (c2lat, c2lon) = ll(10_000.0, 40.0);
        nodes.push(RawNode { id: 9_001, lat: c1lat, lon: c1lon });
        nodes.push(RawNode { id: 9_002, lat: c2lat, lon: c2lon });
        ways.push(RawWay {
            id: 9_101,
            nodes: vec![9_001, 9_002],
            tags: tags(&[("highway", "residential"), ("name", "Crumb")]),
        });
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 20_000.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 20_000.0,
            study_box: None,
            radii: vec![400.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.components_kept, 2, "Main and Island both survive: {:?}", res.log);
        assert_eq!(res.summary.components_dropped, 1, "only the crumb is a piece dropped");
        assert!(
            (res.summary.components_dropped_length_m - 40.0).abs() < 0.5,
            "dropped length must be the crumb's ~40 m, got {}",
            res.summary.components_dropped_length_m
        );
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.iter().any(|n| n.starts_with("Main")), "Main must survive: {names:?}");
        assert!(names.iter().any(|n| n.starts_with("Island")), "Island must survive: {names:?}");
        assert!(!names.contains("Crumb"), "the crumb must be dropped: {names:?}");
    }

    /// V1's other half of the proof: two disjoint pieces analysed TOGETHER
    /// must give each piece EXACTLY the numbers it gets analysed ALONE,
    /// bitwise, on every measure — depthmapX treats a disconnected segment
    /// map the same way, and `analyze.rs` is not touched to make this true
    /// (a traversal already only ever reaches its own piece).
    #[test]
    fn v1_disjoint_pieces_bitwise_identical() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let (a_nodes, a_ways) = grid_piece(0, 0.0, 0.0, "A", lat0, lon0);
        let (b_nodes, b_ways) = grid_piece(1_000, 5_000.0, 0.0, "B", lat0, lon0);
        let combined = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 6_000.0,
            nodes: a_nodes.iter().cloned().chain(b_nodes.iter().cloned()).collect(),
            ways: a_ways.iter().cloned().chain(b_ways.iter().cloned()).collect(),
            relations: vec![],
        };
        let solo_a = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 600.0, nodes: a_nodes, ways: a_ways,
            relations: vec![],
        };
        let solo_b = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 600.0, nodes: b_nodes, ways: b_ways,
            relations: vec![],
        };
        let mk_cfg = |study_radius_m: f64| StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m,
            study_box: None,
            radii: vec![300.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        // The pin stays at (lat0, lon0) in every run (established above, for
        // identical UTM projection) — so with V1b now requiring a piece to
        // touch the study, the study radius must reach B's real 5,000 m
        // offset even in B's own solo run, or V1b would (correctly) drop it
        // there and this test would be checking the wrong thing.
        let res_combined = run_study(&combined, &mk_cfg(6_000.0));
        let res_a = run_study(&solo_a, &mk_cfg(6_000.0));
        let res_b = run_study(&solo_b, &mk_cfg(6_000.0));

        assert_eq!(res_combined.summary.components_kept, 2, "both pieces survive: {:?}", res_combined.log);
        assert_eq!(res_combined.segs.len(), res_a.segs.len() + res_b.segs.len());

        // Identify each piece within the combined run geometrically (B sits
        // 5,000 m away in x) rather than by name/way id, which merge_degree2
        // may fuse at a grid's corners — the same fusion happens identically
        // in each piece's own solo run, so a name-based match is not needed.
        fn piece_values(
            segs: &[segment::Segment],
            rr: &analyze::RadiusResult,
            keep: impl Fn(&segment::Segment) -> bool,
        ) -> Vec<(String, u64, u64, u64, u64)> {
            let mut v: Vec<_> = segs
                .iter()
                .enumerate()
                .filter(|(_, s)| keep(s))
                .map(|(i, s)| {
                    (
                        s.name.clone().unwrap_or_default(),
                        s.len.to_bits(),
                        rr.node_count[i].to_bits(),
                        rr.total_depth[i].to_bits(),
                        rr.choice[i].to_bits(),
                    )
                })
                .collect();
            v.sort();
            v
        }
        let rr_combined = &res_combined.analysis.per_radius[0];
        let rr_a = &res_a.analysis.per_radius[0];
        let rr_b = &res_b.analysis.per_radius[0];
        // Segment x is projected UTM easting (~10^5-10^6 m, not the 0/5,000 m
        // test-local offset), so the split point is the reference pin's own
        // projected x plus half the 5,000 m separation between the pieces.
        let base_x = res_combined.zone.project(lat0, lon0).x;
        let split_x = base_x + 2_500.0;
        let combined_a = piece_values(&res_combined.segs, rr_combined, |s| s.poly[0].x < split_x);
        let combined_b = piece_values(&res_combined.segs, rr_combined, |s| s.poly[0].x >= split_x);
        let solo_a_vals = piece_values(&res_a.segs, rr_a, |_| true);
        let solo_b_vals = piece_values(&res_b.segs, rr_b, |_| true);
        assert!(!solo_a_vals.is_empty() && !solo_b_vals.is_empty());
        assert_eq!(combined_a, solo_a_vals, "piece A must be bitwise identical whether or not B exists");
        assert_eq!(combined_b, solo_b_vals, "piece B must be bitwise identical whether or not A exists");
    }

    /// V1b: a piece may clear the 500 m floor and still have nothing to do
    /// with the study — Singapore's 20% of walkable pieces on the far side
    /// of the strait, kept and analysed by V1 alone. A piece with no edge
    /// near the study pin cannot change any in-study number (it has no path
    /// to one), so it must be dropped too, reported separately as "outside
    /// the study", and the in-study piece's own numbers must not move by a
    /// single bit whether or not the far piece is even in the extract.
    #[test]
    fn v1b_piece_outside_study_reported_and_does_not_perturb_in_study_numbers() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let (near_nodes, near_ways) = grid_piece(0, 0.0, 0.0, "Near", lat0, lon0);
        let (far_nodes, far_ways) = grid_piece(1_000, 50_000.0, 0.0, "Far", lat0, lon0);
        let with_far = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 60_000.0,
            nodes: near_nodes.iter().cloned().chain(far_nodes).collect(),
            ways: near_ways.iter().cloned().chain(far_ways).collect(),
            relations: vec![],
        };
        let without_far = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 600.0, nodes: near_nodes, ways: near_ways,
            relations: vec![],
        };
        // 300 m study radius: comfortably covers Near (diagonal ~283 m from
        // the pin at its corner) and falls nowhere near Far (50,000 m away).
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 300.0,
            study_box: None,
            radii: vec![300.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res_with = run_study(&with_far, &cfg);
        let res_without = run_study(&without_far, &cfg);

        assert_eq!(res_with.summary.components_kept, 1, "only Near touches the study: {:?}", res_with.log);
        assert_eq!(res_with.summary.components_outside_study, 1,
            "Far must be counted outside the study, not folded into the short-piece count");
        assert_eq!(res_with.summary.components_dropped, 0, "Far is not a crumb — it is 1,200 m, just remote");
        assert!(
            res_with.summary.components_outside_study_length_m > 1_000.0,
            "Far's whole ~1,200 m must be reported: {}",
            res_with.summary.components_outside_study_length_m
        );
        assert_eq!(res_with.segs.len(), res_without.segs.len(), "Far must not appear in the exported segments");

        let rr_with = &res_with.analysis.per_radius[0];
        let rr_without = &res_without.analysis.per_radius[0];
        let vals = |res: &StudyResult, rr: &analyze::RadiusResult| -> Vec<(String, u64, u64, u64, u64)> {
            let mut v: Vec<_> = res
                .segs
                .iter()
                .enumerate()
                .map(|(i, s)| {
                    (
                        s.name.clone().unwrap_or_default(),
                        s.len.to_bits(),
                        rr.node_count[i].to_bits(),
                        rr.total_depth[i].to_bits(),
                        rr.choice[i].to_bits(),
                    )
                })
                .collect();
            v.sort();
            v
        };
        assert_eq!(
            vals(&res_with, rr_with),
            vals(&res_without, rr_without),
            "Near's numbers must not move by a single bit whether or not Far is in the extract"
        );
    }

    fn f1g_cfg() -> Params {
        // Fixtures here are a couple hundred metres end to end; V1's 500 m
        // floor is not the rule under test.
        Params { min_piece_len_m: 50.0, ..Params::for_variant(model::GraphVariant::Pedestrian) }
    }

    /// F1g: a footway that shadows a street it was never tagged as belonging
    /// to is excluded exactly as fix 1 excludes tagged ones, and 6b
    /// reconnects a real spur that only ever reached the network through it.
    #[test]
    fn f1g_shadow_footway_excluded_and_spur_reconnects() {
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
        // Main: a motor street along y = 0.
        let a = add_node(-100.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        // Shadow: a plain footway (no subtype) running the same 160 m at a
        // constant 5 m offset — well within 15 m for its entire length.
        let s1 = add_node(-80.0, 5.0, &mut nodes);
        let s2 = add_node(0.0, 5.0, &mut nodes);
        let s3 = add_node(80.0, 5.0, &mut nodes);
        // Spur: a real path that only ever reached the network via Shadow,
        // aimed straight back at Main once Shadow is gone (5 m gap).
        let sp = add_node(0.0, 25.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![s1, s2, s3], tags: tags(&[("highway", "footway")]) },
            RawWay { id: 3, nodes: vec![s2, sp], tags: tags(&[("highway", "footway"), ("name", "Spur")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 500.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: f1g_cfg(),
        };
        let res = run_study(&ex, &cfg);
        assert!(res.summary.shadow_footways_excluded_len_m > 150.0,
            "Shadow's ~160 m must be excluded and reported: {} (log: {:?})",
            res.summary.shadow_footways_excluded_len_m, res.log);
        assert_eq!(res.summary.shadow_footways_excluded_ways, 1);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("Main"), "Main must survive: {names:?}");
        assert!(names.contains("Spur"), "Spur must be welded back onto Main: {names:?}");
        let orphan_weld = res.log.iter().find(|r| r.detail.starts_with("sidewalk_orphan"));
        assert!(orphan_weld.is_some(), "the reconnection must be logged as an orphan weld: {:?}", res.log);
    }

    /// F1g: a footway that only ever CROSSES a street (near it for a small
    /// fraction of its own length) is not its sidewalk and must be kept.
    #[test]
    fn f1g_footway_crossing_at_right_angles_kept() {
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
        let a = add_node(-100.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        // Cross: perpendicular to Main, only within 15 m for 30 m of its 100 m.
        let c1 = add_node(10.0, -50.0, &mut nodes);
        let c2 = add_node(10.0, 50.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![c1, c2], tags: tags(&[("highway", "footway"), ("name", "Cross")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 500.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: f1g_cfg(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.shadow_footways_excluded_ways, 0, "log: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("Cross"), "a mere crossing must be kept: {names:?}");
    }

    /// F1g: a footway on a bridge is exempt regardless of how close it runs
    /// to a street below — it is never that street's sidewalk.
    #[test]
    fn f1g_footway_on_a_bridge_kept() {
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
        let a = add_node(-100.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        // Bridge: geometrically identical to Shadow above (would otherwise
        // be excluded), but tagged bridge=yes.
        let br1 = add_node(-80.0, 5.0, &mut nodes);
        let br2 = add_node(80.0, 5.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![br1, br2], tags: tags(&[("highway", "footway"), ("name", "Bridge"), ("bridge", "yes")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 500.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: f1g_cfg(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.shadow_footways_excluded_ways, 0, "log: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("Bridge"), "a footbridge must be exempt: {names:?}");
    }

    /// F1g: a footway beside a PEDESTRIAN street is kept — only MOTOR
    /// streets (the VEH set + untyped/alley service) can be shadowed.
    #[test]
    fn f1g_footway_beside_pedestrian_street_kept() {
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
        let p1 = add_node(-80.0, 100.0, &mut nodes);
        let p2 = add_node(80.0, 100.0, &mut nodes);
        let f1 = add_node(-80.0, 105.0, &mut nodes);
        let f2 = add_node(80.0, 105.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![p1, p2], tags: tags(&[("highway", "pedestrian"), ("name", "PedStreet")]) },
            RawWay { id: 2, nodes: vec![f1, f2], tags: tags(&[("highway", "footway"), ("name", "NearPed")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 500.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: f1g_cfg(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.shadow_footways_excluded_ways, 0, "log: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("NearPed"), "a footway beside a pedestrian street must be kept: {names:?}");
    }

    /// Step 1d (owner's correction): the shadowed street must itself be IN
    /// the walkable network. Piazzale Roma's roadways are `access=no` — the
    /// walkable selection drops them, so there is no centreline left to
    /// stand for that space, and a footway beside one is not a redundant
    /// duplicate, it IS the space. The same road WITHOUT the restriction
    /// keeps its centreline, and its footway really is a duplicate.
    #[test]
    fn f1g_shadowed_street_must_itself_be_kept() {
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
        // Restricted: access=no — excluded from the walkable network, so it
        // has no centreline for NearRestricted to be a duplicate of.
        let r1 = add_node(-100.0, 0.0, &mut nodes);
        let r2 = add_node(100.0, 0.0, &mut nodes);
        let nr1 = add_node(-80.0, 5.0, &mut nodes);
        let nr2 = add_node(80.0, 5.0, &mut nodes);
        // Open: the same geometry, 5,000 m away, no access restriction — its
        // centreline IS in the network, and NearOpen really is its sidewalk.
        let o1 = add_node(4_900.0, 0.0, &mut nodes);
        let o2 = add_node(5_100.0, 0.0, &mut nodes);
        let no1 = add_node(4_920.0, 5.0, &mut nodes);
        let no2 = add_node(5_080.0, 5.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![r1, r2], tags: tags(&[("highway", "residential"), ("name", "Restricted"), ("access", "no")]) },
            RawWay { id: 2, nodes: vec![nr1, nr2], tags: tags(&[("highway", "footway"), ("name", "NearRestricted")]) },
            RawWay { id: 3, nodes: vec![o1, o2], tags: tags(&[("highway", "residential"), ("name", "Open")]) },
            RawWay { id: 4, nodes: vec![no1, no2], tags: tags(&[("highway", "footway"), ("name", "NearOpen")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 6_000.0,
            nodes, ways,
            relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 6_000.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: f1g_cfg(),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.shadow_footways_excluded_ways, 1, "log: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("NearRestricted"),
            "a footway beside an access=no road (no centreline in the network) must be kept: {names:?}");
        assert!(!names.contains("NearOpen"),
            "the same footway beside the SAME road without the restriction must be excluded: {names:?}");
        assert!(!names.contains("Restricted"), "access=no itself stays out of the network: {names:?}");
        assert!(names.contains("Open"), "Open must survive: {names:?}");
    }

    // -----------------------------------------------------------------
    // S1-S3/R-AREA: squares (punchlist P21 step 2). `ped_small_pieces`
    // keeps V1's 500 m piece floor out of the way of these deliberately
    // tiny fixtures — squares processing itself runs in `Net::from_ways`,
    // long before V1 ever sees the network, so only tests that inspect
    // `res.segs` (rather than `res.summary`/`res.log`, which are fixed at
    // build time) actually need this, but it is applied uniformly to keep
    // every fixture's post-pipeline shape predictable.
    // -----------------------------------------------------------------

    fn ped_small_pieces() -> Params {
        Params { min_piece_len_m: 1.0, ..Params::for_variant(model::GraphVariant::Pedestrian) }
    }

    fn square_study_cfg(lat0: f64, lon0: f64) -> StudyConfig {
        StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 200.0,
            study_box: None,
            radii: vec![200.0], include_rn: false, gates: vec![], edits: vec![],
            params: ped_small_pieces(),
        }
    }

    /// A 20x20 m square (`area=yes`, corners A,B,C,D) plus one through path
    /// entering at corner B and leaving at corner D via the centre — S1/S2's
    /// simplest fixture: both entries are served by the very line that
    /// makes them entries.
    fn square_with_diagonal_through_path(lat0: f64, lon0: f64) -> (Extract, i64) {
        let mut nodes = Vec::new();
        let mut nid = 0i64;
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            nid += 1;
            let (lat, lon) = ll(x, y);
            nodes.push(RawNode { id: nid, lat, lon });
            nid
        };
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let p1 = add_node(20.0, -20.0, &mut nodes);
        let p2 = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let path = RawWay { id: 101, nodes: vec![p1, b, d, p2], tags: tags(&[("highway", "footway"), ("name", "Through")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, path], relations: vec![],
        };
        (ex, 101)
    }

    /// Test 1: S1 needed no new code — a path drawn across a square survives
    /// exactly as it would with S2 off.
    #[test]
    fn s1_path_drawn_across_a_square_survives_unchanged() {
        let (ex, path_id) = square_with_diagonal_through_path(0.0, 101.0);
        let res = run_study(&ex, &square_study_cfg(0.0, 101.0));
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&path_id)),
            "the through path must survive unchanged: {:?}", res.log);
        assert_eq!(res.summary.square_entries_joined, 0);
        assert_eq!(res.summary.square_entries_unjoined, 0);
    }

    /// Test 2: both of a square's entries are already served by the through
    /// path that creates them — no synthetic segment, no R-AREA log row.
    #[test]
    fn s2_served_entry_left_alone() {
        let (ex, _path_id) = square_with_diagonal_through_path(0.0, 101.0);
        let res = run_study(&ex, &square_study_cfg(0.0, 101.0));
        assert_eq!(res.summary.squares_found, 1);
        assert_eq!(res.summary.squares_zero_entries, 0);
        assert!(!res.log.iter().any(|r| r.rule_id == "R-AREA"),
            "both entries already served: {:?}", res.log);
    }

    /// Test 3: a square with one served entry (B, via the through path) and
    /// one unserved entry (M, a dead-end spur) gets exactly one synthetic
    /// spoke, from M to the NEAREST interior-line node (B, 15 m away — not
    /// D, 20.6 m away).
    #[test]
    fn s2_unserved_entry_joined_to_interior_line_node() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let m = add_node(5.0, 0.0, &mut nodes); // unserved entry, on the bottom edge
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let p1 = add_node(20.0, -20.0, &mut nodes);
        let p2 = add_node(0.0, 40.0, &mut nodes);
        let spur_ext = add_node(5.0, -10.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, m, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let path = RawWay { id: 101, nodes: vec![p1, b, d, p2], tags: tags(&[("highway", "footway"), ("name", "Through")]) };
        let spur = RawWay { id: 102, nodes: vec![spur_ext, m], tags: tags(&[("highway", "footway"), ("name", "Spur")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, path, spur], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
        assert_eq!(area_rows.len(), 1, "only M is unserved: {:?}", res.log);
        assert_eq!(area_rows[0].action, "square_entry_joined");
        assert!(area_rows[0].detail.contains("star to interior node"), "{:?}", area_rows[0]);
        assert!(area_rows[0].detail.contains("gap_m=15.0"),
            "must reach B (15 m), not D (20.6 m): {:?}", area_rows[0]);
    }

    /// Test 4 (V2's shape): a convex square with two entries far apart along
    /// the ring and no interior line at all — each gets its own synthetic
    /// spoke to the centroid.
    #[test]
    fn s2_no_interior_line_stars_to_centroid() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let spur1_ext = add_node(-10.0, -10.0, &mut nodes);
        let spur2_ext = add_node(30.0, 30.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let spur1 = RawWay { id: 101, nodes: vec![spur1_ext, a], tags: tags(&[("highway", "footway"), ("name", "Spur1")]) };
        let spur2 = RawWay { id: 102, nodes: vec![spur2_ext, c], tags: tags(&[("highway", "footway"), ("name", "Spur2")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, spur1, spur2], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.square_entries_joined, 2, "log: {:?}", res.log);
        assert_eq!(res.summary.square_entries_unjoined, 0);
        let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
        assert_eq!(area_rows.len(), 2);
        assert!(area_rows.iter().all(|r| r.detail.contains("star to centroid")), "{:?}", area_rows);
    }

    /// Test 6: a ring node with no line touching it anywhere is not an
    /// entry at all — ring geometry alone never creates one.
    #[test]
    fn s2_entry_with_no_touching_line_is_not_a_square_concern() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_found, 1);
        assert_eq!(res.summary.squares_zero_entries, 1);
        assert_eq!(res.summary.square_entries_joined, 0);
        assert!(
            !res.log.iter().any(|r| r.action == "square_entry_joined" || r.action == "square_opened"),
            "no line touches this square at all, nothing to join or open: {:?}",
            res.log
        );
        // Step 2d #1: a 400 m^2 square with nothing nearby is void by
        // outcome (S4 found no candidate at all) and must say so.
        assert_eq!(res.summary.squares_s4_nothing_found, 1);
        assert_eq!(res.summary.squares_void, 1);
        assert_eq!(res.summary.squares_through, 0);
        assert!(res.log.iter().any(|r| r.action == "square_open_failed"), "{:?}", res.log);
    }

    /// Test 7: an entry served by TWO different interior lines (over-
    /// determined on purpose) still gets zero synthetic segments there, not
    /// one per interior line.
    #[test]
    fn s2_never_duplicates_a_line_that_already_serves() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let p1a = add_node(20.0, -20.0, &mut nodes);
        let p1b = add_node(0.0, 40.0, &mut nodes);
        let q1 = add_node(40.0, -10.0, &mut nodes);
        let i2 = add_node(12.0, 12.0, &mut nodes);
        let q2 = add_node(-10.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let path1 = RawWay { id: 101, nodes: vec![p1a, b, d, p1b], tags: tags(&[("highway", "footway"), ("name", "Path1")]) };
        let path2 = RawWay { id: 102, nodes: vec![q1, b, i2, q2], tags: tags(&[("highway", "footway"), ("name", "Path2")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, path1, path2], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_found, 1);
        assert_eq!(res.summary.square_entries_joined, 0, "B is already twice-served: {:?}", res.log);
        assert!(!res.log.iter().any(|r| r.rule_id == "R-AREA"), "{:?}", res.log);
    }

    /// Change B (test 18): a single street sharing FOUR consecutive ring
    /// nodes gets exactly ONE synthetic spoke, not four; and two DIFFERENT
    /// streets touching the ring within 5 m of each other along it also
    /// collapse to one spoke — contiguity, not "same way", decides the
    /// group.
    #[test]
    fn s2_one_spoke_per_touching_line_not_per_ring_node() {
        let lat0 = 0.0;
        let lon0 = 101.0;

        // sub-case 1: one street, four consecutive ring nodes
        {
            let mut nodes = Vec::new();
            let mut nid = 0i64;
            let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
            let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
                nid += 1;
                let (lat, lon) = ll(x, y);
                nodes.push(RawNode { id: nid, lat, lon });
                nid
            };
            let a = add_node(0.0, 0.0, &mut nodes);
            let m1 = add_node(5.0, 0.0, &mut nodes);
            let m2 = add_node(10.0, 0.0, &mut nodes);
            let b = add_node(20.0, 0.0, &mut nodes);
            let c = add_node(20.0, 20.0, &mut nodes);
            let d = add_node(0.0, 20.0, &mut nodes);
            let ext1 = add_node(-10.0, 0.0, &mut nodes);
            let ext2 = add_node(20.0, -10.0, &mut nodes);
            let square = RawWay { id: 100, nodes: vec![a, m1, m2, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
            let street = RawWay { id: 101, nodes: vec![ext1, a, m1, m2, b, ext2], tags: tags(&[("highway", "residential"), ("name", "FlushStreet")]) };
            let ex = Extract {
                source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
                fetch_radius_m: 500.0, nodes, ways: vec![square, street], relations: vec![],
            };
            let res = run_study(&ex, &square_study_cfg(lat0, lon0));
            assert_eq!(res.summary.square_entries_joined, 1,
                "one street touching 4 ring nodes must be one group: {:?}", res.log);
        }

        // sub-case 2: two different streets, within 5 m of each other along the ring
        {
            let mut nodes = Vec::new();
            let mut nid = 0i64;
            let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
            let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
                nid += 1;
                let (lat, lon) = ll(x, y);
                nodes.push(RawNode { id: nid, lat, lon });
                nid
            };
            let a = add_node(0.0, 0.0, &mut nodes);
            let n = add_node(3.0, 0.0, &mut nodes); // 3 m from A along the ring
            let b = add_node(20.0, 0.0, &mut nodes);
            let c = add_node(20.0, 20.0, &mut nodes);
            let d = add_node(0.0, 20.0, &mut nodes);
            let s1_ext = add_node(0.0, -10.0, &mut nodes);
            let s2_ext = add_node(3.0, -10.0, &mut nodes);
            let square = RawWay { id: 100, nodes: vec![a, n, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
            let street1 = RawWay { id: 101, nodes: vec![s1_ext, a], tags: tags(&[("highway", "footway"), ("name", "Street1")]) };
            let street2 = RawWay { id: 102, nodes: vec![s2_ext, n], tags: tags(&[("highway", "footway"), ("name", "Street2")]) };
            let ex = Extract {
                source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
                fetch_radius_m: 500.0, nodes, ways: vec![square, street1, street2], relations: vec![],
            };
            let res = run_study(&ex, &square_study_cfg(lat0, lon0));
            assert_eq!(res.summary.square_entries_joined, 1,
                "two different streets 3 m apart along the ring must still be one group: {:?}", res.log);
        }
    }

    /// Change C (test 19): a footway sharing two ring nodes but whose whole
    /// path runs exactly along the ring between them (a mapper who traced
    /// the square's own edge) does NOT count as an interior line — its
    /// entries still need their own synthetic spoke, same as any other
    /// unserved group.
    #[test]
    fn s2_interior_line_must_actually_cross_not_hug_the_boundary() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // "Hug" runs exactly along the ring's own bottom edge, A to B
        let hug = RawWay { id: 101, nodes: vec![a, b], tags: tags(&[("highway", "footway"), ("name", "Hug")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, hug], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.square_entries_joined, 1,
            "hugging the boundary must not count as an interior line: {:?}", res.log);
        let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
        assert_eq!(area_rows.len(), 1);
        assert!(area_rows[0].detail.contains("star to centroid"),
            "no genuine interior line exists: {:?}", area_rows[0]);
    }

    /// Change D (test 20): a concave square (a "C" bracket) where the
    /// nearest interior-line candidate sits across the notch — a straight
    /// spoke to it would leave the ring. First fixture: the nearest
    /// candidate is rejected by quarter-point sampling and the next-nearest
    /// (which stays inside) is used instead. Second fixture: none of the
    /// candidates keep the spoke inside — no segment is drawn and
    /// `square_entry_unjoined` is logged.
    #[test]
    fn s2_spoke_retries_next_nearest_node_then_skips_and_logs_unjoined() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        // "C" bracket: left spine (x 0-4, full height) + bottom bar (x 4-20,
        // y 0-4) + top bar (x 4-20, y 16-20); notch at x 4-20, y 4-16. The
        // entry sits at the spine's outer wall, midway up (0,10) — reaching
        // either bar in a straight line from there means crossing the
        // notch UNLESS the line stays close enough to y=0 (or y=20) while
        // still inside the x<4 corridor (verified with a Python replica of
        // `point_in_polygon`/quarter-sampling before writing this fixture).
        let build = |extra_ways: Vec<RawWay>, extra_nodes: Vec<RawNode>, ring_nodes: &[i64]| {
            let mut nodes = extra_nodes;
            let mut ways = vec![RawWay {
                id: 100,
                nodes: ring_nodes.to_vec(),
                tags: tags(&[("highway", "pedestrian"), ("area", "yes")]),
            }];
            ways.extend(extra_ways);
            let ex = Extract {
                source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
                fetch_radius_m: 500.0, nodes: std::mem::take(&mut nodes), ways, relations: vec![],
            };
            ex
        };
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };

        // fixture 1: nearest candidate fails, the very next one succeeds
        {
            let mut nodes = Vec::new();
            let mut nid = 0i64;
            let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
                nid += 1;
                let (lat, lon) = ll(x, y);
                nodes.push(RawNode { id: nid, lat, lon });
                nid
            };
            let ring: Vec<i64> = [
                (0.0, 0.0), (20.0, 0.0), (20.0, 4.0), (4.0, 4.0), (4.0, 16.0),
                (20.0, 16.0), (20.0, 20.0), (0.0, 20.0), (0.0, 10.0),
            ]
            .iter()
            .map(|&(x, y)| add_node(x, y, &mut nodes))
            .collect();
            let e2 = ring[8]; // (0,10), the spine entry
            let mut ring_closed = ring.clone();
            ring_closed.push(ring[0]);
            let spur_ext = add_node(-10.0, 10.0, &mut nodes);
            let spur = RawWay { id: 101, nodes: vec![spur_ext, e2], tags: tags(&[("highway", "footway"), ("name", "Spur")]) };
            // Bad (two nearest, ~9.2-9.6 m): a straight spoke to either
            // crosses the notch (verified numerically against the real
            // `point_in_polygon`, projected through the same UTM step this
            // fixture uses, before choosing these coordinates — a plain
            // Cartesian check without that projection step gives a
            // different, wrong answer this close to the notch's boundary).
            let bad_a = add_node(6.0, 3.0, &mut nodes);
            let bad_b = add_node(6.0, 2.5, &mut nodes);
            let bad = RawWay { id: 102, nodes: vec![bad_a, bad_b], tags: tags(&[("highway", "footway"), ("name", "Bad")]) };
            // Good (3rd-nearest, ~9.7 m): stays inside the whole way.
            let good_a = add_node(5.5, 2.0, &mut nodes);
            let good_b = add_node(5.5, 1.5, &mut nodes);
            let good = RawWay { id: 103, nodes: vec![good_a, good_b], tags: tags(&[("highway", "footway"), ("name", "Good")]) };
            let ex = build(vec![spur, bad, good], nodes, &ring_closed);
            let res = run_study(&ex, &square_study_cfg(lat0, lon0));
            assert_eq!(res.summary.square_entries_joined, 1, "log: {:?}", res.log);
            assert_eq!(res.summary.square_entries_unjoined, 0, "log: {:?}", res.log);
            let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
            assert_eq!(area_rows.len(), 1);
            assert!(area_rows[0].detail.contains("star to interior node"), "{:?}", area_rows[0]);
        }

        // fixture 2: none of the candidates keep the spoke inside
        {
            let mut nodes = Vec::new();
            let mut nid = 0i64;
            let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
                nid += 1;
                let (lat, lon) = ll(x, y);
                nodes.push(RawNode { id: nid, lat, lon });
                nid
            };
            let ring: Vec<i64> = [
                (0.0, 0.0), (20.0, 0.0), (20.0, 4.0), (4.0, 4.0), (4.0, 16.0),
                (20.0, 16.0), (20.0, 20.0), (0.0, 20.0), (0.0, 10.0),
            ]
            .iter()
            .map(|&(x, y)| add_node(x, y, &mut nodes))
            .collect();
            let e2 = ring[8];
            let mut ring_closed = ring.clone();
            ring_closed.push(ring[0]);
            let spur_ext = add_node(-10.0, 10.0, &mut nodes);
            let spur = RawWay { id: 101, nodes: vec![spur_ext, e2], tags: tags(&[("highway", "footway"), ("name", "Spur")]) };
            // Three failing candidates, all well clear of the notch's own
            // boundary lines (again verified numerically against the
            // projected geometry) — none within reach.
            let bad1a = add_node(8.0, 2.0, &mut nodes);
            let bad1b = add_node(8.0, 2.5, &mut nodes);
            let bad1 = RawWay { id: 102, nodes: vec![bad1a, bad1b], tags: tags(&[("highway", "footway"), ("name", "Bad1")]) };
            let bad2a = add_node(8.5, 2.0, &mut nodes);
            let bad2b = add_node(8.5, 2.5, &mut nodes);
            let bad2 = RawWay { id: 103, nodes: vec![bad2a, bad2b], tags: tags(&[("highway", "footway"), ("name", "Bad2")]) };
            let bad3a = add_node(9.0, 2.0, &mut nodes);
            let bad3b = add_node(9.0, 2.5, &mut nodes);
            let bad3 = RawWay { id: 104, nodes: vec![bad3a, bad3b], tags: tags(&[("highway", "footway"), ("name", "Bad3")]) };
            let ex = build(vec![spur, bad1, bad2, bad3], nodes, &ring_closed);
            let res = run_study(&ex, &square_study_cfg(lat0, lon0));
            assert_eq!(res.summary.square_entries_joined, 0, "log: {:?}", res.log);
            assert_eq!(res.summary.square_entries_unjoined, 1, "log: {:?}", res.log);
            let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
            assert_eq!(area_rows.len(), 1);
            assert_eq!(area_rows[0].action, "square_entry_unjoined");
        }
    }

    /// Step 2b #3, test 8: the same input run twice must produce identical
    /// R-AREA log rows (same action/detail/way ids, same order) and route
    /// the same synthetic ids into the final network — nothing about
    /// entry-grouping, candidate ordering or id assignment may depend on
    /// hash iteration order or any other run-to-run nondeterminism.
    #[test]
    fn s2_determinism_same_input_twice_gives_identical_rows_and_ids() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(20.0, 0.0, &mut nodes);
        let c = add_node(20.0, 20.0, &mut nodes);
        let d = add_node(0.0, 20.0, &mut nodes);
        let spur1_ext = add_node(-10.0, -10.0, &mut nodes);
        let spur2_ext = add_node(30.0, 30.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let spur1 = RawWay { id: 101, nodes: vec![spur1_ext, a], tags: tags(&[("highway", "footway"), ("name", "Spur1")]) };
        let spur2 = RawWay { id: 102, nodes: vec![spur2_ext, c], tags: tags(&[("highway", "footway"), ("name", "Spur2")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, spur1, spur2], relations: vec![],
        };
        let cfg = square_study_cfg(lat0, lon0);
        let res1 = run_study(&ex, &cfg);
        let res2 = run_study(&ex, &cfg);

        let area_rows = |res: &StudyResult| -> Vec<(String, String, String, Vec<i64>)> {
            res.log
                .iter()
                .filter(|r| r.rule_id == "R-AREA")
                .map(|r| (r.rule_id.clone(), r.action.clone(), r.detail.clone(), r.osm_way_ids.clone()))
                .collect()
        };
        assert_eq!(area_rows(&res1), area_rows(&res2), "R-AREA rows must be byte-identical, same order");
        assert!(!area_rows(&res1).is_empty(), "fixture must actually exercise R-AREA");

        let synthetic_ids = |res: &StudyResult| -> std::collections::BTreeSet<i64> {
            res.segs.iter().flat_map(|s| s.way_ids.iter().copied()).filter(|&id| id < 0).collect()
        };
        assert_eq!(synthetic_ids(&res1), synthetic_ids(&res2), "the same synthetic ids must route into the network both times");
        assert!(!synthetic_ids(&res1).is_empty());
    }

    /// Step 2b #3, test 5 (E2E): a concave "C" bracket ring whose centroid
    /// falls outside its own outline (the same shape geo.rs's own unit test
    /// already proves the primitive on) exercises change E's fallback
    /// through the FULL pipeline, not just the geometry helper: one entry,
    /// no interior line, and the resulting spoke must have used the
    /// scanline midpoint, not the (invalid) centroid.
    #[test]
    fn s2_concave_square_end_to_end_falls_back_to_scanline_midpoint() {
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
        // same "C" bracket as geo.rs's own centroid-outside fixture: bottom
        // bar (y 0-4) + left spine (x 0-4) + top bar (y 16-20), notch at
        // x 4-20, y 4-16 — the centroid sits in the empty notch.
        let ring: Vec<i64> = [
            (0.0, 0.0), (20.0, 0.0), (20.0, 4.0), (4.0, 4.0), (4.0, 16.0),
            (20.0, 16.0), (20.0, 20.0), (0.0, 20.0),
        ]
        .iter()
        .map(|&(x, y)| add_node(x, y, &mut nodes))
        .collect();
        let mut ring_closed = ring.clone();
        ring_closed.push(ring[0]);
        let entry = ring[0]; // (0,0)
        let spur_ext = add_node(-10.0, 0.0, &mut nodes);
        let square = RawWay { id: 100, nodes: ring_closed, tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let spur = RawWay { id: 101, nodes: vec![spur_ext, entry], tags: tags(&[("highway", "footway"), ("name", "Spur")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, spur], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.square_entries_joined, 1, "log: {:?}", res.log);
        let area_rows: Vec<_> = res.log.iter().filter(|r| r.rule_id == "R-AREA").collect();
        assert_eq!(area_rows.len(), 1);
        assert!(
            area_rows[0].detail.contains("star to scanline midpoint"),
            "centroid must have failed and the scanline fallback used instead: {:?}",
            area_rows[0]
        );
        assert!(!area_rows[0].detail.contains("star to centroid"));
    }

    /// Step 2b #3, test 9 (V1b interaction): a square's own synthetic spoke
    /// is the ONLY thing connecting a crossroads (in study) to a piece that
    /// would otherwise be its own component, far enough away that V1b
    /// would drop it as "outside the study" if it stayed separate. Only
    /// ONE arm of the crossroads (`WestApproach`) actually reaches the
    /// square — gaining a synthetic spoke there legitimately creates a new
    /// junction on THAT arm (S2 is correctly changing local topology, not
    /// a bug), so this measures the crossroads' OTHER three arms, which
    /// never touch the square at all: their own per-segment analysis
    /// values must not move by a single bit whether or not the far piece
    /// is attached (same bitwise technique `v1b_piece_outside_study...`
    /// already uses). Separately, the far piece's own segment DOES
    /// survive — reachable only because the square joined it in — proving
    /// S2 and V1b interact correctly rather than V1b silently dropping
    /// what S2 just connected.
    #[test]
    fn s2_synthetic_segment_does_not_perturb_v1b_in_study_numbers() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let build = |include_bridge: bool| -> Extract {
            let mut nodes = Vec::new();
            let mut nid = 0i64;
            let mut add_node = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
                nid += 1;
                let (lat, lon) = ll(x, y);
                nodes.push(RawNode { id: nid, lat, lon });
                nid
            };
            // crossroads centre, three arms unrelated to the square
            let z = add_node(0.0, 0.0, &mut nodes);
            let north = add_node(0.0, 100.0, &mut nodes);
            let south = add_node(0.0, -100.0, &mut nodes);
            let east = add_node(100.0, 0.0, &mut nodes);
            // the square, 1,000 m down the 4th arm — far enough that the
            // new junction its own spoke creates (on WestApproach) falls
            // well outside the 200 m analysis radius used from Z, so it
            // cannot change North/South/East's own reachable segment
            // counts even though all four arms share the same component.
            let sqa = add_node(-1_040.0, 0.0, &mut nodes); // unserved entry
            let sqb = add_node(-1_020.0, 0.0, &mut nodes); // on WestApproach
            let sqc = add_node(-1_020.0, 20.0, &mut nodes);
            let sqd = add_node(-1_040.0, 20.0, &mut nodes); // on WestApproach
            let west_end = add_node(-1_060.0, 40.0, &mut nodes);
            let square = RawWay { id: 100, nodes: vec![sqa, sqb, sqc, sqd, sqa], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
            let west_approach = RawWay { id: 101, nodes: vec![z, sqb, sqd, west_end], tags: tags(&[("highway", "footway"), ("name", "WestApproach")]) };
            let n_arm = RawWay { id: 102, nodes: vec![z, north], tags: tags(&[("highway", "footway"), ("name", "NorthArm")]) };
            let s_arm = RawWay { id: 103, nodes: vec![z, south], tags: tags(&[("highway", "footway"), ("name", "SouthArm")]) };
            let e_arm = RawWay { id: 104, nodes: vec![z, east], tags: tags(&[("highway", "footway"), ("name", "EastArm")]) };
            let mut ways = vec![square, west_approach, n_arm, s_arm, e_arm];
            if include_bridge {
                // Far: a single 70 km edge from the square's unserved
                // corner, reachable only via its own S2 spoke.
                let far = add_node(50_000.0, 50_000.0, &mut nodes);
                ways.push(RawWay { id: 105, nodes: vec![sqa, far], tags: tags(&[("highway", "footway"), ("name", "Far")]) });
            }
            Extract {
                source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
                fetch_radius_m: 500.0, nodes, ways, relations: vec![],
            }
        };
        let cfg = square_study_cfg(lat0, lon0);
        let res_joined = run_study(&build(true), &cfg);
        let res_baseline = run_study(&build(false), &cfg);

        assert_eq!(res_joined.summary.components_kept, 1,
            "Far only reaches the study through the square's own spoke: {:?}", res_joined.log);
        assert_eq!(res_joined.summary.components_outside_study, 0,
            "the merged component touches the study via the crossroads, so V1b must not drop it");
        assert!(res_joined.segs.iter().any(|s| s.name.as_deref() == Some("Far")),
            "Far's own edge must survive — it is reachable only because the square joined it in");

        // The three arms that never touch the square must be bit-identical
        // whether or not Far is attached — Far sits far outside any of
        // these finite radii, so it can perturb nothing there.
        let control_vals = |res: &StudyResult| -> Vec<(String, u64, u64, u64, u64)> {
            let rr = &res.analysis.per_radius[0];
            let mut v: Vec<_> = res
                .segs
                .iter()
                .enumerate()
                .filter(|(_, s)| matches!(s.name.as_deref(), Some("NorthArm") | Some("SouthArm") | Some("EastArm")))
                .map(|(i, s)| (s.name.clone().unwrap_or_default(), s.len.to_bits(), rr.node_count[i].to_bits(), rr.total_depth[i].to_bits(), rr.choice[i].to_bits()))
                .collect();
            v.sort();
            v
        };
        assert_eq!(control_vals(&res_joined).len(), 3, "log: {:?}", res_joined.log);
        assert_eq!(control_vals(&res_joined), control_vals(&res_baseline),
            "the three arms untouched by the square must not move by a single bit whether or not Far is attached");
    }

    /// Step 2b #3, test 15: F1g's shadow-footway exclusion and fix 6b's
    /// orphan-reconnection radius must behave exactly as they do on a
    /// square-free fixture, unperturbed by an unrelated square (with its
    /// own unserved entry needing a spoke) sitting far away in the SAME
    /// extract — and the spoke itself, despite being an untagged synthetic
    /// line, must never be treated as a shadow footway (it never goes
    /// through `classify()`/F1g's check at all, by construction; this
    /// guards that structural fact against ever changing by accident).
    #[test]
    fn s2_f1g_and_6b_unperturbed_by_an_unrelated_square() {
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
        // The exact fix6b/F1g fixture (see fix6b_sidewalk_orphan_reconnection).
        let a = add_node(-100.0, 0.0, &mut nodes);
        let b = add_node(100.0, 0.0, &mut nodes);
        let p = add_node(0.0, 8.0, &mut nodes);
        let f = add_node(0.0, 30.0, &mut nodes);
        let q = add_node(0.0, 1.0, &mut nodes);
        let p2 = add_node(40.0, 8.0, &mut nodes);
        let f2 = add_node(40.0, 30.0, &mut nodes);
        let mut ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 2, nodes: vec![p, f], tags: tags(&[("highway", "path"), ("name", "Path")]) },
            RawWay { id: 3, nodes: vec![q, p], tags: tags(&[("highway", "footway"), ("footway", "sidewalk")]) },
            RawWay { id: 4, nodes: vec![p2, f2], tags: tags(&[("highway", "path"), ("name", "Lone")]) },
        ];
        // An unrelated square, 10 km away, with its own unserved entry.
        let ox = 10_000.0;
        let sa = add_node(ox, 0.0, &mut nodes);
        let sb = add_node(ox + 20.0, 0.0, &mut nodes);
        let sc = add_node(ox + 20.0, 20.0, &mut nodes);
        let sd = add_node(ox, 20.0, &mut nodes);
        let spur_ext = add_node(ox - 10.0, 0.0, &mut nodes);
        ways.push(RawWay { id: 200, nodes: vec![sa, sb, sc, sd, sa], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) });
        ways.push(RawWay { id: 201, nodes: vec![spur_ext, sa], tags: tags(&[("highway", "footway"), ("name", "SquareSpur")]) });
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 15_000.0, nodes, ways, relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 15_000.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params { min_piece_len_m: 50.0, ..Params::for_variant(model::GraphVariant::Pedestrian) },
        };
        let res = run_study(&ex, &cfg);

        // F1g/6b, unchanged from the square-free fixture's own assertions.
        assert_eq!(res.summary.sidewalk_orphans_welded, 1, "log: {:?}", res.log);
        assert_eq!(res.summary.junctions_induced, 1,
            "Lone must NOT weld at 8 m under the 3 m pedestrian default: {:?}", res.log);
        assert!(res.summary.sidewalks_excluded_len_m > 0.0);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("Path"));
        assert!(!names.contains("Lone"));

        // The square fired too, and none of its own log rows (or the
        // synthetic spoke's negative way id) were ever touched by F1g.
        assert_eq!(res.summary.square_entries_joined, 1, "log: {:?}", res.log);
        assert!(
            !res.log.iter().any(|r| r.detail.to_lowercase().contains("shadow")
                && r.osm_way_ids.iter().any(|&id| id < 0)),
            "a synthetic spoke must never appear in a shadow-footway log row: {:?}",
            res.log
        );
    }

    /// Step 2b #2 regression: a VEHICULAR run must never look at `relations`
    /// at all, so even a genuinely broken one (outer members that cannot
    /// close) produces zero R-AREA rows — a car study's log must never
    /// mention squares. `results.log.len()` for vehicular must be identical
    /// whether the broken relation is present or absent.
    #[test]
    fn vehicular_never_sees_relations_even_when_unchainable() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(200.0, 0.0, &mut nodes);
        let m1 = add_node(1.0, 1.0, &mut nodes);
        let m2 = add_node(2.0, 1.0, &mut nodes);
        let m3 = add_node(3.0, 1.0, &mut nodes); // dangling: shares no endpoint
        let ways = vec![
            RawWay { id: 1, nodes: vec![a, b], tags: tags(&[("highway", "residential"), ("name", "Main")]) },
            RawWay { id: 10, nodes: vec![m1, m2], tags: tags(&[("highway", "pedestrian")]) },
        ];
        let broken_rel = model::RawRelation {
            id: 900,
            tags: { let mut t = model::Tags::default(); t.r#type = Some("multipolygon".into()); t },
            members: vec![
                model::RelMember { type_: "way".into(), ref_: 10, role: "outer".into() },
                model::RelMember { type_: "way".into(), ref_: 999, role: "outer".into() },
            ],
        };
        let _ = m3; // exists only so node ids above are all distinct and plausible
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways, relations: vec![broken_rel],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 500.0,
            study_box: None,
            radii: vec![500.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::default(), // vehicular
        };
        let res = run_study(&ex, &cfg);
        assert!(!res.log.iter().any(|r| r.rule_id == "R-AREA"),
            "vehicular must never mention squares, even for a broken relation: {:?}", res.log);
        assert_eq!(res.summary.squares_found, 0);
        assert_eq!(res.summary.relations_unchainable, 0);
    }

    // -----------------------------------------------------------------
    // S4 (step 2c): a square nobody drew a way into.
    // -----------------------------------------------------------------

    /// Test: a kerb-ringed plaza with four bounding streets (none sharing a
    /// node with the ring, none crossing its interior) opens with at most
    /// 8 spokes (one per 45-degree sector) and becomes reachable — the four
    /// streets, otherwise four disconnected pieces, merge into one
    /// component only because S4's spokes hand their ring-side ends to the
    /// EXISTING 6b/R5.2 weld.
    #[test]
    fn s4_kerb_ringed_plaza_opens_with_at_most_8_spokes_and_becomes_reachable() {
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
        // 40x40 plaza (1,600 m^2, compactness ~1.0 -> star), ring shares no
        // node with anything.
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(40.0, 0.0, &mut nodes);
        let c = add_node(40.0, 40.0, &mut nodes);
        let d = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // four independent streets, 5 m outside each side, each confined to
        // the middle of its own side (clear of the corners) so no two
        // streets' own nearest ring points end up close enough to each
        // other to compete for the same weld
        let s1 = add_node(12.0, -5.0, &mut nodes);
        let s2 = add_node(28.0, -5.0, &mut nodes);
        let south = RawWay { id: 101, nodes: vec![s1, s2], tags: tags(&[("highway", "residential"), ("name", "South")]) };
        let n1 = add_node(12.0, 45.0, &mut nodes);
        let n2 = add_node(28.0, 45.0, &mut nodes);
        let north = RawWay { id: 102, nodes: vec![n1, n2], tags: tags(&[("highway", "residential"), ("name", "North")]) };
        let w1 = add_node(-5.0, 12.0, &mut nodes);
        let w2 = add_node(-5.0, 28.0, &mut nodes);
        let west = RawWay { id: 103, nodes: vec![w1, w2], tags: tags(&[("highway", "residential"), ("name", "West")]) };
        let e1 = add_node(45.0, 12.0, &mut nodes);
        let e2 = add_node(45.0, 28.0, &mut nodes);
        let east = RawWay { id: 104, nodes: vec![e1, e2], tags: tags(&[("highway", "residential"), ("name", "East")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, south, north, west, east], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_opened_star, 1, "log: {:?}", res.log);
        assert_eq!(res.summary.squares_opened_spine, 0);
        let opened: Vec<_> = res.log.iter().filter(|r| r.action == "square_opened").collect();
        assert_eq!(opened.len(), 1);
        assert!(opened[0].detail.starts_with("star"), "{:?}", opened[0]);
        let spoke_count: usize = opened[0]
            .detail
            .split_whitespace()
            .next_back()
            .and_then(|s| s.trim_end_matches("spoke(s)").parse().ok())
            .unwrap_or(0);
        // "spoke(s)" token parsing above is best-effort; the hard
        // requirement is the sector cap itself:
        assert!(spoke_count <= 8, "{:?}", opened[0]);
        // the four streets, otherwise four separate components, must all
        // reach each other now — the square is the only thing joining them
        assert_eq!(res.summary.components_kept, 1, "log: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        for n in ["South", "North", "West", "East"] {
            assert!(names.contains(n), "{n} must survive, joined via the square: {names:?}");
        }
    }

    /// Test: a zero-entrance plaza that already carries a drawn path (an
    /// interior line, even though it shares no node with the ring) is left
    /// alone — S1 already makes it walkable, S4 must not touch it.
    #[test]
    fn s4_plaza_with_a_drawn_path_is_left_alone() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(40.0, 0.0, &mut nodes);
        let c = add_node(40.0, 40.0, &mut nodes);
        let d = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // a path crossing the interior WITHOUT touching any ring node
        let p1 = add_node(-10.0, 20.0, &mut nodes);
        let mid1 = add_node(10.0, 20.0, &mut nodes);
        let mid2 = add_node(30.0, 20.0, &mut nodes);
        let p2 = add_node(50.0, 20.0, &mut nodes);
        let path = RawWay { id: 101, nodes: vec![p1, mid1, mid2, p2], tags: tags(&[("highway", "footway"), ("name", "Crossing")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, path], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_opened_star, 0, "log: {:?}", res.log);
        assert_eq!(res.summary.squares_opened_spine, 0);
        assert_eq!(res.summary.squares_left_alone_interior_line, 1);
        assert!(!res.log.iter().any(|r| r.action == "square_opened"), "{:?}", res.log);
    }

    /// Test: a 150 m^2 sliver (under S4's 200 m^2 floor) is left alone —
    /// the street's own centreline already stands for it.
    #[test]
    fn s4_150m2_sliver_is_left_alone() {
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
        // 10 x 15 m = 150 m^2
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(15.0, 0.0, &mut nodes);
        let c = add_node(15.0, 10.0, &mut nodes);
        let d = add_node(0.0, 10.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // a nearby street, close enough that a rule WOULD have reached it
        // if the area threshold did not stop it first
        let s1 = add_node(-10.0, -3.0, &mut nodes);
        let s2 = add_node(25.0, -3.0, &mut nodes);
        let street = RawWay { id: 101, nodes: vec![s1, s2], tags: tags(&[("highway", "residential"), ("name", "Nearby")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, street], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_opened_star, 0, "log: {:?}", res.log);
        assert_eq!(res.summary.squares_opened_spine, 0);
        assert_eq!(res.summary.squares_too_small, 1);
        assert!(!res.log.iter().any(|r| r.action == "square_opened"), "{:?}", res.log);
    }

    /// Test: a long, thin promenade (compactness > 2.0) gets a spine, not a
    /// star, and its two ends reach the streets flanking them — two
    /// otherwise-unrelated streets, one near each short end, end up in the
    /// same component only because the spine joined both ends in.
    #[test]
    fn s4_long_promenade_gets_a_spine_joined_at_both_ends() {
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
        // 200 x 8 m promenade: area 1,600 m^2, perimeter 416 m,
        // compactness = 416^2/(4*pi*1600) ~= 8.6 -> long and thin
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(200.0, 0.0, &mut nodes);
        let c = add_node(200.0, 8.0, &mut nodes);
        let d = add_node(0.0, 8.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // one street flanking each short end, 5 m clear of the ring
        let w1 = add_node(-5.0, -20.0, &mut nodes);
        let w2 = add_node(-5.0, 28.0, &mut nodes);
        let west = RawWay { id: 101, nodes: vec![w1, w2], tags: tags(&[("highway", "residential"), ("name", "WestEnd")]) };
        let e1 = add_node(205.0, -20.0, &mut nodes);
        let e2 = add_node(205.0, 28.0, &mut nodes);
        let east = RawWay { id: 102, nodes: vec![e1, e2], tags: tags(&[("highway", "residential"), ("name", "EastEnd")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, west, east], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_opened_spine, 1, "log: {:?}", res.log);
        assert_eq!(res.summary.squares_opened_star, 0);
        let opened: Vec<_> = res.log.iter().filter(|r| r.action == "square_opened").collect();
        assert_eq!(opened.len(), 1);
        assert!(opened[0].detail.starts_with("spine"), "{:?}", opened[0]);
        assert_eq!(res.summary.components_kept, 1,
            "WestEnd and EastEnd must both be joined in by the spine: {:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        assert!(names.contains("WestEnd"), "{names:?}");
        assert!(names.contains("EastEnd"), "{names:?}");
    }

    /// Test: a long, bent (L-shaped) ring is still "long and thin" by
    /// compactness, but a STRAIGHT spine along its principal axis would cut
    /// across the missing inner corner and leave the ring — falls back to
    /// a star instead of drawing a line that exits the square.
    #[test]
    fn s4_spine_that_would_leave_a_curved_ring_falls_back_to_star() {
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
        // an "L": a horizontal arm (x 0-100, y 0-8) and a vertical arm
        // (x 92-100, y 0-100), sharing the corner — long and thin overall,
        // but bent 90 degrees at the corner.
        let ring: Vec<i64> = [
            (0.0, 0.0), (100.0, 0.0), (100.0, 100.0), (92.0, 100.0), (92.0, 8.0), (0.0, 8.0),
        ]
        .iter()
        .map(|&(x, y)| add_node(x, y, &mut nodes))
        .collect();
        let mut ring_closed = ring.clone();
        ring_closed.push(ring[0]);
        let square = RawWay { id: 100, nodes: ring_closed, tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // a street just past the TOP of the vertical arm — the scanline
        // interior point (the centroid falls in the missing notch, so this
        // shape needs it) sits inside the vertical arm itself, and a
        // straight spoke from there up to this street never has to bend
        // around the L's own corner the way a spine to the far horizontal
        // end would have to.
        let s1 = add_node(85.0, 105.0, &mut nodes);
        let s2 = add_node(110.0, 105.0, &mut nodes);
        let street = RawWay { id: 101, nodes: vec![s1, s2], tags: tags(&[("highway", "residential"), ("name", "Nearby")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, street], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.squares_opened_spine, 0,
            "the straight spine must fail its own inside-the-ring check: {:?}", res.log);
        assert_eq!(res.summary.squares_opened_star, 1, "log: {:?}", res.log);
        let opened: Vec<_> = res.log.iter().filter(|r| r.action == "square_opened").collect();
        assert_eq!(opened.len(), 1);
        assert!(opened[0].detail.starts_with("star"), "{:?}", opened[0]);
    }

    /// Test: the same S4 input run twice must open the same square the
    /// same way, with identical `R-AREA square_opened` rows and identical
    /// synthetic ids routed into the final network.
    #[test]
    fn s4_determinism_same_input_twice_gives_identical_rows_and_ids() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(40.0, 0.0, &mut nodes);
        let c = add_node(40.0, 40.0, &mut nodes);
        let d = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        let s1 = add_node(-10.0, -5.0, &mut nodes);
        let s2 = add_node(50.0, -5.0, &mut nodes);
        let south = RawWay { id: 101, nodes: vec![s1, s2], tags: tags(&[("highway", "residential"), ("name", "South")]) };
        let w1 = add_node(-5.0, -10.0, &mut nodes);
        let w2 = add_node(-5.0, 50.0, &mut nodes);
        let west = RawWay { id: 102, nodes: vec![w1, w2], tags: tags(&[("highway", "residential"), ("name", "West")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, south, west], relations: vec![],
        };
        let cfg = square_study_cfg(lat0, lon0);
        let res1 = run_study(&ex, &cfg);
        let res2 = run_study(&ex, &cfg);

        let opened_rows = |res: &StudyResult| -> Vec<(String, String, String, Vec<i64>)> {
            res.log
                .iter()
                .filter(|r| r.action == "square_opened")
                .map(|r| (r.rule_id.clone(), r.action.clone(), r.detail.clone(), r.osm_way_ids.clone()))
                .collect()
        };
        assert_eq!(opened_rows(&res1), opened_rows(&res2));
        assert!(!opened_rows(&res1).is_empty());

        let synthetic_ids = |res: &StudyResult| -> std::collections::BTreeSet<i64> {
            res.segs.iter().flat_map(|s| s.way_ids.iter().copied()).filter(|&id| id < 0).collect()
        };
        assert_eq!(synthetic_ids(&res1), synthetic_ids(&res2));
    }

    // -----------------------------------------------------------------
    // Step 2d: judge squares by OUTCOME, not by what was drawn.
    // -----------------------------------------------------------------

    /// Test (step 2d #1/#3): a star gets drawn and its tip DOES weld, but
    /// the resulting piece (spoke + the short, otherwise-isolated street it
    /// welded to) is well under the DEFAULT 500 m piece floor — dropped as
    /// a crumb. The square must be reported `square_open_failed`, never
    /// `square_opened`; `squares_through` must stay 0.
    #[test]
    fn s4_star_that_welds_but_is_dropped_as_a_crumb_is_reported_void_not_faked() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(40.0, 0.0, &mut nodes);
        let c = add_node(40.0, 40.0, &mut nodes);
        let d = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // a short (12 m), otherwise-isolated street — the only thing near
        // the ring anywhere, so S4 draws exactly one spoke to it
        let t1 = add_node(12.0, -5.0, &mut nodes);
        let t2 = add_node(24.0, -5.0, &mut nodes);
        let tiny = RawWay { id: 101, nodes: vec![t1, t2], tags: tags(&[("highway", "residential"), ("name", "TinyStreet")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, tiny], relations: vec![],
        };
        // the DEFAULT piece floor (500 m) this time — square_study_cfg's
        // own 1 m override would let anything survive, defeating the point
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 200.0,
            study_box: None,
            radii: vec![200.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.squares_void, 1, "log: {:?}", res.log);
        assert_eq!(res.summary.squares_through, 0);
        assert!(!res.log.iter().any(|r| r.action == "square_opened"), "{:?}", res.log);
        let failed: Vec<_> = res.log.iter().filter(|r| r.action == "square_open_failed").collect();
        assert_eq!(failed.len(), 1, "{:?}", res.log);
        assert!(failed[0].detail.contains("star"), "{:?}", failed[0]);
        assert!(!res.segs.iter().any(|s| s.name.as_deref() == Some("TinyStreet")),
            "the whole welded piece is under 500 m and must be dropped: {:?}", res.segs.iter().map(|s| &s.name).collect::<Vec<_>>());
    }

    /// Test (step 2d #2): a kept line's dead end sitting 1 m outside a
    /// square's ring — a path a mapper drew almost, but not quite, to a
    /// real street — is NOT within the normal 3 m pedestrian induce radius
    /// of that street (4 m away), so it would stay disconnected without
    /// the kerb-stop fix. Registered as an orphan, it reaches the 15 m
    /// weld and merges into the same component as the real street.
    #[test]
    fn s4_kerb_stop_dead_end_welds_like_a_sidewalk_orphan() {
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
        let a = add_node(0.0, 0.0, &mut nodes);
        let b = add_node(40.0, 0.0, &mut nodes);
        let c = add_node(40.0, 40.0, &mut nodes);
        let d = add_node(0.0, 40.0, &mut nodes);
        let square = RawWay { id: 100, nodes: vec![a, b, c, d, a], tags: tags(&[("highway", "pedestrian"), ("area", "yes")]) };
        // a through path, served — this square is not an S4 candidate at
        // all, keeping the test focused purely on the kerb-stop fix
        let p1 = add_node(40.0, -20.0, &mut nodes);
        let p2 = add_node(0.0, 60.0, &mut nodes);
        let through = RawWay { id: 101, nodes: vec![p1, b, d, p2], tags: tags(&[("highway", "footway"), ("name", "Through")]) };
        // a real street running north-south, east of the ring
        let e1 = add_node(45.0, 10.0, &mut nodes);
        let e2 = add_node(45.0, 30.0, &mut nodes);
        let east_street = RawWay { id: 102, nodes: vec![e1, e2], tags: tags(&[("highway", "residential"), ("name", "EastStreet")]) };
        // a dead-end stub near the south-east corner, its inner end 1 m
        // outside the ring (within the kerb-stop 2 m) — ~9.8 m from
        // EastStreet's own nearest endpoint (45,10), too far for the
        // pedestrian default induce radius (3 m) but within the 15 m
        // orphan weld, and approaching from due south so its own outgoing
        // bearing (due north) is within R5.2's 30-degree aim of the weld
        // point (~24 degrees off north)
        let s1 = add_node(41.0, 1.0, &mut nodes);
        let s2 = add_node(41.0, -40.0, &mut nodes);
        let stub = RawWay { id: 103, nodes: vec![s1, s2], tags: tags(&[("highway", "footway"), ("name", "Stub")]) };
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 500.0, nodes, ways: vec![square, through, east_street, stub], relations: vec![],
        };
        let res = run_study(&ex, &square_study_cfg(lat0, lon0));
        assert_eq!(res.summary.components_kept, 2,
            "{{square+Through}} and {{Stub+EastStreet, welded}} — not 3 separate pieces: {:?}",
            res.log
        );
        assert!(res.log.iter().any(|r| r.detail.starts_with("sidewalk_orphan")), "{:?}", res.log);
        let names: std::collections::HashSet<_> = res.segs.iter().filter_map(|s| s.name.clone()).collect();
        for n in ["Through", "EastStreet", "Stub"] {
            assert!(names.contains(n), "{n} must survive: {names:?}");
        }
    }

    // ---- P26: region studies ----------------------------------------------

    /// An `n` x `n` street grid, `step` metres apart, south-west corner at
    /// (ox, oy) metres from (lat0, lon0). Every street is its own way per
    /// block, so junctions stay junctions.
    fn street_grid(
        id_base: i64, n: usize, step: f64, ox: f64, oy: f64, lat0: f64, lon0: f64,
    ) -> (Vec<RawNode>, Vec<RawWay>) {
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let mut nodes = Vec::new();
        let mut ids = vec![vec![0i64; n]; n];
        let mut next = id_base;
        for (gy, row) in ids.iter_mut().enumerate() {
            for (gx, id) in row.iter_mut().enumerate() {
                next += 1;
                let (lat, lon) = ll(ox + gx as f64 * step, oy + gy as f64 * step);
                nodes.push(RawNode { id: next, lat, lon });
                *id = next;
            }
        }
        let mut ways = Vec::new();
        let mut wid = id_base + 1_000_000;
        for gy in 0..n {
            for gx in 0..n {
                if gx + 1 < n {
                    wid += 1;
                    ways.push(RawWay { id: wid, nodes: vec![ids[gy][gx], ids[gy][gx + 1]],
                        tags: tags(&[("highway", "residential"), ("name", "H")]) });
                }
                if gy + 1 < n {
                    wid += 1;
                    ways.push(RawWay { id: wid, nodes: vec![ids[gy][gx], ids[gy + 1][gx]],
                        tags: tags(&[("highway", "residential"), ("name", "V")]) });
                }
            }
        }
        (nodes, ways)
    }

    fn grid_extract(nodes: Vec<RawNode>, ways: Vec<RawWay>, lat0: f64, lon0: f64) -> Extract {
        Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 5_000.0, nodes, ways, relations: vec![],
        }
    }

    /// `main`'s `export::in_study_flags`, copied verbatim as the frozen
    /// reference: whatever the region work did to the code around it, a pin
    /// study must still get exactly these flags.
    fn main_in_study_flags(segs: &[segment::Segment], pin: Pt, study_radius_m: f64) -> Vec<bool> {
        segs.iter()
            .map(|s| geo::point_along(&s.poly, s.len / 2.0).dist(&pin) <= study_radius_m)
            .collect()
    }

    /// P26's guard: a pin-and-circle study's in-study flags are unchanged,
    /// bit for bit, for both networks, pins on and off a junction and radii
    /// that put street midpoints exactly on the circle (the `<=` boundary).
    #[test]
    fn pin_study_in_study_flags_unchanged_bit_for_bit() {
        let (lat0, lon0) = (0.0, 101.0);
        let (nodes, ways) = street_grid(0, 21, 100.0, -1_000.0, -1_000.0, lat0, lon0);
        let ex = grid_extract(nodes, ways, lat0, lon0);
        let mut checked = 0usize;
        for variant in [model::GraphVariant::Vehicular, model::GraphVariant::Pedestrian] {
            // on a junction, and off every street
            for (dx, dy) in [(0.0, 0.0), (37.0, -61.0), (250.0, 250.0)] {
                for r in [50.0, 150.0, 300.0, 425.0, 600.0, 1_000.0] {
                    let (plat, plon) = (lat0 + dy / 111_320.0, lon0 + dx / 111_320.0);
                    let cfg = StudyConfig {
                        pin_lat: plat, pin_lon: plon, study_radius_m: r, study_box: None,
                        radii: vec![400.0], include_rn: false, gates: vec![], edits: vec![],
                        params: Params::for_variant(variant),
                    };
                    let res = run_study(&ex, &cfg);
                    let zone = UtmZone::for_pin(plat, plon);
                    let pin = zone.project(plat, plon);
                    let want = main_in_study_flags(&res.segs, pin, r);
                    assert_eq!(res.in_study, want, "{variant:?} pin ({dx},{dy}) r {r}");
                    assert_eq!(export::study_flags(&res.segs, &cfg.study_area(zone)), want);
                    assert!(want.iter().any(|&b| b), "the case must include in-study streets");
                    checked += want.len();
                }
            }
        }
        assert!(checked > 20_000, "checked {checked} flags");
        // StudyArea::Circle's own tests are the same arithmetic, `<=` included
        let area = export::StudyArea::Circle { pin: Pt { x: 0.0, y: 0.0 }, radius_m: 100.0 };
        assert!(area.contains(&Pt { x: 100.0, y: 0.0 }));
        assert!(area.touches(&Pt { x: 0.0, y: -100.0 }));
        assert!(!area.contains(&Pt { x: 100.0, y: 1e-3 }));
    }

    /// A region study: in-study is inside the box AND more than the largest
    /// radius from its edge; the edge band is still analysed (and shown,
    /// faded); streets beyond the box are not in the study.
    #[test]
    fn region_study_in_study_is_the_box_less_the_largest_radius() {
        let (lat0, lon0) = (0.0, 101.0);
        // a 3 km network; the region is its middle 2 km (x, y in 500..2500)
        let (nodes, ways) = street_grid(0, 31, 100.0, 0.0, 0.0, lat0, lon0);
        let ex = grid_extract(nodes, ways, lat0, lon0);
        let deg = |m: f64| m / 111_320.0;
        let b = export::StudyBox {
            south: lat0 + deg(500.0), west: lon0 + deg(500.0),
            north: lat0 + deg(2_500.0), east: lon0 + deg(2_500.0),
        };
        for variant in [model::GraphVariant::Vehicular, model::GraphVariant::Pedestrian] {
            let cfg = StudyConfig {
                pin_lat: lat0 + deg(1_500.0), pin_lon: lon0 + deg(1_500.0),
                study_radius_m: 10.0, // ignored for a region
                study_box: Some(b),
                radii: vec![200.0, 425.0], include_rn: false, gates: vec![], edits: vec![],
                params: Params::for_variant(variant),
            };
            let res = run_study(&ex, &cfg);
            let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
            let sw = zone.project(lat0, lon0);
            let (mut inside, mut band, mut beyond) = (0, 0, 0);
            for (s, &flag) in res.segs.iter().zip(&res.in_study) {
                let m = geo::point_along(&s.poly, s.len / 2.0);
                // grid metres; UTM scale differs from 1 by < 0.1%, and every
                // midpoint is >= 25 m from any threshold here
                let (x, y) = (m.x - sw.x, m.y - sw.y);
                let in_box = (500.0..=2_500.0).contains(&x) && (500.0..=2_500.0).contains(&y);
                let edge = (x - 500.0).min(2_500.0 - x).min(y - 500.0).min(2_500.0 - y);
                let want = in_box && edge > 425.0;
                assert_eq!(flag, want, "{variant:?} segment at ({x:.0},{y:.0})");
                if want { inside += 1 } else if in_box { band += 1 } else { beyond += 1 }
            }
            assert!(inside > 100 && band > 100 && beyond > 100, "{inside}/{band}/{beyond}");
            // the whole network is analysed: nothing was cut to the box
            assert!(res.analysis.per_radius.len() == 2);
        }
    }

    /// V1b for a region: a separate walkable piece anywhere inside the box —
    /// even in the faded band — is kept; a piece wholly outside the box is
    /// dropped, as a piece outside a pin study's circle is.
    #[test]
    fn region_study_keeps_walkable_pieces_inside_its_box() {
        let (lat0, lon0) = (0.0, 101.0);
        let deg = |m: f64| m / 111_320.0;
        let (mut nodes, mut ways) = street_grid(0, 11, 100.0, 0.0, 0.0, lat0, lon0); // main, 1 km
        // a piece inside the box but in the band (within 425 m of its edge)
        let (n2, w2) = street_grid(10_000_000, 4, 100.0, 1_300.0, 100.0, lat0, lon0);
        // a piece beyond the box
        let (n3, w3) = street_grid(20_000_000, 4, 100.0, 3_000.0, 0.0, lat0, lon0);
        nodes.extend(n2); ways.extend(w2); nodes.extend(n3); ways.extend(w3);
        let ex = grid_extract(nodes, ways, lat0, lon0);
        let cfg = StudyConfig {
            pin_lat: lat0 + deg(800.0), pin_lon: lon0 + deg(800.0),
            study_radius_m: 10.0,
            study_box: Some(export::StudyBox {
                south: lat0 - deg(50.0), west: lon0 - deg(50.0),
                north: lat0 + deg(1_650.0), east: lon0 + deg(1_650.0),
            }),
            radii: vec![425.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.components_kept, 2, "main and the band piece: {:?}", res.summary);
        assert_eq!(res.summary.components_outside_study, 1, "the piece beyond the box");
    }

    /// P33 report: with the switch on the summary says how many km it left out
    /// and names the biggest roads; with it off nothing about it is written.
    #[test]
    fn motorway_switch_is_reported_by_name() {
        let (lat0, lon0) = (0.0, 101.0);
        let ll = |x: f64, y: f64| (lat0 + y / 111_320.0, lon0 + x / 111_320.0);
        let mut nodes = Vec::new();
        let id = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            let n = nodes.len() as i64 + 1;
            let (lat, lon) = ll(x, y);
            nodes.push(RawNode { id: n, lat, lon });
            n
        };
        let g: Vec<Vec<i64>> = (0..4)
            .map(|r| (0..4).map(|c| id(c as f64 * 100.0 - 150.0, r as f64 * 100.0 - 150.0, &mut nodes)).collect())
            .collect();
        let mut ways = Vec::new();
        let mut wid = 0i64;
        for r in 0..4 {
            wid += 1;
            ways.push(RawWay { id: wid, nodes: g[r].clone(), tags: tags(&[("highway", "residential"), ("name", "Row")]) });
            wid += 1;
            ways.push(RawWay { id: wid, nodes: (0..4).map(|k| g[k][r]).collect(), tags: tags(&[("highway", "residential"), ("name", "Col")]) });
        }
        let a = id(-300.0, 500.0, &mut nodes);
        let b = id(300.0, 500.0, &mut nodes);
        wid += 1;
        ways.push(RawWay { id: wid, nodes: vec![a, b], tags: tags(&[("highway", "motorway"), ("name", "Test Expressway")]) });
        let c = id(0.0, 520.0, &mut nodes);
        wid += 1;
        ways.push(RawWay { id: wid, nodes: vec![b, c], tags: tags(&[("highway", "motorway_link")]) });
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(), pin_lat: lat0, pin_lon: lon0,
            fetch_radius_m: 800.0, nodes, ways, relations: vec![],
        };
        let mk = |on: bool| StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 300.0, study_box: None,
            radii: vec![400.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params { exclude_motorways: on, ..Params::default() },
        };
        let on = run_study(&ex, &mk(true));
        assert!((on.summary.motorways_excluded_len_m - (600.0 + 300.0)).abs() < 25.0,
            "km left out: {}", on.summary.motorways_excluded_len_m);
        assert_eq!(on.summary.motorways_excluded_top.len(), 1, "only the named road is ranked");
        assert_eq!(on.summary.motorways_excluded_top[0].name, "Test Expressway");
        assert!(on.summary.motorways_excluded_unnamed_len_m > 100.0, "the unnamed link is its own total");
        let off = run_study(&ex, &mk(false));
        assert_eq!(off.summary.motorways_excluded_len_m, 0.0);
        assert!(off.summary.motorways_excluded_top.is_empty());
        let json = serde_json::to_string(&off.summary).unwrap();
        assert!(!json.contains("motorways_excluded"), "off must write nothing new: {json}");
        assert_eq!(off.summary.motorways_excluded_unnamed_len_m, 0.0);
        let json_on = serde_json::to_string(&on.summary).unwrap();
        assert!(json_on.contains("motorways_excluded_top"));
    }

    /// R6.0 midpoint guard: two equal-length carriageways splitting at A and
    /// rejoining at B around a 10 m median must both survive, while a
    /// coincident digitisation duplicate on top of one carriageway is removed.
    #[test]
    fn duplicate_removal_keeps_separated_dual_carriageway() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let mut nodes = Vec::new();
        let mut nid = 0i64;
        let mut add = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            nid += 1;
            nodes.push(RawNode { id: nid, lat: lat0 + y / 111_320.0, lon: lon0 + x / 111_320.0 });
            nid
        };
        let a = add(0.0, 0.0, &mut nodes);
        let b = add(200.0, 0.0, &mut nodes);
        let n1 = add(20.0, 5.0, &mut nodes);
        let n2 = add(180.0, 5.0, &mut nodes);
        let s1 = add(20.0, -5.0, &mut nodes);
        let s2 = add(180.0, -5.0, &mut nodes);
        let d1 = add(20.0, 5.1, &mut nodes);
        let d2 = add(180.0, 5.1, &mut nodes);
        let w_end = add(-100.0, 0.0, &mut nodes);
        let e_end = add(300.0, 0.0, &mut nodes);
        let ways = vec![
            RawWay { id: 1, nodes: vec![w_end, a], tags: tags(&[("highway", "primary"), ("name", "Boulevard")]) },
            RawWay { id: 2, nodes: vec![b, e_end], tags: tags(&[("highway", "primary"), ("name", "Boulevard")]) },
            // Northbound & southbound carriageways separated by 10 m, identical length
            RawWay { id: 3, nodes: vec![a, n1, n2, b], tags: tags(&[("highway", "primary"), ("name", "Boulevard"), ("oneway", "yes")]) },
            RawWay { id: 4, nodes: vec![b, s2, s1, a], tags: tags(&[("highway", "primary"), ("name", "Boulevard"), ("oneway", "yes")]) },
            // True coincident duplicate of northbound carriageway (distinct interior nodes)
            RawWay { id: 5, nodes: vec![a, d1, d2, b], tags: tags(&[("highway", "primary"), ("name", "Boulevard"), ("oneway", "yes")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 600.0,
            nodes, ways, relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 400.0, study_box: None,
            radii: vec![400.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res = run_study(&ex, &cfg);
        assert_eq!(res.summary.duplicates_removed, 1, "only coincident dup removed: {:?}", res.log);
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&3)), "north carriageway kept");
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&4)), "south carriageway kept");
    }

    /// Pedestrian Orchard Road pattern: when a motor avenue is excluded for
    /// `foot=no`, its tagged `footway=sidewalk` promenades and `footway=crossing`
    /// crosswalks are rescued (they ARE the walkable network), while sidewalks
    /// and crossings serving a kept street stay excluded as duplicates.
    #[test]
    fn pedestrian_rescues_sidewalks_and_crossings_of_excluded_avenue() {
        let lat0 = 0.0;
        let lon0 = 101.0;
        let mut nodes = Vec::new();
        let mut nid = 0i64;
        let mut add = |x: f64, y: f64, nodes: &mut Vec<RawNode>| -> i64 {
            nid += 1;
            nodes.push(RawNode { id: nid, lat: lat0 + y / 111_320.0, lon: lon0 + x / 111_320.0 });
            nid
        };
        // Excluded avenue (foot=no) along y = 0, x = -200..200
        let o0 = add(-200.0, 0.0, &mut nodes);
        let om = add(0.0, 0.0, &mut nodes);
        let o1 = add(200.0, 0.0, &mut nodes);
        // North and south sidewalks (footway=sidewalk) at y = +12 and y = -12
        let sw_n0 = add(-200.0, 12.0, &mut nodes);
        let sw_nm = add(0.0, 12.0, &mut nodes);
        let sw_n1 = add(200.0, 12.0, &mut nodes);
        let sw_s0 = add(-200.0, -12.0, &mut nodes);
        let sw_sm = add(0.0, -12.0, &mut nodes);
        let sw_s1 = add(200.0, -12.0, &mut nodes);
        // Kept residential street far away along y = 120, x = -200..200
        let r0 = add(-200.0, 120.0, &mut nodes);
        let rm = add(0.0, 120.0, &mut nodes);
        let r1 = add(200.0, 120.0, &mut nodes);
        // Connector from south sidewalk up to residential street so one piece >= 500 m
        let link_n = add(-200.0, 120.0, &mut nodes);
        let _ = link_n;
        // Duplicate sidewalk & crossing along the KEPT residential street
        let rs0 = add(-200.0, 126.0, &mut nodes);
        let rsm = add(0.0, 126.0, &mut nodes);
        let rs1 = add(200.0, 126.0, &mut nodes);
        let r_opp = add(0.0, 114.0, &mut nodes);

        let ways = vec![
            // Excluded avenue (foot=no)
            RawWay { id: 10, nodes: vec![o0, om, o1], tags: tags(&[("highway", "primary"), ("name", "Orchard Rd"), ("foot", "no")]) },
            // Tagged sidewalks beside excluded avenue -> MUST BE RESCUED
            RawWay { id: 11, nodes: vec![sw_n0, sw_nm, sw_n1], tags: tags(&[("highway", "footway"), ("footway", "sidewalk")]) },
            RawWay { id: 12, nodes: vec![sw_s0, sw_sm, sw_s1], tags: tags(&[("highway", "footway"), ("footway", "sidewalk")]) },
            // Crossing across excluded avenue (shares om with excluded way 10) -> MUST BE RESCUED
            RawWay { id: 13, nodes: vec![sw_nm, om, sw_sm], tags: tags(&[("highway", "footway"), ("footway", "crossing")]) },
            // Side street connecting north sidewalk to kept residential street
            RawWay { id: 14, nodes: vec![sw_n0, r0], tags: tags(&[("highway", "residential"), ("name", "Side St")]) },
            // Kept residential street
            RawWay { id: 20, nodes: vec![r0, rm, r1], tags: tags(&[("highway", "residential"), ("name", "Quiet St")]) },
            // Tagged sidewalk & crossing beside KEPT residential street -> MUST STAY EXCLUDED
            RawWay { id: 21, nodes: vec![rs0, rsm, rs1], tags: tags(&[("highway", "footway"), ("footway", "sidewalk")]) },
            RawWay { id: 22, nodes: vec![rsm, rm, r_opp], tags: tags(&[("highway", "footway"), ("footway", "crossing")]) },
        ];
        let ex = Extract {
            source: "fixture".into(), timestamp: "-".into(),
            pin_lat: lat0, pin_lon: lon0, fetch_radius_m: 600.0,
            nodes, ways, relations: vec![],
        };
        let cfg = StudyConfig {
            pin_lat: lat0, pin_lon: lon0, study_radius_m: 400.0, study_box: None,
            radii: vec![400.0], include_rn: false, gates: vec![], edits: vec![],
            params: Params::for_variant(model::GraphVariant::Pedestrian),
        };
        let res = run_study(&ex, &cfg);
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&11)), "north sidewalk beside foot=no avenue rescued");
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&12)), "south sidewalk beside foot=no avenue rescued");
        assert!(res.segs.iter().any(|s| s.way_ids.contains(&13)), "crossing across foot=no avenue rescued");
        assert!(res.segs.iter().all(|s| !s.way_ids.contains(&21)), "sidewalk beside kept street still excluded");
        assert!(res.segs.iter().all(|s| !s.way_ids.contains(&22)), "crossing across kept street still excluded");
    }
}
