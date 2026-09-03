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
use std::cell::RefCell;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::Mutex;

thread_local! {
    static PANIC_MSG: RefCell<String> = const { RefCell::new(String::new()) };
}

fn install_panic_hook() {
    use std::sync::Once;
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        std::panic::set_hook(Box::new(|info| {
            let msg = info.to_string();
            PANIC_MSG.with(|m| *m.borrow_mut() = msg);
        }));
    });
}

struct Session {
    cfg: StudyConfig,
    analyzed: usize,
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
    group_idx: usize,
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

fn err(e: impl std::fmt::Display) -> String {
    serde_json::json!({ "error": e.to_string() }).to_string()
}

fn guarded(f: impl FnOnce() -> Result<String, String>) -> String {
    install_panic_hook();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => err(e),
        Err(_) => {
            let msg = PANIC_MSG.with(|m| m.borrow().clone());
            err(format!("engine panic: {msg}"))
        }
    }
}

fn parse_cfg(cfg_v: &serde_json::Value) -> Result<StudyConfig, String> {
    let mut params = ss_core::model::Params::default();
    if let Some(b) = cfg_v["include_private_roads"].as_bool() {
        params.include_private_roads = b;
    }
    if cfg_v["graph_variant"].as_str() == Some("pedestrian") {
        params.variant = GraphVariant::Pedestrian;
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
    let total = build.included_len_m + build.private_excluded_len_m;
    summary.private_excluded_share =
        if total > 0.0 { build.private_excluded_len_m / total } else { 0.0 };
    let mut radii = cfg.radii.clone();
    radii.sort_by(|a, b| a.partial_cmp(b).unwrap());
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
    *SESSION.lock().unwrap() = Some(Session {
        cfg,
        analyzed: 0,
        chunks_since_ckpt: 0,
        radii_per_pass: cfg_v["radii_per_pass"].as_u64().unwrap_or(0) as usize,
        max_threads: cfg_v["max_threads"].as_u64().unwrap_or(0) as usize,
        origins: Vec::new(),
        ch_weights: Vec::new(),
        choice_sample: cfg_v["choice_sample"].as_f64().unwrap_or(1.0).clamp(0.01, 1.0),
        choice_seed: cfg_v["choice_sample_seed"].as_u64().unwrap_or(0x5EED_1234),
        group_idx: 0,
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
    let mut guard = SESSION.lock().unwrap();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let net = s.net.as_mut().ok_or("no network in session")?;
    let keep = ss_core::keep_roundabout_points(&s.cfg.edits, s.zone);
    let (log, mut summary) = ss_core::clean::clean_with(net, &s.cfg.params, &keep);
    summary.private_excluded_share = s.summary.private_excluded_share;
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
    ss_core::clean::finalize_topology(net, &mut summary);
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
    let f = std::fs::File::create(path).map_err(|e| format!("payload_path: {e}"))?;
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
    w.flush().map_err(err)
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
/// starting over. Format is a plain little-endian dump - version, analyzed
/// count, radii count, segment count, then the three f64 arrays - because
/// this file is written repeatedly and must be cheap.
// "SSC2": v2 adds the radius-group cursor for batched runs. A v1 checkpoint
// is simply not resumed — one stale pre-batching run restarts, nothing worse.
const CKPT_MAGIC: u32 = 0x5353_4332;

fn checkpoint_write(
    path: &str,
    analyzed: usize,
    group_idx: usize,
    nr: usize,
    n: usize,
    acc: &ss_core::analyze::Acc,
) -> std::io::Result<()> {
    use std::io::Write;
    let tmp = format!("{path}.tmp");
    {
        let f = std::fs::File::create(&tmp)?;
        let mut w = std::io::BufWriter::new(f);
        w.write_all(&CKPT_MAGIC.to_le_bytes())?;
        for v in [analyzed as u64, group_idx as u64, nr as u64, n as u64] {
            w.write_all(&v.to_le_bytes())?;
        }
        for arr in [&acc.nc, &acc.td, &acc.ch] {
            for v in arr.iter() {
                w.write_all(&v.to_le_bytes())?;
            }
        }
        w.flush()?;
    }
    // atomic swap: a half-written checkpoint must never be loadable
    std::fs::rename(&tmp, path)
}

fn checkpoint_read(
    path: &str,
    nr: usize,
    n: usize,
) -> Option<(usize, usize, ss_core::analyze::Acc)> {
    use std::io::Read;
    let f = std::fs::File::open(path).ok()?;
    let mut r = std::io::BufReader::new(f);
    let mut u32b = [0u8; 4];
    r.read_exact(&mut u32b).ok()?;
    if u32::from_le_bytes(u32b) != CKPT_MAGIC {
        return None;
    }
    let mut u64b = [0u8; 8];
    let mut head = [0usize; 4];
    for slot in head.iter_mut() {
        r.read_exact(&mut u64b).ok()?;
        *slot = u64::from_le_bytes(u64b) as usize;
    }
    let (analyzed, group_idx, ckpt_nr, ckpt_n) = (head[0], head[1], head[2], head[3]);
    // a checkpoint from a different network or radius set is useless
    if ckpt_nr != nr || ckpt_n != n || analyzed > n {
        return None;
    }
    let len = nr * n;
    let mut acc = ss_core::analyze::Acc::new(n, nr);
    for arr in [&mut acc.nc, &mut acc.td, &mut acc.ch] {
        for slot in arr.iter_mut().take(len) {
            r.read_exact(&mut u64b).ok()?;
            *slot = f64::from_le_bytes(u64b);
        }
    }
    Some((analyzed, group_idx, acc))
}

/// Contiguous radius-index groups for batched analysis. `per` = 0 (or >= nr)
/// means one group: the classic single pass.
fn radius_groups(nr: usize, per: usize) -> Vec<std::ops::Range<usize>> {
    if per == 0 || per >= nr {
        return vec![0..nr];
    }
    (0..nr).step_by(per).map(|s| s..(s + per).min(nr)).collect()
}

fn stage_analyze_chunk(opts_json: &str) -> Result<String, String> {
    let mut guard = SESSION.lock().unwrap();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let opts: serde_json::Value = serde_json::from_str(opts_json).unwrap_or_default();
    let ckpt_path = opts["checkpoint_path"].as_str().unwrap_or("");
    let ckpt_every = opts["checkpoint_every"].as_u64().unwrap_or(6) as usize;
    // sub-phase 3a: build the segment map (reported so the UI can show it)
    let mut phase = "traversing";
    if s.seg.is_none() {
        let net = s.net.as_ref().ok_or("no network: run clean first")?;
        s.seg = Some(ss_core::segment::build(net, &s.cfg.params));
        s.net = None;
        s.analyzed = 0;
        s.group_idx = 0;
        s.partial = None;
        s.chunks_since_ckpt = 0;
        phase = "segment_map";
        // decide the origin set now that the segments exist
        let seg = s.seg.as_ref().unwrap();
        let nseg = seg.segs.len();
        if s.choice_sample >= 1.0 {
            s.origins = (0..nseg as u32).collect();
            s.ch_weights = vec![1.0; nseg];
        } else {
            let pin = s.zone.project(s.cfg.pin_lat, s.cfg.pin_lon);
            let in_study =
                ss_core::export::in_study_flags(&seg.segs, pin, s.cfg.study_radius_m);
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
    }
    let seg = s.seg.as_ref().unwrap();
    let n = seg.segs.len();
    // origins may be a sampled subset, so progress counts them, not segments
    let no = s.origins.len();
    if s.analysis.is_some() {
        return Ok(serde_json::json!({"stage":"analyze","phase":"done","done":n,"total":n,"complete":true}).to_string());
    }
    let nr = s.radii.len();
    let groups = radius_groups(nr, s.radii_per_pass);
    let ng = groups.len();
    // resume from a milestone save if one matches this network exactly
    let mut resumed = false;
    if s.analyzed == 0 && s.group_idx == 0 && s.partial.is_none() && !ckpt_path.is_empty() {
        if let Some((done, gi, acc)) = checkpoint_read(ckpt_path, nr, n) {
            if gi < ng && (done > 0 || gi > 0) && done < n {
                s.analyzed = done;
                s.group_idx = gi;
                s.partial = Some(acc);
                resumed = true;
            }
        }
    }
    let count = opts["count"].as_u64().unwrap_or(2000) as usize;
    let grp = groups[s.group_idx].clone();
    let start = s.analyzed;
    let end = (start + count).min(no);
    // Batched: this pass traverses only the current radius group, so the
    // per-thread audit state — the dominant memory term at metropolitan
    // size — is bounded by the group, not the full radius set.
    let chunk = ss_core::analyze::run_origin_subset_capped(
        seg,
        &s.radii[grp.clone()],
        &s.origins,
        &s.ch_weights,
        start,
        end,
        s.max_threads,
    );
    // NC preview values for this chunk's origins at the first radius. Only
    // the first group holds radius 0, so later passes send no preview and
    // the live colouring simply stays as group one painted it.
    let preview: Vec<serde_json::Value> = if s.group_idx == 0 {
        (start..end)
            .map(|i| {
                let o = s.origins[i] as usize;
                serde_json::json!([o, chunk.nc[o]])
            })
            .collect()
    } else {
        Vec::new()
    };
    let mut full = s
        .partial
        .take()
        .unwrap_or_else(|| ss_core::analyze::Acc::new(n, nr));
    ss_core::analyze::merge_group(&mut full, &chunk, grp.start, n);
    s.partial = Some(full);
    s.analyzed = end;
    let done_units = s.group_idx * no + end;
    let group_done = end >= no;
    let complete = group_done && s.group_idx + 1 >= ng;
    if group_done && !complete {
        s.group_idx += 1;
        s.analyzed = 0;
    }
    // milestone save every N chunks (and never at completion - the result
    // itself is about to be written, and a stale checkpoint would be worse
    // than none)
    let mut saved = false;
    if !ckpt_path.is_empty() {
        s.chunks_since_ckpt += 1;
        // a finished group is always worth a milestone — losing one would
        // cost a whole pass over every origin
        if !complete && (s.chunks_since_ckpt >= ckpt_every || group_done) {
            if let Some(acc) = s.partial.as_ref() {
                if checkpoint_write(ckpt_path, s.analyzed, s.group_idx, nr, n, acc).is_ok() {
                    saved = true;
                    s.chunks_since_ckpt = 0;
                }
            }
        }
    }
    // A radius group just finished and more remain: publish what is ready so
    // the finite radii can be opened while Rn is still running.
    let mut published = 0usize;
    if group_done && !complete {
        let pp = opts["payload_path"].as_str().unwrap_or("");
        let bp = opts["results_bin_path"].as_str().unwrap_or("");
        if !pp.is_empty() || !bp.is_empty() {
            match publish_partial(s, s.group_idx, pp, bp) {
                Ok(()) => published = s.group_idx * if s.radii_per_pass == 0 { s.radii.len() } else { s.radii_per_pass },
                // a failed interim publish must never end a good run
                Err(_) => {}
            }
        }
    }
    if complete {
        // sub-phase 3c: seal the accumulator into final measures
        let acc = s.partial.take().unwrap();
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
        if !ckpt_path.is_empty() {
            let _ = std::fs::remove_file(ckpt_path);
        }
        phase = "finalising";
    }
    Ok(serde_json::json!({
        "stage": "analyze",
        "phase": phase,
        // work units are origins x radius groups, so a batched run's bar
        // still moves monotonically to 100%
        "done": done_units,
        "total": ng * no,
        "complete": complete,
        "resumed": resumed,
        "checkpointed": saved,
        "radii_published": published,
        "nc_preview": preview,
    })
    .to_string())
}

fn stage_analyze() -> Result<String, String> {
    let mut guard = SESSION.lock().unwrap();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    if s.analysis.is_none() {
        let net = s.net.as_ref().ok_or("no network: run clean first")?;
        let seg2 = ss_core::segment::build(net, &s.cfg.params);
        let analysis = ss_core::analyze::run(&seg2, &s.radii);
        s.seg = Some(seg2);
        s.analysis = Some(analysis);
    }
    let seg = s.seg.as_ref().unwrap();
    let analysis = s.analysis.as_ref().unwrap();
    s.net = None; // free the graph before building payloads
    let pin = s.zone.project(s.cfg.pin_lat, s.cfg.pin_lon);
    let in_study = ss_core::export::in_study_flags(&seg.segs, pin, s.cfg.study_radius_m);
    let radii_labels: Vec<String> =
        analysis.per_radius.iter().map(|r| radius_label(r.radius)).collect();
    // Counts only. This stage used to return every segment with every raw
    // measure — a full metropolitan payload built, copied across the FFI and
    // decoded in Dart so the caller could read two integers. The app's
    // pipeline only ever used the counts; the real payload is normalize's.
    let out = serde_json::json!({
        "stage": "analyze",
        "radii": radii_labels,
        "counts": {"segments": seg.segs.len(),
                    "in_study": in_study.iter().filter(|&&b| b).count()},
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
    let f = std::fs::File::create(path).map_err(|e| format!("results_bin: {e}"))?;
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
        w.write_all(&(s.len() as u16).to_le_bytes()).map_err(err)?;
        w.write_all(s.as_bytes()).map_err(err)
    };
    for (i, sg) in seg.segs.iter().enumerate() {
        wstr(&mut w, &sg.id)?;
        wstr(&mut w, sg.name.as_deref().unwrap_or(""))?;
        wstr(&mut w, &sg.highway)?;
        // same roundings as the JSON payload, so the two never disagree
        w.write_all(&((sg.len * 10.0).round() / 10.0).to_le_bytes()).map_err(err)?;
        w.write_all(&[in_study[i] as u8]).map_err(err)?;
        w.write_all(&(sg.poly.len() as u16).to_le_bytes()).map_err(err)?;
        for p in &sg.poly {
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
    w.flush().map_err(err)
}

/// Publish the radii finished so far (P5 item 4).
///
/// Rn always sorts last, and Rn is 71-91% of the compute at metropolitan
/// radii, so a run that only writes at the very end makes the analyst wait
/// days for maps that were ready in hours. This seals a COPY of the partial
/// accumulator for the first `groups_done * per` radii and writes the same
/// payload and sidecar the finished run would, listing only those radii. The
/// live accumulator is untouched, so the run carries on unaffected.
fn publish_partial(
    s: &Session,
    groups_done: usize,
    payload_path: &str,
    results_bin_path: &str,
) -> Result<(), String> {
    let seg = s.seg.as_ref().ok_or("no segments")?;
    let acc = s.partial.as_ref().ok_or("no partial")?;
    let n = seg.segs.len();
    let per = if s.radii_per_pass == 0 { s.radii.len() } else { s.radii_per_pass };
    let done_radii = (groups_done * per).min(s.radii.len());
    if done_radii == 0 {
        return Ok(());
    }
    // a narrow copy: just the finished radii, so nothing full-width is cloned
    let mut narrow = ss_core::analyze::Acc::new(n, done_radii);
    narrow.nc.copy_from_slice(&acc.nc[..done_radii * n]);
    narrow.td.copy_from_slice(&acc.td[..done_radii * n]);
    narrow.ch.copy_from_slice(&acc.ch[..done_radii * n]);
    let radii = &s.radii[..done_radii];
    let analysis = ss_core::analyze::finalize(narrow, radii, n);
    let pin = s.zone.project(s.cfg.pin_lat, s.cfg.pin_lon);
    let in_study = ss_core::export::in_study_flags(&seg.segs, pin, s.cfg.study_radius_m);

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

    if !results_bin_path.is_empty() {
        let trailer = serde_json::json!({
            "gates": [], "cleaning": s.summary,
            "choice_sampled": header.get("choice_sampled"),
        });
        write_results_bin(results_bin_path, seg, &analysis, s.zone, &in_study, &trailer)?;
    }
    if !payload_path.is_empty() {
        write_payload_streaming(payload_path, &header, seg, &analysis, s.zone, &in_study, true)?;
    }
    Ok(())
}

fn stage_normalize(opts_json: &str) -> Result<String, String> {
    let mut guard = SESSION.lock().unwrap();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let seg = s.seg.as_ref().ok_or("no segments: run analyze first")?;
    let analysis = s.analysis.as_ref().ok_or("no analysis: run analyze first")?;
    let pin = s.zone.project(s.cfg.pin_lat, s.cfg.pin_lon);
    let in_study = ss_core::export::in_study_flags(&seg.segs, pin, s.cfg.study_radius_m);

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

    // Streaming path: write the payload straight to disk and hand back only
    // the header. The caller reads the file; nothing metropolitan-sized ever
    // crosses the FFI or sits in Dart as a string.
    if let Some(bp) = opts["results_bin_path"].as_str() {
        let trailer = serde_json::json!({
            "gates": header["gates"], "cleaning": header["cleaning"],
            // carried here too: opening the fast sidecar must not lose the
            // fact that choice was estimated
            "choice_sampled": header.get("choice_sampled"),
        });
        write_results_bin(bp, seg, analysis, s.zone, &in_study, &trailer)?;
    }
    if let Some(pp) = opts["payload_path"].as_str() {
        write_payload_streaming(pp, &header, seg, analysis, s.zone, &in_study, true)?;
        header.insert("payload_path".into(), pp.into());
        return Ok(serde_json::Value::Object(header).to_string());
    }

    let mut full = header;
    full.insert("segments".into(),
        serde_json::json!(seg_features(seg, analysis, s.zone, &in_study, true)));
    Ok(serde_json::Value::Object(full).to_string())
}

unsafe fn cstr<'a>(p: *const c_char) -> std::borrow::Cow<'a, str> {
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
    let mut guard = SESSION.lock().unwrap();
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
        *SESSION.lock().unwrap() = None;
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
        *SESSION.lock().unwrap() = None;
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
            let mut total = 0u64;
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

    #[test]
    fn error_paths_are_json() {
        *SESSION.lock().unwrap() = None;
        let out = guarded(stage_clean);
        assert!(out.contains("error"), "{out}");
    }

    #[test]
    fn panics_are_trapped() {
        let out = guarded(|| -> Result<String, String> { panic!("boom {}", 42) });
        assert!(out.contains("engine panic"), "{out}");
        assert!(out.contains("boom"), "{out}");
    }
}
