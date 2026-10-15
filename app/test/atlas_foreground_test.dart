// Round 43, step 2: the printed atlas's foreground follows the results
// screen's slider, and "Foreground only" prints just the foreground pages.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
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
    test('filter on: the counts are step 2\'s', () {
      expect(atlasPageCount(2, 3, true), 3 + 6 + 4);
      expect(atlasPageCount(5, 11, true), 3 + 55 + 12);
    });
    test('filter off: no foreground pages, and Foreground only is ignored', () {
      expect(atlasPageCount(2, 3, false), 3 + 6);
      expect(atlasPageCount(5, 11, false), 3 + 55);
      expect(atlasPageCount(2, 3, false, foregroundOnly: true), 3 + 6);
    });
    test('Foreground only (filter on): no measure pages', () {
      expect(atlasPageCount(2, 3, true, foregroundOnly: true), 3 + 4);
      expect(atlasPageCount(5, 11, true, foregroundOnly: true), 3 + 12);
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
      expect(
        const ForegroundSetting('NACH', 1.42, everyRadius: true).sheetWords,
        'Foreground: NACH ≥ 1.42 at every radius - from your slider',
      );
      expect(
        const ForegroundSetting('NAIN', 1.2).sheetWords,
        contains("each page's radius"),
      );
    });
    test('the atlas PDF says >=, the screen keeps ≥', () {
      const s = ForegroundSetting('NACH', 1.42, everyRadius: true);
      expect(s.rule, 'NACH ≥ 1.42 at every radius');
      expect(s.pdfRule, 'NACH >= 1.42 at every radius');
      expect(s.pdfRule, isNot(contains('≥')));
    });
    test('values print as a slider holds them', () {
      expect(foregroundValueText(1.35), '1.35');
      expect(foregroundValueText(1.4), '1.4');
      expect(foregroundValueText(2), '2');
      expect(foregroundValueText(0.4237), '0.424');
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

    testWidgets('filter off: no foreground pages, Foreground only greyed, with the line',
        (t) async {
      await open(t);
      expect(find.text(atlasForegroundOffWords), findsOneWidget);
      expect(atlasForegroundOffWords,
          'Switch on the Foreground filter on the results screen to add foreground pages.');
      final only = t.widget<SwitchListTile>(find.byKey(const ValueKey('atlas-foreground-only')));
      expect(only.onChanged, isNull, reason: 'greyed: it cannot be switched on');
      expect(only.value, isFalse);
      expect(find.text('Foreground network'), findsNothing);
      expect(find.textContaining('(default)'), findsNothing);
      expect(find.textContaining('1.35'), findsNothing);
      expect(find.textContaining('18 pages'), findsOneWidget); // 3 + 5*3, no foreground
    });

    testWidgets('filter off: Build carries no foreground', (t) async {
      AtlasChoice? got;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async =>
                got = await chooseAtlas(c, radii: const ['100'], segments: 10),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text('Build'));
      await t.pumpAndSettle();
      expect(got!.foreground, isFalse);
      expect(got!.foregroundOnly, isFalse);
    });

    testWidgets('filter on (per radius): words, and Foreground only changes the pages',
        (t) async {
      await open(t, setting: const ForegroundSetting('NAIN', 1.2));
      expect(find.byKey(const ValueKey('atlas-foreground-words')), findsOneWidget);
      expect(find.textContaining("each page's radius - from your slider"), findsOneWidget);
      expect(find.textContaining('22 pages'), findsOneWidget); // 3 + 5*3 + 4
      final only = t.widget<SwitchListTile>(find.byKey(const ValueKey('atlas-foreground-only')));
      expect(only.onChanged, isNotNull);
      await t.tap(find.byKey(const ValueKey('atlas-foreground-only')));
      await t.pumpAndSettle();
      expect(find.textContaining('7 pages'), findsOneWidget); // 3 + 4
    });

    testWidgets('filter on (every radius): names measure, value and rule', (t) async {
      await open(t,
          setting: const ForegroundSetting('NACH', 1.42, everyRadius: true));
      expect(find.text('Foreground: NACH ≥ 1.42 at every radius - from your slider'),
          findsOneWidget);
      expect(find.textContaining('21 pages'), findsOneWidget); // 3 + 15 + 3
    });

    testWidgets('filter on: the choice carries Foreground only', (t) async {
      AtlasChoice? got;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => got = await chooseAtlas(c,
                radii: const ['100'],
                segments: 10,
                foregroundSetting: const ForegroundSetting('NACH', 1.4)),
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

    Future<String> build(String name,
        {ForegroundSetting? fg, bool only = false}) async {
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
        foregroundSection: fg != null,
        foreground: fg,
        foregroundOnly: only,
        compress: false,
      );
      return out;
    }

    test('filter off: no foreground pages, page count = the formula', () async {
      if (!File(_fixture).existsSync()) return;
      // the temp study has no raw-network page, so one page fewer than the formula
      final off = await build('off');
      expect(_pages(off), atlasPageCount(2, 3, false) - 1);
      final t = _strings(off);
      expect(t.where((s) => s == '(Foreground)'), isEmpty);
      expect(t.where((s) => s == '(EVERY)'), isEmpty);
      expect(t, isNot(contains('(1.35)')));
      // "Foreground only" with no filter has nothing to print: ignored
      final offOnly = await build('offonly', only: true);
      expect(_pages(offOnly), atlasPageCount(2, 3, false) - 1);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('filter on: the same page list as step 2', () async {
      if (!File(_fixture).existsSync()) return;
      const perRadius = ForegroundSetting('NAIN', 1.2);
      final pr = await build('perradius', fg: perRadius);
      expect(_pages(pr), atlasPageCount(2, 3, true) - 1);
      final prText = _strings(pr);
      expect(prText.where((s) => s == '(EVERY)').length, 1);
      expect(prText, contains('(NAIN)'));
      expect(prText, contains('(1.2)'));
      expect(prText, contains('(>=)'));

      final only = await build('only', fg: perRadius, only: true);
      expect(_pages(only), atlasPageCount(2, 3, true, foregroundOnly: true) - 1);

      const every = ForegroundSetting('NAIN', 1.2, everyRadius: true);
      final ev = await build('every', fg: every);
      expect(_pages(ev), atlasPageCount(2, 3, true, everyRadius: true) - 1);

      final evOnly = await build('everyonly', fg: every, only: true);
      expect(_pages(evOnly),
          atlasPageCount(2, 3, true, foregroundOnly: true, everyRadius: true) - 1);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the atlas PDF never prints "≥"', () async {
      if (!File(_fixture).existsSync()) return;
      final text = latin1.decode(File(await build('ge',
              fg: const ForegroundSetting('NACH', 1.4, everyRadius: true)))
          .readAsBytesSync());
      expect(text.contains('\u2265'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the detector sees a missing character (so a clean run means something)', () async {
      final captured = <String>[];
      final oldDebugPrint = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) captured.add(m);
      };
      try {
        await runZoned(() async {
          final doc = pw.Document(compress: false);
          doc.addPage(pw.Page(build: (c) => pw.Text('NACH \u2265 1.4')));
          await doc.save();
        }, zoneSpecification: ZoneSpecification(print: (a, b, c, line) => captured.add(line)));
      } finally {
        debugPrint = oldDebugPrint;
      }
      expect(captured.where((l) => l.contains('Unable to find a font')), isNotEmpty);
    });

    test('a full atlas, every page kind, prints no font warning', () async {
      if (!File(_fixture).existsSync()) return;
      // a raw-network page needs the file the app keeps beside the study
      File('${dir.path}/raw_network.json').writeAsStringSync(jsonEncode({
        'lines': [
          [[0.0, 0.0], [50.0, 50.0]],
          [[50.0, 50.0], [90.0, 10.0]],
        ],
      }));
      final captured = <String>[];
      final oldDebugPrint = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) captured.add(m);
      };
      try {
        Future<void> one(String name, {double? band, bool motorways = false, bool every = false}) =>
            runZoned(
              () => buildAtlasPdf(
                enginePayloadPath: '${dir.path}/engine_out.json',
                lat: _lat,
                lon: _lon,
                place: '$_lat, $_lon',
                outPath: '${dir.path}/$name.pdf',
                studyName: 'Irregular',
                epsg: 32651,
                studyM: band == null ? 400 : null,
                regionBandM: band,
                motorwaysOut: motorways,
                // every measure and radius, the foreground pages, the lot
                foreground: ForegroundSetting('NACH', 0.5, everyRadius: every),
                compress: false,
                inProcess: true,
              ),
              zoneSpecification: ZoneSpecification(
                print: (self, parent, zone, line) => captured.add(line),
              ),
            );
        await one('full_pin');
        await one('full_pin_every', every: true);
        await one('full_region', band: 400, motorways: true);
      } finally {
        debugPrint = oldDebugPrint;
      }
      // "Unable to find a font to draw X" is the library saying a character is
      // missing from the font — the only warning that matters here. (The
      // "Helvetica has no Unicode support" line is a notice printed whenever
      // the built-in font is created, whatever the text; it is expected.)
      final missing = captured.where((l) => l.contains('Unable to find a font')).toList();
      expect(missing, isEmpty, reason: missing.take(5).join('\n'));
      final other = captured
          .where((l) => !l.contains('Unable to find a font') && !l.contains('has no Unicode support'))
          .toList();
      expect(other, isEmpty, reason: 'unexpected PDF library output: ${other.take(5)}');
      // the atlases were really built, each with a raw-network page
      expect(File('${dir.path}/full_pin.pdf').lengthSync(), greaterThan(20000));
    }, timeout: const Timeout(Duration(minutes: 10)));
  });
}
