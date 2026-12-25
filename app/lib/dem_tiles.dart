// v1.4b: Free AWS Open Data / Mapzen Terrarium DEM tile fetcher & decoder.
//
// SPDX-License-Identifier: MIT OR Apache-2.0
//
// Public Terrarium RGB elevation tiles (https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png):
//   elevation_m = (R * 256.0) + G + (B / 256.0) - 32768.0
//
// Strictly opt-in (only called when the analyst enables "3D Slope (Tobler 1993)"),
// cached locally under `$docs/dem/{z}/{x}/{y}.png` for offline re-runs.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

const terrariumTileBase =
    'https://s3.amazonaws.com/elevation-tiles-prod/terrarium';

/// Decode a single Terrarium RGB pixel into elevation in metres above sea level.
double decodeTerrariumRgb(int r, int g, int b) =>
    (r * 256.0) + g + (b / 256.0) - 32768.0;

/// Slippy-map fractional tile coordinate at [zoom].
(double tx, double ty) latLonToTileFrac(double lat, double lon, int zoom) {
  final n = (1 << zoom).toDouble();
  final x = (lon + 180.0) / 360.0 * n;
  final latRad = lat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
  final y = (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
      2.0 *
      n;
  return (x, y);
}

/// Decode a Terrarium PNG tile bytes into an [img.Image].
img.Image? decodeTerrariumPng(Uint8List bytes) => img.decodePng(bytes);

/// Sample elevation in metres at `(lat, lon)` from a decoded Terrarium tile
/// covering `(tileX, tileY, zoom)`.
double? sampleTileElevation(
  img.Image tile,
  int tileX,
  int tileY,
  int zoom,
  double lat,
  double lon,
) {
  final (fx, fy) = latLonToTileFrac(lat, lon, zoom);
  final px = ((fx - tileX) * tile.width).floor().clamp(0, tile.width - 1);
  final py = ((fy - tileY) * tile.height).floor().clamp(0, tile.height - 1);
  final pixel = tile.getPixel(px, py);
  final z = decodeTerrariumRgb(pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt());
  if (!z.isFinite || z < -500.0 || z > 9000.0) return null;
  return z;
}

/// Fetch (or read from local cache) Terrarium DEM tiles covering the circle
/// `(centerLat, centerLon, radiusM)` and return an evenly spaced elevation
/// grid `[[lat, lon, z_m], ...]` for the Rust Tobler (1993) 3D slope engine.
Future<List<List<double>>> sampleTerrariumElevationGrid({
  required String docs,
  required double centerLat,
  required double centerLon,
  required double radiusM,
  int zoom = 13,
  int gridSteps = 20,
  http.Client? client,
  void Function(String status)? onStatus,
}) async {
  final clampedR = radiusM.clamp(200.0, 20000.0);
  final dLat = clampedR / 111320.0;
  final cosLat = math.cos(centerLat * math.pi / 180.0).abs().clamp(0.15, 1.0);
  final dLon = clampedR / (111320.0 * cosLat);

  final minLat = centerLat - dLat;
  final maxLat = centerLat + dLat;
  final minLon = centerLon - dLon;
  final maxLon = centerLon + dLon;

  final (tx0f, ty1f) = latLonToTileFrac(minLat, minLon, zoom);
  final (tx1f, ty0f) = latLonToTileFrac(maxLat, maxLon, zoom);
  final tx0 = tx0f.floor();
  final tx1 = tx1f.floor();
  final ty0 = ty0f.floor();
  final ty1 = ty1f.floor();

  // Cap tile fetches to keep huge metropolitan runs snappy (auto-lower zoom if needed).
  final tileCount = (tx1 - tx0 + 1) * (ty1 - ty0 + 1);
  if (tileCount > 25 && zoom > 10) {
    return sampleTerrariumElevationGrid(
      docs: docs,
      centerLat: centerLat,
      centerLon: centerLon,
      radiusM: radiusM,
      zoom: zoom - 1,
      gridSteps: gridSteps,
      client: client,
      onStatus: onStatus,
    );
  }

  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  final tiles = <(int, int), img.Image>{};
  try {
    var fetched = 0;
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        fetched++;
        onStatus?.call('Elevation tiles $fetched/$tileCount (z$zoom)...');
        final file = File('$docs/dem/$zoom/$tx/$ty.png');
        Uint8List? bytes;
        if (file.existsSync() && file.lengthSync() > 64) {
          bytes = file.readAsBytesSync();
        } else {
          try {
            final resp = await httpClient
                .get(Uri.parse('$terrariumTileBase/$zoom/$tx/$ty.png'))
                .timeout(const Duration(seconds: 12));
            if (resp.statusCode == 200 && resp.bodyBytes.length > 64) {
              bytes = resp.bodyBytes;
              file.parent.createSync(recursive: true);
              file.writeAsBytesSync(bytes);
            }
          } catch (_) {
            // Offline or unreachable tile: skip cleanly; cached tiles still work.
          }
        }
        if (bytes != null) {
          final decoded = decodeTerrariumPng(bytes);
          if (decoded != null) tiles[(tx, ty)] = decoded;
        }
      }
    }
  } finally {
    if (ownClient) httpClient.close();
  }

  if (tiles.isEmpty) return const [];

  final steps = gridSteps.clamp(6, 40);
  final samples = <List<double>>[];
  for (var iy = 0; iy <= steps; iy++) {
    final lat = minLat + (maxLat - minLat) * (iy / steps);
    for (var ix = 0; ix <= steps; ix++) {
      final lon = minLon + (maxLon - minLon) * (ix / steps);
      final (fx, fy) = latLonToTileFrac(lat, lon, zoom);
      final tx = fx.floor();
      final ty = fy.floor();
      final tile = tiles[(tx, ty)];
      if (tile == null) continue;
      final z = sampleTileElevation(tile, tx, ty, zoom, lat, lon);
      if (z != null) {
        samples.add([
          double.parse(lat.toStringAsFixed(6)),
          double.parse(lon.toStringAsFixed(6)),
          double.parse(z.toStringAsFixed(2)),
        ]);
      }
    }
  }
  return samples;
}
