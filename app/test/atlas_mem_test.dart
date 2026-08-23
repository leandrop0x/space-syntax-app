// The atlas export was killing the app on an iPad. This measures the two
// paths so the fix is evidence, not hope.

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';

String mb(int b) => '${(b / 1048576).toStringAsFixed(0)} MB';

void main() {
  final dir = Platform.environment['ATLAS_DIR'] ?? '/tmp/ssatlas/big';

  test('build the sidecar from the payload (save-time cost)', () {
    if (!File('$dir/engine_out.json').existsSync()) {
      markTestSkipped('no fixture in $dir — run tools/make-atlas-fixture.sh');
      return;
    }
    final base = ProcessInfo.currentRss;
    final res = AtlasData.load('$dir/engine_out.json', 14.42, 121.02);
    res.writeBinary(dir);
    // ignore: avoid_print
    print('from JSON : +${mb(ProcessInfo.currentRss - base)}  '
        '(${res.segmentCount} segments, ${res.keys.length} keys)');
    // ignore: avoid_print
    print('sidecar   : ${mb(File('$dir/atlas.bin').lengthSync())} on disk');
    expect(File('$dir/atlas.bin').existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('load via the sidecar (export-time cost)', () {
    if (!File('$dir/atlas.bin').existsSync()) {
      markTestSkipped('no fixture — run tools/make-atlas-fixture.sh');
      return;
    }
    final base = ProcessInfo.currentRss;
    final res = AtlasData.loadFor(dir, 14.42, 121.02);
    // ignore: avoid_print
    print('from sidecar: +${mb(ProcessInfo.currentRss - base)}  '
        '(${res.segmentCount} segments)');
    expect(res.segmentCount, greaterThan(0));
    expect(res.bounds.width, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
