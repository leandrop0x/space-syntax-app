// Round 43, step 1 (item 4): a street with no NAIN value is drawn in neutral
// grey, never in the lowest colour, and the legend says so with a count. The
// seven classes and their ranges are untouched.
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/frames.dart';
import 'package:foreground/models.dart';
import 'package:foreground/sheet.dart';

const nan = double.nan;

/// Eight in-study streets (six with a NAIN value, two with none) and one
/// buffer street with none. NACH has a value everywhere.
AtlasData _atlas() {
  const n = 9;
  final xs = Float32List(n * 2), ys = Float32List(n * 2);
  for (var i = 0; i < n; i++) {
    xs[i * 2] = i * 20.0;
    xs[i * 2 + 1] = i * 20.0 + 15;
    ys[i * 2] = 0;
    ys[i * 2 + 1] = 10;
  }
  final nain = [0.4, 0.8, 1.2, 1.6, 2.0, 2.4, nan, nan, nan];
  final nach = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9];
  final values = Float32List(n * 2);
  for (var i = 0; i < n; i++) {
    values[i * 2] = nain[i];
    values[i * 2 + 1] = nach[i];
  }
  return AtlasData(
    xs: xs,
    ys: ys,
    start: Int32List.fromList([for (var i = 0; i < n; i++) i * 2]),
    count: Int32List.fromList(List.filled(n, 2)),
    inStudy: Uint8List.fromList([1, 1, 1, 1, 1, 1, 1, 1, 0]),
    values: values,
    keys: const ['NAIN_R400', 'NACH_R400'],
    radii: const ['400'],
    bounds: const Rect.fromLTRB(0, 0, 200, 10),
    pinLat: 14.5,
    pinLon: 121.0,
    pinMx: 0,
    pinMy: 0,
    inStudyCount: 8,
    cleaning: const {},
  );
}

void main() {
  test('atlas: no NAIN value is its own class, not the lowest', () {
    final d = _atlas();
    final c = d.quantileClasses('NAIN_R400');
    expect(c.sublist(6), everyElement(noValueClass), reason: 'the three with no value');
    expect(c.sublist(0, 6), everyElement(lessThan(quantileClassCount)));
    // the valued streets are classed exactly as they were before (NaN streets
    // never entered the quantile breaks)
    final before =
        quantileRanges(List<double>.of(Float32List.fromList([0.4, 0.8, 1.2, 1.6, 2.0, 2.4])));
    final ranges = d.classRanges('NAIN_R400');
    expect(ranges.map((r) => (r.lo, r.hi, r.count)), before.map((r) => (r.lo, r.hi, r.count)));
    expect(d.noValueCount('NAIN_R400'), 2, reason: 'in-study only: the buffer street is not counted');
  });

  test('atlas: every other measure keeps its colours', () {
    final d = _atlas();
    expect(d.quantileClasses('NACH_R400'), everyElement(lessThan(quantileClassCount)));
    expect(d.noValueCount('NACH_R400'), 0);
    expect(measureHasNoValueClass('NAIN_Rn'), isTrue);
    expect(measureHasNoValueClass('NACH_R400'), isFalse);
  });

  test('the legend gains one grey row, with its count, only when there are any', () {
    final d = _atlas();
    final ranges = d.classRanges('NAIN_R400');
    final plain = atlasLegendRows(ranges);
    final withNone = atlasLegendRows(ranges, noValue: 2);
    expect(withNone.length, plain.length + 1);
    expect(withNone.sublist(0, plain.length), plain, reason: 'the seven classes are unchanged');
    expect(withNone.last, (klass: noValueClass, range: 'no value', count: 2));
    expect(atlasLegendHex(noValueClass), noValueHex);
    expect(atlasLegendHex(3), atlasRampHex[3]);
    expect(atlasLegendRows(ranges, noValue: 0), plain);
  });

  test('screen: the same rule, from the same values', () {
    const cols = {'NACH_R400': 0, 'NAIN_R400': 1};
    SegmentResult seg(int i, bool inS, double? nain) => SegmentResult(
          'a$i', null, 'residential', 20, inS,
          [Offset(i * 20.0, 0), Offset(i * 20.0 + 15, 10)],
          SegValues(Float64List.fromList([0.5, nain ?? double.nan]), cols, 0));
    final segs = [
      seg(0, true, 0.4), seg(1, true, 0.8), seg(2, true, 1.2),
      seg(3, true, null), seg(4, false, null),
    ];
    final r = StudyResults(segs, const ['400'], const {}, 4,
        const Rect.fromLTRB(0, 0, 100, 10), const [], 14.5, 121.0, 0, 0);
    final c = r.quantileClasses('NAIN_R400');
    expect(c[3], noValueClass);
    expect(c[4], noValueClass);
    expect(c.sublist(0, 3), everyElement(lessThan(quantileClassCount)));
    expect(r.noValueCount('NAIN_R400'), 1);
    expect(r.quantileClasses('NACH_R400'), everyElement(lessThan(quantileClassCount)));
  });

  testWidgets('the picture export draws a study with no-value streets', (t) async {
    final d = _atlas();
    final spec = SheetSpec(
      frame: StudyFrame(
          name: 'Whole study', lat: 14.5, lon: 121.0, widthM: 400, heightM: 300,
          measure: 'NAIN', radius: '400'),
      studyName: 'Synthetic',
      pinLat: 14.5,
      pinLon: 121.0,
      studyM: 200,
      satOpacity: 0.6,
      date: '2026-10-08',
    );
    expect(sheetLegendRows(spec, d).last.klass, noValueClass);
    final png = await t.runAsync(() => renderSheet(spec, d, const [], 1024, SheetFormat.png));
    expect(png, isNotNull);
    expect(png!.length, greaterThan(1000));
  });
}
