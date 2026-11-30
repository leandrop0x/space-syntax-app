//! Network selection from a raw OSM extract — spec §4 (vehicular graph, v1).

use crate::model::{GraphVariant, Params, RawWay, Tags};

const INCLUDE: &[&str] = &[
    "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential",
    "living_street", "motorway_link", "trunk_link", "primary_link", "secondary_link",
    "tertiary_link",
];

/// Pedestrian network (spec v1.1, §2 fixes 1-5): walkable streets + dedicated
/// foot infrastructure. `trunk`/`trunk_link` and `cycleway` are NOT listed
/// here — each has its own conditional rule below (fixes 2, 3). Sidewalk-like
/// `footway` subtypes are filtered back out after this list matches (fix 1).
const INCLUDE_PED: &[&str] = &[
    "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
    "primary_link", "secondary_link", "tertiary_link", "pedestrian", "footway", "path",
    "steps", "track", "service",
];

/// Fix 1: a `footway` with one of these subtypes duplicates a centreline
/// already in the network (a drawn sidewalk or a crossing, not an
/// independent path) and splits one street's through-movement three ways.
const SIDEWALK_LIKE: &[&str] = &["sidewalk", "crossing", "traffic_island", "access_aisle", "link"];

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Selection {
    Include,
    ExcludedPrivate,
    /// Fix 1 (pedestrian only): a sidewalk/crossing duplicate, tracked
    /// separately so its length can be reported and its nodes remembered
    /// for fix 6b's orphan reconnection.
    ExcludedSidewalk,
    /// F1g (pedestrian only): a plain, untagged footway the BUILDER found to
    /// shadow a kept motor street geometrically — `classify()` never returns
    /// this itself (it has no geometry to test); `graph.rs` downgrades an
    /// `Include` footway to this after the fact. A sibling of
    /// `ExcludedSidewalk`, tracked and reported the same way.
    ExcludedShadowFootway,
    ExcludedOther,
    /// S1-S3/R-AREA (pedestrian only): a square or plaza (`area=yes` on a
    /// walkable class, or a relation flattened into one by change H). Never
    /// returned for the vehicular variant — a square has no use as a
    /// centreline for cars, so `classify_area` sends it straight to
    /// `ExcludedOther` there. The builder gives it its own pass (`squares`
    /// module); Pass 2 treats it like any other non-`Include` selection.
    Area,
}

fn tag<'a>(tags: &'a Tags, k: &str) -> Option<&'a str> {
    tags.get(k).map(|s| s.as_str())
}

/// Spec R4.1 (vehicular): access/motor_vehicle in {private, no} excludes,
/// unless a more specific allowing tag overrides (motor_vehicle=yes
/// overrides access=private).
fn is_private(tags: &Tags) -> bool {
    let mv = tag(tags, "motor_vehicle");
    match mv {
        Some("private") | Some("no") => return true,
        Some(_) => return false, // explicit motor_vehicle permission overrides access
        None => {}
    }
    matches!(tag(tags, "access"), Some("private") | Some("no"))
}

/// Fix 4 (pedestrian only): "private" is decided by `foot`, then `access` —
/// never `motor_vehicle`, which describes a different mode entirely. A way
/// with `foot` in {yes, designated, permissive} is public to a walker even
/// under `access=private` (a private road with a public footpath).
fn is_private_ped(tags: &Tags) -> bool {
    if matches!(tag(tags, "foot"), Some("yes") | Some("designated") | Some("permissive")) {
        return false;
    }
    matches!(tag(tags, "access"), Some("private") | Some("no"))
}

pub fn classify(way: &RawWay, params: &Params) -> Selection {
    classify_inner(way, params, true)
}

/// P33 report: is the motorway switch the ONLY reason this way is out? True
/// when the switch is on (vehicular), the way is excluded, and with the
/// switch ignored it would have been kept. Nothing else uses this, so the
/// network and every number are exactly as before.
pub fn left_out_by_motorway_switch(way: &RawWay, params: &Params) -> bool {
    params.exclude_motorways
        && params.variant != GraphVariant::Pedestrian
        && classify_inner(way, params, true) == Selection::ExcludedOther
        && classify_inner(way, params, false) == Selection::Include
}

/// What the cleanup report calls a left-out road: its name, else its ref;
/// None for a way that has neither (counted together, never named).
pub fn road_label(tags: &Tags) -> Option<String> {
    tags.name.clone().or_else(|| tags.ref_.clone())
}

fn classify_inner(way: &RawWay, params: &Params, honour_motorway_switch: bool) -> Selection {
    let Some(hw) = tag(&way.tags, "highway") else { return Selection::ExcludedOther };
    let ped = params.variant == GraphVariant::Pedestrian;
    if tag(&way.tags, "area") == Some("yes") {
        return classify_area(way, params, ped, hw);
    }
    // Fix 5: station and mall interiors stay out in v1, regardless of the
    // highway tag a mapper hung the indoor route on.
    if ped && (tag(&way.tags, "indoor") == Some("yes") || hw == "corridor") {
        return Selection::ExcludedOther;
    }
    let included_class = if hw == "service" {
        // §4: service only when untyped or alley
        matches!(tag(&way.tags, "service"), None | Some("alley"))
    } else if ped {
        if hw == "trunk" || hw == "trunk_link" {
            // Fix 2: trunk roads in unless walking is forbidden or the road
            // is built to motorway standard. Today's foot=yes-only rule
            // would delete Aoyama-dori, EDSA and 276 km of Singapore.
            tag(&way.tags, "foot") != Some("no") && tag(&way.tags, "motorroad") != Some("yes")
        } else if hw == "cycleway" {
            // Fix 3: a shared path is walkable when tagged for it; an
            // untagged cycleway stays out (national defaults differ).
            matches!(tag(&way.tags, "foot"), Some("yes") | Some("designated") | Some("permissive"))
        } else {
            INCLUDE_PED.contains(&hw)
        }
    } else {
        INCLUDE.contains(&hw)
    };
    if !included_class {
        return Selection::ExcludedOther;
    }
    // P33: the analyst asked for the city without its motorways (vehicular
    // only: the walkable network already leaves them out). Plain `trunk`
    // stays — EDSA, Aoyama-dori and Singapore's trunk roads are streets.
    if honour_motorway_switch && !ped && params.exclude_motorways && is_motorway_like(&way.tags) {
        return Selection::ExcludedOther;
    }
    if ped && matches!(tag(&way.tags, "foot"), Some("no") | Some("private")) {
        return Selection::ExcludedOther;
    }
    // Fix 1: a sidewalk or crossing drawn as its own line, once its highway
    // class already cleared the checks above (so this only ever fires for
    // `footway`, the one class the subtype lives on).
    if ped && hw == "footway" {
        if let Some(sub) = tag(&way.tags, "footway") {
            if SIDEWALK_LIKE.contains(&sub) {
                return Selection::ExcludedSidewalk;
            }
        }
    }
    let private = if ped { is_private_ped(&way.tags) } else { is_private(&way.tags) };
    if private && !params.include_private_roads {
        return Selection::ExcludedPrivate;
    }
    Selection::Include
}

/// S1-S3/R-AREA: the walkable classes a square/plaza can be drawn on.
/// Narrower than `INCLUDE_PED` on purpose — an `area=yes` polygon on, say,
/// `residential` is a traffic island or a paved verge, not a square.
const SQUARE_CLASSES: &[&str] = &["pedestrian", "footway"];

/// S1-S3/R-AREA: an `area=yes` way (or change H's flattened relation ring)
/// is a polygon, not a line — pedestrian-only (a vehicular network has no
/// use for a square as a centreline). Fix 5 (indoor/corridor) and the same
/// private rule (change: `is_private_ped`, so `include_private_roads`
/// governs it exactly as the owner asked) apply exactly as they would to a
/// line of the same class.
fn classify_area(way: &RawWay, params: &Params, ped: bool, hw: &str) -> Selection {
    if !ped || !SQUARE_CLASSES.contains(&hw) {
        return Selection::ExcludedOther;
    }
    // An area polygon must be a closed ring of at least 3 distinct corners (4 nodes).
    if way.nodes.len() < 4 || way.nodes.first() != way.nodes.last() {
        return Selection::ExcludedOther;
    }
    if tag(&way.tags, "indoor") == Some("yes") || hw == "corridor" {
        return Selection::ExcludedOther;
    }
    if matches!(tag(&way.tags, "foot"), Some("no") | Some("private")) {
        return Selection::ExcludedOther;
    }
    if is_private_ped(&way.tags) && !params.include_private_roads {
        return Selection::ExcludedPrivate;
    }
    Selection::Area
}

/// P33: a motorway, a motorway link, or a way tagged as built to motorway
/// standard, an expressway or a tollway — and (owner's ruling, 1 Oct) a
/// `trunk` / `trunk_link` closed to BOTH walkers and cyclists (`foot=no` and
/// `bicycle=no`): a limited-access road, where a city avenue that merely
/// forbids walkers on one carriageway (EDSA, Roxas Boulevard) is not. A trunk
/// walkers or cyclists can use stays.
pub fn is_motorway_like(tags: &Tags) -> bool {
    matches!(tag(tags, "highway"), Some("motorway") | Some("motorway_link"))
        || (matches!(tag(tags, "highway"), Some("trunk") | Some("trunk_link"))
            && tag(tags, "foot") == Some("no")
            && tag(tags, "bicycle") == Some("no"))
        || tag(tags, "motorroad") == Some("yes")
        || tag(tags, "expressway") == Some("yes")
        || tag(tags, "toll") == Some("yes")
}

pub fn is_oneway(tags: &Tags) -> bool {
    match tag(tags, "oneway") {
        Some("yes") | Some("1") | Some("true") | Some("-1") => true,
        _ => tag(tags, "junction") == Some("roundabout"),
    }
}

pub fn is_roundabout(tags: &Tags) -> bool {
    matches!(tag(tags, "junction"), Some("roundabout") | Some("circular"))
}

pub fn is_link(tags: &Tags) -> bool {
    tag(tags, "highway").map(|h| h.ends_with("_link")).unwrap_or(false)
}

/// oneway=-1 means the way runs against its node order.
pub fn oneway_reversed(tags: &Tags) -> bool {
    tag(tags, "oneway") == Some("-1")
}

/// Vertical level for junction induction (R5.2): explicit layer= wins;
/// otherwise bridge -> +1, tunnel -> -1, ground 0. Two ways may only be
/// welded when levels match — an endpoint near an overpass is not a T.
pub fn level_of(tags: &Tags) -> i8 {
    if let Some(l) = tag(tags, "layer").and_then(|s| s.parse::<i8>().ok()) {
        return l;
    }
    match (tag(tags, "bridge"), tag(tags, "tunnel")) {
        (Some(b), _) if b != "no" => 1,
        (_, Some(t)) if t != "no" => -1,
        _ => 0,
    }
}

/// F1g / `tools/walkable-audit.py`'s VEH set: the same list vehicular
/// selection already uses, plus untyped/alley service. Exposed so the
/// builder (`graph.rs`) can index "kept motor streets" for the shadow-
/// footway check without duplicating the list — `classify()` itself stays
/// geometry-free (the check needs the whole network's street geometry,
/// which a single-way function never has).
pub fn is_motor_street(tags: &Tags) -> bool {
    let Some(hw) = tag(tags, "highway") else { return false };
    INCLUDE.contains(&hw) || (hw == "service" && matches!(tag(tags, "service"), None | Some("alley")))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::RawWay;

    fn way(pairs: &[(&str, &str)]) -> RawWay {
        RawWay {
            id: 1,
            nodes: vec![1, 2],
            tags: pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect(),
        }
    }

    /// The shared list (`tools/fixtures/motorway_tag_cases.json`): the Dart
    /// pin-screen estimate runs the very same file and must agree.
    #[test]
    fn motorway_switch_matches_the_shared_case_list() {
        let v: serde_json::Value =
            serde_json::from_str(include_str!("../../../tools/fixtures/motorway_tag_cases.json")).unwrap();
        let off = Params::default();
        let mut on = Params::default();
        on.exclude_motorways = true;
        let cases = v["cases"].as_array().unwrap();
        assert!(cases.len() >= 20);
        for c in cases {
            let pairs: Vec<(String, String)> = c["tags"]
                .as_object()
                .unwrap()
                .iter()
                .map(|(k, v)| (k.clone(), v.as_str().unwrap().to_string()))
                .collect();
            let refs: Vec<(&str, &str)> = pairs.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
            let w = way(&refs);
            assert_eq!(is_motorway_like(&w.tags), c["motorway_like"].as_bool().unwrap(), "like: {refs:?}");
            assert_eq!(classify(&w, &off) == Selection::Include, c["kept_off"].as_bool().unwrap(), "off: {refs:?}");
            assert_eq!(classify(&w, &on) == Selection::Include, c["kept_on"].as_bool().unwrap(), "on: {refs:?}");
        }
    }

    #[test]
    fn motorway_switch_rules() {
        let off = Params::default();
        let mut on = Params::default();
        on.exclude_motorways = true;
        // each rule leaves a way out when the switch is on, and only then
        for tags in [
            &[("highway", "motorway")][..],
            &[("highway", "motorway_link")],
            &[("highway", "trunk"), ("motorroad", "yes")],
            &[("highway", "primary"), ("expressway", "yes")],
            &[("highway", "secondary"), ("toll", "yes")],
            &[("highway", "residential"), ("toll", "yes")],
            // a trunk walkers are forbidden on is a limited-access road
            &[("highway", "trunk"), ("foot", "no"), ("bicycle", "no")],
            &[("highway", "trunk_link"), ("foot", "no"), ("bicycle", "no")],
        ] {
            assert_eq!(classify(&way(tags), &off), Selection::Include, "{tags:?} off");
            assert_eq!(classify(&way(tags), &on), Selection::ExcludedOther, "{tags:?} on");
        }
        // plain trunk (EDSA, Aoyama-dori, Singapore's trunk roads) stays, and
        // so does a way whose tags merely say no
        for tags in [
            &[("highway", "trunk")][..],
            &[("highway", "trunk_link")],
            // a trunk walkers may use (EDSA) stays, and so does a non-trunk
            // road that merely forbids foot
            &[("highway", "trunk"), ("foot", "no")],
            &[("highway", "trunk"), ("bicycle", "no")],
            &[("highway", "trunk_link"), ("foot", "no"), ("bicycle", "yes")],
            &[("highway", "trunk"), ("foot", "yes"), ("bicycle", "no")],
            &[("highway", "trunk"), ("foot", "designated")],
            &[("highway", "primary"), ("foot", "no"), ("bicycle", "no")],
            &[("highway", "primary"), ("toll", "no")],
            &[("highway", "primary"), ("motorroad", "no")],
            &[("highway", "residential")],
        ] {
            assert_eq!(classify(&way(tags), &on), Selection::Include, "{tags:?} on");
        }
        // a tollway that is also private is still excluded as ordinary
        // selection says; the switch does not widen anything
        assert_eq!(classify(&way(&[("highway", "footway")]), &on), Selection::ExcludedOther);
        // walkable ignores the switch (it already leaves motorways out)
        let mut ped = Params::for_variant(GraphVariant::Pedestrian);
        let before = classify(&way(&[("highway", "residential"), ("toll", "yes")]), &ped);
        ped.exclude_motorways = true;
        assert_eq!(classify(&way(&[("highway", "residential"), ("toll", "yes")]), &ped), before);
    }

    #[test]
    fn selection_rules() {
        let p = Params::default();
        assert_eq!(classify(&way(&[("highway", "residential")]), &p), Selection::Include);
        assert_eq!(classify(&way(&[("highway", "footway")]), &p), Selection::ExcludedOther);
        assert_eq!(
            classify(&way(&[("highway", "service"), ("service", "parking_aisle")]), &p),
            Selection::ExcludedOther
        );
        assert_eq!(classify(&way(&[("highway", "service")]), &p), Selection::Include);
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("access", "private")]), &p),
            Selection::ExcludedPrivate
        );
        // explicit motor_vehicle=yes overrides access=private (R4.1)
        assert_eq!(
            classify(
                &way(&[("highway", "residential"), ("access", "private"), ("motor_vehicle", "yes")]),
                &p
            ),
            Selection::Include
        );
        let mut p2 = Params::default();
        p2.include_private_roads = true;
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("access", "private")]), &p2),
            Selection::Include
        );
    }

    fn ped() -> Params {
        Params::for_variant(GraphVariant::Pedestrian)
    }

    /// Fix 1: sidewalks and crossings drawn as their own line duplicate a
    /// centreline already in the network; an independent footway with no
    /// subtype (or a real path/steps/pedestrian street) is unaffected.
    #[test]
    fn fix1_sidewalks_and_crossings_excluded() {
        let p = ped();
        for sub in ["sidewalk", "crossing", "traffic_island", "access_aisle", "link"] {
            assert_eq!(
                classify(&way(&[("highway", "footway"), ("footway", sub)]), &p),
                Selection::ExcludedSidewalk,
                "footway={sub} must be excluded as a duplicate"
            );
        }
        assert_eq!(classify(&way(&[("highway", "footway")]), &p), Selection::Include);
        assert_eq!(
            classify(&way(&[("highway", "footway"), ("footway", "yes")]), &p),
            Selection::Include,
            "an unrecognised subtype is not assumed to be a duplicate"
        );
        assert_eq!(classify(&way(&[("highway", "path")]), &p), Selection::Include);
        // vehicular ignores the footway subtype entirely (it never selects footways)
        assert_eq!(
            classify(&way(&[("highway", "footway"), ("footway", "sidewalk")]), &Params::default()),
            Selection::ExcludedOther
        );
    }

    /// Fix 2: trunk roads are in unless walking is forbidden or the road is
    /// built to motorway standard — today's foot=yes-only rule would delete
    /// Aoyama-dori, EDSA and 276 km of Singapore. Motorways stay out always.
    #[test]
    fn fix2_trunk_in_unless_foot_no_or_motorroad() {
        let p = ped();
        assert_eq!(classify(&way(&[("highway", "trunk")]), &p), Selection::Include,
            "untagged foot must not be excluded");
        assert_eq!(
            classify(&way(&[("highway", "trunk"), ("foot", "yes")]), &p),
            Selection::Include
        );
        assert_eq!(
            classify(&way(&[("highway", "trunk"), ("foot", "no")]), &p),
            Selection::ExcludedOther
        );
        assert_eq!(
            classify(&way(&[("highway", "trunk"), ("motorroad", "yes")]), &p),
            Selection::ExcludedOther
        );
        assert_eq!(classify(&way(&[("highway", "trunk_link")]), &p), Selection::Include);
        assert_eq!(classify(&way(&[("highway", "motorway")]), &p), Selection::ExcludedOther);
        assert_eq!(classify(&way(&[("highway", "motorway_link")]), &p), Selection::ExcludedOther);
        // vehicular keeps today's behaviour: trunk always in, foot irrelevant
        assert_eq!(
            classify(&way(&[("highway", "trunk"), ("foot", "no")]), &Params::default()),
            Selection::Include
        );
    }

    /// Fix 3: a shared cycleway is walkable only when tagged for it; an
    /// untagged cycleway stays out (national defaults for foot access differ).
    #[test]
    fn fix3_cycleway_in_when_tagged_for_foot() {
        let p = ped();
        for foot in ["yes", "designated", "permissive"] {
            assert_eq!(
                classify(&way(&[("highway", "cycleway"), ("foot", foot)]), &p),
                Selection::Include,
                "foot={foot} must be walkable"
            );
        }
        assert_eq!(classify(&way(&[("highway", "cycleway")]), &p), Selection::ExcludedOther);
        assert_eq!(
            classify(&way(&[("highway", "cycleway"), ("foot", "no")]), &p),
            Selection::ExcludedOther
        );
        // vehicular never selects cycleways regardless of foot
        assert_eq!(
            classify(&way(&[("highway", "cycleway"), ("foot", "yes")]), &Params::default()),
            Selection::ExcludedOther
        );
    }

    /// Fix 4: "private" is decided by `foot`, then `access` — never
    /// `motor_vehicle` — in pedestrian mode; a private road with a public
    /// footpath is public to a walker.
    #[test]
    fn fix4_private_decided_by_foot_not_motor_vehicle() {
        let p = ped();
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("motor_vehicle", "no")]), &p),
            Selection::Include,
            "motor_vehicle=no must not exclude a walker"
        );
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("access", "private"), ("foot", "yes")]), &p),
            Selection::Include,
            "foot=yes is public even under access=private"
        );
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("access", "private")]), &p),
            Selection::ExcludedPrivate
        );
        let mut p2 = ped();
        p2.include_private_roads = true;
        assert_eq!(
            classify(&way(&[("highway", "residential"), ("access", "private")]), &p2),
            Selection::Include
        );
    }

    /// Fix 5: station and mall interiors stay out in v1, whatever highway
    /// tag the indoor route was drawn with.
    #[test]
    fn fix5_indoor_and_corridor_excluded() {
        let p = ped();
        assert_eq!(
            classify(&way(&[("highway", "footway"), ("indoor", "yes")]), &p),
            Selection::ExcludedOther
        );
        assert_eq!(classify(&way(&[("highway", "corridor")]), &p), Selection::ExcludedOther);
        assert_eq!(
            classify(&way(&[("highway", "footway")]), &p),
            Selection::Include,
            "outdoor footway unaffected"
        );
    }
}
