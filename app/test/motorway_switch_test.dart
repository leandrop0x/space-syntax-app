// P33 (round 42, step 1): "Leave out motorways, expressways, tollways". A
// vehicular-only switch, off by default, carried like Include private roads:
// the pin screen, a re-run, meta.json, the sync recipe, a shared pin, Move
// pin, the Library card, the atlas footer and REPRODUCE.txt. The engine's
// own tag rules are tested in core/ss-core (osm.rs); here the app's carrying,
// end to end through the real engine on the irregular fixture with a few
// ways tagged as tollways.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/export_share.dart';
import 'package:foreground/move_pin.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/studies_screen.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/transfer.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/window'),
    (_) async => null,
  );
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/cloud'),
    (_) async => false,
  );
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/device'),
    (_) async => null,
  );
  m.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

/// The fixture with its first [n] ways tagged [tags] on top of residential:
/// the same streets, so the only difference between two runs is the switch.
String _tagged(Directory tmp, int n, Map<String, String> tags) {
  final d =
      jsonDecode(File(_fixture).readAsStringSync()) as Map<String, dynamic>;
  final ways = d['ways'] as List;
  for (var i = 0; i < n; i++) {
    (ways[i]['tags'] as Map<String, dynamic>).addAll(tags);
  }
  final out = File(
    '${tmp.path}/tagged_${tags.keys.first}_${tags.values.first}_$n.json',
  );
  out.writeAsStringSync(jsonEncode(d));
  return out.path;
}

Future<(Map<String, dynamic>, int)> _run(
  String docs,
  String extract, {
  bool excludeMotorways = false,
  String variant = 'vehicular',
}) async {
  final p = StudyParams(
    lat: _lat,
    lon: _lon,
    studyM: 400,
    radii: const [100.0, 250.0],
    includePrivate: true,
    docs: docs,
    graphVariant: variant,
    excludeMotorways: excludeMotorways,
  );
  final run = (await StudyRun.claim(p, extractPath: extract))!;
  await run.runAll();
  expect(run.stages, everyElement(StageState.done), reason: run.error ?? '');
  final meta = readStudyMeta(p.studyDir)!;
  final n = run.results!.segments.length;
  await StudyRun.releaseIdle();
  return (meta, n);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() {
    containerRoot = Directory.systemTemp
        .createTempSync('motorway_switch_root')
        .path;
    Directory(appDocs).createSync(recursive: true);
  });
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('motorway_switch_test');
    _mockChannels();
  });
  tearDown(() async {
    // only when a run exists: releasing starts an isolate, which a widget
    // test's tear-down cannot wait on
    if (StudyRun.active != null) await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  group('config and meta.json', () {
    test('the switch is written to the engine config only when on, only for vehicular', () {
      StudyParams p({bool on = false, String v = 'vehicular'}) => StudyParams(
        lat: 1,
        lon: 2,
        studyM: 400,
        radii: const [400.0],
        includePrivate: true,
        docs: '/x',
        graphVariant: v,
        excludeMotorways: on,
      );
      Map<String, dynamic> cfg(StudyParams x) =>
          jsonDecode(x.cfgJson(const [])) as Map<String, dynamic>;
      expect(
        cfg(p()).containsKey('exclude_motorways'),
        isFalse,
        reason: 'off: config as it always was',
      );
      expect(cfg(p(on: true))['exclude_motorways'], isTrue);
      expect(
        cfg(p(on: true, v: 'pedestrian')).containsKey('exclude_motorways'),
        isFalse,
        reason: 'walkable already leaves them out',
      );
    });

    test('the wording is exactly the owner\'s', () {
      expect(motorwaySwitchWords, 'Leave out motorways, expressways, tollways');
    });
  });

  group('end to end through the real engine', () {
    for (final (label, tags) in [
      ('toll=yes', {'toll': 'yes'}),
      ('motorroad=yes', {'motorroad': 'yes'}),
      ('expressway=yes', {'expressway': 'yes'}),
      ('highway=motorway', {'highway': 'motorway'}),
      // a trunk walkers are forbidden on counts as an expressway
      (
        'trunk closed to walkers and cyclists',
        {'highway': 'trunk', 'foot': 'no', 'bicycle': 'no'},
      ),
    ]) {
      test(
        '$label leaves those ways out when on, and changes nothing when off',
        () async {
          if (!File(_fixture).existsSync()) {
            return markTestSkipped('no fixture');
          }
          final extract = _tagged(tmp, 12, tags);
          final docsOff = '${tmp.path}/off',
              docsOn = '${tmp.path}/on',
              docsPlain = '${tmp.path}/plain';
          for (final d in [docsOff, docsOn, docsPlain]) {
            Directory(d).createSync(recursive: true);
          }
          final (metaOff, nOff) = await _run(docsOff, extract);
          final (metaOn, nOn) = await _run(
            docsOn,
            extract,
            excludeMotorways: true,
          );
          final (_, nPlain) = await _run(
            docsPlain,
            File(_fixture).absolute.path,
          );
          expect(nOn, lessThan(nOff), reason: 'the tagged ways are gone');
          expect(
            nOff,
            nPlain,
            reason: 'off: the tagging alone changes nothing',
          );
          expect(metaOn['exclude_motorways'], isTrue);
          expect(metaOff.containsKey('exclude_motorways'), isFalse);
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }

    test(
      'a trunk closed to walkers only (foot=no, bicycle open) is kept',
      () async {
        if (!File(_fixture).existsSync()) {
          return markTestSkipped('no fixture');
        }
        final extract = _tagged(tmp, 12, {'highway': 'trunk', 'foot': 'no'});
        final a = '${tmp.path}/a', b = '${tmp.path}/b';
        Directory(a).createSync(recursive: true);
        Directory(b).createSync(recursive: true);
        final (_, nOff) = await _run(a, extract);
        final (_, nOn) = await _run(b, extract, excludeMotorways: true);
        expect(nOn, nOff);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('plain trunk is kept', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      final extract = _tagged(tmp, 12, {'highway': 'trunk'});
      final a = '${tmp.path}/a', b = '${tmp.path}/b';
      Directory(a).createSync(recursive: true);
      Directory(b).createSync(recursive: true);
      final (_, nOff) = await _run(a, extract);
      final (_, nOn) = await _run(b, extract, excludeMotorways: true);
      expect(nOn, nOff);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a walkable run ignores the switch and does not record it', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      final extract = _tagged(tmp, 12, {'toll': 'yes'});
      final a = '${tmp.path}/a', b = '${tmp.path}/b';
      Directory(a).createSync(recursive: true);
      Directory(b).createSync(recursive: true);
      final (_, nOff) = await _run(a, extract, variant: 'pedestrian');
      final (metaOn, nOn) = await _run(
        b,
        extract,
        variant: 'pedestrian',
        excludeMotorways: true,
      );
      expect(nOn, nOff);
      expect(metaOn.containsKey('exclude_motorways'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Recompute keeps the switch; turning it off again removes it from meta.json', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      final extract = _tagged(tmp, 12, {'toll': 'yes'});
      final docs = '${tmp.path}/d';
      Directory(docs).createSync(recursive: true);
      File(extract).copySync('$docs/extract.json');
      File('$docs/extract.meta.json').writeAsStringSync(
        jsonEncode({
          'pin_lat': _lat,
          'pin_lon': _lon,
          'fetch_radius_m': 20000.0,
        }),
      );
      final (_, nOn) = await _run(docs, extract, excludeMotorways: true);
      final dir = studyIdOf(_lat, _lon);
      await recomputeAll('$docs/studies/$dir', docs);
      final m = readStudyMeta('$docs/studies/$dir')!;
      expect(
        m['exclude_motorways'],
        isTrue,
        reason: 'a re-run is the same study',
      );
      // a fresh run with the switch off over the same folder drops the key
      final (_, nOff) = await _run(docs, extract);
      expect(
        readStudyMeta('$docs/studies/$dir')!.containsKey('exclude_motorways'),
        isFalse,
      );
      expect(nOff, greaterThan(nOn));
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('carried like Include private roads', () {
    CloudStudy cloud({bool on = false}) => CloudStudy(
      id: '1_2',
      lat: 1,
      lon: 2,
      studyM: 400,
      radii: const [400.0],
      includePrivate: true,
      excludeMotorways: on,
      name: null,
      edits: const [],
      updated: DateTime.utc(2026, 10, 1),
    );

    test('the sync recipe round-trips it, and an unset one stays absent', () {
      expect(cloud(on: true).toJson()['exclude_motorways'], isTrue);
      expect(cloud().toJson().containsKey('exclude_motorways'), isFalse);
      expect(
        CloudStudy.fromJson('1_2', cloud(on: true).toJson())!.excludeMotorways,
        isTrue,
      );
      expect(
        CloudStudy.fromJson('1_2', cloud().toJson())!.excludeMotorways,
        isFalse,
      );
      // a recipe from build 42 or earlier has no such key: off
      expect(
        CloudStudy.fromJson('1_2', {
          'lat': 1,
          'lon': 2,
          'radii': [400],
        })!.excludeMotorways,
        isFalse,
      );
    });

    test('a study read from disk puts it in its recipe', () {
      final docs = '${tmp.path}/s';
      final dir = Directory('$docs/studies/1.0000_2.0000')
        ..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': 1.0,
          'lon': 2.0,
          'radii': [400.0],
          'include_private': true,
          'exclude_motorways': true,
          'saved': '2026-10-01T00:00:00',
        }),
      );
      expect(localStudy(docs, '1.0000_2.0000')!.excludeMotorways, isTrue);
    });

    test('a shared pin carries it', () {
      const pin = SharedPin(
        lat: 1,
        lon: 2,
        radii: [400.0],
        includePrivate: true,
        excludeMotorways: true,
      );
      expect(
        SharedPin.tryParse(jsonEncode(pin.toJson()))!.excludeMotorways,
        isTrue,
      );
      const plain = SharedPin(
        lat: 1,
        lon: 2,
        radii: [400.0],
        includePrivate: true,
      );
      expect(plain.toJson().containsKey('exclude_motorways'), isFalse);
    });

    test('Move pin carries it to the moved study, vehicular only', () {
      final docs = '${tmp.path}/m';
      String write(String variant, bool on) {
        final id = studyIdOf(_lat, _lon, variant);
        final d = Directory('$docs/studies/$id')..createSync(recursive: true);
        File('${d.path}/meta.json').writeAsStringSync(
          jsonEncode({
            'lat': _lat,
            'lon': _lon,
            'study_m': 800.0,
            'radii': [400.0, 800.0],
            'include_private': true,
            'graph_variant': variant,
            if (on) 'exclude_motorways': true,
            'status': 'complete',
          }),
        );
        return d.path;
      }

      final plan = planMovedStudy(
        docs,
        write('vehicular', true),
        _lat + 0.01,
        _lon,
      );
      expect(plan.excludeMotorways, isTrue);
      applyMovedStudyPlan(plan);
      expect(readStudyMeta(plan.newDir)!['exclude_motorways'], isTrue);
      final ped = planMovedStudy(
        docs,
        write('pedestrian', true),
        _lat + 0.02,
        _lon,
      );
      expect(ped.excludeMotorways, isFalse);
    });

    test('the study entry reads it', () {
      final e = StudyEntry(
        id: 'x',
        dir: '/x',
        meta: const {'lat': 1, 'lon': 2, 'exclude_motorways': true},
        status: StudyStatus.complete,
        checkpoint: null,
        hasPayload: true,
      );
      expect(e.excludeMotorways, isTrue);
    });
  });

  group('what the analyst reads', () {
    test(
      'REPRODUCE.txt names the switch and the command carries --no-motorways',
      () {
        final on = reproduceNoteForTest(false, excludeMotorways: true);
        expect(on, contains('--no-motorways'));
        expect(on, contains('Leave out motorways, expressways, tollways'));
        final off = reproduceNoteForTest(false);
        expect(off, isNot(contains('--no-motorways')));
        expect(off, isNot(contains('MOTORWAYS LEFT OUT')));
        // walkable never carries it
        expect(
          reproduceNoteForTest(
            false,
            graphVariant: 'pedestrian',
            excludeMotorways: true,
          ),
          isNot(contains('--no-motorways')),
        );
      },
    );

    test('the atlas footer says so, only when on', () {
      expect(
        atlasMotorwayNote(true),
        contains('Motorways, expressways and tollways left out'),
      );
      expect(atlasMotorwayNote(false), isEmpty);
    });
  });

  group('screens', () {
    Future<void> show(WidgetTester t, Widget screen) async {
      t.view.physicalSize = const Size(390, 1400);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: screen,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets(
      'the pin screen: the owner\'s wording, off by default, hidden for walkable',
      (t) async {
        await show(t, const PinScreen(initialName: 'test'));
        expect(
          find.text('Leave out motorways, expressways, tollways'),
          findsOneWidget,
        );
        Switch sw() => t.widget<Switch>(
          find.byKey(const ValueKey('pin-exclude-motorways')),
        );
        expect(sw().value, isFalse);
        await t.ensureVisible(
          find.byKey(const ValueKey('pin-exclude-motorways')),
        );
        await t.tap(find.byKey(const ValueKey('pin-exclude-motorways')));
        await t.pump();
        expect(sw().value, isTrue);
        await t.tap(find.text('Everything walkable'));
        await t.pump();
        expect(
          find.byKey(const ValueKey('pin-exclude-motorways')),
          findsNothing,
        );
        expect(
          find.text('Leave out motorways, expressways, tollways'),
          findsNothing,
        );
      },
    );

    testWidgets('a study carrying the switch opens the pin screen with it on', (
      t,
    ) async {
      await show(
        t,
        const PinScreen(initialName: 'test', initialExcludeMotorways: true),
      );
      expect(
        t
            .widget<Switch>(find.byKey(const ValueKey('pin-exclude-motorways')))
            .value,
        isTrue,
      );
    });

    testWidgets('the Library card says so', (t) async {
      final d = Directory('$appDocs/studies/14.5547_121.0244')
        ..createSync(recursive: true);
      File('${d.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': 14.5547,
          'lon': 121.0244,
          'radii': [400.0],
          'saved': '2026-09-01T00:00:00',
          'name': 'No motorways',
          'exclude_motorways': true,
        }),
      );
      File('${d.path}/engine_out.json').writeAsStringSync('{}');
      File('$appDocs/onboarded').writeAsStringSync('1');
      await show(t, const StudiesScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('NO MOTORWAYS'), findsOneWidget);
      d.deleteSync(recursive: true);
    });
  });
}
