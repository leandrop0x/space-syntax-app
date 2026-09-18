// P13: frames are saved views of a study. They must round-trip through
// meta.json without disturbing anything else there, survive a restart, and
// bring the map back to the same place on any screen size.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
