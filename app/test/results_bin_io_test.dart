// results_bin_io.dart must be a byte-preserving round trip: §2's add-radii
// and remove-radii carry a study's stored numbers forward untouched, so
// reading a value out and writing it back must never move it by a bit —
// including a NaN (an unrun segment under sampling, P5 item 8).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/results_bin_io.dart';

void main() {
  RawSeg seg(String id, List<double> row400, List<double> rowN) => RawSeg(
        id,
        'Ayala Ave',
        'primary',
        123.4,
        true,
        [121.02, 14.42, 121.021, 14.421],
        {'400': row400, 'n': rowN},
      );

  test('write then read reproduces every value bit for bit', () {
    final original = RawResultsBin(
      ['400', 'n'],
      [
        seg('a', [1.1, 2.2, 3.3, 4.4, 5.5], [6.6, 7.7, 8.8, 9.9, 10.10]),
        // a segment that never ran as an origin under sampling: NC/TD/NACH/NAIN
        // are NaN, CH never is
        seg('b', [double.nan, 11.0, 12.0, double.nan, 13.0], [14.0, 15.0, 16.0, 17.0, 18.0]),
      ],
      {'gates': [], 'cleaning': {'x': 1}, 'graph_fp': 'deadbeefcafef00d', 'origins_fp': '0123456789abcdef'},
    );

    final dir = Directory.systemTemp.createTempSync('results_bin_io_test');
    final path = '${dir.path}/results.bin';
    try {
      writeResultsBinRaw(path, original);
      final back = readResultsBinRaw(File(path).readAsBytesSync());

      expect(back.radii, ['400', 'n']);
      expect(back.segments.length, 2);
      expect(back.trailer, original.trailer);

      for (var i = 0; i < original.segments.length; i++) {
        final a = original.segments[i], b = back.segments[i];
        expect(b.id, a.id);
        expect(b.name, a.name);
        expect(b.highway, a.highway);
        expect(b.lengthM, a.lengthM);
        expect(b.inStudy, a.inStudy);
        expect(b.lonLat, a.lonLat);
        for (final label in ['400', 'n']) {
          final ra = a.byRadius[label]!, rb = b.byRadius[label]!;
          for (var k = 0; k < 5; k++) {
            if (ra[k].isNaN) {
              expect(rb[k].isNaN, isTrue, reason: 'seg ${a.id} $label[$k] must stay NaN');
            } else {
              expect(rb[k], ra[k], reason: 'seg ${a.id} $label[$k]');
            }
          }
        }
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('radii sort ascending with n (Rn) last, regardless of write order', () {
    final r = RawResultsBin(
      ['1200', 'n', '400'],
      [seg('a', [1, 1, 1, 1, 1], [1, 1, 1, 1, 1])
        ..byRadius['1200'] = [2, 2, 2, 2, 2]],
      const {},
    );
    final dir = Directory.systemTemp.createTempSync('results_bin_io_test2');
    final path = '${dir.path}/results.bin';
    try {
      writeResultsBinRaw(path, r);
      final back = readResultsBinRaw(File(path).readAsBytesSync());
      expect(back.radii, ['400', '1200', 'n']);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('compareRadiusLabels / radiusValue match the engine convention', () {
    final labels = ['n', '400', '1200', '800'];
    labels.sort(compareRadiusLabels);
    expect(labels, ['400', '800', '1200', 'n']);
    expect(radiusValue('n').isInfinite, isTrue);
    expect(radiusValue('400'), 400.0);
  });

  test('readEngineOutHeader reads the header without touching segments', () {
    final dir = Directory.systemTemp.createTempSync('engine_out_header_test');
    final path = '${dir.path}/engine_out.json';
    try {
      File(path).writeAsStringSync(
          '{"stage":"normalize","radii":["400","n"],"graph_fp":"abc123",'
          '"segments":[{"props":{"segment_id":"a"},"coords":[]}]}');
      final h = readEngineOutHeader(path);
      expect(h['stage'], 'normalize');
      expect(h['radii'], ['400', 'n']);
      expect(h['graph_fp'], 'abc123');
      expect(h.containsKey('segments'), isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('readEngineOutHeader falls back to a full parse for a small/legacy file', () {
    final dir = Directory.systemTemp.createTempSync('engine_out_header_test2');
    final path = '${dir.path}/engine_out.json';
    try {
      File(path).writeAsStringSync('{"stage":"normalize","radii":["n"]}');
      final h = readEngineOutHeader(path);
      expect(h['stage'], 'normalize');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
