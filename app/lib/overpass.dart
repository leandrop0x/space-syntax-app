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
  // S3/change H: relations carried through raw and de-duplicated by id
  // (adjacent tiles can both touch the same square) — never assembled into
  // a ring here or anywhere else in Dart; only the engine's own loader
  // (`ss_core::squares::assemble_relations`) ever does that.
  final relations = <int, Map<String, dynamic>>{};
  String timestamp = 'unknown';
  var endpointIdx = 0;

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  try {
    for (var t = 0; t < tiles.length; t++) {
      final tile = tiles[t];
      final query = '[out:json][timeout:90][bbox:${tile.s},${tile.w},${tile.n},${tile.e}];'
          '(way[highway];relation[highway=pedestrian][type=multipolygon];);'
          '(._;>;);out body;';
      var fetched = false;
      Object? lastErr;
      for (var attempt = 0; attempt < _endpoints.length * 2 && !fetched; attempt++) {
        final ep = _endpoints[endpointIdx % _endpoints.length];
        onStatus?.call(
            'Fetching network ${t + 1}/${tiles.length}${attempt > 0 ? ' (retry $attempt)' : ''}…');
        try {
          final req = await client.postUrl(Uri.parse(ep));
          req.headers.contentType =
              ContentType('application', 'x-www-form-urlencoded');
          req.headers.set('User-Agent', 'SpaceSyntaxApp/1.0 (research tool)');
          req.write('data=${Uri.encodeQueryComponent(query)}');
          final resp = await req.close().timeout(const Duration(seconds: 120));
          if (resp.statusCode != 200) {
            throw HttpException('status ${resp.statusCode}', uri: Uri.parse(ep));
          }
          final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 120));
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
              case 'relation':
                relations[id] = {
                  'id': id,
                  'tags': (m['tags'] as Map<String, dynamic>?) ?? {},
                  'members': ((m['members'] as List?) ?? const [])
                      .map((mm) => {
                            'type': (mm as Map<String, dynamic>)['type'],
                            'ref': mm['ref'],
                            'role': mm['role'] ?? '',
                          })
                      .toList(),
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

  // A fetch that finds nothing is almost never a data gap — it is a pin in
  // the sea or a coordinate typo (a dropped minus sign puts Chicago in a
  // Chinese desert). Say so, instead of handing the engine an empty network.
  if (ways.isEmpty) {
    throw Exception(
        'No streets found at this pin. Check the coordinates — west '
        'longitudes and south latitudes are negative (Chicago is about '
        '41.88, -87.63).');
  }

  return jsonEncode({
    'source': 'overpass (tiled x${tiles.length})',
    'timestamp': timestamp,
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': radiusM,
    'nodes': nodes.values.toList(),
    'ways': ways.values.toList(),
    'relations': relations.values.toList(),
  });
}

/// One bbox tile, fetched with the same mirror rotation and backoff as the
/// per-study path. Used to build downloaded regions (issue #25), where each
/// tile is stored as its own cell so an interrupted download keeps what it
/// already has. Returns null when every mirror refused this tile.
class RawTile {
  final List<Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> ways;
  final List<Map<String, dynamic>> relations;
  final String timestamp;
  const RawTile(this.nodes, this.ways, this.relations, this.timestamp);
}

/// Read timeouts (audit M6): the connection timeout never covered a mirror
/// that accepts the request and then stalls — that hung a region download
/// at cell 3 with no error on 2026-09-18. Overpass's own limit is 90 s, so
/// 120 s means "the server has given up too"; the catch below rotates on.
Future<RawTile?> fetchTileRaw(double s, double w, double n, double e) async {
  final query = '[out:json][timeout:90][bbox:$s,$w,$n,$e];'
      '(way[highway];relation[highway=pedestrian][type=multipolygon];);'
      '(._;>;);out body;';
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  try {
    for (var attempt = 0; attempt < _endpoints.length * 2; attempt++) {
      final ep = _endpoints[attempt % _endpoints.length];
      try {
        final req = await client.postUrl(Uri.parse(ep));
        req.headers.contentType =
            ContentType('application', 'x-www-form-urlencoded');
        req.headers.set('User-Agent', 'SpaceSyntaxApp/1.0 (research tool)');
        req.write('data=${Uri.encodeQueryComponent(query)}');
        final resp = await req.close().timeout(const Duration(seconds: 120));
        if (resp.statusCode != 200) {
          throw HttpException('status ${resp.statusCode}', uri: Uri.parse(ep));
        }
        final v = jsonDecode(await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 120)))
            as Map<String, dynamic>;
        final nodes = <Map<String, dynamic>>[];
        final ways = <Map<String, dynamic>>[];
        final relations = <Map<String, dynamic>>[];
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
            case 'relation':
              relations.add({
                'id': m['id'],
                'tags': (m['tags'] as Map<String, dynamic>?) ?? {},
                'members': ((m['members'] as List?) ?? const [])
                    .map((mm) => {
                          'type': (mm as Map<String, dynamic>)['type'],
                          'ref': mm['ref'],
                          'role': mm['role'] ?? '',
                        })
                    .toList(),
              });
          }
        }
        // the sip: pause between successful requests, public servers are shared
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        return RawTile(nodes, ways, relations,
            (v['osm3s']?['timestamp_osm_base'] ?? 'unknown').toString());
      } catch (_) {
        await Future<void>.delayed(
            Duration(seconds: 2 + 2 * (attempt ~/ _endpoints.length)));
      }
    }
  } finally {
    client.close();
  }
  return null;
}

/// S3/change H top-up: relations only, for a cell an earlier download
/// fetched before squares existed. `(._;>;)` on a relation set recurses to
/// its own member ways and their nodes regardless of the members' own
/// tags (a plaza's boundary way is often untagged), so this alone is
/// enough to fill in what a plain `way[highway]` fetch would have missed.
/// Carried through raw and unassembled, same as every other Overpass call
/// in this file.
class RawSquares {
  final List<Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> ways;
  final List<Map<String, dynamic>> relations;
  const RawSquares(this.nodes, this.ways, this.relations);
}

Future<RawSquares?> fetchSquaresRaw(double s, double w, double n, double e) async {
  final query = '[out:json][timeout:90][bbox:$s,$w,$n,$e];'
      'relation[highway=pedestrian][type=multipolygon];(._;>;);out body;';
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
  try {
    for (var attempt = 0; attempt < _endpoints.length * 2; attempt++) {
      final ep = _endpoints[attempt % _endpoints.length];
      try {
        final req = await client.postUrl(Uri.parse(ep));
        req.headers.contentType =
            ContentType('application', 'x-www-form-urlencoded');
        req.headers.set('User-Agent', 'SpaceSyntaxApp/1.0 (research tool)');
        req.write('data=${Uri.encodeQueryComponent(query)}');
        final resp = await req.close().timeout(const Duration(seconds: 120));
        if (resp.statusCode != 200) {
          throw HttpException('status ${resp.statusCode}', uri: Uri.parse(ep));
        }
        final v = jsonDecode(await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 120)))
            as Map<String, dynamic>;
        final nodes = <Map<String, dynamic>>[];
        final ways = <Map<String, dynamic>>[];
        final relations = <Map<String, dynamic>>[];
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
            case 'relation':
              relations.add({
                'id': m['id'],
                'tags': (m['tags'] as Map<String, dynamic>?) ?? {},
                'members': ((m['members'] as List?) ?? const [])
                    .map((mm) => {
                          'type': (mm as Map<String, dynamic>)['type'],
                          'ref': mm['ref'],
                          'role': mm['role'] ?? '',
                        })
                    .toList(),
              });
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        return RawSquares(nodes, ways, relations);
      } catch (_) {
        await Future<void>.delayed(
            Duration(seconds: 2 + 2 * (attempt ~/ _endpoints.length)));
      }
    }
  } finally {
    client.close();
  }
  return null;
}
