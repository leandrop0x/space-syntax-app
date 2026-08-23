// Parsed study results, projected to local display metres for the painter.
// Display projection is equirectangular at the pin latitude — DISPLAY ONLY:
// every analysis measurement happens in UTM inside the engine (spec §2).

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'mercator.dart' as merc;

/// Per-line properties of the cleaned network (engine `network_props`),
/// parallel to the preview line array. Used by the inspector.
class LineProps {
  final String? name;
  final String highway;
  final double lengthM;
  LineProps(this.name, this.highway, this.lengthM);
}

class GateMarker {
  final Offset pt; // local metres
  final double lat, lon;
  final bool applied;
  GateMarker(this.pt, this.lat, this.lon, this.applied);
}

class SegmentResult {
  final String id;
  final String? name;
  final String highway;
  final double lengthM;
  final bool inStudy;
  final List<Offset> pts; // local metres, y up handled by painter
  final Map<String, double> values; // e.g. "NACH_R1200" -> value
  SegmentResult(this.id, this.name, this.highway, this.lengthM, this.inStudy, this.pts, this.values);
}

class StudyResults {
  final List<SegmentResult> segments;
  final List<String> radii; // labels: "400"..."n"
  final Map<String, dynamic> cleaning;
  final int inStudyCount;
  final Rect bounds; // of in-study segments, local metres
  final List<GateMarker> gates;
  final double pinLat, pinLon, pinMx, pinMy;
  StudyResults(this.segments, this.radii, this.cleaning, this.inStudyCount, this.bounds,
      this.gates, this.pinLat, this.pinLon, this.pinMx, this.pinMy);

  /// Inverse of the display projection (display only — spec §2).
  (double, double) latLonFromLocal(Offset local) =>
      (merc.latFromMercY(pinMy + local.dy), merc.lonFromMercX(pinMx + local.dx));

  /// Absolute mercator coords of a local display point.
  Offset mercOf(Offset local) => Offset(pinMx + local.dx, pinMy + local.dy);

  /// lat/lon -> local display metres (inverse of latLonFromLocal).
  Offset mercLocal(double lat, double lon) =>
      Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy);

  static StudyResults parse(String engineJson, double pinLat, double pinLon) {
    final v = jsonDecode(engineJson) as Map<String, dynamic>;
    if (v['error'] != null) {
      throw Exception('engine: ${v['error']}');
    }
    final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
    final gates = <GateMarker>[];
    for (final g in (v['gates'] as List? ?? [])) {
      final lat = (g['lat'] as num).toDouble(), lon = (g['lon'] as num).toDouble();
      gates.add(GateMarker(
          Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy),
          lat, lon, g['applied'] == true));
    }
    final segs = <SegmentResult>[];
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final f in (v['segments'] as List)) {
      final m = f as Map<String, dynamic>;
      final props = m['props'] as Map<String, dynamic>;
      final pts = <Offset>[];
      for (final c in (m['coords'] as List)) {
        final lon = (c[0] as num).toDouble(), lat = (c[1] as num).toDouble();
        pts.add(Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy));
      }
      final values = <String, double>{};
      props.forEach((k, val) {
        if (val is num && (k.startsWith('NACH_') || k.startsWith('NAIN_') ||
            k.startsWith('CH_') || k.startsWith('TD_') || k.startsWith('NC_'))) {
          values[k] = val.toDouble();
        }
      });
      final inStudy = props['in_study_area'] == true;
      if (inStudy) {
        for (final p in pts) {
          minX = math.min(minX, p.dx);
          minY = math.min(minY, p.dy);
          maxX = math.max(maxX, p.dx);
          maxY = math.max(maxY, p.dy);
        }
      }
      segs.add(SegmentResult(
        props['segment_id'] as String,
        props['name'] as String?,
        (props['highway'] ?? '') as String,
        (props['length_m'] as num).toDouble(),
        inStudy,
        pts,
        values,
      ));
    }
    return StudyResults(
      segs,
      (v['radii'] as List).cast<String>(),
      (v['cleaning'] as Map<String, dynamic>?) ?? {},
      (v['counts']?['in_study'] ?? 0) as int,
      Rect.fromLTRB(minX, minY, maxX, maxY),
      gates,
      pinLat,
      pinLon,
      pinMx,
      pinMy,
    );
  }

  /// Number of colour classes, matching the atlas so a printed page and the
  /// screen never disagree about what a colour means.
  static const classCount = 7;

  /// Quantile class for a segment under measure+radius, among in-study segs.
  List<int> quantileClasses(String key) {
    final vals = <double>[];
    for (final s in segments) {
      if (s.inStudy && s.values[key] != null) vals.add(s.values[key]!);
    }
    vals.sort();
    int classOf(double v) {
      if (vals.isEmpty) return 0;
      var lo = 0, hi = vals.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (vals[mid] <= v) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return math.min(classCount - 1, (lo * classCount) ~/ (vals.length + 1));
    }
    return [for (final s in segments) classOf(s.values[key] ?? 0)];
  }

  /// Percentile (0..100) of a segment's value among in-study segments.
  double percentile(SegmentResult seg, String key) {
    final vals = <double>[];
    for (final s in segments) {
      if (s.inStudy && s.values[key] != null) vals.add(s.values[key]!);
    }
    if (vals.isEmpty || seg.values[key] == null) return 0;
    vals.sort();
    final v = seg.values[key]!;
    var below = 0;
    for (final x in vals) {
      if (x <= v) below++;
    }
    return 100.0 * below / vals.length;
  }
}
