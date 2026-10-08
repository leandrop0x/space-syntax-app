// Round 43, step 1 (item 2): the pin screen's size estimate knows about the
// "Leave out motorways, expressways, tollways" switch. It mirrors the engine's
// rule (ss-core osm.rs `is_motorway_like`); the same list of tag combinations
// the Rust test runs (tools/fixtures/motorway_tag_cases.json) is run through
// the Dart mirror here, and the two must give the same answers.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/device_budget.dart';

void main() {
  final raw = jsonDecode(
    File('../tools/fixtures/motorway_tag_cases.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final cases = (raw['cases'] as List).cast<Map<String, dynamic>>();

  // one way of ~111 m between two nodes
  final nodePos = {
    0: [14.5547, 121.0244],
    1: [14.5557, 121.0244],
  };

  test('the shared list is long enough to mean something', () {
    expect(cases.length, greaterThanOrEqualTo(20));
  });

  for (final c in cases) {
    final tags = (c['tags'] as Map).cast<String, dynamic>();
    test('$tags', () {
      expect(isMotorwayLike(tags), c['motorway_like'], reason: 'like');
      final way = {'id': 1, 'nodes': [0, 1], 'tags': tags};
      double len(bool noMotorways) => keptWayLengthMeters(
        nodePos,
        [way],
        pedestrian: false,
        includePrivate: false,
        excludeMotorways: noMotorways,
      );
      expect(len(false) > 0, c['kept_off'], reason: 'switch off');
      expect(len(true) > 0, c['kept_on'], reason: 'switch on');
    });
  }

  test('the switch never changes a walkable estimate', () {
    final way = {
      'id': 1,
      'nodes': [0, 1],
      'tags': {'highway': 'primary', 'toll': 'yes'},
    };
    final a = keptWayLengthMeters(nodePos, [way],
        pedestrian: true, includePrivate: false, excludeMotorways: false);
    final b = keptWayLengthMeters(nodePos, [way],
        pedestrian: true, includePrivate: false, excludeMotorways: true);
    expect(b, a);
  });

  test('the segment count drops with the switch on', () {
    // a T: two residential arms and a motorway arm meeting at node 1
    final ways = [
      {'id': 1, 'nodes': [0, 1], 'tags': {'highway': 'residential'}},
      {'id': 2, 'nodes': [1, 2], 'tags': {'highway': 'residential'}},
      {'id': 3, 'nodes': [1, 3], 'tags': {'highway': 'motorway'}},
    ];
    final np = {
      ...nodePos,
      2: [14.5567, 121.0244],
      3: [14.5557, 121.0344],
    };
    final off = keptWayStats(np, ways, pedestrian: false, includePrivate: false);
    final on = keptWayStats(np, ways,
        pedestrian: false, includePrivate: false, excludeMotorways: true);
    expect(off.segments, 3);
    expect(on.segments, 1); // the junction is gone: the two arms are one street
    expect(on.lengthM, lessThan(off.lengthM));
  });
}
