// Study thumbnails for the library grid.
//
// A saved study is 25-100 MB of JSON. Opening every one of them to draw a
// 160 px card would make the library unusable, so at save time we write a tiny
// sketch beside the study: in-study segments only, reduced to a straight line
// each, with their NACH quantile class at the widest radius. A few hundred
// lines is enough to recognise a place, and the file is a handful of kilobytes.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Ramp shared with the results map and the atlas, so a thumbnail reads as the
/// same picture the analyst already knows.
const thumbRamp = [
  Color(0xFF2E55D4),
  Color(0xFF3FB3C6),
  Color(0xFF3FB566),
  Color(0xFFC9C83B),
  Color(0xFFE23B2B),
];

/// Segments kept in a sketch. Enough for structure to read at card size;
/// small enough that the whole library loads instantly.
const _maxSegments = 900;

/// Write `thumb.json` next to a saved study. Best-effort: a thumbnail is a
/// convenience, so any malformed field costs the picture, never the study.
void writeThumbnail(String studyDir, String engineJson) {
  try {
    final v = jsonDecode(engineJson) as Map<String, dynamic>;
    final segsIn = v['segments'] as List?;
    if (segsIn == null || segsIn.isEmpty) return;

    // Widest radius carries the most legible structure at this size. Radii are
    // labelled "400".."2000" plus "n" for the whole network; "n" wins if present.
    final radii = (v['radii'] as List?)?.cast<String>() ?? const <String>[];
    if (radii.isEmpty) return;
    var radius = radii.first;
    var widest = -1.0;
    for (final r in radii) {
      final rank = r == 'n' ? double.infinity : (double.tryParse(r) ?? -1);
      if (rank > widest) {
        widest = rank;
        radius = r;
      }
    }
    final key = 'NACH_R$radius';

    final rows = <List<double>>[]; // lon0, lat0, lon1, lat1, value
    var minLon = double.infinity, minLat = double.infinity;
    var maxLon = -double.infinity, maxLat = -double.infinity;

    for (final f in segsIn) {
      final m = f as Map<String, dynamic>;
      final props = m['props'] as Map<String, dynamic>?;
      if (props == null || props['in_study_area'] != true) continue;
      final coords = m['coords'] as List?;
      if (coords == null || coords.length < 2) continue;
      final a = coords.first as List, b = coords.last as List;
      final lon0 = (a[0] as num).toDouble(), lat0 = (a[1] as num).toDouble();
      final lon1 = (b[0] as num).toDouble(), lat1 = (b[1] as num).toDouble();
      final val = (props[key] as num?)?.toDouble();
      if (val == null) continue;
      rows.add([lon0, lat0, lon1, lat1, val]);
      minLon = math.min(minLon, math.min(lon0, lon1));
      maxLon = math.max(maxLon, math.max(lon0, lon1));
      minLat = math.min(minLat, math.min(lat0, lat1));
      maxLat = math.max(maxLat, math.max(lat0, lat1));
    }
    if (rows.length < 2) return;

    // Quantile classes over everything, computed before thinning, so the
    // colours match the full-size map rather than the sample.
    final sorted = [for (final r in rows) r[4]]..sort();
    int classOf(double x) {
      var lo = 0, hi = sorted.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (sorted[mid] <= x) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return math.min(4, (lo * 5) ~/ (sorted.length + 1));
    }

    // Thin by keeping the strongest segments: at card size the foreground
    // structure is the only thing legible anyway, and dropping it at random
    // would leave a grey haze.
    if (rows.length > _maxSegments) {
      rows.sort((p, q) => q[4].compareTo(p[4]));
      rows.length = _maxSegments;
    }

    final spanLon = math.max(maxLon - minLon, 1e-9);
    final spanLat = math.max(maxLat - minLat, 1e-9);
    // Keep the aspect honest: longitude degrees shrink with latitude.
    final midLat = (minLat + maxLat) / 2;
    final lonScale = math.cos(midLat * math.pi / 180).abs().clamp(0.05, 1.0);

    final out = <num>[];
    for (final r in rows) {
      out.add((((r[0] - minLon) / spanLon) * 1000).round());
      out.add((((maxLat - r[1]) / spanLat) * 1000).round());
      out.add((((r[2] - minLon) / spanLon) * 1000).round());
      out.add((((maxLat - r[3]) / spanLat) * 1000).round());
      out.add(classOf(r[4]));
    }

    File('$studyDir/thumb.json').writeAsStringSync(jsonEncode({
      'v': 1,
      'radius': radius,
      'aspect': (spanLon * lonScale) / spanLat,
      'seg': out,
    }));
  } catch (_) {
    // A study without a picture is fine; a study that failed to save is not.
  }
}

/// Keep the network as OpenStreetMap drew it, before any rule touched it.
///
/// The final payload holds only the cleaned network, so without this the raw
/// geometry is gone once the load stage is over — and then there is no way to
/// show a reader what the cleaning actually did. For a method whose results
/// depend on the cleaning, that before-picture is the argument, so it is worth
/// the few hundred kilobytes.
void writeRawNetwork(String studyDir, String loadPayload) {
  try {
    final v = jsonDecode(loadPayload) as Map<String, dynamic>;
    final lines = v['network'] as List?;
    if (lines == null || lines.isEmpty) return;
    // coordinates only, rounded to ~1 cm: this is a backdrop, not a dataset
    final out = [
      for (final ln in lines)
        [
          for (final c in (ln as List))
            [
              ((c[0] as num).toDouble() * 1e7).round() / 1e7,
              ((c[1] as num).toDouble() * 1e7).round() / 1e7,
            ]
        ]
    ];
    File('$studyDir/raw_network.json').writeAsStringSync(
        jsonEncode({'v': 1, 'lines': out}));
  } catch (_) {
    // the study is what matters; the before-picture is a bonus
  }
}

/// Parsed sketch, ready to paint.
class StudyThumb {
  final List<num> seg; // flat: x0,y0,x1,y1,class per segment, 0..1000
  final double aspect;
  const StudyThumb(this.seg, this.aspect);

  static StudyThumb? read(String studyDir) {
    try {
      final f = File('$studyDir/thumb.json');
      if (!f.existsSync()) return null;
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final seg = (m['seg'] as List).cast<num>();
      if (seg.length < 5) return null;
      return StudyThumb(seg, (m['aspect'] as num?)?.toDouble() ?? 1.0);
    } catch (_) {
      return null;
    }
  }
}

class ThumbPainter extends CustomPainter {
  final StudyThumb thumb;
  ThumbPainter(this.thumb);

  @override
  void paint(Canvas canvas, Size size) {
    // Fill the card and crop the overflow, rather than letterboxing a small
    // picture inside a large box.
    final scale = math.max(size.width / 1000, size.height / 1000);
    final dx = (size.width - 1000 * scale) / 2;
    final dy = (size.height - 1000 * scale) / 2;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(scale);

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // Low classes first so the foreground network sits on top.
    for (var pass = 0; pass < 5; pass++) {
      paint
        ..color = thumbRamp[pass].withValues(alpha: pass < 2 ? 0.55 : 0.95)
        ..strokeWidth = (3.0 + pass * 2.2) / scale;
      for (var i = 0; i + 4 < thumb.seg.length; i += 5) {
        if (thumb.seg[i + 4] != pass) continue;
        canvas.drawLine(
          Offset(thumb.seg[i].toDouble(), thumb.seg[i + 1].toDouble()),
          Offset(thumb.seg[i + 2].toDouble(), thumb.seg[i + 3].toDouble()),
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ThumbPainter old) => old.thumb != thumb;
}
