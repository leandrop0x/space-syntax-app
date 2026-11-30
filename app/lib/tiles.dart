// Raster tile provider for the satellite underlay. Pure Dart (dart:io +
// dart:ui): async HTTP fetch, memory LRU + disk cache, repaint notification.
// Source is pluggable; default is Esri World Imagery (free with attribution;
// keep the required credit line visible whenever imagery is shown).

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

class TileSource {
  final String name;
  final String attribution;
  final String Function(int z, int x, int y) url;
  final int maxZoom;
  const TileSource(this.name, this.attribution, this.url, this.maxZoom);
}

final esriWorldImagery = TileSource(
  'Esri World Imagery',
  'Imagery: Esri, Maxar, Earthstar Geographics',
  (z, x, y) =>
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/$z/$y/$x',
  19,
);

class TileProvider extends ChangeNotifier {
  final TileSource source;
  final Directory cacheDir;
  final _mem = <String, ui.Image>{};
  final _pending = <String>{};
  final _failed = <String>{};
  static const _memCap = 120;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  bool _disposed = false;

  TileProvider(this.source, this.cacheDir) {
    cacheDir.createSync(recursive: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close(force: true);
    _mem.clear();
    super.dispose();
  }

  String _key(int z, int x, int y) => '$z-$x-$y';

  /// Returns the tile if available; otherwise starts an async fetch and
  /// returns null (a notify fires when it lands).
  ui.Image? tile(int z, int x, int y) {
    final k = _key(z, x, y);
    final img = _mem.remove(k);
    if (img != null) {
      _mem[k] = img; // LRU refresh
      return img;
    }
    if (!_pending.contains(k) && !_failed.contains(k)) {
      _pending.add(k);
      _load(z, x, y, k);
    }
    return null;
  }

  Future<void> _load(int z, int x, int y, String k) async {
    try {
      final f = File('${cacheDir.path}/$k.jpg');
      Uint8List bytes;
      if (f.existsSync()) {
        bytes = await f.readAsBytes();
      } else {
        final req = await _client.getUrl(Uri.parse(source.url(z, x, y)));
        final resp = await req.close();
        if (resp.statusCode != 200) {
          throw HttpException('tile ${resp.statusCode}');
        }
        final chunks = <int>[];
        await for (final c in resp) {
          chunks.addAll(c);
        }
        bytes = Uint8List.fromList(chunks);
        f.writeAsBytes(bytes); // fire and forget
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (_disposed) return;
      _mem[k] = frame.image;
      while (_mem.length > _memCap) {
        _mem.remove(_mem.keys.first);
      }
      notifyListeners();
    } catch (_) {
      _failed.add(k); // do not retry-storm; cleared on provider recreation
    } finally {
      _pending.remove(k);
    }
  }
}

/// Fill in any tiles the atlas needs but the screen never happened to fetch,
/// so an exported map always covers its whole frame (owner request
/// 2026-08-22). Tiles land in the same cache the viewer uses, so this also
/// warms the screen. Missing tiles are simply skipped when offline - the
/// atlas then draws what it has rather than failing.
Future<int> ensureTilesForArea({
  required TileSource source,
  required Directory cacheDir,
  required double minMx,
  required double minMy,
  required double maxMx,
  required double maxMy,
  required int zoom,
  void Function(int done, int total)? onProgress,
}) async {
  const mercHalf = 20037508.342789244;
  cacheDir.createSync(recursive: true);
  final t = 2 * mercHalf / (1 << zoom);
  final n = 1 << zoom;
  final tx0 = ((minMx + mercHalf) / t).floor();
  final tx1 = ((maxMx + mercHalf) / t).floor();
  final ty0 = ((mercHalf - maxMy) / t).floor();
  final ty1 = ((mercHalf - minMy) / t).floor();
  final wanted = <List<int>>[];
  for (var x = tx0; x <= tx1; x++) {
    for (var y = ty0; y <= ty1; y++) {
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      if (File('${cacheDir.path}/$zoom-$x-$y.jpg').existsSync()) continue;
      wanted.add([x, y]);
    }
  }
  if (wanted.isEmpty) return 0;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  var got = 0;
  try {
    // modest parallelism: this is a courtesy request to a free tile service
    for (var i = 0; i < wanted.length; i += 4) {
      final chunk = wanted.sublist(i, math.min(i + 4, wanted.length));
      await Future.wait(chunk.map((c) async {
        try {
          final req = await client.getUrl(Uri.parse(source.url(zoom, c[0], c[1])));
          req.headers.set('User-Agent', 'SpaceSyntaxApp/1.0 (research tool)');
          final resp = await req.close();
          if (resp.statusCode != 200) {
            await resp.drain<void>();
            return;
          }
          final bytes = <int>[];
          await for (final b in resp) {
            bytes.addAll(b);
          }
          File('${cacheDir.path}/$zoom-${c[0]}-${c[1]}.jpg')
              .writeAsBytesSync(bytes);
          got++;
        } catch (_) {}
      }));
      onProgress?.call(math.min(i + 4, wanted.length), wanted.length);
    }
  } finally {
    client.close();
  }
  return got;
}
