//! ss-cli — desktop front door for the engine: fetch an OSM extract, run a study,
//! write the outputs. Doubles as the validation harness driver (spec §12).

use ss_core::model::GraphVariant;
use ss_core::{export, StudyConfig};
use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Instant;

fn arg(args: &HashMap<String, String>, k: &str) -> Option<String> {
    args.get(k).cloned()
}

fn parse_args(argv: &[String]) -> HashMap<String, String> {
    let mut m = HashMap::new();
    let mut i = 0;
    while i < argv.len() {
        if let Some(k) = argv[i].strip_prefix("--") {
            if i + 1 < argv.len() && !argv[i + 1].starts_with("--") {
                m.insert(k.to_string(), argv[i + 1].clone());
                i += 2;
            } else {
                m.insert(k.to_string(), "true".to_string());
                i += 1;
            }
        } else {
            i += 1;
        }
    }
    m
}

fn fetch(lat: f64, lon: f64, radius_m: f64, out: &PathBuf, endpoint: &str) {
    // S3/change H: squares (plazas/campos) are frequently mapped as
    // multipolygon relations, not a single closed way. The query just adds
    // the relation clause and unions it with the existing way clause —
    // ring assembly happens once, in the engine's own loader
    // (`ss_core::squares::assemble_relations`), never here.
    let query = format!(
        "[out:json][timeout:300];\
         (way(around:{r:.0},{lat:.6},{lon:.6})[highway];\
         relation(around:{r:.0},{lat:.6},{lon:.6})[highway=pedestrian][type=multipolygon];);\
         (._;>;);out body;",
        r = radius_m, lat = lat, lon = lon
    );
    eprintln!("fetching OSM via Overpass: {:.0} m around {:.5},{:.5} ...", radius_m, lat, lon);
    let mut resp = None;
    for attempt in 0..3 {
        match ureq::post(endpoint)
            .set("Content-Type", "application/x-www-form-urlencoded")
            .send_string(&format!("data={}", urlencode(&query)))
        {
            Ok(r) => {
                resp = Some(r);
                break;
            }
            Err(e) => {
                eprintln!("attempt {} failed: {e}; retrying in 15s...", attempt + 1);
                std::thread::sleep(std::time::Duration::from_secs(15));
            }
        }
    }
    let resp = resp.expect("overpass request failed after retries");
    let body: serde_json::Value = resp.into_json().expect("overpass json");
    let elements = body["elements"].as_array().cloned().unwrap_or_default();
    if elements.is_empty() {
        if let Some(remark) = body["remark"].as_str() {
            panic!("overpass server returned empty result with remark: {remark}");
        }
    }
    let ts = body["osm3s"]["timestamp_osm_base"].as_str().unwrap_or("unknown").to_string();
    // Write every tag Overpass returns, not just the ~16 the engine's `Tags`
    // struct names. Routing a way's tags through `Tags` here (as this used
    // to) is lossy at the moment of writing the file, before anything ever
    // reads it back: `footway=`, `indoor=`, `motorroad=`, `covered=` and
    // everything else `Tags` does not name would be gone from disk forever,
    // and no later fix to `Tags` could recover them without a re-fetch. The
    // loader is unchanged — `Tags::deserialize` already ignores whatever key
    // it does not name, so a way's full tag object round-trips harmlessly
    // through `stream_extract` and only costs bytes on disk, not correctness.
    let mut nodes = Vec::new();
    let mut ways = Vec::new();
    let mut relations = Vec::new();
    for el in elements {
        match el["type"].as_str() {
            Some("node") => nodes.push(serde_json::json!({
                "id": el["id"].as_i64().unwrap(),
                "lat": el["lat"].as_f64().unwrap(),
                "lon": el["lon"].as_f64().unwrap(),
            })),
            Some("way") => ways.push(serde_json::json!({
                "id": el["id"].as_i64().unwrap(),
                "nodes": el["nodes"],
                "tags": el.get("tags").cloned().unwrap_or_else(|| serde_json::json!({})),
            })),
            // S3/change H: carried through raw and unassembled — the
            // engine's own loader is the only thing that ever chains
            // `members` into a ring.
            Some("relation") => relations.push(serde_json::json!({
                "id": el["id"].as_i64().unwrap(),
                "tags": el.get("tags").cloned().unwrap_or_else(|| serde_json::json!({})),
                "members": el["members"].as_array().cloned().unwrap_or_default().iter().map(|m| {
                    serde_json::json!({
                        "type": m["type"].as_str().unwrap_or(""),
                        "ref": m["ref"].as_i64().unwrap_or(0),
                        "role": m["role"].as_str().unwrap_or(""),
                    })
                }).collect::<Vec<_>>(),
            })),
            _ => {}
        }
    }
    let (n_nodes, n_ways, n_rel) = (nodes.len(), ways.len(), relations.len());
    let ex = serde_json::json!({
        "source": endpoint,
        "timestamp": ts,
        "pin_lat": lat,
        "pin_lon": lon,
        "fetch_radius_m": radius_m,
        "nodes": nodes,
        "ways": ways,
        "relations": relations,
    });
    std::fs::write(out, serde_json::to_string(&ex).unwrap()).expect("write extract");
    eprintln!("extract: {n_nodes} nodes, {n_ways} ways, {n_rel} relations -> {}", out.display());
}

fn urlencode(s: &str) -> String {
    let mut o = String::new();
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => o.push(b as char),
            b' ' => o.push_str("%20"),
            _ => o.push_str(&format!("%{:02X}", b)),
        }
    }
    o
}

fn main() {
    let argv: Vec<String> = std::env::args().skip(1).collect();
    let cmd = argv.first().cloned().unwrap_or_default();
    let args = parse_args(&argv[1.min(argv.len())..]);
    match cmd.as_str() {
        "fetch" => {
            let lat: f64 = arg(&args, "lat").expect("--lat").parse().unwrap();
            let lon: f64 = arg(&args, "lon").expect("--lon").parse().unwrap();
            let r: f64 = arg(&args, "radius-m").expect("--radius-m").parse().unwrap();
            let out = PathBuf::from(arg(&args, "out").unwrap_or_else(|| "extract.json".into()));
            let endpoint = arg(&args, "endpoint")
                .unwrap_or_else(|| "https://overpass-api.de/api/interpreter".into());
            fetch(lat, lon, r, &out, &endpoint);
        }
        "run" => {
            let t0 = Instant::now();
            let extract_path = arg(&args, "extract").expect("--extract");
            let lat: f64 = arg(&args, "lat").expect("--lat").parse().unwrap();
            let lon: f64 = arg(&args, "lon").expect("--lon").parse().unwrap();
            let radii: Vec<f64> = arg(&args, "radii")
                .unwrap_or_else(|| "400,800,1200,1500,2000,2500,3000,5000".into())
                .split(',')
                .map(|s| s.trim().parse().unwrap())
                .collect();
            // A region study (--region-box) is in-study by its box, not a
            // circle, so --study-m is optional there: it defaults to the
            // largest radius, the value the app records for a region study.
            // A pin study still requires it.
            let study: f64 = match arg(&args, "study-m") {
                Some(v) => v.parse().unwrap(),
                None if args.contains_key("region-box") => {
                    radii.iter().cloned().fold(0.0, f64::max)
                }
                None => panic!("--study-m is required (or give --region-box)"),
            };
            let include_rn = args.contains_key("rn");
            let outdir = PathBuf::from(arg(&args, "out").unwrap_or_else(|| "study_out".into()));
            std::fs::create_dir_all(&outdir).unwrap();


            let gates: Vec<ss_core::model::Gate> = arg(&args, "gates")
                .map(|p| serde_json::from_str(&std::fs::read_to_string(p).expect("read gates file"))
                    .expect("gates json: [{\"lat\":..,\"lon\":..}]"))
                .unwrap_or_default();
            // --variant selects vehicular (default, today's network) or
            // pedestrian (spec v1.1 + the walkable-network fixes). Params::
            // for_variant applies fix 6's pedestrian-only radii here, once,
            // so every flag below still overrides it same as always.
            let variant = arg(&args, "variant").unwrap_or_else(|| "vehicular".into());
            let variant = match variant.as_str() {
                "vehicular" => GraphVariant::Vehicular,
                "pedestrian" => GraphVariant::Pedestrian,
                other => panic!("--variant must be 'vehicular' or 'pedestrian', got '{other}'"),
            };
            let mut cfg = StudyConfig {
                pin_lat: lat,
                pin_lon: lon,
                study_radius_m: study,
                // --region-box s,w,n,e: a region study (P26) — in-study is the box
                // less a band as wide as the largest radius, not a circle
                study_box: arg(&args, "region-box").map(|v| {
                    let b: Vec<f64> = v.split(',').map(|x| x.trim().parse().expect("--region-box s,w,n,e")).collect();
                    assert!(b.len() == 4, "--region-box needs four numbers: south,west,north,east");
                    ss_core::export::StudyBox { south: b[0], west: b[1], north: b[2], east: b[3] }
                }),
                radii,
                include_rn,
                gates,
                edits: arg(&args, "edits")
                    .map(|p| serde_json::from_str(&std::fs::read_to_string(p).expect("read edits file"))
                        .expect("edits json"))
                    .unwrap_or_default(),
                params: ss_core::model::Params::for_variant(variant),
            };
            // --straight: analyse chords, matching the geometry the oracle rig
            // hands depthmapX. Validation only; never how the app runs.
            if args.contains_key("straight") {
                cfg.params.oracle_straight = true;
                println!("oracle mode: segments analysed as straight chords");
            }
            if args.contains_key("include-private") {
                cfg.params.include_private_roads = true;
            }
            // P33: leave out motorways, expressways, tollways (vehicular)
            if args.contains_key("no-motorways") {
                cfg.params.exclude_motorways = true;
            }
            // F1g: on by default (Params::default()); the matrix re-run needs
            // an explicit off switch to compare against.
            if args.contains_key("no-shadow-footways") {
                cfg.params.exclude_shadow_footways = false;
            }
            // Calibration overrides (spec §0.1: params are the only knobs).
            // Setting a threshold to 0 disables its rule.
            if args.contains_key("merge-twins") {
                cfg.params.merge_twins = true; // off by default (issue #9)
            }
            if let Some(v) = arg(&args, "preset") {
                cfg.params.preset = match v.as_str() {
                    "simplified" => ss_core::model::CleanupPreset::Simplified,
                    _ => ss_core::model::CleanupPreset::Conservative,
                };
            }
            if let Some(v) = arg(&args, "induce-r") {
                cfg.params.induce_junction_r_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "heal-r") {
                cfg.params.snap_heal_r_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "twin-width") {
                cfg.params.twin_max_width_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "slip-max") {
                cfg.params.slip_max_len_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "stub-max") {
                cfg.params.stub_max_len_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "consol-r") {
                cfg.params.node_consolidate_r_m = v.parse().unwrap();
            }
            if let Some(v) = arg(&args, "roundabout-max") {
                cfg.params.roundabout_max_d_m = v.parse().unwrap();
            }
            if args.contains_key("split-curves") {
                cfg.params.simplify_tolerance_m =
                    ss_core::model::Params::split_curves_tolerance_m(variant);
            }
            if let Some(v) = arg(&args, "simplify-m") {
                cfg.params.simplify_tolerance_m = v.parse().unwrap();
            }
            let t_parse = Instant::now();
            // Progress heartbeat: a metropolitan run is hours, and hours of
            // silence read as a hang (the Chicago R10k lesson). One line
            // every 30 s, origins done — the counter is observational only.
            ss_core::analyze::progress_reset();
            let ticking = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true));
            let tick = {
                let ticking = ticking.clone();
                std::thread::spawn(move || {
                    let started = Instant::now();
                    loop {
                        std::thread::sleep(std::time::Duration::from_secs(30));
                        if !ticking.load(std::sync::atomic::Ordering::Relaxed) {
                            break;
                        }
                        let d = ss_core::analyze::progress();
                        if d > 0 {
                            eprintln!(
                                "  origins {} done, {:.0} min elapsed",
                                d,
                                started.elapsed().as_secs_f64() / 60.0
                            );
                        }
                    }
                })
            };
            // streamed off disk: the ways never exist as a Vec beside the
            // graph being built from them (P5 item 2)
            let (res, meta) =
                ss_core::run_study_file(std::path::Path::new(&extract_path), &cfg)
                    .expect("run study");
            ticking.store(false, std::sync::atomic::Ordering::Relaxed);
            drop(tick);
            let t_run = Instant::now();

            let n_study = res.in_study.iter().filter(|&&b| b).count();
            eprintln!(
                "network: {} segments ({} in study area) | epsg {} | cleaning: {} roundabouts, {} twin pairs ({:.1} km), {} slips, {} stubs, {} clusters | private excluded {:.1}%",
                res.segs.len(),
                n_study,
                res.build.epsg,
                res.summary.roundabouts_collapsed,
                res.summary.twin_pairs_merged,
                res.summary.twin_length_merged_m / 1000.0,
                res.summary.slip_roads_removed,
                res.summary.stubs_trimmed,
                res.summary.junction_clusters_consolidated,
                res.summary.private_excluded_share * 100.0
            );
            if res.summary.motorways_excluded_len_m > 0.0 {
                println!(
                    "  motorway switch: {:.1} km left out; largest: {}",
                    res.summary.motorways_excluded_len_m / 1000.0,
                    res.summary
                        .motorways_excluded_top
                        .iter()
                        .map(|r| format!("{} ({:.1} km)", r.name, r.len_m / 1000.0))
                        .collect::<Vec<_>>()
                        .join(", ")
                        + &format!("; unnamed ways {:.1} km", res.summary.motorways_excluded_unnamed_len_m / 1000.0)
                );
            }

            let variant_str = variant.as_str();
            export::write_csv(&outdir.join(format!("results_{variant_str}.csv")), &res.segs, &res.analysis, &res.in_study, variant_str).unwrap();
            export::write_geojson(&outdir.join(format!("results_{variant_str}.geojson")), &res.segs, &res.analysis, &res.in_study, res.zone, variant_str).unwrap();
            export::write_summary(&outdir.join("summary_stats.csv"), &res.analysis, &res.in_study).unwrap();
            export::write_cleaning_log(&outdir.join("cleaning_log.csv"), &res.log).unwrap();
            // Segment map as DXF for the depthmapX oracle rig (spec 12.1).
            match export::write_dxf(&outdir.join("segments.dxf"), &res.segs) {
                Ok((n, bent)) => {
                    println!("dxf: {n} segments -> segments.dxf");
                    if bent > 0 {
                        println!(
                            "  NOTE: {bent} segments are not straight. depthmapX splits a \
                             polyline at every bend, so an exact comparison is only possible \
                             on a network whose segments are straight (spec R7.1 vs depthmapX)."
                        );
                    }
                }
                Err(e) => eprintln!("dxf export failed: {e}"),
            }
            // Positions for every cleaning action, so the atlas (and the
            // checking rig) can show WHERE the rules acted, not just how often.
            {
                let marks: Vec<serde_json::Value> = res
                    .log
                    .iter()
                    .filter_map(|r| {
                        r.at.map(|(x, y)| {
                            let (la, lo) = res.zone.unproject(ss_core::geo::Pt { x, y });
                            serde_json::json!({
                                "kind": r.action, "rule": r.rule_id,
                                "lat": la, "lon": lo, "note": r.detail,
                            })
                        })
                    })
                    .collect();
                let mut marks = marks;
                export::sort_marks(&mut marks);
                let dead_ends: Vec<serde_json::Value> = res
                    .dead_ends
                    .iter()
                    .map(|&(la, lo)| serde_json::json!({"lat": la, "lon": lo}))
                    .collect();
                std::fs::write(
                    outdir.join("cleaning_marks.json"),
                    serde_json::to_string(&serde_json::json!({
                        "v": 1, "marks": marks, "dead_ends": dead_ends
                    }))
                    .unwrap(),
                )
                .unwrap();
            }
            export::write_manifest(
                &outdir.join("manifest.json"),
                &cfg.params,
                res.zone,
                (lat, lon),
                study,
                cfg.fetch_radius_m(),
                &cfg.radii,
                &res.summary,
                &meta.source,
                &meta.timestamp,
                res.segs.len(),
            )
            .unwrap();
            // one SVG per requested render (default: NACH at the mid radius)
            let render_radius = arg(&args, "render-radius").unwrap_or_else(|| "2000".into());
            for rr in &res.analysis.per_radius {
                if export::radius_label(rr.radius) == render_radius {
                    let vals: Vec<f64> = (0..res.segs.len())
                        .map(|i| ss_core::analyze::nach(rr.choice[i], rr.total_depth[i]))
                        .collect();
                    export::write_svg(
                        &outdir.join(format!("map_NACH_R{}.svg", render_radius)),
                        &res.segs,
                        &vals,
                        &res.in_study,
                        &format!("NACH R{} - {} - tulip {}", render_radius, variant_str, cfg.params.tulip_bins),
                    )
                    .unwrap();
                }
            }
            eprintln!(
                "timings: load {:.1}s, pipeline {:.1}s, total {:.1}s -> {}",
                (t_parse - t0).as_secs_f64(),
                (t_run - t_parse).as_secs_f64(),
                t0.elapsed().as_secs_f64(),
                outdir.display()
            );
        }
        _ => {
            eprintln!("usage:\n  ss-cli fetch --lat L --lon L --radius-m R --out extract.json\n  ss-cli run --extract extract.json --lat L --lon L --study-m S [--radii 400,800,...] [--rn] [--straight] [--include-private] [--no-motorways] [--variant vehicular|pedestrian] [--no-shadow-footways] [--render-radius 2000] --out dir");
            std::process::exit(2);
        }
    }
}
