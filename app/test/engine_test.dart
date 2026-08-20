// End-to-end bridge test: real cached extract -> Rust engine -> parsed results.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';

void main() {
  test('engine runs Alabang extract through FFI', () async {
    final extract = File('/tmp/alabang_extract.json');
    if (!extract.existsSync()) {
      markTestSkipped('no cached extract');
      return;
    }
    final out = await engine.runStudy(
      jsonEncode({
        'pin_lat': 14.4059,
        'pin_lon': 121.0237,
        'study_radius_m': 1000.0,
        'radii': [400.0, 800.0],
        'include_rn': false,
        'include_private_roads': true,
      }),
      extract.readAsStringSync(),
    );
    final res = StudyResults.parse(out, 14.4059, 121.0237);
    expect(res.segments.length, greaterThan(5000));
    expect(res.inStudyCount, greaterThan(100));
    expect(res.radii, ['400', '800']);
    final key = 'NACH_R800';
    final classes = res.quantileClasses(key);
    expect(classes.length, res.segments.length);
    // NACH values in a sane range
    final vals = res.segments.where((s) => s.inStudy).map((s) => s.values[key] ?? 0);
    final maxV = vals.reduce((a, b) => a > b ? a : b);
    expect(maxV, greaterThan(0.8));
    expect(maxV, lessThan(2.0));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
