// Per-study curve splitting ("Split curved roads at their bends (depthmapX
// style)"), OFF by default so new studies match build 46's continuous
// polylines, and using build 50's 3.0 m (vehicular) / 1.5 m (walkable)
// tolerances when turned on.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/device_budget.dart';
import 'package:foreground/export_share.dart';
import 'package:foreground/models.dart';
import 'package:foreground/move_pin.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/region_study_dialog.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/screens/studies_screen.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/transfer.dart';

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

/// Builds a compact OSM extract around (_lat, _lon) containing a smooth
/// quarter-circle road anchored at both ends by real cross-streets (degree 3),
/// so junction consolidation and stub trimming keep the whole loop intact and
/// the ONLY difference between two runs is whether the curved road splits at
/// its bends.
String _curvedExtract(Directory tmp) {
  // 1 deg lat ~ 110.6 km; 0.001 deg ~ 111 m.
  const rDeg = 0.0012; // ~133 m radius arc
  final nodes = <Map<String, dynamic>>[];
  final arcIds = <int>[];
  const steps = 16;
  for (var i = 0; i <= steps; i++) {
    final th = (math.pi / 2.0) * (i / steps);
    final id = 100 + i;
    arcIds.add(id);
    nodes.add({
      'id': id,
      'lat': _lat + rDeg * math.sin(th),
      'lon': _lon + rDeg * math.cos(th),
    });
  }
  // Cross-street at start of arc (node 100, at (_lat, _lon + rDeg)):
  nodes.addAll([
    {'id': 201, 'lat': _lat - 0.0005, 'lon': _lon + rDeg - 0.0005},
    {'id': 202, 'lat': _lat - 0.0005, 'lon': _lon + rDeg + 0.0005},
    // Cross-street at end of arc (node 116, at (_lat + rDeg, _lon)):
    {'id': 301, 'lat': _lat + rDeg + 0.0005, 'lon': _lon - 0.0005},
    {'id': 302, 'lat': _lat + rDeg - 0.0005, 'lon': _lon - 0.0005},
  ]);
  final ways = [
    {
      'id': 1001,
      'nodes': arcIds,
      'tags': {'highway': 'residential', 'name': 'Crescent Way'},
    },
    {
      'id': 1002,
      'nodes': [201, 100, 202],
      'tags': {'highway': 'residential', 'name': 'East Cross'},
    },
    {
      'id': 1003,
      'nodes': [301, 116, 302],
      'tags': {'highway': 'residential', 'name': 'North Cross'},
    },
  ];
  final out = File('${tmp.path}/curved_extract.json');
  out.writeAsStringSync(
    jsonEncode({
      'osm_timestamp': '2026-12-01T00:00:00Z',
      'pin_lat': _lat,
      'pin_lon': _lon,
      'fetch_radius_m': 1000.0,
      'nodes': nodes,
      'ways': ways,
      'relations': const [],
    }),
  );
  return out.path;
}

Future<(Map<String, dynamic>, StudyResults)> _runStudy(
  String docs,
  String extract, {
  bool splitCurvedRoads = false,
  String variant = 'vehicular',
}) async {
  final p = StudyParams(
    lat: _lat,
    lon: _lon,
    studyM: 400,
    radii: const [400.0],
    includePrivate: true,
    docs: docs,
    graphVariant: variant,
    splitCurvedRoads: splitCurvedRoads,
  );
  final run = (await StudyRun.claim(p, extractPath: extract))!;
  await run.runAll();
  expect(run.stages, everyElement(StageState.done), reason: run.error ?? '');
  final meta = readStudyMeta(p.studyDir)!;
  final res = run.results!;
  await StudyRun.releaseIdle();
  return (meta, res);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() {
    containerRoot = Directory.systemTemp
        .createTempSync('curve_split_setting_root')
        .path;
    Directory(appDocs).createSync(recursive: true);
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('curve_split_setting_test');
    _mockChannels();
  });

  tearDown(() async {
    if (StudyRun.active != null) await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  group('defaults, JSON compatibility, and engine config', () {
    test('a study JSON without split_curved_roads loads as off everywhere', () {
      // 1. StudyEntry (meta.json without the field)
      final entry = StudyEntry(
        id: '14.4200_121.0200',
        dir: '/tmp/none',
        meta: const {
          'lat': _lat,
          'lon': _lon,
          'radii': [400.0, 800.0],
        },
        status: StudyStatus.complete,
        checkpoint: null,
        hasPayload: true,
      );
      expect(entry.splitCurvedRoads, isFalse);

      // 2. CloudStudy JSON without the field
      final cloud = CloudStudy.fromJson('14.4200_121.0200', const {
        'lat': _lat,
        'lon': _lon,
        'radii': [400.0, 800.0],
      })!;
      expect(cloud.splitCurvedRoads, isFalse);
      expect(cloud.toJson().containsKey('split_curved_roads'), isFalse);

      // 3. SharedPin JSON without the field
      final pin = SharedPin.tryParse(
        jsonEncode({
          'kind': 'space-syntax-pin',
          'lat': _lat,
          'lon': _lon,
          'radii': [400.0],
        }),
      )!;
      expect(pin.splitCurvedRoads, isFalse);
      expect(pin.toJson().containsKey('split_curved_roads'), isFalse);
    });

    test('cfgJson sends -1.0 when off and 3.0 / 1.5 when on', () {
      StudyParams make({bool on = false, String variant = 'vehicular'}) =>
          StudyParams(
            lat: _lat,
            lon: _lon,
            studyM: 400,
            radii: const [400.0],
            includePrivate: true,
            docs: '/x',
            graphVariant: variant,
            splitCurvedRoads: on,
          );
      Map<String, dynamic> cfg(StudyParams p) =>
          jsonDecode(p.cfgJson(const [])) as Map<String, dynamic>;

      expect(cfg(make())['simplify_tolerance_m'], -1.0);
      expect(cfg(make(variant: 'pedestrian'))['simplify_tolerance_m'], -1.0);
      expect(cfg(make(on: true))['simplify_tolerance_m'], 3.0);
      expect(
        cfg(make(on: true, variant: 'pedestrian'))['simplify_tolerance_m'],
        1.5,
      );
    });

    test('study setup wording matches the specification', () {
      expect(
        splitCurvedRoadsWords,
        'Split curved roads at their bends (depthmapX style)',
      );
      expect(
        splitCurvedRoadsSubtext,
        'Curves become several straight segments, as depthmapX counts them. '
        'Results differ from studies made without it.',
      );
    });
  });

  group('end to end through the real Rust engine', () {
    test('off keeps curved streets unsplit; on splits bends for both variants',
        () async {
      final extract = _curvedExtract(tmp);
      final docsOff = '${tmp.path}/off';
      final docsOnVeh = '${tmp.path}/on_veh';
      final docsOnPed = '${tmp.path}/on_ped';
      for (final d in [docsOff, docsOnVeh, docsOnPed]) {
        Directory(d).createSync(recursive: true);
      }

      final (metaOff, resOff) = await _runStudy(docsOff, extract);
      final (metaOnVeh, resOnVeh) = await _runStudy(
        docsOnVeh,
        extract,
        splitCurvedRoads: true,
      );
      final (metaOnPed, resOnPed) = await _runStudy(
        docsOnPed,
        extract,
        splitCurvedRoads: true,
        variant: 'pedestrian',
      );

      // Crescent Way + 2 cross-street halves on each side = 5 segments unsplit.
      expect(resOff.segments.length, 5);
      expect(resOnVeh.segments.length, greaterThan(resOff.segments.length));
      expect(resOnPed.segments.length, greaterThan(resOff.segments.length));

      expect(metaOff.containsKey('split_curved_roads'), isFalse);
      expect(metaOnVeh['split_curved_roads'], isTrue);
      expect(metaOnPed['split_curved_roads'], isTrue);

      // Exported manifest records both top-level split_curved_roads and parameters.simplify_tolerance_m.
      final manOff = jsonDecode(
        File('$docsOff/export_latest/manifest.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final manOn = jsonDecode(
        File('$docsOnVeh/export_latest/manifest.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(manOff['split_curved_roads'], isFalse);
      expect((manOff['parameters'] as Map)['simplify_tolerance_m'], -1.0);
      expect(manOn['split_curved_roads'], isTrue);
      expect((manOn['parameters'] as Map)['simplify_tolerance_m'], 3.0);
    });

    test(
      'Recompute, RunAsVariant, and MovePin carry split_curved_roads; turning it off removes it',
      () async {
        final extract = _curvedExtract(tmp);
        final docs = '${tmp.path}/life';
        Directory(docs).createSync(recursive: true);
        File(extract).copySync('$docs/extract.json');
        File('$docs/extract.meta.json').writeAsStringSync(
          jsonEncode({
            'pin_lat': _lat,
            'pin_lon': _lon,
            'fetch_radius_m': 20000.0,
          }),
        );

        final (_, resOn) = await _runStudy(
          docs,
          extract,
          splitCurvedRoads: true,
        );
        final vehDir = '$docs/studies/${studyIdOf(_lat, _lon)}';
        await recomputeAll(vehDir, docs);
        expect(readStudyMeta(vehDir)!['split_curved_roads'], isTrue);

        // RunAsVariant carries split_curved_roads over to the walkable sibling (1.5 m).
        final pedRes = await handleRerun(
          vehDir,
          docs,
          const RunAsVariant('pedestrian'),
        );
        final pedDir = '$docs/studies/${studyIdOf(_lat, _lon, 'pedestrian')}';
        expect(readStudyMeta(pedDir)!['split_curved_roads'], isTrue);
        expect(pedRes.segments.length, greaterThanOrEqualTo(resOn.segments.length));

        // MovePin carries split_curved_roads to the moved study.
        final plan = planMovedStudy(docs, vehDir, _lat + 0.002, _lon);
        expect(plan.splitCurvedRoads, isTrue);
        applyMovedStudyPlan(plan);
        expect(readStudyMeta(plan.newDir)!['split_curved_roads'], isTrue);

        // One-tap Re-run toggle switches curve splitting OFF in place, then ON again.
        final toggledOff = await handleRerun(
          vehDir,
          docs,
          const RecomputeWithCurveSplitting(false),
        );
        expect(
          readStudyMeta(vehDir)!.containsKey('split_curved_roads'),
          isFalse,
        );
        expect(toggledOff.segments.length, 5);

        final toggledOn = await handleRerun(
          vehDir,
          docs,
          const RecomputeWithCurveSplitting(true),
        );
        expect(readStudyMeta(vehDir)!['split_curved_roads'], isTrue);
        expect(toggledOn.segments.length, greaterThan(5));

        // Re-running at the original pin with splitCurvedRoads: false drops the key.
        final (_, resOff) = await _runStudy(docs, extract);
        expect(
          readStudyMeta(vehDir)!.containsKey('split_curved_roads'),
          isFalse,
        );
        expect(resOff.segments.length, 5);
      },
    );
  });

  group('sync, transfer, and export notes', () {
    test('CloudStudy, localStudy, and SharedPin round-trip split_curved_roads', () {
      CloudStudy make({required bool on}) => CloudStudy(
            id: '1_2',
            lat: 1,
            lon: 2,
            studyM: 400,
            radii: const [400.0],
            includePrivate: true,
            splitCurvedRoads: on,
            name: null,
            edits: const [],
            updated: DateTime.utc(2026, 12, 6),
          );
      final onJson = make(on: true).toJson();
      expect(onJson['split_curved_roads'], isTrue);
      expect(CloudStudy.fromJson('1_2', onJson)!.splitCurvedRoads, isTrue);

      final docs = '${tmp.path}/sync_disk';
      final dir = Directory('$docs/studies/1.0000_2.0000')
        ..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': 1.0,
          'lon': 2.0,
          'radii': [400.0],
          'include_private': true,
          'split_curved_roads': true,
          'saved': '2026-12-06T00:00:00',
        }),
      );
      expect(localStudy(docs, '1.0000_2.0000')!.splitCurvedRoads, isTrue);

      const pin = SharedPin(
        lat: 1,
        lon: 2,
        radii: [400.0],
        includePrivate: true,
        splitCurvedRoads: true,
      );
      expect(
        SharedPin.tryParse(jsonEncode(pin.toJson()))!.splitCurvedRoads,
        isTrue,
      );
    });

    test('REPRODUCE.txt and Atlas PDF notes record curve splitting clearly', () {
      final vehOn = reproduceNoteForTest(false, splitCurvedRoads: true);
      expect(vehOn, contains('--simplify-m 3'));
      expect(vehOn, contains('CURVE SPLITTING'));
      expect(vehOn, contains(splitCurvedRoadsWords));

      final pedOn = reproduceNoteForTest(
        false,
        graphVariant: 'pedestrian',
        splitCurvedRoads: true,
      );
      expect(pedOn, contains('--simplify-m 1.5'));

      final off = reproduceNoteForTest(false);
      expect(off, isNot(contains('--simplify-m')));
      expect(off, isNot(contains('CURVE SPLITTING')));

      expect(atlasCurveSplitNote(false), isEmpty);
      expect(
        atlasCurveSplitNote(true),
        contains('3 m tolerance, depthmapX style'),
      );
      expect(
        atlasCurveSplitNote(true, isPedestrian: true),
        contains('1.5 m tolerance, depthmapX style'),
      );
    });
  });

  group('UI screens', () {
    Future<void> show(
      WidgetTester t,
      Widget screen, {
      Size size = const Size(390, 1400),
    }) async {
      t.view.physicalSize = size;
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

    testWidgets('PinScreen shows label + one-line explanation, off by default, and toggles',
        (t) async {
      await show(t, const PinScreen(initialName: 'Curve check'));
      expect(find.text('Curved streets'), findsOneWidget);
      expect(find.text(splitCurvedRoadsWords), findsOneWidget);
      expect(find.text(splitCurvedRoadsSubtext), findsOneWidget);
      expect(
        find.text(
          'Current: OFF — curved roads stay continuous polylines between junctions (default)',
        ),
        findsOneWidget,
      );
      expect(find.text('Continuous curves'), findsOneWidget);

      Switch sw() =>
          t.widget<Switch>(find.byKey(const ValueKey('pin-split-curves')));
      expect(sw().value, isFalse);

      await t.ensureVisible(find.byKey(const ValueKey('pin-split-curves')));
      await t.tap(find.byKey(const ValueKey('pin-split-curves')));
      await t.pump();
      expect(sw().value, isTrue);
      expect(
        find.text(
          'Current: ON — bends split into straight segments (3 m, depthmapX style)',
        ),
        findsOneWidget,
      );
      expect(find.text('Split curves'), findsOneWidget);
    });

    testWidgets('RegionStudyDialog offers the curve-splitting switch, off by default',
        (t) async {
      bool? latest;
      const region = Region(
        id: 'r1',
        name: 'Test Region',
        south: 14.40,
        west: 121.00,
        north: 14.45,
        east: 121.05,
        created: '2026-12-01',
        source: 'overpass',
        timestamp: '2026-12-01',
        cells: 1,
        bytes: 1024,
      );
      await show(
        t,
        RegionStudyDialog(
          region: region,
          docs: tmp.path,
          countSegments: () async => 500,
          readBudget: () async => const DeviceBudget(
            availableBytes: 4 * 1024 * 1024 * 1024,
            physicalBytes: 8 * 1024 * 1024 * 1024,
            processors: 4,
            lowPower: false,
          ),
          onSplitCurvedRoadsChanged: (v) => latest = v,
        ),
      );
      final finder = find.byKey(const ValueKey('region-split-curves'));
      expect(t.widget<Switch>(finder).value, isFalse);
      await t.tap(finder);
      await t.pump();
      expect(t.widget<Switch>(finder).value, isTrue);
      expect(latest, isTrue);
    });

    testWidgets('Library card and ResultsScreen show SPLIT CURVES and cleanup rule',
        (t) async {
      final studyId = studyIdOf(_lat, _lon);
      final studyDir = Directory('$appDocs/studies/$studyId')
        ..createSync(recursive: true);
      File('${studyDir.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': _lat,
          'lon': _lon,
          'radii': [400.0],
          'saved': '2026-12-06T00:00:00',
          'name': 'Crescent study',
          'split_curved_roads': true,
        }),
      );
      File('${studyDir.path}/engine_out.json').writeAsStringSync('{}');
      File('$appDocs/onboarded').writeAsStringSync('1');

      await show(t, const StudiesScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('SPLIT CURVES'), findsOneWidget);

      final fakeResults = StudyResults(
        [
          SegmentResult(
            'seg1',
            'Crescent Way',
            'residential',
            50.0,
            true,
            const [Offset(0, 0), Offset(50, 0)],
            SegValues(
              Float64List.fromList([1.1, 0.9]),
              const {'NACH_R400': 0, 'NAIN_R400': 1},
              0,
            ),
          ),
        ],
        const ['400'],
        const {'junctions_induced': 0},
        1,
        const Rect.fromLTWH(-60, -60, 120, 120),
        const [],
        _lat,
        _lon,
        0,
        0,
      );

      // Wide ResultsScreen shows SPLIT CURVES badge, cleanup report line, and Re-run ON/OFF toggle.
      await show(
        t,
        ResultsScreen(
          results: fakeResults,
          place: '14.4200, 121.0200',
          studyName: 'Crescent study',
          studyId: studyId,
          onReRun: (req, _) async => fakeResults,
        ),
        size: const Size(1100, 800),
      );
      expect(
        find.byKey(const ValueKey('results-split-curves-badge')),
        findsOneWidget,
      );
      await t.tap(find.byTooltip('Re-run or adjust study'));
      await t.pumpAndSettle();
      expect(
        find.text('Switch curve splitting OFF & recompute'),
        findsOneWidget,
      );
      Navigator.of(navigatorKey.currentContext!).pop();
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('Cleanup report'));
      await t.tap(find.text('Cleanup report'));
      await t.pumpAndSettle();
      expect(find.text('Curved roads'), findsOneWidget);
      expect(
        find.text('Split at bends (3 m, depthmapX style)'),
        findsOneWidget,
      );

      studyDir.deleteSync(recursive: true);
    });
  });
}
