// P13: frames are saved views of a study. They must round-trip through
// meta.json without disturbing anything else there, survive a restart, and
// bring the map back to the same place on any screen size.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_options.dart';
import 'package:foreground/atlas_pdf.dart';

import 'pdf_text_helper.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/frames.dart';
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/study_store.dart';

const _fixture = '../tools/fixtures-irregular.json';

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('frames_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
  });
  tearDownAll(() => root.deleteSync(recursive: true));

  setUp(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
        const MethodChannel('dev.leandrop0x.foreground/window'), (_) async => null);
    m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  });

  test('frames round-trip and leave the rest of the manifest alone', () {
    final dir = '${root.path}/studies/x';
    updateStudyMeta(dir, {'name': 'Makati CBD', 'lat': 14.55, 'lon': 121.02, 'status': 'complete'});
    const a = StudyFrame(
        name: 'Ayala Triangle', lat: 14.556, lon: 121.024, widthM: 900, heightM: 600,
        measure: 'NAIN', radius: '1200', threshold: 1.3, persistent: false,
        labels: true, clip: FrameClip.circle);
    writeFrames(dir, [a]);
    final back = readFrames(dir).single;
    expect(back.toJson(), a.toJson());
    final meta = readStudyMeta(dir)!;
    expect(meta['name'], 'Makati CBD');
    expect(meta['status'], 'complete');
    // a damaged entry is skipped, not fatal
    updateStudyMeta(dir, {'frames': [a.toJson(), {'name': 'broken'}]});
    expect(readFrames(dir).map((f) => f.name), ['Ayala Triangle']);
    expect(uniqueFrameName('Ayala Triangle', [a]), 'Ayala Triangle 2');
    expect(uniqueFrameName('  ', const []), 'Frame');
  });

  testWidgets('save a view, wander off, and the frame brings you back', (t) async {
    if (!File(_fixture).existsSync()) return;
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final res = (await t.runAsync(() async {
      final out = await engine.runStudy(
          jsonEncode({
            'pin_lat': 14.42,
            'pin_lon': 121.02,
            'study_radius_m': 400.0,
            'radii': [100.0, 250.0, 400.0],
            'include_rn': true,
          }),
          File(_fixture).readAsStringSync());
      return StudyResults.parse(out, 14.42, 121.02);
    }))!;
    final dir = '$appDocs/studies/${studyIdFor(14.42, 121.02)}';
    updateStudyMeta(dir, {'lat': 14.42, 'lon': 121.02, 'status': 'complete'});

    Widget app() => MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: ResultsScreen(results: res, place: '14.4200, 121.0200', studyM: 400),
        );
    await t.pumpWidget(app());
    await t.pump(const Duration(milliseconds: 200));
    final viewer = find.byType(InteractiveViewer);
    TransformationController ctl() => t.widget<InteractiveViewer>(viewer).transformationController!;

    // zoom into a corner, as an analyst would
    ctl().value = Matrix4.identity()
      ..setEntry(0, 0, 3.0)
      ..setEntry(1, 1, 3.0)
      ..setEntry(0, 3, -600)
      ..setEntry(1, 3, -300);
    await t.pump();
    final saved = ctl().value.clone();

    await t.tap(find.text('Frame'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'North corner');
    await t.tap(find.text('Dim outside a circle'));
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.textContaining('North corner'), findsOneWidget);
    final stored = readFrames(dir).single;
    expect(stored.name, 'North corner');
    expect(stored.clip, FrameClip.circle);

    // wander off, then jump back
    ctl().value = Matrix4.identity();
    await t.pump();
    await t.tap(find.textContaining('North corner'));
    await t.pumpAndSettle();
    final back = ctl().value;
    for (final i in [0, 5, 12, 13]) {
      expect(back.storage[i], closeTo(saved.storage[i], 1e-6), reason: 'entry $i');
    }

    // after a restart the frame is still there
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app());
    await t.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('North corner'), findsOneWidget);
  });

  testWidgets(
      'live circle focus while zoomed in can be frozen and exported as an Atlas PDF',
      (t) async {
    if (!File(_fixture).existsSync()) return;
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);

    const lat = 14.421, lon = 121.021;
    final dir = '$appDocs/studies/${studyIdFor(lat, lon)}';
    Directory(dir).createSync(recursive: true);
    final rawOut = (await t.runAsync(() async {
      return engine.runStudy(
          jsonEncode({
            'pin_lat': lat,
            'pin_lon': lon,
            'study_radius_m': 400.0,
            'radii': [100.0, 250.0, 400.0],
            'include_rn': true,
          }),
          File(_fixture).readAsStringSync());
    }))!;
    File('$dir/engine_out.json').writeAsStringSync(rawOut);
    updateStudyMeta(dir, {'lat': lat, 'lon': lon, 'name': 'Precinct', 'status': 'complete'});
    final res = StudyResults.parse(rawOut, lat, lon);

    await t.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: ResultsScreen(
        results: res,
        place: '14.4210, 121.0210',
        studyName: 'Precinct',
        studyM: 400,
      ),
    ));
    await t.pump(const Duration(milliseconds: 200));

    final viewer = find.byType(InteractiveViewer);
    TransformationController ctl() =>
        t.widget<InteractiveViewer>(viewer).transformationController!;

    // Toggle live Circle focus and zoom 3.5x into a local sub-area of the 400 m study
    await t.tap(find.byKey(const ValueKey('circle-focus-chip')));
    await t.pump();
    expect(find.byKey(const ValueKey('circle-focus-note')), findsOneWidget);

    ctl().value = Matrix4.identity()
      ..setEntry(0, 0, 3.5)
      ..setEntry(1, 1, 3.5)
      ..setEntry(0, 3, -750)
      ..setEntry(1, 3, -420);
    await t.pump();
    final frozenMatrix = ctl().value.clone();

    // Freeze view in one tap — locks the circle focus on the map & persists to meta.json
    expect(find.byKey(const ValueKey('freeze-view-chip')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('freeze-view-chip')));
    await t.pumpAndSettle();

    final savedFrames = readFrames(dir);
    expect(savedFrames, hasLength(1));
    final frozen = savedFrames.single;
    expect(frozen.clip, FrameClip.circle);
    expect(frozen.widthM, lessThan(400));

    // Panning away and tapping the frozen chip returns to the exact frozen view
    ctl().value = Matrix4.identity();
    await t.pump();
    await t.tap(find.text(frozen.name));
    await t.pumpAndSettle();
    for (final i in [0, 5, 12, 13]) {
      expect(ctl().value.storage[i], closeTo(frozenMatrix.storage[i], 1e-6));
    }

    // Export chooser pre-selects the frozen circular view and passes it to AtlasChoice
    await t.tap(find.byIcon(Icons.ios_share));
    await t.pumpAndSettle();
    expect(
      find.text('A4 landscape - full study, current circle focus, or a frozen view'),
      findsOneWidget,
    );
    await Navigator.of(t.element(find.text('Atlas PDF'))).maybePop();
    await t.pumpAndSettle();

    AtlasChoice? picked;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async {
            picked = await chooseAtlas(
              ctx,
              radii: res.radii,
              segments: res.segments.length,
              views: [
                AtlasViewOption('full', 'Full study', null, res.segments.length),
                AtlasViewOption('frame:${frozen.name}', 'Frozen: ${frozen.name}', frozen, 25),
              ],
              initialViewId: 'frame:${frozen.name}',
            );
          },
          child: const Text('open-atlas'),
        ),
      ),
    ));
    await t.tap(find.text('open-atlas'));
    await t.pumpAndSettle();
    expect(find.text('VIEW'), findsOneWidget);
    expect(find.text('Frozen: ${frozen.name}'), findsOneWidget);
    await t.tap(find.text('Build'));
    await t.pumpAndSettle();
    expect(picked, isNotNull);
    expect(picked!.frame?.name, frozen.name);
    expect(picked!.frame?.clip, FrameClip.circle);

    // Build both the full-study PDF and the frozen circular PDF and verify output
    final fullPdf = '$dir/full.pdf';
    final frozenPdf = '$dir/frozen.pdf';
    await t.runAsync(() async {
      await buildAtlasPdf(
        enginePayloadPath: '$dir/engine_out.json',
        lat: lat,
        lon: lon,
        place: '$lat, $lon',
        outPath: fullPdf,
        studyName: 'Precinct',
        studyM: 400,
        measures: const ['NACH', 'NAIN'],
        radii: const ['100', '400', 'n'],
        foregroundSection: false,
        compress: false,
        inProcess: true,
      );
      await buildAtlasPdf(
        enginePayloadPath: '$dir/engine_out.json',
        lat: lat,
        lon: lon,
        place: '$lat, $lon',
        outPath: frozenPdf,
        studyName: 'Precinct',
        studyM: 400,
        measures: const ['NACH', 'NAIN'],
        radii: const ['100', '400', 'n'],
        foregroundSection: false,
        frame: frozen,
        compress: false,
        inProcess: true,
      );
    });

    final frozenText = latin1.decode(File(frozenPdf).readAsBytesSync());
    final words = extractPdfText(frozenPdf);
    final pageCount = RegExp(r'/Type\s*/Page\b(?!s)').allMatches(frozenText).length;
    expect(pageCount, 2 + 6); // cover + cleaned network + 2 measures * 3 radii
    expect(words, contains('Framed view'));
    expect(words, contains('circle focus r ='));
    expect(words, contains('values from the full study area'));
    expect(frozenText, contains('f*')); // vector even-odd dimming veil outside circle
    // Zoomed view culls off-page segments, so the frozen PDF draws fewer
    // vector line segments than the full study (total file bytes include the
    // embedded TTF font subset, which varies slightly with caption text).
    final fullText = latin1.decode(File(fullPdf).readAsBytesSync());
    final lineOp = RegExp(r'\b[0-9.-]+\s+[0-9.-]+\s+l\b');
    expect(
      lineOp.allMatches(frozenText).length,
      lessThan(lineOp.allMatches(fullText).length),
    );
  });
}
