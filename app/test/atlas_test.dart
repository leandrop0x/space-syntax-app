// Reproduce the atlas export end to end against a real study payload.
//
// The atlas is the one artefact that reaches clients and reviewers, and it runs
// in a background isolate where a throw surfaces to the user as "export
// failed". A test that actually builds one is the only way to catch that
// before a build ships.

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';

void main() {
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
