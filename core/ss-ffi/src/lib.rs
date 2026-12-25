//! C ABI for the app shell (Dart FFI). JSON in / JSON out.
//!
//! Two modes:
//!  - ss_run_study(cfg, extract): original single-shot pipeline (compat/tests).
//!  - staged pipeline with engine-side session state, matching the app's
//!    4-stage UX and keeping per-stage memory peaks low:
//!      ss_stage_load(cfg, extract) -> raw network preview + counts
//!      ss_stage_clean()            -> cleaning summary + cleaned network
//!      ss_stage_analyze()          -> raw angular measures (NC/TD/CH)
//!      ss_stage_normalize(opts)    -> full results payload (+ export_dir)
//!      ss_stage_free()
//!
//! Every entry point traps Rust panics and returns {"error": "engine panic:
//! ..."} instead of aborting the process — a crash becomes a readable message.

use ss_core::analyze::{nach, nain, AnalysisOutput};
use ss_core::export::radius_label;
use ss_core::geo::UtmZone;
use ss_core::graph::{BuildStats, Net};
use ss_core::model::{CleaningSummary, Extract, Gate, GraphVariant, LogRow};
use ss_core::segment::SegGraph;
use ss_core::{apply_gates, AppliedGate, StudyConfig};
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::Mutex;

/// Process-wide last panic message so a panic on a Rayon worker thread is
/// captured just as reliably as one on the calling FFI thread.
static LAST_PANIC: Mutex<String> = Mutex::new(String::new());

fn install_panic_hook() {
    use std::sync::Once;
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        std::panic::set_hook(Box::new(|info| {
            let msg = info.to_string();
            *LAST_PANIC.lock().unwrap_or_else(|e| e.into_inner()) = msg;
        }));
    });
}

struct Session {
    cfg: StudyConfig,
    /// Origins finished, per radius — a prefix of `origins` for each. This is
    /// the whole progress state, and it deliberately knows nothing about how
    /// the radii were grouped into passes: the grouping is chosen from free
    /// memory, which changes between attempts, and a checkpoint that recorded
    /// only "group 2, origin 500" meant different radii under a different
    /// grouping — resumed, it counted some radii twice (audit C1). Radii are
    /// independent, so any grouping that gives each radius every origin
    /// exactly once is the same computation.
    done_r: Vec<usize>,
    /// Radii already published as an openable partial study this session.
    published: usize,
    /// Identity of what is being computed, stamped into every checkpoint and
    /// checked on resume: the analysed graph exactly (geometry, lengths,
    /// connections, turn bins) and the origin set with its weights.
    graph_fp: u64,
    origins_fp: u64,
    chunks_since_ckpt: usize,
    /// Radius batching (P3): radii processed per traversal pass. 0 = all at
    /// once. The per-thread traversal state scales with the radius count, so
    /// splitting the radii is how a big study fits a small device — proven
    /// numerically identical by batched_radii_groups_match_single_pass.
    radii_per_pass: usize,
    /// Workers the traversal may use; 0 = all of them. Set from the device
    /// budget, because per-worker state is the term that scales.
    max_threads: usize,
    /// Which origins to run, and what each one's choice contribution counts
    /// for (P5 item 8). Normally every segment at weight 1. Under sampling,
    /// every in-study segment at weight 1 — their node count and total depth
    /// are theirs alone and cannot be estimated — plus a random share of the
    /// buffer at the reciprocal of its sampling rate.
    origins: Vec<u32>,
    ch_weights: Vec<f32>,
    /// 1.0 when nothing was sampled; below 1 it is the buffer sampling rate,
    /// and every output must say so.
    choice_sample: f64,
    choice_seed: u64,
    partial: Option<ss_core::analyze::Acc>,
    zone: UtmZone,
    build: BuildStats,
    net: Option<Net>,
    log: Vec<LogRow>,
    summary: CleaningSummary,
    gates_applied: Vec<AppliedGate>,
    seg: Option<SegGraph>,
    analysis: Option<AnalysisOutput>,
    radii: Vec<f64>,
    source: String,
    timestamp: String,
}

static SESSION: Mutex<Option<Session>> = Mutex::new(None);

fn lock_session() -> std::sync::MutexGuard<'static, Option<Session>> {
    SESSION.lock().unwrap_or_else(|e| e.into_inner())
}

fn err(e: impl std::fmt::Display) -> String {
    serde_json::json!({ "error": e.to_string() }).to_string()
}

fn guarded(f: impl FnOnce() -> Result<String, String>) -> String {
    install_panic_hook();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => err(e),
        Err(_) => {
            // Clear any half-mutated session so the app can recover cleanly on
            // the next call rather than observing broken state or a poisoned mutex.
            *lock_session() = None;
            let msg = LAST_PANIC.lock().unwrap_or_else(|e| e.into_inner()).clone();
            err(format!("engine panic: {msg}"))
        }
    }
}

fn parse_cfg(cfg_v: &serde_json::Value) -> Result<StudyConfig, String> {
    // Fix 6: pedestrian's own induce/heal radii come from here, not a
    // separately-remembered override, so every caller gets them for free.
    let variant = if cfg_v["graph_variant"].as_str() == Some("pedestrian") {
        GraphVariant::Pedestrian
    } else {
        GraphVariant::Vehicular
    };
    let mut params = ss_core::model::Params::for_variant(variant);
    if let Some(b) = cfg_v["include_private_roads"].as_bool() {
        params.include_private_roads = b;
    }
    // P33: vehicular only; a walkable study already leaves motorways out
    if variant == GraphVariant::Vehicular {
        if let Some(b) = cfg_v["exclude_motorways"].as_bool() {
            params.exclude_motorways = b;
        }
    }
    // Step 3 (app): F1g's own on/off switch, pedestrian only in effect —
    // Params::for_variant already set the variant-correct default (true)
    // above, so this only ever narrows it when the app's switch is off.
    if let Some(b) = cfg_v["exclude_shadow_footways"].as_bool() {
        params.exclude_shadow_footways = b;
    }
    // Default off (issue #9); a future settings toggle / corridor merge can
    // re-enable per study.
    if let Some(b) = cfg_v["merge_twins"].as_bool() {
        params.merge_twins = b;
    }
    // Cleanup preset: conservative (default) or simplified (issue #9).
    if cfg_v["cleanup_preset"].as_str() == Some("simplified") {
        params.preset = ss_core::model::CleanupPreset::Simplified;
    }
    if let Some(tol) = cfg_v["simplify_tolerance_m"].as_f64() {
        if tol.is_finite() {
            params.simplify_tolerance_m = tol;
        }
    }
    if let Some(b) = cfg_v["oracle_straight"].as_bool() {
        params.oracle_straight = b;
    }
    // v1.4b: optional Brandes (2001) weighting & Tobler (1993) 3D slope.
    if let Some(wm) = cfg_v["weight_mode"].as_str() {
        params.weight_mode = match wm {
            "length" => ss_core::model::WeightMode::Length,
            "transit" => ss_core::model::WeightMode::Transit,
            "custom_pins" => ss_core::model::WeightMode::CustomPins,
            _ => ss_core::model::WeightMode::None,
        };
    }
    if let Some(arr) = cfg_v["anchor_pins"].as_array() {
        params.anchor_pins = arr
            .iter()
            .filter_map(|p| serde_json::from_value(p.clone()).ok())
            .collect();
    }
    if let Some(b) = cfg_v["slope_enabled"].as_bool() {
        params.slope.enabled = b;
    }
    if let Some(st) = cfg_v["slope_strength"].as_f64() {
        if st.is_finite() {
            params.slope.strength = st.clamp(0.0, 5.0);
        }
    }
    if let Some(arr) = cfg_v["elevations"].as_array() {
        params.elevations = arr
            .iter()
            .filter_map(|row| {
                let a = row.as_array()?;
                if a.len() < 3 {
                    return None;
                }
                Some(ss_core::model::ElevSample {
                    lat: a[0].as_f64()?,
                    lon: a[1].as_f64()?,
                    z_m: a[2].as_f64()?,
                })
            })
            .collect();
    }
    let gates: Vec<Gate> = cfg_v["gates"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|g| Some(Gate { lat: g["lat"].as_f64()?, lon: g["lon"].as_f64()? }))
                .collect()
        })
        .unwrap_or_default();
    let edits: Vec<ss_core::model::Edit> = cfg_v["edits"]
        .as_array()
        .map(|a| a.iter().filter_map(|e| serde_json::from_value(e.clone()).ok()).collect())
        .unwrap_or_default();
    Ok(StudyConfig {
        pin_lat: cfg_v["pin_lat"].as_f64().ok_or("pin_lat required")?,
        pin_lon: cfg_v["pin_lon"].as_f64().ok_or("pin_lon required")?,
        study_radius_m: cfg_v["study_radius_m"].as_f64().unwrap_or(2000.0),
        // P26: a region study sends its region's box; a pin study never does
        study_box: match &cfg_v["study_box"] {
            serde_json::Value::Null => None,
            b => Some(ss_core::export::StudyBox {
                south: b["south"].as_f64().ok_or("study_box.south required")?,
                west: b["west"].as_f64().ok_or("study_box.west required")?,
                north: b["north"].as_f64().ok_or("study_box.north required")?,
                east: b["east"].as_f64().ok_or("study_box.east required")?,
            }),
        },
        radii: cfg_v["radii"]
            .as_array()
            .map(|a| a.iter().filter_map(|v| v.as_f64()).collect())
            .unwrap_or_else(|| vec![400.0, 800.0, 1200.0]),
        include_rn: cfg_v["include_rn"].as_bool().unwrap_or(false),
        gates,
        edits,
        params,
    })
}

/// Compact network geometry for stage previews plus parallel per-line props
/// (name/class/length) for the interactive inspector.
fn network_coords(net: &Net, zone: UtmZone) -> (serde_json::Value, serde_json::Value) {
    let mut lines = Vec::new();
    let mut props = Vec::new();
    for (_, e) in net.alive_edges() {
        let coords: Vec<serde_json::Value> = e
            .poly
            .iter()
            .map(|p| {
                let (lat, lon) = zone.unproject(*p);
                serde_json::json!([(lon * 1e6).round() / 1e6, (lat * 1e6).round() / 1e6])
            })
            .collect();
        lines.push(serde_json::Value::Array(coords));
        props.push(serde_json::json!({
            "n": e.name, "h": e.highway, "l": (e.len() * 10.0).round() / 10.0
        }));
    }
    (serde_json::Value::Array(lines), serde_json::Value::Array(props))
}

fn stage_load(cfg_json: &str, extract_json: &str) -> Result<String, String> {
    let cfg_v: serde_json::Value =
        serde_json::from_str(cfg_json).map_err(|e| format!("config parse: {e}"))?;
    let cfg = parse_cfg(&cfg_v)?;
    let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
    // extract_path: build the graph straight from the file. The ways are
    // streamed rather than parsed into a Vec first, so the extract and the
    // graph never occupy memory together — that pair was the load peak, and
    // at 20 km it is most of a gigabyte (P5 item 2).
    let (net, build, source, timestamp) = match cfg_v["extract_path"].as_str() {
        Some(p) if extract_json.is_empty() => {
            let (net, build, meta) =
                Net::from_extract_file(std::path::Path::new(p), &cfg.params, zone)?;
            (net, build, meta.source, meta.timestamp)
        }
        _ => {
            let extract: Extract = serde_json::from_str(extract_json)
                .map_err(|e| format!("extract parse: {e}"))?;
            let (net, build) = Net::from_extract(&extract, &cfg.params, zone);
            (net, build, extract.source.clone(), extract.timestamp.clone())
        }
    };
    let mut summary = CleaningSummary::default();
    ss_core::apply_build_stats(&build, &mut summary, &mut Vec::new());
    let mut radii: Vec<f64> =
        cfg.radii.iter().copied().filter(|r| r.is_finite() && *r > 0.0).collect();
    radii.sort_by(|a, b| a.total_cmp(b));
    radii.dedup();
    if cfg.include_rn {
        radii.push(f64::INFINITY);
    }
    let edges = net.alive_edges().count();
    let km = net.alive_edges().map(|(_, e)| e.len()).sum::<f64>() / 1000.0;
    let (lines, lprops) = network_coords(&net, zone);
    let out = serde_json::json!({
        "stage": "load",
        "counts": {"edges": edges, "network_km": (km * 10.0).round() / 10.0,
                    "private_excluded_pct": (summary.private_excluded_share * 1000.0).round() / 10.0},
        "source": source,
        "timestamp": timestamp,
        "variant": if cfg.params.variant == GraphVariant::Pedestrian { "pedestrian" } else { "vehicular" },
        "epsg": build.epsg,
        "utm_ok": UtmZone::is_within_utm_limits(cfg.pin_lat),
        "network": lines,
        "network_props": lprops,
    })
    .to_string();
    *lock_session() = Some(Session {
        cfg,
        done_r: Vec::new(),
        published: 0,
        graph_fp: 0,
        origins_fp: 0,
        chunks_since_ckpt: 0,
        radii_per_pass: cfg_v["radii_per_pass"].as_u64().unwrap_or(0) as usize,
        max_threads: cfg_v["max_threads"].as_u64().unwrap_or(0) as usize,
        origins: Vec::new(),
        ch_weights: Vec::new(),
        choice_sample: cfg_v["choice_sample"].as_f64().unwrap_or(1.0).clamp(0.01, 1.0),
        choice_seed: cfg_v["choice_sample_seed"].as_u64().unwrap_or(0x5EED_1234),
        partial: None,
        zone,
        build,
        net: Some(net),
        log: Vec::new(),
        summary,
        gates_applied: Vec::new(),
        seg: None,
        analysis: None,
        radii,
        source,
        timestamp,
    });
    Ok(out)
}

fn stage_clean() -> Result<String, String> {
    let mut guard = lock_session();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let net = s.net.as_mut().ok_or("no network in session")?;
    let keep = ss_core::keep_roundabout_points(&s.cfg.edits, s.zone);
    let (log, mut summary) =
        ss_core::clean::clean_with(net, &s.cfg.params, &keep, &s.build.sidewalk_orphan_verts);
    s.log = log;
    // analyst corrections, then gates, then close the topology - a manual
    // link must be able to rescue a fragment before components are dropped
    let _ = ss_core::edits::apply_edits(net, &s.cfg.edits, s.zone, &mut s.log, &mut summary,
        ss_core::edits::EditPhase::Structural, s.cfg.params.extend_max_m);
    // L6: the topology close drops every component but the largest, and a
    // dropped fragment is exactly the kind of thing an analyst wants to look
    // at — usually a digitisation gap that a manual link would rescue. Note
    // which edges were alive before, so the ones that vanish here can be
    // shown rather than silently excluded.
    let alive_before: Vec<bool> = net.edges.iter().map(|e| e.alive).collect();
    let study = s.cfg.study_area(s.zone);
    ss_core::clean::finalize_topology(net, &s.cfg.params, &study, &mut summary);
    let orphan_lines: Vec<serde_json::Value> = net
        .edges
        .iter()
        .enumerate()
        .filter(|(i, e)| alive_before[*i] && !e.alive)
        .map(|(_, e)| {
            let coords: Vec<serde_json::Value> = e
                .poly
                .iter()
                .map(|p| {
                    let (lat, lon) = s.zone.unproject(*p);
                    serde_json::json!([(lon * 1e6).round() / 1e6, (lat * 1e6).round() / 1e6])
                })
                .collect();
            serde_json::Value::Array(coords)
        })
        .collect();
    let orphan_len_m: f64 = net
        .edges
        .iter()
        .enumerate()
        .filter(|(i, e)| alive_before[*i] && !e.alive)
        .map(|(_, e)| e.len())
        .sum();
    let _ = ss_core::edits::apply_edits(net, &s.cfg.edits, s.zone, &mut s.log, &mut summary,
        ss_core::edits::EditPhase::Gates, s.cfg.params.extend_max_m);
    s.gates_applied = apply_gates(net, &s.cfg.gates, s.zone, &mut s.log, &mut summary);
    ss_core::apply_build_stats(&s.build, &mut summary, &mut s.log);
    net.simplify_and_split_bends(&s.cfg.params);
    if s.build.square_outcomes.iter().any(|o| o.area_m2 >= 200.0) {
        let mids: Vec<ss_core::geo::Pt> = net
            .alive_edges()
            .map(|(_, e)| ss_core::geo::point_along(&e.poly, e.len() / 2.0))
            .collect();
        ss_core::classify_square_outcomes(&mids, &s.build.square_outcomes, &mut summary, &mut s.log);
    }
    s.summary = summary;
    let edges = net.alive_edges().count();
    let gates_out: Vec<serde_json::Value> = s
        .gates_applied
        .iter()
        .map(|g| serde_json::json!({"lat": g.lat, "lon": g.lon, "applied": g.applied}))
        .collect();
    let (lines, lprops) = network_coords(net, s.zone);

    // Every cleaning action that has a place on the map, so the atlas can SHOW
    // what the rules did rather than only counting it. The audit log has always
    // recorded what changed; without positions a reader could never check it
    // against the ground.
    let marks: Vec<serde_json::Value> = s
        .log
        .iter()
        .filter_map(|r| {
            r.at.map(|(x, y)| {
                let (lat, lon) = s.zone.unproject(ss_core::geo::Pt { x, y });
                serde_json::json!({
                    "kind": r.action,
                    "rule": r.rule_id,
                    "lat": lat,
                    "lon": lon,
                    "note": r.detail,
                })
            })
        })
        .collect();
    let mut marks = marks;
    ss_core::export::sort_marks(&mut marks);

    // Dead ends the cleaning did NOT resolve. These are the honest residue: a
    // real cul-de-sac looks identical to a street the data simply stopped
    // drawing, and only someone who knows the ground can tell them apart.
    let dead_ends: Vec<serde_json::Value> = (0..net.verts.len())
        .filter(|&v| net.adj[v].len() == 1)
        .map(|v| {
            let (lat, lon) = s.zone.unproject(net.verts[v]);
            serde_json::json!({"lat": lat, "lon": lon})
        })
        .collect();

    // Junctions: where streets genuinely meet after cleaning. The cleanup
    // editor already draws these, and the printed page should carry the same
    // vocabulary — a reader who has used the app must not have to learn a
    // second set of symbols to read its output.
    let junctions: Vec<serde_json::Value> = (0..net.verts.len())
        .filter(|&v| net.adj[v].len() >= 3)
        .map(|v| {
            let (lat, lon) = s.zone.unproject(net.verts[v]);
            serde_json::json!({"lat": lat, "lon": lon})
        })
        .collect();

    Ok(serde_json::json!({
        "stage": "clean",
        "summary": s.summary,
        "gates": gates_out,
        "counts": {"edges": edges, "dead_ends": dead_ends.len(),
                    "junctions": junctions.len()},
        "network": lines,
        "network_props": lprops,
        "marks": marks,
        "dead_ends": dead_ends,
        "junctions": junctions,
        // L6: fragments the topology close excluded, so the analyst can see
        // them at the cleanup stage and link any that are digitisation gaps
        // rather than genuine islands
        "orphans": orphan_lines,
        "orphan_len_m": (orphan_len_m * 10.0).round() / 10.0,
    })
    .to_string())
}

/// One segment's payload feature. Shared by the in-memory path and the
/// streaming path so the two can never drift apart.
fn seg_feature(
    i: usize,
    sg: &ss_core::segment::Segment,
    analysis: &AnalysisOutput,
    zone: UtmZone,
    in_study: &[bool],
    with_norm: bool,
) -> serde_json::Value {
    let coords: Vec<serde_json::Value> = sg
        .poly
        .iter()
        .map(|p| {
            let (lat, lon) = zone.unproject(*p);
            serde_json::json!([(lon * 1e6).round() / 1e6, (lat * 1e6).round() / 1e6])
        })
        .collect();
    let mut props = serde_json::Map::new();
    props.insert("segment_id".into(), sg.id.clone().into());
    props.insert("name".into(), serde_json::json!(sg.name));
    props.insert("highway".into(), sg.highway.clone().into());
    props.insert("length_m".into(), serde_json::json!((sg.len * 10.0).round() / 10.0));
    props.insert("in_study_area".into(), serde_json::json!(in_study[i]));
    if sg.slope_pct > 0.0 {
        props.insert("slope_pct".into(), serde_json::json!((sg.slope_pct * 10.0).round() / 10.0));
    }
    if (sg.weight - 1.0).abs() > 1e-12 {
        props.insert("weight".into(), serde_json::json!((sg.weight * 1000.0).round() / 1000.0));
    }
    for rr in &analysis.per_radius {
        let l = radius_label(rr.radius);
        let (nc, td, ch) = (rr.node_count[i], rr.total_depth[i], rr.choice[i]);
        props.insert(format!("NC_R{l}"), serde_json::json!(nc));
        props.insert(format!("TD_R{l}"), serde_json::json!((td * 1e6).round() / 1e6));
        props.insert(format!("CH_R{l}"), serde_json::json!((ch * 1e4).round() / 1e4));
        if with_norm {
            props.insert(format!("NACH_R{l}"), serde_json::json!(nach(ch, td)));
            props.insert(format!("NAIN_R{l}"), serde_json::json!(nain(nc, td)));
        }
    }
    serde_json::json!({"props": props, "coords": coords})
}

fn seg_features(
    seg: &SegGraph,
    analysis: &AnalysisOutput,
    zone: UtmZone,
    in_study: &[bool],
    with_norm: bool,
) -> Vec<serde_json::Value> {
    (0..seg.segs.len())
        .map(|i| seg_feature(i, &seg.segs[i], analysis, zone, in_study, with_norm))
        .collect()
}

/// Stream the full normalize payload to a file, one segment at a time.
///
/// This exists because the payload for a metropolitan network is enormous —
/// 211k segments is hundreds of MB of JSON — and building it as one in-memory
/// tree, then a String, then an FFI copy, then a Dart decode held the whole
/// thing in memory four times over. It is what killed the Chicago R10k run.
/// Here the peak is one segment's feature plus a write buffer; the header
/// fields (everything except "segments") are passed in as a Value and stay
/// identical to the in-memory path.
fn write_payload_streaming(
    path: &str,
    header: &serde_json::Map<String, serde_json::Value>,
    seg: &SegGraph,
    analysis: &AnalysisOutput,
    zone: UtmZone,
    in_study: &[bool],
    with_norm: bool,
) -> Result<(), String> {
    use std::io::Write;
    // Written beside the target and swapped in whole: an app killed halfway
    // through a publish must leave the previous payload, not a truncated one
    // the library would choke on.
    let tmp = format!("{path}.tmp");
    let f = std::fs::File::create(&tmp).map_err(|e| format!("payload_path: {e}"))?;
    let mut w = std::io::BufWriter::with_capacity(1 << 20, f);
    let err = |e: std::io::Error| format!("payload write: {e}");
    w.write_all(b"{").map_err(err)?;
    for (k, v) in header {
        serde_json::to_writer(&mut w, k).map_err(|e| format!("payload write: {e}"))?;
        w.write_all(b":").map_err(err)?;
        serde_json::to_writer(&mut w, v).map_err(|e| format!("payload write: {e}"))?;
        w.write_all(b",").map_err(err)?;
    }
    w.write_all(b"\"segments\":[").map_err(err)?;
    for i in 0..seg.segs.len() {
        if i > 0 {
            w.write_all(b",").map_err(err)?;
        }
        let feat = seg_feature(i, &seg.segs[i], analysis, zone, in_study, with_norm);
        serde_json::to_writer(&mut w, &feat).map_err(|e| format!("payload write: {e}"))?;
    }
    w.write_all(b"]}").map_err(err)?;
    w.flush().map_err(err)?;
    drop(w);
    std::fs::rename(&tmp, path).map_err(|e| format!("payload rename: {e}"))
}

fn variant_str(s: &Session) -> &'static str {
    if s.cfg.params.variant == GraphVariant::Pedestrian { "pedestrian" } else { "vehicular" }
}

/// Chunked analysis: each call processes up to `count` origins and reports
/// progress plus NC values (final per-origin) for live preview coloring.
/// CH stays partial until every origin is processed, at which point the
/// analysis is sealed into the session automatically.

/// Milestone save (owner request, 2026-08-22): the chunked analysis writes
/// its partial accumulator to disk every `checkpoint_every` chunks, so a run
/// killed by iOS (memory, suspension, a reboot) can be resumed instead of
/// starting over. A plain little-endian dump, because it is written
/// repeatedly and must be cheap.
///
/// "SSC3", 2026-09-18 (audit C1). SSC2 recorded a group index and an origin
/// cursor, which name different radii under a different grouping, and it
/// checked only the COUNT of radii and of segments. So a resumed run could
/// count radii twice, carry R1200's sums on as R1500's, or continue on a
/// network whose gates had changed — all without a word. v3 records WHAT was
/// computed rather than how it was scheduled:
///
///   u32  magic "SSC3"
///   u64  n            segments
///   u64  nr           radii
///   u64  no           origins run (n unless choice was sampled)
///   u64  graph_fp     fingerprint of the analysed graph
///   u64  origins_fp   fingerprint of the origin set and its weights
///   f64  choice_sample
///   u64  choice_seed
///   f64 x nr          the radii, ascending, Rn as +inf
///   u64 x nr          origins finished, per radius
///   f64 x nr*n        nc, then td, then ch
///
/// The app reads the header — everything before the arrays — to say how far
/// an interrupted study got (lib/study_store.dart; keep the two in step, the
/// ckpt_v3 fixture test holds them together).
const CKPT_MAGIC: u32 = 0x5353_4333;
/// The previous format: recognised only to say plainly why it cannot go on.
const CKPT_MAGIC_V2: u32 = 0x5353_4332;

/// Everything a checkpoint must match to be continued.
struct CkptKey<'a> {
    n: usize,
    no: usize,
    graph_fp: u64,
    origins_fp: u64,
    choice_sample: f64,
    choice_seed: u64,
    radii: &'a [f64],
}

/// Why a saved analysis cannot be continued — in words for the analyst — and
/// how far it had got, so the app can say what starting over would cost.
struct Rejected {
    reason: String,
    progress: f64,
}

fn write_f64s(w: &mut impl std::io::Write, arr: &[f64]) -> std::io::Result<()> {
    let mut buf = Vec::with_capacity(8 * 65536);
    for block in arr.chunks(65536) {
        buf.clear();
        for v in block {
            buf.extend_from_slice(&v.to_le_bytes());
        }
        w.write_all(&buf)?;
    }
    Ok(())
}

/// Whole blocks at a time (audit M8: eight bytes per call was nine million
/// reads for a 70 MB checkpoint).
fn read_f64s(r: &mut impl std::io::Read, out: &mut [f64]) -> std::io::Result<()> {
    let mut buf = vec![0u8; 8 * 65536];
    for block in out.chunks_mut(65536) {
        let b = &mut buf[..block.len() * 8];
        r.read_exact(b)?;
        for (slot, bytes) in block.iter_mut().zip(b.chunks_exact(8)) {
            let mut a = [0u8; 8];
            a.copy_from_slice(bytes);
            *slot = f64::from_le_bytes(a);
        }
    }
    Ok(())
}

fn checkpoint_write(
    path: &str,
    key: &CkptKey,
    done_r: &[usize],
    acc: &ss_core::analyze::Acc,
) -> std::io::Result<()> {
    use std::io::Write;
    let tmp = format!("{path}.tmp");
    {
        let f = std::fs::File::create(&tmp)?;
        let mut w = std::io::BufWriter::with_capacity(1 << 20, f);
        w.write_all(&CKPT_MAGIC.to_le_bytes())?;
        for v in [key.n as u64, key.radii.len() as u64, key.no as u64, key.graph_fp, key.origins_fp] {
            w.write_all(&v.to_le_bytes())?;
        }
        w.write_all(&key.choice_sample.to_le_bytes())?;
        w.write_all(&key.choice_seed.to_le_bytes())?;
        for r in key.radii {
            w.write_all(&r.to_le_bytes())?;
        }
        for d in done_r {
            w.write_all(&(*d as u64).to_le_bytes())?;
        }
        for arr in [&acc.nc, &acc.td, &acc.ch] {
            write_f64s(&mut w, arr)?;
        }
        w.flush()?;
    }
    // atomic swap: a half-written checkpoint must never be loadable
    std::fs::rename(&tmp, path)
}

fn radii_list(radii: &[f64]) -> String {
    radii.iter().map(|r| format!("R{}", radius_label(*r))).collect::<Vec<_>>().join(", ")
}

fn sampling_words(p: f64) -> String {
    if p >= 1.0 {
        "exact choice".to_string()
    } else {
        format!("choice sampled at {:.0}%", p * 100.0)
    }
}

/// Read a checkpoint for `key`, or say why it belongs to something else.
fn checkpoint_read(
    path: &str,
    key: &CkptKey,
) -> Result<(Vec<usize>, ss_core::analyze::Acc), Rejected> {
    use std::io::Read;
    let rej = |reason: &str, progress: f64| Rejected { reason: reason.to_string(), progress };
    let cut = || rej("the saved file is incomplete", 0.0);
    let f = std::fs::File::open(path).map_err(|_| rej("the saved file could not be opened", 0.0))?;
    let mut r = std::io::BufReader::with_capacity(1 << 20, f);
    let mut b4 = [0u8; 4];
    r.read_exact(&mut b4).map_err(|_| cut())?;
    match u32::from_le_bytes(b4) {
        CKPT_MAGIC => {}
        CKPT_MAGIC_V2 => {
            return Err(rej(
                "it was saved by an earlier version of the app, which did not record \
                 which radii and which network it belonged to, so it cannot be \
                 continued safely",
                0.0,
            ))
        }
        _ => return Err(rej("the saved file is not an analysis this app can read", 0.0)),
    }
    let mut u64s = |count: usize| -> Result<Vec<u64>, Rejected> {
        let mut out = Vec::with_capacity(count);
        let mut b8 = [0u8; 8];
        for _ in 0..count {
            r.read_exact(&mut b8).map_err(|_| cut())?;
            out.push(u64::from_le_bytes(b8));
        }
        Ok(out)
    };
    let h = u64s(7)?;
    // Validate on u64 BEFORE casting `as usize` so a corrupt header on a
    // 32-bit target (armeabi-v7a) cannot wrap 2^32 + 1 down to 1.
    if h[1] == 0 || h[1] > 64 || h[0] == 0 || h[0] > 50_000_000 || h[2] > h[0] {
        return Err(rej("the saved file is damaged", 0.0));
    }
    let (n, nr, no) = (h[0] as usize, h[1] as usize, h[2] as usize);
    let (graph_fp, origins_fp) = (h[3], h[4]);
    let (sample, seed) = (f64::from_bits(h[5]), h[6]);
    let radii: Vec<f64> = u64s(nr)?.into_iter().map(f64::from_bits).collect();
    let raw_done = u64s(nr)?;
    if raw_done.iter().any(|&d| d > h[2]) {
        return Err(rej("the saved file is damaged", 0.0));
    }
    let done: Vec<usize> = raw_done.into_iter().map(|d| d as usize).collect();
    let progress = if no == 0 {
        0.0
    } else {
        done.iter().map(|&d| d.min(no) as f64).sum::<f64>() / (nr as f64 * no as f64)
    };
    // In the order an analyst would look for the cause.
    let same_radii = nr == key.radii.len()
        && radii.iter().zip(key.radii).all(|(a, b)| a.to_bits() == b.to_bits());
    if !same_radii {
        return Err(rej(
            &format!(
                "the radii are different (saved with {}; this run asks for {})",
                radii_list(&radii),
                radii_list(key.radii)
            ),
            progress,
        ));
    }
    if n != key.n {
        return Err(rej(
            &format!(
                "the street network is different ({n} segments when it was saved, {} now) \
                 — the map, the private-roads setting, a gate or a correction has changed",
                key.n
            ),
            progress,
        ));
    }
    if graph_fp != key.graph_fp {
        return Err(rej(
            "the street network has changed since it was saved (the same number of \
             segments, connected differently) — a gate or a correction has probably changed",
            progress,
        ));
    }
    if sample.to_bits() != key.choice_sample.to_bits() || (sample < 1.0 && seed != key.choice_seed) {
        return Err(rej(
            &format!(
                "choice sampling is different (saved with {}; this run asks for {})",
                sampling_words(sample),
                sampling_words(key.choice_sample)
            ),
            progress,
        ));
    }
    if no != key.no || origins_fp != key.origins_fp {
        return Err(rej(
            "the set of streets analysed as origins is different (the study radius \
             changed)",
            progress,
        ));
    }
    if done.iter().any(|&d| d > no) {
        return Err(rej("the saved file is damaged", 0.0));
    }
    let mut acc = ss_core::analyze::Acc::new(n, nr);
    for arr in [&mut acc.nc, &mut acc.td, &mut acc.ch] {
        read_f64s(&mut r, arr).map_err(|_| cut())?;
    }
    Ok((done, acc))
}

/// The next pass: the first radius not yet finished, plus the radii after it
/// that stand at the same origin — up to `per` of them (0 = no limit).
///
/// With every radius at zero this reproduces the old fixed grouping exactly.
/// After a resume it first finishes whatever the saved run left half-done,
/// then starts the untouched radii, so the grouping in force when the
/// checkpoint was written no longer matters: the planner can choose a smaller
/// one from today's free memory (audit C1). Numerically this is the same
/// computation, because radii are independent and every radius still sees
/// every origin exactly once — the resume tests prove it bit for bit.
fn next_pass(done_r: &[usize], no: usize, per: usize) -> Option<(std::ops::Range<usize>, usize)> {
    let nr = done_r.len();
    let per = if per == 0 { nr } else { per };
    let a = done_r.iter().position(|&d| d < no)?;
    let start = done_r[a];
    let mut b = a + 1;
    while b < nr && b - a < per && done_r[b] == start {
        b += 1;
    }
    Some((a..b, start))
}

/// Word-at-a-time mixing (SplitMix64's finaliser). For telling two networks
/// apart, not for security.
struct Fp(u64);

impl Fp {
    fn new() -> Fp {
        Fp(0x243F_6A88_85A3_08D3)
    }
    fn eat(&mut self, x: u64) {
        let mut z = (self.0 ^ x).wrapping_add(0x9E37_79B9_7F4A_7C15);
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        self.0 = z ^ (z >> 31);
    }
}

/// Everything the traversal reads from the graph: geometry, lengths, the
/// connections and their turn costs. Two runs with the same fingerprint are
/// analysing the same network, whatever map, gates or corrections made it.
fn graph_fingerprint(g: &SegGraph) -> u64 {
    let mut h = Fp::new();
    // Engine generation tag: distinguishes continuous-angle Brandes engine (v2)
    // from earlier checkpoint files so stale checkpoints are never silently mixed.
    h.eat(0x5347_0002);
    h.eat(g.segs.len() as u64);
    for s in &g.segs {
        h.eat(s.len.to_bits());
        h.eat(s.poly.len() as u64);
        for p in &s.poly {
            h.eat(p.x.to_bits());
            h.eat(p.y.to_bits());
        }
    }
    for ends in &g.conns {
        for list in ends.iter() {
            h.eat(list.len() as u64);
            for c in list {
                h.eat(c.seg as u64);
                h.eat(c.end as u64);
                h.eat(c.ang.to_bits());
            }
        }
    }
    if g.segs.iter().any(|s| (s.weight - 1.0).abs() > 1e-12) {
        h.eat(0x5747_4854);
        for s in &g.segs {
            h.eat(s.weight.to_bits());
        }
    }
    h.0
}

fn origins_fingerprint(origins: &[u32], weights: &[f32]) -> u64 {
    let mut h = Fp::new();
    h.eat(origins.len() as u64);
    for (o, w) in origins.iter().zip(weights) {
        h.eat(*o as u64);
        h.eat(w.to_bits() as u64);
    }
    h.0
}

/// Hex, not a JSON number: u64 is already used here only as an opaque
/// identity token (never arithmetic), and a JSON number above 2^53 risks
/// losing precision in a reader whose integers are IEEE doubles.
fn fp_hex(fp: u64) -> String {
    format!("{fp:016x}")
}

fn stage_analyze_chunk(opts_json: &str) -> Result<String, String> {
    let mut guard = lock_session();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let opts: serde_json::Value = serde_json::from_str(opts_json).unwrap_or_default();
    let ckpt_path = opts["checkpoint_path"].as_str().unwrap_or("");
    let ckpt_every = (opts["checkpoint_every"].as_u64().unwrap_or(6) as usize).max(1);
    // sub-phase 3a: build the segment map (reported so the UI can show it)
    let mut phase = "traversing";
    if s.seg.is_none() {
        let net = s.net.as_ref().ok_or("no network: run clean first")?;
        let mut built = ss_core::segment::build(net, &s.cfg.params);
        ss_core::segment::apply_weights_and_slope(&mut built, s.zone, &s.cfg.params);
        s.seg = Some(built);
        s.net = None;
        s.partial = None;
        s.published = 0;
        s.chunks_since_ckpt = 0;
        phase = "segment_map";
        // decide the origin set now that the segments exist
        let seg = s.seg.as_ref().unwrap();
        let nseg = seg.segs.len();
        if s.choice_sample >= 1.0 {
            s.origins = (0..nseg as u32).collect();
            s.ch_weights = vec![1.0; nseg];
        } else {
            let in_study =
                ss_core::export::study_flags(&seg.segs, &s.cfg.study_area(s.zone));
            let p = s.choice_sample;
            // SplitMix64: deterministic from the seed, so a study can be
            // reproduced exactly and the manifest can name the seed.
            let mut st = s.choice_seed;
            let mut next = move || {
                st = st.wrapping_add(0x9E37_79B9_7F4A_7C15);
                let mut z = st;
                z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
                z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
                z ^ (z >> 31)
            };
            let mut origins: Vec<u32> = Vec::new();
            let mut buffer_total = 0usize;
            let mut buffer_taken = 0usize;
            for i in 0..nseg {
                if in_study[i] {
                    // always: node count and total depth are this segment's
                    // own and cannot be estimated from anyone else's run
                    origins.push(i as u32);
                } else {
                    buffer_total += 1;
                    if (next() >> 11) as f64 / ((1u64 << 53) as f64) < p {
                        origins.push(i as u32);
                        buffer_taken += 1;
                    }
                }
            }
            // the reciprocal of the rate ACTUALLY achieved, not the one asked
            // for, so the estimate is unbiased for the draw that happened
            let w = if buffer_taken > 0 {
                buffer_total as f32 / buffer_taken as f32
            } else {
                1.0
            };
            let weights: Vec<f32> = origins
                .iter()
                .map(|&o| if in_study[o as usize] { 1.0 } else { w })
                .collect();
            s.origins = origins;
            s.ch_weights = weights;
        }
        s.done_r = vec![0; s.radii.len()];
        s.graph_fp = graph_fingerprint(s.seg.as_ref().unwrap());
        s.origins_fp = origins_fingerprint(&s.origins, &s.ch_weights);
    }
    let seg = s.seg.as_ref().unwrap();
    let n = seg.segs.len();
    // origins may be a sampled subset, so progress counts them, not segments
    let no = s.origins.len();
    let nr = s.radii.len();
    if s.analysis.is_some() {
        return Ok(serde_json::json!({
            "stage": "analyze", "phase": "done", "done": nr * no, "total": nr * no,
            "segments": n, "radii_complete": nr, "complete": true,
        })
        .to_string());
    }
    let key = CkptKey {
        n,
        no,
        graph_fp: s.graph_fp,
        origins_fp: s.origins_fp,
        choice_sample: s.choice_sample,
        choice_seed: s.choice_seed,
        radii: &s.radii,
    };
    // Resume from a milestone save — on the first call of a fresh run only,
    // and only if it is the same computation. A mismatch is REFUSED rather
    // than silently restarted: the app asks the analyst, and the file stays
    // untouched until they decide.
    let mut resumed = false;
    let fresh = s.partial.is_none() && s.done_r.iter().all(|&d| d == 0);
    if fresh && !ckpt_path.is_empty() && std::path::Path::new(ckpt_path).exists() {
        match checkpoint_read(ckpt_path, &key) {
            Ok((done, acc)) => {
                s.done_r = done;
                s.partial = Some(acc);
                resumed = true;
            }
            Err(rej) => {
                return Ok(serde_json::json!({
                    "stage": "analyze",
                    "phase": phase,
                    "checkpoint_rejected": rej.reason,
                    "checkpoint_progress": rej.progress,
                    "done": 0,
                    "total": nr * no,
                    "segments": n,
                    "complete": false,
                })
                .to_string());
            }
        }
    }
    let mut pass = 0..0;
    let mut pass_done = 0usize;
    let mut preview: Vec<serde_json::Value> = Vec::new();
    let mut saved = false;
    // Save now and do nothing else: the app is stopping the run (the analyst
    // left, or iOS is ending a background leg) and wants nothing lost.
    let save_only = opts["checkpoint_now"].as_bool() == Some(true);
    if !save_only {
        if let Some((grp, start)) = next_pass(&s.done_r, no, s.radii_per_pass) {
            let count = (opts["count"].as_u64().unwrap_or(2000) as usize).max(1);
            let end = (start + count).min(no);
            // Batched: this pass traverses only its own radii, so the
            // per-thread audit state — the dominant memory term at
            // metropolitan size — is bounded by the pass, not the radius set.
            let chunk = ss_core::analyze::run_origin_subset_capped(
                seg,
                &s.radii[grp.clone()],
                &s.origins,
                &s.ch_weights,
                start,
                end,
                s.max_threads,
            );
            // NC preview values for this chunk's origins at the first radius.
            // Only a pass that includes radius 0 has them; later passes send
            // none and the live colouring stays as the first pass painted it.
            if grp.start == 0 {
                preview = (start..end)
                    .map(|i| {
                        let o = s.origins[i] as usize;
                        serde_json::json!([o, chunk.nc[o]])
                    })
                    .collect();
            }
            let mut full = s
                .partial
                .take()
                .unwrap_or_else(|| ss_core::analyze::Acc::new(n, nr));
            ss_core::analyze::merge_group(&mut full, &chunk, grp.start, n);
            s.partial = Some(full);
            for r in grp.clone() {
                s.done_r[r] = end;
            }
            s.chunks_since_ckpt += 1;
            pass = grp;
            pass_done = end;
        }
    }
    let complete = !save_only && s.done_r.iter().all(|&d| d >= no);
    let pass_finished = !pass.is_empty() && pass_done >= no;
    let radii_complete = s.done_r.iter().take_while(|&&d| d >= no).count();
    if !ckpt_path.is_empty() {
        // Every N chunks; always when a pass finishes, since losing one would
        // cost a whole pass over every origin; and at the finish line, so an
        // app killed before normalisation writes the results can still
        // recover them without recomputing — the app deletes the file once
        // the results are on disk.
        let due = save_only || complete || pass_finished || s.chunks_since_ckpt >= ckpt_every;
        if due {
            if let Some(acc) = s.partial.as_ref() {
                if checkpoint_write(ckpt_path, &key, &s.done_r, acc).is_ok() {
                    saved = true;
                    s.chunks_since_ckpt = 0;
                }
            }
        }
    }
    // Radii finished and more to come: publish what is ready so the finite
    // radii can be opened while Rn is still running. After a resume this
    // republishes once, so the study on disk matches the checkpoint even if
    // the app died halfway through writing it last time.
    let mut published = 0usize;
    if !complete && !save_only && radii_complete > s.published {
        let pp = opts["payload_path"].as_str().unwrap_or("");
        let bp = opts["results_bin_path"].as_str().unwrap_or("");
        if !pp.is_empty() || !bp.is_empty() {
            // a failed interim publish must never end a good run
            if publish_partial(s, radii_complete, pp, bp).is_ok() {
                s.published = radii_complete;
                published = radii_complete;
            }
        }
    }
    if complete {
        // sub-phase 3c: seal the accumulator into final measures
        let acc = s
            .partial
            .take()
            .unwrap_or_else(|| ss_core::analyze::Acc::new(n, nr));
        let mut analysis = ss_core::analyze::finalize(acc, &s.radii, n);
        // Under sampling, a segment that never ran as an origin has no node
        // count and no total depth of its own — those are not sums over other
        // origins and cannot be estimated. Mark them unknown (NaN, which the
        // payload writes as null) rather than letting them read as zero,
        // which would say "this street reaches nothing".
        if s.origins.len() < n {
            let mut ran = vec![false; n];
            for &o in &s.origins {
                ran[o as usize] = true;
            }
            for r in analysis.per_radius.iter_mut() {
                for i in 0..n {
                    if !ran[i] {
                        r.node_count[i] = f64::NAN;
                        r.total_depth[i] = f64::NAN;
                    }
                }
            }
        }
        s.analysis = Some(analysis);
        phase = "finalising";
    }
    let done_units: usize = s.done_r.iter().map(|&d| d.min(no)).sum();
    Ok(serde_json::json!({
        "stage": "analyze",
        "phase": phase,
        // Work units are radius-origins, so the bar moves monotonically to
        // 100% under any grouping, before and after a resume.
        "done": done_units,
        "total": nr * no,
        "segments": n,
        // the pass this call worked on: radius indices [from, to) and its
        // origin cursor, for "radii 1.5-3 km: 12,345 of 246,398"
        "pass_from": pass.start,
        "pass_to": pass.end,
        "pass_done": pass_done,
        "pass_total": no,
        "radii_complete": radii_complete,
        "complete": complete,
        "resumed": resumed,
        "checkpointed": saved,
        "radii_published": published,
        "nc_preview": preview,
        // Identity of the analysed graph and origin set (§2, add-radii): two
        // sessions with the same fingerprint analysed the same network, so a
        // later session's radii can be unioned with this one's stored results
        // without recomputing them. Always valid once this call returns — the
        // segment map is built unconditionally above.
        "graph_fp": fp_hex(s.graph_fp),
        "origins_fp": fp_hex(s.origins_fp),
    })
    .to_string())
}

fn stage_analyze() -> Result<String, String> {
    let mut guard = lock_session();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    if s.analysis.is_none() {
        let net = s.net.as_ref().ok_or("no network: run clean first")?;
        let mut seg2 = ss_core::segment::build(net, &s.cfg.params);
        ss_core::segment::apply_weights_and_slope(&mut seg2, s.zone, &s.cfg.params);
        let analysis = ss_core::analyze::run(&seg2, &s.radii);
        s.seg = Some(seg2);
        s.analysis = Some(analysis);
    }
    let seg = s.seg.as_ref().unwrap();
    let analysis = s.analysis.as_ref().unwrap();
    s.net = None; // free the graph before building payloads
    let in_study = ss_core::export::study_flags(&seg.segs, &s.cfg.study_area(s.zone));
    let radii_labels: Vec<String> =
        analysis.per_radius.iter().map(|r| radius_label(r.radius)).collect();
    // Counts only. This stage used to return every segment with every raw
    // measure — a full metropolitan payload built, copied across the FFI and
    // decoded in Dart so the caller could read two integers. The app's
    // pipeline only ever used the counts; the real payload is normalize's.
    // Compat path (ss_run_study): the chunked path sets these from the real
    // origin set (which may be sampled); this one always runs every segment.
    if s.graph_fp == 0 {
        let all: Vec<u32> = (0..seg.segs.len() as u32).collect();
        let w = vec![1.0f32; seg.segs.len()];
        s.graph_fp = graph_fingerprint(seg);
        s.origins_fp = origins_fingerprint(&all, &w);
    }
    let out = serde_json::json!({
        "stage": "analyze",
        "radii": radii_labels,
        "counts": {"segments": seg.segs.len(),
                    "in_study": in_study.iter().filter(|&&b| b).count()},
        "graph_fp": fp_hex(s.graph_fp),
        "origins_fp": fp_hex(s.origins_fp),
    })
    .to_string();
    Ok(out)
}

/// results.bin (P3): the payload as flat binary, for fast study opens.
///
/// engine_out.json stays canonical (transfer, cloud, tooling); this sidecar
/// exists because decoding a metropolitan JSON payload costs tens of seconds
/// and a multi-GB transient, while this reads in about a second. Layout,
/// little-endian: magic "SSRB" u32, version u32, n_segments u32, n_radii u32,
/// per radius (label: u8 len + utf8), then per segment: id/name/highway
/// (u16 len + utf8 each, name len 0 = none), length_m f64, in_study u8,
/// n_pts u16, pts (lon f64, lat f64)..., then per radius x 5 values f64 in
/// the order NACH, NAIN, CH, TD, NC — matching what the JSON payload holds.
/// After the segments block: u32 length + JSON bytes for the small
/// non-tabular remainder ({"gates":…,"cleaning":…}) — not worth a binary
/// encoding of its own.
fn write_results_bin(
    path: &str,
    seg: &SegGraph,
    analysis: &AnalysisOutput,
    zone: UtmZone,
    in_study: &[bool],
    trailer: &serde_json::Value,
) -> Result<(), String> {
    use std::io::Write;
    // swapped in whole, like the payload
    let tmp = format!("{path}.tmp");
    let f = std::fs::File::create(&tmp).map_err(|e| format!("results_bin: {e}"))?;
    let mut w = std::io::BufWriter::with_capacity(1 << 20, f);
    let err = |e: std::io::Error| format!("results_bin write: {e}");
    w.write_all(b"SSRB").map_err(err)?;
    w.write_all(&1u32.to_le_bytes()).map_err(err)?;
    w.write_all(&(seg.segs.len() as u32).to_le_bytes()).map_err(err)?;
    w.write_all(&(analysis.per_radius.len() as u32).to_le_bytes()).map_err(err)?;
    for rr in &analysis.per_radius {
        let l = radius_label(rr.radius);
        w.write_all(&[l.len() as u8]).map_err(err)?;
        w.write_all(l.as_bytes()).map_err(err)?;
    }
    let wstr = |w: &mut std::io::BufWriter<std::fs::File>, s: &str| -> Result<(), String> {
        let mut end = s.len().min(u16::MAX as usize);
        while end > 0 && !s.is_char_boundary(end) {
            end -= 1;
        }
        let slice = &s[..end];
        w.write_all(&(slice.len() as u16).to_le_bytes()).map_err(err)?;
        w.write_all(slice.as_bytes()).map_err(err)
    };
    for (i, sg) in seg.segs.iter().enumerate() {
        wstr(&mut w, &sg.id)?;
        wstr(&mut w, sg.name.as_deref().unwrap_or(""))?;
        wstr(&mut w, &sg.highway)?;
        // same roundings as the JSON payload, so the two never disagree
        w.write_all(&((sg.len * 10.0).round() / 10.0).to_le_bytes()).map_err(err)?;
        w.write_all(&[in_study[i] as u8]).map_err(err)?;
        let n_pts = sg.poly.len().min(u16::MAX as usize);
        w.write_all(&(n_pts as u16).to_le_bytes()).map_err(err)?;
        for p in sg.poly.iter().take(n_pts) {
            let (lat, lon) = zone.unproject(*p);
            w.write_all(&((lon * 1e6).round() / 1e6).to_le_bytes()).map_err(err)?;
            w.write_all(&((lat * 1e6).round() / 1e6).to_le_bytes()).map_err(err)?;
        }
        for rr in &analysis.per_radius {
            let (nc, td, ch) = (rr.node_count[i], rr.total_depth[i], rr.choice[i]);
            for v in [
                nach(ch, td),
                nain(nc, td),
                (ch * 1e4).round() / 1e4,
                (td * 1e6).round() / 1e6,
                nc,
            ] {
                w.write_all(&v.to_le_bytes()).map_err(err)?;
            }
        }
    }
    let tj = trailer.to_string();
    w.write_all(&(tj.len() as u32).to_le_bytes()).map_err(err)?;
    w.write_all(tj.as_bytes()).map_err(err)?;
    w.flush().map_err(err)?;
    drop(w);
    std::fs::rename(&tmp, path).map_err(|e| format!("results_bin rename: {e}"))
}

/// Publish the radii finished so far (P5 item 4).
///
/// Rn always sorts last, and Rn is 71-91% of the compute at metropolitan
/// radii, so a run that only writes at the very end makes the analyst wait
/// days for maps that were ready in hours. This seals a COPY of the partial
/// accumulator for the first `done_radii` radii — the ones every origin has
/// finished — and writes the same payload and sidecar the finished run would,
/// listing only those radii. The live accumulator is untouched, so the run
/// carries on unaffected.
fn publish_partial(
    s: &Session,
    done_radii: usize,
    payload_path: &str,
    results_bin_path: &str,
) -> Result<(), String> {
    let seg = s.seg.as_ref().ok_or("no segments")?;
    let acc = s.partial.as_ref().ok_or("no partial")?;
    let n = seg.segs.len();
    let done_radii = done_radii.min(s.radii.len());
    if done_radii == 0 {
        return Ok(());
    }
    // a narrow copy: just the finished radii, so nothing full-width is cloned
    let mut narrow = ss_core::analyze::Acc::new(n, done_radii);
    narrow.nc.copy_from_slice(&acc.nc[..done_radii * n]);
    narrow.td.copy_from_slice(&acc.td[..done_radii * n]);
    narrow.ch.copy_from_slice(&acc.ch[..done_radii * n]);
    let radii = &s.radii[..done_radii];
    let mut analysis = ss_core::analyze::finalize(narrow, radii, n);
    if s.origins.len() < n {
        let mut ran = vec![false; n];
        for &o in &s.origins {
            ran[o as usize] = true;
        }
        for r in analysis.per_radius.iter_mut() {
            for i in 0..n {
                if !ran[i] {
                    r.node_count[i] = f64::NAN;
                    r.total_depth[i] = f64::NAN;
                }
            }
        }
    }
    let in_study = ss_core::export::study_flags(&seg.segs, &s.cfg.study_area(s.zone));

    let mut header = serde_json::Map::new();
    header.insert("stage".into(), "normalize".into());
    header.insert("variant".into(), variant_str(s).into());
    header.insert("epsg".into(), serde_json::json!(s.build.epsg));
    header.insert("gates".into(), serde_json::json!([]));
    header.insert(
        "radii".into(),
        serde_json::json!(analysis.per_radius.iter().map(|r| radius_label(r.radius)).collect::<Vec<_>>()),
    );
    header.insert("cleaning".into(), serde_json::json!(s.summary));
    header.insert(
        "counts".into(),
        serde_json::json!({"segments": n,
                    "in_study": in_study.iter().filter(|&&b| b).count()}),
    );
    // says plainly that more radii are still coming
    header.insert("partial".into(), serde_json::json!(true));
    if s.choice_sample < 1.0 {
        header.insert(
            "choice_sampled".into(),
            serde_json::json!({
                "fraction": s.choice_sample,
                "origins_run": s.origins.len(),
                "of_segments": n,
                "seed": s.choice_seed,
            }),
        );
    }
    header.insert("radii_pending".into(), serde_json::json!(s.radii.len() - done_radii));
    header.insert("graph_fp".into(), serde_json::json!(fp_hex(s.graph_fp)));
    header.insert("origins_fp".into(), serde_json::json!(fp_hex(s.origins_fp)));
    if s.cfg.params.weight_mode != ss_core::model::WeightMode::None {
        header.insert("weight_mode".into(), serde_json::json!(s.cfg.params.weight_mode.as_str()));
    }
    if s.cfg.params.slope.enabled {
        header.insert("slope_enabled".into(), serde_json::json!(true));
        header.insert("slope_strength".into(), serde_json::json!(s.cfg.params.slope.strength));
    }

    // payload first, sidecar second — see stage_normalize for why the order
    // matters
    if !payload_path.is_empty() {
        write_payload_streaming(payload_path, &header, seg, &analysis, s.zone, &in_study, true)?;
    }
    if !results_bin_path.is_empty() {
        let trailer = serde_json::json!({
            "gates": [], "cleaning": s.summary,
            "choice_sampled": header.get("choice_sampled"),
            "graph_fp": header.get("graph_fp"), "origins_fp": header.get("origins_fp"),
        });
        write_results_bin(results_bin_path, seg, &analysis, s.zone, &in_study, &trailer)?;
    }
    Ok(())
}

fn stage_normalize(opts_json: &str) -> Result<String, String> {
    let mut guard = lock_session();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let seg = s.seg.as_ref().ok_or("no segments: run analyze first")?;
    let analysis = s.analysis.as_ref().ok_or("no analysis: run analyze first")?;
    let in_study = ss_core::export::study_flags(&seg.segs, &s.cfg.study_area(s.zone));

    let opts: serde_json::Value = serde_json::from_str(opts_json).unwrap_or_default();
    if let Some(dir) = opts["export_dir"].as_str() {
        use std::path::Path;
        let d = Path::new(dir);
        let _ = std::fs::create_dir_all(d);
        let v = variant_str(s);
        let _ = ss_core::export::write_csv(
            &d.join(format!("results_{v}.csv")), &seg.segs, analysis, &in_study, v);
        let _ = ss_core::export::write_geojson(
            &d.join(format!("results_{v}.geojson")), &seg.segs, analysis, &in_study, s.zone, v);
        let _ = ss_core::export::write_summary(&d.join("summary_stats.csv"), analysis, &in_study);
        let _ = ss_core::export::write_cleaning_log(&d.join("cleaning_log.csv"), &s.log);
        let _ = ss_core::export::write_manifest(
            &d.join("manifest.json"), &s.cfg.params, s.zone,
            (s.cfg.pin_lat, s.cfg.pin_lon), s.cfg.study_radius_m,
            s.cfg.fetch_radius_m(), &s.cfg.radii, &s.summary,
            &s.source, &s.timestamp, seg.segs.len(),
        );
        let _ = std::fs::write(d.join("gates.json"),
            serde_json::to_string_pretty(&s.cfg.gates).unwrap_or_default());
    }

    let gates_out: Vec<serde_json::Value> = s
        .gates_applied
        .iter()
        .map(|g| serde_json::json!({"lat": g.lat, "lon": g.lon, "applied": g.applied}))
        .collect();
    let mut header = serde_json::Map::new();
    header.insert("stage".into(), "normalize".into());
    header.insert("variant".into(), variant_str(s).into());
    header.insert("epsg".into(), serde_json::json!(s.build.epsg));
    header.insert("gates".into(), serde_json::json!(gates_out));
    header.insert(
        "radii".into(),
        serde_json::json!(analysis.per_radius.iter().map(|r| radius_label(r.radius)).collect::<Vec<_>>()),
    );
    header.insert("cleaning".into(), serde_json::json!(s.summary));
    header.insert(
        "counts".into(),
        serde_json::json!({"segments": seg.segs.len(),
                    "in_study": in_study.iter().filter(|&&b| b).count()}),
    );

    // Provenance of a sampled run travels with the study, so no output can
    // quietly present an estimate as exact (P5 item 8).
    if s.choice_sample < 1.0 {
        header.insert(
            "choice_sampled".into(),
            serde_json::json!({
                "fraction": s.choice_sample,
                "origins_run": s.origins.len(),
                "of_segments": seg.segs.len(),
                "seed": s.choice_seed,
                "note": "Choice (CH, and NACH derived from it) is estimated \
from a random sample of origins outside the study area; it is unbiased but \
carries sampling error. Node count and total depth are exact where present \
and absent for segments that were not run.",
            }),
        );
    }

    // Identity of the analysed graph and origin set (§2, add-radii): a later
    // session with the SAME fingerprint analysed the same network, so its
    // radii can be unioned with this study's stored results without
    // recomputing them; a different fingerprint must refuse the merge.
    header.insert("graph_fp".into(), serde_json::json!(fp_hex(s.graph_fp)));
    header.insert("origins_fp".into(), serde_json::json!(fp_hex(s.origins_fp)));
    if s.cfg.params.weight_mode != ss_core::model::WeightMode::None {
        header.insert("weight_mode".into(), serde_json::json!(s.cfg.params.weight_mode.as_str()));
    }
    if s.cfg.params.slope.enabled {
        header.insert("slope_enabled".into(), serde_json::json!(true));
        header.insert("slope_strength".into(), serde_json::json!(s.cfg.params.slope.strength));
    }

    // Streaming path: write the payload straight to disk and hand back only
    // the header. The caller reads the file; nothing metropolitan-sized ever
    // crosses the FFI or sits in Dart as a string.
    //
    // Payload FIRST, sidecar second. The app opens results.bin only when it
    // is at least as new as engine_out.json (a sidecar older than its payload
    // is stale). Written the other way round, every finished study's sidecar
    // was two seconds older than its payload, so the app never used it and
    // decoded the whole JSON on every open — 373 MB for the 246k-segment
    // Manila study (found 2026-09-18).
    if let Some(pp) = opts["payload_path"].as_str() {
        write_payload_streaming(pp, &header, seg, analysis, s.zone, &in_study, true)?;
    }
    if let Some(bp) = opts["results_bin_path"].as_str() {
        let trailer = serde_json::json!({
            "gates": header["gates"], "cleaning": header["cleaning"],
            // carried here too: opening the fast sidecar must not lose the
            // fact that choice was estimated
            "choice_sampled": header.get("choice_sampled"),
            "graph_fp": header["graph_fp"], "origins_fp": header["origins_fp"],
        });
        write_results_bin(bp, seg, analysis, s.zone, &in_study, &trailer)?;
    }
    if let Some(pp) = opts["payload_path"].as_str() {
        header.insert("payload_path".into(), pp.into());
        return Ok(serde_json::Value::Object(header).to_string());
    }

    let mut full = header;
    full.insert("segments".into(),
        serde_json::json!(seg_features(seg, analysis, s.zone, &in_study, true)));
    Ok(serde_json::Value::Object(full).to_string())
}

unsafe fn cstr<'a>(p: *const c_char) -> std::borrow::Cow<'a, str> {
    // audit L1: the app never passes null, but a null here would be a crash
    // rather than a readable error
    if p.is_null() {
        return std::borrow::Cow::Borrowed("");
    }
    CStr::from_ptr(p).to_string_lossy()
}

fn ret(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{\"error\":\"nul in output\"}").unwrap())
        .into_raw()
}

/// # Safety
/// Pointers must be valid NUL-terminated UTF-8 C strings.
#[no_mangle]
pub unsafe extern "C" fn ss_stage_load(cfg: *const c_char, extract: *const c_char) -> *mut c_char {
    let (c, e) = (cstr(cfg), cstr(extract));
    ret(guarded(|| stage_load(&c, &e)))
}

/// # Safety
/// Returns a heap string to free with ss_free_string.
#[no_mangle]
pub unsafe extern "C" fn ss_stage_clean() -> *mut c_char {
    ret(guarded(stage_clean))
}

/// # Safety
/// Returns a heap string to free with ss_free_string.
#[no_mangle]
pub unsafe extern "C" fn ss_stage_analyze() -> *mut c_char {
    ret(guarded(stage_analyze))
}

/// # Safety
/// opts must be a valid NUL-terminated UTF-8 C string (JSON: {"count": N}).
#[no_mangle]
pub unsafe extern "C" fn ss_stage_analyze_chunk(opts: *const c_char) -> *mut c_char {
    let o = cstr(opts);
    ret(guarded(|| stage_analyze_chunk(&o)))
}

/// # Safety
/// opts must be a valid NUL-terminated UTF-8 C string (JSON, may be "{}").
#[no_mangle]
pub unsafe extern "C" fn ss_stage_normalize(opts: *const c_char) -> *mut c_char {
    let o = cstr(opts);
    ret(guarded(|| stage_normalize(&o)))
}

/// # Safety
/// No arguments.
/// Orient each segment along the direction of travel and drop the repeated
/// junction point, so a drawn route follows the streets instead of slashing
/// back to a segment's far end (field report 2026-08-22).
fn route_coords(
    r: &ss_core::analyze::Route,
    g: &SegGraph,
    zone: UtmZone,
) -> Vec<serde_json::Value> {
    let mut pts: Vec<ss_core::geo::Pt> = Vec::new();
    for (k, &i) in r.segs.iter().enumerate() {
        let poly = &g.segs[i].poly;
        let ordered: Vec<ss_core::geo::Pt> = if r.entry_ends[k] == 0 {
            poly.clone()
        } else {
            poly.iter().rev().copied().collect()
        };
        for p in ordered {
            if pts.last().map(|l| l.dist(&p) > 0.01).unwrap_or(true) {
                pts.push(p);
            }
        }
    }
    pts.iter()
        .map(|p| {
            let (lat, lon) = zone.unproject(*p);
            serde_json::json!([(lon * 1e6).round() / 1e6, (lat * 1e6).round() / 1e6])
        })
        .collect()
}

/// Trace a least-angle route between two tapped points, or (depth_only) the
/// angular depth of every segment from one tap. Uses the session's segment
/// graph, so it reflects the same cleaning, corrections and gates the
/// analysis used. Spec §8.5.
fn stage_route(opts_json: &str) -> Result<String, String> {
    let mut guard = lock_session();
    let s = guard.as_mut().ok_or("no session: run the analysis first")?;
    if s.seg.is_none() {
        let net = s.net.as_ref().ok_or("no network: run cleanup first")?;
        s.seg = Some(ss_core::segment::build(net, &s.cfg.params));
    }
    let g = s.seg.as_ref().unwrap();
    let o: serde_json::Value = serde_json::from_str(opts_json).unwrap_or_default();
    let depth_only = o["depth_only"].as_bool().unwrap_or(false);
    let pick = |lat: f64, lon: f64| -> Option<usize> {
        let p = s.zone.project(lat, lon);
        let mut best: Option<(usize, f64)> = None;
        for (i, sg) in g.segs.iter().enumerate() {
            let (d, _, _, _) = ss_core::geo::project_to_polyline(p, &sg.poly);
            if best.map(|(_, bd)| d < bd).unwrap_or(true) {
                best = Some((i, d));
            }
        }
        best.map(|(i, _)| i)
    };
    let from = pick(
        o["from_lat"].as_f64().ok_or("from_lat required")?,
        o["from_lon"].as_f64().ok_or("from_lon required")?,
    )
    .ok_or("no street near the start point")?;
    if depth_only {
        let d = ss_core::analyze::depth_from(g, from);
        let vals: Vec<serde_json::Value> = d
            .iter()
            .map(|v| {
                if v.is_finite() {
                    serde_json::json!((v * 1000.0).round() / 1000.0)
                } else {
                    serde_json::Value::Null
                }
            })
            .collect();
        return Ok(serde_json::json!({"mode": "depth", "from": from, "depth": vals}).to_string());
    }
    let to = pick(
        o["to_lat"].as_f64().ok_or("to_lat required")?,
        o["to_lon"].as_f64().ok_or("to_lon required")?,
    )
    .ok_or("no street near the end point")?;
    let r = ss_core::analyze::route(g, from, to)
        .ok_or("no route between those streets on this network")?;
    // route geometry in lat/lon for the map
    let coords = route_coords(&r, g, s.zone);
    // The metric-shortest route for comparison: when the two disagree the
    // analyst can see WHY the least-angle route went the way it did, and an
    // absurd difference points at a broken graph rather than at the method.
    let metric = ss_core::analyze::route_metric(g, from, to);
    let mut out = serde_json::json!({
        "mode": "route",
        "from": from,
        "to": to,
        "segments": r.segs,
        "turns": (r.turns * 100.0).round() / 100.0,
        "degrees": (r.turns * 90.0).round(),
        "length_m": r.length_m.round(),
        "steps": r.segs.len(),
        "coords": coords,
    });
    if let Some(m) = metric {
        out["metric"] = serde_json::json!({
            "turns": (m.turns * 100.0).round() / 100.0,
            "degrees": (m.turns * 90.0).round(),
            "length_m": m.length_m.round(),
            "steps": m.segs.len(),
            "coords": route_coords(&m, g, s.zone),
        });
    }
    Ok(out.to_string())
}

/// # Safety
/// `opts` must be a valid NUL-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn ss_route(opts: *const c_char) -> *mut c_char {
    let o = cstr(opts);
    ret(guarded(|| stage_route(&o)))
}

#[no_mangle]
pub unsafe extern "C" fn ss_stage_free() -> *mut c_char {
    ret(guarded(|| {
        *lock_session() = None;
        Ok("{\"ok\":true}".to_string())
    }))
}

/// Original single-shot pipeline (compat + tests).
/// # Safety
/// Both pointers must be valid NUL-terminated UTF-8 C strings.
#[no_mangle]
pub unsafe extern "C" fn ss_run_study(
    config_json: *const c_char,
    extract_json: *const c_char,
) -> *mut c_char {
    let cfg = cstr(config_json);
    let ext = cstr(extract_json);
    ret(guarded(|| {
        stage_load(&cfg, &ext)?;
        stage_clean()?;
        stage_analyze()?;
        let cfg_v: serde_json::Value = serde_json::from_str(&cfg).unwrap_or_default();
        let opts = serde_json::json!({"export_dir": cfg_v["export_dir"]}).to_string();
        let out = stage_normalize(&opts);
        *lock_session() = None;
        out
    }))
}

/// # Safety
/// Must only be called once, with a pointer returned by an ss_* function.
#[no_mangle]
pub unsafe extern "C" fn ss_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The engine session is a process-wide singleton, so the tests that drive
    /// a whole pipeline have to take turns; cargo runs them in parallel by
    /// default and they would otherwise clobber each other's session.
    static PIPELINE: Mutex<()> = Mutex::new(());

    /// End-to-end: the chunked pipeline with radius batching produces the
    /// EXACT payload the single-pass pipeline does, on a real fixture —
    /// including checkpoint-free resume across group boundaries.
    #[test]
    fn batched_chunked_pipeline_matches_single_pass() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = std::fs::read_to_string(
            concat!(env!("CARGO_MANIFEST_DIR"), "/../../tools/fixtures-grid.json"),
        )
        .expect("grid fixture");
        let run = |rpp: u64| -> String {
            let cfg = serde_json::json!({
                "pin_lat": 14.42, "pin_lon": 121.02,
                "study_radius_m": 400.0,
                "radii": [100.0, 250.0, 400.0],
                "include_rn": true,
                "radii_per_pass": rpp,
            })
            .to_string();
            stage_load(&cfg, &extract).unwrap();
            stage_clean().unwrap();
            loop {
                let out = stage_analyze_chunk("{\"count\": 3}").unwrap();
                let v: serde_json::Value = serde_json::from_str(&out).unwrap();
                if v["complete"] == true {
                    break;
                }
            }
            let payload = stage_normalize("{}").unwrap();
            *SESSION.lock().unwrap() = None;
            payload
        };
        let single = run(0);
        for rpp in [1u64, 2, 3] {
            assert_eq!(single, run(rpp), "radii_per_pass={rpp} diverged");
        }
    }

    /// A radius group finishing must leave a payload that is a VALID study of
    /// the radii done so far — that is the whole point of item 4 — and the
    /// final payload must still carry every radius.
    #[test]
    fn partial_publish_after_each_radius_group() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = std::fs::read_to_string(
            concat!(env!("CARGO_MANIFEST_DIR"), "/../../tools/fixtures-grid.json"),
        )
        .expect("grid fixture");
        let dir = std::env::temp_dir().join("ss_partial_test");
        let _ = std::fs::create_dir_all(&dir);
        let payload = dir.join("engine_out.json");
        let cfg = serde_json::json!({
            "pin_lat": 14.42, "pin_lon": 121.02,
            "study_radius_m": 400.0,
            "radii": [100.0, 250.0, 400.0],
            "include_rn": true,
            "radii_per_pass": 1,   // four groups, so three interim publishes
        })
        .to_string();
        stage_load(&cfg, &extract).unwrap();
        stage_clean().unwrap();
        let opts = serde_json::json!({"count": 3, "payload_path": payload}).to_string();
        let mut seen: Vec<usize> = Vec::new();
        loop {
            let out = stage_analyze_chunk(&opts).unwrap();
            let v: serde_json::Value = serde_json::from_str(&out).unwrap();
            let pubd = v["radii_published"].as_u64().unwrap_or(0) as usize;
            if pubd > 0 {
                // whatever is on disk right now must parse, and list exactly
                // the radii claimed
                let f: serde_json::Value =
                    serde_json::from_str(&std::fs::read_to_string(&payload).unwrap()).unwrap();
                assert_eq!(f["radii"].as_array().unwrap().len(), pubd, "radii listed");
                assert_eq!(f["partial"], serde_json::json!(true), "flagged partial");
                assert!(f["segments"].as_array().unwrap().len() > 0, "has segments");
                seen.push(pubd);
            }
            if v["complete"] == true {
                break;
            }
        }
        assert_eq!(seen, vec![1, 2, 3], "published after each group but the last");
        // and the final payload carries all four radii, unflagged
        let final_out = stage_normalize(
            &serde_json::json!({"payload_path": payload}).to_string(),
        )
        .unwrap();
        let fv: serde_json::Value = serde_json::from_str(&final_out).unwrap();
        assert_eq!(fv["radii"].as_array().unwrap().len(), 4);
        assert!(fv.get("partial").is_none(), "final is not partial");
        *SESSION.lock().unwrap() = None;
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Streaming the extract must build the IDENTICAL network to parsing it
    /// whole — same segments, same counts, same measures. It is the same
    /// algorithm fed from a different place, and this is what says so.
    #[test]
    fn streamed_extract_matches_parsed() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tools/fixtures-grid.json");
        let extract = std::fs::read_to_string(path).expect("grid fixture");
        let base = serde_json::json!({
            "pin_lat": 14.42, "pin_lon": 121.02,
            "study_radius_m": 400.0,
            "radii": [100.0, 250.0, 400.0],
            "include_rn": true,
        });
        let run = |cfg: String, ex: &str| -> String {
            stage_load(&cfg, ex).unwrap();
            stage_clean().unwrap();
            loop {
                let out = stage_analyze_chunk("{\"count\": 5}").unwrap();
                let v: serde_json::Value = serde_json::from_str(&out).unwrap();
                if v["complete"] == true {
                    break;
                }
            }
            let p = stage_normalize("{}").unwrap();
            *SESSION.lock().unwrap() = None;
            p
        };
        // parsed whole, the way an in-memory caller does it
        let parsed = run(base.to_string(), &extract);
        // streamed off disk, the way the app does it
        let mut streamed_cfg = base.clone();
        streamed_cfg["extract_path"] = serde_json::json!(path);
        let streamed = run(streamed_cfg.to_string(), "");
        assert_eq!(parsed, streamed, "streamed load diverged from parsed load");
    }

    /// Sampling, through the whole pipeline: it must run fewer origins, say
    /// so in the payload, keep every in-study segment exact (their node count
    /// and total depth are their own), and leave unrun buffer segments
    /// unknown rather than zero.
    #[test]
    fn sampled_run_is_labelled_and_keeps_in_study_exact() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = std::fs::read_to_string(
            concat!(env!("CARGO_MANIFEST_DIR"), "/../../tools/fixtures-grid.json"),
        )
        .expect("grid fixture");
        // a small study radius, so most of the fixture is buffer and there is
        // something to sample
        let cfg = |sample: Option<f64>| {
            let mut c = serde_json::json!({
                "pin_lat": 14.42, "pin_lon": 121.02,
                "study_radius_m": 150.0,
                "radii": [250.0],
                "include_rn": true,
            });
            if let Some(p) = sample {
                c["choice_sample"] = serde_json::json!(p);
                c["choice_sample_seed"] = serde_json::json!(7u64);
            }
            c.to_string()
        };
        let run = |cfg: String| -> serde_json::Value {
            stage_load(&cfg, &extract).unwrap();
            stage_clean().unwrap();
            let mut total: u64;
            loop {
                let out = stage_analyze_chunk("{\"count\": 4}").unwrap();
                let v: serde_json::Value = serde_json::from_str(&out).unwrap();
                total = v["total"].as_u64().unwrap();
                if v["complete"] == true {
                    break;
                }
            }
            let mut p: serde_json::Value =
                serde_json::from_str(&stage_normalize("{}").unwrap()).unwrap();
            p["_work_units"] = serde_json::json!(total);
            *SESSION.lock().unwrap() = None;
            p
        };

        let exact = run(cfg(None));
        let sampled = run(cfg(Some(0.5)));

        // it ran strictly fewer origins
        assert!(sampled["_work_units"].as_u64().unwrap() < exact["_work_units"].as_u64().unwrap(),
            "sampling must run fewer origins");
        // and it says so, with the seed, so the run can be reproduced
        let prov = &sampled["choice_sampled"];
        assert_eq!(prov["fraction"], serde_json::json!(0.5));
        assert_eq!(prov["seed"], serde_json::json!(7u64));
        assert!(exact.get("choice_sampled").is_none(), "an exact run claims nothing");

        // in-study segments keep EXACT node count and total depth
        let segs_e = exact["segments"].as_array().unwrap();
        let segs_s = sampled["segments"].as_array().unwrap();
        assert_eq!(segs_e.len(), segs_s.len());
        let mut checked = 0;
        for (a, b) in segs_e.iter().zip(segs_s.iter()) {
            let pa = &a["props"];
            let pb = &b["props"];
            if pa["in_study_area"] == serde_json::json!(true) {
                assert_eq!(pa["NC_Rn"], pb["NC_Rn"], "in-study node count must be exact");
                assert_eq!(pa["TD_Rn"], pb["TD_Rn"], "in-study total depth must be exact");
                checked += 1;
            }
        }
        assert!(checked > 0, "fixture gave no in-study segments to check");
    }

    // ---- resume (audit C1) -------------------------------------------------

    fn fixture(name: &str) -> String {
        std::fs::read_to_string(format!(
            "{}/../../tools/fixtures-{name}.json",
            env!("CARGO_MANIFEST_DIR")
        ))
        .expect("fixture")
    }

    fn study_cfg(radii: &[f64], per: u64, extra: serde_json::Value) -> String {
        let mut c = serde_json::json!({
            "pin_lat": 14.42, "pin_lon": 121.02,
            "study_radius_m": 400.0,
            "radii": radii,
            "include_rn": true,
            "radii_per_pass": per,
        });
        if let serde_json::Value::Object(m) = extra {
            for (k, v) in m {
                c[k] = v;
            }
        }
        c.to_string()
    }

    fn open_session(cfg: &str, extract: &str) {
        stage_load(cfg, extract).unwrap();
        stage_clean().unwrap();
    }

    fn chunk(opts: serde_json::Value) -> serde_json::Value {
        serde_json::from_str(&stage_analyze_chunk(&opts.to_string()).unwrap()).unwrap()
    }

    /// Run the analysis to the end with these chunk options, normalise, and
    /// close the session. Returns the payload, the thing that must not move.
    fn finish(opts: serde_json::Value) -> String {
        loop {
            let v = chunk(opts.clone());
            assert!(v.get("checkpoint_rejected").is_none(), "unexpected rejection: {v}");
            if v["complete"] == true {
                break;
            }
        }
        let p = stage_normalize("{}").unwrap();
        *SESSION.lock().unwrap() = None;
        p
    }

    fn tmp_dir(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("ss_{name}_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn next_pass_regroups_from_any_state() {
        // fresh: the old fixed grouping, exactly
        assert_eq!(next_pass(&[0, 0, 0, 0], 10, 0), Some((0..4, 0)));
        assert_eq!(next_pass(&[0, 0, 0, 0], 10, 3), Some((0..3, 0)));
        assert_eq!(next_pass(&[10, 10, 10, 0], 10, 3), Some((3..4, 0)));
        // saved under groups of 2, half way through the second group,
        // resumed under groups of 3: finish the half-done pair first, from
        // where it stopped, then the untouched radii from the start
        let saved = [10, 10, 6, 6, 0, 0, 0];
        assert_eq!(next_pass(&saved, 10, 3), Some((2..4, 6)));
        assert_eq!(next_pass(&[10, 10, 10, 10, 0, 0, 0], 10, 3), Some((4..7, 0)));
        // resumed under groups of 1: the half-done pair splits, each from 6
        assert_eq!(next_pass(&saved, 10, 1), Some((2..3, 6)));
        assert_eq!(next_pass(&[10, 10, 10, 6, 0, 0, 0], 10, 1), Some((3..4, 6)));
        // everything done
        assert_eq!(next_pass(&[10, 10], 10, 0), None);
    }

    /// THE C1 proof. A run saved under one radius grouping and resumed under
    /// another — at many interruption points, with saves every chunk and with
    /// chunks lost since the last save — produces the IDENTICAL payload to a
    /// single uninterrupted pass. Before the fix, a different grouping on
    /// resume counted some radii twice.
    #[test]
    fn resume_under_any_grouping_matches_single_pass() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = fixture("irregular"); // cyclic, so choice has alternatives
        let radii = [100.0, 250.0, 400.0];
        open_session(&study_cfg(&radii, 0, serde_json::json!({})), &extract);
        let one_shot = finish(serde_json::json!({"count": 3}));
        let dir = tmp_dir("resume_groupings");
        let ck = dir.join("analysis.ckpt");
        let ck_s = ck.to_str().unwrap();
        let mut resumed_runs = 0;
        for every in [1u64, 4] {
            for p1 in [0u64, 1, 2, 3] {
                for p2 in [0u64, 1, 2, 3] {
                    for stop_after in [1usize, 5, 11, 23, 41] {
                        let _ = std::fs::remove_file(&ck);
                        let opts = serde_json::json!({
                            "count": 3, "checkpoint_path": ck_s, "checkpoint_every": every,
                        });
                        // first attempt: stopped dead after `stop_after` chunks,
                        // as a jetsam kill would — nothing else is written
                        open_session(&study_cfg(&radii, p1, serde_json::json!({})), &extract);
                        for _ in 0..stop_after {
                            if chunk(opts.clone())["complete"] == true {
                                break;
                            }
                        }
                        *SESSION.lock().unwrap() = None;
                        let had_ckpt = ck.exists();
                        // second attempt, planned for different free memory
                        open_session(&study_cfg(&radii, p2, serde_json::json!({})), &extract);
                        let first = chunk(opts.clone());
                        assert!(first.get("checkpoint_rejected").is_none(), "{first}");
                        assert_eq!(first["resumed"] == true, had_ckpt, "resumed iff a save existed");
                        if had_ckpt {
                            resumed_runs += 1;
                        }
                        let payload = if first["complete"] == true {
                            let p = stage_normalize("{}").unwrap();
                            *SESSION.lock().unwrap() = None;
                            p
                        } else {
                            finish(opts.clone())
                        };
                        assert_eq!(
                            payload, one_shot,
                            "every={every} saved-per={p1} resumed-per={p2} stop={stop_after}"
                        );
                    }
                }
            }
        }
        assert!(resumed_runs > 100, "only {resumed_runs} runs actually resumed");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// THE add-radii proof (§2). Radii computed in two INDEPENDENT, freshly
    /// opened sessions — not a resume, no shared state at all — union into
    /// exactly the same per-segment values a single session computing every
    /// radius together would produce. This is the guarantee the app's
    /// add-radii merge (lib/radii_merge.dart) relies on: it unions two
    /// sessions' already-finalised per-radius columns and recomputes nothing,
    /// so it is only exact if two independent builds of the same network
    /// agree bit for bit — which is also what graph_fp/origins_fp exist to
    /// verify before the app trusts a merge.
    #[test]
    fn add_radii_from_independent_sessions_matches_one_shot() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = fixture("irregular"); // cyclic, so choice has alternatives

        // The base study already has Rn; adding radii asks only for the new
        // finite ones — exactly how the app's add-radii session is built.
        open_session(
            &study_cfg(&[100.0, 250.0, 400.0], 0, serde_json::json!({"include_rn": true})),
            &extract,
        );
        let one_shot: serde_json::Value =
            serde_json::from_str(&finish(serde_json::json!({"count": 3}))).unwrap();

        open_session(
            &study_cfg(&[100.0, 250.0], 0, serde_json::json!({"include_rn": true})),
            &extract,
        );
        let study_a: serde_json::Value =
            serde_json::from_str(&finish(serde_json::json!({"count": 3}))).unwrap();

        open_session(
            &study_cfg(&[400.0], 0, serde_json::json!({"include_rn": false})),
            &extract,
        );
        let study_b: serde_json::Value =
            serde_json::from_str(&finish(serde_json::json!({"count": 3}))).unwrap();

        // The premise add-radii relies on: opening the same network twice,
        // independently, gives the same graph and the same origin set, bit
        // for bit, every time.
        assert_eq!(study_a["graph_fp"], study_b["graph_fp"]);
        assert_eq!(study_a["graph_fp"], one_shot["graph_fp"]);
        assert_eq!(study_a["origins_fp"], study_b["origins_fp"]);
        assert_eq!(study_a["origins_fp"], one_shot["origins_fp"]);
        assert_ne!(study_a["graph_fp"].as_str().unwrap(), "0000000000000000");

        let segs_a = study_a["segments"].as_array().unwrap();
        let segs_b = study_b["segments"].as_array().unwrap();
        let segs_1 = one_shot["segments"].as_array().unwrap();
        assert_eq!(segs_a.len(), segs_1.len());
        assert_eq!(segs_b.len(), segs_1.len());

        let labels_a = ["100", "250", "n"]; // study_a's own radii, Rn included
        let labels_b = ["400"]; // the radii being added
        let measures = ["NACH_R", "NAIN_R", "CH_R", "TD_R", "NC_R"];
        let mut checked = 0;
        for i in 0..segs_1.len() {
            let (pa, pb, p1) = (&segs_a[i]["props"], &segs_b[i]["props"], &segs_1[i]["props"]);
            assert_eq!(pa["segment_id"], p1["segment_id"], "segment order must match at {i}");
            assert_eq!(pb["segment_id"], p1["segment_id"], "segment order must match at {i}");
            for l in labels_a {
                for m in measures {
                    let k = format!("{m}{l}");
                    assert_eq!(pa[&k], p1[&k], "seg {i} key {k} (from the base study)");
                    checked += 1;
                }
            }
            for l in labels_b {
                for m in measures {
                    let k = format!("{m}{l}");
                    assert_eq!(pb[&k], p1[&k], "seg {i} key {k} (from the added radius)");
                    checked += 1;
                }
            }
        }
        assert!(checked > 0, "fixture gave nothing to check");
    }

    /// A checkpoint made for something else is REFUSED, with a reason the
    /// analyst can act on, and left exactly as it was — never silently
    /// restarted over. Each case here used to be accepted: SSC2 checked only
    /// the number of radii and segments.
    #[test]
    fn checkpoint_refuses_a_different_computation() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = fixture("irregular");
        let dir = tmp_dir("resume_refusals");
        let ck = dir.join("analysis.ckpt");
        let opts = serde_json::json!({
            "count": 3, "checkpoint_path": ck.to_str().unwrap(), "checkpoint_every": 1,
        });
        open_session(&study_cfg(&[100.0, 250.0, 400.0], 0, serde_json::json!({})), &extract);
        for _ in 0..4 {
            chunk(opts.clone());
        }
        *SESSION.lock().unwrap() = None;
        let before = std::fs::read(&ck).unwrap();
        let refused = |cfg: String, needle: &str| {
            open_session(&cfg, &extract);
            let v = chunk(opts.clone());
            *SESSION.lock().unwrap() = None;
            let why = v["checkpoint_rejected"].as_str().unwrap_or_else(|| panic!("accepted: {v}"));
            assert!(why.contains(needle), "{needle:?} not in {why:?}");
            assert!(v["checkpoint_progress"].as_f64().unwrap() > 0.0, "says how far it got");
            assert_eq!(v["complete"], false);
            assert_eq!(std::fs::read(&ck).unwrap(), before, "the saved file must be untouched");
        };
        // the same NUMBER of radii, one of them different
        refused(study_cfg(&[100.0, 300.0, 400.0], 0, serde_json::json!({})), "radii");
        // the same radii on a different network: a gate on the first street
        let v: serde_json::Value = serde_json::from_str(&extract).unwrap();
        let first_way = &v["ways"][0]["nodes"];
        let node = |id: &serde_json::Value| {
            v["nodes"].as_array().unwrap().iter().find(|n| n["id"] == *id).unwrap().clone()
        };
        let (a, b) = (node(&first_way[0]), node(&first_way[1]));
        let gate = serde_json::json!([{
            "lat": (a["lat"].as_f64().unwrap() + b["lat"].as_f64().unwrap()) / 2.0,
            "lon": (a["lon"].as_f64().unwrap() + b["lon"].as_f64().unwrap()) / 2.0,
        }]);
        refused(
            study_cfg(&[100.0, 250.0, 400.0], 0, serde_json::json!({"gates": gate})),
            "network",
        );
        // the same network and radii, choice sampled this time
        refused(
            study_cfg(
                &[100.0, 250.0, 400.0],
                0,
                serde_json::json!({"choice_sample": 0.5, "choice_sample_seed": 7}),
            ),
            "sampling",
        );
        // a file from before this format
        let old = dir.join("old.ckpt");
        let mut bytes = CKPT_MAGIC_V2.to_le_bytes().to_vec();
        bytes.extend_from_slice(&[0u8; 64]);
        std::fs::write(&old, &bytes).unwrap();
        open_session(&study_cfg(&[100.0, 250.0, 400.0], 0, serde_json::json!({})), &extract);
        let v = chunk(serde_json::json!({"count": 3, "checkpoint_path": old.to_str().unwrap()}));
        *SESSION.lock().unwrap() = None;
        assert!(v["checkpoint_rejected"].as_str().unwrap().contains("earlier version"), "{v}");
        // and once the analyst chooses to start over (the app deletes the
        // file), the same call simply begins from zero
        std::fs::remove_file(&ck).unwrap();
        open_session(&study_cfg(&[100.0, 300.0, 400.0], 0, serde_json::json!({})), &extract);
        let v = chunk(opts.clone());
        *SESSION.lock().unwrap() = None;
        assert!(v.get("checkpoint_rejected").is_none() && v["resumed"] == false, "{v}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Stopping on purpose — the analyst leaves, or iOS ends a background leg
    /// — saves everything done so far without computing anything more.
    #[test]
    fn checkpoint_now_saves_without_computing() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = fixture("irregular");
        let radii = [100.0, 250.0, 400.0];
        let dir = tmp_dir("ckpt_now");
        let ck = dir.join("analysis.ckpt");
        let ck_s = ck.to_str().unwrap();
        open_session(&study_cfg(&radii, 0, serde_json::json!({})), &extract);
        let quiet = serde_json::json!({"count": 3, "checkpoint_path": ck_s, "checkpoint_every": 1000});
        let mut done = 0;
        for _ in 0..2 {
            done = chunk(quiet.clone())["done"].as_u64().unwrap();
        }
        assert!(!ck.exists(), "nothing saved yet");
        let v = chunk(serde_json::json!({"checkpoint_now": true, "checkpoint_path": ck_s}));
        assert_eq!(v["checkpointed"], true);
        assert_eq!(v["done"].as_u64().unwrap(), done, "saving computed nothing");
        *SESSION.lock().unwrap() = None;
        open_session(&study_cfg(&radii, 0, serde_json::json!({})), &extract);
        let v = chunk(quiet.clone());
        assert_eq!(v["resumed"], true);
        let payload = finish(quiet);
        open_session(&study_cfg(&radii, 0, serde_json::json!({})), &extract);
        assert_eq!(payload, finish(serde_json::json!({"count": 3})));
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// The finished analysis is saved too, so an app killed between the last
    /// chunk and normalisation recovers it without recomputing anything.
    #[test]
    fn a_finished_analysis_survives_until_its_results_are_written() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let extract = fixture("irregular");
        let radii = [100.0, 250.0, 400.0];
        let dir = tmp_dir("ckpt_final");
        let ck = dir.join("analysis.ckpt");
        let opts = serde_json::json!({"count": 50, "checkpoint_path": ck.to_str().unwrap()});
        open_session(&study_cfg(&radii, 0, serde_json::json!({})), &extract);
        let expected = finish(opts.clone());
        assert!(ck.exists(), "the finish line is saved");
        open_session(&study_cfg(&radii, 2, serde_json::json!({})), &extract);
        let v = chunk(opts.clone());
        assert_eq!(v["resumed"], true);
        assert_eq!(v["complete"], true, "nothing left to compute");
        let p = stage_normalize("{}").unwrap();
        *SESSION.lock().unwrap() = None;
        assert_eq!(p, expected);
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// The app reads the checkpoint header to show "Interrupted — 32% done".
    /// This pins the layout to a committed fixture that the app's own test
    /// reads (app/test/study_store_test.dart), so the two cannot drift.
    /// Regenerate deliberately with SS_WRITE_FIXTURES=1.
    #[test]
    fn checkpoint_v3_layout_matches_the_app_fixture() {
        let radii = [400.0, f64::INFINITY];
        let key = CkptKey {
            n: 3,
            no: 3,
            graph_fp: 0x0123_4567_89AB_CDEF,
            origins_fp: 0xFEDC_BA98_7654_3210,
            choice_sample: 1.0,
            choice_seed: 0x5EED_1234,
            radii: &radii,
        };
        let acc = ss_core::analyze::Acc {
            nc: vec![1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
            td: vec![0.5, 1.5, 2.5, 3.5, 4.5, 5.5],
            ch: vec![0.0, 2.0, 0.0, 4.0, 0.0, 6.0],
        };
        let dir = tmp_dir("ckpt_layout");
        let p = dir.join("x.ckpt");
        checkpoint_write(p.to_str().unwrap(), &key, &[3, 1], &acc).unwrap();
        let bytes = std::fs::read(&p).unwrap();
        let fx = concat!(env!("CARGO_MANIFEST_DIR"), "/../../app/test/fixtures/ckpt_v3.bin");
        if std::env::var("SS_WRITE_FIXTURES").is_ok() {
            std::fs::write(fx, &bytes).unwrap();
        }
        assert_eq!(
            bytes,
            std::fs::read(fx).expect("fixture missing: run once with SS_WRITE_FIXTURES=1"),
            "checkpoint layout changed: update lib/study_store.dart, then regenerate"
        );
        // and it reads back as itself
        let (done, back) = checkpoint_read(p.to_str().unwrap(), &key).ok().unwrap();
        assert_eq!(done, vec![3, 1]);
        assert_eq!(back.ch, acc.ch);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn error_paths_are_json() {
        // P30 / round 42: this clears the process-wide session, so it must
        // take its turn like every other test that touches the session.
        // Without the guard it could empty the session in the middle of
        // another test — between that test's open_session and its next
        // stage — which is exactly how
        // `a_finished_analysis_survives_until_its_results_are_written` failed
        // once on the Intel slice under load (its chunk found no session)
        // and passed alone.
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        *SESSION.lock().unwrap() = None;
        let out = guarded(stage_clean);
        assert!(out.contains("error"), "{out}");
    }

    #[test]
    fn panics_are_trapped() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        let out = guarded(|| -> Result<String, String> { panic!("boom {}", 42) });
        assert!(out.contains("engine panic"), "{out}");
        assert!(out.contains("boom"), "{out}");
    }

    #[test]
    fn ffi_pedestrian_squares_and_sampled_partial_publish_parity() {
        let _guard = PIPELINE.lock().unwrap_or_else(|e| e.into_inner());
        // 1. Pedestrian square fixture through FFI emits R-AREA marks & summary
        let lat0 = 0.0;
        let lon0 = 101.0;
        let ll = |x: f64, y: f64| -> (f64, f64) { (lat0 + y / 111_320.0, lon0 + x / 111_320.0) };
        let pts = [
            (1, 0.0, 0.0),
            (2, 40.0, 0.0),
            (3, 40.0, 40.0),
            (4, 0.0, 40.0),
            (5, -300.0, 0.0),
            (6, 300.0, 40.0),
        ];
        let nodes: Vec<serde_json::Value> = pts
            .iter()
            .map(|&(id, x, y)| {
                let (la, lo) = ll(x, y);
                serde_json::json!({"id": id, "lat": la, "lon": lo})
            })
            .collect();
        let extract = serde_json::json!({
            "source": "fixture", "timestamp": "-", "pin_lat": lat0, "pin_lon": lon0,
            "fetch_radius_m": 800.0,
            "nodes": nodes,
            "ways": [
                {"id": 100, "nodes": [1, 2, 3, 4, 1], "tags": {"highway": "pedestrian", "area": "yes"}},
                {"id": 101, "nodes": [5, 1], "tags": {"highway": "footway", "name": "WestWalk"}},
                {"id": 102, "nodes": [3, 6], "tags": {"highway": "footway", "name": "EastWalk"}}
            ],
            "relations": []
        })
        .to_string();
        let cfg = serde_json::json!({
            "pin_lat": lat0, "pin_lon": lon0, "study_radius_m": 200.0,
            "radii": [200.0], "include_rn": false, "graph_variant": "pedestrian",
        })
        .to_string();
        stage_load(&cfg, &extract).unwrap();
        let clean_out: serde_json::Value = serde_json::from_str(&stage_clean().unwrap()).unwrap();
        assert_eq!(clean_out["summary"]["squares_found"], 1, "{clean_out}");
        assert_eq!(clean_out["summary"]["square_entries_joined"], 2, "{clean_out}");
        assert_eq!(clean_out["summary"]["squares_through"], 1, "{clean_out}");
        let marks = clean_out["marks"].as_array().unwrap();
        assert!(marks.iter().any(|m| m["rule"] == "R-AREA"), "R-AREA marks missing: {marks:?}");
        *lock_session() = None;

        // 2. Sampled partial publish masks unrun buffer segments to null (NaN), never 0
        let grid_ex = fixture("grid");
        let dir = tmp_dir("sampled_partial_parity");
        let pp = dir.join("partial.json");
        let scfg = serde_json::json!({
            "pin_lat": 14.42, "pin_lon": 121.02, "study_radius_m": 120.0,
            "radii": [200.0], "include_rn": true,
            "radii_per_pass": 1,
            "choice_sample": 0.3, "choice_sample_seed": 42,
        })
        .to_string();
        stage_load(&scfg, &grid_ex).unwrap();
        stage_clean().unwrap();
        let mut saw_partial = false;
        loop {
            let v = chunk(serde_json::json!({"count": 5, "payload_path": pp}));
            if v["radii_published"].as_u64().unwrap_or(0) > 0 {
                saw_partial = true;
                let partial_doc: serde_json::Value =
                    serde_json::from_str(&std::fs::read_to_string(&pp).unwrap()).unwrap();
                let segs = partial_doc["segments"].as_array().unwrap();
                assert!(
                    segs.iter().any(|s| s["props"]["NC_R200"].is_null() && s["props"]["TD_R200"].is_null()),
                    "unrun buffer segments in partial publish must have null NC/TD, not 0"
                );
            }
            if v["complete"] == true {
                break;
            }
        }
        assert!(saw_partial);
        *lock_session() = None;
        let _ = std::fs::remove_dir_all(&dir);
    }
}
