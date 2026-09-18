// The Regions page must show everything that occupies space: finished
// downloads, interrupted ones, and folders from before the manifest was
// written first. And a study must never quietly draw from a half region.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
  });
}
