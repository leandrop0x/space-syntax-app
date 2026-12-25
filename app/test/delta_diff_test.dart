import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/delta_diff.dart';
import 'package:foreground/models.dart';

StudyResults _mkStudy(List<(String id, String name, List<Offset> pts, double nach)> rows) {
  final cols = {'NACH_R800': 0};
  final store = Float64List(rows.length);
  final segs = <SegmentResult>[];
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    store[i] = r.$4;
    segs.add(SegmentResult(
      r.$1,
      r.$2,
      'residential',
      100.0,
      true,
      r.$3,
      SegValues(store, cols, i),
    ));
  }
  return StudyResults(
    segs,
    const ['800'],
    const {},
    segs.length,
    const Rect.fromLTRB(-200, -200, 200, 200),
    const [],
    14.55,
    121.05,
    0,
    0,
  );
}

void main() {
  test('delta comparison classifies gained, relief, unchanged, added, and closed streets', () {
    final baseline = _mkStudy([
      ('b1', 'High St', [const Offset(0, 0), const Offset(100, 0)], 1.00),
      ('b2', 'Bypass Rd', [const Offset(0, 50), const Offset(100, 50)], 1.00),
      ('b3', 'Quiet Ln', [const Offset(0, 100), const Offset(100, 100)], 1.00),
      ('b4', 'Cleared Alley', [const Offset(50, 10), const Offset(50, 40)], 0.80),
    ]);
    final alternate = _mkStudy([
      ('a1', 'High St', [const Offset(0, 0), const Offset(100, 0)], 1.30), // +30% gain
      ('a2', 'Bypass Rd', [const Offset(0, 50), const Offset(100, 50)], 0.70), // -30% relief
      ('a3', 'Quiet Ln', [const Offset(0, 100), const Offset(100, 100)], 1.02), // +2% unchanged
      ('a4', 'New Spine', [const Offset(100, 0), const Offset(100, 100)], 1.25), // new street
    ]);

    final diff = computeDeltaComparison(baseline, alternate, 'NACH_R800');
    expect(diff.matchedCount, 3);
    expect(diff.addedCount, 1);
    expect(diff.closedCount, 1);
    expect(diff.topGainers.single.segment.name, 'High St');
    expect(diff.topGainers.single.pctChange, closeTo(30.0, 0.01));
    expect(diff.topRelief.single.segment.name, 'Bypass Rd');
    expect(diff.topRelief.single.pctChange, closeTo(-30.0, 0.01));
    expect(diff.closedSegments.single.name, 'Cleared Alley');

    final csv = diff.toCsv();
    expect(csv, contains('High St'));
    expect(csv, contains('New Spine'));

    final gj = jsonDecode(diff.toGeoJson(alternate)) as Map<String, dynamic>;
    expect(gj['type'], 'FeatureCollection');
    expect((gj['features'] as List).length, 4);
  });

  test('delta comparison matches split baseline street via polyline fallback', () {
    final baseline = _mkStudy([
      ('b1', 'Avenue', [const Offset(0, 0), const Offset(200, 0)], 1.00),
    ]);
    // Alternate split Avenue into two 100 m halves at x=100
    final alternate = _mkStudy([
      ('a1', 'Avenue', [const Offset(0, 0), const Offset(100, 0)], 1.20),
      ('a2', 'Avenue', [const Offset(100, 0), const Offset(200, 0)], 1.20),
    ]);
    final diff = computeDeltaComparison(baseline, alternate, 'NACH_R800');
    expect(diff.matchedCount, 2);
    expect(diff.addedCount, 0);
    expect(diff.closedCount, 0);
  });
}
