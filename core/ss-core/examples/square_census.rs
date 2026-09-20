//! Step 2b #5: MEASURE ONLY, no rule. Dumps `BuildStats::square_census` as
//! CSV for one extract — area, compactness, zero-entrance, edge-sharing,
//! distance to the nearest kept line. Not part of the shipped app or
//! `ss-cli`; a one-off reporting tool for the owner's own review.
//!
//!   cargo run --release -p ss-core --example square_census -- extract.json lat lon > census.csv

use ss_core::geo::UtmZone;
use ss_core::graph::Net;
use ss_core::model::{Extract, Params};

fn main() {
    let argv: Vec<String> = std::env::args().collect();
    let path = argv.get(1).expect("usage: square_census extract.json lat lon");
    let lat: f64 = argv.get(2).expect("lat").parse().unwrap();
    let lon: f64 = argv.get(3).expect("lon").parse().unwrap();

    let body = std::fs::read_to_string(path).expect("read extract");
    let ex: Extract = serde_json::from_str(&body).expect("parse extract");
    let zone = UtmZone::for_pin(lat, lon);
    let params = Params::for_variant(ss_core::model::GraphVariant::Pedestrian);
    let (_net, stats) = Net::from_extract(&ex, &params, zone);

    let dump_rings = std::env::args().any(|a| a == "--rings");

    println!("id,name,area_m2,perimeter_m,compactness,zero_entries,shares_an_edge,dist_to_nearest_kept_line_m,centroid_lat,centroid_lon,ring_latlon");
    for row in &stats.square_census {
        let (clat, clon) = zone.unproject(row.centroid);
        let name = row.name.clone().unwrap_or_default().replace(',', ";");
        let ring_latlon = if dump_rings {
            row.ring
                .iter()
                .map(|&p| {
                    let (la, lo) = zone.unproject(p);
                    format!("{la:.6} {lo:.6}")
                })
                .collect::<Vec<_>>()
                .join(";")
        } else {
            String::new()
        };
        println!(
            "{},{},{:.1},{:.1},{:.3},{},{},{:.1},{:.6},{:.6},{}",
            row.id,
            name,
            row.area_m2,
            row.perimeter_m,
            row.compactness,
            row.zero_entries,
            row.shares_an_edge,
            row.dist_to_nearest_kept_line_m,
            clat,
            clon,
            ring_latlon
        );
    }
    eprintln!("{} squares written for {}", stats.square_census.len(), path);
}
