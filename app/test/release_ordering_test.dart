// A run that ends with no screen on it frees the engine without anyone
// awaiting the free (StudyRun.runAll -> _releaseIfUnwatched). That free runs
// on an isolate of its own, so it could land after the NEXT run's Load and
// wipe the session: "engine: no session: run load first", about 1 full-suite
// run in 10 on motorway_switch_test (docs/flake-motorway-test.md). Anything
// that takes the engine now waits for a pending free first.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/pipeline.dart';

const _fixture = '../tools/fixtures-irregular.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('release_ordering_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
  });
  tearDown(() async {
    engine.stageFreeDelay = Duration.zero;
    await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  StudyParams params(String docs) => StudyParams(
        lat: 14.42,
        lon: 121.02,
        studyM: 400,
        radii: const [100.0],
        includePrivate: true,
        docs: docs,
      );

  test('releaseIdle returns only once the engine free a finished run sent has landed', () async {
    if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
    final docs = '${tmp.path}/d';
    Directory(docs).createSync(recursive: true);
    final run = (await StudyRun.claim(params(docs), extractPath: File(_fixture).absolute.path))!;
    // a free that starts late, as under a loaded full-suite run
    engine.stageFreeDelay = const Duration(milliseconds: 400);
    await run.runAll();
    expect(StudyRun.engineFreePending, isTrue,
        reason: 'an unwatched finished run frees the engine without being awaited');
    await StudyRun.releaseIdle();
    expect(StudyRun.engineFreePending, isFalse,
        reason: 'nothing may still be on its way to empty the next run\'s session');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('claim waits for a pending free, so the next run keeps its session', () async {
    if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
    final docs = '${tmp.path}/d';
    Directory(docs).createSync(recursive: true);
    final a = (await StudyRun.claim(params(docs), extractPath: File(_fixture).absolute.path))!;
    engine.stageFreeDelay = const Duration(milliseconds: 400);
    await a.runAll();
    engine.stageFreeDelay = Duration.zero;
    final b = (await StudyRun.claim(params('${tmp.path}/e'), extractPath: File(_fixture).absolute.path))!;
    expect(StudyRun.engineFreePending, isFalse);
    await b.runAll();
    expect(b.stages, everyElement(StageState.done), reason: b.error ?? '');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
