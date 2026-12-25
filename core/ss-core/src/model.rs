//! Shared data model: raw OSM extract, engine parameters (spec Table 2), audit log.

use serde::{Deserialize, Serialize};

/// The OSM tags the engine actually reads — and nothing else.
///
/// This was a `BTreeMap<String, String>` holding every tag on every way, which
/// is most of what a large extract costs to load: a 20 km fetch carries
/// hundreds of thousands of ways, each with a map and a String per key and
/// value, almost all of it never read. Serde skips fields a struct does not
/// declare without allocating them, so naming the keys the engine
/// consumes turns the whole tag cloud into a fixed handful of Options.
///
/// `get` is kept so every existing call site reads unchanged; adding a key
/// here means adding it to `get` too, or it will silently read as absent.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Tags {
    pub highway: Option<String>,
    pub name: Option<String>,
    #[serde(rename = "ref")]
    pub ref_: Option<String>,
    pub access: Option<String>,
    pub area: Option<String>,
    pub bridge: Option<String>,
    pub foot: Option<String>,
    pub junction: Option<String>,
    pub layer: Option<String>,
    pub motor_vehicle: Option<String>,
    pub oneway: Option<String>,
    pub service: Option<String>,
    pub tunnel: Option<String>,
    /// Pedestrian fix 1: the footway subtype (sidewalk/crossing/...) that
    /// tells a duplicated centreline apart from an independent path.
    pub footway: Option<String>,
    /// Pedestrian fix 5: station/mall interiors excluded in v1.
    pub indoor: Option<String>,
    /// Pedestrian fix 2: a trunk road built to motorway standard, walkers
    /// legally excluded regardless of `foot`.
    pub motorroad: Option<String>,
    /// P33: `expressway=yes` / `toll=yes` / `bicycle=no`, read only by the
    /// motorway switch.
    /// Not serialised when absent, so nothing written from a `Tags` changes.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub expressway: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub toll: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bicycle: Option<String>,
    /// S3/change H: a relation's own `type` tag (`multipolygon`) — squares
    /// stored as relations are the only thing that ever reads this; a way
    /// carrying it (rare, harmless) is simply ignored.
    #[serde(rename = "type")]
    pub r#type: Option<String>,
}

impl Tags {
    pub fn get(&self, k: &str) -> Option<&String> {
        match k {
            "highway" => self.highway.as_ref(),
            "name" => self.name.as_ref(),
            "ref" => self.ref_.as_ref(),
            "access" => self.access.as_ref(),
            "area" => self.area.as_ref(),
            "bridge" => self.bridge.as_ref(),
            "foot" => self.foot.as_ref(),
            "junction" => self.junction.as_ref(),
            "layer" => self.layer.as_ref(),
            "motor_vehicle" => self.motor_vehicle.as_ref(),
            "oneway" => self.oneway.as_ref(),
            "service" => self.service.as_ref(),
            "tunnel" => self.tunnel.as_ref(),
            "footway" => self.footway.as_ref(),
            "indoor" => self.indoor.as_ref(),
            "motorroad" => self.motorroad.as_ref(),
            "expressway" => self.expressway.as_ref(),
            "toll" => self.toll.as_ref(),
            "bicycle" => self.bicycle.as_ref(),
            "type" => self.r#type.as_ref(),
            _ => None,
        }
    }

    pub fn contains_key(&self, k: &str) -> bool {
        self.get(k).is_some()
    }

    pub fn set(&mut self, k: &str, v: String) {
        match k {
            "highway" => self.highway = Some(v),
            "name" => self.name = Some(v),
            "ref" => self.ref_ = Some(v),
            "access" => self.access = Some(v),
            "area" => self.area = Some(v),
            "bridge" => self.bridge = Some(v),
            "foot" => self.foot = Some(v),
            "junction" => self.junction = Some(v),
            "layer" => self.layer = Some(v),
            "motor_vehicle" => self.motor_vehicle = Some(v),
            "oneway" => self.oneway = Some(v),
            "service" => self.service = Some(v),
            "tunnel" => self.tunnel = Some(v),
            "footway" => self.footway = Some(v),
            "indoor" => self.indoor = Some(v),
            "motorroad" => self.motorroad = Some(v),
            "expressway" => self.expressway = Some(v),
            "toll" => self.toll = Some(v),
            "bicycle" => self.bicycle = Some(v),
            "type" => self.r#type = Some(v),
            // everything else is deliberately dropped: see the type's note
            _ => {}
        }
    }
}

/// Lets callers keep building tags from key/value pairs — the fetch path and
/// the test fixtures both do — while unread keys fall on the floor.
impl<K: AsRef<str>, V: Into<String>> FromIterator<(K, V)> for Tags {
    fn from_iter<I: IntoIterator<Item = (K, V)>>(iter: I) -> Tags {
        let mut t = Tags::default();
        for (k, v) in iter {
            t.set(k.as_ref(), v.into());
        }
        t
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RawNode {
    pub id: i64,
    pub lat: f64,
    pub lon: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RawWay {
    pub id: i64,
    pub nodes: Vec<i64>,
    pub tags: Tags,
}

/// One member of a raw OSM relation, exactly as Overpass returns it —
/// S3/change H: a fetch site's whole job is to carry this through
/// unassembled; only the engine's own loader (`squares::assemble_relations`)
/// ever chains members into a ring.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RelMember {
    #[serde(rename = "type")]
    pub type_: String,
    #[serde(rename = "ref")]
    pub ref_: i64,
    #[serde(default)]
    pub role: String,
}

/// A raw OSM relation, unassembled (S3/change H). `tags` reuses the same
/// narrow `Tags` projection as a way — a relation only ever needs `type`,
/// `highway` and `name` here.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RawRelation {
    pub id: i64,
    #[serde(default)]
    pub tags: Tags,
    pub members: Vec<RelMember>,
}

/// A cached OSM extract with provenance (spec §S2).
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Extract {
    pub source: String,
    pub timestamp: String,
    pub pin_lat: f64,
    pub pin_lon: f64,
    pub fetch_radius_m: f64,
    pub nodes: Vec<RawNode>,
    pub ways: Vec<RawWay>,
    /// S3/change H: raw multipolygon relations (squares stored as
    /// relations), unassembled — absent or empty for any extract fetched
    /// before this existed, or that simply has none. `squares::
    /// assemble_relations` (called once, in the engine's own loader) turns
    /// these into synthetic `RawWay`s; nothing else in the engine or any
    /// fetch tool ever does ring assembly.
    #[serde(default)]
    pub relations: Vec<RawRelation>,
}

/// A user-placed gate: severs the network at the nearest street point,
/// modelling real-world exclusion OSM tags miss (guardhouses, resident-only
/// exits). The analysis-side equivalent of a depthmapX manual unlink.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Gate {
    pub lat: f64,
    pub lon: f64,
}

/// A manual correction to the cleaned graph (spec §6.7). Persisted with the
/// study and replayed on every re-run, so results stay deterministic and the
/// analyst's judgement is visible in the audit log.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum EditKind {
    /// join two network points with a new edge (missed junction, street that
    /// should continue across a gap)
    Link,
    /// separate the straightest through-pair at a junction: the streets cross
    /// without connecting (flyover/underpass) - depthmapX unlink semantics
    Unlink,
    /// sever a street at a point (guardhouse, resident-only exit)
    Gate,
    /// keep a roundabout the simplified preset would collapse to a point
    /// (L7). Not an undo of geometry — the network is rebuilt from the
    /// extract on every run, so this simply tells the rule to leave this one
    /// alone, and it replays like every other correction.
    #[serde(rename = "keep_roundabout")]
    KeepRoundabout,
    /// continue a cut-off street ALONG ITS OWN BEARING until it meets the
    /// next street, and connect there. Unlike `link` (a straight line between
    /// two taps) this needs one tap and adds no kink: the street simply
    /// carries on the way it was heading. After momepy's extend_lines.
    Extend,
    /// drop the interior vertices of a street, leaving the straight line
    /// between its endpoints.
    ///
    /// This is a correctness tool, not a cosmetic one. `departure_bearing`
    /// samples up to 15 m in from each end, so a drafting kink near a junction
    /// changes the turning cost of every route through it — and turning cost
    /// is the whole measurement. Endpoints are shared vertices and are never
    /// moved, so topology is untouched.
    ///
    /// Refused when the street genuinely curves: straightening a real curve
    /// would misreport the geometry rather than repair it.
    Straighten,
    /// v1.3a: draw a new multi-point proposed street polyline and auto-stitch
    /// its endpoints and planar crossings into the surrounding network.
    #[serde(rename = "draw_street")]
    DrawStreet,
    /// v1.3a: clear existing streets inside a closed site polygon before
    /// placing new masterplan proposals inside the parcel.
    #[serde(rename = "clear_polygon")]
    ClearPolygon,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Edit {
    pub kind: EditKind,
    #[serde(default)]
    pub lat: f64,
    #[serde(default)]
    pub lon: f64,
    /// second point (Link only)
    #[serde(default)]
    pub lat2: Option<f64>,
    #[serde(default)]
    pub lon2: Option<f64>,
    /// multi-point geometry `[[lat, lon], ...]` (DrawStreet / ClearPolygon)
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub points: Vec<[f64; 2]>,
    /// optional analyst label for drawn streets or cleared parcels
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    /// optional snap radius in metres for DrawStreet (default 12.0 m)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub snap_m: Option<f64>,
}

/// Optional origin/destination weighting mode (v1.4b, Brandes 2001).
/// Default is `None` (unweighted: every segment has weight 1.0, byte-identical
/// to v1.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WeightMode {
    #[default]
    None,
    /// Weight each segment proportionally to its metric length normalized by
    /// the network mean length (mean weight = 1.0).
    Length,
    /// Boost segments near transit / station anchor pins or tagged hubs.
    Transit,
    /// Boost segments near user-placed custom attraction pins.
    CustomPins,
}

impl WeightMode {
    pub fn is_none(&self) -> bool {
        *self == WeightMode::None
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            WeightMode::None => "none",
            WeightMode::Length => "length",
            WeightMode::Transit => "transit",
            WeightMode::CustomPins => "custom_pins",
        }
    }
}

/// User- or OSM-derived weighted attraction pin (v1.4b).
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AnchorPin {
    pub lat: f64,
    pub lon: f64,
    /// Additional origin/destination attraction weight (e.g. 2.0, 5.0, 10.0).
    pub weight: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
}

/// Optional 3D slope / topography impedance (v1.4b, Tobler 1993 Hiking Function).
/// Default is disabled (`enabled = false`, byte-identical to v1.2 flat graph).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SlopeConfig {
    pub enabled: bool,
    /// Impedance blend multiplier (0.0 = off, 1.0 = standard Tobler walking
    /// effort penalty added onto directed angular turn cost).
    #[serde(default = "default_slope_strength")]
    pub strength: f64,
}

fn default_slope_strength() -> f64 {
    1.0
}

impl Default for SlopeConfig {
    fn default() -> Self {
        SlopeConfig { enabled: false, strength: 1.0 }
    }
}

impl SlopeConfig {
    pub fn is_disabled(&self) -> bool {
        !self.enabled
    }
}

/// A single elevation sample (WGS84 lat/lon + elevation in metres above sea
/// level), typically decoded from Mapzen/AWS Terrarium DEM tiles on the client.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
pub struct ElevSample {
    pub lat: f64,
    pub lon: f64,
    pub z_m: f64,
}

/// Cleanup presets (owner ruling 2026-08-21, issue #9):
/// - Conservative (DEFAULT): topological honesty only — break at shared
///   nodes, induce T-junctions, remove duplicates, heal gaps. No slip
///   removal, no stub trimming, no junction consolidation, roundabout
///   rings kept. What OSM drew, made connectable.
/// - Simplified (opt-in): the full v1 ruleset, until it is rebuilt on
///   strokes + face-artifact collapse (docs/cleanup-corpus-survey.md).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum CleanupPreset {
    Conservative,
    Simplified,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum GraphVariant {
    Vehicular,
    /// v1.1 (spec §6.5 note): twinned carriageways KEPT (each side is a
    /// distinct pedestrian space), footways/paths/steps INCLUDED, slip-road
    /// removal skipped; roundabouts still collapse (cognitive junction).
    Pedestrian,
}

impl GraphVariant {
    /// The label every export writes — one source, so a manifest can never
    /// again say "vehicular" for a run it did not run (export.rs:284 finding).
    pub fn as_str(&self) -> &'static str {
        match self {
            GraphVariant::Vehicular => "vehicular",
            GraphVariant::Pedestrian => "pedestrian",
        }
    }
}

fn is_false(b: &bool) -> bool {
    !*b
}

/// Engine parameters — spec Table 2. Never hardcode these elsewhere (spec §0.1).
#[derive(Clone, Debug, Serialize)]
pub struct Params {
    pub variant: GraphVariant,
    pub preset: CleanupPreset,
    /// R5.2: a dead-end way endpoint within this radius of another way's
    /// interior (same level: no bridge/tunnel/layer mismatch), with the
    /// dangle AIMED at the weld point (<=30 deg; sub-2 m gaps exempt), is
    /// welded in as an induced T-junction. Radius sized for OSM centerline
    /// practice: side streets digitised to a wide road's edge stop half a
    /// carriageway (5-15 m) short. The bearing guard keeps gated-village
    /// walls safe at this radius. 0 disables.
    pub induce_junction_r_m: f64,
    /// R-EXTEND: how far a manual extension may travel along its bearing
    /// before giving up (metres).
    pub extend_max_m: f64,
    pub buffer_factor: f64,
    pub snap_tolerance_m: f64,
    pub roundabout_max_d_m: f64,
    /// R6.2 dual-carriageway merge. Default OFF: matches the shipped QGIS
    /// Space Syntax Toolkit RCL cleaner (its medial-axis collapse is an
    /// unimplemented stub); per-edge pairing caused field damage (issue #9).
    /// A corridor/medial-axis merge is the planned future replacement.
    pub merge_twins: bool,
    /// R6.4c endpoint healing: a dead-end within this radius of another
    /// vertex is welded to it (digitisation gaps), after esstoolkit's
    /// snap_endpoints. 0 disables.
    pub snap_heal_r_m: f64,
    pub twin_max_width_m: f64,
    pub twin_max_bearing_diff_deg: f64,
    pub twin_min_overlap: f64,
    pub slip_max_len_m: f64,
    pub slip_context_r_m: f64,
    pub stub_max_len_m: f64,
    pub node_consolidate_r_m: f64,
    pub rn_cap_m: f64,
    pub include_private_roads: bool,
    /// P33 (vehicular only): leave out motorways, expressways and tollways —
    /// `highway` motorway / motorway_link, or `motorroad=yes`,
    /// `expressway=yes`, `toll=yes`. Plain `trunk` stays. Off by default, and
    /// not written to the manifest when off, so an unchanged run's manifest
    /// is byte-identical to what it always was.
    #[serde(skip_serializing_if = "is_false")]
    pub exclude_motorways: bool,
    /// V1 (pedestrian only): a connected piece below this total length is a
    /// crumb and is dropped; at or above it, it survives and is analysed
    /// within itself (Giudecca, Murano — a quarter of Venice). Vehicular
    /// R5.4 ignores this and keeps only the single largest piece, unchanged.
    pub min_piece_len_m: f64,
    /// F1g (pedestrian only): a kept plain footway (no `footway=` subtype —
    /// fix 1 already excludes the tagged ones) that runs within this many
    /// metres of a kept motor street for more than `shadow_footway_frac` of
    /// its own length is that street's sidewalk, tagged or not.
    pub shadow_footway_r_m: f64,
    pub shadow_footway_frac: f64,
    /// On by default; the app exposes a per-study switch in step 3.
    pub exclude_shadow_footways: bool,
    /// ORACLE RIG ONLY. Replace every segment's polyline with the straight line
    /// between its endpoints before analysis.
    ///
    /// depthmapX's segment map is made of straight runs, so the DXF handed to it
    /// carries chords. On a real network almost half of our segments are bent
    /// (2,422 of 5,137 in Alabang), and comparing our polyline bearings against
    /// its chord bearings compares two different networks -- every measure
    /// diverges, including ones that match exactly on straight fixtures.
    ///
    /// With this set, both sides analyse the same geometry and the comparison
    /// means something. It is NEVER set by the app: spec R7.1 keeps polyline
    /// geometry because that is what angular cost should be measured on.
    /// Kolovou et al. (2017, SSS11) Ramer-Douglas-Peucker simplification
    /// tolerance in metres before splitting polylines at remaining bends into
    /// straight `depthmapX` segments:
    /// - `< 0.0` (default `-1.0`): disable bend splitting — curved streets stay
    ///   continuous polylines between junctions (spec R7.1 default).
    /// - `> 0.0`: simplify jitter within `simplify_tolerance_m` (`3.0` m
    ///   vehicular, `1.5` m pedestrian when the study setting is enabled), then
    ///   split remaining bends into straight 2-point segments so curved roads
    ///   carry turning depth along their bends (`depthmapX` style).
    /// - `== 0.0`: split at every raw OSM vertex without simplification.
    pub simplify_tolerance_m: f64,
    pub oracle_straight: bool,
    pub tulip_bins: u32,
    pub ruleset_version: String,
    /// v1.4b: optional Brandes (2001) origin/destination weighting mode.
    /// Omitted from serialized manifests when `None` (default).
    #[serde(default, skip_serializing_if = "WeightMode::is_none")]
    pub weight_mode: WeightMode,
    /// v1.4b: optional weighted attraction pins (used by `Transit` / `CustomPins`).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub anchor_pins: Vec<AnchorPin>,
    /// v1.4b: optional Tobler (1993) 3D slope impedance on directed transitions.
    #[serde(default, skip_serializing_if = "SlopeConfig::is_disabled")]
    pub slope: SlopeConfig,
    /// v1.4b: elevation samples in WGS84+metres for 3D slope (runtime only,
    /// never dumped into manifest JSON).
    #[serde(skip)]
    pub elevations: Vec<ElevSample>,
}

impl Default for Params {
    fn default() -> Self {
        Params {
            variant: GraphVariant::Vehicular,
            preset: CleanupPreset::Conservative,
            induce_junction_r_m: 12.0,
            extend_max_m: 150.0,
            buffer_factor: 2.0,
            snap_tolerance_m: 0.5,
            roundabout_max_d_m: 80.0,
            merge_twins: false,
            snap_heal_r_m: 5.0,
            twin_max_width_m: 25.0,
            twin_max_bearing_diff_deg: 15.0,
            twin_min_overlap: 0.6,
            slip_max_len_m: 150.0,
            slip_context_r_m: 100.0,
            stub_max_len_m: 10.0,
            node_consolidate_r_m: 12.0,
            rn_cap_m: 20_000.0,
            include_private_roads: false,
            exclude_motorways: false,
            min_piece_len_m: 500.0,
            shadow_footway_r_m: 15.0,
            shadow_footway_frac: 0.70,
            exclude_shadow_footways: true,
            simplify_tolerance_m: -1.0,
            oracle_straight: false,
            tulip_bins: 1024,
            ruleset_version: "1.1".to_string(),
            weight_mode: WeightMode::None,
            anchor_pins: Vec::new(),
            slope: SlopeConfig::default(),
            elevations: Vec::new(),
        }
    }
}

impl Params {
    pub const SPLIT_CURVES_VEHICULAR_M: f64 = 3.0;
    pub const SPLIT_CURVES_PEDESTRIAN_M: f64 = 1.5;

    /// Simplification tolerance when the per-study curve-splitting setting is
    /// turned on: 3.0 m for vehicular streets, 1.5 m for walkable networks.
    pub fn split_curves_tolerance_m(variant: GraphVariant) -> f64 {
        match variant {
            GraphVariant::Vehicular => Self::SPLIT_CURVES_VEHICULAR_M,
            GraphVariant::Pedestrian => Self::SPLIT_CURVES_PEDESTRIAN_M,
        }
    }

    /// Fix 6: pedestrian cleaning radii are sized for lanes, not roads — 12 m
    /// was tuned for a side street stopping short of a wide road; in Venice
    /// it welds a dead-end calle across a canal that has no bridge. Any
    /// caller selecting a variant should build `Params` through here so the
    /// per-variant defaults apply once, in one place; an explicit override
    /// (a CLI flag, a matrix run) is applied by the caller afterward and
    /// simply overwrites the field, same as it always could.
    pub fn for_variant(variant: GraphVariant) -> Params {
        let mut p = Params::default();
        p.variant = variant;
        if variant == GraphVariant::Pedestrian {
            p.induce_junction_r_m = 3.0;
            p.snap_heal_r_m = 2.0;
        }
        p
    }
}

/// One row of the cleaning audit log (spec §6.5).
#[derive(Clone, Debug, Serialize)]
pub struct LogRow {
    pub rule_id: String,
    pub osm_way_ids: Vec<i64>,
    pub action: String,
    pub detail: String,
    /// Where it happened, in projected metres. Skipped from the serialised log
    /// (which is a CSV with a fixed shape) and unprojected by the caller, who
    /// knows the zone. Without this an audit log can say what was changed but
    /// never show it on a map — which is most of what makes cleaning arguable.
    #[serde(skip)]
    pub at: Option<(f64, f64)>,
}

fn is_zero_f64(v: &f64) -> bool {
    *v == 0.0
}

fn is_zero_usize(v: &usize) -> bool {
    *v == 0
}

/// One road the motorway switch left out, with its length in metres.
#[derive(Clone, Debug, Serialize)]
pub struct MotorwayLeftOut {
    pub name: String,
    pub len_m: f64,
}

#[derive(Clone, Debug, Default, Serialize)]
pub struct CleaningSummary {
    pub roundabouts_collapsed: usize,
    pub roundabouts_kept_large: usize,
    pub twin_pairs_merged: usize,
    pub twin_length_merged_m: f64,
    pub slip_roads_removed: usize,
    pub stubs_trimmed: usize,
    pub junction_clusters_consolidated: usize,
    /// R5.4 / V1: pieces dropped — a PIECE count (connected components), not
    /// an edge count. (Step-0 correction, 20 Sep: `graph.rs` returns
    /// `ncomp - 1`; the first step-0 report misread this as edges.)
    pub components_dropped: usize,
    /// Pieces that survived: 1 for vehicular's keep-largest; can be > 1 in
    /// the pedestrian variant, where V1 keeps every piece at or above
    /// `min_piece_len_m` (Giudecca, Murano, San Giorgio are separate pieces
    /// a walker never leaves the island to cross between).
    #[serde(default)]
    pub components_kept: usize,
    /// The coder's step-0 finding: every other cleaning rule logs the length
    /// it changes: this one only ever counted pieces. Km, not a piece count,
    /// is what the owner needs to judge whether 500 m is the right line.
    #[serde(default)]
    pub components_dropped_length_m: f64,
    /// V1b (pedestrian only): pieces that cleared `min_piece_len_m` but touch
    /// no part of the study — no edge near enough to `study_radius_m` of the
    /// pin to ever change an in-study number. Reported separately from
    /// `components_dropped`, which is short pieces only: on Singapore's full
    /// 20 km fetch these are the far side of the strait (Johor, Batam), not
    /// crumbs.
    #[serde(default)]
    pub components_outside_study: usize,
    #[serde(default)]
    pub components_outside_study_length_m: f64,
    /// Fix 1 (pedestrian only): km of `footway`=sidewalk/crossing/
    /// traffic_island/access_aisle/link excluded as a duplicate of the
    /// centreline already in the network.
    #[serde(default)]
    pub sidewalks_excluded_len_m: f64,
    /// F1g (pedestrian only): km of untagged plain footway excluded because
    /// it shadows a kept motor street — the sidewalks nobody tagged.
    #[serde(default)]
    pub shadow_footways_excluded_len_m: f64,
    #[serde(default)]
    pub shadow_footways_excluded_ways: usize,
    /// P33 report (vehicular, "Leave out motorways" on): km the switch left
    /// out, and the largest roads by name. Not written at all when the
    /// switch is off, so the summary is byte-for-byte what it was.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub motorways_excluded_len_m: f64,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub motorways_excluded_top: Vec<MotorwayLeftOut>,
    /// Of that, the km on ways with no name or ref (reported as one line, not
    /// ranked among the named roads).
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub motorways_excluded_unnamed_len_m: f64,
    /// Fix 6b subset of `junctions_induced`: a dead end left on a node that
    /// belonged to an excluded sidewalk/crossing (fix 1) or shadow footway
    /// (F1g), welded at 15 m instead of the mode's normal induce radius —
    /// reconnecting what those rules orphaned, not a fresh gap.
    #[serde(default)]
    pub sidewalk_orphans_welded: usize,
    pub private_excluded_share: f64,
    pub gates_applied: usize,
    /// R-LINK: manual connections added by the analyst.
    pub links_added: usize,
    /// R-UNLINK: manual crossing separations by the analyst.
    pub unlinks_applied: usize,
    /// R-EXTEND: cut-off streets continued to the next street by the analyst.
    pub extends_applied: usize,
    /// R-STRAIGHTEN: drafting kinks removed by the analyst.
    #[serde(default)]
    pub straightens_applied: usize,
    /// R-DRAW: proposed streets sketched or imported by the analyst (v1.3a/v1.4a).
    #[serde(default, skip_serializing_if = "is_zero_usize")]
    pub streets_drawn: usize,
    /// R-CLEAR: existing streets cleared inside a redevelopment parcel (v1.3a).
    #[serde(default, skip_serializing_if = "is_zero_usize")]
    pub parcels_cleared: usize,
    /// R5.2: dead-end endpoints welded into another way's interior as
    /// induced T-junctions (OSM missing shared nodes).
    pub junctions_induced: usize,
    /// R6.0: same-node-pair parallel edges of near-equal length removed.
    pub duplicates_removed: usize,
    /// R6.4c: dead-ends welded to a nearby vertex (digitisation gaps).
    pub endpoints_healed: usize,
    /// R6.5 completeness: edges dropped as self-loops during contractions
    /// (roundabout rings, median connectors, consolidation casualties).
    pub internal_edges_dropped: usize,
    pub internal_length_dropped_m: f64,
    /// S1-S3/R-AREA (pedestrian only): squares processed, and the two
    /// counts the owner asked for by name — squares with no entry at all,
    /// and squares sharing a ring edge with another square (real numbers to
    /// decide from whether adjacency needs a rule, not assumed here).
    #[serde(default)]
    pub squares_found: usize,
    #[serde(default)]
    pub squares_zero_entries: usize,
    #[serde(default)]
    pub squares_sharing_an_edge: usize,
    /// R-AREA: unserved entry groups joined by a synthetic spoke, and the
    /// ones change D could not keep inside their own square (skipped,
    /// logged `square_entry_unjoined`, no segment drawn).
    #[serde(default)]
    pub square_entries_joined: usize,
    #[serde(default)]
    pub square_entries_unjoined: usize,
    /// S3/change H: relations that could not be chained into one closed
    /// ring — skipped and logged, never guessed at.
    #[serde(default)]
    pub relations_unchainable: usize,
    /// S4 (step 2c): a square with no entrance and no interior line, opened
    /// with a star (compact) or a spine (long and thin), logged
    /// `square_opened`.
    #[serde(default)]
    pub squares_opened_star: usize,
    #[serde(default)]
    pub squares_opened_spine: usize,
    /// S4: zero-entrance but already carried by a drawn path (S1) — left
    /// alone, not a rule failure.
    #[serde(default)]
    pub squares_left_alone_interior_line: usize,
    /// S4: zero-entrance, no interior line, and either under 200 m^2 or
    /// nothing S4 could open — stays a genuine void.
    #[serde(default)]
    pub squares_too_small: usize,
    /// Step 2d: ≥200 m^2, no entrance, no interior line, S4 found nothing
    /// to draw at all — distinct from `squares_too_small`'s sub-200 m^2
    /// case.
    #[serde(default)]
    pub squares_s4_nothing_found: usize,
    /// Step 2d #1: every square ≥200 m^2, classified by OUTCOME on the
    /// final segments (a kept segment's true midpoint inside its ring),
    /// not by what Pass 3 attempted. `square_opened` in the log means a
    /// square counted here as through; `square_open_failed` means void.
    #[serde(default)]
    pub squares_through: usize,
    #[serde(default)]
    pub squares_void: usize,
}

// ---------------------------------------------------------------------------
// Streaming extract reader (P5 item 2).
//
// A metropolitan extract is hundreds of megabytes, and parsing it into an
// `Extract` holds every way in memory at the same moment the graph is being
// built from them — the two coexist, and that pair is the load peak. These
// helpers hand the caller one node or one way at a time and keep nothing, so
// the only things resident are the caller's own structures.
//
// The graph builder needs two passes over the ways (count how often each node
// is shared, then cut ways into edges at the shared ones), so it simply reads
// the file twice. The second read comes off the page cache and costs far less
// than holding a few hundred megabytes of ways would.
// ---------------------------------------------------------------------------

use serde::de::{DeserializeSeed, IgnoredAny, MapAccess, SeqAccess, Visitor};
use std::marker::PhantomData;

/// Feeds every element of a JSON array to a closure without collecting them.
struct SeqSink<'a, T, F: FnMut(T)> {
    f: &'a mut F,
    _p: PhantomData<T>,
}

impl<'de, T: Deserialize<'de>, F: FnMut(T)> DeserializeSeed<'de> for SeqSink<'_, T, F> {
    type Value = ();
    fn deserialize<D: serde::Deserializer<'de>>(self, d: D) -> Result<(), D::Error> {
        struct V<'a, T, F: FnMut(T)> {
            f: &'a mut F,
            _p: PhantomData<T>,
        }
        impl<'de, T: Deserialize<'de>, F: FnMut(T)> Visitor<'de> for V<'_, T, F> {
            type Value = ();
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("an array")
            }
            fn visit_seq<A: SeqAccess<'de>>(self, mut a: A) -> Result<(), A::Error> {
                while let Some(v) = a.next_element::<T>()? {
                    (self.f)(v);
                }
                Ok(())
            }
        }
        d.deserialize_seq(V { f: self.f, _p: PhantomData })
    }
}

/// Provenance and pin, which are cheap and always wanted.
#[derive(Clone, Debug, Default)]
pub struct ExtractMeta {
    pub source: String,
    pub timestamp: String,
    pub pin_lat: f64,
    pub pin_lon: f64,
    pub fetch_radius_m: f64,
}

struct ExtractVisitor<'a, N: FnMut(RawNode), W: FnMut(RawWay), R: FnMut(RawRelation)> {
    on_node: &'a mut N,
    on_way: &'a mut W,
    on_relation: &'a mut R,
}

impl<'de, N: FnMut(RawNode), W: FnMut(RawWay), R: FnMut(RawRelation)> Visitor<'de>
    for ExtractVisitor<'_, N, W, R>
{
    type Value = ExtractMeta;
    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("an extract object")
    }
    fn visit_map<A: MapAccess<'de>>(self, mut m: A) -> Result<ExtractMeta, A::Error> {
        let mut meta = ExtractMeta::default();
        while let Some(k) = m.next_key::<String>()? {
            match k.as_str() {
                "nodes" => m.next_value_seed(SeqSink { f: self.on_node, _p: PhantomData })?,
                "ways" => m.next_value_seed(SeqSink { f: self.on_way, _p: PhantomData })?,
                "relations" => {
                    m.next_value_seed(SeqSink { f: self.on_relation, _p: PhantomData })?
                }
                "source" => meta.source = m.next_value()?,
                "timestamp" => meta.timestamp = m.next_value()?,
                "pin_lat" => meta.pin_lat = m.next_value()?,
                "pin_lon" => meta.pin_lon = m.next_value()?,
                "fetch_radius_m" => meta.fetch_radius_m = m.next_value()?,
                _ => {
                    let _ = m.next_value::<IgnoredAny>()?;
                }
            }
        }
        Ok(meta)
    }
}

/// Read an extract from disk, handing each node, way and relation (S3/change
/// H: raw, unassembled — squares stored as relations are chained into a ring
/// only by the loader that calls this, e.g. `squares::assemble_relations`,
/// never here) to a closure.
///
/// Pass a no-op for whichever side a pass does not need: skipped elements are
/// still parsed (JSON gives no way to leap over them) but nothing is kept. A
/// file with no `relations` key at all (every extract fetched before S3
/// existed) simply never calls `on_relation`.
pub fn stream_extract<N, W, R>(
    path: &std::path::Path,
    mut on_node: N,
    mut on_way: W,
    mut on_relation: R,
) -> Result<ExtractMeta, String>
where
    N: FnMut(RawNode),
    W: FnMut(RawWay),
    R: FnMut(RawRelation),
{
    let f = std::fs::File::open(path).map_err(|e| format!("extract: {e}"))?;
    let rdr = std::io::BufReader::with_capacity(1 << 20, f);
    // the Deserializer trait must be in scope to drive the visitor directly
    use serde::Deserializer as _;
    let mut de = serde_json::Deserializer::from_reader(rdr);
    (&mut de)
        .deserialize_map(ExtractVisitor {
            on_node: &mut on_node,
            on_way: &mut on_way,
            on_relation: &mut on_relation,
        })
        .map_err(|e| format!("extract parse: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Fix 6: pedestrian's cleaning radii are sized for lanes, not roads —
    /// 12 m/5 m (vehicular, unchanged) becomes 3 m/2 m the moment a caller
    /// asks for the pedestrian variant, in one place, so ss-cli, ss-ffi and
    /// any future caller agree without each having to remember it.
    #[test]
    fn fix6_pedestrian_defaults_are_tighter() {
        let veh = Params::for_variant(GraphVariant::Vehicular);
        assert_eq!(veh.induce_junction_r_m, 12.0);
        assert_eq!(veh.snap_heal_r_m, 5.0);
        assert_eq!(veh.simplify_tolerance_m, -1.0);
        let ped = Params::for_variant(GraphVariant::Pedestrian);
        assert_eq!(ped.induce_junction_r_m, 3.0);
        assert_eq!(ped.snap_heal_r_m, 2.0);
        assert_eq!(ped.simplify_tolerance_m, -1.0);
        assert_eq!(Params::split_curves_tolerance_m(GraphVariant::Vehicular), 3.0);
        assert_eq!(Params::split_curves_tolerance_m(GraphVariant::Pedestrian), 1.5);
        // every other field stays at Params::default()
        assert_eq!(ped.buffer_factor, Params::default().buffer_factor);
    }

    #[test]
    fn graph_variant_as_str_round_trips_the_manifest_label() {
        assert_eq!(GraphVariant::Vehicular.as_str(), "vehicular");
        assert_eq!(GraphVariant::Pedestrian.as_str(), "pedestrian");
    }
}
