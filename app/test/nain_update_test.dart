// P31: a study computed before the owner's ruling carries NAIN as
// NC^1.2/(TD+2). The app rewrites it with the paper's (NC+2)^1.2/TD from the
// study's OWN stored NC and TD — no engine re-run. This measures how close
// that comes to a fresh engine run of the same study, rather than assuming.
//
// Method: run the study through the app's own pipeline (the paper's NAIN,
// exact doubles, in results.bin); make it look like a build-40 study (old
// formula in the NAIN column, no nain_formula stamp); update it; compare
// every NAIN, segment by segment and radius by radius, with the fresh run.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/nain.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/radii_merge.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/results_bin_io.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/study_store.dart';

double _toolkit(double nc, double td) =>
    math.pow(nc, 1.2).toDouble() / (td + 2);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() {
    root = Directory.systemTemp.createTempSync('nain_update_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
        );
  });
  tearDownAll(() => root.deleteSync(recursive: true));

  final data = '${Platform.environment['HOME']}/dev/ssa-walkable-data';
  for (final c in [
    (
      'fixture',
      '../tools/fixtures-irregular.json',
      14.42,
      121.02,
      'vehicular',
      [100.0, 250.0, 400.0],
      400.0,
    ),
    (
      'barcelona walkable',
      '$data/barcelona.json',
      41.3825,
      2.1769,
      'pedestrian',
      [400.0, 800.0, 1200.0, 2000.0],
      1200.0,
    ),
    (
      'venice walkable',
      '$data/venice.json',
      45.4371,
      12.3326,
      'pedestrian',
      [400.0, 800.0],
      1200.0,
    ),
    (
      'barcelona vehicular',
      '$data/barcelona.json',
      41.3825,
      2.1769,
      'vehicular',
      [400.0, 800.0],
      1200.0,
    ),
  ]) {
    test('${c.$1}: NAIN recomputed from stored NC and TD equals a fresh run', () async {
      if (!File(c.$2).existsSync()) {
        markTestSkipped('no extract at ${c.$2}');
        return;
      }
      final p = StudyParams(
        lat: c.$3,
        lon: c.$4,
        studyM: c.$7,
        radii: c.$6,
        includePrivate: false,
        docs: appDocs,
        graphVariant: c.$5,
        // Rn too, where it is cheap, so the no-Rn cap is not what is tested
        includeRn: c.$1 == 'fixture',
      );
      await runFullPipeline(
        p,
        File(c.$2).absolute.path,
        const [],
        exportDir: null,
      );
      saveStudy(p, const [], null);
      final dir = p.studyDir;
      expect(readStudyMeta(dir)!['nain_formula'], nainFormulaPaper);
      final fresh = readResultsBinRaw(
        File('$dir/results.bin').readAsBytesSync(),
      );

      // as build 40 left it: the old formula, and no stamp
      final old = readResultsBinRaw(File('$dir/results.bin').readAsBytesSync());
      for (final s in old.segments) {
        for (final row in s.byRadius.values) {
          row[1] = _toolkit(row[4], row[3]);
        }
      }
      writeMergedStudy(dir, old, readEngineOutHeader('$dir/engine_out.json'));
      updateStudyMeta(dir, {}, remove: const ['nain_formula']);
      expect(studyNainFormula(readStudyMeta(dir)!), nainFormulaToolkit);

      expect(updateStudyNainSync(dir), isTrue);
      expect(readStudyMeta(dir)!['nain_formula'], nainFormulaPaper);
      final updated = readResultsBinRaw(
        File('$dir/results.bin').readAsBytesSync(),
      );

      var values = 0, noValue = 0, bitDiff = 0;
      var worstRelUnsnapped = 0.0;
      for (var i = 0; i < fresh.segments.length; i++) {
        for (final r in fresh.radii) {
          final f = fresh.segments[i].byRadius[r]!,
              u = updated.segments[i].byRadius[r]!;
          if (f[1].isNaN) {
            noValue++;
            expect(u[1].isNaN, isTrue, reason: 'no value stays no value');
            continue;
          }
          values++;
          if (f[1] != u[1]) bitDiff++;
          // the same, without snapping TD back to its 1/256 grid
          final raw = nainPaper(f[4], f[3]);
          worstRelUnsnapped = math.max(
            worstRelUnsnapped,
            (raw - f[1]).abs() / f[1],
          );
        }
      }
      // ignore: avoid_print
      print(
        '${c.$1}: ${fresh.segments.length} segments x ${fresh.radii.length} radii - '
        '$values NAIN values, $noValue with no value; differing from the fresh '
        'run: $bitDiff (bit for bit); without the TD snap the worst relative '
        'difference would be ${worstRelUnsnapped.toStringAsExponential(3)}',
      );
      expect(bitDiff, 0);
      // the other four columns untouched
      for (var i = 0; i < fresh.segments.length; i++) {
        for (final r in fresh.radii) {
          final f = fresh.segments[i].byRadius[r]!,
              u = updated.segments[i].byRadius[r]!;
          for (final k in [0, 2, 3, 4]) {
            expect(u[k] == f[k] || (u[k].isNaN && f[k].isNaN), isTrue);
          }
        }
      }
      // and a second update does nothing
      expect(updateStudyNainSync(dir), isFalse);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }

  test('Add radii never merges NAIN made by two formulas', () async {
    const fixture = '../tools/fixtures-irregular.json';
    if (!File(fixture).existsSync()) {
      markTestSkipped('no fixture');
      return;
    }
    // the fixture as the shared map cache, so Add radii runs offline
    File(fixture).copySync('$appDocs/extract.json');
    File('$appDocs/extract.meta.json').writeAsStringSync(
      '{"pin_lat":14.43,"pin_lon":121.03,"fetch_radius_m":100000}',
    );
    final p = StudyParams(
      lat: 14.43,
      lon: 121.03,
      studyM: 250,
      radii: const [100.0, 250.0],
      includePrivate: false,
      docs: appDocs,
      includeRn: false,
    );
    final out = await runFullPipeline(
      p,
      '$appDocs/extract.json',
      const [],
      exportDir: null,
    );
    final fp = RegExp(r'"graph_fp":"([0-9a-f]+)"').firstMatch(out)!.group(1);
    final ofp = RegExp(r'"origins_fp":"([0-9a-f]+)"').firstMatch(out)!.group(1);
    saveStudy(p, const [], null, graphFp: fp, originsFp: ofp);
    final dir = p.studyDir;
    // as build 40 left it
    final old = readResultsBinRaw(File('$dir/results.bin').readAsBytesSync());
    for (final s in old.segments) {
      for (final row in s.byRadius.values) {
        row[1] = _toolkit(row[4], row[3]);
      }
    }
    writeMergedStudy(dir, old, readEngineOutHeader('$dir/engine_out.json'));
    updateStudyMeta(dir, {}, remove: const ['nain_formula']);

    // adding a radius (smaller than the largest: it fits the same map)
    await addRadii(dir, appDocs, const [200.0]);

    expect(readStudyMeta(dir)!['nain_formula'], nainFormulaPaper);
    final after = readResultsBinRaw(File('$dir/results.bin').readAsBytesSync());
    expect(after.radii.toSet(), {'100', '200', '250'});
    var checked = 0;
    for (final s in after.segments) {
      for (final row in s.byRadius.values) {
        final want = nainPaper(row[4], snapTotalDepth(row[3]));
        expect(
          row[1] == want || (row[1].isNaN && want.isNaN),
          isTrue,
          reason: 'every radius, old and added, carries the paper\'s NAIN',
        );
        checked++;
      }
    }
    expect(checked, after.segments.length * 3);
  }, timeout: const Timeout(Duration(minutes: 5)));

  for (final (label, stamp, want) in [
    ('a study with the paper\'s NAIN', nainFormulaPaper, nainFormulaLabel),
    (
      'a study still carrying the old NAIN',
      null,
      'the formula before build 41',
    ),
  ]) {
    testWidgets('legend under a NAIN map names the formula: $label', (t) async {
      const fixture = '../tools/fixtures-irregular.json';
      if (!File(fixture).existsSync()) return;
      final out = await t.runAsync(
        () => engine.runStudy(
          '{"pin_lat":14.42,"pin_lon":121.02,"study_radius_m":400,'
          '"radii":[250.0],"include_rn":false}',
          File(fixture).readAsStringSync(),
        ),
      );
      final res = StudyResults.parse(out!, 14.42, 121.02);
      final dir = Directory('$appDocs/studies/${studyIdFor(14.42, 121.02)}')
        ..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(
        stamp == null
            ? '{"lat":14.42,"lon":121.02}'
            : '{"lat":14.42,"lon":121.02,"nain_formula":"$stamp"}',
      );
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.leandrop0x.foreground/window'),
            (_) async => null,
          );
      await t.pumpWidget(
        MaterialApp(
          home: ResultsScreen(results: res, place: '14.4200, 121.0200'),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('results-legend-nain-note')),
        findsNothing,
        reason: 'NACH is shown first; the note is for NAIN',
      );
      await t.tap(find.text('NAIN'));
      await t.pump();
      final note = t.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('results-legend-nain-note')),
          matching: find.byType(Text),
        ),
      );
      expect(note.data, contains(want));
    });
  }
}
