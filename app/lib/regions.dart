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
import 'dart:typed_data';

import 'extracts.dart' show fetchStaticCell;
import 'overpass.dart' show RawTile, fetchTileRaw, RawSquares, fetchSquaresRaw;
import 'json_scan.dart';
import 'study_names.dart' show suggestRegionName;
import 'study_store.dart' show StudyBox;

String? _nameFrom(List<Map<String, dynamic>> ways) => suggestRegionName(ways);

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
  /// false while a download is in progress, or when its last run left cells
  /// that failed on every mirror — the Regions page offers Resume for these
  final bool complete;
  /// cells that failed on every mirror in the last download
  final int failed;
  /// a folder with cells but no manifest (downloaded before the manifest was
  /// written first): the intended extent is unknown, so it can be deleted or
  /// downloaded again, but not resumed
  final bool stub;
  /// S3/change H top-up (0/1, not bool — matches how `complete`/`failed`
  /// already model partial progress): 1 only once EVERY cell this region
  /// covers has had its squares top-up applied successfully. A region
  /// downloaded before squares existed, or one whose top-up is still
  /// running or partly failed, reads 0 — [topUpSquares] is what flips it.
  final int squares;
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
    this.complete = true,
    this.failed = 0,
    this.stub = false,
    this.squares = 0,
  });
  double get centreLat => (south + north) / 2;
  double get centreLon => (west + east) / 2;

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
        'complete': complete,
        'failed': failed,
        'squares': squares,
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
        complete: (m['complete'] as bool?) ?? true,
        failed: (m['failed'] as num?)?.toInt() ?? 0,
        squares: (m['squares'] as num?)?.toInt() ?? 0,
      );
}

String regionsDir(String docs) => '$docs/regions';

/// Every region folder, including ones whose download never finished. A
/// folder without a manifest (downloaded before the manifest was written
/// first) is listed as a stub with its extent inferred from the cells on disk,
/// so nothing that occupies space is invisible.
List<Region> listRegions(String docs) {
  final dir = Directory(regionsDir(docs));
  if (!dir.existsSync()) return [];
  final out = <Region>[];
  for (final d in dir.listSync().whereType<Directory>()) {
    final f = File('${d.path}/region.json');
    if (f.existsSync()) {
      try {
        out.add(Region.fromJson(
            jsonDecode(f.readAsStringSync()) as Map<String, dynamic>));
        continue;
      } catch (_) {}
    }
    final stub = _stubFromCells(d);
    if (stub != null) out.add(stub);
  }
  out.sort((a, b) => b.created.compareTo(a.created));
  return out;
}

/// Cell files actually on disk for a region — the honest count for the
/// Regions page. The manifest's `cells` is the intended count; cells with no
/// streets in them, like open water, are legitimately absent.
int cellFilesIn(String docs, String id) {
  final d = Directory('${regionsDir(docs)}/$id');
  if (!d.existsSync()) return 0;
  return d.listSync().where((e) => e.path.endsWith('.json.gz')).length;
}

Region? _stubFromCells(Directory d) {
  int? la0, la1, lo0, lo1;
  var bytes = 0, n = 0;
  String? newest;
  final cell = RegExp(r'^c(-?\d+)_(-?\d+)\.json\.gz$');
  for (final f in d.listSync().whereType<File>()) {
    final m = cell.firstMatch(f.uri.pathSegments.last);
    if (m == null) continue;
    // _cellName writes index * 5 (cellStep * 100); divide back to the index
    final la = int.parse(m.group(1)!) ~/ 5, lo = int.parse(m.group(2)!) ~/ 5;
    la0 = la0 == null ? la : math.min(la0, la);
    la1 = la1 == null ? la : math.max(la1, la);
    lo0 = lo0 == null ? lo : math.min(lo0, lo);
    lo1 = lo1 == null ? lo : math.max(lo1, lo);
    bytes += f.lengthSync();
    n++;
    final t = f.lastModifiedSync().toIso8601String();
    if (newest == null || t.compareTo(newest) > 0) newest = t;
  }
  if (n == 0) return null;
  final id = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
  return Region(
    id: id,
    name: id,
    south: la0! * cellStep,
    west: lo0! * cellStep,
    north: (la1! + 1) * cellStep,
    east: (lo1! + 1) * cellStep,
    created: newest ?? '',
    source: 'overpass',
    timestamp: 'unknown',
    cells: n,
    bytes: bytes,
    complete: false,
    stub: true,
  );
}

bool _safeRegionId(String id) =>
    id.isNotEmpty &&
    id.length <= 80 &&
    !id.startsWith('.') &&
    !id.contains('..') &&
    !id.contains('/') &&
    !id.contains(r'\') &&
    RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(id);

void deleteRegion(String docs, String id) {
  if (!_safeRegionId(id)) return;
  final d = Directory('${regionsDir(docs)}/$id');
  if (d.existsSync()) d.deleteSync(recursive: true);
}

/// The best downloaded region for a study, or null if none covers it.
Region? regionFor(String docs, double lat, double lon, double radiusM) {
  for (final r in listRegions(docs)) {
    if (r.complete && r.covers(lat, lon, radiusM)) return r;
  }
  return null;
}

String _cellName(int la, int lo) =>
    'c${(la * cellStep * 100).round()}_${(lo * cellStep * 100).round()}';

/// The region's cell files within [radiusM] of a point — the one to four a
/// name suggestion needs (P11). Only files on disk.
List<String> regionCellPaths(
    String docs, Region region, double lat, double lon, double radiusM) {
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final out = <String>[];
  for (var la = ((lat - dLat) / cellStep).floor(); la <= ((lat + dLat) / cellStep).floor(); la++) {
    for (var lo = ((lon - dLon) / cellStep).floor(); lo <= ((lon + dLon) / cellStep).floor(); lo++) {
      final p = '${regionsDir(docs)}/${region.id}/${_cellName(la, lo)}.json.gz';
      if (File(p).existsSync()) out.add(p);
    }
  }
  return out;
}

/// A cell file for (la, lo), from any downloaded region that has it on disk
/// — a study's map can overlap more than one region, and a cell's presence
/// is proof it was fetched successfully regardless of which region's folder
/// it landed in or whether that region's download later failed elsewhere.
File? _findCellFile(String docs, int la, int lo) {
  final dir = Directory(regionsDir(docs));
  if (!dir.existsSync()) return null;
  final name = '${_cellName(la, lo)}.json.gz';
  for (final d in dir.listSync().whereType<Directory>()) {
    final f = File('${d.path}/$name');
    if (f.existsSync()) return f;
  }
  return null;
}

/// True when some COMPLETE region's extent fully contains this cell — that
/// download reached it and, absent a file, found no streets (e.g. water).
/// An incomplete region proves nothing about a cell it did not finish.
bool _cellAttempted(List<Region> regions, int la, int lo) => regions.any((r) =>
    r.complete &&
    la * cellStep >= r.south - 1e-9 &&
    (la + 1) * cellStep <= r.north + 1e-9 &&
    lo * cellStep >= r.west - 1e-9 &&
    (lo + 1) * cellStep <= r.east + 1e-9);

List<List<int>> _cellRange(double lat, double lon, double radiusM) {
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final la0 = ((lat - dLat) / cellStep).floor();
  final la1 = ((lat + dLat) / cellStep).floor();
  final lo0 = ((lon - dLon) / cellStep).floor();
  final lo1 = ((lon + dLon) / cellStep).floor();
  final out = <List<int>>[];
  for (var la = la0; la <= la1; la++) {
    for (var lo = lo0; lo <= lo1; lo++) {
      out.add([la, lo]);
    }
  }
  return out;
}

/// Cells a study's fetch box needs but has neither on disk nor confirmed
/// empty — cheap (existence checks only, no decoding), for a live status
/// line that redraws on every crosshair move.
(int used, int missing) regionCellCoverage(
    String docs, double lat, double lon, double radiusM) {
  final regions = listRegions(docs);
  var used = 0, missing = 0;
  for (final c in _cellRange(lat, lon, radiusM)) {
    if (_findCellFile(docs, c[0], c[1]) != null) {
      used++;
    } else if (!_cellAttempted(regions, c[0], c[1])) {
      missing++;
    }
  }
  return (used, missing);
}

/// Nodes and ways assembled from downloaded region cells, plus the cell
/// indices ([la, lo] pairs) still needed from the network.
class RegionCells {
  final Map<int, Map<String, dynamic>> nodes;
  final Map<int, Map<String, dynamic>> ways;
  final List<List<int>> missing;
  final int used;
  final String timestamp;

  /// The square relations the cells carry (a region's "Update squares"
  /// top-up, or a gap cell fetched with them), by id. A walkable study needs
  /// them; before round 41 step 3b they were dropped here and never reached
  /// the engine (a build-40 bug).
  final Map<int, Map<String, dynamic>> relations;
  const RegionCells(
      this.nodes, this.ways, this.missing, this.used, this.timestamp,
      {this.relations = const {}});
}

/// A study's fetch box, read from whatever downloaded region cells already
/// cover it (P19) — a region covering only PART of the map used to be
/// ignored entirely and the whole map fetched again. What is missing (never
/// downloaded, not a confirmed-empty cell) is returned for the caller to
/// fetch — see [fetchMissingCells].
RegionCells regionCellsForBox(
    String docs, double lat, double lon, double radiusM) {
  final regions = listRegions(docs);
  final nodes = <int, Map<String, dynamic>>{};
  final ways = <int, Map<String, dynamic>>{};
  final relations = <int, Map<String, dynamic>>{};
  final missing = <List<int>>[];
  var used = 0;
  var timestamp = 'unknown';
  for (final c in _cellRange(lat, lon, radiusM)) {
    final la = c[0], lo = c[1];
    final f = _findCellFile(docs, la, lo);
    if (f == null) {
      if (!_cellAttempted(regions, la, lo)) missing.add(c);
      continue;
    }
    try {
      final v = jsonDecode(utf8.decode(gzip.decode(f.readAsBytesSync())))
          as Map<String, dynamic>;
      for (final n in (v['nodes'] as List)) {
        nodes[(n['id'] as num).toInt()] = n as Map<String, dynamic>;
      }
      for (final w in (v['ways'] as List)) {
        ways[(w['id'] as num).toInt()] = w as Map<String, dynamic>;
      }
      // de-duplicated by id: a square straddling two cells is in both
      for (final r in ((v['relations'] as List?) ?? const [])) {
        relations[(r['id'] as num).toInt()] = r as Map<String, dynamic>;
      }
      timestamp = (v['timestamp'] as String?) ?? timestamp;
      used++;
    } catch (_) {
      missing.add(c);
    }
  }
  return RegionCells(nodes, ways, missing, used, timestamp, relations: relations);
}

/// Signature of [fetchTileRaw] — overridable so tests can assemble a
/// mixed region/network extract without a real Overpass call.
typedef TileFetcher = Future<RawTile?> Function(
    double s, double w, double n, double e);

/// Fetches the cells [have] is missing, one 0.05-degree tile at a time, the
/// same way a region download does (P19). A fetched cell is saved into
/// whichever downloaded region's extent contains it, so the next study that
/// overlaps that gap finds it already there; a cell outside every region is
/// used but not saved. Returns the union with an empty `missing` — a mirror
/// that failed on every attempt just leaves that cell's streets absent, the
/// same as a real gap in OpenStreetMap.
Future<RegionCells> fetchMissingCells(
  String docs,
  RegionCells have, {
  TileFetcher fetchTile = fetchTileRaw,
  void Function(String)? onStatus,
}) async {
  if (have.missing.isEmpty) return have;
  final regions = listRegions(docs);
  final nodes = Map<int, Map<String, dynamic>>.from(have.nodes);
  final ways = Map<int, Map<String, dynamic>>.from(have.ways);
  final relations = Map<int, Map<String, dynamic>>.from(have.relations);
  final stillMissing = <List<int>>[];
  final tryPrebuilt = identical(fetchTile, fetchTileRaw);
  var timestamp = have.timestamp;
  for (var i = 0; i < have.missing.length; i++) {
    final la = have.missing[i][0], lo = have.missing[i][1];
    onStatus?.call('Using ${have.used} downloaded cells, fetching the rest '
        '(${i + 1}/${have.missing.length})…');
    final s = la * cellStep, w = lo * cellStep;
    final tile = (tryPrebuilt ? await fetchStaticCell(la, lo) : null) ??
        await fetchTile(s, w, s + cellStep, w + cellStep);
    if (tile == null) {
      stillMissing.add([la, lo]);
      continue;
    }
    for (final n in tile.nodes) {
      nodes[(n['id'] as num).toInt()] = n;
    }
    for (final wy in tile.ways) {
      ways[(wy['id'] as num).toInt()] = wy;
    }
    // the tile query asks for square relations too; keep them (step 3b)
    for (final r in tile.relations) {
      relations[(r['id'] as num).toInt()] = r;
    }
    timestamp = tile.timestamp;
    if (tile.ways.isEmpty) continue;
    for (final r in regions) {
      if (la * cellStep >= r.south - 1e-9 &&
          (la + 1) * cellStep <= r.north + 1e-9 &&
          lo * cellStep >= r.west - 1e-9 &&
          (lo + 1) * cellStep <= r.east + 1e-9) {
        final dir = Directory('${regionsDir(docs)}/${r.id}');
        if (dir.existsSync()) {
          final payload = jsonEncode({
            'source': 'overpass',
            'timestamp': tile.timestamp,
            'nodes': tile.nodes,
            'ways': tile.ways,
            if (tile.relations.isNotEmpty) 'relations': tile.relations,
          });
          File('${dir.path}/${_cellName(la, lo)}.json.gz')
              .writeAsBytesSync(gzip.encode(utf8.encode(payload)));
        }
        break;
      }
    }
  }
  return RegionCells(nodes, ways, stillMissing, have.used, timestamp,
      relations: relations);
}

/// P26: every cell of a region study's box that is on disk, in any
/// downloaded region's folder (a cell's presence is proof it was fetched).
/// A box cell with no file is a confirmed-empty cell of a complete region —
/// water, fields — or was never fetched; the caller only offers region
/// studies on complete regions, where it is the former.
List<File> regionBoxCellFiles(String docs, StudyBox box) {
  final la0 = (box.south / cellStep).round();
  final la1 = (box.north / cellStep).round() - 1;
  final lo0 = (box.west / cellStep).round();
  final lo1 = (box.east / cellStep).round() - 1;
  return [
    for (var la = la0; la <= la1; la++)
      for (var lo = lo0; lo <= lo1; lo++) ?_findCellFile(docs, la, lo),
  ];
}

/// What [writeRegionExtract] put in a region study's map.
typedef RegionExtractStats = ({int cells, int nodes, int ways, int relations});

/// P26: a region study's map — every node, way and square relation in the
/// region's cells, each once — written straight to [outPath].
///
/// Cells overlap at their edges (a street crossing a cell boundary is in
/// both), so everything is de-duplicated by id. Nothing is decoded: each
/// element's bytes are copied through as they are, found with the same
/// scanner the search index uses. Decoding the Paris region's 30 cells into
/// Dart objects instead would hold 1.3 million nodes at once, which a phone
/// cannot give. Unlike [cellsToExtractJson], the square relations the cells
/// carry (a region's squares top-up) are kept: a walkable study needs them.
///
/// Synchronous and heavy: run it on a background isolate.
RegionExtractStats writeRegionExtract(String docs, StudyBox box, String outPath,
    {required double pinLat, required double pinLon}) {
  final files = regionBoxCellFiles(docs, box);
  final tmpDir = Directory('$outPath.parts')..createSync(recursive: true);
  final sections = {
    for (final k in ['nodes', 'ways', 'relations'])
      k: File('${tmpDir.path}/$k').openSync(mode: FileMode.write),
  };
  final seen = {for (final k in sections.keys) k: <int>{}};
  final count = {for (final k in sections.keys) k: 0};
  var timestamp = '';
  try {
    for (final f in files) {
      final bytes = Uint8List.fromList(gzip.decode(f.readAsBytesSync()));
      final s = JsonScan(bytes);
      s.object((key) {
        final out = sections[key];
        if (out == null) {
          if (key == 'timestamp' && s.peek() == 0x22) {
            final t = s.str();
            if (t.compareTo(timestamp) > 0) timestamp = t;
          } else {
            s.skip();
          }
          return;
        }
        s.array(() {
          s.ws();
          final start = s.i;
          int? id;
          s.object((k) {
            if (k == 'id') {
              id = s.number().toInt();
            } else {
              s.skip();
            }
          });
          if (id == null || !seen[key]!.add(id!)) return;
          if (count[key]! > 0) out.writeByteSync(0x2C); // ','
          out.writeFromSync(bytes, start, s.i);
          count[key] = count[key]! + 1;
        });
      });
    }
    for (final o in sections.values) {
      o.closeSync();
    }
    final sink = File(outPath).openSync(mode: FileMode.write);
    try {
      sink.writeStringSync(
          '{"source":${jsonEncode('region cells (${files.length})')},'
          '"timestamp":${jsonEncode(timestamp.isEmpty ? 'unknown' : timestamp)},'
          '"pin_lat":${jsonEncode(pinLat)},"pin_lon":${jsonEncode(pinLon)},'
          '"fetch_radius_m":0');
      for (final k in ['nodes', 'ways', 'relations']) {
        sink.writeStringSync(',"$k":[');
        final part = File('${tmpDir.path}/$k').openSync();
        final buf = Uint8List(1 << 20);
        while (true) {
          final n = part.readIntoSync(buf);
          if (n <= 0) break;
          sink.writeFromSync(buf, 0, n);
        }
        part.closeSync();
        sink.writeStringSync(']');
      }
      sink.writeStringSync('}');
    } finally {
      sink.closeSync();
    }
  } finally {
    for (final o in sections.values) {
      try {
        o.closeSync();
      } catch (_) {}
    }
    tmpDir.deleteSync(recursive: true);
  }
  return (
    cells: files.length,
    nodes: count['nodes']!,
    ways: count['ways']!,
    relations: count['relations']!,
  );
}

/// The engine's extract JSON from assembled cells — same shape a fresh
/// Overpass fetch or the pre-build cells produce.
String cellsToExtractJson(
    RegionCells cells, double lat, double lon, double radiusM) {
  return jsonEncode({
    'source': 'region cells (${cells.used})',
    'timestamp': cells.timestamp,
    'pin_lat': lat,
    'pin_lon': lon,
    'fetch_radius_m': radiusM,
    'nodes': cells.nodes.values.toList(),
    'ways': cells.ways.values.toList(),
    // step 3b: the squares the cells carry reach the engine. Written only
    // when there are some, so a map without them is byte-for-byte what it
    // always was.
    if (cells.relations.isNotEmpty) 'relations': cells.relations.values.toList(),
  });
}

class RegionProgress {
  final int done, total;
  final String message;
  final int bytes;
  const RegionProgress(this.done, this.total, this.message, this.bytes);
}

/// A folder id for a new region: from its name, or from where it is when it
/// has none yet. Fixed at creation — renaming changes the manifest only, so
/// resuming and the studies inside never lose track of it.
String regionIdFor(String name, double lat, double lon) {
  var fromName = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').toLowerCase();
  fromName = fromName.replaceAll(RegExp(r'\.+'), '_').replaceAll(RegExp(r'^[_.-]+'), '');
  if (fromName.length > 64) fromName = fromName.substring(0, 64);
  if (fromName.replaceAll('_', '').isNotEmpty && _safeRegionId(fromName)) {
    return fromName;
  }
  return 'r_${lat.toStringAsFixed(2)}_${lon.toStringAsFixed(2)}';
}

/// Rename a region (P11): the manifest's name only; the folder id stays.
void renameRegion(String docs, String id, String name) {
  if (!_safeRegionId(id)) return;
  final f = File('${regionsDir(docs)}/$id/region.json');
  if (!f.existsSync() || name.trim().isEmpty) return;
  final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  m['name'] = name.trim();
  f.writeAsStringSync(jsonEncode(m));
}

/// Download a bbox once and store it as cells. Streams progress; each tile is
/// written as it arrives so an interrupted download keeps what it got and a
/// retry skips the cells already on disk.
///
/// [id] is the folder: pass the existing one to resume (a renamed region's
/// name no longer matches its folder). With [suggestName], a region started
/// without a name is named from the map once the first cells arrive — the
/// most common name on its trunk and primary roads — and [onNamed] hears it.
Future<Region> downloadRegion({
  required String docs,
  required String name,
  required double south,
  required double west,
  required double north,
  required double east,
  String? id,
  bool suggestName = false,
  void Function(String name)? onNamed,
  void Function(RegionProgress)? onProgress,
  bool Function()? shouldStop,
}) async {
  final folder = id ?? regionIdFor(name, (south + north) / 2, (west + east) / 2);
  final dir = Directory('${regionsDir(docs)}/$folder')..createSync(recursive: true);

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

  // The manifest is written FIRST, marked incomplete, so a download the app
  // did not survive still appears on the Regions page with its intended
  // extent and can be resumed — cells already on disk are skipped below.
  // Resuming keeps the original created date and the last known OSM vintage.
  final manifest = File('${dir.path}/region.json');
  Region? prev;
  if (manifest.existsSync()) {
    try {
      prev = Region.fromJson(
          jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {}
  }
  final created = prev?.created ?? DateTime.now().toIso8601String();
  Region stamp(
          {required bool isComplete,
          required int nFailed,
          required int nBytes,
          required String ts}) =>
      Region(
        id: folder,
        name: name,
        south: la0 * cellStep,
        west: lo0 * cellStep,
        north: (la1 + 1) * cellStep,
        east: (lo1 + 1) * cellStep,
        created: created,
        source: 'overpass',
        timestamp: ts,
        cells: cells.length,
        bytes: nBytes,
        complete: isComplete,
        failed: nFailed,
        squares: isComplete && (prev == null || prev.squares == 1) ? 1 : (prev?.squares ?? 0),
      );
  var timestamp = prev?.timestamp ?? 'unknown';
  manifest.writeAsStringSync(jsonEncode(
      stamp(isComplete: false, nFailed: 0, nBytes: 0, ts: timestamp).toJson()));

  var done = 0;
  var bytes = 0;
  var failed = 0;
  // ways from the first cells, for the suggested name
  final sample = <Map<String, dynamic>>[];
  var sampled = 0;
  for (var idx = 0; idx < cells.length; idx++) {
    if (shouldStop?.call() == true) {
      failed += cells.length - idx;
      break;
    }
    final c = cells[idx];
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
      // leave the cell absent and remember it: Resume fetches it again
      failed++;
      done++;
      continue;
    }
    timestamp = tile.timestamp;
    if (suggestName && sampled < 6 && tile.ways.isNotEmpty) {
      sample.addAll(tile.ways);
      if (++sampled == 6 || sampled == cells.length) {
        final n = _nameFrom(sample);
        if (n != null) {
          name = n;
          manifest.writeAsStringSync(jsonEncode(stamp(
                  isComplete: false, nFailed: 0, nBytes: bytes, ts: timestamp)
              .toJson()));
          onNamed?.call(n);
        }
        suggestName = false;
        sample.clear();
      }
    }
    if (tile.ways.isNotEmpty || tile.relations.isNotEmpty) {
      final payload = jsonEncode({
        'source': 'overpass',
        'timestamp': tile.timestamp,
        'nodes': tile.nodes,
        'ways': tile.ways,
        if (tile.relations.isNotEmpty) 'relations': tile.relations,
      });
      out.writeAsBytesSync(gzip.encode(utf8.encode(payload)));
      bytes += out.lengthSync();
    }
    done++;
    onProgress?.call(
        RegionProgress(done, cells.length, 'downloading map data', bytes));
  }

  if (suggestName && sample.isNotEmpty) {
    final n = _nameFrom(sample);
    if (n != null) {
      name = n;
      onNamed?.call(n);
    }
  }
  final region = stamp(
      isComplete: failed == 0, nFailed: failed, nBytes: bytes, ts: timestamp);
  manifest.writeAsStringSync(jsonEncode(region.toJson()));
  return region;
}

/// Signature of [fetchSquaresRaw] — overridable so tests can supply a
/// fixture without a real Overpass call.
typedef SquaresFetcher = Future<RawSquares?> Function(
    double s, double w, double n, double e);

/// S3/change H: top up an already-downloaded region's cells with squares
/// (plazas mapped as multipolygon relations) — the original download's
/// plain `way[highway]` query never asked Overpass for these. Only cells
/// that already hold street data are touched; an empty (water) cell has
/// nothing to top up. Existing ways/nodes are left as they were; a square's
/// own raw relation and member ways are appended, de-duplicated by id —
/// ring assembly happens only in the engine's own loader, never here or
/// anywhere else in Dart. The manifest's `squares` flag flips to 1 only
/// once EVERY touched cell's top-up succeeded, the same partial-progress
/// model `complete`/`failed` already use, so a half-finished top-up is
/// visible and can be resumed by calling this again.
Future<Region> topUpSquares(
  String docs,
  Region region, {
  SquaresFetcher fetchSquares = fetchSquaresRaw,
  void Function(RegionProgress)? onProgress,
}) async {
  final dir = Directory('${regionsDir(docs)}/${region.id}');
  final la0 = (region.south / cellStep).round();
  final la1 = (region.north / cellStep).round() - 1;
  final lo0 = (region.west / cellStep).round();
  final lo1 = (region.east / cellStep).round() - 1;
  final withFiles = <MapEntry<List<int>, File>>[];
  for (var la = la0; la <= la1; la++) {
    for (var lo = lo0; lo <= lo1; lo++) {
      final f = File('${dir.path}/${_cellName(la, lo)}.json.gz');
      if (f.existsSync()) withFiles.add(MapEntry([la, lo], f));
    }
  }

  var done = 0;
  var failed = 0;
  for (final entry in withFiles) {
    final la = entry.key[0], lo = entry.key[1];
    onProgress?.call(
        RegionProgress(done, withFiles.length, 'checking for squares', 0));
    final s = la * cellStep, w = lo * cellStep;
    final result = await fetchSquares(s, w, s + cellStep, w + cellStep);
    if (result == null) {
      failed++;
      done++;
      continue;
    }
    if (result.relations.isNotEmpty) {
      final cell = jsonDecode(utf8.decode(gzip.decode(entry.value.readAsBytesSync())))
          as Map<String, dynamic>;
      final ways = <int, Map<String, dynamic>>{
        for (final w in (cell['ways'] as List))
          (w['id'] as num).toInt(): w as Map<String, dynamic>,
      };
      final nodes = <int, Map<String, dynamic>>{
        for (final n in (cell['nodes'] as List))
          (n['id'] as num).toInt(): n as Map<String, dynamic>,
      };
      final relations = <int, Map<String, dynamic>>{
        for (final r in ((cell['relations'] as List?) ?? const []))
          (r['id'] as num).toInt(): r as Map<String, dynamic>,
      };
      for (final w in result.ways) {
        ways[(w['id'] as num).toInt()] = w;
      }
      for (final n in result.nodes) {
        nodes[(n['id'] as num).toInt()] = n;
      }
      for (final r in result.relations) {
        relations[(r['id'] as num).toInt()] = r;
      }
      cell['ways'] = ways.values.toList();
      cell['nodes'] = nodes.values.toList();
      cell['relations'] = relations.values.toList();
      entry.value.writeAsBytesSync(gzip.encode(utf8.encode(jsonEncode(cell))));
    }
    done++;
    onProgress?.call(
        RegionProgress(done, withFiles.length, 'checking for squares', 0));
  }

  final updated = Region(
    id: region.id,
    name: region.name,
    south: region.south,
    west: region.west,
    north: region.north,
    east: region.east,
    created: region.created,
    source: region.source,
    timestamp: region.timestamp,
    cells: region.cells,
    bytes: region.bytes,
    complete: region.complete,
    failed: region.failed,
    squares: failed == 0 ? 1 : 0,
  );
  File('${dir.path}/region.json').writeAsStringSync(jsonEncode(updated.toJson()));
  return updated;
}

/// Rough download size before committing, from the cell count and the
/// observed compressed size of dense Metro Manila cells (~200 KB each).
String estimateRegionSize(double south, double west, double north, double east) {
  final la = ((north - south) / cellStep).ceil();
  final lo = ((east - west) / cellStep).ceil();
  final cells = math.max(1, la * lo);
  final mb = cells * 0.2;
  return mb >= 1000
      ? '$cells cells, roughly ${(mb / 1000).toStringAsFixed(1)} GB'
      : '$cells cells, roughly ${mb.round()} MB';
}
