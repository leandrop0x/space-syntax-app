// Step 3, item 5: "Add radii is fingerprint-guarded already — prove a
// walkable study can add a radius." Before this step, rerun.dart's addRadii
// built its delta session's StudyParams without graphVariant at all, so a
// walkable study's add-radii would have silently rebuilt the delta as
// vehicular. Mirrors add_radii_test.dart's harness (real engine, real
// StudyRun), with graphVariant: 'pedestrian' throughout.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/rerun.dart';

const _fixture = '../tools/fixtures-irregular.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('walkable_add_radii_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
  });
  tearDown(() async {
    await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  test('a walkable study keeps its variant through addRadii, matching a one-shot pedestrian run',
      () async {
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
        lat: lat,
        lon: lon,
        studyM: 400.0,
        radii: radii,
        includePrivate: true,
        docs: docs,
        graphVariant: 'pedestrian');

    final pA = params(docsA, const [400.0]);
    expect(pA.studyId, endsWith('_ped'));
    final runA = (await StudyRun.claim(pA, extractPath: extractPath))!;
    await runA.runAll();
    expect(runA.results, isNotNull, reason: runA.error ?? 'study A did not finish');
    expect(runA.results!.graphVariant, 'pedestrian');
    await StudyRun.releaseIdle();

    // the thing under test: addRadii on a pedestrian study
    final merged = await addRadii(pA.studyDir, docsA, const [100.0, 250.0]);
    expect(merged.graphVariant, 'pedestrian',
        reason: 'addRadii must not silently reset the variant to vehicular');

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
