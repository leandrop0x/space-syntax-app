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

import 'extracts.dart';
import 'overpass.dart';
import 'regions.dart';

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
