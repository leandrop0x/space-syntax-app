// §2's Move pin: relocating a study is a FULL re-run, never a stitch.
// Choice is a sum over every origin the map contains, so a different pin
// means a different map means every choice value can change — there is no
// safe partial reuse the way there is for radii (radii_merge.dart). What
// DOES carry over is everything that is not the network itself: the name,
// radii, private-roads setting, and the analyst's own gates and edits —
// each replayed only where it still falls inside the new map, and counted
// when it does not, so nothing is silently dropped.
//
// See docs/ux-round-2026-09-18.md §2 ("2c. Move pin").

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'acquire.dart';
import 'pipeline.dart';
import 'rerun.dart' show walkableCapDrops;
import 'study_store.dart';

/// One gate or edit's carry/drop verdict is a pure distance-from-the-new-pin
/// test: does it still fall inside the map the new pin will fetch? A link
/// edit needs BOTH its endpoints inside, or it could be describing a repair
/// this map never reaches.
bool _withinNewMap(double newLat, double newLon, double fetchR, double lat, double lon) {
  final dx = (lon - newLon) * 111320.0 * math.cos(newLat * math.pi / 180.0);
  final dy = (lat - newLat) * 110600.0;
  return math.sqrt(dx * dx + dy * dy) <= fetchR;
}

/// Everything a move-pin needs, computed WITHOUT writing anything — so the
/// pin screen can show the carry/drop counts before the analyst commits.
class MovedStudyPlan {
  final String docs, oldDir, derivedFrom;
  final String newStudyId, newDir;
  final double newLat, newLon, studyM;
  final bool customStudyM;
  final List<double> radii;
  final bool includePrivate;

  /// P33: the vehicular study's motorway switch, carried to the moved copy.
  final bool excludeMotorways;
  final bool splitCurvedRoads;
  final String graphVariant;
  final bool excludeShadowFootways;
  final String suggestedName;
  final List<Map<String, double>> carriedGates;
  final int droppedGates;
  final List<NetEdit> carriedEdits;
  final int droppedEdits;

  /// P32: what the walkable cap left out of the carried settings — radii over
  /// 2 km ("R5000") and Rn — named for the confirmation. Empty for a
  /// vehicular study, and for a walkable one that had nothing over the cap.
  final List<String> droppedByWalkableCap;

  /// P32: the line saying a walkable copy covers less than the study it was
  /// carried from; null when the area does not shrink.
  final String? areaLine;
  const MovedStudyPlan({
    required this.docs,
    required this.oldDir,
    required this.derivedFrom,
    required this.newStudyId,
    required this.newDir,
    required this.newLat,
    required this.newLon,
    required this.studyM,
    this.customStudyM = false,
    required this.radii,
    required this.includePrivate,
    this.excludeMotorways = false,
    this.splitCurvedRoads = false,
    required this.graphVariant,
    required this.excludeShadowFootways,
    required this.suggestedName,
    required this.carriedGates,
    required this.droppedGates,
    required this.carriedEdits,
    required this.droppedEdits,
    this.droppedByWalkableCap = const [],
    this.areaLine,
  });

  /// One sentence for the pin screen: why this is a full re-run, and what
  /// came with it — the design's own explanation, not a generic notice.
  String get summary {
    final dropped = droppedGates + droppedEdits;
    final kept = carriedGates.length + carriedEdits.length;
    final carry = kept == 0
        ? 'Nothing to carry over.'
        : 'Carried over: $kept ${kept == 1 ? 'item' : 'items'} '
            '(${carriedGates.length} gate${carriedGates.length == 1 ? '' : 's'}, '
            '${carriedEdits.length} correction${carriedEdits.length == 1 ? '' : 's'}).';
    final drop = dropped == 0
        ? ''
        : ' $dropped fell outside the new map and were dropped.';
    final cap = droppedByWalkableCap.isEmpty
        ? ''
        : ' Walkable studies use radii up to 2 km, without Rn, so '
            '${droppedByWalkableCap.join(' and ')} '
            '${droppedByWalkableCap.length == 1 && droppedByWalkableCap.single != 'Rn' ? 'is' : 'are'} '
            'left out.';
    final area = areaLine == null ? '' : ' $areaLine';
    return 'Choice depends on every street in the map, so a moved pin is a '
        'full re-run. $carry$drop$cap$area';
  }
}

/// Read the old study and work out what a move to (newLat, newLon) would
/// carry and drop. Pure — writes nothing.
MovedStudyPlan planMovedStudy(String docs, String oldDir, double newLat, double newLon) {
  final meta = jsonDecode(File('$oldDir/meta.json').readAsStringSync()) as Map<String, dynamic>;
  var studyM = (meta['study_m'] as num?)?.toDouble() ?? 2000.0;
  final carriedStudyM = studyM;
  var radii = ((meta['radii'] as List?) ?? const [])
      .map((r) => (r as num).toDouble())
      .toList();
  final includePrivate = meta['include_private'] == true;
  final graphVariant = (meta['graph_variant'] as String?) ?? 'vehicular';
  final customStudyM = meta['custom_study_m'] == true && meta['study_box'] == null;
  // P26 + P32: a moved walkable pin study keeps the walkable rules — radii
  // up to 2 km, no Rn, and an area of its largest radius unless the analyst
  // explicitly chose a larger custom study area on the pin screen.
  var dropped = const <String>[];
  String? areaLine;
  if (graphVariant == 'pedestrian' && meta['study_box'] == null) {
    dropped = walkableCapDrops(
        radii: radii,
        hasRn: (meta['include_rn'] as bool?) ?? true,
        graphVariant: graphVariant);
    if (!customStudyM) {
      areaLine = walkableAreaLine(carriedStudyM, radii, 'currently covers');
      studyM = walkableStudyArea(carriedStudyM, radii);
    }
    radii = capWalkableRadii(radii);
  }
  final excludeShadowFootways = (meta['exclude_shadow_footways'] as bool?) ?? true;
  final oldName = (meta['name'] as String?)?.trim();
  final oldId = oldDir.split('/').where((s) => s.isNotEmpty).last;

  final fetchR = radii.isEmpty
      ? fetchRadiusFor(0, studyM)
      : fetchRadiusFor(radii.reduce(math.max), studyM);

  final carriedGates = <Map<String, double>>[];
  var droppedGates = 0;
  for (final g in (meta['gate_list'] as List? ?? const [])) {
    final lat = ((g as Map)['lat'] as num).toDouble();
    final lon = (g['lon'] as num).toDouble();
    if (_withinNewMap(newLat, newLon, fetchR, lat, lon)) {
      carriedGates.add({'lat': lat, 'lon': lon});
    } else {
      droppedGates++;
    }
  }

  final carriedEdits = <NetEdit>[];
  var droppedEdits = 0;
  for (final e in loadEdits(docs, oldId)) {
    final inside = _withinNewMap(newLat, newLon, fetchR, e.lat, e.lon) &&
        (e.lat2 == null || _withinNewMap(newLat, newLon, fetchR, e.lat2!, e.lon2!));
    if (inside) {
      carriedEdits.add(e);
    } else {
      droppedEdits++;
    }
  }

  final newStudyId = studyIdOf(newLat, newLon, graphVariant);
  return MovedStudyPlan(
    docs: docs,
    oldDir: oldDir,
    derivedFrom: oldId,
    newStudyId: newStudyId,
    newDir: '$docs/studies/$newStudyId',
    newLat: newLat,
    newLon: newLon,
    studyM: studyM,
    customStudyM: customStudyM,
    radii: radii,
    includePrivate: includePrivate,
    excludeMotorways: graphVariant != 'pedestrian' && meta['exclude_motorways'] == true,
    splitCurvedRoads: meta['split_curved_roads'] == true,
    graphVariant: graphVariant,
    excludeShadowFootways: excludeShadowFootways,
    suggestedName: (oldName == null || oldName.isEmpty) ? '' : '$oldName (moved)',
    carriedGates: carriedGates,
    droppedGates: droppedGates,
    carriedEdits: carriedEdits,
    droppedEdits: droppedEdits,
    droppedByWalkableCap: dropped,
    areaLine: areaLine,
  );
}

/// Write the new study's meta.json + edits.json — settings and edits in
/// place, `derived_from` linking it to the old study, but no results: it
/// renders as "tap to run" (the same as a pin arrived from another device —
/// `from_cloud` is the field the Library already reads for that, see
/// study_store.dart's readStudy) until the analyst actually runs it.
///
/// Gates are NOT written here: they are a single app-wide list
/// (`$appDocs/gates.json`, applied to whichever study's map reaches them),
/// not a per-study setting — `plan.carriedGates`/`droppedGates` exist only
/// to tell the analyst how many of the old study's gates the new map still
/// covers, in [MovedStudyPlan.summary]. `meta['gate_list']` fills in the
/// normal way once the study actually runs, exactly like a fresh study.
void applyMovedStudyPlan(MovedStudyPlan plan) {
  final dir = Directory(plan.newDir)..createSync(recursive: true);
  updateStudyMeta(dir.path, {
    if (plan.suggestedName.isNotEmpty) 'name': plan.suggestedName,
    'lat': plan.newLat,
    'lon': plan.newLon,
    'study_m': plan.studyM,
    if (plan.customStudyM) 'custom_study_m': true,
    'include_private': plan.includePrivate,
    if (plan.excludeMotorways) 'exclude_motorways': true,
    if (plan.splitCurvedRoads) 'split_curved_roads': true,
    'graph_variant': plan.graphVariant,
    'exclude_shadow_footways': plan.excludeShadowFootways,
    // P26 + P32: a walkable study has no Rn
    if (plan.graphVariant == 'pedestrian') 'include_rn': false,
    'radii': plan.radii,
    'derived_from': plan.derivedFrom,
    'from_cloud': true,
    'started': DateTime.now().toUtc().toIso8601String(),
  });
  saveEdits(plan.docs, plan.newStudyId, plan.carriedEdits);
}
