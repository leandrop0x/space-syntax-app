// P24: search for a street, a square or a place. The local index (names from
// the maps on the device) is tested against a real cell — a 250 m cut of
// London's c5150_-15 around Trafalgar Square, OSM data (c) OpenStreetMap
// contributors, ODbL — and against hand-made maps for the cases a real cell
// may not hold. The search field is tested with Apple's channel present,
// missing, and on a platform that has none.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/apple_search.dart';
import 'package:foreground/osm_search.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/place_index.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/screens/place_search_field.dart';

const _fixture = 'test/fixtures/cell_trafalgar.json.gz';

Uint8List _cell() =>
    Uint8List.fromList(gzip.decode(File(_fixture).readAsBytesSync()));

Uint8List _json(Object v) => Uint8List.fromList(utf8.encode(jsonEncode(v)));

/// A small hand-made map in the cells' own shape.
Map<String, dynamic> _map() => {
  'source': 'test',
  'timestamp': 'x',
  'nodes': [
    for (var i = 1; i <= 9; i++)
      {'id': i, 'lat': 14.5 + i / 1000, 'lon': 121.0 + i / 1000},
  ],
  'ways': [
    {
      'id': 10,
      'nodes': [1, 2, 3],
      'tags': {'highway': 'primary', 'name': 'Ayala Avenue'},
    },
    {
      'id': 11,
      'nodes': [3, 4],
      'tags': {'highway': 'residential'}, // unnamed: never indexed
    },
    {
      'id': 12,
      'nodes': [4, 5, 6, 7, 4],
      'tags': {'highway': 'pedestrian', 'name': 'Plaza Miranda'},
    },
    {
      'id': 13,
      'nodes': [7, 8],
      // an escaped name, as jsonEncode writes a quote
      'tags': {'highway': 'footway', 'name': 'Calle "Real" de l’Église'},
    },
    {
      'id': 14,
      'nodes': [8, 9],
      'tags': {'highway': 'footway'},
    },
  ],
  'relations': [
    {
      'type': 'relation',
      'id': 20,
      'members': [
        {'type': 'way', 'ref': 14, 'role': 'outer'},
      ],
      'tags': {
        'type': 'multipolygon',
        'highway': 'pedestrian',
        'name': 'Plaza Roma',
      },
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('the scanner', () {
    test('finds Trafalgar Square in a real cell, on the square', () {
      final raw = scanMapBytes(_cell());
      final hits = raw.where((p) => p.name == 'Trafalgar Square').toList();
      expect(hits, isNotEmpty);
      for (final p in hits) {
        // every piece lies within 250 m of the square's centre
        expect((p.lat - 51.5080).abs(), lessThan(0.0025));
        expect((p.lon + 0.1281).abs(), lessThan(0.004));
      }
    });

    test('keeps exactly the named ways, and nothing else', () {
      final v = jsonDecode(utf8.decode(_cell())) as Map<String, dynamic>;
      final named = [
        for (final w in v['ways'] as List)
          if (((w['tags'] as Map?)?['name'] as String? ?? '').trim().isNotEmpty)
            w,
      ];
      expect(scanMapBytes(_cell()).length, named.length);
    });

    test('names, kinds, the middle node, relations and escapes', () {
      final raw = scanMapBytes(_json(_map()));
      final by = {for (final p in raw) p.name: p};
      expect(by.keys.toSet(), {
        'Ayala Avenue',
        'Plaza Miranda',
        'Calle "Real" de l’Église',
        'Plaza Roma',
      });
      expect(by['Ayala Avenue']!.kind, 'street');
      expect(by['Ayala Avenue']!.lat, closeTo(14.502, 1e-9)); // node 2 of 1-2-3
      expect(by['Plaza Miranda']!.kind, 'square'); // closed pedestrian way
      expect(by['Plaza Roma']!.kind, 'square'); // multipolygon relation
      expect(by['Plaza Roma']!.lat, closeTo(14.509, 1e-9)); // its way's middle
    });

    test('the key order of the file does not matter', () {
      final m = _map();
      final reordered = {
        'relations': m['relations'],
        'ways': m['ways'],
        'nodes': m['nodes'],
      };
      expect(scanMapBytes(_json(reordered)).length, 4);
    });
  });

  group('places and ranking', () {
    PlaceIndex index(List<RawPlace> raw) => PlaceIndex(clusterPlaces(raw, 'r'));

    test('pieces of one street merge; the same name far away stays two', () {
      final places = clusterPlaces([
        (name: 'Main Street', kind: 'street', lat: 14.500, lon: 121.000),
        (name: 'main street', kind: 'street', lat: 14.502, lon: 121.000),
        (name: 'Main Street', kind: 'street', lat: 14.600, lon: 121.000),
      ], 'r');
      final main = places.where((p) => p.name.toLowerCase() == 'main street');
      expect(main.length, 2);
      expect(main.map((p) => p.parts).toList()..sort(), [1, 2]);
    });

    test('Trafalgar Square is one place, and an exact match ranks first', () {
      final idx = index(scanMapBytes(_cell()));
      expect(idx.entries.where((e) => e.name == 'Trafalgar Square').length, 1);
      final hits = idx.search('trafalgar square');
      expect(hits.first.name, 'Trafalgar Square');
      // and a name that merely starts with what is typed comes after it
      final st = idx.search('strand');
      expect(st.first.name, 'Strand');
    });

    test('exact, then prefix, then word prefix, then contains', () {
      final idx = index([
        (name: 'Mall Road', kind: 'street', lat: 1, lon: 1),
        (name: 'The Mall', kind: 'street', lat: 1, lon: 1.1),
        (name: 'Pall Mall', kind: 'street', lat: 1, lon: 1.2),
        (name: 'Smallwood Lane', kind: 'street', lat: 1, lon: 1.3),
        (name: 'Mall', kind: 'street', lat: 1, lon: 1.4),
      ]);
      expect(idx.search('mall').map((e) => e.name).toList(), [
        'Mall',
        'Mall Road',
        'The Mall',
        'Pall Mall',
        'Smallwood Lane',
      ]);
    });

    test('accents and punctuation fold; one letter finds nothing', () {
      final idx = index([
        (name: "Rue de l'Église", kind: 'street', lat: 48, lon: 2),
      ]);
      expect(idx.search('rue de l eglise'), hasLength(1));
      expect(idx.search('ÉGLISE'), hasLength(1));
      expect(idx.search('r'), isEmpty);
    });

    test('among equals, nearer the map first', () {
      final idx = index([
        (name: 'Abbey Road', kind: 'street', lat: 51.53, lon: -0.18),
        (name: 'Abbey Road', kind: 'street', lat: 51.41, lon: -0.19),
      ]);
      final hits = idx.search('abbey road', nearLat: 51.41, nearLon: -0.19);
      expect(hits.first.lat, 51.41);
    });
  });

  group('the index on disk', () {
    late Directory docs;
    setUp(() => docs = Directory.systemTemp.createTempSync('place_index'));
    tearDown(() => docs.deleteSync(recursive: true));

    void region() {
      final dir = Directory('${docs.path}/regions/london')
        ..createSync(recursive: true);
      File('${dir.path}/region.json').writeAsStringSync(
        jsonEncode(
          Region(
            id: 'london',
            name: 'London',
            south: 51.50,
            west: -0.15,
            north: 51.55,
            east: -0.10,
            created: '2026-01-01T00:00:00',
            source: 'overpass',
            timestamp: 'x',
            cells: 1,
            bytes: 1,
            complete: true,
          ).toJson(),
        ),
      );
      File(_fixture).copySync('${dir.path}/c5150_-15.json.gz');
    }

    test('regions and the study map are indexed, saved, and reused', () {
      region();
      File('${docs.path}/extract.json').writeAsBytesSync(_json(_map()));
      final idx = PlaceIndex.build(docs.path);
      final t = idx.search('trafalgar square');
      expect(t.first.source, 'London');
      expect(idx.search('ayala avenue').single.source, 'last study map');

      final saved = File('${docs.path}/regions/london/$regionIndexFile');
      expect(saved.existsSync(), isTrue);
      expect(File('${docs.path}/$extractIndexFile').existsSync(), isTrue);

      // a current saved index is read, not rescanned: tamper with it and the
      // tampering shows
      final v = jsonDecode(saved.readAsStringSync()) as Map<String, dynamic>;
      (v['entries'] as List).add({
        'n': 'Only In The Saved Index',
        'k': 'street',
        'la': 51.5,
        'lo': -0.12,
        'p': 1,
      });
      saved.writeAsStringSync(jsonEncode(v));
      expect(
        PlaceIndex.build(docs.path).search('only in the saved'),
        hasLength(1),
      );

      // a changed cell makes it stale, and the region is scanned again
      File('${docs.path}/regions/london/c5150_-10.json.gz')
          .writeAsBytesSync(gzip.encode(_json(_map())));
      final again = PlaceIndex.build(docs.path);
      expect(again.search('only in the saved'), isEmpty);
      expect(again.search('trafalgar square'), isNotEmpty);
    });

    test('the same place in a region and the study map is listed once', () {
      region();
      File('${docs.path}/extract.json').writeAsBytesSync(_cell());
      final idx = PlaceIndex.build(docs.path);
      final t = idx.entries.where((e) => e.name == 'Trafalgar Square').toList();
      expect(t, hasLength(1));
      expect(t.single.source, 'London');
    });

    test('nothing on the device: an empty index, not an error', () {
      expect(PlaceIndex.build(docs.path).entries, isEmpty);
    });
  });

  group('the search field', () {
    final idx = PlaceIndex(clusterPlaces(scanMapBytes(_cell()), 'London'));
    final picks = <(double, double, String)>[];
    final osmAsked = <Uri>[];
    TestDefaultBinaryMessenger messenger() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUpAll(() {
      containerRoot = Directory.systemTemp.createTempSync('place_field').path;
    });
    setUp(() {
      picks.clear();
      osmAsked.clear();
      // no test reaches OpenStreetMap: Photon and Nominatim answer here
      OsmSearch.debugFetch = (u) async {
        osmAsked.add(u);
        return u.host == OsmSearch.photonHost ? _photonAnswer : _nominatimAnswer;
      };
    });
    tearDown(() {
      AppleSearch.debugPlatformOverride = null;
      messenger().setMockMethodCallHandler(AppleSearch.channel, null);
      OsmSearch.debugFetch = null;
      OsmSearch.debugReset();
    });

    Future<void> show(WidgetTester t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PlaceSearchField(
                near: () => (lat: 51.508, lon: -0.128),
                onPick: (lat, lon, label) => picks.add((lat, lon, label)),
                loadIndex: () async => idx,
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    Future<void> type(WidgetTester t, String q) async {
      await t.tap(find.byKey(const ValueKey('place-search')));
      await t.enterText(find.byKey(const ValueKey('place-search')), q);
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
    }

    testWidgets('local results, labelled, and a pick moves the map', (t) async {
      AppleSearch.debugPlatformOverride = false; // Android: no Apple at all
      await show(t);
      await type(t, 'trafalgar');
      expect(find.text('ON THIS DEVICE'), findsOneWidget);
      expect(
        find.text('from your downloaded maps - nothing leaves the device'),
        findsOneWidget,
      );
      expect(find.text('APPLE MAPS'), findsNothing);
      await t.tap(find.text('Trafalgar Square'));
      await t.pump();
      expect(picks.single.$3, 'Trafalgar Square');
      expect(picks.single.$1, closeTo(51.508, 0.003));
    });

    testWidgets('the Apple section is absent when its channel is missing', (
      t,
    ) async {
      AppleSearch.debugPlatformOverride = true; // an Apple platform...
      await show(t); // ...but no channel handler: MissingPluginException
      await type(t, 'trafalgar');
      expect(find.text('ON THIS DEVICE'), findsOneWidget);
      expect(find.text('APPLE MAPS'), findsNothing);
    });

    testWidgets('on Android the channel is never even asked', (t) async {
      var asked = 0;
      AppleSearch.debugPlatformOverride = false;
      messenger().setMockMethodCallHandler(AppleSearch.channel, (c) async {
        asked++;
        return true;
      });
      await show(t);
      await type(t, 'trafalgar');
      expect(find.text('APPLE MAPS'), findsNothing);
      expect(asked, 0);
    });

    testWidgets('Apple\'s section sits below, labelled, and resolves a pick', (
      t,
    ) async {
      AppleSearch.debugPlatformOverride = true;
      final calls = <MethodCall>[];
      messenger().setMockMethodCallHandler(AppleSearch.channel, (c) async {
        calls.add(c);
        switch (c.method) {
          case 'available':
            return true;
          case 'complete':
            return [
              {
                'i': 0,
                'title': 'Trafalgar Studios',
                'subtitle': 'Whitehall, London',
              },
            ];
          case 'resolve':
            return {
              'name': 'Trafalgar Studios',
              'lat': 51.5068,
              'lon': -0.1270,
            };
        }
        return null;
      });
      await show(t);
      await type(t, 'trafalgar');
      // the local section comes first, Apple's after it
      final local = t.getTopLeft(
        find.byKey(const ValueKey('place-search-local')),
      );
      final apple = t.getTopLeft(
        find.byKey(const ValueKey('place-search-apple')),
      );
      expect(apple.dy, greaterThan(local.dy));
      expect(find.text('what you type here is sent to Apple'), findsOneWidget);
      // what went to Apple: the text and the map's area, nothing else
      final complete = calls.lastWhere((c) => c.method == 'complete');
      expect((complete.arguments as Map).keys.toSet(), {
        'query',
        'lat',
        'lon',
        'spanM',
      });
      expect((complete.arguments as Map)['query'], 'trafalgar');

      await t.tap(find.text('Trafalgar Studios'));
      await t.pump();
      await t.pump();
      expect(calls.last.method, 'resolve');
      expect(picks.single, (51.5068, -0.1270, 'Trafalgar Studios'));
    });

    testWidgets('the maps are read when search is used, not before', (t) async {
      AppleSearch.debugPlatformOverride = false;
      var loads = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlaceSearchField(
              near: () => (lat: 51.508, lon: -0.128),
              onPick: (_, _, _) {},
              loadIndex: () async {
                loads++;
                return idx;
              },
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 500));
      expect(loads, 0);
      await type(t, 'strand');
      expect(loads, 1);
      expect(find.text('Strand'), findsWidgets);
      await type(t, 'strand x');
      expect(loads, 1, reason: 'read once, then kept');
    });

    testWidgets('nothing goes to Apple until something is typed', (t) async {
      AppleSearch.debugPlatformOverride = true;
      final calls = <String>[];
      messenger().setMockMethodCallHandler(AppleSearch.channel, (c) async {
        calls.add(c.method);
        return c.method == 'available' ? true : const [];
      });
      await show(t);
      await t.tap(find.byKey(const ValueKey('place-search')));
      await t.pump(const Duration(milliseconds: 500));
      expect(calls, ['available']);
      await type(t, 't'); // one letter: still nothing sent
      expect(calls, ['available']);
    });

    // L1.1 (build 52): OpenStreetMap where Apple Maps is absent
    Future<void> settle(WidgetTester t) async {
      await t.pump(const Duration(milliseconds: 500)); // past the 450 ms pause
      await t.pump();
    }

    testWidgets('Android: an OpenStreetMap section, below, labelled', (t) async {
      AppleSearch.debugPlatformOverride = false;
      await show(t);
      await type(t, 'trafalgar');
      await settle(t);
      expect(find.text('APPLE MAPS'), findsNothing);
      expect(find.text('OPENSTREETMAP'), findsOneWidget);
      expect(find.text('what you type here is sent to OpenStreetMap search'),
          findsOneWidget);
      expect(find.text('Search data \u00a9 OpenStreetMap contributors'), findsOneWidget);
      final local = t.getTopLeft(find.byKey(const ValueKey('place-search-local')));
      final osm = t.getTopLeft(find.byKey(const ValueKey('place-search-osm')));
      expect(osm.dy, greaterThan(local.dy));
      // typing asks Photon, once, after the pause; never Nominatim
      expect(osmAsked.map((u) => u.host).toList(), [OsmSearch.photonHost]);
      expect(osmAsked.single.queryParameters['q'], 'trafalgar');
      expect(find.text('Not here? Press Enter to search OpenStreetMap fully'),
          findsOneWidget);
      // a pick moves the map to Photon's coordinate
      await t.tap(find.text('Trafalgar Studios'));
      await t.pump();
      expect(picks.single, (51.5068, -0.127, 'Trafalgar Studios'));
    });

    testWidgets('Enter asks Nominatim, and only Enter does', (t) async {
      AppleSearch.debugPlatformOverride = false;
      await show(t);
      await type(t, 'notre dame');
      await settle(t);
      expect(osmAsked.where((u) => u.host == OsmSearch.nominatimHost), isEmpty);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pump();
      await t.pump();
      expect(osmAsked.last.host, OsmSearch.nominatimHost);
      expect(find.text('Notre-Dame'), findsOneWidget);
      expect(find.text('Not here? Press Enter to search OpenStreetMap fully'),
          findsNothing);
      await t.tap(find.text('Notre-Dame'));
      await t.pump();
      expect(picks.single, (48.853, 2.3499, 'Notre-Dame'));
    });

    testWidgets('offline: the section says so, and local search still works', (t) async {
      AppleSearch.debugPlatformOverride = false;
      OsmSearch.debugFetch = (u) async => null;
      await show(t);
      await type(t, 'trafalgar');
      await settle(t);
      expect(find.text('Trafalgar Square'), findsWidgets); // from the device
      expect(
          find.text('No suggestions yet - press Enter to search OpenStreetMap fully'),
          findsOneWidget);
    });

    testWidgets('an Apple device never asks OpenStreetMap', (t) async {
      AppleSearch.debugPlatformOverride = true;
      messenger().setMockMethodCallHandler(AppleSearch.channel, (c) async {
        return c.method == 'available' ? true : const [];
      });
      await show(t);
      await type(t, 'trafalgar');
      await settle(t);
      expect(find.text('APPLE MAPS'), findsOneWidget);
      expect(find.text('OPENSTREETMAP'), findsNothing);
      // Enter on an Apple device closes the list as before; still nothing sent
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pump();
      expect(osmAsked, isEmpty);
    });

    testWidgets('nothing goes to OpenStreetMap for one letter', (t) async {
      AppleSearch.debugPlatformOverride = false;
      await show(t);
      await type(t, 't');
      await settle(t);
      expect(osmAsked, isEmpty);
    });
  });
}

const _photonAnswer = '''
{"type":"FeatureCollection","features":[
 {"type":"Feature","geometry":{"type":"Point","coordinates":[-0.127,51.5068]},
  "properties":{"name":"Trafalgar Studios","street":"Whitehall","city":"London","country":"United Kingdom"}}
]}''';

const _nominatimAnswer = '''
[{"lat":"48.8530","lon":"2.3499","name":"Notre-Dame",
  "display_name":"Notre-Dame, Paris, France"}]''';
