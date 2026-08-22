// Downloaded map regions (issue #25).
//
// Until now the app fetched per study, preferring pre-built cells that exist
// only for the Philippines. A region is downloaded ONCE for an area you
// choose anywhere in the world, stored locally in the same 0.05-degree cell
// format the pre-built extracts use, and every study whose map falls inside
// it then loads from disk — no network, no Overpass, no per-study wait.
//
// Cells rather than one big file on purpose: a 50 km region is far too large
// to hold in memory, but a 4 km study only needs the handful of cells it
// overlaps.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'overpass.dart' show fetchTileRaw;

const double cellStep = 0.05;

class Region {
  final String id; // folder name
  final String name;
  final double south, west, north, east;
  final String created;
  final String source;
  final String timestamp;
  final int cells;
  final int bytes;
  const Region({
    required this.id,
    required this.name,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
    required this.created,
    required this.source,
    required this.timestamp,
    required this.cells,
    required this.bytes,
  });

  bool contains(double lat, double lon) =>
      lat >= south && lat <= north && lon >= west && lon <= east;

  /// Does this region cover the whole square a study needs?
  bool covers(double lat, double lon, double radiusM) {
    final dLat = radiusM / 110600.0;
    final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
    return contains(lat - dLat, lon - dLon) && contains(lat + dLat, lon + dLon);
  }

  double get widthKm =>
      (east - west) * 111.32 * math.cos((north + south) / 2 * math.pi / 180);
  double get heightKm => (north - south) * 110.6;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'south': south,
        'west': west,
        'north': north,
        'east': east,
        'created': created,
        'source': source,
        'timestamp': timestamp,
        'cells': cells,
        'bytes': bytes,
      };

  static Region fromJson(Map<String, dynamic> m) => Region(
        id: m['id'] as String,
        name: m['name'] as String,
        south: (m['south'] as num).toDouble(),
        west: (m['west'] as num).toDouble(),
        north: (m['north'] as num).toDouble(),
        east: (m['east'] as num).toDouble(),
        created: (m['created'] ?? '') as String,
        source: (m['source'] ?? 'overpass') as String,
        timestamp: (m['timestamp'] ?? 'unknown') as String,
        cells: (m['cells'] as num?)?.toInt() ?? 0,
        bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      );
}

String regionsDir(String docs) => '$docs/regions';

List<Region> listRegions(String docs) {
  final dir = Directory(regionsDir(docs));
  if (!dir.existsSync()) return [];
  final out = <Region>[];
  for (final d in dir.listSync().whereType<Directory>()) {
    final f = File('${d.path}/region.json');
    if (!f.existsSync()) continue;
    try {
      out.add(Region.fromJson(
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>));
    } catch (_) {}
  }
  out.sort((a, b) => b.created.compareTo(a.created));
  return out;
}

void deleteRegion(String docs, String id) {
  final d = Directory('${regionsDir(docs)}/$id');
  if (d.existsSync()) d.deleteSync(recursive: true);
}

/// The best downloaded region for a study, or null if none covers it.
Region? regionFor(String docs, double lat, double lon, double radiusM) {
  for (final r in listRegions(docs)) {
    if (r.covers(lat, lon, radiusM)) return r;
  }
  return null;
}

String _cellName(int la, int lo) =>
    'c${(la * cellStep * 100).round()}_${(lo * cellStep * 100).round()}';

/// Assemble a study extract from a downloaded region — the local equivalent
/// of fetchStaticExtract, and the same output shape the engine expects.
String? extractFromRegion({
  required String docs,
  required Region region,
  required double lat,
  required double lon,
  required double radiusM,
  void Function(String)? onStatus,
}) {
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final la0 = ((lat - dLat) / cellStep).floor();
  final la1 = ((lat + dLat) / cellStep).floor();
  final lo0 = ((lon - dLon) / cellStep).floor();
  final lo1 = ((lon + dLon) / cellStep).floor();
  final nodes = <int, Map<String, dynamic>>{};
  final ways = <int, Map<String, dynamic>>{};
  var used = 0;
  for (var la = la0; la <= la1; la++) {
    for (var lo = lo0; lo <= lo1; lo++) {
      final f = File('${regionsDir(docs)}/${region.id}/${_cellName(la, lo)}.json.gz');
      if (!f.existsSync()) continue; // genuinely empty cell
      try {
        final v = jsonDecode(utf8.decode(gzip.decode(f.readAsBytesSync())))
            as Map<String, dynamic>;
        for (final n in (v['nodes'] as List)) {
          nodes[(n['id'] as num).toInt()] = n as Map<String, dynamic>;
        }
        for (final w in (v['ways'] as List)) {
          ways[(w['id'] as num).toInt()] = w as Map<String, dynamic>;
        }
        used++;
      } catch (_) {}
    }
  }
  if (ways.isEmpty) return null;
  onStatus?.call('Using downloaded region "${region.name}" ($used cells)');
  return jsonEncode({
    'source': 'region:${region.name} (${region.source})',
    'timestamp': region.timestamp,
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': radiusM,
    'nodes': nodes.values.toList(),
    'ways': ways.values.toList(),
  });
}

class RegionProgress {
  final int done, total;
  final String message;
  final int bytes;
  const RegionProgress(this.done, this.total, this.message, this.bytes);
}

/// Download a bbox once and store it as cells. Streams progress; each tile is
/// written as it arrives so an interrupted download keeps what it got and a
/// retry skips the cells already on disk.
Future<Region> downloadRegion({
  required String docs,
  required String name,
  required double south,
  required double west,
  required double north,
  required double east,
  void Function(RegionProgress)? onProgress,
}) async {
  final id = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').toLowerCase();
  final dir = Directory('${regionsDir(docs)}/$id')..createSync(recursive: true);

  final la0 = (south / cellStep).floor();
  final la1 = (north / cellStep).floor();
  final lo0 = (west / cellStep).floor();
  final lo1 = (east / cellStep).floor();
  final cells = <List<int>>[];
  for (var la = la0; la <= la1; la++) {
    for (var lo = lo0; lo <= lo1; lo++) {
      cells.add([la, lo]);
    }
  }

  var done = 0;
  var bytes = 0;
  var timestamp = 'unknown';
  for (final c in cells) {
    final name0 = _cellName(c[0], c[1]);
    final out = File('${dir.path}/$name0.json.gz');
    if (out.existsSync()) {
      done++;
      bytes += out.lengthSync();
      onProgress?.call(RegionProgress(
          done, cells.length, 'already downloaded', bytes));
      continue;
    }
    final s = c[0] * cellStep, w = c[1] * cellStep;
    final n = s + cellStep, e = w + cellStep;
    onProgress?.call(
        RegionProgress(done, cells.length, 'downloading map data', bytes));
    final tile = await fetchTileRaw(s, w, n, e);
    if (tile == null) {
      // leave the cell absent: retrying the region will pick it up
      done++;
      continue;
    }
    timestamp = tile.timestamp;
    if (tile.ways.isNotEmpty) {
      final payload = jsonEncode({
        'source': 'overpass',
        'timestamp': tile.timestamp,
        'nodes': tile.nodes,
        'ways': tile.ways,
      });
      out.writeAsBytesSync(gzip.encode(utf8.encode(payload)));
      bytes += out.lengthSync();
    }
    done++;
    onProgress?.call(
        RegionProgress(done, cells.length, 'downloading map data', bytes));
  }

  final region = Region(
    id: id,
    name: name,
    south: la0 * cellStep,
    west: lo0 * cellStep,
    north: (la1 + 1) * cellStep,
    east: (lo1 + 1) * cellStep,
    created: DateTime.now().toIso8601String(),
    source: 'overpass',
    timestamp: timestamp,
    cells: cells.length,
    bytes: bytes,
  );
  File('${dir.path}/region.json').writeAsStringSync(jsonEncode(region.toJson()));
  return region;
}

/// Rough download size before committing, from the cell count and the
/// observed compressed size of dense Metro Manila cells (~200 KB each).
String estimateRegionSize(double south, double west, double north, double east) {
  final la = ((north - south) / cellStep).ceil();
  final lo = ((east - west) / cellStep).ceil();
  final cells = math.max(1, la * lo);
  final mb = cells * 0.2;
  return mb >= 1000
      ? '${cells} cells, roughly ${(mb / 1000).toStringAsFixed(1)} GB'
      : '${cells} cells, roughly ${mb.round()} MB';
}
