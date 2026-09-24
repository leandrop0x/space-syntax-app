// P19: a study whose map only partly overlaps a downloaded region must read
// what the region already has and fetch only the gap — not refetch the
// whole map, which is what the London R10k run was doing (24x22 km region,
// 40 km map, 64 tiles every time). See docs/punchlist.md P19.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/overpass.dart' show RawTile;
import 'package:foreground/regions.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('region_cells_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  // The fetch box for (lat: 14.50, lon: 121.00, radius: 3000) is exactly
  // the 2x2 cells below, by the same arithmetic regionCellsForBox uses.
  const lat = 14.50, lon = 121.00, radiusM = 3000.0;
  const cellLa0 = 289, cellLa1 = 290, cellLoLocal = 2419, cellLoRemote = 2420;

  // One deterministic way per cell, keyed by its own (la, lo) so a cell read
  // from disk and the same cell fetched fresh are byte-identical — that
  // identity is what the equivalence test below checks.
  Map<String, dynamic> cellContent(int la, int lo) {
    final wayId = la * 100000 + lo;
    return <String, dynamic>{
      'nodes': <Map<String, dynamic>>[
        <String, dynamic>{'id': wayId * 10, 'lat': lat, 'lon': lon}
      ],
      'ways': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': wayId,
          'nodes': [wayId * 10],
          'tags': {'highway': 'residential'}
        }
      ],
    };
  }

  RawTile tileFor(double s, double w) {
    final la = (s / cellStep).round(), lo = (w / cellStep).round();
    final c = cellContent(la, lo);
    return RawTile(
      c['nodes'] as List<Map<String, dynamic>>,
      c['ways'] as List<Map<String, dynamic>>,
      const [],
      '2026-09-01T00:00:00Z',
    );
  }

  Region halfRegion() => Region(
        id: 'half',
        name: 'Half Region',
        south: cellLa0 * cellStep,
        west: cellLoLocal * cellStep,
        north: (cellLa1 + 1) * cellStep,
        east: (cellLoLocal + 1) * cellStep,
        created: '2026-09-18T00:00:00',
        source: 'overpass',
        timestamp: '2026-09-01T00:00:00Z',
        cells: 2,
        bytes: 10,
        complete: true,
      );

  void writeManifest(Region r) {
    final d = Directory('$docs/regions/${r.id}')..createSync(recursive: true);
    File('${d.path}/region.json').writeAsStringSync(jsonEncode(r.toJson()));
  }

  void writeCell(String regionId, int la, int lo) {
    final d = Directory('$docs/regions/$regionId')..createSync(recursive: true);
    final name =
        'c${(la * cellStep * 100).round()}_${(lo * cellStep * 100).round()}.json.gz';
    final payload = jsonEncode({
      'source': 'overpass',
      'timestamp': '2026-09-01T00:00:00Z',
      ...cellContent(la, lo),
    });
    File('${d.path}/$name').writeAsBytesSync(gzip.encode(utf8.encode(payload)));
  }

  test('reads the region half and reports the other half missing', () {
    writeManifest(halfRegion());
    writeCell('half', cellLa0, cellLoLocal);
    writeCell('half', cellLa1, cellLoLocal);

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.used, 2, reason: 'the two cells the region actually holds');
    expect(
      have.missing.map((c) => '${c[0]},${c[1]}').toSet(),
      {'$cellLa0,$cellLoRemote', '$cellLa1,$cellLoRemote'},
    );
  });

  test(
      'assembles the same extract from region-cells-plus-fetch as a full '
      'fetch of the same four cells', () async {
    writeManifest(halfRegion());
    writeCell('half', cellLa0, cellLoLocal);
    writeCell('half', cellLa1, cellLoLocal);

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    final assembled = await fetchMissingCells(docs, have,
        fetchTile: (s, w, n, e) async => tileFor(s, w));

    // Reference: fetch all four cells from the network directly, ignoring
    // the region entirely — the same generator, so identical content is
    // exactly what "read from a region instead of fetching" should mean.
    final refNodes = <int, Map<String, dynamic>>{};
    final refWays = <int, Map<String, dynamic>>{};
    for (final c in [
      [cellLa0, cellLoLocal],
      [cellLa1, cellLoLocal],
      [cellLa0, cellLoRemote],
      [cellLa1, cellLoRemote],
    ]) {
      final t = tileFor(c[0] * cellStep, c[1] * cellStep);
      for (final n in t.nodes) {
        refNodes[n['id'] as int] = n;
      }
      for (final w in t.ways) {
        refWays[w['id'] as int] = w;
      }
    }

    expect(assembled.missing, isEmpty);
    expect(assembled.ways.keys.toSet(), refWays.keys.toSet());
    expect(assembled.nodes.keys.toSet(), refNodes.keys.toSet());
    for (final id in refWays.keys) {
      expect(assembled.ways[id], refWays[id]);
    }
  });

  test('a confirmed-empty cell inside a complete region is not "missing"',
      () {
    // Neither region cell is written to disk — both were legitimately
    // empty (open water), which downloadRegion also leaves absent.
    writeManifest(halfRegion());

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.used, 0);
    // only the two cells OUTSIDE the complete region are really missing
    expect(have.missing.length, 2);
  });

  test('an incomplete region proves nothing about its unfetched cells', () {
    final r = halfRegion();
    writeManifest(Region(
      id: r.id,
      name: r.name,
      south: r.south,
      west: r.west,
      north: r.north,
      east: r.east,
      created: r.created,
      source: r.source,
      timestamp: r.timestamp,
      cells: r.cells,
      bytes: r.bytes,
      complete: false,
    ));

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.used, 0);
    expect(have.missing.length, 4,
        reason: 'an incomplete region never confirms an empty cell');
  });

  test('a fetched cell is saved back into the region that contains it',
      () async {
    writeManifest(halfRegion());
    writeCell('half', cellLa0, cellLoLocal);
    writeCell('half', cellLa1, cellLoLocal);

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.missing.length, 2);
    await fetchMissingCells(docs, have,
        fetchTile: (s, w, n, e) async => tileFor(s, w));

    // The two missing cells are OUTSIDE "half"'s bbox, so nothing should
    // have been written for them — a second read still calls them missing.
    final have2 = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have2.used, 2);
    expect(have2.missing.length, 2,
        reason: 'cells outside every region are used but not saved');
  });

  test('a fetched cell inside a region IS saved for next time', () async {
    // A region that covers all four cells this time, but starts with none
    // downloaded — like a fresh download interrupted before any cell wrote.
    final r = Region(
      id: 'whole',
      name: 'Whole Region',
      south: cellLa0 * cellStep,
      west: cellLoLocal * cellStep,
      north: (cellLa1 + 1) * cellStep,
      east: (cellLoRemote + 1) * cellStep,
      created: '2026-09-18T00:00:00',
      source: 'overpass',
      timestamp: '2026-09-01T00:00:00Z',
      cells: 4,
      bytes: 0,
      complete: false, // nothing confirmed yet — every cell must be fetched
    );
    writeManifest(r);

    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.missing.length, 4);
    await fetchMissingCells(docs, have,
        fetchTile: (s, w, n, e) async => tileFor(s, w));

    // A second read, with no fetcher at all, must now find all four on
    // disk — the fetch above saved them into "whole".
    expect(cellFilesIn(docs, 'whole'), 4);
  });

  // ---- round 41 step 3b: squares reach a walkable pin study ----------------

  const squareRelation = <String, dynamic>{
    'type': 'relation',
    'id': 9001,
    'members': [
      {'type': 'way', 'ref': 1, 'role': 'outer'},
    ],
    'tags': {'type': 'multipolygon', 'highway': 'pedestrian', 'name': 'Plaza'},
  };

  void writeCellWithSquare(String regionId, int la, int lo) {
    final d = Directory('$docs/regions/$regionId')..createSync(recursive: true);
    final name =
        'c${(la * cellStep * 100).round()}_${(lo * cellStep * 100).round()}.json.gz';
    final payload = jsonEncode({
      'source': 'overpass',
      'timestamp': '2026-09-01T00:00:00Z',
      ...cellContent(la, lo),
      'relations': [squareRelation],
    });
    File('${d.path}/$name').writeAsBytesSync(gzip.encode(utf8.encode(payload)));
  }

  test('a cell\'s square relations reach the study map, once by id', () {
    writeManifest(halfRegion());
    // the same square in two cells, as a square straddling their edge is
    writeCellWithSquare('half', cellLa0, cellLoLocal);
    writeCellWithSquare('half', cellLa1, cellLoLocal);
    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.relations.keys, [9001]);
    final v = jsonDecode(cellsToExtractJson(have, lat, lon, radiusM))
        as Map<String, dynamic>;
    expect(v['relations'], [squareRelation]);
  });

  test('a map without squares is written exactly as before', () {
    writeManifest(halfRegion());
    writeCell('half', cellLa0, cellLoLocal);
    final have = regionCellsForBox(docs, lat, lon, radiusM);
    expect(have.relations, isEmpty);
    final v = jsonDecode(cellsToExtractJson(have, lat, lon, radiusM))
        as Map<String, dynamic>;
    expect(v.keys.toList(),
        ['source', 'timestamp', 'pin_lat', 'pin_lon', 'fetch_radius_m', 'nodes', 'ways'],
        reason: 'no relations key when there are none: the same bytes as build 40');
  });

  test('a fetched gap cell keeps the squares the tile brought', () async {
    writeManifest(halfRegion());
    writeCell('half', cellLa0, cellLoLocal);
    writeCell('half', cellLa1, cellLoLocal);
    final have = regionCellsForBox(docs, lat, lon, radiusM);
    final all = await fetchMissingCells(docs, have, fetchTile: (s, w, n, e) async {
      final t = tileFor(s, w);
      return RawTile(t.nodes, t.ways, const [squareRelation], t.timestamp);
    });
    expect(all.relations.keys, [9001]);
    final v = jsonDecode(cellsToExtractJson(all, lat, lon, radiusM))
        as Map<String, dynamic>;
    expect((v['relations'] as List).single['id'], 9001);
  });
}
