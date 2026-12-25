// v1.3a: Before / After Delta Map comparison ("Test Alternates").
//
// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Spatially matches segments between a Baseline study and an Alternate study
// (midpoint <= 5 m + bearing <= 15 deg, with a polyline projection fallback
// when a new intersection split an existing street), computes delta and
// percentage change for any active measure/radius, and maps changes onto a
// diverging Blue / Grey / Red / Gold palette.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Color, Offset;

import 'models.dart';

enum DeltaClass {
  relief, // < -tolerancePct (e.g. < -5%)
  unchanged, // within +/- tolerancePct
  gained, // > +tolerancePct (e.g. > +5%)
  added, // new street in Alternate not present in Baseline
  closed, // street in Baseline removed/cleared in Alternate
}

class DeltaSegment {
  final SegmentResult segment;
  final double? beforeVal;
  final double? afterVal;
  final double? delta;
  final double? pctChange;
  final DeltaClass deltaClass;

  const DeltaSegment({
    required this.segment,
    required this.beforeVal,
    required this.afterVal,
    required this.delta,
    required this.pctChange,
    required this.deltaClass,
  });
}

class DeltaComparison {
  final String baselineName;
  final String alternateName;
  final String measureKey;
  final List<DeltaSegment> segments;
  final List<SegmentResult> closedSegments;
  final List<DeltaSegment> topGainers;
  final List<DeltaSegment> topRelief;
  final int matchedCount;
  final int addedCount;
  final int closedCount;
  final double meanDelta;

  const DeltaComparison({
    required this.baselineName,
    required this.alternateName,
    required this.measureKey,
    required this.segments,
    required this.closedSegments,
    required this.topGainers,
    required this.topRelief,
    required this.matchedCount,
    required this.addedCount,
    required this.closedCount,
    required this.meanDelta,
  });

  /// Export matched & added segments as a standalone CSV for spreadsheet / QGIS comparison.
  String toCsv() {
    final buf = StringBuffer();
    buf.writeln(
      'segment_id,name,highway,in_study,class,before_$measureKey,after_$measureKey,delta,pct_change',
    );
    for (final d in segments) {
      final nm = (d.segment.name ?? '').replaceAll(',', ' ');
      buf.writeln(
        '${d.segment.id},$nm,${d.segment.highway},${d.segment.inStudy},'
        '${d.deltaClass.name},'
        '${d.beforeVal?.toStringAsFixed(6) ?? ''},'
        '${d.afterVal?.toStringAsFixed(6) ?? ''},'
        '${d.delta?.toStringAsFixed(6) ?? ''},'
        '${d.pctChange?.toStringAsFixed(2) ?? ''}',
      );
    }
    return buf.toString();
  }

  /// Export comparison as a GeoJSON FeatureCollection in WGS84 for QGIS.
  String toGeoJson(StudyResults alternate) {
    final features = <Map<String, dynamic>>[];
    for (final d in segments) {
      final coords = [
        for (final pt in d.segment.pts)
          () {
            final (lat, lon) = alternate.latLonFromLocal(pt);
            return [
              double.parse(lon.toStringAsFixed(6)),
              double.parse(lat.toStringAsFixed(6)),
            ];
          }(),
      ];
      features.add({
        'type': 'Feature',
        'properties': {
          'segment_id': d.segment.id,
          'name': d.segment.name,
          'highway': d.segment.highway,
          'in_study_area': d.segment.inStudy,
          'delta_class': d.deltaClass.name,
          'before_$measureKey': d.beforeVal,
          'after_$measureKey': d.afterVal,
          'delta': d.delta,
          'pct_change': d.pctChange,
        },
        'geometry': {'type': 'LineString', 'coordinates': coords},
      });
    }
    return jsonEncode({
      'type': 'FeatureCollection',
      'name': 'streetgraph_delta_$measureKey',
      'features': features,
    });
  }
}

Offset _midpointOf(List<Offset> pts) {
  if (pts.isEmpty) return Offset.zero;
  if (pts.length == 1) return pts.first;
  var total = 0.0;
  for (var i = 0; i + 1 < pts.length; i++) {
    total += (pts[i + 1] - pts[i]).distance;
  }
  final half = total * 0.5;
  var acc = 0.0;
  for (var i = 0; i + 1 < pts.length; i++) {
    final seg = (pts[i + 1] - pts[i]).distance;
    if (acc + seg >= half && seg > 1e-6) {
      final t = (half - acc) / seg;
      return Offset(
        pts[i].dx + (pts[i + 1].dx - pts[i].dx) * t,
        pts[i].dy + (pts[i + 1].dy - pts[i].dy) * t,
      );
    }
    acc += seg;
  }
  return pts.last;
}

/// Undirected bearing in degrees `[0, 180)`.
double _chordBearing180(List<Offset> pts) {
  if (pts.length < 2) return 0.0;
  final dx = pts.last.dx - pts.first.dx;
  final dy = pts.last.dy - pts.first.dy;
  var deg = math.atan2(dy, dx) * 180.0 / math.pi;
  deg %= 180.0;
  if (deg < 0) deg += 180.0;
  return deg;
}

double _bearingDiff180(double a, double b) {
  final d = (a - b).abs();
  return d > 90.0 ? 180.0 - d : d;
}

double _pointToPolylineDist(Offset p, List<Offset> poly) {
  if (poly.isEmpty) return double.infinity;
  if (poly.length == 1) return (p - poly.first).distance;
  var best = double.infinity;
  for (var i = 0; i + 1 < poly.length; i++) {
    final a = poly[i];
    final b = poly[i + 1];
    final vx = b.dx - a.dx;
    final vy = b.dy - a.dy;
    final l2 = vx * vx + vy * vy;
    final t = l2 < 1e-12
        ? 0.0
        : (((p.dx - a.dx) * vx + (p.dy - a.dy) * vy) / l2).clamp(0.0, 1.0);
    final q = Offset(a.dx + t * vx, a.dy + t * vy);
    final d = (p - q).distance;
    if (d < best) best = d;
  }
  return best;
}

/// Compute Before (baseline) vs After (alternate) comparison for [measureKey].
DeltaComparison computeDeltaComparison(
  StudyResults baseline,
  StudyResults alternate,
  String measureKey, {
  String baselineName = 'Baseline',
  String alternateName = 'Alternate',
  double tolerancePct = 5.0,
}) {
  // Align baseline coordinates into alternate's local display frame in case pins differ slightly.
  final shiftX = baseline.pinMx - alternate.pinMx;
  final shiftY = baseline.pinMy - alternate.pinMy;
  Offset toAltFrame(Offset p) => Offset(p.dx + shiftX, p.dy + shiftY);

  const cellM = 25.0;
  final basePolys = <List<Offset>>[];
  final baseMids = <Offset>[];
  final baseBearings = <double>[];
  final grid = <int, List<int>>{};

  int cellKey(int cx, int cy) => ((cx + 500000) << 20) ^ (cy + 500000);

  for (var i = 0; i < baseline.segments.length; i++) {
    final pts = [for (final p in baseline.segments[i].pts) toAltFrame(p)];
    final mid = _midpointOf(pts);
    basePolys.add(pts);
    baseMids.add(mid);
    baseBearings.add(_chordBearing180(pts));
    // Index samples every 20 m along the baseline polyline so long segments
    // that were split by a new crossing are always found in the spatial grid.
    final indexed = <int>{};
    void indexPt(Offset q) {
      final cx = (q.dx / cellM).floor();
      final cy = (q.dy / cellM).floor();
      final k = cellKey(cx, cy);
      if (indexed.add(k)) {
        (grid[k] ??= <int>[]).add(i);
      }
    }

    indexPt(mid);
    for (var sIdx = 0; sIdx + 1 < pts.length; sIdx++) {
      final a = pts[sIdx];
      final b = pts[sIdx + 1];
      final d = (b - a).distance;
      final steps = math.max(1, (d / 20.0).ceil());
      for (var k = 0; k <= steps; k++) {
        final t = k / steps;
        indexPt(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
      }
    }
  }

  final matchedBase = List<bool>.filled(baseline.segments.length, false);
  final outSegs = <DeltaSegment>[];
  var matchedCount = 0;
  var addedCount = 0;
  var deltaSum = 0.0;
  var deltaCnt = 0;

  for (final seg in alternate.segments) {
    final mid = _midpointOf(seg.pts);
    final bear = _chordBearing180(seg.pts);
    final cx = (mid.dx / cellM).floor();
    final cy = (mid.dy / cellM).floor();

    int? bestIdx;
    var bestScore = double.infinity;
    final seen = <int>{};

    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        final bucket = grid[cellKey(cx + dx, cy + dy)];
        if (bucket == null) continue;
        for (final bi in bucket) {
          if (!seen.add(bi)) continue;
          final angDiff = _bearingDiff180(bear, baseBearings[bi]);
          if (angDiff > 15.0) continue;
          final midDist = (mid - baseMids[bi]).distance;
          if (midDist <= 5.0) {
            final score = midDist + angDiff * 0.05;
            if (score < bestScore) {
              bestScore = score;
              bestIdx = bi;
            }
          } else {
            // Fallback for existing street split by a newly drawn crossing.
            final lineDist = _pointToPolylineDist(mid, basePolys[bi]);
            if (lineDist <= 2.5) {
              final score = 5.0 + lineDist + angDiff * 0.05;
              if (score < bestScore) {
                bestScore = score;
                bestIdx = bi;
              }
            }
          }
        }
      }
    }

    final afterV = seg.values[measureKey];
    if (bestIdx == null) {
      addedCount++;
      outSegs.add(DeltaSegment(
        segment: seg,
        beforeVal: null,
        afterVal: afterV,
        delta: null,
        pctChange: null,
        deltaClass: DeltaClass.added,
      ));
    } else {
      matchedBase[bestIdx] = true;
      matchedCount++;
      final beforeV = baseline.segments[bestIdx].values[measureKey];
      double? d;
      double? pct;
      var cls = DeltaClass.unchanged;
      if (beforeV != null && afterV != null) {
        d = afterV - beforeV;
        if (beforeV.abs() > 1e-9) {
          pct = (d / beforeV.abs()) * 100.0;
        } else if (d.abs() > 1e-9) {
          pct = d > 0 ? 100.0 : -100.0;
        } else {
          pct = 0.0;
        }
        if (pct > tolerancePct) {
          cls = DeltaClass.gained;
        } else if (pct < -tolerancePct) {
          cls = DeltaClass.relief;
        }
        if (seg.inStudy) {
          deltaSum += d;
          deltaCnt++;
        }
      }
      outSegs.add(DeltaSegment(
        segment: seg,
        beforeVal: beforeV,
        afterVal: afterV,
        delta: d,
        pctChange: pct,
        deltaClass: cls,
      ));
    }
  }

  final closedSegs = <SegmentResult>[];
  for (var i = 0; i < baseline.segments.length; i++) {
    if (!matchedBase[i]) {
      final s = baseline.segments[i];
      closedSegs.add(SegmentResult(
        s.id,
        s.name,
        s.highway,
        s.lengthM,
        s.inStudy,
        basePolys[i],
        s.values,
      ));
    }
  }

  final inStudyMatched = [
    for (final d in outSegs)
      if (d.segment.inStudy && d.pctChange != null) d,
  ];
  final gainers = [
    for (final d in inStudyMatched)
      if (d.deltaClass == DeltaClass.gained) d,
  ]..sort((a, b) => (b.pctChange ?? 0).compareTo(a.pctChange ?? 0));

  final relief = [
    for (final d in inStudyMatched)
      if (d.deltaClass == DeltaClass.relief) d,
  ]..sort((a, b) => (a.pctChange ?? 0).compareTo(b.pctChange ?? 0));

  return DeltaComparison(
    baselineName: baselineName,
    alternateName: alternateName,
    measureKey: measureKey,
    segments: outSegs,
    closedSegments: closedSegs,
    topGainers: gainers.take(5).toList(),
    topRelief: relief.take(5).toList(),
    matchedCount: matchedCount,
    addedCount: addedCount,
    closedCount: closedSegs.length,
    meanDelta: deltaCnt > 0 ? deltaSum / deltaCnt : 0.0,
  );
}

/// Diverging colour scale for Before/After Delta maps (colorblind-safe Blue/Grey/Red + Gold new).
Color deltaColorFor(DeltaSegment d) {
  switch (d.deltaClass) {
    case DeltaClass.added:
      return const Color(0xFFF2C94C); // Gold: newly added street
    case DeltaClass.closed:
      return const Color(0xFF991B1B); // Deep crimson: removed/cleared street
    case DeltaClass.unchanged:
      return const Color(0xFF6B7280); // Neutral slate (+/- 5%)
    case DeltaClass.gained:
      final pct = (d.pctChange ?? 0).clamp(5.0, 35.0);
      final t = (pct - 5.0) / 30.0;
      return Color.lerp(
        const Color(0xFFF2994A), // Warm coral (+5%)
        const Color(0xFFE63946), // Signal red (+35%+)
        t,
      )!;
    case DeltaClass.relief:
      final pct = (-(d.pctChange ?? 0)).clamp(5.0, 35.0);
      final t = (pct - 5.0) / 30.0;
      return Color.lerp(
        const Color(0xFF60A5FA), // Sky blue (-5%)
        const Color(0xFF2563EB), // Royal blue (-35%+)
        t,
      )!;
  }
}
