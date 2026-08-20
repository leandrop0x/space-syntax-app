//! C ABI for the app shell (Dart FFI). One entry point, JSON in / JSON out:
//! keeps the bridge dependency-free and the contract inspectable.
//!
//! Contract:
//!   ss_run_study(config_json, extract_json) -> heap CString with a JSON object:
//!     { "segments": [...GeoJSON-like features with all measures...],
//!       "summary": {...}, "cleaning": {...}, "manifest_fragment": {...} }
//!   Caller must free the returned pointer with ss_free_string.
//!   On error, returns {"error": "..."} (never a null pointer).

use ss_core::analyze::{nach, nain};
use ss_core::export::radius_label;
use ss_core::model::{Extract, Gate};
use ss_core::{run_study, StudyConfig};
use std::ffi::{c_char, CStr, CString};

fn run_json(config_json: &str, extract_json: &str) -> String {
    let result = (|| -> Result<String, String> {
        let cfg_v: serde_json::Value =
            serde_json::from_str(config_json).map_err(|e| format!("config parse: {e}"))?;
        let extract: Extract =
            serde_json::from_str(extract_json).map_err(|e| format!("extract parse: {e}"))?;
        let mut params = ss_core::model::Params::default();
        if let Some(b) = cfg_v["include_private_roads"].as_bool() {
            params.include_private_roads = b;
        }
        let gates: Vec<Gate> = cfg_v["gates"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(|g| {
                        Some(Gate { lat: g["lat"].as_f64()?, lon: g["lon"].as_f64()? })
                    })
                    .collect()
            })
            .unwrap_or_default();
        let cfg = StudyConfig {
            pin_lat: cfg_v["pin_lat"].as_f64().ok_or("pin_lat required")?,
            pin_lon: cfg_v["pin_lon"].as_f64().ok_or("pin_lon required")?,
            study_radius_m: cfg_v["study_radius_m"].as_f64().unwrap_or(2000.0),
            radii: cfg_v["radii"]
                .as_array()
                .map(|a| a.iter().filter_map(|v| v.as_f64()).collect())
                .unwrap_or_else(|| vec![400.0, 800.0, 1200.0]),
            include_rn: cfg_v["include_rn"].as_bool().unwrap_or(false),
            gates,
            params,
        };
        let res = run_study(&extract, &cfg);

        // Optional on-device bundle export (spec §10) into export_dir.
        if let Some(dir) = cfg_v["export_dir"].as_str() {
            use std::path::Path;
            let d = Path::new(dir);
            let _ = std::fs::create_dir_all(d);
            let ex = &res;
            let _ = ss_core::export::write_csv(
                &d.join("results_vehicular.csv"), &ex.segs, &ex.analysis, &ex.in_study);
            let _ = ss_core::export::write_geojson(
                &d.join("results_vehicular.geojson"), &ex.segs, &ex.analysis, &ex.in_study, ex.zone);
            let _ = ss_core::export::write_summary(
                &d.join("summary_stats.csv"), &ex.analysis, &ex.in_study);
            let _ = ss_core::export::write_cleaning_log(&d.join("cleaning_log.csv"), &ex.log);
            let _ = ss_core::export::write_manifest(
                &d.join("manifest.json"),
                &cfg.params,
                ex.zone,
                (cfg.pin_lat, cfg.pin_lon),
                cfg.study_radius_m,
                cfg.fetch_radius_m(),
                &cfg.radii,
                &ex.summary,
                &extract.source,
                &extract.timestamp,
                ex.segs.len(),
            );
            let _ = std::fs::write(
                d.join("gates.json"),
                serde_json::to_string_pretty(&cfg.gates).unwrap_or_default(),
            );
        }

        let mut features = Vec::with_capacity(res.segs.len());
        for (i, seg) in res.segs.iter().enumerate() {
            let coords: Vec<serde_json::Value> = seg
                .poly
                .iter()
                .map(|p| {
                    let (lat, lon) = res.zone.unproject(*p);
                    serde_json::json!([lon, lat])
                })
                .collect();
            let mut props = serde_json::Map::new();
            props.insert("segment_id".into(), seg.id.clone().into());
            props.insert("name".into(), serde_json::json!(seg.name));
            props.insert("highway".into(), seg.highway.clone().into());
            props.insert("length_m".into(), serde_json::json!((seg.len * 10.0).round() / 10.0));
            props.insert("in_study_area".into(), serde_json::json!(res.in_study[i]));
            for rr in &res.analysis.per_radius {
                let l = radius_label(rr.radius);
                let (nc, td, ch) = (rr.node_count[i], rr.total_depth[i], rr.choice[i]);
                props.insert(format!("NC_R{l}"), serde_json::json!(nc));
                props.insert(format!("TD_R{l}"), serde_json::json!(td));
                props.insert(format!("CH_R{l}"), serde_json::json!(ch));
                props.insert(format!("NACH_R{l}"), serde_json::json!(nach(ch, td)));
                props.insert(format!("NAIN_R{l}"), serde_json::json!(nain(nc, td)));
            }
            features.push(serde_json::json!({"props": props, "coords": coords}));
        }
        let gates_out: Vec<serde_json::Value> = res
            .gates
            .iter()
            .map(|g| serde_json::json!({"lat": g.lat, "lon": g.lon, "applied": g.applied}))
            .collect();
        let out = serde_json::json!({
            "epsg": res.build.epsg,
            "gates": gates_out,
            "segments": features,
            "radii": res.analysis.per_radius.iter().map(|r| radius_label(r.radius)).collect::<Vec<_>>(),
            "cleaning": res.summary,
            "counts": {"segments": res.segs.len(),
                        "in_study": res.in_study.iter().filter(|&&b| b).count()},
        });
        Ok(out.to_string())
    })();
    match result {
        Ok(s) => s,
        Err(e) => serde_json::json!({ "error": e }).to_string(),
    }
}

/// # Safety
/// Both pointers must be valid NUL-terminated UTF-8 C strings.
#[no_mangle]
pub unsafe extern "C" fn ss_run_study(
    config_json: *const c_char,
    extract_json: *const c_char,
) -> *mut c_char {
    let cfg = CStr::from_ptr(config_json).to_string_lossy();
    let ext = CStr::from_ptr(extract_json).to_string_lossy();
    let out = run_json(&cfg, &ext);
    CString::new(out).unwrap().into_raw()
}

/// # Safety
/// Must only be called once, with a pointer returned by ss_run_study.
#[no_mangle]
pub unsafe extern "C" fn ss_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[cfg(test)]
mod tests {
    use super::run_json;

    #[test]
    fn error_paths_are_json() {
        let out = run_json("not json", "{}");
        assert!(out.contains("error"));
    }
}
