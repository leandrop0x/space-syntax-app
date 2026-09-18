// radii_merge.dart: §2's add-radii/remove-radii carry a study's already-
// finalised per-radius columns forward VERBATIM — this tests the union and
// drop logic structurally (the numerical guarantee that makes it exact is
// proven at the engine level by add_radii_from_independent_sessions_matches
// _one_shot in ss-ffi's tests, and end to end by add_radii_test.dart here).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/radii_merge.dart';
import 'package:foreground/results_bin_io.dart';

void main() {
  RawSeg seg(String id, Map<String, List<double>> byRadius) =>
      RawSeg(id, 'Ayala Ave', 'primary', 100.0, true, [121.0, 14.4], byRadius);

  RawResultsBin studyOf(List<String> radii, List<RawSeg> segs, {Map<String, dynamic>? trailer}) =>
      RawResultsBin(radii, segs, trailer ?? {'graph_fp': 'f00d', 'origins_fp': 'beef'});

  group('unionRadii', () {
    test('combines disjoint radii, keeping every stored value untouched', () {
      final old = studyOf(['400', 'n'], [
        seg('a', {'400': [1, 2, 3, 4, 5], 'n': [6, 7, 8, 9, 10]}),
        seg('b', {'400': [11, 12, 13, 14, 15], 'n': [16, 17, 18, 19, 20]}),
      ]);
      final added = studyOf(['800'], [
        seg('a', {'800': [21, 22, 23, 24, 25]}),
        seg('b', {'800': [26, 27, 28, 29, 30]}),
      ]);

      final merged = unionRadii(old, added);
      expect(merged.radii.toSet(), {'400', '800', 'n'});
      expect(merged.segments.length, 2);
      expect(merged.segments[0].byRadius['400'], [1, 2, 3, 4, 5]);
      expect(merged.segments[0].byRadius['n'], [6, 7, 8, 9, 10]);
      expect(merged.segments[0].byRadius['800'], [21, 22, 23, 24, 25]);
      expect(merged.segments[1].byRadius['800'], [26, 27, 28, 29, 30]);
      // the trailer (gates, cleaning, fingerprints) is the OLD study's,
      // unchanged — the added session's is only used to verify identity
      // before merging, never to overwrite it
      expect(merged.trailer, old.trailer);
    });

    test('refuses when segment counts differ', () {
      final old = studyOf(['400'], [seg('a', {'400': [1, 1, 1, 1, 1]})]);
      final added = studyOf(['800'], [
        seg('a', {'800': [1, 1, 1, 1, 1]}),
        seg('b', {'800': [2, 2, 2, 2, 2]}),
      ]);
      expect(() => unionRadii(old, added), throwsA(isA<RadiiMergeRefused>()));
    });

    test('refuses when segment order/identity differs', () {
      final old = studyOf(['400'], [seg('a', {'400': [1, 1, 1, 1, 1]})]);
      final added = studyOf(['800'], [seg('z', {'800': [1, 1, 1, 1, 1]})]);
      expect(() => unionRadii(old, added), throwsA(isA<RadiiMergeRefused>()));
    });

    test('refuses when a radius is already present', () {
      final old = studyOf(['400'], [seg('a', {'400': [1, 1, 1, 1, 1]})]);
      final added = studyOf(['400'], [seg('a', {'400': [9, 9, 9, 9, 9]})]);
      expect(() => unionRadii(old, added), throwsA(isA<RadiiMergeRefused>()));
    });
  });

  group('dropRadii', () {
    test('drops columns with no other change', () {
      final study = studyOf(['400', '800', 'n'], [
        seg('a', {
          '400': [1, 1, 1, 1, 1],
          '800': [2, 2, 2, 2, 2],
          'n': [3, 3, 3, 3, 3],
        }),
      ]);
      final trimmed = dropRadii(study, {'800'});
      expect(trimmed.radii.toSet(), {'400', 'n'});
      expect(trimmed.segments[0].byRadius.containsKey('800'), isFalse);
      expect(trimmed.segments[0].byRadius['400'], [1, 1, 1, 1, 1]);
    });

    test('refuses to drop every radius', () {
      final study = studyOf(['400'], [seg('a', {'400': [1, 1, 1, 1, 1]})]);
      expect(() => dropRadii(study, {'400'}), throwsA(isA<RadiiMergeRefused>()));
    });
  });

  test('writeMergedStudy writes a results.bin and an engine_out.json that agree', () {
    // row order is [NACH, NAIN, CH, TD, NC] (results_bin_io.dart / RawSeg)
    final merged = studyOf(['400', '800'], [
      seg('a', {
        '400': [double.nan, 1.1, 2.2, 3.3, double.nan],
        '800': [4.4, 5.5, 6.6, 7.7, 8.8],
      }),
    ], trailer: {'graph_fp': 'abc', 'origins_fp': 'def', 'gates': [], 'cleaning': {}});

    final dir = Directory.systemTemp.createTempSync('write_merged_study_test');
    try {
      writeMergedStudy(dir.path, merged, {
        'stage': 'normalize',
        'variant': 'vehicular',
        'epsg': 32651,
        'gates': [],
        'radii': ['400'],
        'cleaning': {},
        'counts': {'segments': 1, 'in_study': 1},
      });

      final bin = readResultsBinRaw(File('${dir.path}/results.bin').readAsBytesSync());
      expect(bin.radii, ['400', '800']);
      expect(bin.segments[0].byRadius['400']![1], 1.1);

      final json = jsonDecode(File('${dir.path}/engine_out.json').readAsStringSync())
          as Map<String, dynamic>;
      expect(json['radii'], ['400', '800']);
      expect(json['graph_fp'], 'abc');
      expect(json.containsKey('partial'), isFalse);
      final props = (json['segments'] as List)[0]['props'] as Map<String, dynamic>;
      expect(props['NC_R400'], isNull, reason: 'NaN must serialise as JSON null');
      expect(props['NACH_R400'], isNull, reason: 'NaN must serialise as JSON null');
      expect(props['NAIN_R400'], 1.1);
      expect(props['TD_R400'], 3.3);
      expect(props['CH_R800'], 6.6);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
