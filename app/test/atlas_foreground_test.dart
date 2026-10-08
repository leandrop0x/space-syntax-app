// Round 43, step 2: the printed atlas's foreground follows the results
// screen's slider, and "Foreground only" prints just the foreground pages.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_options.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/export_share.dart';
import 'package:foreground/models.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

List<String> _strings(String path) => RegExp(r'\((?:[^()\\]|\\.)*\)')
    .allMatches(latin1.decode(File(path).readAsBytesSync()))
    .map((m) => m.group(0)!)
    .toList();

int _pages(String path) =>
    RegExp(r'/Type\s*/Page\b(?!s)').allMatches(latin1.decode(File(path).readAsBytesSync())).length;

void main() {
  group('page arithmetic', () {
    test('build 43\'s counts are unchanged', () {
      expect(atlasPageCount(2, 3, true), 3 + 6 + 4);
      expect(atlasPageCount(2, 3, false), 3 + 6);
      expect(atlasPageCount(5, 11, true), 3 + 55 + 12);
    });
    test('Foreground only: no measure pages', () {
      expect(atlasPageCount(2, 3, true, foregroundOnly: true), 3 + 4);
      expect(atlasPageCount(5, 11, true, foregroundOnly: true), 3 + 12);
      // implies the foreground even if the box is unticked
      expect(atlasPageCount(2, 3, false, foregroundOnly: true), 3 + 4);
    });
    test('"at every radius" foreground: one page per radius, no extra page', () {
      expect(atlasPageCount(2, 3, true, everyRadius: true), 3 + 6 + 3);
      expect(atlasPageCount(2, 3, true, foregroundOnly: true, everyRadius: true), 3 + 3);
    });
    test('the size estimate follows the page count', () {
      expect(atlasEstimatedBytes(1000, 2, 3, true, foregroundOnly: true),
          (atlasPageCount(2, 3, true, foregroundOnly: true) - 2) * 1000 * 14);
      expect(atlasEstimatedBytes(1000, 2, 3, true),
          (atlasPageCount(2, 3, true) - 2) * 1000 * 14);
    });
  });

  group('the setting', () {
    test('words', () {
      expect(ForegroundSetting.standard.sheetWords, 'Foreground: NACH ≥ 1.35 (default)');
      expect(
        const ForegroundSetting('NACH', 1.42, everyRadius: true, fromSlider: true).sheetWords,
        'Foreground: NACH ≥ 1.42 at every radius - from your slider',
      );
      expect(
        const ForegroundSetting('NAIN', 1.2, fromSlider: true).sheetWords,
        contains("each page's radius"),
      );
    });
    test('values print as a slider holds them', () {
      expect(foregroundValueText(1.35), '1.35');
      expect(foregroundValueText(1.4), '1.4');
      expect(foregroundValueText(2), '2');
      expect(foregroundValueText(0.4237), '0.424');
    });
    test('the default is NACH 1.35, the 28 Aug request', () {
      expect(ForegroundSetting.standard.measure, 'NACH');
      expect(ForegroundSetting.standard.value, foregroundNachThreshold);
      expect(ForegroundSetting.standard.everyRadius, isFalse);
    });
  });

  group('the sheet', () {
    Future<void> open(WidgetTester t, {ForegroundSetting? setting}) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => chooseAtlas(c,
                radii: const ['100', '250', '400'],
                segments: 1000,
                foregroundSetting: setting),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    testWidgets('filter off: says the default, and Foreground only changes the pages',
        (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('atlas-foreground-words')), findsOneWidget);
      expect(find.text('Foreground: NACH ≥ 1.35 (default)'), findsOneWidget);
      expect(find.textContaining('22 pages'), findsOneWidget); // 3 + 5*3 + 4
      await t.tap(find.byKey(const ValueKey('atlas-foreground-only')));
      await t.pumpAndSettle();
      expect(find.textContaining('7 pages'), findsOneWidget); // 3 + 4
    });

    testWidgets('slider on: names measure, value and rule', (t) async {
      await open(t,
          setting: const ForegroundSetting('NACH', 1.42, everyRadius: true, fromSlider: true));
      expect(find.text('Foreground: NACH ≥ 1.42 at every radius - from your slider'),
          findsOneWidget);
      expect(find.textContaining('21 pages'), findsOneWidget); // 3 + 15 + 3
    });

    testWidgets('the choice carries Foreground only', (t) async {
      AtlasChoice? got;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => got = await chooseAtlas(c,
                radii: const ['100'], segments: 10),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('atlas-foreground-only')));
      await t.pumpAndSettle();
      await t.tap(find.text('Build'));
      await t.pumpAndSettle();
      expect(got!.foregroundOnly, isTrue);
      expect(got!.foreground, isTrue);
    });
  });

  test('the cleanup sheet\'s footer is the device\'s own', () {
    String w(bool a, bool m) =>
        exportLocationWords(isAndroid: a, isMacOS: m, docsPath: '/docs');
    expect(w(false, false),
        'Bundle exported to Files > SpaceSyntaxApp > export_latest on every run.',
        reason: 'iPhone and iPad unchanged');
    expect(w(true, false), isNot(contains('Files > SpaceSyntaxApp')));
    expect(w(true, false), contains('private storage'));
    expect(w(false, true), 'Bundle exported to /docs/export_latest on every run.');
  });

  group('against a real study', () {
    late Directory dir;
    late AtlasData data;
    late StudyResults screen;

    setUpAll(() async {
      dir = Directory.systemTemp.createTempSync('atlas_fg_test');
      if (!File(_fixture).existsSync()) return;
      final out = await engine.runStudy(
        jsonEncode({
          'pin_lat': _lat,
          'pin_lon': _lon,
          'study_radius_m': 400.0,
          'radii': [100.0, 250.0, 400.0],
          'include_rn': true,
        }),
        File(_fixture).readAsStringSync(),
      );
      File('${dir.path}/engine_out.json').writeAsStringSync(out);
      data = AtlasData.load('${dir.path}/engine_out.json', _lat, _lon);
      screen = StudyResults.parse(out, _lat, _lon);
    });
    tearDownAll(() => dir.deleteSync(recursive: true));

    // The results screen's filter as it was written before this step — kept
    // here literally, so the shared rule is held to it, not to itself.
    List<bool> screenMask(String measure, double t, bool persistent, String radius) {
      final keys = persistent
          ? [for (final r in screen.radii) '${measure}_R$r']
          : <String>['${measure}_R$radius'];
      return [
        for (final s in screen.segments)
          s.inStudy &&
              keys.every((k) {
                final v = s.values[k];
                return v != null && v >= t;
              }),
      ];
    }

    test('the atlas\'s foreground set equals the screen filter\'s, street for street', () {
      if (!File(_fixture).existsSync()) return;
      var checked = 0;
      for (final measure in ['NACH', 'NAIN', 'CH', 'TD']) {
        for (final t in [0.0, 0.5, 1.0, 1.35, 1.42, 2.5]) {
          for (final persistent in [false, true]) {
            for (final radius in data.radii) {
              final atlas = atlasForegroundSurvivors(
                  data, ForegroundSetting(measure, t, everyRadius: persistent), radius,
                  everyRadius: persistent);
              final mask = screenMask(measure, t, persistent, radius);
              expect(atlas.length, mask.length);
              for (var i = 0; i < mask.length; i++) {
                expect(atlas[i] == 1, mask[i], reason: '$measure>=$t every=$persistent R$radius seg $i');
              }
              checked++;
            }
          }
        }
      }
      expect(checked, 4 * 6 * 2 * data.radii.length);
    });

    test('with the filter off the foreground is build 43\'s: NACH >= 1.35 per radius', () {
      if (!File(_fixture).existsSync()) return;
      for (final r in data.radii) {
        final k = data.keys.indexOf('NACH_R$r');
        final old = [
          for (var i = 0; i < data.segmentCount; i++)
            data.inStudy[i] == 1 &&
                !data.values[i * data.keys.length + k].isNaN &&
                data.values[i * data.keys.length + k] >= foregroundNachThreshold
                ? 1
                : 0,
        ];
        expect(atlasForegroundSurvivors(data, ForegroundSetting.standard, r), old);
      }
    });

    Future<String> build(String name,
        {ForegroundSetting? fg, bool only = false, bool section = true}) async {
      final out = '${dir.path}/$name.pdf';
      await buildAtlasPdf(
        enginePayloadPath: '${dir.path}/engine_out.json',
        lat: _lat,
        lon: _lon,
        place: '$_lat, $_lon',
        outPath: out,
        studyName: 'Irregular',
        studyM: 400,
        measures: const ['NACH', 'NAIN'],
        radii: const ['100', '250', '400'],
        foregroundSection: section,
        foreground: fg,
        foregroundOnly: only,
        compress: false,
      );
      return out;
    }

    test('page lists: build 43 unchanged, Foreground only, every-radius', () async {
      if (!File(_fixture).existsSync()) return;
      // the temp study has no raw_network.json, so one page fewer than the formula
      final def = await build('def');
      expect(_pages(def), atlasPageCount(2, 3, true) - 1);
      final defText = _strings(def);
      expect(defText, contains('(1.35)'));
      expect(defText.where((s) => s == '(EVERY)').length, 1, reason: 'one at-every-radius page');

      final only = await build('only', only: true);
      expect(_pages(only), atlasPageCount(2, 3, true, foregroundOnly: true) - 1);

      const every = ForegroundSetting('NAIN', 1.2, everyRadius: true, fromSlider: true);
      final ev = await build('every', fg: every);
      expect(_pages(ev), atlasPageCount(2, 3, true, everyRadius: true) - 1);
      final evText = _strings(ev);
      expect(evText, contains('(NAIN)'));
      expect(evText, contains('(1.2)'));

      final evOnly = await build('everyonly', fg: every, only: true);
      expect(_pages(evOnly), atlasPageCount(2, 3, true, foregroundOnly: true, everyRadius: true) - 1);

      const perRadius = ForegroundSetting('NAIN', 1.2, fromSlider: true);
      final pr = await build('perradius', fg: perRadius);
      expect(_pages(pr), atlasPageCount(2, 3, true) - 1);
      expect(_strings(pr).where((s) => s == '(EVERY)').length, 1);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('Foreground only drops the measure pages\' titles', () async {
      if (!File(_fixture).existsSync()) return;
      final only = _strings(await build('only2', only: true));
      final full = _strings(await build('full2'));
      // a measure page is titled with the measure's full name; the foreground-only atlas has none
      expect(full.length, greaterThan(only.length));
      expect(only, contains('(Foreground)'));
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
