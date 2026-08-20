// Raster tile provider for the satellite underlay. Pure Dart (dart:io +
// dart:ui): async HTTP fetch, memory LRU + disk cache, repaint notification.
// Source is pluggable; default is Esri World Imagery (free with attribution;
// keep the required credit line visible whenever imagery is shown).

import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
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
  final _mem = LinkedHashMap<String, ui.Image>();
  final _pending = <String>{};
  final _failed = <String>{};
  static const _memCap = 120;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 12);

  TileProvider(this.source, this.cacheDir) {
    cacheDir.createSync(recursive: true);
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
