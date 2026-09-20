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
import 'device_budget.dart';
import 'models.dart';
import 'pipeline.dart';
import 'radii_merge.dart';
import 'results_bin_io.dart';
import 'study_store.dart';

/// What a Re-run… choice asks a study to do. Move-pin is NOT here — it does
/// not act on an existing study's results, it creates a new one (move_pin.dart).
sealed class RerunRequest {
  const RerunRequest();
}

class RecomputeAll extends RerunRequest {
  const RecomputeAll();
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

Map<String, dynamic> _readMeta(String dir) =>
    jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map<String, dynamic>;

List<Map<String, double>> _gatesFromMeta(Map<String, dynamic> meta) => [
      for (final g in (meta['gate_list'] as List? ?? const []))
        {
          'lat': ((g as Map)['lat'] as num).toDouble(),
          'lon': (g['lon'] as num).toDouble(),
        },
    ];

List<double> _radiiFromMeta(Map<String, dynamic> meta) =>
    ((meta['radii'] as List?) ?? const [])
        .map((r) => (r as num).toDouble())
        .toList();

/// The engine's own label for a radius value — must match ss-core's
/// radius_label (export.rs) exactly, since it is the key results.bin and
/// engine_out.json store per-radius columns under.
String radiusLabelOf(double r) => r.isInfinite ? 'n' : r.toInt().toString();

Future<(int, int)> _planFor(List<double> radii) async {
  final budget = await DeviceBudget.read();
  final segs = estimateSegmentsForRadius(2.0 * radii.reduce(math.max));
  final per = radiiPerPassFor(segs, radii.length + 1, budget);
  return (per, workerCapFor(segs, per, budget));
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
    case AddRadii(radii: final r):
      return addRadii(studyDir, docs, r, onProgress: onProgress);
    case RemoveRadii(radii: final r):
      return removeRadiiFromStudy(studyDir, r);
    case RunAsVariant(graphVariant: final v):
      return runAsVariant(studyDir, docs, v, onProgress: onProgress);
  }
}

/// The existing whole-study re-run, consolidated into one place (results
/// screen and library used to each carry a near-identical copy of this).
Future<StudyResults> recomputeAll(
  String studyDir,
  String docs, {
  void Function(int done, int total)? onProgress,
}) async {
  final meta = _readMeta(studyDir);
  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  final radii = _radiiFromMeta(meta);
  final gates = _gatesFromMeta(meta);
  final (per, threads) = await _planFor(radii);
  final p = StudyParams(
    lat: lat,
    lon: lon,
    studyM: (meta['study_m'] as num?)?.toDouble() ?? 2000.0,
    radii: radii,
    includePrivate: meta['include_private'] == true,
    docs: docs,
    // Recompute keeps the variant this study was set up with — it is not
    // an invitation to switch (that is Run as walkable/vehicular, below).
    graphVariant: (meta['graph_variant'] as String?) ?? 'vehicular',
    excludeShadowFootways: (meta['exclude_shadow_footways'] as bool?) ?? true,
    radiiPerPass: per,
    maxThreads: threads,
  );
  final extractPath = await acquireExtract(
      docs: docs, lat: lat, lon: lon, fetchR: p.fetchRadius);
  final out = await runFullPipeline(p, extractPath, gates, onProgress: onProgress);
  final header = jsonDecode(out) as Map<String, dynamic>;
  saveStudy(p, gates, null,
      graphFp: header['graph_fp'] as String?, originsFp: header['origins_fp'] as String?);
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
  final lat = (meta['lat'] as num).toDouble(), lon = (meta['lon'] as num).toDouble();
  final radii = _radiiFromMeta(meta);
  final gates = _gatesFromMeta(meta);
  final oldName = (meta['name'] as String?)?.trim();
  final suffix = graphVariant == 'pedestrian' ? ' (walkable)' : ' (vehicular)';
  final newName = (oldName == null || oldName.isEmpty) ? '' : '$oldName$suffix';
  final (per, threads) = await _planFor(radii);
  final p = StudyParams(
    lat: lat,
    lon: lon,
    studyM: (meta['study_m'] as num?)?.toDouble() ?? 2000.0,
    radii: radii,
    includePrivate: meta['include_private'] == true,
    docs: docs,
    graphVariant: graphVariant,
    excludeShadowFootways: (meta['exclude_shadow_footways'] as bool?) ?? true,
    radiiPerPass: per,
    maxThreads: threads,
  );
  final extractPath = await acquireExtract(
      docs: docs, lat: lat, lon: lon, fetchR: p.fetchRadius);
  final out = await runFullPipeline(p, extractPath, gates, onProgress: onProgress);
  final header = jsonDecode(out) as Map<String, dynamic>;
  saveStudy(p, gates, null,
      name: newName.isEmpty ? null : newName,
      graphFp: header['graph_fp'] as String?, originsFp: header['origins_fp'] as String?);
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
  final meta = _readMeta(studyDir);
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
  for (final r in add) {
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
  final (per, threads) = await _planFor(add);
  final pAdd = StudyParams(
    lat: lat,
    lon: lon,
    studyM: studyM,
    radii: add,
    includePrivate: meta['include_private'] == true,
    docs: docs,
    graphVariant: (meta['graph_variant'] as String?) ?? 'vehicular',
    excludeShadowFootways: (meta['exclude_shadow_footways'] as bool?) ?? true,
    radiiPerPass: per,
    maxThreads: threads,
  );
  final oldFetchR = fetchRadiusFor(_radiiFromMeta(meta).reduce(math.max), studyM);
  final extractPath =
      await acquireExtract(docs: docs, lat: lat, lon: lon, fetchR: oldFetchR);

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

    final oldHeader = readEngineOutHeader('$studyDir/engine_out.json');
    writeMergedStudy(studyDir, merged, oldHeader);
    updateStudyMeta(studyDir, {
      'radii': [...existing, ...add],
      'updated': DateTime.now().toUtc().toIso8601String(),
    });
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
  unawaited(_rebuildSidecars(studyDir));
  return _rerunResults(
      studyDir, lat, lon, (meta['graph_variant'] as String?) ?? 'vehicular');
}
