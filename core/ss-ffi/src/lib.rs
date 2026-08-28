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
    let extract: Extract =
        serde_json::from_str(extract_json).map_err(|e| format!("extract parse: {e}"))?;
    let cfg = parse_cfg(&cfg_v)?;
    let zone = UtmZone::for_pin(cfg.pin_lat, cfg.pin_lon);
    let (net, build) = Net::from_extract(&extract, &cfg.params, zone);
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
        "source": extract.source,
        "timestamp": extract.timestamp,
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
        source: extract.source.clone(),
        timestamp: extract.timestamp.clone(),
    });
    Ok(out)
}

fn stage_clean() -> Result<String, String> {
    let mut guard = SESSION.lock().unwrap();
    let s = guard.as_mut().ok_or("no session: run load first")?;
    let net = s.net.as_mut().ok_or("no network in session")?;
    let (log, mut summary) = ss_core::clean::clean(net, &s.cfg.params);
    summary.private_excluded_share = s.summary.private_excluded_share;
    s.log = log;
    // analyst corrections, then gates, then close the topology - a manual
    // link must be able to rescue a fragment before components are dropped
    let _ = ss_core::edits::apply_edits(net, &s.cfg.edits, s.zone, &mut s.log, &mut summary,
        ss_core::edits::EditPhase::Structural, s.cfg.params.extend_max_m);
    ss_core::clean::finalize_topology(net, &mut summary);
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
const CKPT_MAGIC: u32 = 0x5353_4331; // "SSC1"

fn checkpoint_write(
    path: &str,
    analyzed: usize,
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
        for v in [analyzed as u64, nr as u64, n as u64] {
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
) -> Option<(usize, ss_core::analyze::Acc)> {
    use std::io::Read;
    let f = std::fs::File::open(path).ok()?;
    let mut r = std::io::BufReader::new(f);
    let mut u32b = [0u8; 4];
    r.read_exact(&mut u32b).ok()?;
    if u32::from_le_bytes(u32b) != CKPT_MAGIC {
        return None;
    }
    let mut u64b = [0u8; 8];
    let mut head = [0usize; 3];
    for slot in head.iter_mut() {
        r.read_exact(&mut u64b).ok()?;
        *slot = u64::from_le_bytes(u64b) as usize;
    }
    let (analyzed, ckpt_nr, ckpt_n) = (head[0], head[1], head[2]);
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
    Some((analyzed, acc))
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
        s.partial = None;
        s.chunks_since_ckpt = 0;
        phase = "segment_map";
    }
    let seg = s.seg.as_ref().unwrap();
    let n = seg.segs.len();
    if s.analysis.is_some() {
        return Ok(serde_json::json!({"stage":"analyze","phase":"done","done":n,"total":n,"complete":true}).to_string());
    }
    let nr = s.radii.len();
    // resume from a milestone save if one matches this network exactly
    let mut resumed = false;
    if s.analyzed == 0 && s.partial.is_none() && !ckpt_path.is_empty() {
        if let Some((done, acc)) = checkpoint_read(ckpt_path, nr, n) {
            if done > 0 && done < n {
                s.analyzed = done;
                s.partial = Some(acc);
                resumed = true;
            }
        }
    }
    let count = opts["count"].as_u64().unwrap_or(2000) as usize;
    let start = s.analyzed;
    let end = (start + count).min(n);
    let chunk = ss_core::analyze::run_origin_range(seg, &s.radii, start, end);
    // NC preview values for this chunk's origins at the first radius
    let preview: Vec<serde_json::Value> = (start..end)
        .map(|o| serde_json::json!([o, chunk.nc[o]]))
        .collect();
    s.partial = Some(match s.partial.take() {
        Some(acc) => acc.merge(chunk),
        None => chunk,
    });
    s.analyzed = end;
    let complete = end >= n;
    // milestone save every N chunks (and never at completion - the result
    // itself is about to be written, and a stale checkpoint would be worse
    // than none)
    let mut saved = false;
    if !ckpt_path.is_empty() {
        s.chunks_since_ckpt += 1;
        if !complete && s.chunks_since_ckpt >= ckpt_every {
            if let Some(acc) = s.partial.as_ref() {
                if checkpoint_write(ckpt_path, s.analyzed, nr, n, acc).is_ok() {
                    saved = true;
                    s.chunks_since_ckpt = 0;
                }
            }
        }
    }
    if complete {
        // sub-phase 3c: seal the accumulator into final measures
        let acc = s.partial.take().unwrap();
        s.analysis = Some(ss_core::analyze::finalize(acc, &s.radii, n));
        if !ckpt_path.is_empty() {
            let _ = std::fs::remove_file(ckpt_path);
        }
        phase = "finalising";
    }
    Ok(serde_json::json!({
        "stage": "analyze",
        "phase": phase,
        "done": end,
        "total": n,
        "complete": complete,
        "resumed": resumed,
        "checkpointed": saved,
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

    // Streaming path: write the payload straight to disk and hand back only
    // the header. The caller reads the file; nothing metropolitan-sized ever
    // crosses the FFI or sits in Dart as a string.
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
