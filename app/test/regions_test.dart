// The Regions page must show everything that occupies space: finished
// downloads, interrupted ones, and folders from before the manifest was
// written first. And a study must never quietly draw from a half region.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/overpass.dart' show RawSquares;
import 'package:foreground/regions.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('regions_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Region region(String id, {bool complete = true}) => Region(
        id: id,
        name: id,
        south: 14.50,
        west: 121.00,
        north: 14.60,
        east: 121.10,
        created: '2026-09-18T12:00:00',
        source: 'overpass',
        timestamp: '2026-09-17T00:00:00Z',
        cells: 4,
        bytes: 1000,
        complete: complete,
      );

  void write(Region r) {
    final d = Directory('$docs/regions/${r.id}')..createSync(recursive: true);
    File('${d.path}/region.json').writeAsStringSync(jsonEncode(r.toJson()));
  }

  test('lists finished, interrupted and manifest-less regions alike', () {
    write(region('done'));
    write(region('halfway', complete: false));
    // a folder the old code left behind: cells, no manifest — London's case
    final legacy = Directory('$docs/regions/london')..createSync(recursive: true);
    for (final name in ['c5140_-20', 'c5140_-25', 'c5140_-30']) {
      File('${legacy.path}/$name.json.gz').writeAsBytesSync(gzip.encode(utf8.encode('{}')));
    }

    final all = listRegions(docs);
    expect(all.map((r) => r.id).toSet(), {'done', 'halfway', 'london'});

    final done = all.firstWhere((r) => r.id == 'done');
    expect(done.complete, isTrue);
    expect(done.stub, isFalse);

    final halfway = all.firstWhere((r) => r.id == 'halfway');
    expect(halfway.complete, isFalse);
    expect(halfway.stub, isFalse, reason: 'has a manifest, so it can be resumed');

    final london = all.firstWhere((r) => r.id == 'london');
    expect(london.stub, isTrue);
    expect(london.complete, isFalse);
    expect(london.cells, 3);
    // extent inferred from the cell names: index 1028 = 51.40 N, -6..-4 = -0.30..-0.15 E
    expect(london.south, closeTo(51.40, 1e-9));
    expect(london.north, closeTo(51.45, 1e-9));
    expect(london.west, closeTo(-0.30, 1e-9));
    expect(london.east, closeTo(-0.15, 1e-9));
    expect(cellFilesIn(docs, 'london'), 3);
  });

  test('a study never draws from an incomplete region', () {
    write(region('halfway', complete: false));
    expect(regionFor(docs, 14.55, 121.05, 500), isNull);
    write(region('done'));
    expect(regionFor(docs, 14.55, 121.05, 500)?.id, 'done');
  });

  test('manifests round-trip the new fields and default them for old ones', () {
    final r = region('x', complete: false);
    final back = Region.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
    expect(back.complete, isFalse);
    expect(back.failed, 0);
    final old = Region.fromJson({
      'id': 'old', 'name': 'old', 'south': 0, 'west': 0, 'north': 1, 'east': 1,
    });
    expect(old.complete, isTrue, reason: 'a manifest from before the field means a finished download');
    expect(old.centreLat, 0.5);
    expect(old.squares, 0, reason: 'a manifest from before squares existed has none yet');
  });

  group('topUpSquares (S3/change H)', () {
    // One cell, one street, in a region small enough to be exactly this
    // single cell (south/west/north/east are multiples of cellStep).
    const cellLa = 290, cellLo = 2420;
    final south = cellLa * cellStep, west = cellLo * cellStep;

    Region oneCellRegion({int squares = 0}) => Region(
          id: 'onecell',
          name: 'One Cell',
          south: south,
          west: west,
          north: south + cellStep,
          east: west + cellStep,
          created: '2026-09-18T00:00:00',
          source: 'overpass',
          timestamp: '2026-09-01T00:00:00Z',
          cells: 1,
          bytes: 10,
          complete: true,
          squares: squares,
        );

    Map<String, dynamic> streetOnlyCell() => {
          'source': 'overpass',
          'timestamp': '2026-09-01T00:00:00Z',
          'nodes': [
            {'id': 1, 'lat': south + 0.001, 'lon': west + 0.001},
            {'id': 2, 'lat': south + 0.002, 'lon': west + 0.002},
          ],
          'ways': [
            {'id': 100, 'nodes': [1, 2], 'tags': {'highway': 'residential'}},
          ],
        };

    void writeManifest(Region r) {
      final d = Directory('$docs/regions/${r.id}')..createSync(recursive: true);
      File('${d.path}/region.json').writeAsStringSync(jsonEncode(r.toJson()));
    }

    File cellFile(String regionId) => File(
        '$docs/regions/$regionId/${_testCellName(cellLa, cellLo)}.json.gz');

    void writeCell(String regionId, Map<String, dynamic> content) {
      final d = Directory('$docs/regions/$regionId')..createSync(recursive: true);
      cellFile(regionId).writeAsBytesSync(
          gzip.encode(utf8.encode(jsonEncode(content))));
    }

    test('adds a square without disturbing the cell\'s existing streets, and flips squares 0 -> 1', () async {
      final region = oneCellRegion();
      writeManifest(region);
      writeCell('onecell', streetOnlyCell());
      final before = jsonDecode(utf8.decode(gzip.decode(cellFile('onecell').readAsBytesSync())))
          as Map<String, dynamic>;

      final updated = await topUpSquares(docs, region,
          fetchSquares: (s, w, n, e) async => const RawSquares(
                [
                  {'id': 9001, 'lat': 0.0, 'lon': 0.0},
                  {'id': 9002, 'lat': 0.0, 'lon': 0.0},
                ],
                [
                  {'id': 9100, 'nodes': [9001, 9002], 'tags': {'highway': 'pedestrian', 'area': 'yes'}},
                ],
                [
                  {'id': 500, 'tags': {'type': 'multipolygon', 'highway': 'pedestrian'}, 'members': [
                    {'type': 'way', 'ref': 9100, 'role': 'outer'},
                  ]},
                ],
              ));

      expect(updated.squares, 1, reason: 'the only cell touched succeeded');
      final after = jsonDecode(utf8.decode(gzip.decode(cellFile('onecell').readAsBytesSync())))
          as Map<String, dynamic>;
      // the original street survives byte-identical (Map/List use identity
      // `==` in Dart, so re-encoding both sides through JSON makes the
      // comparison a true structural one)
      expect(jsonEncode((after['ways'] as List).firstWhere((w) => w['id'] == 100)),
          jsonEncode(before['ways'][0]));
      expect((after['nodes'] as List).map(jsonEncode).toSet(),
          containsAll((before['nodes'] as List).map(jsonEncode)));
      // the square's own relation and member way are now present too
      final relations = after['relations'] as List;
      expect(relations.length, 1);
      expect(relations[0]['id'], 500);
      expect((after['ways'] as List).any((w) => w['id'] == 9100), isTrue);

      final manifest = Region.fromJson(jsonDecode(
          File('$docs/regions/onecell/region.json').readAsStringSync()) as Map<String, dynamic>);
      expect(manifest.squares, 1);
    });

    test('a cell top-up failure leaves squares at 0, resumable', () async {
      final region = oneCellRegion();
      writeManifest(region);
      writeCell('onecell', streetOnlyCell());

      final updated = await topUpSquares(docs, region,
          fetchSquares: (s, w, n, e) async => null);

      expect(updated.squares, 0, reason: 'the one cell failed on every mirror');
      // the street data must still be untouched
      final after = jsonDecode(utf8.decode(gzip.decode(cellFile('onecell').readAsBytesSync())))
          as Map<String, dynamic>;
      expect((after['ways'] as List).length, 1);
    });

    test('an empty (water) cell with no file on disk is skipped, not fetched', () async {
      final region = oneCellRegion();
      writeManifest(region); // no cell file written: nothing to top up
      var calls = 0;
      final updated = await topUpSquares(docs, region, fetchSquares: (s, w, n, e) async {
        calls++;
        return const RawSquares([], [], []);
      });
      expect(calls, 0);
      expect(updated.squares, 1, reason: 'nothing to touch means nothing can fail');
    });
  });
}

String _testCellName(int la, int lo) =>
    'c${(la * cellStep * 100).round()}_${(lo * cellStep * 100).round()}';
