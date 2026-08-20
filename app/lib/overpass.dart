// OSM acquisition (spec §S2) in Dart: fetch highway ways around the pin from
// Overpass and shape them into the engine's Extract JSON.

import 'dart:convert';
import 'dart:io';

const _endpoints = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
];

Future<String> fetchExtract({
  required double lat,
  required double lon,
  required double radiusM,
  void Function(String)? onStatus,
}) async {
  final query =
      '[out:json][timeout:300];way(around:${radiusM.round()},$lat,$lon)[highway];(._;>;);out body;';
  Object? lastErr;
  for (final ep in _endpoints) {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        onStatus?.call('Fetching OpenStreetMap network…');
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
        final req = await client.postUrl(Uri.parse(ep));
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
        req.write('data=${Uri.encodeQueryComponent(query)}');
        final resp = await req.close();
        if (resp.statusCode != 200) {
          throw HttpException('status ${resp.statusCode}', uri: Uri.parse(ep));
        }
        final body = await resp.transform(utf8.decoder).join();
        client.close();
        final v = jsonDecode(body) as Map<String, dynamic>;
        final nodes = <Map<String, dynamic>>[];
        final ways = <Map<String, dynamic>>[];
        for (final el in (v['elements'] as List)) {
          final m = el as Map<String, dynamic>;
          switch (m['type']) {
            case 'node':
              nodes.add({'id': m['id'], 'lat': m['lat'], 'lon': m['lon']});
            case 'way':
              ways.add({
                'id': m['id'],
                'nodes': m['nodes'],
                'tags': (m['tags'] as Map<String, dynamic>?) ?? {},
              });
          }
        }
        return jsonEncode({
          'source': ep,
          'timestamp': (v['osm3s']?['timestamp_osm_base'] ?? 'unknown').toString(),
          'pin_lat': lat,
          'pin_lon': lon,
          'fetch_radius_m': radiusM,
          'nodes': nodes,
          'ways': ways,
        });
      } catch (e) {
        lastErr = e;
        onStatus?.call('Overpass busy, retrying…');
        await Future<void>.delayed(const Duration(seconds: 8));
      }
    }
  }
  throw Exception('All Overpass endpoints failed: $lastErr');
}
