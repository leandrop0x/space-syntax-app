// Static pre-built network extracts (issue #5): 0.05-degree cells published
// on GitHub Releases, downloaded in parallel and merged. Seconds instead of
// minutes, no Overpass dependency. Returns null when the area is uncovered
// or the host is unreachable — caller falls back to Overpass sipping.
//
// Build 52 (L1.2): a small coverage file (`coverage.json` on the `extracts`
// release: the covered regions and the name of every cell that exists) is
// read first, and kept on the device for a week. With it:
//   - a study whose download area is not wholly inside a covered region goes
//     straight to Overpass, with no GitHub requests at all. Before, a pin in
//     Tokyo or London asked GitHub for every cell (dozens of 404s) first;
//     and a study straddling a coverage edge took the covered half from
//     GitHub and silently treated the rest as empty ground;
//   - inside coverage, only cells that exist are asked for; the rest are
//     empty ground (sea, lake), exactly what their 404 used to mean.
// Without it (never published, offline, unreadable) everything works as
// before: every cell is probed.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'overpass.dart' show RawTile;
import 'paths.dart';

const _repo = 'https://github.com/leandrop0x/ss-extracts/releases/download';
const _step = 0.05;

/// Where the coverage file is published.
const coverageUrl = '$_repo/extracts/coverage.json';

/// What the pre-built cells cover: whole regions, and the cells that exist
/// inside them.
class ExtractCoverage {
  /// Each region as cell indexes: rows `la0 <= la < la1`, columns
  /// `lo0 <= lo < lo1` (a cell's index is its south-west corner / 0.05).
  final List<({int la0, int lo0, int la1, int lo1})> regions;
  final Set<String> cells;
  final String generated;
  const ExtractCoverage(this.regions, this.cells, this.generated);

  /// Null if [body] is not a coverage file this build understands.
  static ExtractCoverage? parse(String body) {
    try {
      final v = jsonDecode(body);
      if (v is! Map || v['version'] != 1) return null;
      if ((v['step_deg'] as num?)?.toDouble() != _step) return null;
      final regions = <({int la0, int lo0, int la1, int lo1})>[];
      for (final r in (v['regions'] as List?) ?? const []) {
        final b = (r as Map)['bounds'] as List; // [s, w, n, e]
        int i(Object x) => ((x as num).toDouble() / _step).round();
        regions.add((la0: i(b[0]), lo0: i(b[1]), la1: i(b[2]), lo1: i(b[3])));
      }
      final cells = {for (final c in (v['cells'] as List?) ?? const []) '$c'};
      if (regions.isEmpty || cells.isEmpty) return null;
      return ExtractCoverage(regions, cells, '${v['generated'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  /// Whether cell (la, lo) lies wholly inside a covered region, so its
  /// pre-built file (or its absence) is the whole truth about it.
  bool inRegion(int la, int lo) => regions.any(
      (r) => la >= r.la0 && la < r.la1 && lo >= r.lo0 && lo < r.lo1);
}

/// A cell's published name, e.g. `c1455_12100`.
String cellName(int la, int lo) =>
    'c${(la * _step * 100).round()}_${(lo * _step * 100).round()}';

/// The cells a download of [radiusM] around a pin touches, as indexes.
List<({int la, int lo})> cellsAround(double lat, double lon, double radiusM) {
  final dLat = radiusM / 110600.0;
  final dLon = radiusM / (111320.0 * math.cos(lat * math.pi / 180.0));
  final la0 = ((lat - dLat) / _step).floor();
  final la1 = ((lat + dLat) / _step).floor();
  final lo0 = ((lon - dLon) / _step).floor();
  final lo1 = ((lon + dLon) / _step).floor();
  return [
    for (var la = la0; la <= la1; la++)
      for (var lo = lo0; lo <= lo1; lo++) (la: la, lo: lo),
  ];
}

/// Which of [cells] to ask GitHub for. Null: not wholly covered, go to
/// Overpass. With no coverage file, every cell (the old behaviour).
List<({int la, int lo})>? planStaticCells(
    List<({int la, int lo})> cells, ExtractCoverage? cov) {
  if (cov == null) return cells;
  if (!cells.every((c) => cov.inRegion(c.la, c.lo))) return null;
  final want = [
    for (final c in cells)
      if (cov.cells.contains(cellName(c.la, c.lo))) c,
  ];
  return want.isEmpty ? null : want;
}

/// Tests set this to supply coverage (or none) without the network.
@visibleForTesting
Future<ExtractCoverage?> Function()? debugCoverageLoader;

ExtractCoverage? _memo;
DateTime? _memoAt;

/// The coverage file: from memory (an hour), the device copy (a week), or
/// GitHub; a stale device copy beats none. Null when nothing can be read.
Future<ExtractCoverage?> loadCoverage() async {
  final dbg = debugCoverageLoader;
  if (dbg != null) return dbg();
  final now = DateTime.now();
  if (_memo != null && now.difference(_memoAt!) < const Duration(hours: 1)) {
    return _memo;
  }
  File? file;
  try {
    file = File('$appDocs/extract_coverage.json');
  } catch (_) {
    file = null; // paths not set up (a test, a tool)
  }
  ExtractCoverage? stale;
  if (file != null && file.existsSync()) {
    try {
      stale = ExtractCoverage.parse(file.readAsStringSync());
      if (stale != null &&
          now.difference(file.lastModifiedSync()) < const Duration(days: 7)) {
        _memo = stale;
        _memoAt = now;
        return stale;
      }
    } catch (_) {}
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.getUrl(Uri.parse(coverageUrl)).timeout(const Duration(seconds: 6));
    final resp = await req.close().timeout(const Duration(seconds: 10));
    if (resp.statusCode == 200) {
      final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      final cov = ExtractCoverage.parse(body);
      if (cov != null) {
        try {
          file?.writeAsStringSync(body);
        } catch (_) {}
        _memo = cov;
        _memoAt = now;
        return cov;
      }
    } else {
      await resp.drain<void>();
    }
  } catch (_) {
    // offline or unreachable: fall through
  } finally {
    client.close(force: true);
  }
  if (stale != null) {
    _memo = stale;
    _memoAt = now;
  }
  return stale;
}

@visibleForTesting
void debugResetCoverage() {
  _memo = null;
  _memoAt = null;
}

/// Fetch a single 0.05-degree pre-built cell when available on GitHub Releases,
/// so a study that spills slightly outside a downloaded Map Region can fill
/// missing cells in seconds before falling back to Overpass.
Future<RawTile?> fetchStaticCell(int la, int lo) async {
  final latHundredths = (la * _step * 100).round();
  final lonHundredths = (lo * _step * 100).round();
  final name = 'c${latHundredths}_$lonHundredths';
  // a cell the coverage file does not list has no file: skip the 404
  final cov = await loadCoverage();
  if (cov != null && !cov.cells.contains(name)) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req =
        await client.getUrl(Uri.parse('${_baseFor(latHundredths)}/$name.json.gz'));
    final resp = await req.close().timeout(const Duration(seconds: 25));
    if (resp.statusCode != 200) {
      await resp.drain<void>();
      return null;
    }
    final bytes = <int>[];
    await for (final c in resp.timeout(const Duration(seconds: 25))) {
      bytes.addAll(c);
      if (bytes.length > 64 * 1024 * 1024) return null;
    }
    final v =
        jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;
    final nodes = ((v['nodes'] as List?) ?? const [])
        .map((n) => n as Map<String, dynamic>)
        .toList();
    final ways = ((v['ways'] as List?) ?? const [])
        .map((w) => w as Map<String, dynamic>)
        .toList();
    final relations = ((v['relations'] as List?) ?? const [])
        .map((r) => r as Map<String, dynamic>)
        .toList();
    return RawTile(
      nodes,
      ways,
      relations,
      (v['timestamp'] ?? 'unknown').toString(),
    );
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Which release holds a given cell.
///
/// A GitHub release caps at 1000 assets and Philippine coverage alone is 1,027
/// cells, so cells are sharded into 5-degree latitude bands. The band is
/// derived from the cell's own coordinate rather than looked up, so finding the
/// right release costs no extra requests and the scheme keeps working as
/// coverage grows.
String _baseFor(int latHundredths) {
  final band = (latHundredths / 500).floor() * 5;
  return '$_repo/extracts-b$band';
}

Future<String?> fetchStaticExtract({
  required double lat,
  required double lon,
  required double radiusM,
  void Function(String)? onStatus,
}) async {
  final plan = planStaticCells(cellsAround(lat, lon, radiusM), await loadCoverage());
  if (plan == null) return null; // outside pre-built coverage: Overpass
  // name plus the latitude that decides which release the cell lives in
  final names = <({String name, int lat})>[
    for (final c in plan)
      (name: cellName(c.la, c.lo), lat: (c.la * _step * 100).round()),
  ];
  onStatus?.call('Downloading pre-built network (${names.length} cells)…');

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final nodes = <int, Map<String, dynamic>>{};
  final ways = <int, Map<String, dynamic>>{};
  final relations = <int, Map<String, dynamic>>{};
  String timestamp = 'unknown';
  String source = 'static-extracts';
  var done = 0;
  var nonEmpty = 0;
  try {
    Future<bool> one(({String name, int lat}) cell) async {
      try {
        final req = await client
            .getUrl(Uri.parse('${_baseFor(cell.lat)}/${cell.name}.json.gz'));
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode == 404) {
          // No file for this cell = genuinely empty area (sea, lake, out of
          // coverage edge). Not an error — skip it.
          await resp.drain<void>();
          done++;
          return true;
        }
        if (resp.statusCode != 200) return false;
        final bytes = <int>[];
        await for (final c in resp.timeout(const Duration(seconds: 30))) {
          bytes.addAll(c);
          if (bytes.length > 64 * 1024 * 1024) return false;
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
        for (final r in ((v['relations'] as List?) ?? const [])) {
          relations[(r['id'] as num).toInt()] = r as Map<String, dynamic>;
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
    if (relations.isNotEmpty) 'relations': relations.values.toList(),
  });
}
