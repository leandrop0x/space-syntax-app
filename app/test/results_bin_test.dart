// results.bin (P3) must be the SAME study as engine_out.json — this runs the
// real engine through the FFI (with radius batching on, so that path is
// exercised end to end), writes both formats, and compares them field by
// field. Needs the cached Alabang extract; skips honestly without it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';

void main() {
  test('results.bin matches engine_out.json field for field', () async {
    final extract = File('/tmp/alabang_extract.json');
    if (!extract.existsSync()) {
      markTestSkipped('no cached extract');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('ssbin');
    const lat = 14.42, lon = 121.02;
    final cfg = jsonEncode({
      'pin_lat': lat,
      'pin_lon': lon,
      'study_radius_m': 800.0,
      'radii': [400.0, 800.0],
      'include_rn': true,
      'radii_per_pass': 2, // exercise batching through the dylib too
      'extract_path': extract.path,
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
    final payloadPath = '${dir.path}/engine_out.json';
    final binPath = '${dir.path}/results.bin';
    check(await engine.stageNormalize(jsonEncode({
      'payload_path': payloadPath,
      'results_bin_path': binPath,
    })));
    await engine.stageFree();

    final a = StudyResults.parse(File(payloadPath).readAsStringSync(), lat, lon);
    final b = StudyResults.parseBin(File(binPath).readAsBytesSync(), lat, lon);

    expect(b.radii, a.radii);
    expect(b.inStudyCount, a.inStudyCount);
    expect(b.segments.length, a.segments.length);
    expect(b.cleaning.keys.toSet(), a.cleaning.keys.toSet());
    for (var i = 0; i < a.segments.length; i++) {
      final sa = a.segments[i], sb = b.segments[i];
      expect(sb.id, sa.id);
      expect(sb.name, sa.name, reason: 'seg $i name');
      expect(sb.highway, sa.highway);
      expect(sb.lengthM, sa.lengthM);
      expect(sb.inStudy, sa.inStudy);
      expect(sb.pts.length, sa.pts.length, reason: 'seg $i pts');
      for (var j = 0; j < sa.pts.length; j++) {
        expect(sb.pts[j].dx, sa.pts[j].dx, reason: 'seg $i pt $j x');
        expect(sb.pts[j].dy, sa.pts[j].dy, reason: 'seg $i pt $j y');
      }
      expect(sb.values.asMap(), sa.values.asMap(), reason: 'seg $i values');
    }
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
