// Step 4-1: the pre-Load size estimate counts kept-way length from a map
// already on disk instead of guessing, and triples the density guess for a
// walkable study when no map is on disk yet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/device_budget.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('walkable_estimator_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  // A tiny synthetic network: a residential street (kept, both variants), a
  // footway (kept only for pedestrian), a private motor road (excluded
  // unless includePrivate), and a square drawn as an area (never a line
  // length, in either variant — the engine draws it from its own geometry).
  List<Map<String, dynamic>> nodesFor(List<List<double>> coords) => [
        for (var i = 0; i < coords.length; i++)
          {'id': i, 'lat': coords[i][0], 'lon': coords[i][1]},
      ];

  final residential = {
    'id': 100,
    'nodes': [0, 1],
    'tags': {'highway': 'residential'},
  };
  final footway = {
    'id': 101,
    'nodes': [1, 2],
    'tags': {'highway': 'footway'},
  };
  final privateRoad = {
    'id': 102,
    'nodes': [2, 3],
    'tags': {'highway': 'residential', 'access': 'private'},
  };
  final square = {
    'id': 103,
    'nodes': [0, 1, 2, 0],
    'tags': {'highway': 'pedestrian', 'area': 'yes'},
  };

  group('keptWayLengthMeters', () {
    final nodePos = {
      0: [14.5547, 121.0244],
      1: [14.5557, 121.0244], // ~111.2 m north of node 0
      2: [14.5567, 121.0244], // another ~111.2 m
      3: [14.5577, 121.0244],
    };

    test('vehicular counts the residential way, not the footway or the private one', () {
      final m = keptWayLengthMeters(nodePos, [residential, footway, privateRoad, square],
          pedestrian: false, includePrivate: false);
      expect(m, closeTo(111.2, 1.0));
    });

    test('pedestrian counts both the residential way and the footway', () {
      final m = keptWayLengthMeters(nodePos, [residential, footway, privateRoad, square],
          pedestrian: true, includePrivate: false);
      expect(m, closeTo(222.4, 2.0));
    });

    test('includePrivate brings the private road back in', () {
      final m = keptWayLengthMeters(nodePos, [residential, footway, privateRoad, square],
          pedestrian: false, includePrivate: true);
      expect(m, closeTo(222.4, 2.0));
    });

    test('an area=yes way (a square) is never counted as a line length', () {
      final m = keptWayLengthMeters(nodePos, [square], pedestrian: true, includePrivate: false);
      expect(m, 0.0);
    });
  });

  group('estimateSegmentsForStudy', () {
    const lat = 14.5547, lon = 121.0244;
    const fetchR = 2000.0;

    test('no map on disk: the density guess, tripled and captioned for a walkable study', () {
      final vehicular = estimateSegmentsForStudy(
          docs: docs, lat: lat, lon: lon, fetchR: fetchR, isPedestrian: false, includePrivate: false);
      expect(vehicular.fromMap, isFalse);
      expect(vehicular.caveat, isNull);
      expect(vehicular.segments, estimateSegmentsForRadius(fetchR));

      final pedestrian = estimateSegmentsForStudy(
          docs: docs, lat: lat, lon: lon, fetchR: fetchR, isPedestrian: true, includePrivate: false);
      expect(pedestrian.fromMap, isFalse);
      expect(pedestrian.segments, estimateSegmentsForRadius(fetchR) * 3);
      expect(pedestrian.caveat, contains('historic core'));
    });

    test('a cached extract covering this pin is counted, not guessed', () {
      // a fetch box just big enough to hold the four synthetic ways above
      File('$docs/extract.json').writeAsStringSync(jsonEncode({
        'source': 'test',
        'timestamp': '2026-09-21T00:00:00',
        'pin_lat': lat,
        'pin_lon': lon,
        'fetch_radius_m': 5000.0,
        'nodes': nodesFor([
          [14.5547, 121.0244],
          [14.5557, 121.0244],
          [14.5567, 121.0244],
          [14.5577, 121.0244],
        ]),
        'ways': [residential, footway, privateRoad, square],
      }));
      File('$docs/extract.meta.json').writeAsStringSync(jsonEncode({
        'pin_lat': lat,
        'pin_lon': lon,
        'fetch_radius_m': 5000.0,
      }));

      final e = estimateSegmentsForStudy(
          docs: docs, lat: lat, lon: lon, fetchR: fetchR, isPedestrian: false, includePrivate: false);
      expect(e.fromMap, isTrue);
      expect(e.caveat, isNull);
      // ~111.2 m of kept (residential) way / 74 m per segment -> ~1-2 segments
      expect(e.segments, greaterThan(0));
      expect(e.segments, lessThan(10));
    });

    test('a cached extract for a DIFFERENT pin is not used', () {
      File('$docs/extract.json').writeAsStringSync(jsonEncode({
        'nodes': nodesFor([
          [14.5547, 121.0244],
          [14.5557, 121.0244],
        ]),
        'ways': [residential],
      }));
      File('$docs/extract.meta.json').writeAsStringSync(jsonEncode({
        'pin_lat': 40.0, // nowhere near lat/lon above
        'pin_lon': -3.0,
        'fetch_radius_m': 5000.0,
      }));

      final e = estimateSegmentsForStudy(
          docs: docs, lat: lat, lon: lon, fetchR: fetchR, isPedestrian: false, includePrivate: false);
      expect(e.fromMap, isFalse);
    });
  });
}
