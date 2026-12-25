// v1.4a: Clean-room GeoJSON & ASCII DXF drawing importer + 2-point map aligner.
//
// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Parses:
//  - RFC 7946 GeoJSON (LineString, MultiLineString, Polygon exterior rings)
//  - Public ASCII DXF ENTITIES (LINE, LWPOLYLINE, POLYLINE/VERTEX/SEQEND)
// Supports both georeferenced WGS84 files and unreferenced local (0,0) CAD
// masterplans aligned via an exact 2-point Helmert similarity transform.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'mercator.dart' as merc;
import 'pipeline.dart' show NetEdit;

class ImportedPath {
  final String layer;
  final String? name;
  final List<Offset> points; // raw file coordinates (lon/lat if WGS84, else local X/Y)
  final bool closed;

  const ImportedPath({
    required this.layer,
    this.name,
    required this.points,
    this.closed = false,
  });
}

enum ImportedCrs { wgs84, localCad }

class ImportedDrawing {
  final String format; // 'geojson' | 'dxf'
  final List<ImportedPath> paths;
  final Map<String, int> layerCounts;
  final ImportedCrs detectedCrs;
  final Offset minPt;
  final Offset maxPt;

  const ImportedDrawing({
    required this.format,
    required this.paths,
    required this.layerCounts,
    required this.detectedCrs,
    required this.minPt,
    required this.maxPt,
  });

  Offset get center => Offset(
        (minPt.dx + maxPt.dx) * 0.5,
        (minPt.dy + maxPt.dy) * 0.5,
      );

  double get span => math.max(maxPt.dx - minPt.dx, maxPt.dy - minPt.dy);
}

/// 2D Helmert similarity transform (scale + rotation + translation):
/// `x' = a*x - b*y + tx`, `y' = b*x + a*y + ty`.
class SimilarityTransform2D {
  final double a, b, tx, ty;
  const SimilarityTransform2D(this.a, this.b, this.tx, this.ty);

  static SimilarityTransform2D fromTwoPoints(
    Offset srcA,
    Offset srcB,
    Offset dstA,
    Offset dstB,
  ) {
    final sx = srcB.dx - srcA.dx;
    final sy = srcB.dy - srcA.dy;
    final denom = sx * sx + sy * sy;
    if (denom < 1e-12) {
      throw const FormatException('Alignment source points must be distinct');
    }
    final dx = dstB.dx - dstA.dx;
    final dy = dstB.dy - dstA.dy;
    final a = (dx * sx + dy * sy) / denom;
    final b = (dy * sx - dx * sy) / denom;
    final tx = dstA.dx - (a * srcA.dx - b * srcA.dy);
    final ty = dstA.dy - (b * srcA.dx + a * srcA.dy);
    return SimilarityTransform2D(a, b, tx, ty);
  }

  Offset apply(Offset p) => Offset(a * p.dx - b * p.dy + tx, b * p.dx + a * p.dy + ty);
}

ImportedDrawing _summarize(String format, List<ImportedPath> paths) {
  final counts = <String, int>{};
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (final p in paths) {
    counts[p.layer] = (counts[p.layer] ?? 0) + 1;
    for (final q in p.points) {
      if (q.dx < minX) minX = q.dx;
      if (q.dy < minY) minY = q.dy;
      if (q.dx > maxX) maxX = q.dx;
      if (q.dy > maxY) maxY = q.dy;
    }
  }
  if (!minX.isFinite) {
    minX = minY = maxX = maxY = 0;
  }
  final likelyWgs = format == 'geojson' &&
      minX >= -180.0 &&
      maxX <= 180.0 &&
      minY >= -90.0 &&
      maxY <= 90.0 &&
      (maxX - minX) < 5.0 &&
      (maxY - minY) < 5.0 &&
      (minX.abs() > 0.5 || minY.abs() > 0.5);
  return ImportedDrawing(
    format: format,
    paths: paths,
    layerCounts: counts,
    detectedCrs: likelyWgs ? ImportedCrs.wgs84 : ImportedCrs.localCad,
    minPt: Offset(minX, minY),
    maxPt: Offset(maxX, maxY),
  );
}

/// Parse an RFC 7946 GeoJSON string into line centerlines.
ImportedDrawing parseGeoJsonDrawing(String text) {
  final obj = jsonDecode(text);
  if (obj is! Map<String, dynamic>) {
    throw const FormatException('GeoJSON root must be a JSON object');
  }
  final paths = <ImportedPath>[];

  void addCoords(String layer, String? name, List raw, {bool closed = false}) {
    final pts = <Offset>[];
    for (final c in raw) {
      if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
        pts.add(Offset((c[0] as num).toDouble(), (c[1] as num).toDouble()));
      }
    }
    if (pts.length >= 2) {
      paths.add(ImportedPath(layer: layer, name: name, points: pts, closed: closed));
    }
  }

  void visitGeometry(Map<String, dynamic>? geom, String layer, String? name) {
    if (geom == null) return;
    final type = geom['type'] as String?;
    final coords = geom['coordinates'];
    if (type == 'LineString' && coords is List) {
      addCoords(layer, name, coords);
    } else if (type == 'MultiLineString' && coords is List) {
      for (final line in coords) {
        if (line is List) addCoords(layer, name, line);
      }
    } else if (type == 'Polygon' && coords is List && coords.isNotEmpty) {
      final ring = coords.first;
      if (ring is List) addCoords(layer, name, ring, closed: true);
    } else if (type == 'GeometryCollection' && geom['geometries'] is List) {
      for (final g in (geom['geometries'] as List)) {
        if (g is Map<String, dynamic>) visitGeometry(g, layer, name);
      }
    }
  }

  final type = obj['type'] as String?;
  if (type == 'FeatureCollection' && obj['features'] is List) {
    for (final f in (obj['features'] as List)) {
      if (f is! Map<String, dynamic>) continue;
      final props = (f['properties'] as Map?)?.cast<String, dynamic>() ?? const {};
      final layer = (props['layer'] ?? props['highway'] ?? props['type'] ?? 'default')
          .toString();
      final name = props['name']?.toString();
      visitGeometry(f['geometry'] as Map<String, dynamic>?, layer, name);
    }
  } else if (type == 'Feature') {
    final props = (obj['properties'] as Map?)?.cast<String, dynamic>() ?? const {};
    final layer = (props['layer'] ?? props['highway'] ?? 'default').toString();
    visitGeometry(obj['geometry'] as Map<String, dynamic>?, layer, props['name']?.toString());
  } else {
    visitGeometry(obj, 'default', null);
  }
  return _summarize('geojson', paths);
}

/// Parse an ASCII DXF string (`LINE`, `LWPOLYLINE`, `POLYLINE`/`VERTEX`).
ImportedDrawing parseAsciiDxfDrawing(String text) {
  final lines = const LineSplitter().convert(text);
  if (lines.length < 4) {
    throw const FormatException('File is too short to be a valid ASCII DXF');
  }
  final pairs = <(int, String)>[];
  for (var i = 0; i + 1 < lines.length; i += 2) {
    final code = int.tryParse(lines[i].trim());
    if (code == null) {
      throw FormatException(
        'Invalid DXF group code at line ${i + 1} (binary DXF is not supported)',
      );
    }
    pairs.add((code, lines[i + 1].trim()));
  }

  final paths = <ImportedPath>[];
  void push(String layer, List<Offset> pts, bool closed) {
    if (closed && pts.length >= 2 && (pts.first - pts.last).distance > 1e-6) {
      pts = [...pts, pts.first];
    }
    if (pts.length >= 2) {
      paths.add(ImportedPath(layer: layer, points: pts, closed: closed));
    }
  }

  var idx = 0;
  while (idx < pairs.length) {
    final (code, val) = pairs[idx];
    if (code != 0) {
      idx++;
      continue;
    }
    final ent = val.toUpperCase();
    if (ent == 'LINE') {
      idx++;
      var layer = '0';
      double? x1, y1, x2, y2;
      while (idx < pairs.length && pairs[idx].$1 != 0) {
        final (c, v) = pairs[idx++];
        switch (c) {
          case 8:
            layer = v;
          case 10:
            x1 = double.tryParse(v);
          case 20:
            y1 = double.tryParse(v);
          case 11:
            x2 = double.tryParse(v);
          case 21:
            y2 = double.tryParse(v);
        }
      }
      if (x1 != null && y1 != null && x2 != null && y2 != null) {
        push(layer, [Offset(x1, y1), Offset(x2, y2)], false);
      }
    } else if (ent == 'LWPOLYLINE') {
      idx++;
      var layer = '0';
      var closed = false;
      final pts = <Offset>[];
      double? curX;
      while (idx < pairs.length && pairs[idx].$1 != 0) {
        final (c, v) = pairs[idx++];
        switch (c) {
          case 8:
            layer = v;
          case 70:
            final f = int.tryParse(v) ?? 0;
            closed = (f & 1) != 0;
          case 10:
            curX = double.tryParse(v);
          case 20:
            final y = double.tryParse(v);
            if (curX != null && y != null) {
              pts.add(Offset(curX, y));
              curX = null;
            }
        }
      }
      push(layer, pts, closed);
    } else if (ent == 'POLYLINE') {
      idx++;
      var layer = '0';
      var closed = false;
      while (idx < pairs.length && pairs[idx].$1 != 0) {
        final (c, v) = pairs[idx++];
        if (c == 8) layer = v;
        if (c == 70) closed = ((int.tryParse(v) ?? 0) & 1) != 0;
      }
      final pts = <Offset>[];
      while (idx < pairs.length) {
        if (pairs[idx].$1 == 0 && pairs[idx].$2.toUpperCase() == 'VERTEX') {
          idx++;
          double? x, y;
          while (idx < pairs.length && pairs[idx].$1 != 0) {
            final (c, v) = pairs[idx++];
            if (c == 10) x = double.tryParse(v);
            if (c == 20) y = double.tryParse(v);
          }
          if (x != null && y != null) pts.add(Offset(x, y));
        } else if (pairs[idx].$1 == 0 && pairs[idx].$2.toUpperCase() == 'SEQEND') {
          idx++;
          break;
        } else {
          break;
        }
      }
      push(layer, pts, closed);
    } else {
      idx++;
    }
  }
  return _summarize('dxf', paths);
}

/// Auto-detect format from filename / content and parse.
ImportedDrawing parseDrawingFile(String filename, String content) {
  final lower = filename.toLowerCase();
  if (lower.endsWith('.dxf')) return parseAsciiDxfDrawing(content);
  if (lower.endsWith('.geojson') || lower.endsWith('.json')) {
    return parseGeoJsonDrawing(content);
  }
  final trimmed = content.trimLeft();
  if (trimmed.startsWith('{')) return parseGeoJsonDrawing(content);
  return parseAsciiDxfDrawing(content);
}

/// Convert selected layers of an [ImportedDrawing] into replayable `draw_street`
/// (and optional `clear_polygon`) [NetEdit]s in WGS84.
///
/// For `localCad` drawings:
///  - If [twoPointTransform] is supplied (in Web Mercator metres relative to
///    [anchorLat]/[anchorLon]), every CAD point is mapped via that transform.
///  - Otherwise, the drawing is centered on `(anchorLat, anchorLon)` scaled by
///    [unitToMeters] (`1.0` for metres, `0.001` for millimetres, `0.3048` for feet)
///    and rotated by [rotationDeg].
List<NetEdit> drawingToEdits(
  ImportedDrawing drawing, {
  required Set<String> selectedLayers,
  required double anchorLat,
  required double anchorLon,
  ImportedCrs? crsOverride,
  double unitToMeters = 1.0,
  double rotationDeg = 0.0,
  double snapM = 12.0,
  bool clearSiteBounds = false,
  SimilarityTransform2D? twoPointTransform,
}) {
  final crs = crsOverride ?? drawing.detectedCrs;
  final anchorMx = merc.mercX(anchorLon);
  final anchorMy = merc.mercY(anchorLat);
  final center = drawing.center;
  final rad = rotationDeg * math.pi / 180.0;
  final cosR = math.cos(rad);
  final sinR = math.sin(rad);
  // Web Mercator scale factor at anchor latitude (metres -> Mercator units).
  final mercScale = 1.0 / math.cos(anchorLat * math.pi / 180.0).clamp(0.15, 1.0);

  List<double> toLatLon(Offset raw) {
    if (crs == ImportedCrs.wgs84) {
      return [raw.dy, raw.dx]; // GeoJSON is [lon, lat] -> NetEdit uses [lat, lon]
    }
    if (twoPointTransform != null) {
      final m = twoPointTransform.apply(raw);
      return [
        merc.latFromMercY(anchorMy + m.dy),
        merc.lonFromMercX(anchorMx + m.dx),
      ];
    }
    final lx = (raw.dx - center.dx) * unitToMeters;
    final ly = (raw.dy - center.dy) * unitToMeters;
    final rx = (lx * cosR - ly * sinR) * mercScale;
    final ry = (lx * sinR + ly * cosR) * mercScale;
    return [
      merc.latFromMercY(anchorMy + ry),
      merc.lonFromMercX(anchorMx + rx),
    ];
  }

  final out = <NetEdit>[];
  final allLatLons = <List<double>>[];

  for (final p in drawing.paths) {
    if (!selectedLayers.contains(p.layer)) continue;
    final pts = [for (final q in p.points) toLatLon(q)];
    if (pts.length < 2) continue;
    allLatLons.addAll(pts);
    out.add(NetEdit.drawStreet(
      pts,
      name: p.name ?? p.layer,
      snapM: snapM,
    ));
  }

  if (clearSiteBounds && allLatLons.length >= 3) {
    var minLat = double.infinity, maxLat = -double.infinity;
    var minLon = double.infinity, maxLon = -double.infinity;
    for (final ll in allLatLons) {
      if (ll[0] < minLat) minLat = ll[0];
      if (ll[0] > maxLat) maxLat = ll[0];
      if (ll[1] < minLon) minLon = ll[1];
      if (ll[1] > maxLon) maxLon = ll[1];
    }
    // Inset slightly (5%) so perimeter boundary streets stay intact for snapping.
    final padLat = (maxLat - minLat) * 0.05;
    final padLon = (maxLon - minLon) * 0.05;
    final ring = [
      [minLat + padLat, minLon + padLon],
      [minLat + padLat, maxLon - padLon],
      [maxLat - padLat, maxLon - padLon],
      [maxLat - padLat, minLon + padLon],
    ];
    out.insert(
      0,
      NetEdit.clearPolygon(
        ring,
        name: 'Imported site boundary',
      ),
    );
  }
  return out;
}
