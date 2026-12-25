// v1.3b: On-site Field Gate Counter & Live Empirical Validation (R² / Spearman ρ).
//
// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Implements standard public-domain statistical validation of observed
// pedestrian/cyclist/vehicle gate counts against StreetGraph angular measures:
//   - Hourly normalization: rate_hr = count * 3600 / duration_sec
//   - Log-linear Pearson r & R² (Pearson 1895) on log10(rate_hr + 1)
//   - Spearman rank correlation ρ (Spearman 1904) with midrank tie handling

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'models.dart';

class GateCount {
  final String id;
  final String label; // e.g. "G1", "G2"
  final String segmentId;
  final String? segmentName;
  final double lat;
  final double lon;
  final String startedUtc;
  final int durationSec;
  final int ped;
  final int bike;
  final int veh;
  final String tag; // e.g. "AM Peak", "Lunch", "PM Peak", "Weekend"

  const GateCount({
    required this.id,
    required this.label,
    required this.segmentId,
    this.segmentName,
    required this.lat,
    required this.lon,
    required this.startedUtc,
    required this.durationSec,
    required this.ped,
    required this.bike,
    required this.veh,
    this.tag = '',
  });

  int get totalRaw => ped + bike + veh;

  double ratePerHour({String mode = 'ped'}) {
    final sec = durationSec <= 0 ? 300 : durationSec;
    final raw = switch (mode) {
      'veh' => veh,
      'bike' => bike,
      'all' => totalRaw,
      _ => ped,
    };
    return raw * 3600.0 / sec;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'segment_id': segmentId,
        if (segmentName != null) 'segment_name': segmentName,
        'lat': lat,
        'lon': lon,
        'started_utc': startedUtc,
        'duration_sec': durationSec,
        'ped': ped,
        'bike': bike,
        'veh': veh,
        'tag': tag,
      };

  static GateCount fromJson(Map<String, dynamic> m) => GateCount(
        id: (m['id'] as String?) ?? '',
        label: (m['label'] as String?) ?? 'G',
        segmentId: (m['segment_id'] as String?) ?? '',
        segmentName: m['segment_name'] as String?,
        lat: (m['lat'] as num).toDouble(),
        lon: (m['lon'] as num).toDouble(),
        startedUtc: (m['started_utc'] as String?) ?? '',
        durationSec: (m['duration_sec'] as num?)?.toInt() ?? 300,
        ped: (m['ped'] as num?)?.toInt() ?? 0,
        bike: (m['bike'] as num?)?.toInt() ?? 0,
        veh: (m['veh'] as num?)?.toInt() ?? 0,
        tag: (m['tag'] as String?) ?? '',
      );
}

List<GateCount> loadGateCounts(String studyDir) {
  final f = File('$studyDir/gate_counts.json');
  if (!f.existsSync()) return [];
  try {
    final raw = jsonDecode(f.readAsStringSync()) as List;
    return [
      for (final item in raw) GateCount.fromJson(item as Map<String, dynamic>),
    ];
  } catch (_) {
    return [];
  }
}

void saveGateCounts(String studyDir, List<GateCount> counts) {
  Directory(studyDir).createSync(recursive: true);
  final tmp = File('$studyDir/gate_counts.json.tmp');
  tmp.writeAsStringSync(
    const JsonEncoder.withIndent('  ')
        .convert(counts.map((c) => c.toJson()).toList()),
  );
  tmp.renameSync('$studyDir/gate_counts.json');
}

class ScatterPoint {
  final GateCount gate;
  final double x; // model metric value
  final double yRaw; // hourly rate
  final double yLog; // log10(hourly rate + 1)

  const ScatterPoint({
    required this.gate,
    required this.x,
    required this.yRaw,
    required this.yLog,
  });
}

class ValidationResult {
  final String measureKey;
  final String mode; // 'ped' | 'veh' | 'bike' | 'all'
  final int n;
  final double pearsonR;
  final double rSquared;
  final double spearmanRho;
  final double slope;
  final double intercept;
  final List<ScatterPoint> points;

  const ValidationResult({
    required this.measureKey,
    required this.mode,
    required this.n,
    required this.pearsonR,
    required this.rSquared,
    required this.spearmanRho,
    required this.slope,
    required this.intercept,
    required this.points,
  });

  bool get valid => n >= 3 && pearsonR.isFinite;
}

/// Pearson product-moment correlation (1895) + linear regression slope/intercept.
({double r, double slope, double intercept}) pearsonStats(
  List<double> xs,
  List<double> ys,
) {
  final n = xs.length;
  if (n < 2 || ys.length != n) {
    return (r: double.nan, slope: 0.0, intercept: 0.0);
  }
  var mx = 0.0;
  var my = 0.0;
  for (var i = 0; i < n; i++) {
    mx += xs[i];
    my += ys[i];
  }
  mx /= n;
  my /= n;

  var sxx = 0.0;
  var syy = 0.0;
  var sxy = 0.0;
  for (var i = 0; i < n; i++) {
    final dx = xs[i] - mx;
    final dy = ys[i] - my;
    sxx += dx * dx;
    syy += dy * dy;
    sxy += dx * dy;
  }
  if (sxx <= 1e-12 || syy <= 1e-12) {
    return (r: double.nan, slope: 0.0, intercept: my);
  }
  final r = (sxy / math.sqrt(sxx * syy)).clamp(-1.0, 1.0);
  final slope = sxy / sxx;
  final intercept = my - slope * mx;
  return (r: r, slope: slope, intercept: intercept);
}

List<double> _midranks(List<double> vals) {
  final n = vals.length;
  final order = List<int>.generate(n, (i) => i)
    ..sort((a, b) => vals[a].compareTo(vals[b]));
  final ranks = List<double>.filled(n, 0.0);
  var i = 0;
  while (i < n) {
    var j = i + 1;
    while (j < n && (vals[order[j]] - vals[order[i]]).abs() <= 1e-12) {
      j++;
    }
    final avgRank = (i + j - 1) / 2.0 + 1.0;
    for (var k = i; k < j; k++) {
      ranks[order[k]] = avgRank;
    }
    i = j;
  }
  return ranks;
}

/// Spearman rank correlation coefficient ρ (1904) with average-rank tie handling.
double spearmanRho(List<double> xs, List<double> ys) {
  if (xs.length < 2 || ys.length != xs.length) return double.nan;
  final rx = _midranks(xs);
  final ry = _midranks(ys);
  return pearsonStats(rx, ry).r;
}

/// Correlate recorded field gate counts against a single study measure key.
ValidationResult correlateGates(
  StudyResults results,
  List<GateCount> gates,
  String measureKey, {
  String mode = 'ped',
}) {
  final byId = <String, SegmentResult>{
    for (final s in results.segments) s.id: s,
  };
  final pts = <ScatterPoint>[];
  for (final g in gates) {
    SegmentResult? seg = byId[g.segmentId];
    // Fallback: nearest segment by coordinates if segment_id changed after a re-run.
    if (seg == null && results.segments.isNotEmpty) {
      final local = results.mercLocal(g.lat, g.lon);
      var bestD = double.infinity;
      for (final s in results.segments) {
        if (s.pts.isEmpty) continue;
        final mid = s.pts[s.pts.length ~/ 2];
        final d = (mid - local).distance;
        if (d < bestD) {
          bestD = d;
          seg = s;
        }
      }
      if (bestD > 60.0) seg = null;
    }
    final mv = seg?.values[measureKey];
    if (mv == null || !mv.isFinite) continue;
    final rate = g.ratePerHour(mode: mode);
    final logRate = math.log(rate + 1.0) / math.ln10;
    pts.add(ScatterPoint(gate: g, x: mv, yRaw: rate, yLog: logRate));
  }

  final xs = [for (final p in pts) p.x];
  final ys = [for (final p in pts) p.yLog];
  final pStat = pearsonStats(xs, ys);
  final rho = spearmanRho(xs, ys);
  final r2 = pStat.r.isFinite ? pStat.r * pStat.r : double.nan;

  return ValidationResult(
    measureKey: measureKey,
    mode: mode,
    n: pts.length,
    pearsonR: pStat.r,
    rSquared: r2,
    spearmanRho: rho,
    slope: pStat.slope,
    intercept: pStat.intercept,
    points: pts,
  );
}

/// Rank every measure & radius in [results] by R² against field [gates].
List<ValidationResult> rankAllRadiiValidation(
  StudyResults results,
  List<GateCount> gates, {
  String mode = 'ped',
  List<String> measures = const ['NACH', 'NAIN'],
}) {
  final out = <ValidationResult>[];
  for (final m in measures) {
    for (final r in results.radii) {
      out.add(correlateGates(results, gates, '${m}_R$r', mode: mode));
    }
  }
  out.sort((a, b) {
    final ar = a.rSquared.isFinite ? a.rSquared : -1.0;
    final br = b.rSquared.isFinite ? b.rSquared : -1.0;
    return br.compareTo(ar);
  });
  return out;
}

/// Export gate counts + matched street values as CSV for QGIS / R / Python.
String gateCountsToCsv(StudyResults results, List<GateCount> gates) {
  final byId = {for (final s in results.segments) s.id: s};
  final buf = StringBuffer();
  buf.write(
    'gate_id,label,segment_id,segment_name,lat,lon,started_utc,duration_sec,'
    'ped_raw,bike_raw,veh_raw,ped_hr,bike_hr,veh_hr,tag',
  );
  for (final r in results.radii) {
    buf.write(',NACH_R$r,NAIN_R$r');
  }
  buf.writeln();
  for (final g in gates) {
    final seg = byId[g.segmentId];
    final nm = (g.segmentName ?? seg?.name ?? '').replaceAll(',', ' ');
    final tag = g.tag.replaceAll(',', ' ');
    buf.write(
      '${g.id},${g.label},${g.segmentId},$nm,'
      '${g.lat.toStringAsFixed(6)},${g.lon.toStringAsFixed(6)},'
      '${g.startedUtc},${g.durationSec},'
      '${g.ped},${g.bike},${g.veh},'
      '${g.ratePerHour(mode: 'ped').toStringAsFixed(1)},'
      '${g.ratePerHour(mode: 'bike').toStringAsFixed(1)},'
      '${g.ratePerHour(mode: 'veh').toStringAsFixed(1)},$tag',
    );
    for (final r in results.radii) {
      final nach = seg?.values['NACH_R$r'];
      final nain = seg?.values['NAIN_R$r'];
      buf.write(
        ',${nach?.toStringAsFixed(6) ?? ''},${nain?.toStringAsFixed(6) ?? ''}',
      );
    }
    buf.writeln();
  }
  return buf.toString();
}

/// Export gate counts as WGS84 Point GeoJSON for instant QGIS import.
String gateCountsToGeoJson(StudyResults results, List<GateCount> gates) {
  final byId = {for (final s in results.segments) s.id: s};
  final features = <Map<String, dynamic>>[];
  for (final g in gates) {
    final seg = byId[g.segmentId];
    final props = <String, dynamic>{
      'gate_id': g.id,
      'label': g.label,
      'segment_id': g.segmentId,
      'segment_name': g.segmentName ?? seg?.name,
      'started_utc': g.startedUtc,
      'duration_sec': g.durationSec,
      'ped_raw': g.ped,
      'bike_raw': g.bike,
      'veh_raw': g.veh,
      'ped_hr': double.parse(g.ratePerHour(mode: 'ped').toStringAsFixed(1)),
      'bike_hr': double.parse(g.ratePerHour(mode: 'bike').toStringAsFixed(1)),
      'veh_hr': double.parse(g.ratePerHour(mode: 'veh').toStringAsFixed(1)),
      'tag': g.tag,
    };
    for (final r in results.radii) {
      final nach = seg?.values['NACH_R$r'];
      final nain = seg?.values['NAIN_R$r'];
      if (nach != null) props['NACH_R$r'] = nach;
      if (nain != null) props['NAIN_R$r'] = nain;
    }
    features.add({
      'type': 'Feature',
      'properties': props,
      'geometry': {
        'type': 'Point',
        'coordinates': [
          double.parse(g.lon.toStringAsFixed(6)),
          double.parse(g.lat.toStringAsFixed(6)),
        ],
      },
    });
  }
  return jsonEncode({
    'type': 'FeatureCollection',
    'name': 'streetgraph_field_gates',
    'features': features,
  });
}
