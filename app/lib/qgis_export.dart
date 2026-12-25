// Research-grade QGIS Package export (pure Dart, runs on a background isolate).
//
// Works on ANY saved study in the Library directly from [StudyResults] — no
// re-run required. Produces a self-contained `<study>_qgis.zip` containing:
//   - `<study>.qgs`         QGIS 3.x project (relative paths, local UTM CRS,
//                           pre-styled 7-class Space Syntax NACH/NAIN layers,
//                           full buffered network layer, study boundary & pin,
//                           Esri World Imagery & OpenStreetMap XYZ basemaps)
//   - `data/segments.geojson`  RFC 7946 GeoJSON with NACH, NAIN, NAIN_tk,
//                              NAIN_mt, CH, TD, NC across every radius
//   - `data/study_pin.geojson`, `data/study_boundary.geojson`, `data/gates.geojson`
//   - `tables/segments.csv`    Full segment table + mid_lat, mid_lon, WKT
//   - `tables/summary_stats.csv` Per-radius min/p10/p25/median/mean/p75/p90/max/sd
//   - `styles/<MEASURE>_R<r>.qml` Standalone QGIS 3.x graduated style files
//   - `audit/` (meta.json, edits.json when present) + `README_QGIS.txt`

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import 'atlas_pdf.dart' show formatExportDateTime;
import 'delta_diff.dart';
import 'gate_counts.dart';
import 'models.dart';
import 'nain.dart';
import 'study_store.dart' show fileSafe;
import 'user_profile.dart';

/// The exact 7-class Space Syntax spectrum used on screen and in PDF Atlases,
/// as RGB tuples for QGIS symbols (lowest violet -> highest red).
const _qgisRampRgb = <(int, int, int)>[
  (126, 63, 168), // violet - lowest
  (59, 63, 168), // indigo
  (30, 127, 212), // blue
  (31, 168, 76), // green
  (232, 192, 32), // yellow
  (240, 124, 30), // orange
  (224, 27, 36), // red - highest
];

/// Stroke widths (mm) across the 7 classes so high-value foreground streets
/// pop visually in QGIS just like the app and depthmapX.
const _qgisRampWidthsMm = <double>[0.35, 0.42, 0.50, 0.62, 0.78, 0.96, 1.18];

/// Local WGS 84 UTM zone & EPSG code matching `core/ss-core/src/geo.rs`.
({int zone, bool north, int epsg, String proj4, String description}) utmInfoFor(
  double lat,
  double lon,
) {
  final zone = (((lon + 180.0) / 6.0).floor() + 1).clamp(1, 60);
  final north = lat >= 0.0;
  final epsg = (north ? 32600 : 32700) + zone;
  final hemi = north ? 'N' : 'S';
  final southFlag = north ? '' : ' +south';
  return (
    zone: zone,
    north: north,
    epsg: epsg,
    proj4: '+proj=utm +zone=$zone$southFlag +datum=WGS84 +units=m +no_defs',
    description: 'WGS 84 / UTM zone $zone$hemi',
  );
}

/// Forward WGS 84 (lat, lon) -> UTM (easting, northing) in metres, used to set
/// the initial QGIS map canvas extent tightly around the study area.
(double easting, double northing) projectToUtm(
  double latDeg,
  double lonDeg,
  int zone,
  bool north,
) {
  const a = 6378137.0;
  const f = 1.0 / 298.257223563;
  const k0 = 0.9996;
  const e2 = f * (2.0 - f);
  const ep2 = e2 / (1.0 - e2);

  final lat = latDeg * math.pi / 180.0;
  final lon = lonDeg * math.pi / 180.0;
  final lon0 = ((zone - 1) * 6 - 180 + 3) * math.pi / 180.0;

  final sinLat = math.sin(lat);
  final cosLat = math.cos(lat);
  final tanLat = math.tan(lat);

  final n = a / math.sqrt(1.0 - e2 * sinLat * sinLat);
  final t = tanLat * tanLat;
  final c = ep2 * cosLat * cosLat;
  final aa = cosLat * (lon - lon0);

  final m = a *
      ((1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0) * lat -
          (3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0) *
              math.sin(2.0 * lat) +
          (15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0) *
              math.sin(4.0 * lat) -
          (35.0 * e2 * e2 * e2 / 3072.0) * math.sin(6.0 * lat));

  final easting = 500000.0 +
      k0 *
          n *
          (aa +
              (1.0 - t + c) * aa * aa * aa / 6.0 +
              (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ep2) *
                  math.pow(aa, 5) /
                  120.0);

  var northing = k0 *
      (m +
          n *
              tanLat *
              (aa * aa / 2.0 +
                  (5.0 - t + 9.0 * c + 4.0 * c * c) * math.pow(aa, 4) / 24.0 +
                  (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * ep2) *
                      math.pow(aa, 6) /
                      720.0));
  if (!north) northing += 10000000.0;
  return (easting, northing);
}

/// Pure-Dart payload safe to send across [Isolate.run] (contains no `dart:ui`
/// types).
class _QgisJob {
  final String outZipPath;
  final String studyTitle;
  final String safeStem;
  final String studyDir;
  final String graphVariant;
  final double pinLat;
  final double pinLon;
  final double? studyM;
  final bool isRegion;
  final bool splitCurvedRoads;
  final String nainFormula;
  final String activeMeasure;
  final String activeRadius;
  final String? analystName;
  final DateTime exportedAt;
  final List<String> radii;
  final List<String> segIds;
  final List<String?> segNames;
  final List<String> segHighways;
  final Float64List segLengths;
  final Uint8List segInStudy;
  /// Packed [lon0, lat0, lon1, lat1, ...] per segment.
  final List<Float64List> segLonLats;
  /// Measure column key (e.g. `NACH_R400`) -> values parallel to [segIds].
  final Map<String, Float64List> cols;
  /// Precomputed 7-class quantile ranges (in-study) for each NACH/NAIN key.
  final Map<String, List<(double, double, int)>> classRanges;
  /// Applied gate coordinates [(lat, lon, applied)].
  final List<(double, double, bool)> gates;
  final double minLat, minLon, maxLat, maxLon;
  /// Optional v1.3b empirical gate counts (pre-formatted CSV & GeoJSON).
  final String? gateCountsCsv;
  final String? gateCountsGeoJson;
  /// Optional v1.3a Delta comparison (pre-formatted CSV & GeoJSON).
  final String? deltaCsv;
  final String? deltaGeoJson;

  _QgisJob({
    required this.outZipPath,
    required this.studyTitle,
    required this.safeStem,
    required this.studyDir,
    required this.graphVariant,
    required this.pinLat,
    required this.pinLon,
    required this.studyM,
    required this.isRegion,
    required this.splitCurvedRoads,
    required this.nainFormula,
    required this.activeMeasure,
    required this.activeRadius,
    required this.analystName,
    required this.exportedAt,
    required this.radii,
    required this.segIds,
    required this.segNames,
    required this.segHighways,
    required this.segLengths,
    required this.segInStudy,
    required this.segLonLats,
    required this.cols,
    required this.classRanges,
    required this.gates,
    required this.minLat,
    required this.minLon,
    required this.maxLat,
    required this.maxLon,
    this.gateCountsCsv,
    this.gateCountsGeoJson,
    this.deltaCsv,
    this.deltaGeoJson,
  });
}

/// Build a self-contained QGIS 3.x package `.zip` in a background isolate and
/// return the written zip path.
Future<String> exportQgisPackage({
  required StudyResults results,
  required String outZipPath,
  required String studyName,
  required String studyDir,
  double? studyM,
  bool isRegion = false,
  bool splitCurvedRoads = false,
  String nainFormula = nainFormulaPaper,
  String activeMeasure = 'NACH',
  String? activeRadius,
  String? analystName,
  DateTime? exportedAt,
  DeltaComparison? deltaComparison,
}) async {
  final n = results.segments.length;
  final segIds = List<String>.filled(n, '');
  final segNames = List<String?>.filled(n, null);
  final segHighways = List<String>.filled(n, '');
  final segLengths = Float64List(n);
  final segInStudy = Uint8List(n);
  final segLonLats = List<Float64List>.generate(n, (_) => Float64List(0));

  var minLat = double.infinity, maxLat = -double.infinity;
  var minLon = double.infinity, maxLon = -double.infinity;

  final baseMeasures = const ['NACH', 'NAIN', 'CH', 'TD', 'NC'];
  final cols = <String, Float64List>{};
  for (final r in results.radii) {
    for (final m in baseMeasures) {
      cols['${m}_R$r'] = Float64List(n)..fillRange(0, n, double.nan);
    }
    cols['NAIN_tk_R$r'] = Float64List(n)..fillRange(0, n, double.nan);
    cols['NAIN_mt_R$r'] = Float64List(n)..fillRange(0, n, double.nan);
  }

  for (var i = 0; i < n; i++) {
    final s = results.segments[i];
    segIds[i] = s.id;
    segNames[i] = s.name;
    segHighways[i] = s.highway;
    segLengths[i] = s.lengthM;
    segInStudy[i] = s.inStudy ? 1 : 0;

    final ll = Float64List(s.pts.length * 2);
    for (var j = 0; j < s.pts.length; j++) {
      final (lat, lon) = results.latLonFromLocal(s.pts[j]);
      ll[j * 2] = lon;
      ll[j * 2 + 1] = lat;
      if (s.inStudy) {
        if (lat < minLat) minLat = lat;
        if (lat > maxLat) maxLat = lat;
        if (lon < minLon) minLon = lon;
        if (lon > maxLon) maxLon = lon;
      }
    }
    segLonLats[i] = ll;

    for (final r in results.radii) {
      for (final m in baseMeasures) {
        final k = '${m}_R$r';
        final v = s.values[k];
        if (v != null && v.isFinite) cols[k]![i] = v;
      }
      final nc = s.values['NC_R$r'];
      final td = s.values['TD_R$r'];
      if (nc != null && td != null && nc.isFinite && td.isFinite) {
        if (nc >= 0 && td + 2.0 > 0) {
          cols['NAIN_tk_R$r']![i] = math.pow(nc, 1.2) / (td + 2.0);
        }
        if (nc >= 0 && td > 0) {
          cols['NAIN_mt_R$r']![i] = math.pow(nc, 1.2) / td;
        }
      }
    }
  }

  if (!minLat.isFinite) {
    minLat = results.pinLat - 0.005;
    maxLat = results.pinLat + 0.005;
    minLon = results.pinLon - 0.005;
    maxLon = results.pinLon + 0.005;
  }

  final classRanges = <String, List<(double, double, int)>>{};
  for (final r in results.radii) {
    for (final m in const ['NACH', 'NAIN']) {
      final k = '${m}_R$r';
      classRanges[k] = [
        for (final c in results.classRanges(k)) (c.lo, c.hi, c.count),
      ];
    }
  }

  final cleanTitle = studyName.trim().isEmpty ? 'StreetGraph Study' : studyName.trim();
  final safeStem = fileSafe(cleanTitle).isEmpty ? 'study' : fileSafe(cleanTitle);
  final chosenRadius = (activeRadius != null && results.radii.contains(activeRadius))
      ? activeRadius
      : (results.radii.isNotEmpty ? results.radii.first : '400');

  final fieldGates = loadGateCounts(studyDir);
  final job = _QgisJob(
    outZipPath: outZipPath,
    studyTitle: cleanTitle,
    safeStem: safeStem,
    studyDir: studyDir,
    graphVariant: results.graphVariant,
    pinLat: results.pinLat,
    pinLon: results.pinLon,
    studyM: studyM,
    isRegion: isRegion,
    splitCurvedRoads: splitCurvedRoads,
    nainFormula: nainFormula,
    activeMeasure: (activeMeasure == 'NACH' || activeMeasure == 'NAIN')
        ? activeMeasure
        : 'NACH',
    activeRadius: chosenRadius,
    analystName: analystName ?? UserProfile.loadCurrent()?.fullName,
    exportedAt: exportedAt ?? DateTime.now(),
    radii: List<String>.of(results.radii),
    segIds: segIds,
    segNames: segNames,
    segHighways: segHighways,
    segLengths: segLengths,
    segInStudy: segInStudy,
    segLonLats: segLonLats,
    cols: cols,
    classRanges: classRanges,
    gates: [for (final g in results.gates) (g.lat, g.lon, g.applied)],
    minLat: minLat,
    minLon: minLon,
    maxLat: maxLat,
    maxLon: maxLon,
    gateCountsCsv:
        fieldGates.isNotEmpty ? gateCountsToCsv(results, fieldGates) : null,
    gateCountsGeoJson:
        fieldGates.isNotEmpty ? gateCountsToGeoJson(results, fieldGates) : null,
    deltaCsv: deltaComparison?.toCsv(),
    deltaGeoJson: deltaComparison?.toGeoJson(results),
  );

  return Isolate.run(() => _runQgisExport(job));
}

Future<String> _runQgisExport(_QgisJob job) async {
  final outFile = File(job.outZipPath);
  outFile.parent.createSync(recursive: true);
  final stage = Directory(
    '${outFile.parent.path}/.qgis_stage_${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);

  try {
    final root = Directory('${stage.path}/${job.safeStem}_qgis')
      ..createSync(recursive: true);
    final dataDir = Directory('${root.path}/data')..createSync();
    final tablesDir = Directory('${root.path}/tables')..createSync();
    final stylesDir = Directory('${root.path}/styles')..createSync();
    final auditDir = Directory('${root.path}/audit')..createSync();

    // 1. Stream segments.geojson & tables/segments.csv
    await _writeSegmentsGeoJson(job, File('${dataDir.path}/segments.geojson'));
    await _writeSegmentsCsv(job, File('${tablesDir.path}/segments.csv'));

    // 2. Context GeoJSON layers (pin, boundary, gates)
    _writePinGeoJson(job, File('${dataDir.path}/study_pin.geojson'));
    _writeBoundaryGeoJson(job, File('${dataDir.path}/study_boundary.geojson'));
    if (job.gates.isNotEmpty) {
      _writeGatesGeoJson(job, File('${dataDir.path}/gates.geojson'));
    }

    // 3. Research summary statistics CSV
    _writeSummaryStatsCsv(job, File('${tablesDir.path}/summary_stats.csv'));

    // 3b. v1.3b empirical gate counts & v1.3a Delta comparison layers (when present)
    if (job.gateCountsCsv != null) {
      File('${tablesDir.path}/gate_counts.csv').writeAsStringSync(job.gateCountsCsv!);
    }
    if (job.gateCountsGeoJson != null) {
      File('${dataDir.path}/gate_counts.geojson').writeAsStringSync(job.gateCountsGeoJson!);
    }
    if (job.deltaCsv != null) {
      File('${tablesDir.path}/delta_comparison.csv').writeAsStringSync(job.deltaCsv!);
    }
    if (job.deltaGeoJson != null) {
      File('${dataDir.path}/delta_comparison.geojson').writeAsStringSync(job.deltaGeoJson!);
    }

    // 4. Standalone QGIS .qml styles for every NACH & NAIN layer
    for (final r in job.radii) {
      for (final m in const ['NACH', 'NAIN']) {
        final key = '${m}_R$r';
        final ranges = job.classRanges[key] ?? const [];
        File('${stylesDir.path}/$key.qml').writeAsStringSync(
          _qmlDocument(key, ranges),
        );
      }
    }

    // 5. QGIS 3.x project file (<study>.qgs)
    File('${root.path}/${job.safeStem}.qgs').writeAsStringSync(
      _qgsProjectXml(job),
    );

    // 6. Provenance audit files (when available in studyDir)
    for (final name in const ['meta.json', 'edits.json', 'cleaning_marks.json']) {
      final f = File('${job.studyDir}/$name');
      if (f.existsSync()) {
        f.copySync('${auditDir.path}/$name');
      }
    }

    // 7. Plain-English README_QGIS.txt
    File('${root.path}/README_QGIS.txt').writeAsStringSync(_readmeText(job));

    // 8. Zip the package folder
    if (outFile.existsSync()) outFile.deleteSync();
    final enc = ZipFileEncoder()..create(outFile.path);
    await enc.addDirectory(root, includeDirName: true);
    await enc.close();
    return outFile.path;
  } finally {
    try {
      stage.deleteSync(recursive: true);
    } catch (_) {}
  }
}

Future<void> _writeSegmentsGeoJson(_QgisJob job, File file) async {
  final sink = file.openWrite();
  sink.writeln('{"type":"FeatureCollection","name":"segments","features":[');
  final n = job.segIds.length;
  final orderedKeys = _orderedColumnKeys(job.radii);
  for (var i = 0; i < n; i++) {
    final ll = job.segLonLats[i];
    final buf = StringBuffer();
    if (i > 0) buf.write(',\n');
    buf.write('{"type":"Feature","geometry":{"type":"LineString","coordinates":[');
    for (var j = 0; j < ll.length; j += 2) {
      if (j > 0) buf.write(',');
      buf.write('[');
      buf.write(ll[j].toStringAsFixed(6));
      buf.write(',');
      buf.write(ll[j + 1].toStringAsFixed(6));
      buf.write(']');
    }
    buf.write(']},"properties":{');
    buf.write('"segment_id":${jsonEncode(job.segIds[i])},');
    buf.write('"name":${jsonEncode(job.segNames[i] ?? '')},');
    buf.write('"highway":${jsonEncode(job.segHighways[i])},');
    buf.write('"length_m":${job.segLengths[i].toStringAsFixed(2)},');
    final inS = job.segInStudy[i] == 1;
    buf.write('"in_study_area":${inS ? 'true' : 'false'},');
    buf.write('"in_study":${inS ? 1 : 0},');
    buf.write('"graph_variant":${jsonEncode(job.graphVariant)}');
    for (final k in orderedKeys) {
      final v = job.cols[k]?[i] ?? double.nan;
      buf.write(',"$k":');
      if (v.isFinite) {
        buf.write(_fmtJsonNum(k, v));
      } else {
        buf.write('null');
      }
    }
    buf.write('}}');
    sink.write(buf.toString());
  }
  sink.writeln('\n]}');
  await sink.flush();
  await sink.close();
}

Future<void> _writeSegmentsCsv(_QgisJob job, File file) async {
  final sink = file.openWrite();
  final orderedKeys = _orderedColumnKeys(job.radii);
  final header = [
    'segment_id',
    'name',
    'highway',
    'length_m',
    'in_study_area',
    'in_study',
    'graph_variant',
    ...orderedKeys,
    'mid_lat',
    'mid_lon',
    'wkt',
  ];
  sink.writeln(header.join(','));
  final n = job.segIds.length;
  for (var i = 0; i < n; i++) {
    final ll = job.segLonLats[i];
    final buf = StringBuffer();
    buf.write(_csvCell(job.segIds[i]));
    buf.write(',');
    buf.write(_csvCell(job.segNames[i] ?? ''));
    buf.write(',');
    buf.write(_csvCell(job.segHighways[i]));
    buf.write(',');
    buf.write(job.segLengths[i].toStringAsFixed(2));
    buf.write(',');
    final inS = job.segInStudy[i] == 1;
    buf.write(inS ? 'true,1,' : 'false,0,');
    buf.write(_csvCell(job.graphVariant));
    for (final k in orderedKeys) {
      buf.write(',');
      final v = job.cols[k]?[i] ?? double.nan;
      if (v.isFinite) buf.write(_fmtJsonNum(k, v));
    }
    final midIdx = (ll.length ~/ 4) * 2;
    final midLon = ll.length >= 2 ? ll[midIdx] : job.pinLon;
    final midLat = ll.length >= 2 ? ll[midIdx + 1] : job.pinLat;
    buf.write(',${midLat.toStringAsFixed(6)},${midLon.toStringAsFixed(6)},');
    final wkt = StringBuffer('LINESTRING (');
    for (var j = 0; j < ll.length; j += 2) {
      if (j > 0) wkt.write(', ');
      wkt.write('${ll[j].toStringAsFixed(6)} ${ll[j + 1].toStringAsFixed(6)}');
    }
    wkt.write(')');
    buf.write(_csvCell(wkt.toString()));
    sink.writeln(buf.toString());
  }
  await sink.flush();
  await sink.close();
}

void _writeSummaryStatsCsv(_QgisJob job, File file) {
  final out = StringBuffer();
  out.writeln('measure,radius,in_study_count,valid_count,min,p10,p25,median,mean,p75,p90,max,sd');
  final inStudyTotal = job.segInStudy.where((v) => v == 1).length;
  for (final r in job.radii) {
    for (final m in const ['NACH', 'NAIN', 'NAIN_tk', 'NAIN_mt', 'CH', 'TD', 'NC']) {
      final k = '${m}_R$r';
      final col = job.cols[k];
      if (col == null) continue;
      final vals = <double>[];
      for (var i = 0; i < job.segIds.length; i++) {
        if (job.segInStudy[i] == 1 && col[i].isFinite) vals.add(col[i]);
      }
      if (vals.isEmpty) {
        out.writeln('$m,R$r,$inStudyTotal,0,,,,,,,,,');
        continue;
      }
      vals.sort();
      final sum = vals.fold<double>(0.0, (a, b) => a + b);
      final mean = sum / vals.length;
      final varSum = vals.fold<double>(0.0, (a, b) => a + (b - mean) * (b - mean));
      final sd = math.sqrt(varSum / vals.length);
      double pct(double p) {
        final idx = (p * (vals.length - 1)).clamp(0.0, (vals.length - 1).toDouble());
        final lo = idx.floor();
        final hi = idx.ceil();
        if (lo == hi) return vals[lo];
        return vals[lo] + (vals[hi] - vals[lo]) * (idx - lo);
      }

      String f(double x) => x.toStringAsFixed(6);
      out.writeln(
        '$m,R$r,$inStudyTotal,${vals.length},'
        '${f(vals.first)},${f(pct(0.10))},${f(pct(0.25))},${f(pct(0.50))},'
        '${f(mean)},${f(pct(0.75))},${f(pct(0.90))},${f(vals.last)},${f(sd)}',
      );
    }
  }
  file.writeAsStringSync(out.toString());
}

void _writePinGeoJson(_QgisJob job, File file) {
  final fc = {
    'type': 'FeatureCollection',
    'name': 'study_pin',
    'features': [
      {
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [job.pinLon, job.pinLat],
        },
        'properties': {
          'name': job.studyTitle,
          'graph_variant': job.graphVariant,
          'study_radius_m': job.studyM,
          'pin_lat': job.pinLat,
          'pin_lon': job.pinLon,
        },
      },
    ],
  };
  file.writeAsStringSync(jsonEncode(fc));
}

void _writeBoundaryGeoJson(_QgisJob job, File file) {
  final coords = <List<double>>[];
  if (!job.isRegion && job.studyM != null && job.studyM! > 0) {
    final rM = job.studyM!;
    const steps = 96;
    final dLat = rM / 111320.0;
    final dLon = rM / (111320.0 * math.cos(job.pinLat * math.pi / 180.0));
    for (var i = 0; i <= steps; i++) {
      final a = 2.0 * math.pi * i / steps;
      coords.add([
        double.parse((job.pinLon + dLon * math.cos(a)).toStringAsFixed(6)),
        double.parse((job.pinLat + dLat * math.sin(a)).toStringAsFixed(6)),
      ]);
    }
  } else {
    coords.addAll([
      [job.minLon, job.minLat],
      [job.maxLon, job.minLat],
      [job.maxLon, job.maxLat],
      [job.minLon, job.maxLat],
      [job.minLon, job.minLat],
    ]);
  }
  final fc = {
    'type': 'FeatureCollection',
    'name': 'study_boundary',
    'features': [
      {
        'type': 'Feature',
        'geometry': {'type': 'LineString', 'coordinates': coords},
        'properties': {
          'name': job.isRegion
              ? '${job.studyTitle} (region extent)'
              : '${job.studyTitle} (${job.studyM?.round() ?? 0} m study boundary)',
          'study_radius_m': job.studyM,
        },
      },
    ],
  };
  file.writeAsStringSync(jsonEncode(fc));
}

void _writeGatesGeoJson(_QgisJob job, File file) {
  final fc = {
    'type': 'FeatureCollection',
    'name': 'gates',
    'features': [
      for (var i = 0; i < job.gates.length; i++)
        {
          'type': 'Feature',
          'geometry': {
            'type': 'Point',
            'coordinates': [job.gates[i].$2, job.gates[i].$1],
          },
          'properties': {
            'gate_index': i + 1,
            'applied': job.gates[i].$3,
            'lat': job.gates[i].$1,
            'lon': job.gates[i].$2,
          },
        },
    ],
  };
  file.writeAsStringSync(jsonEncode(fc));
}

List<String> _orderedColumnKeys(List<String> radii) => [
      for (final r in radii) ...[
        'NACH_R$r',
        'NAIN_R$r',
        'NAIN_tk_R$r',
        'NAIN_mt_R$r',
        'CH_R$r',
        'TD_R$r',
        'NC_R$r',
      ],
    ];

String _fmtJsonNum(String key, double v) {
  if (key.startsWith('NC_')) return v.round().toString();
  if (key.startsWith('CH_') || key.startsWith('TD_')) return v.toStringAsFixed(3);
  return v.toStringAsFixed(6);
}

String _csvCell(String s) {
  if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

String _xmlEsc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _spatialRefXml({
  required String authid,
  required String proj4,
  required String description,
  required bool geographic,
}) =>
    '''<spatialrefsys nativeFormat="Wkt">
      <proj4>${_xmlEsc(proj4)}</proj4>
      <authid>${_xmlEsc(authid)}</authid>
      <description>${_xmlEsc(description)}</description>
      <geographicflag>${geographic ? 'true' : 'false'}</geographicflag>
    </spatialrefsys>''';

String _graduatedRendererXml(
  String attr,
  List<(double, double, int)> ranges,
) {
  final rangesBuf = StringBuffer();
  final symbolsBuf = StringBuffer();
  final count = ranges.isEmpty ? 0 : ranges.length;
  for (var i = 0; i < count; i++) {
    final (lo, hi, cnt) = ranges[i];
    final (r, g, b) = _qgisRampRgb[i.clamp(0, _qgisRampRgb.length - 1)];
    final w = _qgisRampWidthsMm[i.clamp(0, _qgisRampWidthsMm.length - 1)];
    final lower = i == 0 ? (lo - 1e-6) : lo;
    final upper = i == count - 1 ? (hi + 1e-6) : hi;
    final label = '${lo.toStringAsFixed(3)} – ${hi.toStringAsFixed(3)} ($cnt)';
    rangesBuf.writeln(
      '      <range lower="${lower.toStringAsFixed(6)}" upper="${upper.toStringAsFixed(6)}" '
      'symbol="$i" label="${_xmlEsc(label)}" render="true"/>',
    );
    symbolsBuf.writeln('''      <symbol type="line" name="$i" alpha="1" clip_to_extent="1" force_rhr="0">
        <layer class="SimpleLine" enabled="1" locked="0" pass="0">
          <Option type="Map">
            <Option name="capstyle" type="QString" value="round"/>
            <Option name="joinstyle" type="QString" value="round"/>
            <Option name="line_color" type="QString" value="$r,$g,$b,255"/>
            <Option name="line_style" type="QString" value="solid"/>
            <Option name="line_width" type="QString" value="${w.toStringAsFixed(2)}"/>
            <Option name="line_width_unit" type="QString" value="MM"/>
          </Option>
        </layer>
      </symbol>''');
  }

  if (count == 0) {
    return '''    <renderer-v2 type="singleSymbol" enableorderby="0" symbollevels="0">
      <symbols>
        <symbol type="line" name="0" alpha="1" clip_to_extent="1" force_rhr="0">
          <layer class="SimpleLine" enabled="1" locked="0" pass="0">
            <Option type="Map">
              <Option name="line_color" type="QString" value="63,179,198,255"/>
              <Option name="line_width" type="QString" value="0.50"/>
              <Option name="line_width_unit" type="QString" value="MM"/>
            </Option>
          </layer>
        </symbol>
      </symbols>
    </renderer-v2>''';
  }

  return '''    <renderer-v2 type="graduatedSymbol" attr="${_xmlEsc(attr)}" graduatedMethod="GraduatedColor" enableorderby="0" symbollevels="0">
      <ranges>
$rangesBuf      </ranges>
      <symbols>
$symbolsBuf      </symbols>
    </renderer-v2>''';
}

String _qmlDocument(String attr, List<(double, double, int)> ranges) =>
    '''<!DOCTYPE qgis PUBLIC 'http://mrcc.com/qgis.dtd' 'SYSTEM'>
<qgis version="3.34.0-Prizren" styleCategories="Symbology">
${_graduatedRendererXml(attr, ranges)}
</qgis>
''';

String _qgsProjectXml(_QgisJob job) {
  final utm = utmInfoFor(job.pinLat, job.pinLon);
  final (x0, y0) = projectToUtm(job.minLat, job.minLon, utm.zone, utm.north);
  final (x1, y1) = projectToUtm(job.maxLat, job.maxLon, utm.zone, utm.north);
  final minX = math.min(x0, x1);
  final maxX = math.max(x0, x1);
  final minY = math.min(y0, y1);
  final maxY = math.max(y0, y1);
  final pad = math.max(math.max(maxX - minX, maxY - minY) * 0.12, 150.0);

  final utmSrs = _spatialRefXml(
    authid: 'EPSG:${utm.epsg}',
    proj4: utm.proj4,
    description: utm.description,
    geographic: false,
  );
  final wgs84Srs = _spatialRefXml(
    authid: 'EPSG:4326',
    proj4: '+proj=longlat +datum=WGS84 +no_defs',
    description: 'WGS 84',
    geographic: true,
  );
  final mercSrs = _spatialRefXml(
    authid: 'EPSG:3857',
    proj4:
        '+proj=merc +a=6378137 +b=6378137 +lat_ts=0 +lon_0=0 +x_0=0 +y_0=0 +k=1 +units=m +nadgrids=@null +wktext +no_defs',
    description: 'WGS 84 / Pseudo-Mercator',
    geographic: false,
  );

  final treeStudy = StringBuffer();
  final treeAnalysis = StringBuffer();
  final layersBuf = StringBuffer();

  // --- Context layers ---
  treeStudy.writeln(
    '        <layer-tree-layer id="ss_pin" name="Study pin" checked="Qt::Checked" source="./data/study_pin.geojson" providerKey="ogr"/>',
  );
  layersBuf.writeln('''    <maplayer type="vector" geometry="Point" autoRefreshEnabled="0">
      <id>ss_pin</id>
      <datasource>./data/study_pin.geojson</datasource>
      <layername>Study pin</layername>
      <srs>$wgs84Srs</srs>
      <provider encoding="UTF-8">ogr</provider>
      <renderer-v2 type="singleSymbol" enableorderby="0" symbollevels="0">
        <symbols>
          <symbol type="marker" name="0" alpha="1" clip_to_extent="1" force_rhr="0">
            <layer class="SimpleMarker" enabled="1" locked="0" pass="0">
              <Option type="Map">
                <Option name="color" type="QString" value="255,92,56,255"/>
                <Option name="outline_color" type="QString" value="255,255,255,255"/>
                <Option name="outline_width" type="QString" value="0.6"/>
                <Option name="size" type="QString" value="3.6"/>
              </Option>
            </layer>
          </symbol>
        </symbols>
      </renderer-v2>
    </maplayer>''');

  treeStudy.writeln(
    '        <layer-tree-layer id="ss_boundary" name="Study boundary" checked="Qt::Checked" source="./data/study_boundary.geojson" providerKey="ogr"/>',
  );
  layersBuf.writeln('''    <maplayer type="vector" geometry="Line" autoRefreshEnabled="0">
      <id>ss_boundary</id>
      <datasource>./data/study_boundary.geojson</datasource>
      <layername>Study boundary</layername>
      <srs>$wgs84Srs</srs>
      <provider encoding="UTF-8">ogr</provider>
      <renderer-v2 type="singleSymbol" enableorderby="0" symbollevels="0">
        <symbols>
          <symbol type="line" name="0" alpha="1" clip_to_extent="1" force_rhr="0">
            <layer class="SimpleLine" enabled="1" locked="0" pass="0">
              <Option type="Map">
                <Option name="line_color" type="QString" value="255,255,255,220"/>
                <Option name="line_style" type="QString" value="dash"/>
                <Option name="line_width" type="QString" value="0.55"/>
                <Option name="line_width_unit" type="QString" value="MM"/>
              </Option>
            </layer>
          </symbol>
        </symbols>
      </renderer-v2>
    </maplayer>''');

  if (job.gates.isNotEmpty) {
    treeStudy.writeln(
      '        <layer-tree-layer id="ss_gates" name="Gates (manual cuts)" checked="Qt::Checked" source="./data/gates.geojson" providerKey="ogr"/>',
    );
    layersBuf.writeln('''    <maplayer type="vector" geometry="Point" autoRefreshEnabled="0">
      <id>ss_gates</id>
      <datasource>./data/gates.geojson</datasource>
      <layername>Gates (manual cuts)</layername>
      <srs>$wgs84Srs</srs>
      <provider encoding="UTF-8">ogr</provider>
      <renderer-v2 type="singleSymbol" enableorderby="0" symbollevels="0">
        <symbols>
          <symbol type="marker" name="0" alpha="1" clip_to_extent="1" force_rhr="0">
            <layer class="SimpleMarker" enabled="1" locked="0" pass="0">
              <Option type="Map">
                <Option name="name" type="QString" value="square"/>
                <Option name="color" type="QString" value="232,162,138,255"/>
                <Option name="outline_color" type="QString" value="16,20,26,255"/>
                <Option name="outline_width" type="QString" value="0.4"/>
                <Option name="size" type="QString" value="3.2"/>
              </Option>
            </layer>
          </symbol>
        </symbols>
      </renderer-v2>
    </maplayer>''');
  }

  // --- Space Syntax styled NACH / NAIN layers ---
  final defaultKey = '${job.activeMeasure}_R${job.activeRadius}';
  for (final m in const ['NACH', 'NAIN']) {
    for (final r in job.radii) {
      final key = '${m}_R$r';
      final id = 'ss_$key';
      final label = '$m R$r (in-study)';
      final checked = key == defaultKey ? 'Qt::Checked' : 'Qt::Unchecked';
      treeAnalysis.writeln(
        '        <layer-tree-layer id="$id" name="${_xmlEsc(label)}" checked="$checked" source="./data/segments.geojson" providerKey="ogr"/>',
      );
      layersBuf.writeln('''    <maplayer type="vector" geometry="Line" autoRefreshEnabled="0">
      <id>$id</id>
      <datasource>./data/segments.geojson</datasource>
      <layername>${_xmlEsc(label)}</layername>
      <srs>$wgs84Srs</srs>
      <provider encoding="UTF-8">ogr</provider>
      <subsetString>in_study = 1</subsetString>
${_graduatedRendererXml(key, job.classRanges[key] ?? const [])}
    </maplayer>''');
    }
  }

  // --- Full buffered network (all segments, every column) ---
  treeAnalysis.writeln(
    '        <layer-tree-layer id="ss_all_buffer" name="All segments (with buffer &amp; raw columns)" checked="Qt::Checked" source="./data/segments.geojson" providerKey="ogr"/>',
  );
  layersBuf.writeln('''    <maplayer type="vector" geometry="Line" autoRefreshEnabled="0">
      <id>ss_all_buffer</id>
      <datasource>./data/segments.geojson</datasource>
      <layername>All segments (with buffer &amp; raw columns)</layername>
      <srs>$wgs84Srs</srs>
      <provider encoding="UTF-8">ogr</provider>
      <renderer-v2 type="singleSymbol" enableorderby="0" symbollevels="0">
        <symbols>
          <symbol type="line" name="0" alpha="0.55" clip_to_extent="1" force_rhr="0">
            <layer class="SimpleLine" enabled="1" locked="0" pass="0">
              <Option type="Map">
                <Option name="line_color" type="QString" value="139,149,163,255"/>
                <Option name="line_width" type="QString" value="0.25"/>
                <Option name="line_width_unit" type="QString" value="MM"/>
              </Option>
            </layer>
          </symbol>
        </symbols>
      </renderer-v2>
    </maplayer>''');

  // --- Basemap XYZ layers ---
  const esriSource =
      'type=xyz&amp;url=https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/%7Bz%7D/%7By%7D/%7Bx%7D&amp;zmax=19&amp;zmin=0';
  const osmSource =
      'type=xyz&amp;url=https://tile.openstreetmap.org/%7Bz%7D/%7Bx%7D/%7By%7D.png&amp;zmax=19&amp;zmin=0';

  layersBuf.writeln('''    <maplayer type="raster" autoRefreshEnabled="0">
      <id>ss_basemap_esri</id>
      <datasource>$esriSource</datasource>
      <layername>Esri World Imagery</layername>
      <srs>$mercSrs</srs>
      <provider>wms</provider>
      <pipe>
        <rasterrenderer type="singlebandcolordata" opacity="0.45" alphaBand="-1" band="1"/>
      </pipe>
    </maplayer>''');
  layersBuf.writeln('''    <maplayer type="raster" autoRefreshEnabled="0">
      <id>ss_basemap_osm</id>
      <datasource>$osmSource</datasource>
      <layername>OpenStreetMap</layername>
      <srs>$mercSrs</srs>
      <provider>wms</provider>
      <pipe>
        <rasterrenderer type="singlebandcolordata" opacity="0.55" alphaBand="-1" band="1"/>
      </pipe>
    </maplayer>''');

  final authorLine = (job.analystName ?? '').trim();
  final stamp = formatExportDateTime(job.exportedAt);

  return '''<!DOCTYPE qgis PUBLIC 'http://mrcc.com/qgis.dtd' 'SYSTEM'>
<qgis projectname="${_xmlEsc(job.studyTitle)}" version="3.34.0-Prizren">
  <title>${_xmlEsc(job.studyTitle)} — StreetGraph</title>
  <projectMetadata>
    <author>${_xmlEsc(authorLine)}</author>
    <creation>${_xmlEsc(job.exportedAt.toUtc().toIso8601String())}</creation>
    <abstract>${_xmlEsc('StreetGraph (${job.graphVariant}) QGIS package exported $stamp. CRS: EPSG:${utm.epsg} (${utm.description}).')}</abstract>
  </projectMetadata>
  <projectCrs>
    $utmSrs
  </projectCrs>
  <mapcanvas name="theMapCanvas" annotationsVisible="1">
    <units>meters</units>
    <extent>
      <xmin>${(minX - pad).toStringAsFixed(2)}</xmin>
      <ymin>${(minY - pad).toStringAsFixed(2)}</ymin>
      <xmax>${(maxX + pad).toStringAsFixed(2)}</xmax>
      <ymax>${(maxY + pad).toStringAsFixed(2)}</ymax>
    </extent>
    <rotation>0</rotation>
    <destinationsrs>
      $utmSrs
    </destinationsrs>
  </mapcanvas>
  <properties>
    <Gui>
      <CanvasColorRedPart type="int">12</CanvasColorRedPart>
      <CanvasColorGreenPart type="int">16</CanvasColorGreenPart>
      <CanvasColorBluePart type="int">21</CanvasColorBluePart>
    </Gui>
    <Paths>
      <Absolute type="bool">false</Absolute>
    </Paths>
  </properties>
  <layer-tree-group>
    <layer-tree-group name="Study Context" expanded="1" checked="Qt::Checked">
$treeStudy    </layer-tree-group>
    <layer-tree-group name="StreetGraph Analysis" expanded="1" checked="Qt::Checked">
$treeAnalysis    </layer-tree-group>
    <layer-tree-group name="Basemaps" expanded="1" checked="Qt::Checked">
      <layer-tree-layer id="ss_basemap_esri" name="Esri World Imagery" checked="Qt::Checked" source="$esriSource" providerKey="wms"/>
      <layer-tree-layer id="ss_basemap_osm" name="OpenStreetMap" checked="Qt::Unchecked" source="$osmSource" providerKey="wms"/>
    </layer-tree-group>
  </layer-tree-group>
  <projectlayers>
$layersBuf  </projectlayers>
</qgis>
''';
}

String _readmeText(_QgisJob job) {
  final utm = utmInfoFor(job.pinLat, job.pinLon);
  final inStudy = job.segInStudy.where((v) => v == 1).length;
  final total = job.segIds.length;
  final stamp = formatExportDateTime(job.exportedAt);
  final analyst = (job.analystName ?? '').trim();
  final who = analyst.isEmpty ? '' : 'Analyst:        $analyst\n';
  final variantLabel = job.graphVariant == 'pedestrian'
      ? 'Walkable (pedestrian)'
      : 'Vehicular (streets)';
  final curveNote = job.splitCurvedRoads
      ? 'Split at bends (${job.graphVariant == 'pedestrian' ? '1.5' : '3'} m)'
      : 'Continuous polylines between junctions (default)';
  final nainDesc = job.nainFormula == nainFormulaPaper
      ? 'NAIN = (NC + 2)^1.2 / TD  (Hillier & Yang 2012, JOSS 3(2), Appendix 2, eq. 3)'
      : 'NAIN = NC^1.2 / (TD + 2)  (pre-Build 41 / QGIS Space Syntax Toolkit formula)';

  return '''StreetGraph — QGIS Research Package
===================================
Study:          ${job.studyTitle}
${who}Exported:       $stamp (${job.exportedAt.toUtc().toIso8601String()})
Network:        $variantLabel
Curved roads:   $curveNote
Pin:            ${job.pinLat.toStringAsFixed(5)}, ${job.pinLon.toStringAsFixed(5)}
Project CRS:    EPSG:${utm.epsg} (${utm.description})
Segments:       $inStudy in study area ($total total with buffer)
Radii:          ${job.radii.map((r) => 'R$r').join(', ')}

HOW TO OPEN IN QGIS (3.x)
-------------------------
1. Unzip this folder anywhere on your computer (keep the folders together).
2. Double-click `${job.safeStem}.qgs` (or open it via Project > Open in QGIS).
3. Use the Layers panel on the left to toggle NACH / NAIN at any radius, or
   open the Attribute Table on `All segments (with buffer & raw columns)` to
   filter, join, or run field calculations across every metric.

WHAT IS INSIDE
--------------
  ${job.safeStem}.qgs
      Ready-to-open QGIS 3.x project in local UTM metres (EPSG:${utm.epsg}),
      pre-styled with a 7-class quantile colour ramp.

  data/segments.geojson
      Every segment (WGS 84, EPSG:4326) with attributes:
        segment_id, name, highway, length_m, in_study_area, in_study,
        graph_variant, and per radius:
          NACH_R*     Normalised Angular Choice: log(CH + 1) / log(TD + 3)
          NAIN_R*     $nainDesc
          NAIN_tk_R*  NC^1.2 / (TD + 2)  (QGIS Space Syntax Toolkit convention)
          NAIN_mt_R*  NC^1.2 / TD        (Hillier & Yang 2012 main text)
          CH_R*       Angular Choice (continuous-angle Brandes 2001)
          TD_R*       Angular Total Depth (continuous right-angle turns)
          NC_R*       Node Count within metric radius

  data/study_pin.geojson, data/study_boundary.geojson${job.gates.isNotEmpty ? ', data/gates.geojson' : ''}
      Context layers for the analysis pin, valid study boundary${job.gates.isNotEmpty ? ', and manual gates' : ''}.

  tables/segments.csv
      Same segment table plus mid_lat, mid_lon, and WKT LineString geometry
      (opens directly in Excel, R, Python/pandas, SPSS, or QGIS Delimited Text).

  tables/summary_stats.csv
      Per-radius research summary statistics (in-study count, valid count,
      min, p10, p25, median, mean, p75, p90, max, standard deviation) for
      every measure and radius.

  styles/*.qml
      Standalone QGIS 3.x graduated style files matching the app and PDF Atlas.

  audit/
      Study metadata and manual edit records (when present on device).

ATTRIBUTION & LICENCE
---------------------
  Street network (c) OpenStreetMap contributors, Open Database License (ODbL 1.0).
  Satellite imagery (c) Esri, Maxar, Earthstar Geographics, and the GIS User Community.
  Generated by StreetGraph (github.com/leandrop0x/streetgraph).
''';
}
