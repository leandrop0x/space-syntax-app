// Reproduce the atlas export end to end against a real study payload.
//
// The atlas is the one artefact that reaches clients and reviewers, and it runs
// in a background isolate where a throw surfaces to the user as "export
// failed". A test that actually builds one is the only way to catch that
// before a build ships.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/mercator.dart' as merc;

void main() {
  test('ATL3 binary sidecar round-trips for non-multiple-of-4 segment counts', () {
    final tmp = Directory.systemTemp.createTempSync('atlas_bin_test');
    try {
      for (final n in [5, 6, 7]) {
        final studyDir = '${tmp.path}/s_$n';
        Directory(studyDir).createSync(recursive: true);
        final xs = Float32List.fromList([for (var i = 0; i < 2 * n; i++) i * 10.0]);
        final ys = Float32List.fromList([for (var i = 0; i < 2 * n; i++) i * 5.0]);
        final start = Int32List.fromList([for (var i = 0; i < n; i++) 2 * i]);
        final count = Int32List.fromList(List<int>.filled(n, 2));
        final inStudy = Uint8List.fromList(List<int>.filled(n, 1));
        final vals = Float32List(n); // all zeros -> tied minimum
        const lat = 14.5547, lon = 121.0244;
        final src = AtlasData(
          xs: xs,
          ys: ys,
          start: start,
          count: count,
          inStudy: inStudy,
          values: vals,
          keys: const ['CH_R400'],
          radii: const ['400'],
          bounds: const Rect.fromLTRB(0, 0, 100, 100),
          pinLat: lat,
          pinLon: lon,
          pinMx: merc.mercX(lon),
          pinMy: merc.mercY(lat),
          inStudyCount: n,
          cleaning: {'note': 'x' * n}, // non-4-aligned metadata length too
        );
        src.writeBinary(studyDir);
        // No engine_out.json exists here: loadFor MUST succeed directly from atlas.bin
        final back = AtlasData.loadFor(studyDir, lat, lon);
        expect(back.segmentCount, n);
        expect(back.inStudyCount, n);
        expect(back.xs, xs);
        expect(back.ys, ys);
        // Tied zeros must stay in class 0 (deep blue), never jump to high class
        expect(back.quantileClasses('CH_R400'), List<int>.filled(n, 0));
      }
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('atlas builds from a real study payload', () async {
    final dir = Platform.environment['ATLAS_DIR'] ?? '/tmp/ssatlas';
    final payload = '$dir/engine_out.json';
    if (!File(payload).existsSync()) {
      // Built by tools/make-atlas-fixture.sh into a scratch directory that the
      // OS may clean. Absent fixture means "cannot check here", not "broken".
      markTestSkipped('no fixture at $payload — run tools/make-atlas-fixture.sh');
      return;
    }
    final out = '$dir/atlas_test.pdf';
    File(out).existsSync() ? File(out).deleteSync() : null;

    await buildAtlasPdf(
      enginePayloadPath: payload,
      lat: 14.42,
      lon: 121.02,
      place: '14.4200, 121.0200',
      outPath: out,
      studyName: 'Alabang test',
      epsg: 32651,
      tilesDir: '$dir/tiles',
      satOpacity: 0.62, // the value the results screen would pass
    );

    final f = File(out);
    expect(f.existsSync(), isTrue, reason: 'no PDF was written');
    expect(f.lengthSync(), greaterThan(20000), reason: 'PDF suspiciously small');
    // ignore: avoid_print
    print('atlas OK: ${(f.lengthSync() / 1024).round()} KB');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
