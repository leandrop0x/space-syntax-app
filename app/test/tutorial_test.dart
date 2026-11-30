// P29: the onboarding tutorial (round 41 step 5). The cards are data and say
// what the approved draft says; every card points at a control that exists
// on the results screen in both layouts; Next / Back / Skip; the flag;
// re-opening from Credits; location declined and a failed download both land
// on the samples, saying why; the guessed street reaches card 4; card 7's
// streets are the atlas's own top classes; nothing overflows at 390 x 844
// with large text; a sample never overwrites a study; samples, work folders
// and the tutorial's held study never reach iCloud.
//
// Study data: the two bundled samples themselves (app/assets/samples). Storage
// is a temp folder; nothing here reads anyone's app folder.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart' show StudyParams, prepareRouting;
import 'package:foreground/screens/credits_screen.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/onboarding_screen.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/screens/studies_screen.dart';
import 'package:foreground/screens/tutorial_screen.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/transfer.dart';
import 'package:foreground/tutorial/cards.dart';
import 'package:foreground/tutorial/overlay.dart';
import 'package:foreground/tutorial/samples.dart';
import 'package:foreground/tutorial/tutorial.dart';

const _phone = Size(390, 844);
const _desktop = Size(1600, 1000);

Future<List<int>> _asset(String a) async => File(a).readAsBytesSync();

final _cloud = <String, String>{};

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/window'),
    (_) async => null,
  );
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/cloud'),
    (call) async {
      switch (call.method) {
        case 'available':
          return true;
        case 'get':
          // what the native filter passes today
          return {
            for (final e in _cloud.entries)
              if (e.key.startsWith('study:') ||
                  e.key.startsWith('studyw:') ||
                  e.key.startsWith('studyr:'))
                e.key: e.value,
          };
        case 'put':
          final a = call.arguments as Map;
          _cloud[a['key'] as String] = a['value'] as String;
          return true;
      }
      return null;
    },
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

Future<void> _tapK(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
}

String _plainText(String md) =>
    md.replaceAll('*', '').replaceAll(RegExp(r'\s+'), ' ');

void main() {
  late Directory root;
  late TutorialDeck deck;
  final sample = tutorialSamples.firstWhere((s) => s.slug == 'ciutat_vella');
  StudyResults? results;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('tutorial_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    deck = TutorialDeck.parse(File(tutorialCardsAsset).readAsStringSync());
    TutorialDeck.debugDeck = deck;
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    _mockChannels();
    _cloud.clear();
  });

  /// The Ciutat Vella sample, installed into this test's docs and read as the
  /// screen reads it.
  Future<StudyResults> sampleResults() async {
    if (results != null) return results!;
    final id = await installSample(appDocs, sample, load: _asset);
    results = StudyResults.parse(
      File('$appDocs/studies/$id/engine_out.json').readAsStringSync(),
      sample.lat,
      sample.lon,
      graphVariant: 'pedestrian',
    );
    return results!;
  }

  group('the cards', () {
    test('are the approved draft, as data', () {
      final draft = _plainText(
        File('../docs/onboarding-cards-draft.md').readAsStringSync(),
      );
      final all = [deck.welcome, ...deck.path, ...deck.optional];
      expect(all.length, 12);
      expect(deck.path.length, 10, reason: 'cards 1-10 on the main path');
      expect(
        deck.optional.single.id,
        'deformed-wheel',
        reason: 'the wheel is optional (owner, P29)',
      );
      final raw = jsonDecode(
        File(tutorialCardsAsset).readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final c in (raw['cards'] as List).cast<Map<String, dynamic>>()) {
        expect(c['approved'], 'provisional', reason: c['id'] as String);
      }
      for (final c in [...deck.path, ...deck.optional]) {
        expect(
          draft,
          contains(_plainText(c.body)),
          reason: '${c.id}: body as drafted',
        );
        if (c.question != null) {
          expect(
            draft,
            contains(_plainText(c.question!).replaceAll(' Tap it.', '')),
            reason: '${c.id}: question as drafted',
          );
        }
        if (c.anchor != null) expect(tutorialAnchors, contains(c.anchor));
      }
    });

    test('the welcome card is the one-screen introduction, word for word', () {
      expect(deck.welcome.title, OnboardingScreen.headline);
      expect(deck.welcome.body, OnboardingScreen.intro);
      expect(
        [
          for (final r in deck.welcome.rows) [r.icon, r.title, r.body],
        ],
        [
          for (final r in OnboardingScreen.builtInRows)
            [r.icon, r.title, r.body],
        ],
      );
    });
  });

  group('the guided layer on the results screen', () {
    Future<TutorialController> show(
      WidgetTester t,
      Size size, {
      double textScale = 1.0,
      void Function(TutorialExit)? onExit,
    }) async {
      final res = (await t.runAsync(sampleResults))!;
      final ctl = TutorialController(
        deck: deck,
        docs: appDocs,
        studyId: sample.studyId,
        kind: TutorialStudyKind.sample,
      );
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1.0;
      t.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: ResultsScreen(
            results: res,
            place: '41.3826, 2.1771',
            studyName: sample.name,
            studyId: sample.studyId,
            studyM: tutorialStudyM,
            // no engine session in a widget test: the depth tool says so
            onPrepareRoute: () async => throw Exception('no map in this test'),
            tutorial: ctl,
            onTutorialExit: onExit,
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      return ctl;
    }

    String title(WidgetTester t) =>
        t.widget<Text>(find.byKey(const ValueKey('tutorial-title'))).data!;

    for (final size in const [_phone, _desktop]) {
      testWidgets('every card\'s control exists (${size.width.round()} px)', (
        t,
      ) async {
        await show(t, size);
        for (final a in tutorialAnchors) {
          expect(
            find.byKey(ValueKey('tutorial-anchor-$a')),
            findsOneWidget,
            reason: a,
          );
        }
        expect(find.byKey(const ValueKey('tutorial-card')), findsOneWidget);
      });

      testWidgets('next, back and the outline (${size.width.round()} px)', (
        t,
      ) async {
        final ctl = await show(t, size);
        expect(title(t), deck.path[0].title);
        expect(
          find.byKey(const ValueKey('tutorial-back')),
          findsNothing,
          reason: 'first card',
        );
        await t.tap(find.byKey(const ValueKey('tutorial-next')));
        await t.pump(const Duration(milliseconds: 100));
        expect(title(t), deck.path[1].title);
        expect(
          find.byKey(const ValueKey('tutorial-highlight')),
          findsOneWidget,
          reason: 'card 2 outlines the depth control',
        );
        await t.tap(find.byKey(const ValueKey('tutorial-back')));
        await t.pump(const Duration(milliseconds: 100));
        expect(title(t), deck.path[0].title);
        expect(ctl.index, 0);
      });
    }

    testWidgets('skip, from any card', (t) async {
      TutorialExit? got;
      await show(t, _phone, onExit: (e) => got = e);
      await t.tap(find.byKey(const ValueKey('tutorial-next')));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byKey(const ValueKey('tutorial-skip')));
      expect(got, TutorialExit.skip);
    });

    testWidgets('the guessed street is remembered and marked on card 4', (
      t,
    ) async {
      final ctl = await show(t, _phone);
      final res = results!;
      // a named, in-study street, as a tap on card 1 would give
      final g = res.segments.indexWhere(
        (s) => s.inStudy && (s.name ?? '').isNotEmpty,
      );
      ctl.setGuess(g);
      await t.pump();
      expect(find.byKey(const ValueKey('tutorial-guess')), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await t.tap(find.byKey(const ValueKey('tutorial-next')));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(ctl.card.id, 'integration');
      expect(ctl.guess, g);
      final line = t
          .widget<Text>(find.byKey(const ValueKey('tutorial-guess')))
          .data!;
      expect(line, contains(res.segments[g].name!.trim()));
      expect(line, contains('NAIN R400'));
      expect(
        line,
        contains(
          'colour class ${res.quantileClasses('NAIN_R400')[g] + 1} of 7',
        ),
      );
    });

    testWidgets('card 1 takes the tapped street as the guess', (t) async {
      final ctl = await show(t, _phone);
      expect(ctl.card.screen.awaitGuess, isTrue);
      // tap the map in the lower middle, clear of the card at the top; any
      // street under the finger is the guess
      await t.tapAt(const Offset(195, 560));
      await t.pump(const Duration(milliseconds: 100));
      // if the finger found a street, it is the guess; the map is dense
      // enough in Ciutat Vella that it should
      expect(ctl.guess, isNotNull);
    });

    testWidgets('no overflow at 390 x 844 with text at 1.3, on every card', (
      t,
    ) async {
      final ctl = await show(t, _phone, textScale: 1.3);
      ctl.setGuess(results!.segments.indexWhere((s) => s.inStudy));
      var n = 0;
      while (!ctl.card.screen.end) {
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull, reason: ctl.card.id);
        await t.tap(find.byKey(const ValueKey('tutorial-next')));
        n++;
      }
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: 'the last card');
      expect(n, deck.path.length - 1);
      expect(find.byKey(const ValueKey('tutorial-keep')), findsOneWidget);
      expect(find.byKey(const ValueKey('tutorial-delete')), findsOneWidget);
      expect(find.byKey(const ValueKey('tutorial-pin')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tutorial-more')));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: 'one more idea');
      expect(ctl.card.id, 'deformed-wheel');
      await t.tap(find.byKey(const ValueKey('tutorial-next')));
      await t.pump(const Duration(milliseconds: 100));
      expect(ctl.card.screen.end, isTrue, reason: 'back to the end');
    });
  });

  test(
    'card 7: "high in both" is the top class of both, by AtlasData',
    () async {
      final res = await sampleResults();
      final atlas = AtlasData.load(
        '$appDocs/studies/${sample.studyId}/engine_out.json',
        sample.lat,
        sample.lon,
      );
      for (final r in ['400', '800']) {
        final ch = atlas.quantileClasses('NACH_R$r');
        final ni = atlas.quantileClasses('NAIN_R$r');
        const top = quantileClassCount - 1;
        final want = [
          for (var i = 0; i < atlas.segmentCount; i++)
            atlas.inStudy[i] == 1 && ch[i] == top && ni[i] == top,
        ];
        final got = highInBoth(res, r);
        expect(got, want, reason: 'R$r');
        expect(
          got.where((b) => b),
          isNotEmpty,
          reason: 'R$r: some streets are high in both',
        );
      }
    },
  );

  group('the flag, the entry and the ending', () {
    Future<void> pump(WidgetTester t, Widget home) async {
      t.view.physicalSize = _phone;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: home,
        ),
      );
      // the deck loads from the asset bundle
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await t.pump(const Duration(milliseconds: 200));
    }

    testWidgets(
      'first run opens it; skipping writes the flag and it does not come back',
      (t) async {
        final flag = onboardedFlag(appDocs);
        if (flag.existsSync()) flag.deleteSync();
        await pump(t, const StudiesScreen());
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('onboarding-start')), findsOneWidget);
        await _tapK(t, 'onboarding-skip');
        await t.pump(const Duration(milliseconds: 300));
        expect(flag.existsSync(), isTrue);
        // a fresh Library does not open it again
        await t.pumpWidget(const SizedBox());
        await pump(t, const StudiesScreen());
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('onboarding-start')), findsNothing);
      },
    );

    test('finishing, keeping or deleting writes the flag', () {
      for (final end in ['keep', 'delete', 'skip']) {
        final flag = onboardedFlag(appDocs);
        if (flag.existsSync()) flag.deleteSync();
        final ctl = TutorialController(
          deck: deck,
          docs: appDocs,
          studyId: 'sample_none_ped',
          kind: TutorialStudyKind.sample,
        );
        switch (end) {
          case 'keep':
            ctl.keep();
          case 'delete':
            ctl.delete();
          default:
            ctl.skip();
        }
        expect(flag.existsSync(), isTrue, reason: end);
        expect(ctl.done, isTrue);
      }
    });

    testWidgets('re-opens from Credits', (t) async {
      onboardedFlag(appDocs).writeAsStringSync('1');
      await pump(t, const CreditsScreen());
      await _tapK(t, 'credits-tutorial');
      await t.pump(const Duration(milliseconds: 300));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('onboarding-start')), findsOneWidget);
    });

    Future<void> toLocation(WidgetTester t, Widget flow) async {
      await pump(t, flow);
      await _tapK(t, 'onboarding-start');
      await t.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('tutorial-location-sentence')),
        findsOneWidget,
      );
      expect(
        t
            .widget<Text>(
              find.byKey(const ValueKey('tutorial-location-sentence')),
            )
            .data,
        tutorialLocationSentence,
      );
      await _tapK(t, 'tutorial-use-location');
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 200));
    }

    testWidgets('location declined: the samples, saying why', (t) async {
      await toLocation(
        t,
        TutorialFlow(
          locate: () async => throw Exception(
            'Location not allowed. Settings > SpaceSyntaxApp > Location.',
          ),
        ),
      );
      expect(find.byKey(const ValueKey('tutorial-samples')), findsOneWidget);
      final why = t
          .widget<Text>(find.byKey(const ValueKey('tutorial-reason')))
          .data!;
      expect(why, contains('location is not available'));
      expect(why, contains('Location not allowed'));
      for (final s in tutorialSamples) {
        expect(
          find.byKey(ValueKey('tutorial-sample-${s.slug}')),
          findsOneWidget,
        );
      }
    });

    testWidgets('the map download fails: the samples, saying why', (t) async {
      await toLocation(
        t,
        TutorialFlow(
          locate: () async => (1.2345, 103.8765),
          acquire: (lat, lon, r, status) async => throw Exception('no network'),
        ),
      );
      expect(find.byKey(const ValueKey('tutorial-samples')), findsOneWidget);
      final why = t
          .widget<Text>(find.byKey(const ValueKey('tutorial-reason')))
          .data!;
      expect(why, contains('could not be downloaded'));
      expect(why, contains('no network'));
    });

    testWidgets(
      'the flow pages do not overflow at 390 x 844 with text at 1.3',
      (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await toLocation(
          t,
          TutorialFlow(locate: () async => throw Exception('declined')),
        );
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('tutorial-samples')), findsOneWidget);
      },
    );
  });

  group('samples', () {
    test(
      'both bundled samples are under 3 MB and are finished walkable studies',
      () {
        for (final s in tutorialSamples) {
          final f = File(s.asset);
          expect(f.lengthSync(), lessThan(3 * 1024 * 1024), reason: s.slug);
          final z = ZipDecoder().decodeBytes(f.readAsBytesSync());
          final names = z.files.map((e) => e.name).toSet();
          expect(
            names,
            containsAll([
              'meta.json',
              'engine_out.json',
              sampleMapFile,
              sampleInfoFile,
            ]),
          );
          final meta = jsonDecode(
            utf8.decode(
              z.files.firstWhere((e) => e.name == 'meta.json').content
                  as List<int>,
            ),
          ) as Map<String, dynamic>;
          expect(meta['graph_variant'], 'pedestrian');
          expect(meta['radii'], [400.0, 800.0]);
          expect(meta['include_rn'], isFalse);
          expect(meta['nain_formula'], isNotNull);
          final info = jsonDecode(
            utf8.decode(
              z.files.firstWhere((e) => e.name == sampleInfoFile).content
                  as List<int>,
            ),
          ) as Map<String, dynamic>;
          expect(info['attribution'], contains('OpenStreetMap'));
          expect(
            '${info['map_source']}',
            isNot(contains('Containers')),
            reason: 'never an app folder',
          );
        }
      },
    );

    test('a sample never overwrites a study the analyst has', () async {
      final docs = Directory('${root.path}/overwrite')..createSync();
      final s = tutorialSamples.firstWhere((x) => x.slug == 'intramuros');
      // the analyst's own walkable study at the sample's very pin
      final mine = Directory('${docs.path}/studies/14.5908_120.9762_ped')
        ..createSync(recursive: true);
      File('${mine.path}/meta.json')
          .writeAsStringSync('{"lat":14.5908,"lon":120.9762,"name":"mine"}');
      File('${mine.path}/engine_out.json').writeAsStringSync('MINE');
      final id = await installSample(docs.path, s, load: _asset);
      expect(id, 'sample_intramuros_ped');
      expect(File('${mine.path}/engine_out.json').readAsStringSync(), 'MINE');
      // installing again reuses the installed sample and changes nothing in it
      File('${docs.path}/studies/$id/note.txt').writeAsStringSync('kept');
      expect(await installSample(docs.path, s, load: _asset), id);
      expect(File('${docs.path}/studies/$id/note.txt').existsSync(), isTrue);
      // and the importer itself refuses a folder that exists
      expect(
        importSampleStudy(
          docs.path,
          File(s.asset).readAsBytesSync(),
          '14.5908_120.9762_ped',
        ),
        isFalse,
      );
      expect(File('${mine.path}/engine_out.json').readAsStringSync(), 'MINE');
      // no work folder is left behind
      expect(
        Directory('${docs.path}/studies')
            .listSync()
            .map((e) => e.uri.pathSegments.where((x) => x.isNotEmpty).last),
        everyElement(isNot(startsWith('.'))),
      );
    });

    test('delete removes a sample and nothing else', () async {
      final docs = Directory('${root.path}/delete')..createSync();
      final id = await installSample(docs.path, sample, load: _asset);
      deleteSample(docs.path, id);
      expect(Directory('${docs.path}/studies/$id').existsSync(), isFalse);
      Directory('${docs.path}/studies/14.1_121.1').createSync(recursive: true);
      deleteSample(docs.path, '14.1_121.1');
      expect(Directory('${docs.path}/studies/14.1_121.1').existsSync(), isTrue);
    });
  });

  group(
    'iCloud: samples, work folders and the held tutorial study stay here',
    () {
      void study(String docs, String id, Map<String, dynamic> extra) {
        final d = Directory('$docs/studies/$id')..createSync(recursive: true);
        File('${d.path}/meta.json').writeAsStringSync(
          jsonEncode({
            'lat': 41.38,
            'lon': 2.17,
            'radii': [400.0, 800.0],
            'graph_variant': 'pedestrian',
            'updated': '2026-09-24T10:00:00Z',
            ...extra,
          }),
        );
      }

      test('never pushed, never rebuilt from the cloud, a held study never overwritten', () async {
        CloudSync.backend = ICloudBackend();
        final docs = '${root.path}/sync';
        study(docs, 'sample_ciutat_vella_ped', {});
        study(docs, '.sample_intramuros_ped.tmp', {});
        study(docs, '41.3800_2.1700_ped', {
          tutorialHoldKey: true,
          'name': 'held',
        });
        study(docs, '41.3900_2.1800_ped', {'name': 'ordinary'});
        // what another device (or an older build) might have put there
        final remote = jsonEncode({
          'lat': 1.0,
          'lon': 2.0,
          'radii': [400.0],
          'graph_variant': 'pedestrian',
          'name': 'from the cloud',
          'edits': [],
          'updated': '2026-09-25T10:00:00Z',
        });
        _cloud['studyw:sample_intramuros_ped'] = remote;
        _cloud['studyw:.work'] = remote;
        _cloud['studyw:41.3800_2.1700_ped'] = remote;

        await syncStudies(docs);

        final pushed = _cloud.keys.toSet();
        expect(
          pushed,
          contains('studyw:41.3900_2.1800_ped'),
          reason: 'an ordinary study still syncs',
        );
        expect(pushed.where((k) => k.contains('sample_ciutat_vella')), isEmpty);
        expect(pushed.where((k) => k.contains('.sample_intramuros')), isEmpty);
        // the held study was not pushed (the cloud still has only the remote copy)
        expect(_cloud['studyw:41.3800_2.1700_ped'], remote);
        // nothing rebuilt from the cloud's sample or work keys
        expect(
          Directory('$docs/studies/sample_intramuros_ped').existsSync(),
          isFalse,
        );
        expect(Directory('$docs/studies/.work').existsSync(), isFalse);
        // and the held study's own meta is untouched by the newer remote copy
        expect(
          readStudyMeta('$docs/studies/41.3800_2.1700_ped')!['name'],
          'held',
        );
        // a direct push of a sample is refused too
        await CloudSync.push(
          CloudStudy(
            id: 'sample_x_ped',
            lat: 1,
            lon: 2,
            studyM: 800,
            radii: const [400.0],
            includePrivate: true,
            graphVariant: 'pedestrian',
            name: null,
            edits: const [],
            updated: DateTime.utc(2026, 9, 24),
          ),
        );
        expect(_cloud.keys.where((k) => k.contains('sample_x')), isEmpty);
        // keeping the tutorial's study releases it to sync
        releaseTutorialHold(docs, '41.3800_2.1700_ped');
        await syncStudies(docs);
        expect(
          readStudyMeta('$docs/studies/41.3800_2.1700_ped')![tutorialHoldKey],
          isNull,
        );
      });

      test('the Library and the Regions pins skip a work folder', () {
        final docs = '${root.path}/list';
        study(docs, '.sample_intramuros_ped.tmp', {});
        study(docs, '41.3900_2.1800_ped', {});
        final ids = listStudies(docs).map((e) => e.id).toList();
        expect(ids, ['41.3900_2.1800_ped']);
        expect(isWorkFolderName('.sample_intramuros_ped.tmp'), isTrue);
      });
    },
  );

  test(
    'card 2 on a sample: the depth tool runs offline on the sample\'s own map',
    () async {
      final res = await sampleResults();
      final dir = '$appDocs/studies/${sample.studyId}';
      expect(
        File('$appDocs/extract.json').existsSync(),
        isFalse,
        reason: 'no shared map cache is used',
      );
      await prepareRouting(
        StudyParams(
          lat: sample.lat,
          lon: sample.lon,
          studyM: tutorialStudyM,
          radii: tutorialRadii,
          includePrivate: true,
          docs: appDocs,
          graphVariant: 'pedestrian',
        ),
        const [],
        mapPath: '$dir/$sampleMapFile',
      );
      final g = res.segments.indexWhere((s) => s.inStudy);
      final (lat, lon) = res.latLonFromLocal(res.segments[g].pts.first);
      final v = jsonDecode(
        await engine.route(
          jsonEncode({'from_lat': lat, 'from_lon': lon, 'depth_only': true}),
        ),
      ) as Map<String, dynamic>;
      expect(v['error'], isNull);
      final depth = v['depth'] as List;
      // aligned to the study's segments, as the results screen draws it
      expect(depth.length, res.segments.length);
      expect(
        depth.whereType<num>().where((d) => d == 0),
        isNotEmpty,
        reason: 'the street itself is at depth 0',
      );
      await engine.stageFree();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  group(
    'a held tutorial study in the Library (the app closed mid-tutorial)',
    () {
      void study(String id, String name, {bool held = false}) {
        final d = Directory('$appDocs/studies/$id')
          ..createSync(recursive: true);
        File('${d.path}/meta.json').writeAsStringSync(
          jsonEncode({
            'lat': 41.38,
            'lon': 2.17,
            'study_m': 800.0,
            'radii': [400.0, 800.0],
            'graph_variant': 'pedestrian',
            'name': name,
            'status': 'complete',
            'saved': '2026-09-24T10:00:00',
            'updated': '2026-09-24T10:00:00Z',
            if (held) tutorialHoldKey: true,
          }),
        );
      }

      Future<void> library(WidgetTester t) async {
        onboardedFlag(appDocs).writeAsStringSync('1');
        t.view.physicalSize = _phone;
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
            home: const StudiesScreen(),
          ),
        );
        await t.pump(const Duration(milliseconds: 300));
      }

      Future<void> menuOf(WidgetTester t, String name) async {
        await t.longPress(find.text(name).first);
        await t.pump(const Duration(milliseconds: 400));
      }

      testWidgets(
        'its card offers Keep this study, which releases it to sync',
        (t) async {
          study('41.3800_2.1700_ped', 'Held one', held: true);
          study('41.3900_2.1800_ped', 'Ordinary one');
          addTearDown(() {
            for (final id in ['41.3800_2.1700_ped', '41.3900_2.1800_ped']) {
              final d = Directory('$appDocs/studies/$id');
              if (d.existsSync()) d.deleteSync(recursive: true);
            }
          });
          await library(t);
          expect(
            find.text('TUTORIAL - NOT KEPT'),
            findsOneWidget,
            reason: 'only the held one',
          );
          // an ordinary study's menu has neither choice
          await menuOf(t, 'Ordinary one');
          expect(
            find.byKey(const ValueKey('library-tutorial-keep')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('library-tutorial-delete')),
            findsNothing,
          );
          await t.tapAt(const Offset(195, 60)); // dismiss
          await t.pump(const Duration(milliseconds: 400));
          await menuOf(t, 'Held one');
          expect(
            find.byKey(const ValueKey('library-tutorial-delete')),
            findsOneWidget,
          );
          await t.tap(find.byKey(const ValueKey('library-tutorial-keep')));
          await t.pump(const Duration(milliseconds: 400));
          expect(
            readStudyMeta(
              '$appDocs/studies/41.3800_2.1700_ped',
            )![tutorialHoldKey],
            isNull,
          );
          expect(studySyncs(appDocs, '41.3800_2.1700_ped'), isTrue);
          expect(find.text('TUTORIAL - NOT KEPT'), findsNothing);
          expect(
            find.text('Held one'),
            findsWidgets,
            reason: 'kept, still in the Library',
          );
        },
      );

      testWidgets(
        'its card offers Delete it, which removes it and nothing else',
        (t) async {
          study('41.3800_2.1700_ped', 'Held one', held: true);
          study('41.3900_2.1800_ped', 'Ordinary one');
          addTearDown(() {
            for (final id in ['41.3800_2.1700_ped', '41.3900_2.1800_ped']) {
              final d = Directory('$appDocs/studies/$id');
              if (d.existsSync()) d.deleteSync(recursive: true);
            }
          });
          await library(t);
          await menuOf(t, 'Held one');
          await t.tap(find.byKey(const ValueKey('library-tutorial-delete')));
          await t.pump(const Duration(milliseconds: 400));
          expect(
            Directory('$appDocs/studies/41.3800_2.1700_ped').existsSync(),
            isFalse,
          );
          expect(
            Directory('$appDocs/studies/41.3900_2.1800_ped').existsSync(),
            isTrue,
          );
          expect(find.text('Held one'), findsNothing);
          // the helper itself never removes a study without the hold
          expect(
            deleteHeldTutorialStudy(appDocs, '41.3900_2.1800_ped'),
            isFalse,
          );
          expect(
            Directory('$appDocs/studies/41.3900_2.1800_ped').existsSync(),
            isTrue,
          );
        },
      );
    },
  );

  test('nothing in the tutorial or its generator reads an app folder', () {
    for (final f in [
      ...Directory('lib/tutorial').listSync().whereType<File>(),
      File('lib/screens/tutorial_screen.dart'),
      File('tool/samples/make_samples_test.dart'),
    ]) {
      expect(
        f.readAsStringSync(),
        isNot(contains('Library/Containers')),
        reason: f.path,
      );
    }
  });
}
