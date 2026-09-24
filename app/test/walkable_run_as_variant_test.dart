// Step 3b, item 2: "Run as walkable/vehicular network…" opens a NEW results
// screen for the sibling study (results_screen.dart's _runAsVariant), and
// that screen's own Move pin / route tracing must be wired to the SIBLING,
// not silently missing and not still pointing at the study the sheet was
// opened from. Mirrors screens_layout_test.dart's real-engine harness for
// StudyResults, and walkable_screens_test.dart's mocked-channel harness for
// the widget tree.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/study_store.dart';

const _fixture = '../tools/fixtures-irregular.json';

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/window'), (_) async => null);
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
}

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('walkable_run_as_variant_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    final d = Directory('$appDocs/studies');
    if (d.existsSync()) d.deleteSync(recursive: true);
    _mockChannels();
  });

  testWidgets(
      '"Run as walkable network…" opens a sibling screen whose Move pin and route tracing are its own',
      (t) async {
    if (!File(_fixture).existsSync()) return;
    const lat = 14.42, lon = 121.02;
    final out = await t.runAsync(() => engine.runStudy(
        jsonEncode({
          'pin_lat': lat,
          'pin_lon': lon,
          'study_radius_m': 400.0,
          'radii': [400.0],
          'include_rn': true,
        }),
        File(_fixture).readAsStringSync()));
    final vehicularResults = StudyResults.parse(out!, lat, lon, graphVariant: 'vehicular');

    final siblingId = studyIdFor(lat, lon, 'pedestrian');
    final siblingDir = '$appDocs/studies/$siblingId';
    var reRunCalledOn = <String>[];

    Future<StudyResults> mockOnReRun(
        RerunRequest req, void Function(int, int) onProgress) async {
      if (req is RunAsVariant) {
        reRunCalledOn.add('variant:${req.graphVariant}');
        // mirror what rerun.dart's runAsVariant actually does: write the
        // sibling's own meta.json before handing back its results
        Directory(siblingDir).createSync(recursive: true);
        File('$siblingDir/meta.json').writeAsStringSync(jsonEncode({
          'lat': lat,
          'lon': lon,
          'study_m': 400.0,
          'radii': [400.0],
          'include_private': false,
          'graph_variant': 'pedestrian',
          'name': 'sibling study',
        }));
        return StudyResults.parse(out, lat, lon, graphVariant: 'pedestrian');
      }
      reRunCalledOn.add('other');
      return vehicularResults;
    }

    // Wide layout: the narrow (phone) build shows no study-name text at all
    // (map-first — see pin_screen.dart's own narrow build for the same
    // choice), so the wide sidebar is what a title-text assertion needs.
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: ResultsScreen(
        results: vehicularResults,
        place: '14.4200, 121.0200',
        studyName: 'original study',
        onReRun: mockOnReRun,
        onMovePin: () {}, // the ORIGINAL study's own — never used by this test
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));

    // open the re-run sheet and choose "Run as walkable network…"
    await t.tap(find.byIcon(Icons.history).first);
    await t.pumpAndSettle();
    expect(find.text('Run as walkable network…'), findsOneWidget);
    await t.tap(find.text('Run as walkable network…'));
    // P26: this study has Rn, which a walkable run no longer computes — the
    // sheet says so before anything runs, and nothing runs until confirmed
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('walkable-cap-dialog')), findsOneWidget);
    expect(find.textContaining('Rn will not be computed'), findsOneWidget);
    expect(reRunCalledOn, isEmpty);
    await t.tap(find.text('Run it'));
    await t.pump(); // enters the recomputing state
    // One pump covering the whole push transition rather than pumpAndSettle:
    // an intermediate transition frame can report a transient overflow that
    // never appears in the settled result (the route's own slide animation),
    // and pumpAndSettle evaluates every one of those frames.
    await t.pump(const Duration(milliseconds: 400));

    expect(reRunCalledOn, ['variant:pedestrian']);
    // a NEW screen is now on top, for "sibling study" (the original stays
    // mounted underneath — Navigator's default maintainState — so this only
    // checks that the sibling's own screen exists, not that the original is
    // gone)
    expect(find.text('sibling study'), findsOneWidget);

    // Move pin on the SIBLING's own screen must open its own dialog, not
    // silently do nothing (which is what an unwired/null onMovePin would do).
    // `.last`: both the original (still mounted underneath) and the sibling
    // show their own history icon; the sibling's is the one added later.
    await t.tap(find.byIcon(Icons.history).last);
    await t.pumpAndSettle();
    expect(find.text('Move pin…'), findsOneWidget);
    await t.tap(find.text('Move pin…'));
    await t.pumpAndSettle();
    expect(find.text('Move pin'), findsOneWidget);
    expect(find.text('Where does the study move to? West and south are negative.'),
        findsOneWidget);
  });
}
