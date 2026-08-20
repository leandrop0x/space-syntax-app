// OSM acquisition (spec §S2), built for unreliable public Overpass servers:
// the fetch area is split into small bbox tiles requested sequentially with
// pauses ("sipping"), rotating across mirrors with backoff on failure.
// Small requests succeed where one giant radius query gets 504'd.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

const _endpoints = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
];

class _Tile {
  final double s, w, n, e;
  _Tile(this.s, this.w, this.n, this.e);
}

Future<String> fetchExtract({
  required double lat,
  required double lon,
  required double radiusM,
  void Function(String)? onStatus,
}) async {
  // bbox covering the circle, split into ~2.5 km tiles (superset is fine —
  // the engine clips; more data never distorts, missing data does)
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final nSplit = math.max(1, (radiusM / 2500.0).ceil());
  final tiles = <_Tile>[];
  for (var i = 0; i < nSplit; i++) {
    for (var j = 0; j < nSplit; j++) {
      tiles.add(_Tile(
        lat - dLat + 2 * dLat * i / nSplit,
        lon - dLon + 2 * dLon * j / nSplit,
        lat - dLat + 2 * dLat * (i + 1) / nSplit,
        lon - dLon + 2 * dLon * (j + 1) / nSplit,
      ));
    }
  }

  final nodes = <int, Map<String, dynamic>>{};
  final ways = <int, Map<String, dynamic>>{};
  String timestamp = 'unknown';
  var endpointIdx = 0;

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  try {
    for (var t = 0; t < tiles.length; t++) {
      final tile = tiles[t];
      final query =
          '[out:json][timeout:90][bbox:${tile.s},${tile.w},${tile.n},${tile.e}];way[highway];(._;>;);out body;';
      var fetched = false;
      Object? lastErr;
      for (var attempt = 0; attempt < _endpoints.length * 2 && !fetched; attempt++) {
        final ep = _endpoints[endpointIdx % _endpoints.length];
        onStatus?.call(
            'Fetching network ${t + 1}/${tiles.length}${attempt > 0 ? ' (retry ${attempt})' : ''}…');
        try {
          final req = await client.postUrl(Uri.parse(ep));
          req.headers.contentType =
              ContentType('application', 'x-www-form-urlencoded');
          req.headers.set('User-Agent', 'SpaceSyntaxApp/1.0 (research tool)');
          req.write('data=${Uri.encodeQueryComponent(query)}');
          final resp = await req.close();
          if (resp.statusCode != 200) {
            throw HttpException('status ${resp.statusCode}', uri: Uri.parse(ep));
          }
          final body = await resp.transform(utf8.decoder).join();
          final v = jsonDecode(body) as Map<String, dynamic>;
          timestamp = (v['osm3s']?['timestamp_osm_base'] ?? timestamp).toString();
          for (final el in (v['elements'] as List)) {
            final m = el as Map<String, dynamic>;
            final id = m['id'] as int;
            switch (m['type']) {
              case 'node':
                nodes[id] = {'id': id, 'lat': m['lat'], 'lon': m['lon']};
              case 'way':
                ways[id] = {
                  'id': id,
                  'nodes': m['nodes'],
                  'tags': (m['tags'] as Map<String, dynamic>?) ?? {},
                };
            }
          }
          fetched = true;
          // the sip: a polite pause between successful tile requests
          if (t < tiles.length - 1) {
            await Future<void>.delayed(const Duration(milliseconds: 1200));
          }
        } catch (e) {
          lastErr = e;
          endpointIdx++; // rotate mirror
          // backoff grows with consecutive failures on this tile
          await Future<void>.delayed(Duration(seconds: 2 + 2 * (attempt ~/ _endpoints.length)));
        }
      }
      if (!fetched) {
        throw Exception(
            'Tile ${t + 1}/${tiles.length} failed on all mirrors: $lastErr');
      }
    }
  } finally {
    client.close();
  }

  return jsonEncode({
    'source': 'overpass (tiled x${tiles.length})',
    'timestamp': timestamp,
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': radiusM,
    'nodes': nodes.values.toList(),
    'ways': ways.values.toList(),
  });
}
