// The "Re-run…" sheet (§2, docs/ux-round-2026-09-18.md): add radii to a
// finished study exactly, drop radii with no compute at all, or recompute
// everything. Each request reads the study fresh from disk rather than
// trusting whatever the caller already has in memory — the whole safety
// case for add-radii is catching drift since the study was last saved.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'acquire.dart';
import 'cloud_sync.dart';
import 'device_budget.dart';
import 'models.dart';
import 'nain.dart';
import 'pipeline.dart';
import 'radii_merge.dart';
import 'results_bin_io.dart';
import 'study_store.dart';

String _studyIdFromDir(String dir) =>
    dir.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).last;

/// What a Re-run… choice asks a study to do. Move-pin is NOT here — it does
/// not act on an existing study's results, it creates a new one (move_pin.dart).
sealed class RerunRequest {
  const RerunRequest();
}

class RecomputeAll extends RerunRequest {
  const RecomputeAll();
}

/// Toggle per-study curve splitting ON or OFF on an existing study and
/// recompute all its radii in place.
class RecomputeWithCurveSplitting extends RerunRequest {
  final bool splitCurvedRoads;
  const RecomputeWithCurveSplitting(this.splitCurvedRoads);
}

/// Radii not yet in the study. Computed in a fresh session over the SAME
/// network (checked, not assumed) and unioned in — exact, and costs only
/// the new radii, never Rn again (the study already has it).
class AddRadii extends RerunRequest {
  final List<double> radii;
  const AddRadii(this.radii);
}

/// Radii to drop. No compute — the study just loses columns.
class RemoveRadii extends RerunRequest {
  final List<double> radii;
  const RemoveRadii(this.radii);
}

/// Step 3, item 5: the same pin, radii and private setting, computed as the
/// OTHER graph variant — a sibling study (its own id, `_ped` suffixed or
/// not), never a modification of the study this sheet was opened from.
class RunAsVariant extends RerunRequest {
  final String graphVariant;
  const RunAsVariant(this.graphVariant);
}

/// v1.3a: Create a linked "Test Alternate" sibling study carrying additional
/// edits (sketched streets, cleared site parcels, imported drawings, gates)
/// against this baseline, reusing the cached OSM extract with zero re-fetch.
class CreateAlternate extends RerunRequest {
  final String label;
  final List<NetEdit> extraEdits;
  const CreateAlternate(this.label, this.extraEdits);
}

Map<String, dynamic> _readMeta(String dir) =>
    jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map<String, dynamic>;

List<Map<String, double>> _gatesFromMeta(Map<String, dynamic> meta) => [
      for (final g in (meta['gate_list'] as List? ?? const []))
        {
          'lat': ((g as Map)['lat'] as num).toDouble(),
          'lon': (g['lon'] as num).toDouble(),
        },
    ];

double _studyMFromMeta(Map<String, dynamic> meta) =>
    (meta['study_m'] as num?)?.toDouble() ?? 2000.0;

List<double> _radiiFromMeta(Map<String, dynamic> meta) =>
    ((meta['radii'] as List?) ?? const [])
        .map((r) => (r as num).toDouble())
        .toList();

/// The engine's own label for a radius value — must match ss-core's
/// radius_label (export.rs) exactly, since it is the key results.bin and
/// engine_out.json store per-radius columns under.
String radiusLabelOf(double r) => r.isInfinite ? 'n' : r.toInt().toString();

Future<(int, int)> _planFor(List<double> radii,
    {String? docs,
    StudyBox? box,
    bool pedestrian = false,
    bool includeRn = true,
    double? studyM}) async {
  final budget = await DeviceBudget.read();
  // a region study is the whole region, not a 2xRmax circle (P26): count it
  // from its cells, off the UI thread
  final rmax = radii.reduce(math.max);
  final segs = box != null && docs != null
      ? await regionSegmentsBg(docs, box, pedestrian: pedestrian)
      : estimateSegmentsForRadius(fetchRadiusFor(rmax, studyM ?? rmax));
  final per = radiiPerPassFor(segs, radii.length + (includeRn ? 1 : 0), budget);
  return (per, workerCapFor(segs, per, budget));
}

/// P26: what a walkable recompute (or Run as walkable) will leave out of a
/// study that has more — the radii over 2 km, and Rn — as the labels the
/// sheet names ("R5000", "Rn"). Empty when nothing is lost. A vehicular
/// target loses nothing.
List<String> walkableCapDrops(
    {required List<double> radii, required bool hasRn, required String graphVariant}) {
  if (graphVariant != 'pedestrian') return const [];
  return [
    for (final r in radii)
      if (r > walkableMaxRadiusM) 'R${r.round()}',
    if (hasRn) 'Rn',
  ];
}

/// The settings a re-run starts from: the study's own, from its meta.json,
/// with a region study's box and name carried along (P26).
StudyParams _paramsFromMeta(
  Map<String, dynamic> meta,
  String docs, {
  required List<double> radii,
  required String graphVariant,
  required int per,
  required int threads,
  bool? includeRn,
  double? studyM,
  bool? customStudyM,
  bool? splitCurvedRoads,
  String? alternateId,
  String? baselineStudyId,
}) =>
    StudyParams(
      lat: (meta['lat'] as num).toDouble(),
      lon: (meta['lon'] as num).toDouble(),
      studyM: studyM ?? (meta['study_m'] as num?)?.toDouble() ?? 2000.0,
      customStudyM: customStudyM ?? (meta['custom_study_m'] == true),
      radii: radii,
      includePrivate: meta['include_private'] == true,
      // P33: a vehicular re-run keeps the switch; a walkable one has none
      excludeMotorways:
          graphVariant != 'pedestrian' && meta['exclude_motorways'] == true,
      splitCurvedRoads: splitCurvedRoads ?? (meta['split_curved_roads'] == true),
      docs: docs,
      graphVariant: graphVariant,
      excludeShadowFootways: (meta['exclude_shadow_footways'] as bool?) ?? true,
      radiiPerPass: per,
      maxThreads: threads,
      studyBox: studyBoxFromJson(meta['study_box']),
      regionName: meta['region_name'] as String?,
      includeRn: includeRn,
      weightMode: (meta['weight_mode'] as String?) ?? 'none',
      anchorPins: [
        for (final p in (meta['anchor_pins'] as List? ?? const []))
          if (p is Map) Map<String, dynamic>.from(p),
      ],
      slopeEnabled: meta['slope_enabled'] == true,
      slopeStrength: (meta['slope_strength'] as num?)?.toDouble() ?? 1.0,
      alternateId: alternateId,
      baselineStudyId: baselineStudyId ?? (meta['baseline_study_id'] as String?),
    );

/// P26: the radii a walkable run of this study may use, or a refusal that
/// says why there are none.
List<double> _walkableRadiiOrRefuse(List<double> radii) {
  final kept = capWalkableRadii(radii);
  if (kept.isEmpty) {
    throw const RadiiMergeRefused(
        'Walkable studies use radii of 2 km or less, and this study has none. '
        'Start a walkable study from the pin screen with the radii you want.');
  }
  return kept;
}

/// A candidate radius the study cannot add exactly, because its 2xRmax
/// fetch extent is bigger than the map the study already has on disk — that
/// is not "add a radius", it is a bigger map, which changes every choice
/// value (§2: choice is a sum over every origin the map contains). Offered
/// radii are filtered to this before the analyst ever sees them, but the
/// fingerprint check after the (cheap) compute is the real guarantee.
bool radiusFitsExistingMap(Map<String, dynamic> meta, double candidate) {
  final studyM = (meta['study_m'] as num?)?.toDouble() ?? 2000.0;
  return radiusFitsMap(studyM, _radiiFromMeta(meta), candidate);
}

/// Same check, from what a screen already holds in memory (studyM + the
/// radii it is displaying) rather than a meta map — so the results screen's
/// Add radii sheet can filter its own candidate list without reading
/// meta.json a second time. See radiusFitsExistingMap for why this matters.
bool radiusFitsMap(double studyM, List<double> existingRadii, double candidate) {
  if (existingRadii.isEmpty) return true;
  final oldFetch = fetchRadiusFor(existingRadii.reduce(math.max), studyM);
  final needed = fetchRadiusFor(candidate, studyM);
  return needed <= oldFetch + 1.0; // metres of slack for rounding
}

Future<StudyResults> _rerunResults(
        String studyDir, double lat, double lon, String graphVariant) =>
    parseStudyFileBg('$studyDir/engine_out.json', lat, lon,
        graphVariant: graphVariant);

Future<void> _rebuildSidecars(String studyDir) => buildStudySidecars(studyDir);

/// dispatch for the sheet: one entry point regardless of which choice was made.
Future<StudyResults> handleRerun(
  String studyDir,
  String docs,
  RerunRequest req, {
  void Function(int done, int total)? onProgress,
}) {
  switch (req) {
    case RecomputeAll():
      return recomputeAll(studyDir, docs, onProgress: onProgress);
    case RecomputeWithCurveSplitting(splitCurvedRoads: final s):
      return recomputeAll(studyDir, docs,
          splitCurvedRoads: s, onProgress: onProgress);
    case AddRadii(radii: final r):
      return addRadii(studyDir, docs, r, onProgress: onProgress);
    case RemoveRadii(radii: final r):
      return removeRadiiFromStudy(studyDir, r);
    case RunAsVariant(graphVariant: final v):
      return runAsVariant(studyDir, docs, v, onProgress: onProgress);
    case CreateAlternate(label: final label, extraEdits: final extra):
      return createAlternateStudy(
        studyDir,
        docs,
        label: label,
        extraEdits: extra,
        onProgress: onProgress,
      ).then((r) => r.results);
  }
}

/// v1.3a: Create and run a linked Test Alternate sibling study (`<base>_alt_<ts>`)
/// with [extraEdits] appended to the baseline's edits, reusing the cached OSM map.
Future<({StudyResults results, String studyId, String studyDir})>
    createAlternateStudy(
  String baseStudyDir,
  String docs, {
  required String label,
  required List<NetEdit> extraEdits,
  void Function(int done, int total)? onProgress,
}) async {
  final meta = _readMeta(baseStudyDir);
  final baseId = _studyIdFromDir(baseStudyDir);
  final lat = (meta['lat'] as num).toDouble();
  final lon = (meta['lon'] as num).toDouble();
  final graphVariant = (meta['graph_variant'] as String?) ?? 'vehicular';
  final walkable = graphVariant == 'pedestrian';
  final radii = _radiiFromMeta(meta);
  final gates = _gatesFromMeta(meta);
  final box = studyBoxFromJson(meta['study_box']);
  final studyM = _studyMFromMeta(meta);
  final includeRn = (meta['include_rn'] as bool?) ?? !walkable;
  final (per, threads) = await _planFor(
    radii,
    docs: docs,
    box: box,
    pedestrian: walkable,
    includeRn: includeRn,
    studyM: studyM,
  );

  final stamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final altId = '${baseId}_alt_$stamp';
  final baseName = ((meta['name'] as String?) ?? baseId).trim();
  final cleanLabel = label.trim().isEmpty ? 'Alternate' : label.trim();
  final altName = '$baseName — $cleanLabel';

  final p = _paramsFromMeta(
    meta,
    docs,
    radii: radii,
    graphVariant: graphVariant,
    per: per,
    threads: threads,
    includeRn: includeRn,
    studyM: studyM,
    alternateId: altId,
    baselineStudyId: baseId,
  );

  final combinedEdits = [...loadEdits(docs, baseId), ...extraEdits];
  saveEdits(docs, altId, combinedEdits);

  final extractPath = await acquireStudyExtract(p);
  final out = await runFullPipeline(
    p,
    extractPath,
    gates,
    edits: combinedEdits,
    onProgress: onProgress,
  );
  final header = jsonDecode(out) as Map<String, dynamic>;
  saveStudy(
    p,
    gates,
    null,
    epsg: (header['epsg'] as num?)?.toInt() ?? (meta['epsg'] as num?)?.toInt(),
    name: altName,
    graphFp: header['graph_fp'] as String?,
    originsFp: header['origins_fp'] as String?,
  );
  updateStudyMeta(p.studyDir, {
    'baseline_study_id': baseId,
    'alternate_label': cleanLabel,
  });
  final mine = localStudy(docs, altId);
  if (mine != null) unawaited(CloudSync.push(mine));
  unawaited(_rebuildSidecars(p.studyDir));
  final res = await _rerunResults(p.studyDir, lat, lon, graphVariant);
  return (results: res, studyId: altId, studyDir: p.studyDir);
}

/// Find studies on disk that can be Δ-compared against [currentStudyId]
/// (its parent baseline, any alternates branched from it, or same-pin studies).
List<({String id, String name, String dir, bool isBaseline})>
    listComparableStudies(String docs, String currentStudyId) {
  final root = Directory('$docs/studies');
  if (!root.existsSync()) return const [];
  final curMeta = readStudyMeta('$docs/studies/$currentStudyId');
  final curBase = curMeta?['baseline_study_id'] as String?;
  final curLat = (curMeta?['lat'] as num?)?.toDouble();
  final curLon = (curMeta?['lon'] as num?)?.toDouble();

  final out = <({String id, String name, String dir, bool isBaseline})>[];
  for (final ent in root.listSync()) {
    if (ent is! Directory) continue;
    final id = _studyIdFromDir(ent.path);
    if (id == currentStudyId) continue;
    if (!File('${ent.path}/engine_out.json').existsSync() &&
        !File('${ent.path}/results.bin').existsSync()) {
      continue;
    }
    final m = readStudyMeta(ent.path);
    if (m == null) continue;
    final isParentBase = curBase != null && id == curBase;
    final isChildAlt = m['baseline_study_id'] == currentStudyId;
    final samePin = curLat != null &&
        curLon != null &&
        ((m['lat'] as num?)?.toDouble() ?? 999) - curLat != 999 &&
        (((m['lat'] as num?)?.toDouble() ?? 999) - curLat).abs() < 0.005 &&
        (((m['lon'] as num?)?.toDouble() ?? 999) - curLon).abs() < 0.005;
    if (isParentBase || isChildAlt || samePin) {
      out.add((
        id: id,
        name: ((m['name'] as String?) ?? id).trim(),
        dir: ent.path,
        isBaseline: isParentBase,
      ));
    }
  }
  out.sort((a, b) {
    if (a.isBaseline != b.isBaseline) return a.isBaseline ? -1 : 1;
    return a.name.compareTo(b.name);
  });
  return out;
}

/// The existing whole-study re-run, consolidated into one place (results
/// screen and library used to each carry a near-identical copy of this).
Future<StudyResults> recomputeAll(
  String studyDir,
  String docs, {
  bool? splitCurvedRoads,
  void Function(int done, int total)? onProgress,
}) async {
  final meta = _readMeta(studyDir);
  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  // Recompute keeps the variant this study was set up with — it is not
  // an invitation to switch (that is Run as walkable/vehicular, below).
  final graphVariant = (meta['graph_variant'] as String?) ?? 'vehicular';
  final walkable = graphVariant == 'pedestrian';
  // P26: a walkable recompute is capped at 2 km, without Rn; the sheet has
  // already told the analyst what that leaves out (walkableCapDrops)
  final radii =
      walkable ? _walkableRadiiOrRefuse(_radiiFromMeta(meta)) : _radiiFromMeta(meta);
  final gates = _gatesFromMeta(meta);
  final box = studyBoxFromJson(meta['study_box']);
  final customArea = meta['custom_study_m'] == true && box == null;
  // P32: a walkable pin study's area is its largest radius unless the analyst
  // explicitly picked a larger custom study area on the pin screen
  final targetStudyM = walkable && box == null && !customArea
      ? walkableStudyArea(_studyMFromMeta(meta), radii)
      : _studyMFromMeta(meta);
  final (per, threads) = await _planFor(radii,
      docs: docs,
      box: box,
      pedestrian: walkable,
      includeRn: !walkable,
      studyM: targetStudyM);
  final curId = _studyIdFromDir(studyDir);
  final p = _paramsFromMeta(meta, docs,
      radii: radii,
      graphVariant: graphVariant,
      per: per,
      threads: threads,
      studyM: targetStudyM,
      customStudyM: customArea,
      splitCurvedRoads: splitCurvedRoads,
      alternateId: curId.contains('_alt_') ? curId : null);
  final extractPath = await acquireStudyExtract(p);
  final out = await runFullPipeline(p, extractPath, gates, onProgress: onProgress);
  final header = jsonDecode(out) as Map<String, dynamic>;
  saveStudy(p, gates, null,
      epsg: (header['epsg'] as num?)?.toInt() ?? (meta['epsg'] as num?)?.toInt(),
      graphFp: header['graph_fp'] as String?,
      originsFp: header['origins_fp'] as String?);
  final mine = localStudy(docs, p.studyId);
  if (mine != null) unawaited(CloudSync.push(mine));
  unawaited(_rebuildSidecars(studyDir));
  return _rerunResults(studyDir, lat, lon, p.graphVariant);
}

/// Step 3, item 5: same pin, radii and private setting, run as the OTHER
/// graph variant — a sibling study, name suffixed, the original untouched.
Future<StudyResults> runAsVariant(
  String studyDir,
  String docs,
  String graphVariant, {
  void Function(int done, int total)? onProgress,
}) async {
  final meta = _readMeta(studyDir);
  if (studyBoxFromJson(meta['study_box']) != null) {
    // a region study is walkable by definition (P26); there is no pin to
    // run a vehicular sibling at
    throw const RadiiMergeRefused(
        'A region study is walkable only. Drop a pin to run a vehicular study.');
  }
  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  final walkable = graphVariant == 'pedestrian';
  // P26: a walkable sibling is capped at 2 km, without Rn
  final radii =
      walkable ? _walkableRadiiOrRefuse(_radiiFromMeta(meta)) : _radiiFromMeta(meta);
  final gates = _gatesFromMeta(meta);
  final oldName = (meta['name'] as String?)?.trim();
  final suffix = walkable ? ' (walkable)' : ' (vehicular)';
  final newName = (oldName == null || oldName.isEmpty) ? '' : '$oldName$suffix';
  final targetStudyM =
      walkable ? walkableStudyArea(_studyMFromMeta(meta), radii) : _studyMFromMeta(meta);
  final (per, threads) =
      await _planFor(radii, includeRn: !walkable, studyM: targetStudyM);
  // P32: the walkable copy is sized to the walkable scale, not to the
  // vehicular study's area; a vehicular copy keeps what it has
  final p = _paramsFromMeta(meta, docs,
      radii: radii,
      graphVariant: graphVariant,
      per: per,
      threads: threads,
      studyM: targetStudyM,
      customStudyM: !walkable && meta['custom_study_m'] == true);
  final extractPath = await acquireStudyExtract(p);
  final out = await runFullPipeline(p, extractPath, gates, onProgress: onProgress);
  final header = jsonDecode(out) as Map<String, dynamic>;
  saveStudy(p, gates, null,
      epsg: (header['epsg'] as num?)?.toInt() ?? (meta['epsg'] as num?)?.toInt(),
      name: newName.isEmpty ? null : newName,
      graphFp: header['graph_fp'] as String?,
      originsFp: header['origins_fp'] as String?);
  final mine = localStudy(docs, p.studyId);
  if (mine != null) unawaited(CloudSync.push(mine));
  unawaited(_rebuildSidecars(p.studyDir));
  return _rerunResults(p.studyDir, lat, lon, graphVariant);
}

/// §2's exact add-radii: the new radii are computed in a fresh session over
/// the study's own network, checked against it (graph_fp/origins_fp, not
/// assumed), and unioned into the stored results — the old radii are never
/// recomputed, only copied forward verbatim (radii_merge.dart).
Future<StudyResults> addRadii(
  String studyDir,
  String docs,
  List<double> newRadii, {
  void Function(int done, int total)? onProgress,
}) async {
  // P31: never merge NAIN made by two formulas. A study still carrying
  // NC^1.2/(TD+2) is brought to the paper's formula first, from its own NC
  // and TD (no engine run); the radii being added are computed with it.
  await ensurePaperNain(studyDir, rebuildSidecars: buildStudySidecars);
  final meta = _readMeta(studyDir);
  if (studyNainFormula(meta) != nainFormulaPaper) {
    throw const RadiiMergeRefused(
        'This study\'s NAIN was made with an earlier formula and cannot be '
        'updated in place. Use Recompute all.');
  }
  if ((meta['engine_build'] as num?)?.toInt() != engineNumbersBuild) {
    throw const RadiiMergeRefused(
        'This study was computed by an earlier engine. Recompute all first '
        '— radii can be added to it exactly after that.');
  }
  final oldFp = meta['graph_fp'] as String?;
  final oldOriginsFp = meta['origins_fp'] as String?;
  if (oldFp == null) {
    throw const RadiiMergeRefused(
        "This study was computed before radii could be added exactly — it "
        "has no recorded network fingerprint. Use Recompute all; radii can "
        "be added to it afterwards.");
  }
  final existing = _radiiFromMeta(meta).toSet();
  final add = newRadii.where((r) => !existing.contains(r)).toSet().toList();
  if (add.isEmpty) {
    throw const RadiiMergeRefused('Every requested radius is already in this study.');
  }
  final graphVariant = (meta['graph_variant'] as String?) ?? 'vehicular';
  final box = studyBoxFromJson(meta['study_box']);
  for (final r in add) {
    // P26: walkable radii are capped at 2 km
    if (graphVariant == 'pedestrian' && r > walkableMaxRadiusM) {
      throw RadiiMergeRefused(
          'R${r.round()} is over the 2 km limit for walkable studies.');
    }
    // P26: a region study's faded edge band is as wide as its largest
    // radius. A larger one widens the band, which changes which streets are
    // in the study — that is Recompute all, not an exact add.
    if (box != null) {
      final rmax = existing.isEmpty ? 0.0 : existing.reduce(math.max);
      if (r > rmax) {
        throw RadiiMergeRefused(
            'R${r.round()} is larger than this region study\'s largest radius. '
            'It would widen the faded band along the region\'s edge, which '
            'changes which streets are in the study, so it needs Recompute all '
            'with the new radii.');
      }
      continue;
    }
    if (!radiusFitsExistingMap(meta, r)) {
      throw RadiiMergeRefused(
          'R${r.round()} needs a bigger map than this study has (its own '
          'fetch rule is 2x the largest radius) — that changes every choice '
          'value, so it needs Recompute all, not Add radii.');
    }
  }

  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  final studyM = (meta['study_m'] as num?)?.toDouble() ?? 2000.0;
  final gates = _gatesFromMeta(meta);
  final (per, threads) = await _planFor(add,
      docs: docs,
      box: box,
      pedestrian: graphVariant == 'pedestrian',
      includeRn: false,
      studyM: studyM);
  final pAdd = _paramsFromMeta(meta, docs,
      radii: add, graphVariant: graphVariant, per: per, threads: threads,
      includeRn: false);
  final String extractPath;
  if (box != null) {
    // the region's own map; its in-study band is set by the study's largest
    // radius, not by the radii being added — hence the check above
    extractPath = await acquireStudyExtract(pAdd);
  } else {
    final oldFetchR = fetchRadiusFor(_radiiFromMeta(meta).reduce(math.max), studyM);
    extractPath =
        await acquireExtract(docs: docs, lat: lat, lon: lon, fetchR: oldFetchR);
  }

  final tmp = Directory.systemTemp.createTempSync('ss_add_radii');
  try {
    final out = await runFullPipeline(pAdd, extractPath, gates,
        onProgress: onProgress, outDir: tmp.path, exportDir: null, includeRn: false);
    final header = jsonDecode(out) as Map<String, dynamic>;
    final newFp = header['graph_fp'] as String?;
    final newOriginsFp = header['origins_fp'] as String?;
    if (newFp != oldFp || newOriginsFp != oldOriginsFp) {
      throw const RadiiMergeRefused(
          'The street network has changed since this study was computed '
          '(a gate, a correction, or the base map) — use Recompute all '
          'instead.');
    }

    final oldBin =
        readResultsBinRaw(File('$studyDir/results.bin').readAsBytesSync());
    final addedBinFull =
        readResultsBinRaw(File('${tmp.path}/results.bin').readAsBytesSync());
    // The delta session may carry extra columns it did not need to (there
    // are none here, since includeRn:false above, but keep this honest
    // regardless of how the session was built) — only union what was asked.
    final wanted = add.map(radiusLabelOf).toSet();
    final unwanted = addedBinFull.radii.toSet().difference(wanted);
    final addedBin =
        unwanted.isEmpty ? addedBinFull : dropRadii(addedBinFull, unwanted);
    final merged = unionRadii(oldBin, addedBin);

    await drainSidecarWrites();
    final oldHeader = readEngineOutHeader('$studyDir/engine_out.json');
    writeMergedStudy(studyDir, merged, oldHeader);
    updateStudyMeta(studyDir, {
      'radii': [...existing, ...add],
      'updated': DateTime.now().toUtc().toIso8601String(),
    });
    final mine = localStudy(docs, _studyIdFromDir(studyDir));
    if (mine != null) unawaited(CloudSync.push(mine));
    unawaited(_rebuildSidecars(studyDir));
    return await _rerunResults(
        studyDir, lat, lon, (meta['graph_variant'] as String?) ?? 'vehicular');
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

/// Drop radii from a finished study. No engine call — this is pure
/// bookkeeping, the same reason it can never be wrong the way a computed
/// value could be.
Future<StudyResults> removeRadiiFromStudy(String studyDir, List<double> drop) async {
  await drainSidecarWrites();
  final meta = _readMeta(studyDir);
  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  final oldBin = readResultsBinRaw(File('$studyDir/results.bin').readAsBytesSync());
  final dropLabels = drop.map(radiusLabelOf).toSet();
  final trimmed = dropRadii(oldBin, dropLabels);
  final oldHeader = readEngineOutHeader('$studyDir/engine_out.json');
  writeMergedStudy(studyDir, trimmed, oldHeader);
  final keep = _radiiFromMeta(meta).where((r) => !drop.contains(r)).toList();
  updateStudyMeta(studyDir, {
    'radii': keep,
    'updated': DateTime.now().toUtc().toIso8601String(),
  });
  final docsDir = Directory(studyDir).parent.parent.path;
  final mine = localStudy(docsDir, _studyIdFromDir(studyDir));
  if (mine != null) unawaited(CloudSync.push(mine));
  unawaited(_rebuildSidecars(studyDir));
  return _rerunResults(
      studyDir, lat, lon, (meta['graph_variant'] as String?) ?? 'vehicular');
}
