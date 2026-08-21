// Static pre-built network extracts (issue #5): 0.05-degree cells published
// on GitHub Releases, downloaded in parallel and merged. Seconds instead of
// minutes, no Overpass dependency. Returns null when the area is uncovered
// or the host is unreachable — caller falls back to Overpass sipping.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

const _base =
    'https://github.com/leandrop0x/ss-extracts/releases/download/extracts';
const _step = 0.05;

Future<String?> fetchStaticExtract({
  required double lat,
  required double lon,
  required double radiusM,
  void Function(String)? onStatus,
}) async {
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final la0 = ((lat - dLat) / _step).floor();
  final la1 = ((lat + dLat) / _step).floor();
  final lo0 = ((lon - dLon) / _step).floor();
  final lo1 = ((lon + dLon) / _step).floor();
  final names = <String>[
    for (var la = la0; la <= la1; la++)
      for (var lo = lo0; lo <= lo1; lo++)
        'c${(la * _step * 100).round()}_${(lo * _step * 100).round()}',
  ];
  onStatus?.call('Downloading pre-built network (${names.length} cells)…');

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final nodes = <int, Map<String, dynamic>>{};
  final ways = <int, Map<String, dynamic>>{};
  String timestamp = 'unknown';
  String source = 'static-extracts';
  var done = 0;
  var nonEmpty = 0;
  try {
    Future<bool> one(String name) async {
      try {
        final req = await client.getUrl(Uri.parse('$_base/$name.json.gz'));
        final resp = await req.close();
        if (resp.statusCode == 404) {
          // No file for this cell = genuinely empty area (sea, lake, out of
          // coverage edge). Not an error — skip it.
          await resp.drain<void>();
          done++;
          return true;
        }
        if (resp.statusCode != 200) return false;
        final bytes = <int>[];
        await for (final c in resp) {
          bytes.addAll(c);
        }
        final v = jsonDecode(utf8.decode(gzip.decode(bytes)))
            as Map<String, dynamic>;
        timestamp = (v['timestamp'] ?? timestamp).toString();
        source = 'static:${v['source'] ?? '?'}';
        for (final n in (v['nodes'] as List)) {
          nodes[(n['id'] as num).toInt()] = n as Map<String, dynamic>;
        }
        for (final w in (v['ways'] as List)) {
          ways[(w['id'] as num).toInt()] = w as Map<String, dynamic>;
        }
        nonEmpty++;
        done++;
        onStatus?.call('Downloading pre-built network ($done/${names.length})…');
        return true;
      } catch (_) {
        return false;
      }
    }

    // parallel in chunks of 4
    for (var i = 0; i < names.length; i += 4) {
      final chunk = names.sublist(i, math.min(i + 4, names.length));
      final ok = await Future.wait(chunk.map(one));
      if (ok.contains(false)) return null; // uncovered / unreachable
    }
  } finally {
    client.close();
  }
  // All-empty means we are fully outside coverage -> let Overpass handle it.
  if (nonEmpty == 0 || ways.isEmpty) return null;
  return jsonEncode({
    'source': source,
    'timestamp': timestamp,
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': radiusM,
    'nodes': nodes.values.toList(),
    'ways': ways.values.toList(),
  });
}
