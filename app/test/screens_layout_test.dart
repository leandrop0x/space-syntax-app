// The screens this round touched, laid out at a phone's size and a Mac
// window's, with a study name as long as the suggestion can make one. A
// layout that does not fit throws in a widget test, so these catch the
// overflow a real screen would show as a striped bar.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pipeline_screen.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/study_store.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _longName = 'Metro Manila — Epifanio de los Santos Avenue · Ayala Avenue';

const _sizes = {
  'phone': Size(390, 844),
  'mac': Size(1280, 800),
  // P23's other two widths: a landscape tablet and a large desktop window
  'tablet': Size(1024, 768),
  'desktop': Size(1600, 1000),
};

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/window'), (_) async => null);
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/cloud'), (_) async => false);
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/device'), (_) async => null);
  m.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
}

Future<void> _show(WidgetTester t, Size size, Widget screen) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    navigatorKey: navigatorKey,
    theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
    home: screen,
  ));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  late Directory root;
  StudyResults? results;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('layout_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(_mockChannels);

  for (final entry in _sizes.entries) {
    testWidgets('results screen fits a ${entry.key}, long name and all', (t) async {
      if (!File(_fixture).existsSync()) return;
      results ??= await t.runAsync(() async {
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
      });
      await _show(
          t,
          entry.value,
          ResultsScreen(
              results: results!, place: '14.4200, 121.0200', studyName: _longName));
      expect(t.takeException(), isNull);
      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
    });

    testWidgets('pipeline screen fits a ${entry.key}, with a saved analysis', (t) async {
      if (!File(_fixture).existsSync()) return;
      final p = StudyParams(
          lat: 14.42,
          lon: 121.02,
          studyM: 400,
          radii: const [100.0, 250.0, 400.0],
          includePrivate: true,
          docs: appDocs,
          name: _longName);
      Directory(p.studyDir).createSync(recursive: true);
      File('test/fixtures/ckpt_v3.bin').copySync('${p.studyDir}/$checkpointFile');
      final run = await t.runAsync(() => StudyRun.claim(p, extractPath: _fixture));
      await _show(t, entry.value, PipelineScreen(run: run!));
      expect(t.takeException(), isNull);
      expect(find.text(_longName), findsOneWidget);
      expect(find.textContaining('Saved analysis: 66% done'), findsOneWidget);
      // stage 3 already says it will continue, and waits for Load and Cleanup
      final btn = t.widget<OutlinedButton>(
          find.ancestor(of: find.text('Continue'), matching: find.byType(OutlinedButton)));
      expect(btn.onPressed, isNull);
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => StudyRun.releaseIdle());
    });
  }
}
