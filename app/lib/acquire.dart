// The map for a study, from the best place that has it (spec §S2).
//
// Moved out of the pin screen so that continuing an interrupted study from
// the Library fetches exactly the way starting one does (P9): a downloaded
// region that covers it, else the cached extract when it is this pin's,
// else the pre-built cells, else OpenStreetMap. The result always lands in
// Documents/extract.json and travels as a path — the engine reads it off
// disk itself, so a metropolitan extract (>100 MB) never sits in Dart as a
// string.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'extracts.dart';
import 'overpass.dart';
import 'regions.dart';
import 'study_store.dart' show StudyBox, studyBoxFromJson, studyBoxToJson;

/// The fetch radius for a study: the practice rule (spec S1) — twice the
/// largest finite radius, and never less than the study area plus Rmax of
/// hinterland.
double fetchRadiusFor(double rmax, double studyM) =>
    (2.0 * rmax) > (studyM + rmax) ? 2.0 * rmax : studyM + rmax;

/// Is the shared extract cache this pin's map, at least this big?
bool sharedExtractFits(String docs, double lat, double lon, double fetchR) {
  final cache = File('$docs/extract.json');
  final meta = File('$docs/extract.meta.json');
  if (!cache.existsSync() || !meta.existsSync()) return false;
  try {
    final v = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
    final dLat = ((v['pin_lat'] as num).toDouble() - lat).abs() * 110600.0;
    final dLon = ((v['pin_lon'] as num).toDouble() - lon).abs() * 111320.0;
    final r = (v['fetch_radius_m'] as num).toDouble();
    return dLat < 250 && dLon < 250 && r >= fetchR * 0.99;
  } catch (_) {
    return false;
  }
}

Future<String> acquireExtract({
  required String docs,
  required double lat,
  required double lon,
  required double fetchR,
  void Function(String)? onStatus,
}) async {
  final cache = File('$docs/extract.json');
  final meta = File('$docs/extract.meta.json');
  void writeMeta() => meta.writeAsStringSync(
      jsonEncode({'pin_lat': lat, 'pin_lon': lon, 'fetch_radius_m': fetchR}));
  // Downloaded region cells win wherever they exist (P19): a region that
  // covers only PART of the study's map used to be ignored entirely and the
  // whole map fetched again from scratch — now only the gap is fetched.
  final have = regionCellsForBox(docs, lat, lon, fetchR);
  if (have.used > 0) {
    var cells = have;
    if (have.missing.isNotEmpty) {
      onStatus?.call(
          'Using ${have.used} downloaded cells, fetching ${have.missing.length} more…');
      cells = await fetchMissingCells(docs, have, onStatus: onStatus);
      if (cells.missing.isNotEmpty) {
        throw Exception(
          'Could not download ${cells.missing.length} map '
          '${cells.missing.length == 1 ? 'cell' : 'cells'} outside the '
          'downloaded region - check your internet connection or pick a '
          'smaller study area.',
        );
      }
    } else {
      onStatus?.call('Using downloaded region cells (${have.used})…');
    }
    if (cells.ways.isNotEmpty) {
      cache.writeAsStringSync(cellsToExtractJson(cells, lat, lon, fetchR));
      writeMeta();
      return cache.path;
    }
  }
  if (sharedExtractFits(docs, lat, lon, fetchR)) {
    onStatus?.call('Using cached network extract…');
    return cache.path;
  }
  // Prefer pre-built static extracts (seconds); Overpass is the fallback.
  var extract = await fetchStaticExtract(
    lat: lat,
    lon: lon,
    radiusM: fetchR,
    onStatus: onStatus,
  );
  if (extract == null) {
    onStatus?.call('Area not pre-built — fetching from OpenStreetMap…');
    extract = await fetchExtract(
      lat: lat,
      lon: lon,
      radiusM: fetchR,
      onStatus: onStatus,
    );
  }
  cache.writeAsStringSync(extract);
  writeMeta();
  return cache.path;
}

/// Top-level on purpose: an Isolate.run closure made inside an async
/// function can capture that function's unsendable frame (HANDOFF §4.3).
Future<RegionExtractStats> _writeRegionExtractBg(
        String docs, StudyBox box, String out, double lat, double lon) =>
    Isolate.run(() => writeRegionExtract(docs, box, out, pinLat: lat, pinLon: lon));

/// P26: is the shared extract cache this region study's map?
bool regionExtractFits(String docs, StudyBox box) {
  final cache = File('$docs/extract.json');
  final meta = File('$docs/extract.meta.json');
  if (!cache.existsSync() || !meta.existsSync()) return false;
  try {
    final v = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
    return studyBoxFromJson(v['study_box']) == box;
  } catch (_) {
    return false;
  }
}

/// P26: a region study's map — the region's own cells, the whole box, into
/// Documents/extract.json, where every study's map lives (see
/// [writeRegionExtract]). Its meta records the box and a fetch radius of -1,
/// so [sharedExtractFits] never mistakes a whole region for a pin study's map
/// (a pin study on it would get a different Rn), and [regionExtractFits]
/// reuses it for the same region.
Future<String> acquireRegionExtract({
  required String docs,
  required StudyBox box,
  required double lat,
  required double lon,
  void Function(String)? onStatus,
}) async {
  final cache = File('$docs/extract.json');
  if (regionExtractFits(docs, box)) {
    onStatus?.call('Using this region\'s map, already assembled…');
    return cache.path;
  }
  onStatus?.call('Assembling the region\'s map from its downloaded cells…');
  final tmp = '$docs/extract.json.region.tmp';
  final stats = await _writeRegionExtractBg(docs, box, tmp, lat, lon);
  if (stats.cells == 0 || stats.ways == 0) {
    File(tmp).deleteSync();
    throw Exception('This region\'s map is not on this device. Download the '
        'region here first (Regions page), then analyse it.');
  }
  File(tmp).renameSync(cache.path);
  File('$docs/extract.meta.json').writeAsStringSync(jsonEncode({
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': -1,
    'study_box': studyBoxToJson(box),
  }));
  return cache.path;
}
