//! Network selection from a raw OSM extract — spec §4 (vehicular graph, v1).

use crate::model::{GraphVariant, Params, RawWay, Tags};

const INCLUDE: &[&str] = &[
    "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential",
    "living_street", "motorway_link", "trunk_link", "primary_link", "secondary_link",
    "tertiary_link",
];

/// Pedestrian network (spec v1.1): walkable streets + dedicated foot
/// infrastructure; no motorways, trunk only with explicit foot access.
const INCLUDE_PED: &[&str] = &[
    "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
    "primary_link", "secondary_link", "tertiary_link", "pedestrian", "footway", "path",
    "steps", "track", "service",
];

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Selection {
    Include,
    ExcludedPrivate,
    ExcludedOther,
}

fn tag<'a>(tags: &'a Tags, k: &str) -> Option<&'a str> {
    tags.get(k).map(|s| s.as_str())
}

/// Spec R4.1: access/motor_vehicle in {private, no} excludes, unless a more
/// specific allowing tag overrides (motor_vehicle=yes overrides access=private).
fn is_private(tags: &Tags) -> bool {
    let mv = tag(tags, "motor_vehicle");
    match mv {
        Some("private") | Some("no") => return true,
        Some(_) => return false, // explicit motor_vehicle permission overrides access
        None => {}
    }
    matches!(tag(tags, "access"), Some("private") | Some("no"))
}

pub fn classify(way: &RawWay, params: &Params) -> Selection {
    let Some(hw) = tag(&way.tags, "highway") else { return Selection::ExcludedOther };
    if tag(&way.tags, "area") == Some("yes") {
        return Selection::ExcludedOther;
    }
    let ped = params.variant == GraphVariant::Pedestrian;
    let included_class = if hw == "service" {
        // §4: service only when untyped or alley
        matches!(tag(&way.tags, "service"), None | Some("alley"))
    } else if ped {
        INCLUDE_PED.contains(&hw)
            || (hw == "trunk" || hw == "trunk_link") && tag(&way.tags, "foot") == Some("yes")
    } else {
        INCLUDE.contains(&hw)
    };
    if !included_class {
        return Selection::ExcludedOther;
    }
    if ped && matches!(tag(&way.tags, "foot"), Some("no") | Some("private")) {
        return Selection::ExcludedOther;
    }
    if is_private(&way.tags) && !params.include_private_roads {
        return Selection::ExcludedPrivate;
    }
    Selection::Include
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
}
