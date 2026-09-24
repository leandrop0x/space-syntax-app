// P25: the results screen shows the printed atlas's legend — seven quantile
// classes, each with its value range and segment count — and it is computed
// by the SAME code, so a colour cannot mean one range on screen and another on
// a printed page. These hold the two together key by key: in the model, on the
// screen at a phone's width and at two wide ones, and (on this machine only)
// across three real walkable networks.
//
// Also here: the cleanup report, which the legend used to open, keeps a
// control of its own at every width.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/results_screen.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;
const _measures = ['NACH', 'NAIN', 'CH', 'TD', 'NC'];

const _widths = {
  'phone': Size(390, 844),
  'tablet': Size(1024, 768),
  'desktop': Size(1600, 1000),
};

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

/// One study, read both ways: as the screen reads it and as the atlas does
/// (from the payload, and from the atlas.bin sidecar the Library writes).
({StudyResults screen, AtlasData atlas, AtlasData sidecar}) _both(
  String out,
  Directory dir,
  double lat,
  double lon,
) {
  File('${dir.path}/engine_out.json').writeAsStringSync(out);
  final atlas = AtlasData.load('${dir.path}/engine_out.json', lat, lon);
  atlas.writeBinary(dir.path);
  return (
    screen: StudyResults.parse(out, lat, lon),
    atlas: atlas,
    sidecar: AtlasData.loadFor(dir.path, lat, lon),
  );
}

/// Every key: the same classes segment by segment, the same ranges value for
/// value, the same legend rows character for character.
void _expectSame(StudyResults s, AtlasData a, String label) {
  expect(s.segments.length, a.segmentCount, reason: '$label: segment order');
  for (final k in a.keys) {
    expect(
      s.quantileClasses(k),
      a.quantileClasses(k).toList(),
      reason: '$label $k: colour classes',
    );
    expect(s.classRanges(k), a.classRanges(k), reason: '$label $k: ranges');
    expect(
      atlasLegendRows(s.classRanges(k)),
      atlasLegendRows(a.classRanges(k)),
      reason: '$label $k: legend rows',
    );
  }
}

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('legend_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
  });
  tearDownAll(() => root.deleteSync(recursive: true));

  Future<String> runFixture() => engine.runStudy(
    jsonEncode({
      'pin_lat': _lat,
      'pin_lon': _lon,
      'study_radius_m': 400.0,
      'radii': [100.0, 250.0, 400.0],
      'include_rn': true,
    }),
    File(_fixture).readAsStringSync(),
  );

  test(
    'the screen\'s ranges equal AtlasData\'s, key by key (fixture)',
    () async {
      if (!File(_fixture).existsSync()) {
        markTestSkipped('no fixture at $_fixture');
        return;
      }
      final dir = Directory('${root.path}/fixture')..createSync();
      final b = _both(await runFixture(), dir, _lat, _lon);
      expect(b.atlas.keys.length, 20); // five measures x (three radii + Rn)
      _expectSame(b.screen, b.atlas, 'payload');
      _expectSame(b.screen, b.sidecar, 'atlas.bin');
      // the legend has something to show, and every class counts its segments
      for (final k in b.atlas.keys) {
        final r = b.screen.classRanges(k);
        expect(r.length, quantileClassCount);
        expect(
          r.fold<int>(0, (n, c) => n + c.count),
          b.screen.segments
              .where((s) => s.inStudy && s.values[k] != null)
              .length,
          reason: k,
        );
      }
    },
  );

  test('quantileRanges: ties never split, empty classes report zero', () {
    // 14 values, 7 classes: two per class when all differ
    final all = [for (var i = 0; i < 14; i++) i.toDouble()];
    expect(quantileRanges(all).map((c) => c.count), everyElement(2));
    // many exact zeros (dead ends' choice): they all share one class, which
    // is what keeps the legend from printing "0.000 - 0.000" three times
    final ties = [...List.filled(10, 0.0), 1.0, 2.0, 3.0, 4.0]..sort();
    final r = quantileRanges(ties);
    final zeros = r.where((c) => c.count > 0 && c.lo == 0 && c.hi == 0);
    expect(zeros.length, 1);
    expect(zeros.single.count, 10);
    expect(r.fold<int>(0, (n, c) => n + c.count), ties.length);
    expect(quantileRanges(const []).every((c) => c.count == 0), isTrue);
  });

  // The walkable networks the walkable review measured on, where they exist
  // (this machine only; elsewhere the test says it could not check).
  final data = '${Platform.environment['HOME']}/dev/ssa-walkable-data';
  for (final city in const [
    ('barcelona', 41.3825, 2.1769),
    ('venice', 45.4371, 12.3326),
    ('tokyo', 35.6595, 139.7005),
  ]) {
    test('the screen\'s ranges equal AtlasData\'s on ${city.$1} walkable '
        '(this machine only)', () async {
      final f = File('$data/${city.$1}.json');
      if (!f.existsSync()) {
        markTestSkipped('no extract at ${f.path}');
        return;
      }
      final out = await engine.runStudy(
        jsonEncode({
          'pin_lat': city.$2,
          'pin_lon': city.$3,
          'study_radius_m': 1200.0,
          'radii': [400.0, 800.0, 1200.0, 2000.0],
          'include_rn': true,
          'graph_variant': 'pedestrian',
        }),
        f.readAsStringSync(),
      );
      final dir = Directory('${root.path}/${city.$1}')..createSync();
      final b = _both(out, dir, city.$2, city.$3);
      _expectSame(b.screen, b.atlas, city.$1);
      _expectSame(b.screen, b.sidecar, '${city.$1} atlas.bin');
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  group('on screen', () {
    StudyResults? results;
    AtlasData? atlas;
    setUp(_mockChannels);

    Future<void> show(WidgetTester t, Size size) async {
      if (results == null) {
        await t.runAsync(() async {
          final dir = Directory('${root.path}/screen')..createSync();
          final b = _both(await runFixture(), dir, _lat, _lon);
          results = b.screen;
          atlas = b.atlas;
        });
      }
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: ResultsScreen(results: results!, place: '14.4200, 121.0200'),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    /// The rows the screen is showing, as the reader sees them.
    List<({int klass, String range, int count})> shownRows(WidgetTester t) {
      final rows = <({int klass, String range, int count})>[];
      for (var c = quantileClassCount - 1; c >= 0; c--) {
        final row = find.byKey(ValueKey('results-legend-row-$c'));
        if (row.evaluate().isEmpty) continue;
        final texts = t
            .widgetList<Text>(
              find.descendant(of: row, matching: find.byType(Text)),
            )
            .map((w) => w.data!)
            .toList();
        rows.add((klass: c, range: texts[0], count: int.parse(texts[1])));
      }
      return rows;
    }

    Future<void> tapAndSettle(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pump(const Duration(milliseconds: 100));
    }

    for (final w in _widths.entries) {
      testWidgets('${w.key} (${w.value.width.round()} px): every measure and '
          'radius shows AtlasData\'s legend', (t) async {
        if (!File(_fixture).existsSync()) return;
        await show(t, w.value);
        final wide = w.value.width >= 700;
        final rowsFinder = find.byKey(const ValueKey('results-legend-rows'));
        if (!wide) {
          // folded on a phone until asked for
          expect(rowsFinder, findsNothing);
          await tapAndSettle(
            t,
            find.byKey(const ValueKey('results-legend-toggle')),
          );
        }
        expect(rowsFinder, findsOneWidget);
        expect(find.text(atlasLegendTitle), findsOneWidget);
        for (final m in _measures) {
          await tapAndSettle(t, find.text(m));
          for (final r in results!.radii) {
            await tapAndSettle(t, find.text('R$r'));
            final key = '${m}_R$r';
            expect(shownRows(t), isNotEmpty, reason: '${w.key} $key');
            expect(
              shownRows(t),
              atlasLegendRows(atlas!.classRanges(key)),
              reason: '${w.key} $key',
            );
          }
        }
        expect(t.takeException(), isNull);
      });

      testWidgets('${w.key} (${w.value.width.round()} px): the cleanup report '
          'has its own control', (t) async {
        if (!File(_fixture).existsSync()) return;
        await show(t, w.value);
        final button = w.value.width >= 700
            ? find.byKey(const ValueKey('results-cleanup-report'))
            : find.byTooltip('Cleanup report');
        expect(button, findsOneWidget);
        await tapAndSettle(t, button);
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('Network cleanup'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  });
}
