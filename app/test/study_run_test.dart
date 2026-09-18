// P9 + audit C1, end to end through the app's own run logic and the real
// engine: a run stopped part-way leaves a study the Library lists as
// interrupted, and continuing it — planned for different free memory, so
// with a different radius grouping — writes results byte-identical to a run
// that was never interrupted.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/study_store.dart';

const _fixture = '../tools/fixtures-irregular.json';

StudyParams _params(String docs, int perPass) => StudyParams(
      lat: 14.42,
      lon: 121.02,
      studyM: 400,
      radii: const [100.0, 250.0, 400.0],
      includePrivate: true,
      docs: docs,
      radiiPerPass: perPass,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('study_run_test');
    // the screen-awake plugin has no host implementation under test
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
  });
  tearDown(() async {
    await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  test('stop, list as interrupted, continue regrouped: identical results', () async {
    if (!File(_fixture).existsSync()) {
      markTestSkipped('no fixture');
      return;
    }
    // the reference: one uninterrupted run
    final docsA = '${tmp.path}/a';
    Directory(docsA).createSync(recursive: true);
    final a = (await StudyRun.claim(_params(docsA, 0), extractPath: File(_fixture).absolute.path))!;
    await a.runAll();
    expect(a.stages, everyElement(StageState.done), reason: a.error ?? '');
    final reference = File('${a.studyDir}/engine_out.json').readAsStringSync();
    await StudyRun.releaseIdle();

    // the same study, one radius per pass, stopped after its first pass
    final docsB = '${tmp.path}/b';
    Directory(docsB).createSync(recursive: true);
    final b = (await StudyRun.claim(_params(docsB, 1), extractPath: File(_fixture).absolute.path))!;
    b.attach(); // as its screen does: a watched run keeps the engine between stages
    await b.runStage(0);
    await b.runStage(1);
    final analysing = b.runStage(2);
    b.requestStop();
    await analysing;
    expect(b.stages[2], StageState.idle, reason: b.error ?? '');
    b.detach(); // the app is gone

    // the Library sees it, with its progress and its own copy of the map
    final e = listStudies(docsB).single;
    expect(e.status, StudyStatus.interrupted);
    expect(e.checkpoint, isNotNull);
    expect(e.checkpoint!.usable, isTrue);
    expect(e.checkpoint!.progress, greaterThan(0));
    expect(e.checkpoint!.progress, lessThan(1));
    expect(File('${e.dir}/$ownExtractFile').existsSync(), isTrue);
    expect(e.radii, [100.0, 250.0, 400.0]);

    // continue it from its manifest alone, with a different grouping
    final c = (await StudyRun.claim(
      StudyParams(
        lat: e.lat,
        lon: e.lon,
        studyM: e.studyM,
        radii: e.radii,
        includePrivate: e.includePrivate,
        docs: docsB,
        radiiPerPass: 2,
      ),
      extractPath: '${e.dir}/$ownExtractFile',
    ))!;
    await c.runAll();
    expect(c.stages, everyElement(StageState.done), reason: c.error ?? '');
    expect(c.resumedRun, isTrue, reason: 'it continued rather than starting over');
    expect(File('${c.studyDir}/engine_out.json').readAsStringSync(), reference);

    // and tidied up: finished, no checkpoint, the map back in the shared cache
    final done = listStudies(docsB).single;
    expect(done.status, StudyStatus.complete);
    expect(File('${done.dir}/$checkpointFile').existsSync(), isFalse);
    expect(File('${done.dir}/$ownExtractFile').existsSync(), isFalse);
    expect(File('$docsB/extract.json').existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a checkpoint for other radii is refused, not silently restarted', () async {
    if (!File(_fixture).existsSync()) {
      markTestSkipped('no fixture');
      return;
    }
    final docs = '${tmp.path}/r';
    Directory(docs).createSync(recursive: true);
    final b = (await StudyRun.claim(_params(docs, 1), extractPath: File(_fixture).absolute.path))!;
    b.attach();
    await b.runStage(0);
    await b.runStage(1);
    final analysing = b.runStage(2);
    b.requestStop();
    await analysing;
    b.detach();
    final saved = File('${b.studyDir}/$checkpointFile').readAsBytesSync();

    // same pin, same NUMBER of radii, one different
    final other = StudyParams(
        lat: 14.42, lon: 121.02, studyM: 400,
        radii: const [100.0, 300.0, 400.0], includePrivate: true, docs: docs);
    final r = (await StudyRun.claim(other, extractPath: '${b.studyDir}/$ownExtractFile'))!;
    r.attach();
    await r.runStage(0);
    await r.runStage(1);
    await r.runStage(2);
    expect(r.refusal, isNotNull);
    expect(r.refusal!.reason, contains('radii'));
    expect(r.stages[2], StageState.idle);
    expect(File('${b.studyDir}/$checkpointFile').readAsBytesSync(), saved,
        reason: 'nothing is discarded until the analyst says so');
    r.detach();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
