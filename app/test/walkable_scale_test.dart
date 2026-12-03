// P32 (round 42, step 0): a walkable copy at the walkable scale. A walkable
// pin study's area is its largest radius after the 2 km cap — in Run as
// walkable, in a walkable Recompute, and in Move pin — so a copy of a 10 km
// vehicular study downloads 4 km of walkable streets, not 12, and opens at
// that scale. Vehicular studies, region studies and Add radii are unchanged.
// Real engine on small fixtures (the shared map cache is the fixture, large
// enough that nothing is ever fetched); Move pin and the sheet need no engine.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/acquire.dart';
import 'package:foreground/move_pin.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/walkable_cap_dialog.dart';
import 'package:foreground/study_store.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _cell = 'test/fixtures/cell_trafalgar.json.gz';
const _lat = 14.42, _lon = 121.02;

Map<String, dynamic> _meta(String dir) =>
    jsonDecode(File('$dir/meta.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('walkable_scale_test');
    docs = '${tmp.path}/Documents';
    Directory(docs).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
        );
  });
  tearDown(() async {
    await StudyRun.releaseIdle();
    tmp.deleteSync(recursive: true);
  });

  /// The fixture as the shared map cache, claiming a 20 km fetch: whatever
  /// area a run asks for fits, so a wrong rule shows in the study's own
  /// meta.json, never as a network call.
  void putCache() {
    File(_fixture).copySync('$docs/extract.json');
    File('$docs/extract.meta.json').writeAsStringSync(
      jsonEncode({'pin_lat': _lat, 'pin_lon': _lon, 'fetch_radius_m': 20000.0}),
    );
  }

  String writeStudy(
    String variant,
    double studyM,
    List<double> radii, {
    Map<String, dynamic> extra = const {},
    bool includeRn = true,
  }) {
    final id = studyIdOf(_lat, _lon, variant);
    final dir = Directory('$docs/studies/$id')..createSync(recursive: true);
    File('${dir.path}/meta.json').writeAsStringSync(
      jsonEncode({
        'lat': _lat,
        'lon': _lon,
        'study_m': studyM,
        'radii': radii,
        'include_private': true,
        'graph_variant': variant,
        'include_rn': includeRn,
        'name': 'Test study',
        'status': 'complete',
        ...extra,
      }),
    );
    return dir.path;
  }

  double fetchOf(Map<String, dynamic> m) => fetchRadiusFor(
    (m['radii'] as List)
        .map((r) => (r as num).toDouble())
        .reduce((a, b) => a > b ? a : b),
    (m['study_m'] as num).toDouble(),
  );

  group('the rule', () {
    test('study_m = min(carried, largest radius after the cap)', () {
      expect(walkableStudyArea(10000, [400, 1000, 2000, 5000]), 2000);
      expect(walkableStudyArea(5000, [400, 800]), 800);
      expect(
        walkableStudyArea(1200, [400, 2000]),
        1200,
        reason: 'never larger than carried',
      );
      expect(
        walkableStudyArea(5000, [3000, 5000]),
        5000,
        reason: 'no radius under the cap: unchanged',
      );
    });

    test(
      'the line says what the walkable study covers, only when it shrinks',
      () {
        expect(
          walkableAreaLine(10000, [
            400,
            2000,
            5000,
          ], 'the vehicular study covers'),
          'Walkable study: 2 km around the same pin (the vehicular study covers 10 km).',
        );
        expect(walkableAreaLine(2000, [400, 2000], 'currently covers'), isNull);
        expect(
          walkableAreaLine(5000, [400, 800], 'currently covers'),
          'Walkable study: 800 m around the same pin (currently covers 5 km).',
        );
      },
    );
  });

  group('Run as walkable / vehicular', () {
    test(
      'a 10 km vehicular study with radii to R5000 gives a 2 km walkable copy',
      () async {
        if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
        putCache();
        final vdir = writeStudy('vehicular', 10000, [400, 1000, 2000, 5000]);
        await runAsVariant(vdir, docs, 'pedestrian');
        final m = _meta('$docs/studies/${studyIdOf(_lat, _lon, 'pedestrian')}');
        expect(m['study_m'], 2000.0);
        expect((m['radii'] as List).map((r) => (r as num).toDouble()), [
          400.0,
          1000.0,
          2000.0,
        ]);
        expect(m['include_rn'], isFalse);
        expect(fetchOf(m), 4000.0, reason: '4 km downloaded, not 12');
        expect(
          _meta(vdir)['study_m'],
          10000,
          reason: 'the vehicular study is untouched',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('to vehicular from a walkable study: study_m unchanged', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      putCache();
      final wdir = writeStudy('pedestrian', 5000, [400, 800], includeRn: false);
      await runAsVariant(wdir, docs, 'vehicular');
      final m = _meta('$docs/studies/${studyIdOf(_lat, _lon, 'vehicular')}');
      expect(m['study_m'], 5000.0);
      expect((m['radii'] as List).length, 2);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('Recompute', () {
    test('a walkable study with study_m 5000 becomes 2000', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      putCache();
      final wdir = writeStudy('pedestrian', 5000, [400, 800, 2000]);
      await recomputeAll(wdir, docs);
      final m = _meta(wdir);
      expect(m['study_m'], 2000.0);
      expect(m['include_rn'], isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a vehicular recompute keeps study_m', () async {
      if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
      putCache();
      final vdir = writeStudy('vehicular', 10000, [100, 250]);
      await recomputeAll(vdir, docs);
      expect(_meta(vdir)['study_m'], 10000.0);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a region study keeps its study_m (its area is its box)', () async {
      const box = (south: 51.50, west: -0.15, north: 51.55, east: -0.10);
      final r = Region(
        id: 'w',
        name: 'Westminster',
        south: box.south,
        west: box.west,
        north: box.north,
        east: box.east,
        created: '2026-09-24T00:00:00',
        source: 'overpass',
        timestamp: '2026-09-18T00:00:00Z',
        cells: 1,
        bytes: 1,
        complete: true,
        squares: 1,
      );
      final rdir = Directory('${regionsDir(docs)}/w')
        ..createSync(recursive: true);
      File('${rdir.path}/region.json')
          .writeAsStringSync(jsonEncode(r.toJson()));
      File('${rdir.path}/c5150_-15.json.gz')
          .writeAsBytesSync(File(_cell).readAsBytesSync());
      final id = regionStudyIdFor(box);
      final dir = Directory('$docs/studies/$id')..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': 51.525,
          'lon': -0.125,
          'study_m': 5000.0,
          'radii': [400.0, 800.0, 2000.0],
          'include_private': true,
          'graph_variant': 'pedestrian',
          'include_rn': false,
          'study_box': studyBoxToJson(box),
          'region_name': 'Westminster',
          'status': 'complete',
        }),
      );
      await recomputeAll(dir.path, docs);
      expect(_meta(dir.path)['study_m'], 5000.0);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('Move pin', () {
    String old(
      String variant,
      double studyM,
      List<double> radii, {
      Map<String, dynamic> extra = const {},
    }) => writeStudy(variant, studyM, radii, extra: extra);

    test('a walkable study (study_m 5000, radii to R5000) moves at 2 km, capped, the drops named', () {
      final dir = old('pedestrian', 5000, [400, 2000, 5000]);
      final plan = planMovedStudy(docs, dir, _lat + 0.01, _lon);
      expect(plan.studyM, 2000.0);
      expect(plan.radii, [400.0, 2000.0]);
      expect(plan.droppedByWalkableCap, ['R5000', 'Rn']);
      expect(plan.summary, contains('R5000'));
      expect(plan.summary, contains('Rn'));
      expect(
        plan.summary,
        contains(
          'Walkable study: 2 km around the same pin (currently covers 5 km).',
        ),
      );
      applyMovedStudyPlan(plan);
      final m = _meta(plan.newDir);
      expect(m['study_m'], 2000.0);
      expect((m['radii'] as List).every((r) => (r as num) <= 2000), isTrue);
      expect(m['include_rn'], isFalse);
    });

    test('a walkable study already at the scale says nothing about the area or the cap', () {
      final dir = writeStudy('pedestrian', 2000, [400, 2000], includeRn: false);
      final plan = planMovedStudy(docs, dir, _lat + 0.01, _lon);
      expect(plan.droppedByWalkableCap, isEmpty);
      expect(plan.areaLine, isNull);
      expect(plan.summary, isNot(contains('Walkable study')));
      expect(plan.summary, isNot(contains('left out')));
    });

    test('a vehicular study moves exactly as before', () {
      final dir = old('vehicular', 10000, [400, 2000, 5000]);
      final plan = planMovedStudy(docs, dir, _lat + 0.01, _lon);
      expect(plan.studyM, 10000.0);
      expect(plan.radii, [400.0, 2000.0, 5000.0]);
      expect(plan.droppedByWalkableCap, isEmpty);
      expect(plan.summary, isNot(contains('Walkable')));
      applyMovedStudyPlan(plan);
      expect(_meta(plan.newDir).containsKey('include_rn'), isFalse);
    });
  });

  group('the confirmation', () {
    Future<bool?> ask(
      WidgetTester t, {
      required double? studyM,
      required List<double> radii,
      required bool hasRn,
      bool sibling = true,
    }) async {
      bool? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await confirmWalkableCap(
                context,
                radii: radii,
                hasRn: hasRn,
                graphVariant: 'pedestrian',
                sibling: sibling,
                studyM: studyM,
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      return result;
    }

    testWidgets(
      'carries the line when the area shrinks, next to what the cap drops',
      (t) async {
        await ask(t, studyM: 10000, radii: [400, 2000, 5000], hasRn: true);
        expect(
          find.byKey(const ValueKey('walkable-cap-dialog')),
          findsOneWidget,
        );
        expect(
          find.textContaining('R5000 and Rn will not be computed'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Walkable study: 2 km around the same pin '
            '(the vehicular study covers 10 km).',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('on its own, when the cap drops nothing but the area shrinks', (
      t,
    ) async {
      await ask(t, studyM: 10000, radii: [400, 2000], hasRn: false);
      expect(find.byKey(const ValueKey('walkable-cap-dialog')), findsOneWidget);
      expect(
        find.textContaining('Walkable study: 2 km around the same pin'),
        findsOneWidget,
      );
      expect(find.text('Run it'), findsOneWidget);
    });

    testWidgets('absent, and no dialog at all, when the area does not shrink', (
      t,
    ) async {
      final r = await ask(t, studyM: 2000, radii: [400, 2000], hasRn: false);
      expect(find.byKey(const ValueKey('walkable-cap-dialog')), findsNothing);
      expect(r, isTrue);
    });

    testWidgets(
      'a recompute says "it covers now"; a region study (no area) says nothing',
      (t) async {
        await ask(
          t,
          studyM: 5000,
          radii: [400, 2000],
          hasRn: false,
          sibling: false,
        );
        expect(find.textContaining('(currently covers 5 km)'), findsOneWidget);
        expect(find.text('Recompute'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        final r = await ask(
          t,
          studyM: null,
          radii: [400, 2000],
          hasRn: false,
          sibling: false,
        );
        expect(find.byKey(const ValueKey('walkable-cap-dialog')), findsNothing);
        expect(r, isTrue);
      },
    );
  });

  test('Add radii still refuses a walkable radius over 2 km and is otherwise unchanged', () async {
    final wdir = writeStudy(
      'pedestrian',
      2000,
      [400],
      extra: {'graph_fp': 'x', 'engine_build': engineNumbersBuild},
    );
    expect(() => addRadii(wdir, docs, [5000.0]), throwsA(isA<Object>()));
    expect(_meta(wdir)['study_m'], 2000.0);
  });
}
