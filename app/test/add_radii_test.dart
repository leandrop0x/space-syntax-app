// End-to-end proof of §2's exact add-radii, through the real app code path
// (rerun.dart's addRadii, not just the engine or the merge logic alone): a
// study computed with radii A, then extended with radii B via addRadii,
// must read back identical to a one-shot study computed with A∪B together.
// Mirrors study_run_test.dart's harness (real engine, real StudyRun).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/rerun.dart';

const _fixture = '../tools/fixtures-irregular.json'; // cyclic: choice has alternatives

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('add_radii_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
  });
  tearDown(() async {
    await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  test('addRadii matches a one-shot run of the same union, field for field', () async {
    if (!File(_fixture).existsSync()) {
      markTestSkipped('no fixture');
      return;
    }
    final extractPath = File(_fixture).absolute.path;
    const lat = 14.42, lon = 121.02;
    final docsA = '${tmp.path}/a';
    final docsOne = '${tmp.path}/one';
    Directory(docsA).createSync(recursive: true);
    Directory(docsOne).createSync(recursive: true);

    StudyParams params(String docs, List<double> radii) => StudyParams(
        lat: lat, lon: lon, studyM: 400.0, radii: radii, includePrivate: true, docs: docs);

    // study A: 400 only. Radii smaller than the study's own largest radius
    // are always addable exactly — they need no more map than is already
    // fetched (fetchRadiusFor grows with the largest radius); the other
    // direction (a genuinely bigger radius) needs a bigger map and correctly
    // falls back to Recompute all, proven separately by radii_merge_test.dart.
    final pA = params(docsA, const [400.0]);
    final runA = (await StudyRun.claim(pA, extractPath: extractPath))!;
    await runA.runAll();
    expect(runA.results, isNotNull, reason: runA.error ?? 'study A did not finish');
    await StudyRun.releaseIdle();

    // fill in the smaller radii — the thing under test
    final merged = await addRadii(pA.studyDir, docsA, const [100.0, 250.0]);

    // reference: 100+250+400 in one go, into a separate docs dir so nothing
    // shares a cache with study A
    final pOne = params(docsOne, const [100.0, 250.0, 400.0]);
    final runOne = (await StudyRun.claim(pOne, extractPath: extractPath))!;
    await runOne.runAll();
    expect(runOne.results, isNotNull, reason: runOne.error ?? 'one-shot study did not finish');
    final oneShot = runOne.results!;

    expect(merged.radii.toSet(), oneShot.radii.toSet());
    expect(merged.segments.length, oneShot.segments.length);
    var checked = 0;
    for (var i = 0; i < oneShot.segments.length; i++) {
      final a = merged.segments[i], b = oneShot.segments[i];
      expect(a.id, b.id);
      for (final label in oneShot.radii) {
        for (final m in ['NACH', 'NAIN', 'CH', 'TD', 'NC']) {
          final key = '${m}_R$label';
          expect(a.values[key], b.values[key], reason: 'seg ${a.id} $key');
          checked++;
        }
      }
    }
    expect(checked, greaterThan(0), reason: 'fixture gave nothing to check');
  });
}
