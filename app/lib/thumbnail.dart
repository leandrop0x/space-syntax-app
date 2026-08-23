// Study thumbnails for the library grid.
//
// A saved study is 25-100 MB of JSON. Opening every one of them to draw a
// 160 px card would make the library unusable, so at save time we write a tiny
// sketch beside the study and the grid reads that.
//
// The sketch is a close view — an 800 m radius around the pin — rather than the
// whole study frame. At card size a 5 km frame is an illegible smear; 800 m is
// close enough that you recognise the place, which is the entire point of a
// picture instead of a coordinate.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import 'mercator.dart' as merc;

/// Ramp shared with the results map and the atlas, so a thumbnail reads as the
/// same picture the analyst already knows.
const thumbRamp = [
  Color(0xFF7E3FA8), // violet - lowest
  Color(0xFF3B3FA8), // indigo
  Color(0xFF1E7FD4), // blue
  Color(0xFF1FA84C), // green
  Color(0xFFE8C020), // yellow
  Color(0xFFF07C1E), // orange
  Color(0xFFE01B24), // red    - highest
];

/// Ground radius the card shows, in metres.
const thumbRadiusM = 800.0;

/// Segments kept in a sketch. Plenty for an 800 m view.
const _maxSegments = 1200;

/// Write `thumb.json` next to a saved study. Best-effort: a thumbnail is a
/// convenience, so any malformed field costs the picture, never the study.
void writeThumbnail(String studyDir, String engineJson) {
  try {
    final v = jsonDecode(engineJson) as Map<String, dynamic>;
    final segsIn = v['segments'] as List?;
    if (segsIn == null || segsIn.isEmpty) return;

    final radii = (v['radii'] as List?)?.cast<String>() ?? const <String>[];
    if (radii.isEmpty) return;
    // Widest radius carries the most legible structure. "n" (whole network)
    // wins when present.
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

    // Centre on the study pin. It is not in the payload, so use the centre of
    // the in-study segments, which is what the pin sits at by construction.
    var sLat = 0.0, sLon = 0.0;
    var nIn = 0;
    for (final f in segsIn) {
      final props = (f as Map<String, dynamic>)['props'] as Map<String, dynamic>?;
      if (props == null || props['in_study_area'] != true) continue;
      final c = (f['coords'] as List).first as List;
      sLon += (c[0] as num).toDouble();
      sLat += (c[1] as num).toDouble();
      nIn++;
    }
    if (nIn == 0) return;
    final cLat = sLat / nIn, cLon = sLon / nIn;

    final pinMx = merc.mercX(cLon), pinMy = merc.mercY(cLat);
    // Web Mercator metres run larger than ground metres by 1/cos(lat), so
    // convert the wanted ground radius into the units the geometry is in.
    final half = thumbRadiusM / math.cos(cLat * math.pi / 180).abs();

    final rows = <List<double>>[]; // x0,y0,x1,y1,value in mercator metres
    final all = <double>[];
    for (final f in segsIn) {
      final m = f as Map<String, dynamic>;
      final props = m['props'] as Map<String, dynamic>?;
      if (props == null || props['in_study_area'] != true) continue;
      final val = (props[key] as num?)?.toDouble();
      if (val == null) continue;
      all.add(val);
      final coords = m['coords'] as List;
      if (coords.length < 2) continue;
      final a = coords.first as List, b = coords.last as List;
      final x0 = merc.mercX((a[0] as num).toDouble()) - pinMx;
      final y0 = merc.mercY((a[1] as num).toDouble()) - pinMy;
      final x1 = merc.mercX((b[0] as num).toDouble()) - pinMx;
      final y1 = merc.mercY((b[1] as num).toDouble()) - pinMy;
      // keep anything touching the box, so streets crossing it still draw
      if ((x0.abs() > half && x1.abs() > half && x0.sign == x1.sign) ||
          (y0.abs() > half && y1.abs() > half && y0.sign == y1.sign)) {
        continue;
      }
      rows.add([x0, y0, x1, y1, val]);
    }
    if (rows.length < 2) return;

    // Quantile classes over the whole study, not just the crop, so a card's
    // colours mean the same thing as the full map's.
    all.sort();
    int classOf(double x) {
      var lo = 0, hi = all.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (all[mid] <= x) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return math.min(thumbRamp.length - 1, (lo * thumbRamp.length) ~/ (all.length + 1));
    }

    if (rows.length > _maxSegments) {
      rows.sort((p, q) => q[4].compareTo(p[4]));
      rows.length = _maxSegments;
    }

    // decimetres keeps the file small and is far below what a card can show
    final out = <int>[];
    for (final r in rows) {
      out.add((r[0] * 10).round());
      out.add((r[1] * 10).round());
      out.add((r[2] * 10).round());
      out.add((r[3] * 10).round());
      out.add(classOf(r[4]));
    }

    File('$studyDir/thumb.json').writeAsStringSync(jsonEncode({
      'v': 2,
      'lat': cLat,
      'lon': cLon,
      'half': half,
      'radius': radius,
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

/// Keep every cleaning action that has a place on the map, plus the dead ends
/// the rules did not resolve.
///
/// The counts alone ("502 T-junctions repaired") ask a reader to take the
/// cleaning on trust. The positions let them check it, which for a method whose
/// results depend on the cleaning is the difference between a claim and
/// evidence.
void writeCleaningMarks(String studyDir, String cleanPayload) {
  try {
    final v = jsonDecode(cleanPayload) as Map<String, dynamic>;
    final marks = v['marks'] as List?;
    final dead = v['dead_ends'] as List?;
    final junctions = v['junctions'] as List?;
    if (marks == null && dead == null && junctions == null) return;
    File('$studyDir/cleaning_marks.json').writeAsStringSync(jsonEncode({
      'v': 2,
      'marks': marks ?? const [],
      'dead_ends': dead ?? const [],
      'junctions': junctions ?? const [],
    }));
  } catch (_) {
    // the study is what matters; the marks are a bonus
  }
}

/// Parsed sketch, ready to paint.
class StudyThumb {
  final List<int> seg; // x0,y0,x1,y1,class per segment, decimetres from centre
  final double lat, lon, half; // centre, and half-extent in mercator metres
  const StudyThumb(this.seg, this.lat, this.lon, this.half);

  double get centreMx => merc.mercX(lon);
  double get centreMy => merc.mercY(lat);

  static StudyThumb? read(String studyDir) {
    try {
      final f = File('$studyDir/thumb.json');
      if (!f.existsSync()) return null;
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      // v1 sketches were normalised to an arbitrary box with no geography, so
      // they cannot be placed against imagery. They are rebuilt, not read.
      if ((m['v'] as num?)?.toInt() != 2) return null;
      final seg = (m['seg'] as List).cast<int>();
      if (seg.length < 5) return null;
      return StudyThumb(
        seg,
        (m['lat'] as num).toDouble(),
        (m['lon'] as num).toDouble(),
        (m['half'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

class ThumbPainter extends CustomPainter {
  final StudyThumb thumb;
  final List<({ui.Image image, double mx0, double myTop, double size})> tiles;
  ThumbPainter(this.thumb, {this.tiles = const []});

  @override
  void paint(Canvas canvas, Size size) {
    final half = thumb.half;
    // square view, cropped to whatever shape the card is
    final scale = math.max(size.width, size.height) / (2 * half);
    final cx = size.width / 2, cy = size.height / 2;
    double px(double x) => cx + x * scale;
    double py(double y) => cy - y * scale; // mercator y is up, canvas y is down

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // satellite first, dimmed so the network stays the subject
    if (tiles.isNotEmpty) {
      final paint = Paint()
        ..filterQuality = FilterQuality.low
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.45);
      for (final t in tiles) {
        final x0 = px(t.mx0 - thumb.centreMx);
        final y0 = py(t.myTop - thumb.centreMy);
        final x1 = px(t.mx0 + t.size - thumb.centreMx);
        final y1 = py(t.myTop - t.size - thumb.centreMy);
        canvas.drawImageRect(
          t.image,
          Rect.fromLTWH(
              0, 0, t.image.width.toDouble(), t.image.height.toDouble()),
          Rect.fromLTRB(x0, y0, x1, y1),
          paint,
        );
      }
    }

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // low classes first so the foreground network sits on top. Weights are in
    // device pixels: a card is about 160 px across, so these stay hairlines.
    for (var pass = 0; pass < thumbRamp.length; pass++) {
      paint
        ..color = thumbRamp[pass].withValues(alpha: pass < 3 ? 0.7 : 0.95)
        ..strokeWidth = 0.35 + pass * 0.22;
      for (var i = 0; i + 4 < thumb.seg.length; i += 5) {
        if (thumb.seg[i + 4] != pass) continue;
        canvas.drawLine(
          Offset(px(thumb.seg[i] / 10), py(thumb.seg[i + 1] / 10)),
          Offset(px(thumb.seg[i + 2] / 10), py(thumb.seg[i + 3] / 10)),
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ThumbPainter old) =>
      old.thumb != thumb || old.tiles.length != tiles.length;
}
