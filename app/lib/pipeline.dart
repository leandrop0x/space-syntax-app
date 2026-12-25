// Staged analysis pipeline: four explicit steps with the data shown as it
// exists at each stage —
//   1. Load      network + satellite context collected
//   2. Cleanup   automatic simplification + gates
//   3. Analyze   raw angular measures (NC / TD / CH)
//   4. Normalize NACH / NAIN, exports, results screen
//
// A run is a [StudyRun], which owns the engine session and outlives the
// screen that shows it (screens/pipeline_screen.dart): leave for the
// Library and the analysis carries on; come back and the screen re-attaches
// (P12). Also here: the study parameters, the headless runner used by gate
// re-runs, and the small files written beside a study.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Offset;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'acquire.dart';
import 'atlas_data.dart';
import 'cloud_sync.dart';
import 'continued_processing.dart';
import 'dem_tiles.dart';
import 'engine.dart' as engine;
import 'mercator.dart' as merc;
import 'models.dart';
import 'nain.dart' show nainFormulaPaper;
import 'regions.dart';
import 'study_names.dart';
import 'study_store.dart';
import 'thumbnail.dart';

class StudyParams {
  final double lat, lon, studyM;
  final List<double> radii;
  final bool includePrivate;
  final String docs;

  /// P33 (vehicular only): leave out motorways, expressways and tollways.
  /// Off by default; a walkable study already leaves them out and ignores it.
  final bool excludeMotorways;

  /// Per-study curve splitting (6 Dec 2026): off by default (`simplify_tolerance_m`
  /// = -1.0, continuous polylines between junctions); when on, uses 3.0 m
  /// (vehicular) / 1.5 m (walkable) and splits curves at bends into straight
  /// depthmapX-style segments.
  final bool splitCurvedRoads;

  /// 'vehicular' (default, today's network) or 'pedestrian' (the walkable
  /// network — squares, footways, paths, twinned carriageways kept). Stored
  /// as the engine's own string, not an enum, so every JSON boundary
  /// (cfgJson, meta.json, cloud, transfer) carries the identical value the
  /// engine and `studyIdFor` compare against — no separate mapping to keep
  /// in sync.
  final String graphVariant;
  bool get isPedestrian => graphVariant == 'pedestrian';

  /// F1g (pedestrian only in effect): treat an untagged footway that
  /// shadows a kept street as that street's own sidewalk. On by default,
  /// matching the engine's own `Params::default`.
  final bool excludeShadowFootways;

  /// What the analyst calls it (P11). Empty = not named yet: the pipeline
  /// suggests one from the map's major roads once Load has read them.
  final String name;

  /// Radius batching (P3): radii the engine traverses per pass, chosen from
  /// the device budget so a big study fits instead of dying. 0 = all at once.
  /// Numerically identical either way — proven by the engine's equivalence
  /// tests, batched vs single-pass, bitwise, and resumed under any other
  /// grouping (audit C1).
  final int radiiPerPass;

  /// Workers the traversal may use; 0 = all cores. Memory scales linearly
  /// with workers and wall-clock does not, so a big study on a tight device
  /// spends fewer of them (P5 item 3).
  final int maxThreads;

  /// Fraction of BUFFER origins to run when estimating choice (P5 item 8).
  /// 1.0 = exact. In-study origins always run whatever this says, because
  /// node count and total depth belong to the origin and cannot be estimated
  /// — which also caps the speedup at about 4x, since the study circle is a
  /// quarter of the fetched area by the 2xRmax rule.
  final double choiceSample;

  /// P26: a region study's box — every street in the region is analysed and
  /// in-study is the box less a band as wide as the largest radius. Null for
  /// a pin study. [regionName] is the downloaded region's name, for display.
  final StudyBox? studyBox;
  final String? regionName;
  bool get isRegion => studyBox != null;

  /// True when the analyst explicitly chose a study area larger than Rmax on
  /// the pin screen (e.g. a 5 km or 10 km walkable study at local radii), so
  /// Recompute, Move pin and sync preserve that extent instead of shrinking
  /// it back to Rmax.
  final bool customStudyM;

  /// Whether this run computes Rn. By default a walkable run does not (P26:
  /// walkable radii are capped at 2 km, without Rn) and a vehicular one does,
  /// as every study always has. Continuing a run that was set up before P26
  /// passes the value it was saved with, so its own checkpoint still fits.
  final bool includeRn;

  /// v1.4b: optional Brandes (2001) weighting mode ('none' | 'length' | 'transit' | 'custom_pins').
  final String weightMode;

  /// v1.4b: optional weighted attraction pins `[{lat, lon, weight, name?}]`.
  final List<Map<String, dynamic>> anchorPins;

  /// v1.4b: optional Tobler (1993) 3D slope impedance using free Terrarium DEM tiles.
  final bool slopeEnabled;
  final double slopeStrength;

  /// Optional pre-sampled elevation grid `[[lat, lon, z_m], ...]` for 3D slope.
  final List<List<double>> elevations;

  /// v1.3a: explicit study folder id override for Test Alternates (`<base>_alt_<ts>`).
  final String? alternateId;

  /// v1.3a: baseline study id that this Alternate compares against.
  final String? baselineStudyId;

  StudyParams({
    required this.lat,
    required this.lon,
    required this.studyM,
    required this.radii,
    required this.includePrivate,
    required this.docs,
    this.graphVariant = 'vehicular',
    this.excludeShadowFootways = true,
    this.name = '',
    this.radiiPerPass = 0,
    this.maxThreads = 0,
    this.choiceSample = 1.0,
    this.studyBox,
    this.regionName,
    bool? includeRn,
    this.excludeMotorways = false,
    this.splitCurvedRoads = false,
    this.customStudyM = false,
    this.weightMode = 'none',
    this.anchorPins = const [],
    this.slopeEnabled = false,
    this.slopeStrength = 1.0,
    this.elevations = const [],
    this.alternateId,
    this.baselineStudyId,
  }) : includeRn = includeRn ?? graphVariant != 'pedestrian';

  String get studyId => alternateId != null && alternateId!.isNotEmpty
      ? alternateId!
      : (studyBox != null
          ? regionStudyIdFor(studyBox!, graphVariant)
          : studyIdOf(lat, lon, graphVariant));
  String get studyDir => '$docs/studies/$studyId';
  double get rmax => radii.isEmpty ? 0 : radii.reduce(math.max);
  double get fetchRadius => fetchRadiusFor(rmax, studyM);

  /// [includeRn] defaults to the study's own [StudyParams.includeRn], but
  /// §2's add-radii asks for only the finite radii being added: Rn is the
  /// costly one (71-91% of the bill at scale, HANDOFF 2026-09-18), the study
  /// already has it, and recomputing it would defeat the point of adding
  /// radii cheaply.
  String cfgJson(List<Map<String, double>> gates,
          {List<Map<String, dynamic>> edits = const [],
          String? extractPath,
          bool? includeRn,
          List<List<double>>? elevationsOverride}) =>
      jsonEncode({
        'pin_lat': lat,
        'pin_lon': lon,
        'study_radius_m': studyM,
        // P26: a region study's box; the engine's in-study test follows it
        if (studyBox != null) 'study_box': studyBoxToJson(studyBox!),
        'radii': radii,
        'include_rn': includeRn ?? this.includeRn,
        'include_private_roads': includePrivate,
        // written only when on, so every other study's config is as it was
        if (excludeMotorways && graphVariant != 'pedestrian') 'exclude_motorways': true,
        'simplify_tolerance_m':
            simplifyToleranceFor(graphVariant, splitCurvedRoads: splitCurvedRoads),
        'graph_variant': graphVariant,
        'exclude_shadow_footways': excludeShadowFootways,
        'gates': gates,
        'edits': edits,
        if (weightMode != 'none') 'weight_mode': weightMode,
        if (anchorPins.isNotEmpty) 'anchor_pins': anchorPins,
        if (slopeEnabled) 'slope_enabled': true,
        if (slopeEnabled) 'slope_strength': slopeStrength,
        if (slopeEnabled && (elevationsOverride ?? elevations).isNotEmpty)
          'elevations': elevationsOverride ?? elevations,
        if (radiiPerPass > 0) 'radii_per_pass': radiiPerPass,
        if (maxThreads > 0) 'max_threads': maxThreads,
        if (choiceSample < 1.0) 'choice_sample': choiceSample,
        'extract_path': ?extractPath,
      });
}

/// One analyst correction, persisted with the study and replayed on re-runs.
class NetEdit {
  final String kind; // link | unlink | gate | extend | straighten | keep_roundabout | draw_street | clear_polygon
  final double lat, lon;
  final double? lat2, lon2;
  /// Multi-point geometry `[[lat, lon], ...]` for `draw_street` and `clear_polygon` (v1.3a/v1.4a).
  final List<List<double>> points;
  final String? name;
  final double? snapM;

  const NetEdit(
    this.kind,
    this.lat,
    this.lon, [
    this.lat2,
    this.lon2,
    this.points = const [],
    this.name,
    this.snapM,
  ]);

  factory NetEdit.drawStreet(
    List<List<double>> pts, {
    String? name,
    double snapM = 12.0,
  }) =>
      NetEdit(
        'draw_street',
        pts.isNotEmpty ? pts.first[0] : 0.0,
        pts.isNotEmpty ? pts.first[1] : 0.0,
        null,
        null,
        pts,
        name,
        snapM,
      );

  factory NetEdit.clearPolygon(
    List<List<double>> ring, {
    String? name,
  }) =>
      NetEdit(
        'clear_polygon',
        ring.isNotEmpty ? ring.first[0] : 0.0,
        ring.isNotEmpty ? ring.first[1] : 0.0,
        null,
        null,
        ring,
        name,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'lat': lat,
        'lon': lon,
        'lat2': ?lat2,
        'lon2': ?lon2,
        if (points.isNotEmpty) 'points': points,
        if (name != null && name!.isNotEmpty) 'name': name,
        if (snapM != null) 'snap_m': snapM,
      };

  static NetEdit fromJson(Map<String, dynamic> m) => NetEdit(
        m['kind'] as String,
        (m['lat'] as num?)?.toDouble() ?? 0.0,
        (m['lon'] as num?)?.toDouble() ?? 0.0,
        (m['lat2'] as num?)?.toDouble(),
        (m['lon2'] as num?)?.toDouble(),
        [
          for (final row in (m['points'] as List? ?? const []))
            if (row is List && row.length >= 2)
              [(row[0] as num).toDouble(), (row[1] as num).toDouble()],
        ],
        m['name'] as String?,
        (m['snap_m'] as num?)?.toDouble(),
      );
}

List<NetEdit> loadEdits(String docs, String studyId) {
  final f = File('$docs/studies/$studyId/edits.json');
  if (!f.existsSync()) return [];
  try {
    return (jsonDecode(f.readAsStringSync()) as List)
        .map((e) => NetEdit.fromJson(e as Map<String, dynamic>))
        .toList();
  } catch (_) {
    return [];
  }
}

void saveEdits(String docs, String studyId, List<NetEdit> edits) {
  final dir = Directory('$docs/studies/$studyId')..createSync(recursive: true);
  File('${dir.path}/edits.json')
      .writeAsStringSync(jsonEncode(edits.map((e) => e.toJson()).toList()));
  // corrections are the analyst's judgement and are worth carrying between
  // devices, so bump the sync clock and publish
  if (File('${dir.path}/meta.json').existsSync()) {
    try {
      updateStudyMeta(dir.path, {'updated': DateTime.now().toUtc().toIso8601String()});
    } catch (_) {}
  }
  clearLocalTombstone(docs, studyId);
  final mine = localStudy(docs, studyId);
  if (mine != null) unawaited(CloudSync.push(mine));
}

String studyIdOf(double lat, double lon, [String graphVariant = 'vehicular']) =>
    studyIdFor(lat, lon, graphVariant);

/// A study's map, from wherever it comes: a region study's own region cells
/// (P26), or a pin study's fetch box (downloaded cells, the cache, pre-built
/// cells, OpenStreetMap — acquire.dart).
Future<String> acquireStudyExtract(StudyParams p,
        {void Function(String)? onStatus}) =>
    p.isRegion
        ? acquireRegionExtract(
            docs: p.docs, box: p.studyBox!, lat: p.lat, lon: p.lon, onStatus: onStatus)
        : acquireExtract(
            docs: p.docs, lat: p.lat, lon: p.lon, fetchR: p.fetchRadius, onStatus: onStatus);

/// The build whose engine last unconditionally changed what the numbers MEAN —
/// build 25's route-bounded radius (spec §8.1a). Curve splitting (builds 47-50)
/// is now an explicit per-study setting (`split_curved_roads`, off by default),
/// and exact radius merges independently verify `graph_fp` and `origins_fp`.
const int engineNumbersBuild = 25;

/// Does this saved study predate the current engine numbers? Only studies
/// that actually hold results can be stale — a pin synced from another device
/// has nothing to re-run yet and already says "tap to run".
bool studyNeedsRerun(Map<String, dynamic> meta, String dir) {
  if (!File('$dir/engine_out.json').existsSync()) return false;
  return ((meta['engine_build'] as num?)?.toInt() ?? 0) < engineNumbersBuild;
}

/// Record that a study's results were just recomputed by the current engine
/// (used by re-run paths that write engine_out.json without going through
/// saveStudy).
void stampEngineBuild(String dir) {
  if (!File('$dir/meta.json').existsSync()) return;
  try {
    updateStudyMeta(dir, {'engine_build': engineNumbersBuild});
  } catch (_) {}
}

/// Rebuild the engine's graph for a study that was opened from the library,
/// so it can trace routes (L5). Load and clean only — routing reads the
/// cleaned segment map and never the analysis — so this is seconds, not
/// another run. Throws with a readable reason when the cached map is not the
/// one this study was computed from, or when a run is using the engine.
///
/// [mapPath] is a study that carries its own map — a tutorial sample (P29),
/// whose map travels in its folder so the shared cache, which belongs to the
/// analyst's last study, is never touched.
Future<void> prepareRouting(StudyParams p, List<Map<String, double>> gates,
    {String? mapPath}) async {
  final cache = File(mapPath ?? '${p.docs}/extract.json');
  if (!cache.existsSync()) {
    throw Exception('The map this study used is no longer on the device. '
        'Re-run it to trace routes.');
  }
  // the cache holds ONE extract — the last one fetched. Routing on someone
  // else's network, or on a smaller map of this one, would draw confident
  // nonsense, so check the pin and the extent first.
  if (mapPath == null &&
      (p.isRegion
          ? !regionExtractFits(p.docs, p.studyBox!)
          : !sharedExtractFits(p.docs, p.lat, p.lon, p.fetchRadius))) {
    throw Exception('The map on this device is for a different study. '
        'Re-run this one to trace routes.');
  }
  // one engine session per app: never pull it out from under a run
  await StudyRun.releaseIdle();
  await engine.stageFree();
  void check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  final eds = loadEdits(p.docs, p.studyId);
  check(await engine.stageLoad(
      p.cfgJson(gates,
          edits: eds.map((e) => e.toJson()).toList(), extractPath: cache.path),
      ''));
  check(await engine.stageClean());
}

/// Headless full pipeline (gate re-runs, saved-study re-runs, and §2's
/// add-radii — computing a delta set of radii into a scratch directory
/// rather than the live study). Analysis runs chunked so callers can show
/// real progress — a silent multi-minute rerun read as a hang in the field
/// (issue #10).
///
/// [outDir] defaults to the study's own folder (the normal re-run case);
/// pass a scratch directory to compute somewhere else first, as §2's
/// add-radii does before it has checked the result belongs to the same
/// network. [exportDir] defaults to the shared `export_latest` folder every
/// normal run refreshes; pass null to skip CSV/GeoJSON export entirely for a
/// delta run nothing will read.
Future<String> runFullPipeline(
    StudyParams p, String extractPath, List<Map<String, double>> gates,
    {void Function(int done, int total)? onProgress,
    List<NetEdit>? edits,
    String? outDir,
    Object? exportDir = _defaultExportDir,
    bool? includeRn}) async {
  await StudyRun.releaseIdle();
  await engine.stageFree();
  void check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  final sdir = Directory(outDir ?? p.studyDir)..createSync(recursive: true);
  final eds = edits ?? loadEdits(p.docs, p.studyId);
  var elevs = p.elevations;
  if (p.slopeEnabled && elevs.isEmpty) {
    elevs = await sampleTerrariumElevationGrid(
      docs: p.docs,
      centerLat: p.lat,
      centerLon: p.lon,
      radiusM: p.fetchRadius,
    );
  }
  check(await engine.stageLoad(
      p.cfgJson(gates,
          edits: eds.map((e) => e.toJson()).toList(),
          extractPath: extractPath,
          includeRn: includeRn,
          elevationsOverride: elevs),
      ''));
  // The clean payload is the ONLY place cleaning positions exist. Discarding it
  // here meant a re-run silently produced a study whose atlas could show no
  // cleaning at all, while its cover page reported hundreds of repairs.
  final cleanOut = await engine.stageClean();
  check(cleanOut);
  writeCleaningMarks(sdir.path, cleanOut);
  var complete = false;
  var passTotal = 0;
  while (!complete) {
    final count = passTotal == 0 ? 400 : math.max(400, passTotal ~/ 60);
    final out = await engine.stageAnalyzeChunk(jsonEncode({'count': count}));
    check(out);
    final v = jsonDecode(out) as Map<String, dynamic>;
    passTotal = (v['pass_total'] as num?)?.toInt() ?? 0;
    complete = v['complete'] == true;
    onProgress?.call((v['done'] as num).toInt(), (v['total'] as num).toInt());
  }
  check(await engine.stageAnalyze()); // sealed - fetches payload only
  // The engine streams the payload straight into the study folder — at
  // metropolitan scale it is hundreds of MB, and holding it as a Dart string
  // (let alone twice, write-then-parse) is what killed the Chicago R10k run.
  final ed = exportDir == _defaultExportDir ? '${p.docs}/export_latest' : exportDir as String?;
  final out = await engine.stageNormalize(jsonEncode({
    'export_dir': ?ed,
    'payload_path': '${sdir.path}/engine_out.json',
    'results_bin_path': '${sdir.path}/results.bin',
  }));
  check(out);
  await engine.stageFree();
  return out;
}

/// Sentinel so `exportDir` can default to `export_latest` while still
/// accepting an explicit `null` to mean "write no export at all" — a plain
/// `String?` default can't tell "omitted" from "null on purpose" apart.
const Object _defaultExportDir = Object();

/// Write what a study is. Merged into meta.json, so a name, frames or
/// anything else already there survives. [status] is `complete` for finished
/// results and `running` while a run is still going (a partial publish).
/// Pass null as [finalPayload] when the engine has already streamed
/// engine_out.json to disk itself (the payload_path flow).
///
/// [graphFp]/[originsFp] are the identity §2's add-radii checks before it
/// will merge a delta run into this study — read straight from the
/// normalize response (see readEngineOutHeader for a study saved before
/// this field existed, which has neither and cannot use that path).
void saveStudy(StudyParams p, List<Map<String, double>> gates, String? finalPayload,
    {int? epsg, String status = 'complete', String? name, String? graphFp, String? originsFp}) {
  final dir = Directory(p.studyDir)..createSync(recursive: true);
  if (finalPayload != null) {
    File('${dir.path}/engine_out.json').writeAsStringSync(finalPayload);
  }
  final now = DateTime.now();
  final done = status == 'complete';
  updateStudyMeta(
    dir.path,
    {
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      'lat': p.lat,
      'lon': p.lon,
      'study_m': p.studyM,
      'include_private': p.includePrivate,
      if (p.customStudyM && !p.isRegion) 'custom_study_m': true,
      if (p.excludeMotorways && !p.isPedestrian) 'exclude_motorways': true,
      if (p.splitCurvedRoads) 'split_curved_roads': true,
      if (p.weightMode != 'none') 'weight_mode': p.weightMode,
      if (p.anchorPins.isNotEmpty) 'anchor_pins': p.anchorPins,
      if (p.slopeEnabled) 'slope_enabled': true,
      if (p.slopeEnabled) 'slope_strength': p.slopeStrength,
      if (p.baselineStudyId != null && p.baselineStudyId!.isNotEmpty)
        'baseline_study_id': p.baselineStudyId,
      'graph_variant': p.graphVariant,
      'exclude_shadow_footways': p.excludeShadowFootways,
      'radii': p.radii,
      'include_rn': p.includeRn,
      // P31: the NAIN these numbers carry (absent = NC^1.2/(TD+2), build 40)
      'nain_formula': nainFormulaPaper,
      if (p.studyBox != null) 'study_box': studyBoxToJson(p.studyBox!),
      if (p.regionName != null) 'region_name': p.regionName,
      'gates': gates.length,
      'gate_list': gates,
      'epsg': ?epsg,
      // the numbers on disk, finished or partial, are this engine's
      'engine_build': engineNumbersBuild,
      'status': status,
      if (done) 'saved': now.toIso8601String(),
      // the sync clock: radii or settings may have changed with this run
      if (done) 'updated': now.toUtc().toIso8601String(),
      if (done && graphFp != null) 'graph_fp': graphFp,
      if (done && originsFp != null) 'origins_fp': originsFp,
    },
    remove: [
      if (done) ...const ['analysis_started', 'last_error', 'from_cloud'],
      // a re-run with the switch off must not keep the old setting
      if (!(p.excludeMotorways && !p.isPedestrian)) 'exclude_motorways',
      if (!p.splitCurvedRoads) 'split_curved_roads',
      if (p.weightMode == 'none') 'weight_mode',
      if (p.anchorPins.isEmpty) 'anchor_pins',
      if (!p.slopeEnabled) ...const ['slope_enabled', 'slope_strength'],
      if (!(p.customStudyM && !p.isRegion)) 'custom_study_m',
    ],
  );
}

/// Sidecar-writing isolates still in flight, tracked so [StudyRun.releaseIdle]
/// can wait for them — see [buildStudySidecars].
final List<Future<void>> _pendingSidecarWrites = [];

/// Waits for every sidecar write started so far to finish. Called from
/// [StudyRun.releaseIdle], which already runs before anything that starts a
/// new network operation or hands the engine to another run — so by the time
/// that happens, a study's own background thumbnail/atlas write can no longer
/// race a delete, a transfer, or the next run reusing the same folder.
Future<void> _drainSidecarWrites() async {
  while (_pendingSidecarWrites.isNotEmpty) {
    await Future.wait(List.of(_pendingSidecarWrites));
  }
}

/// Public barrier for callers that read, zip, rewrite or delete a study folder
/// without claiming the engine (transfer, rerun, library delete).
Future<void> drainSidecarWrites() => _drainSidecarWrites();

/// Build the small files the library and the atlas read, off the UI thread.
///
/// Both are derived from the study payload, and deriving them is the expensive
/// part — a 33,000-segment payload costs a transient 180 MB to decode. Doing it
/// once here, in a background isolate, means the library never opens a study to
/// draw a card and the atlas never parses the payload at export time. That
/// parse, running beside the copy the results screen already holds, is what got
/// the app killed mid-export.
Future<void> buildStudySidecars(String studyDir) {
  // Spawn and track from Zone.root (matching StudyRun._release): when
  // StudiesScreen._backfillThumbs runs inside a widget test's FakeAsync zone,
  // a zone-bound Future whose isolate finishes after the test exits would
  // never complete, hanging a later _drainSidecarWrites() forever on CI VMs.
  return Zone.root.run(() {
    final raw = Isolate.run(() {
      try {
        final payload = File('$studyDir/engine_out.json');
        if (!payload.existsSync()) return;
        writeThumbnail(studyDir, payload.readAsStringSync());
        try {
          final meta = jsonDecode(
                  File('$studyDir/meta.json').readAsStringSync())
              as Map<String, dynamic>;
          AtlasData.load('$studyDir/engine_out.json',
                  (meta['lat'] as num).toDouble(),
                  (meta['lon'] as num).toDouble())
              .writeBinary(studyDir);
        } catch (_) {
          // no sidecar: the atlas falls back to the payload, just more expensively
        }
      } catch (_) {
        // The folder can vanish under this — deleted, or a re-run already
        // rewrote it — while the isolate is mid-read. No sidecar is fine; a
        // study that failed to save is the only thing that isn't (thumbnail.dart).
      }
    });
    // A future that can never throw, so `_drainSidecarWrites` is safe to await
    // unconditionally — the raw future above still carries its own errors for
    // anyone who awaits `buildStudySidecars` directly (nobody currently does).
    final tracked = raw.catchError((_) {});
    _pendingSidecarWrites.add(tracked);
    unawaited(
        tracked.whenComplete(() => _pendingSidecarWrites.remove(tracked)));
    return raw;
  });
}

/// Give a study a legible name (owner request: studies should not be
/// identified by coordinates). Stored in meta.json and preserved on re-runs.
void renameStudy(String docs, String studyId, String name) {
  final dir = '$docs/studies/$studyId';
  if (!File('$dir/meta.json').existsSync()) return;
  try {
    // `saved` is when the study was computed and is shown in the library;
    // `updated` is the sync clock, so renaming does not restate the date.
    updateStudyMeta(
      dir,
      {
        if (name.trim().isNotEmpty) 'name': name.trim(),
        'updated': DateTime.now().toUtc().toIso8601String(),
      },
      remove: name.trim().isEmpty ? const ['name'] : const [],
    );
    final live = StudyRun.active;
    if (live != null && live.studyId == studyId) live._nameChanged(name.trim());
    final mine = localStudy(docs, studyId);
    if (mine != null) unawaited(CloudSync.push(mine));
  } catch (_) {}
}

/// A network as the pipeline previews it: pin-relative mercator lines plus
/// the engine's per-line properties.
class NetPreview {
  final List<List<Offset>> lines;
  final Map<String, dynamic> counts;
  final List<LineProps> props; // parallel to lines; empty when absent
  /// Two most important named roads near the pin (P11), from this network.
  final String? roadsNearPin;
  NetPreview(this.lines, this.counts, this.props, [this.roadsNearPin]);
}

NetPreview _parsePreview(Map<String, dynamic> v, double pinLat, double pinLon) {
  final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
  final lines = <List<Offset>>[];
  final props = <LineProps>[];
  final named = <NamedLine>[];
  // mercator metres are stretched by 1/cos(lat); names are chosen in ground
  // metres
  final k = math.cos(pinLat * math.pi / 180.0);
  final rawProps = v['network_props'] as List? ?? [];
  var idx = 0;
  for (final line in (v['network'] as List? ?? [])) {
    final pts = <Offset>[];
    for (final c in (line as List)) {
      pts.add(Offset(merc.mercX((c[0] as num).toDouble()) - pinMx,
          merc.mercY((c[1] as num).toDouble()) - pinMy));
    }
    if (pts.length >= 2) {
      lines.add(pts);
      if (idx < rawProps.length) {
        final p = rawProps[idx] as Map<String, dynamic>;
        final lp = LineProps(p['n'] as String?, (p['h'] ?? '') as String,
            ((p['l'] ?? 0) as num).toDouble());
        props.add(lp);
        if (lp.name != null && lp.name!.isNotEmpty) {
          final xy = Float64List(pts.length * 2);
          for (var i = 0; i < pts.length; i++) {
            xy[2 * i] = pts[i].dx * k;
            xy[2 * i + 1] = pts[i].dy * k;
          }
          named.add((name: lp.name!, highway: lp.highway, xy: xy));
        }
      }
    }
    idx++;
  }
  return NetPreview(lines, (v['counts'] as Map<String, dynamic>?) ?? {}, props,
      suggestStudyName(named));
}

/// Load payload -> preview and header, decoded once off the UI thread,
/// keeping the as-mapped network for the atlas's before/after pages while
/// the payload is decoded anyway (it only exists at this stage and is not in
/// the final payload).
///
/// Top-level on purpose, like every Isolate.run here: a closure made inside
/// an async method captures its frame, which cannot be sent to an isolate.
Future<(NetPreview, Map<String, dynamic>)> _loadPreviewBg(
        String payload, double lat, double lon, String studyDir) =>
    Isolate.run(() {
      writeRawNetwork(studyDir, payload);
      final v = jsonDecode(payload) as Map<String, dynamic>;
      return (
        _parsePreview(v, lat, lon),
        <String, dynamic>{
          'epsg': v['epsg'],
          'utm_ok': v['utm_ok'],
          'source': v['source'],
          'timestamp': v['timestamp'],
        },
      );
    });

/// Clean payload -> preview, summary and the stranded fragments, decoded
/// once off the UI thread; the cleaning marks are written from the same
/// decode (it is the only place their positions exist).
Future<(NetPreview, Map<String, dynamic>, int, double)> _cleanPreviewBg(
        String payload, double lat, double lon, String studyDir) =>
    Isolate.run(() {
      writeCleaningMarks(studyDir, payload);
      final v = jsonDecode(payload) as Map<String, dynamic>;
      final pv = _parsePreview(v, lat, lon);
      final sum = (v['summary'] as Map<String, dynamic>?) ?? {};
      final orphans = (v['orphans'] as List?)?.length ?? 0;
      final orphanM = (v['orphan_len_m'] as num?)?.toDouble() ?? 0;
      return (pv, sum, orphans, orphanM);
    });

Future<Map<String, dynamic>> _parseCountsBg(String payload) =>
    Isolate.run(() {
      final v = jsonDecode(payload) as Map<String, dynamic>;
      return (v['counts'] as Map<String, dynamic>?) ?? {};
    });

/// Public: heavy JSON decode off the UI thread (watchdog safety - a 26 MB+
/// engine payload decoded on the main thread freezes the app long enough
/// for iOS to kill it on big studies).
Future<StudyResults> parseResultsBg(String payload, double lat, double lon,
        {String? graphVariant}) =>
    Isolate.run(() => StudyResults.parse(payload, lat, lon, graphVariant: graphVariant));

/// Read AND decode a saved study fully off the UI thread (file read of a
/// 100 MB study also blocks long enough to matter).
Future<StudyResults> parseStudyFileBg(String path, double lat, double lon,
        {String? graphVariant}) =>
    Isolate.run(() {
      // Prefer the binary sidecar: same study, read in about a second where
      // a metropolitan JSON decode takes tens of seconds and a multi-GB
      // transient. Any problem with it falls back to the canonical JSON.
      final bin = File(path.replaceFirst(
          RegExp(r'engine_out\.json$'), 'results.bin'));
      if (bin.path != path && bin.existsSync()) {
        try {
          final js = File(path);
          // A sidecar is stale only if it predates its payload by more than
          // the run that wrote them both. Until 2026-09-18 the engine wrote
          // the sidecar two seconds BEFORE the payload, so this check (then
          // exact) rejected every finished study's sidecar and the app decoded
          // the whole JSON on every open. The engine now writes the payload
          // first; the allowance keeps studies saved before that fast too.
          if (!js.existsSync() ||
              !bin.lastModifiedSync().isBefore(
                  js.lastModifiedSync().subtract(const Duration(minutes: 10)))) {
            return StudyResults.parseBin(bin.readAsBytesSync(), lat, lon,
                graphVariant: graphVariant);
          }
        } catch (_) {
          // fall through to JSON
        }
      }
      final s = File(path).readAsStringSync();
      return StudyResults.parse(s, lat, lon, graphVariant: graphVariant);
    });

enum StageState { idle, running, done, failed }

/// The engine refused a saved analysis: it belongs to a different radius
/// set, network or sampling. Nothing is discarded until the analyst says so.
class CheckpointRefusal {
  final String reason;
  final double progress;
  const CheckpointRefusal(this.reason, this.progress);
}

class _Changes extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// One analysis run, independent of any screen showing it.
///
/// The engine holds ONE session per process, and this is its owner. A run
/// keeps going when its screen closes — the Library shows it running and
/// re-attaches on tap — and is released (the engine freed) once it is idle
/// and nothing shows it. Anything else that needs the engine asks
/// [releaseIdle] first, which refuses while a run is busy.
class StudyRun extends ChangeNotifier {
  StudyRun._(this.params, this.extractPath, this.gates, this.onGatesSaved)
      : _name = params.name.trim().isNotEmpty
            ? params.name.trim()
            : ((readStudyMeta(params.studyDir)?['name'] as String?) ?? '').trim();

  final StudyParams params;

  /// The map this run analyses. Null until fetched (a run continued from the
  /// Library whose own copy is gone fetches at Load). Once Load has run it
  /// is the study's own copy, so a later study's fetch cannot change the
  /// network under a checkpoint (P9).
  String? extractPath;
  List<Map<String, double>> gates;
  final void Function(List<Map<String, double>>)? onGatesSaved;

  final stages = List<StageState>.filled(4, StageState.idle);
  final notes = List<String>.filled(4, '');
  String? error;
  NetPreview? preview;
  bool previewIsCleaned = false;

  /// raw (as-loaded) network kept for the editor's original/cleaned toggle
  NetPreview? rawPreview;

  /// L6: what the topology close excluded, said plainly at the cleanup stage
  /// rather than left for the analyst to notice. Null when nothing was.
  String? orphans;
  StudyResults? results;

  /// Live stage-3 state: NC at the smallest radius per origin (== preview line
  /// index), quantile cuts for colouring, and progress counters.
  List<double?>? ncLive;
  List<double>? ncCuts;
  int anDone = 0, anTotal = 0;

  /// stage-3 sub-step label (segment map / traversal / finalising)
  String subStep = '';
  int? epsg;
  bool resumedRun = false;
  double resumedAt = 0;
  DateTime? lastSave;

  /// Minutes remaining, from the pace of chunks actually completed THIS run
  /// — never from the pre-run guess (audit M1: a Manila-calibrated density
  /// times the engine's steep n^2.3 cost curve told the owner 740 minutes
  /// for a Paris study that took under an hour; the pre-fetch segment count
  /// was never going to generalise past the city it was measured on). Null
  /// until a rolling window has enough signal to trust — a first chunk or
  /// two, still warming up the segment map, is noise. A short window (not
  /// the whole run's average) so it reacts when the pace actually changes,
  /// which it does: Rn is usually the slow phase and it runs last.
  double? liveEtaMinutes;
  final List<(DateTime, int)> _rateSamples = [];

  void _recordRateSample() {
    final now = DateTime.now();
    _rateSamples.add((now, anDone));
    if (_rateSamples.length > 8) _rateSamples.removeAt(0);
    if (_rateSamples.length < 2 || anTotal <= 0) return;
    final (t0, d0) = _rateSamples.first;
    final dtSeconds = now.difference(t0).inMilliseconds / 1000.0;
    final doneInWindow = anDone - d0;
    if (dtSeconds < 10 || doneInWindow <= 0) return;
    final perSecond = doneInWindow / dtSeconds;
    liveEtaMinutes = (anTotal - anDone) / perSecond / 60.0;
  }

  static String etaWords(double minutes) {
    if (minutes < 1) return 'under a minute';
    if (minutes < 90) return '~${minutes.round()} min';
    final h = minutes / 60;
    return '~${h < 10 ? h.toStringAsFixed(1) : h.round()} h';
  }

  /// How many radii already have a published, openable study on disk while the
  /// rest of the run continues (P5 item 4). Rn sorts last and is most of the
  /// compute, so the finite radii are readable hours before the run ends.
  int radiiReady = 0;

  /// analyst corrections, persisted per study and replayed on every run
  late List<NetEdit> edits = loadEdits(params.docs, studyId);

  /// Set when the engine refused the saved analysis; the screen asks.
  CheckpointRefusal? refusal;
  bool stopRequested = false;
  String _name;
  bool _autoRunning = false;
  bool _released = false;
  int _attached = 0;

  static StudyRun? _active;
  static final _changes = _Changes();

  /// The run that owns the engine, busy or not.
  static StudyRun? get active => _active;

  /// Fires on any change to any run, and when runs come and go — what the
  /// Library listens to.
  static Listenable get changes => _changes;

  /// iOS suspends a backgrounded app and may then kill it; while in the
  /// background every chunk is saved, so an ended run loses at most one.
  static bool backgrounded = false;

  String get studyId => params.studyId;
  String get studyDir => params.studyDir;
  String get checkpointPath => '$studyDir/$checkpointFile';
  String get name => _name;
  String get displayName => _name.isNotEmpty
      ? _name
      : '${params.lat.toStringAsFixed(4)}, ${params.lon.toStringAsFixed(4)}';
  bool get busy => stages.contains(StageState.running) || _autoRunning;
  double get progress => anTotal == 0 ? 0 : anDone / anTotal;

  @override
  void notifyListeners() {
    super.notifyListeners();
    _changes.ping();
  }

  /// Take the engine for a new run. Returns null when another run is busy —
  /// there is one engine session in the process. An idle run (finished, or
  /// stopped) is released first.
  static Future<StudyRun?> claim(StudyParams p,
      {String? extractPath,
      List<Map<String, double>> gates = const [],
      void Function(List<Map<String, double>>)? onGatesSaved}) async {
    await _engineFreeing;
    final cur = _active;
    if (cur != null) {
      if (cur.busy) return null;
      await cur._release();
    }
    final run = StudyRun._(p, extractPath, List.of(gates), onGatesSaved);
    _active = run;
    // a clean engine, as the pipeline always started with
    await engine.stageFree();
    _changes.ping();
    return run;
  }

  /// Free the engine for someone else — refused, with a reason, while a run
  /// is working.
  static Future<void> releaseIdle() async {
    await _engineFreeing;
    final cur = _active;
    if (cur != null) {
      if (cur.busy) {
        throw Exception('"${cur.displayName}" is still running '
            '(${(cur.progress * 100).floor()}%). Let it finish, or stop it from '
            'its pipeline screen, first.');
      }
      await cur._release();
    }
    await _engineFreeing;
    await _drainSidecarWrites();
  }

  /// The engine free a release has sent and not yet seen finish. A release
  /// can start without anyone awaiting it (a run that ends with no screen on
  /// it frees itself), and the free runs on an isolate of its own: a later
  /// run's Load could then be wiped by it ("no session: run load first").
  /// Everything that takes the engine waits for this first.
  static Future<void> _engineFreeing = Future<void>.value();

  @visibleForTesting
  static bool engineFreePending = false;

  Future<void> _release() async {
    if (_released) return;
    _released = true;
    if (_active == this) _active = null;
    if (_attached > 0) {
      // Still on screen (a gate re-run from its results took the engine):
      // everything this run held in the engine is gone, so say so and start
      // again from Load rather than offering stages that would fail.
      for (var k = 0; k < 4; k++) {
        stages[k] = StageState.idle;
      }
      notes[0] = 'The engine was used for another run - run Load again';
      super.notifyListeners();
    }
    // Sent from the root zone: a widget test's fake-async zone would hold the
    // free's completion back, and a later releaseIdle() would wait for ever.
    final freed = Zone.root.run(engine.stageFree);
    engineFreePending = true;
    final earlier = _engineFreeing;
    late final Future<void> mine;
    Zone.root.run(() {
      mine = freed.then<void>((_) {}, onError: (_) {}).then((_) => earlier).whenComplete(() {
        if (identical(_engineFreeing, mine)) engineFreePending = false;
      });
    });
    _engineFreeing = mine;
    await freed;
    _changes.ping();
  }

  /// Take the engine back for a run that gave it up, when nothing else is
  /// using it.
  Future<bool> _reactivate() async {
    await _engineFreeing;
    final cur = _active;
    if (cur != null && cur != this) {
      if (cur.busy) {
        error = '"${cur.displayName}" is running - one analysis at a time';
        notifyListeners();
        return false;
      }
      await cur._release();
    }
    _released = false;
    _active = this;
    await engine.stageFree();
    return true;
  }

  void _releaseIfUnwatched() {
    if (_attached <= 0 && !busy) unawaited(_release());
  }

  /// A screen is showing this run.
  void attach() => _attached++;

  /// A screen stopped showing it. An idle run nobody watches gives the
  /// engine back; a busy one carries on.
  void detach() {
    _attached--;
    _releaseIfUnwatched();
  }

  void _nameChanged(String n) {
    _name = n;
    notifyListeners();
  }

  void rename(String n) {
    if (File('$studyDir/meta.json').existsSync()) {
      renameStudy(params.docs, studyId, n);
    }
    _nameChanged(n.trim());
  }

  /// Save at the next chunk boundary and stop. The study stays interrupted
  /// and continues from the Library, or from this screen, any time.
  void requestStop() {
    if (stages[2] != StageState.running) return;
    stopRequested = true;
    notifyListeners();
  }

  /// Run every stage not yet done, in order — the one-tap path (Continue).
  Future<void> runAll() async {
    if (_autoRunning) return;
    _autoRunning = true;
    notifyListeners();
    try {
      for (var i = 0; i < 4; i++) {
        if (stages[i] != StageState.done) {
          await _runStage(i);
          if (stages[i] != StageState.done) return;
        }
      }
    } finally {
      _autoRunning = false;
      notifyListeners();
      _releaseIfUnwatched();
    }
  }

  /// Run one stage. Analysis flows straight into normalisation: when stage 3
  /// ends, the finished analysis exists only in the engine until stage 4
  /// writes it, and leaving in between used to lose it.
  Future<void> runStage(int i) async {
    await _runStage(i);
    if (i == 2 && stages[2] == StageState.done && stages[3] != StageState.running) {
      await _runStage(3);
    }
    _releaseIfUnwatched();
  }

  /// The analyst decided to discard a saved analysis the engine refused.
  Future<void> discardCheckpointAndRun() async {
    refusal = null;
    try {
      File(checkpointPath).deleteSync();
    } catch (_) {}
    await runStage(2);
  }

  void keepRefusedCheckpoint() {
    refusal = null;
    notifyListeners();
    _releaseIfUnwatched();
  }

  void discardCheckpoint() {
    try {
      File(checkpointPath).deleteSync();
    } catch (_) {}
    notifyListeners();
  }

  /// Apply the analyst's corrections and re-run Load+Cleanup so the cleaned
  /// graph on screen reflects them (analysis stages reset — the analyst
  /// reviews the corrected network before spending minutes on it).
  Future<void> applyEdits(List<NetEdit> newEdits) async {
    edits = List.of(newEdits);
    saveEdits(params.docs, studyId, edits);
    stages[2] = StageState.idle;
    stages[3] = StageState.idle;
    notes[2] = '';
    notes[3] = '';
    ncLive = null;
    ncCuts = null;
    results = null;
    notifyListeners();
    await engine.stageFree();
    await _runStage(0);
    if (stages[0] == StageState.done) await _runStage(1);
    _releaseIfUnwatched();
  }

  static String _ago(DateTime t) {
    final s = DateTime.now().difference(t).inSeconds;
    return s < 60 ? '${s}s ago' : '${(s / 60).floor()}m ago';
  }

  String _radiusWords(int i) {
    final sorted = [...params.radii]..sort();
    if (i >= sorted.length) return 'Rn';
    final r = sorted[i];
    return r >= 1000 ? '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)} km' : '${r.round()} m';
  }

  /// The manifest-first rule (P9): write what this study is before anything
  /// is computed, so a run the app does not survive can be listed and
  /// continued. A finished study keeps its status until its analysis is
  /// actually re-run.
  void _writeStartManifest({required bool analysing}) {
    final meta = readStudyMeta(studyDir);
    final complete = meta != null && studyIsComplete(meta, studyDir);
    final now = DateTime.now();
    updateStudyMeta(
      studyDir,
      {
        if (_name.isNotEmpty) 'name': _name,
        'lat': params.lat,
        'lon': params.lon,
        'study_m': params.studyM,
        if (params.customStudyM && !params.isRegion) 'custom_study_m': true,
        'include_private': params.includePrivate,
        if (params.excludeMotorways && !params.isPedestrian) 'exclude_motorways': true,
        if (params.splitCurvedRoads) 'split_curved_roads': true,
        if (params.weightMode != 'none') 'weight_mode': params.weightMode,
        if (params.anchorPins.isNotEmpty) 'anchor_pins': params.anchorPins,
        if (params.slopeEnabled) 'slope_enabled': true,
        if (params.slopeEnabled) 'slope_strength': params.slopeStrength,
        if (params.baselineStudyId != null && params.baselineStudyId!.isNotEmpty)
          'baseline_study_id': params.baselineStudyId,
        'graph_variant': params.graphVariant,
        'exclude_shadow_footways': params.excludeShadowFootways,
        'radii': params.radii,
        'include_rn': params.includeRn,
        'nain_formula': nainFormulaPaper,
        if (params.studyBox != null) 'study_box': studyBoxToJson(params.studyBox!),
        if (params.regionName != null) 'region_name': params.regionName,
        'gates': gates.length,
        'gate_list': gates,
        'plan': {
          'radii_per_pass': params.radiiPerPass,
          'max_threads': params.maxThreads,
          'choice_sample': params.choiceSample,
        },
        if (!complete || analysing) 'status': 'running',
        if (!complete && meta?['started'] == null) 'started': now.toIso8601String(),
        if (analysing) 'analysis_started': true,
        if (meta == null) 'updated': now.toUtc().toIso8601String(),
      },
      remove: [
        'last_error',
        if (!(params.excludeMotorways && !params.isPedestrian)) 'exclude_motorways',
        if (!params.splitCurvedRoads) 'split_curved_roads',
        if (!(params.customStudyM && !params.isRegion)) 'custom_study_m',
      ],
    );
  }

  /// Keep a copy of the map inside the study while it is unfinished.
  Future<void> _adoptOwnExtract() async {
    final own = '$studyDir/$ownExtractFile';
    final src = extractPath;
    if (src == null || src == own) return;
    await File(src).copy(own);
    final srcMeta = File(src.replaceFirst(RegExp(r'\.json$'), '.meta.json'));
    if (srcMeta.existsSync()) {
      srcMeta.copySync('$studyDir/$ownExtractMetaFile');
    } else {
      File('$studyDir/$ownExtractMetaFile').writeAsStringSync(jsonEncode({
        'pin_lat': params.lat,
        'pin_lon': params.lon,
        'fetch_radius_m': params.fetchRadius,
      }));
    }
    extractPath = own;
  }

  /// Results are on disk: the checkpoint has done its job, and the study's
  /// copy of its map goes back to being the shared cache, so routes can
  /// still be traced on it later without fetching again.
  void _finishFiles() {
    try {
      final c = File(checkpointPath);
      if (c.existsSync()) c.deleteSync();
    } catch (_) {}
    final own = File('$studyDir/$ownExtractFile');
    if (!own.existsSync()) return;
    try {
      own.renameSync('${params.docs}/extract.json');
      final m = File('$studyDir/$ownExtractMetaFile');
      if (m.existsSync()) m.renameSync('${params.docs}/extract.meta.json');
      extractPath = '${params.docs}/extract.json';
    } catch (_) {
      try {
        own.deleteSync();
      } catch (_) {}
    }
  }

  void _check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  Future<void> _runStage(int i) async {
    if (_released) {
      // only Load can bring a released run back: nothing else survives in
      // the engine
      if (i != 0) {
        error = 'This run gave the engine back when it was left idle - run Load again';
        notifyListeners();
        return;
      }
      if (!await _reactivate()) return;
    }
    // hold the screen awake: iOS suspends (and then kills) backgrounded apps
    // mid-analysis - the likeliest cause of unexplained field crashes
    unawaited(WakelockPlus.enable().catchError((_) {}));
    stages[i] = StageState.running;
    error = null;
    notifyListeners();
    final la = params.lat, lo = params.lon;
    final sdir = studyDir;
    try {
      switch (i) {
        case 0:
          Directory(sdir).createSync(recursive: true);
          _writeStartManifest(analysing: false);
          extractPath ??= await acquireStudyExtract(
            params,
            onStatus: (s) {
              notes[0] = s;
              notifyListeners();
            },
          );
          await _adoptOwnExtract();
          var elevs = params.elevations;
          if (params.slopeEnabled && elevs.isEmpty) {
            notes[0] = 'Fetching Terrarium DEM elevation tiles...';
            notifyListeners();
            elevs = await sampleTerrariumElevationGrid(
              docs: params.docs,
              centerLat: params.lat,
              centerLon: params.lon,
              radiusM: params.fetchRadius,
              onStatus: (s) {
                notes[0] = s;
                notifyListeners();
              },
            );
          }
          final out = await engine.stageLoad(
              params.cfgJson(gates,
                  edits: edits.map((e) => e.toJson()).toList(),
                  extractPath: extractPath,
                  elevationsOverride: elevs),
              '');
          _check(out);
          final (pv, hdr) = await _loadPreviewBg(out, la, lo, sdir);
          rawPreview = pv;
          epsg = (hdr['epsg'] as num?)?.toInt();
          final utmOk = hdr['utm_ok'] != false;
          // which OpenStreetMap snapshot this study is made of, for the
          // pictures and anyone reproducing it
          updateStudyMeta(sdir, {
            'osm_source': hdr['source'],
            'osm_timestamp': hdr['timestamp'],
          });
          preview = pv;
          previewIsCleaned = false;
          // the projection is chosen from the pin, so it changes with
          // location - show which one measured this study
          notes[0] =
              '${pv.counts['edges']} raw links - ${pv.counts['network_km']} km - '
              '${hdr['source'] ?? '?'} @ ${(hdr['timestamp'] ?? '').toString().split('T').first}'
              '${epsg != null ? ' - measured in EPSG:$epsg' : ''}'
              '${utmOk ? '' : ' - WARNING: beyond UTM limits, distances unreliable'}';
          // A name from the map itself when the analyst gave none (P11):
          // the most important roads near the pin, and the downloaded region
          // it sits in. Editable from the header like any name.
          if (_name.isEmpty) {
            String? region;
            for (final r in listRegions(params.docs)) {
              if (r.complete && r.contains(la, lo)) {
                region = r.name;
                break;
              }
            }
            final n = composeStudyName(region, pv.roadsNearPin);
            if (n != null) {
              _name = n;
              updateStudyMeta(sdir, {'name': n});
            }
          }
        case 1:
          final out = await engine.stageClean();
          _check(out);
          final (pv, sum, orphanCount, orphanM) =
              await _cleanPreviewBg(out, la, lo, sdir);
          preview = pv;
          previewIsCleaned = true;
          ncLive = null;
          ncCuts = null;
          final parts = <String>[
            '${sum['junctions_induced'] ?? 0} T-joins',
            '${sum['endpoints_healed'] ?? 0} healed',
            '${sum['duplicates_removed'] ?? 0} dupes',
            if ((sum['roundabouts_collapsed'] ?? 0) != 0)
              '${sum['roundabouts_collapsed']} roundabouts',
            if ((sum['twin_pairs_merged'] ?? 0) != 0)
              '${sum['twin_pairs_merged']} twin pairs',
            if ((sum['slip_roads_removed'] ?? 0) != 0)
              '${sum['slip_roads_removed']} slips',
            if ((sum['stubs_trimmed'] ?? 0) != 0) '${sum['stubs_trimmed']} stubs',
            '${sum['gates_applied']} gates',
          ];
          notes[1] = parts.join(' - ');
          // L6: fragments the topology close excluded. Usually digitisation
          // gaps a manual link would rescue, occasionally genuine islands —
          // either way the analyst should see them before the analysis runs
          // on a network they were silently removed from.
          if (orphanCount > 0) {
            final km = orphanM / 1000.0;
            orphans = '$orphanCount stranded '
                '${orphanCount == 1 ? 'fragment' : 'fragments'} '
                '(${km.toStringAsFixed(km < 1 ? 2 : 1)} km) were excluded — '
                'open Inspect / edit to link any that are gaps in the map';
          } else {
            orphans = null;
          }
        case 2:
          if (!await _analyse()) return;
        case 3:
          // Engine streams the payload to disk; Dart never holds it as a
          // string. Display parses it back from the file, off the UI thread.
          Directory(sdir).createSync(recursive: true);
          final payloadPath = '$sdir/engine_out.json';
          final out = await engine.stageNormalize(jsonEncode({
            'export_dir': '${params.docs}/export_latest',
            'payload_path': payloadPath,
            'results_bin_path': '$sdir/results.bin',
          }));
          _check(out);
          final res = await parseStudyFileBg(payloadPath, la, lo,
              graphVariant: params.graphVariant);
          final normalized = jsonDecode(out) as Map<String, dynamic>;
          saveStudy(params, gates, null,
              epsg: epsg,
              name: _name,
              graphFp: normalized['graph_fp'] as String?,
              originsFp: normalized['origins_fp'] as String?);
          _finishFiles();
          clearLocalTombstone(params.docs, studyId);
          final mine = localStudy(params.docs, studyId);
          if (mine != null) unawaited(CloudSync.push(mine));
          unawaited(buildStudySidecars(sdir));
          // session deliberately NOT freed: route tracing (§8.5) needs the
          // same segment graph the analysis used. Freed on release.
          results = res;
          notes[3] = 'NACH & NAIN across ${res.radii.length} radii - bundle exported to Files';
      }
      stages[i] = StageState.done;
    } catch (e) {
      stages[i] = StageState.failed;
      error = '$e';
      if (File('$sdir/meta.json').existsSync()) {
        try {
          updateStudyMeta(sdir, {'last_error': '$e'});
        } catch (_) {}
      }
    } finally {
      if (!busy) unawaited(WakelockPlus.disable().catchError((_) {}));
      notifyListeners();
    }
  }

  /// Stage 3 of the pipeline. Returns false when it stopped without
  /// finishing — the analyst stopped it, or the engine refused a saved
  /// analysis and the analyst has to decide — leaving the stage idle.
  Future<bool> _analyse() async {
    final ckpt = checkpointPath;
    final sdir = studyDir;
    // A finished study being re-analysed: a checkpoint beside it is left
    // over from that finished run (the app died between writing its results
    // and tidying up) and must not be resumed into this one.
    final meta = readStudyMeta(sdir);
    if (meta != null && studyIsComplete(meta, sdir) && File(ckpt).existsSync()) {
      File(ckpt).deleteSync();
    }
    _writeStartManifest(analysing: true);
    // The size verdict is shown, not enforced: the analyst decides (owner
    // ruling 2026-08-22). Milestone saves make an interrupted run
    // recoverable rather than lost. Chunked: NC per origin is final as soon
    // as its chunk lands (coloured at the smallest radius); choice needs
    // every origin, so the full measures seal only when the last chunk
    // completes.
    anDone = 0;
    anTotal = 0;
    liveEtaMinutes = null;
    _rateSamples.clear();
    stopRequested = false;
    refusal = null;
    // §8: ask iOS to keep this process alive if the analyst backgrounds the
    // app mid-analysis. A no-op below iOS 26 or off iOS; expiry (normal, not
    // an error) is wired straight to the same stop the analyst's own Stop
    // button uses, which already checkpoints at the next chunk boundary.
    // try/finally so the lifeline is released on every exit below — stopped,
    // refused, or finished — without touching the three returns themselves.
    unawaited(ContinuedProcessing.start(title: displayName, subtitle: 'Analysing…'));
    ContinuedProcessing.onExpiring = requestStop;
    try {
      return await _runAnalysisChunks(ckpt, sdir);
    } finally {
      ContinuedProcessing.onExpiring = null;
      unawaited(ContinuedProcessing.stop());
    }
  }

  Future<bool> _runAnalysisChunks(String ckpt, String sdir) async {
    var passTotal = 0;
    var complete = false;
    while (!complete) {
      if (stopRequested) {
        final out = await engine.stageAnalyzeChunk(
            jsonEncode({'checkpoint_now': true, 'checkpoint_path': ckpt}));
        _check(out);
        final v = jsonDecode(out) as Map<String, dynamic>;
        if (v['checkpointed'] == true) lastSave = DateTime.now();
        stopRequested = false;
        _autoRunning = false;
        stages[2] = StageState.idle;
        notes[2] = 'Stopped at ${(progress * 100).floor()}% and saved - '
            'Continue here or from the Library, any time';
        return false;
      }
      final count = passTotal == 0 ? 400 : math.max(400, passTotal ~/ 60);
      final out = await engine.stageAnalyzeChunk(jsonEncode({
        'count': count,
        'checkpoint_path': ckpt,
        'checkpoint_every': backgrounded ? 1 : 6,
        // P5 item 4: when radii finish, write a study of the radii done so
        // far. Rn sorts last and is most of the compute, so this is what
        // turns "wait days for anything" into "the finite radii are ready
        // in hours".
        'payload_path': '$sdir/engine_out.json',
        'results_bin_path': '$sdir/results.bin',
      }));
      _check(out);
      final v = jsonDecode(out) as Map<String, dynamic>;
      final rejected = v['checkpoint_rejected'] as String?;
      if (rejected != null) {
        // Refused, not restarted: the analyst decides whether hours of saved
        // work are thrown away (audit C1).
        refusal = CheckpointRefusal(
            rejected, (v['checkpoint_progress'] as num?)?.toDouble() ?? 0);
        _autoRunning = false;
        stages[2] = StageState.idle;
        notes[2] = 'The saved analysis cannot be continued - see above';
        return false;
      }
      anDone = (v['done'] as num).toInt();
      anTotal = (v['total'] as num).toInt();
      _recordRateSample();
      passTotal = (v['pass_total'] as num?)?.toInt() ?? 0;
      complete = v['complete'] == true;
      if (v['resumed'] == true) {
        resumedRun = true;
        resumedAt = progress;
      }
      if (v['checkpointed'] == true) lastSave = DateTime.now();
      final pubd = (v['radii_published'] as num?)?.toInt() ?? 0;
      if (pubd > radiiReady) {
        // a study of the finished radii is now on disk and openable
        saveStudy(params, gates, null, epsg: epsg, status: 'running', name: _name);
        radiiReady = pubd;
      }
      final ph = (v['phase'] ?? '') as String;
      subStep = switch (ph) {
        'segment_map' => '3a - building the segment map',
        'traversing' => '3b - angular traversal from every street',
        'finalising' => '3c - finalising choice and depth',
        _ => subStep,
      };
      final pv = v['nc_preview'] as List? ?? [];
      final nseg = (v['segments'] as num?)?.toInt() ?? 0;
      if (pv.isNotEmpty && nseg > 0) {
        ncLive ??= List<double?>.filled(nseg, null);
        if (ncLive!.length == nseg) {
          for (final e in pv) {
            final o = ((e as List)[0] as num).toInt();
            if (o < ncLive!.length) ncLive![o] = (e[1] as num).toDouble();
          }
          final vals = ncLive!.whereType<double>().toList()..sort();
          if (vals.length >= 25) {
            ncCuts = [
              for (var q = 1; q < 5; q++)
                vals[math.min(vals.length - 1, vals.length * q ~/ 5)]
            ];
          }
        }
      }
      if (!complete) {
        final from = (v['pass_from'] as num?)?.toInt() ?? 0;
        final to = (v['pass_to'] as num?)?.toInt() ?? 0;
        final pd = (v['pass_done'] as num?)?.toInt() ?? 0;
        final nr = params.radii.length + 1;
        // a batched run says which radii this pass is working on
        final which = to - from < nr && to > from
            ? 'radii ${_radiusWords(from)}${to - from > 1 ? '-${_radiusWords(to - 1)}' : ''}: '
            : '';
        final saved = lastSave == null ? '' : ' · saved ${_ago(lastSave!)}';
        final eta = liveEtaMinutes == null ? '' : ' · ${etaWords(liveEtaMinutes!)} left';
        notes[2] = '$which$pd / $passTotal origins · '
            '${(100 * progress).toStringAsFixed(0)}%$eta$saved';
      }
      // cheap; a no-op off iOS, and the system only shows it once the
      // analyst has actually backgrounded the app
      ContinuedProcessing.progress(anDone, anTotal, subtitle: notes[2]);
      notifyListeners();
    }
    final out = await engine.stageAnalyze(); // sealed - fetches counts only
    _check(out);
    final counts = await _parseCountsBg(out);
    notes[2] =
        '${counts['segments']} segments - ${counts['in_study']} in study area - NC/TD/CH computed';
    return true;
  }
}
