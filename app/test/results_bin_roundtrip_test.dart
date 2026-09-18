// §2 build-3 gate: a results.bin round-tripped through Dart's reader and
// writer (results_bin_io.dart) — used unchanged by add-radii/remove-radii
// whenever a radius carries forward untouched — must be BYTE IDENTICAL to
// the file the Rust engine wrote, not just equal in the values it decodes
// to. A merge that silently reformatted every segment it copied forward
// would still "work" but would no longer be provably untouched.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/results_bin_io.dart';

const _fixture = '../tools/fixtures-irregular.json';

void main() {
  test('a results.bin round-tripped through Dart is byte-identical to the original', () async {
    if (!File(_fixture).existsSync()) {
      markTestSkipped('no fixture');
      return;
    }
    final extractPath = File(_fixture).absolute.path;
    final dir = Directory.systemTemp.createTempSync('results_bin_roundtrip');
    try {
      final cfg = jsonEncode({
        'pin_lat': 14.42,
        'pin_lon': 121.02,
        'study_radius_m': 400.0,
        'radii': [100.0, 250.0],
        'include_rn': true,
        'extract_path': extractPath,
      });
      void check(String out) {
        final v = jsonDecode(out) as Map<String, dynamic>;
        expect(v['error'], isNull, reason: out);
      }

      check(await engine.stageLoad(cfg, ''));
      check(await engine.stageClean());
      while (true) {
        final out = await engine.stageAnalyzeChunk(jsonEncode({'count': 4000}));
        check(out);
        if ((jsonDecode(out) as Map<String, dynamic>)['complete'] == true) break;
      }
      final originalPath = '${dir.path}/results.bin';
      check(await engine.stageNormalize(jsonEncode({'results_bin_path': originalPath})));
      await engine.stageFree();

      final originalBytes = File(originalPath).readAsBytesSync();
      final parsed = readResultsBinRaw(originalBytes);

      final roundTripPath = '${dir.path}/roundtrip/results.bin';
      Directory('${dir.path}/roundtrip').createSync();
      writeResultsBinRaw(roundTripPath, parsed);
      final roundTripBytes = File(roundTripPath).readAsBytesSync();

      expect(roundTripBytes.length, originalBytes.length,
          reason: 'byte length must match exactly');
      var firstDiff = -1;
      for (var i = 0; i < originalBytes.length; i++) {
        if (originalBytes[i] != roundTripBytes[i]) {
          firstDiff = i;
          break;
        }
      }
      expect(firstDiff, -1,
          reason: firstDiff < 0
              ? ''
              : 'first differing byte at offset $firstDiff: '
                  'original=${originalBytes[firstDiff]} roundtrip=${roundTripBytes[firstDiff]}');
      // Belt and braces: length+content equality above already implies this,
      // but a direct list comparison is the clearest statement of the claim.
      expect(roundTripBytes, originalBytes);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
