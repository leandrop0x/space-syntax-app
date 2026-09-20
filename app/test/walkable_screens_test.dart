// Step 3 widget tests: item 3's pin-screen control, item 4's Library badge,
// item 6's Regions top-up button states — the UI-facing half of the audit
// that walkable_identity_test.dart and walkable_transfer_test.dart cover at
// the data layer. Mirrors screens_layout_test.dart's harness (containerRoot
// + mocked platform channels), and never opens or drives the real app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/regions_screen.dart';
import 'package:foreground/screens/studies_screen.dart';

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

Future<void> _show(WidgetTester t, Widget screen) async {
  t.view.physicalSize = const Size(390, 1200);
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

  // containerRoot is `late final` (set once for the whole process, the same
  // way screens_layout_test.dart does it) — each test gets a clean slate by
  // clearing appDocs/studies and appDocs/regions instead of reassigning it.
  setUpAll(() {
    root = Directory.systemTemp.createTempSync('walkable_screens_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    for (final sub in ['studies', 'regions']) {
      final d = Directory('$appDocs/$sub');
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    _mockChannels();
  });

  group('pin screen (item 3)', () {
    testWidgets('defaults to vehicular; switching to walkable reveals the shadow switch', (t) async {
      await _show(t, const PinScreen(initialName: 'test'));
      expect(find.text('Streets for vehicles'), findsOneWidget);
      expect(find.text('Everything walkable'), findsOneWidget);
      // vehicular is the default: the shadow-footway switch is not shown yet
      expect(find.text('Treat footways that shadow a street as its sidewalk'), findsNothing);

      await t.tap(find.text('Everything walkable'));
      await t.pump();
      expect(find.text('Treat footways that shadow a street as its sidewalk'), findsOneWidget);
      expect(find.textContaining('Squares, footways, paths and steps are kept'), findsOneWidget);
    });

    testWidgets('a region with no squares warns plainly on a walkable study', (t) async {
      // a complete region, squares: 0, covering the default pin (14.4059, 121.0237)
      final rdir = Directory('$appDocs/regions/r1')..createSync(recursive: true);
      File('${rdir.path}/region.json').writeAsStringSync(jsonEncode(Region(
        id: 'r1',
        name: 'Metro Manila',
        south: 14.0,
        west: 120.5,
        north: 15.0,
        east: 121.5,
        created: '2026-01-01T00:00:00',
        source: 'overpass',
        timestamp: '2026-01-01T00:00:00',
        cells: 4,
        bytes: 1000,
        squares: 0,
      ).toJson()));

      await _show(t, const PinScreen(initialName: 'test'));
      // vehicular: the squares warning never applies
      expect(find.textContaining('downloaded before squares were included'), findsNothing);

      await t.tap(find.text('Everything walkable'));
      await t.pump();
      expect(find.textContaining('downloaded before squares were included'), findsOneWidget);
    });
  });

  group('library card badge (item 4)', () {
    testWidgets('a walkable study shows the WALKABLE badge; a vehicular one does not', (t) async {
      void study(String id, String? variant) {
        final d = Directory('$appDocs/studies/$id')..createSync(recursive: true);
        File('${d.path}/meta.json').writeAsStringSync(jsonEncode({
          'lat': 14.5547,
          'lon': 121.0244,
          'radii': [400.0],
          'saved': '2026-09-01T00:00:00',
          'name': id,
          'graph_variant': ?variant,
        }));
        File('${d.path}/engine_out.json').writeAsStringSync('{}');
      }

      study('14.5547_121.0244', null);
      study('14.5547_121.0244_ped', 'pedestrian');
      // skip the first-run onboarding detour (studies_screen.dart checks
      // this flag in a post-frame callback) so the library itself renders
      File('$appDocs/onboarded').writeAsStringSync('1');

      await _show(t, const StudiesScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('WALKABLE'), findsOneWidget);
    });
  });

  group('regions card (item 6)', () {
    Region region({required bool complete, required int squares}) => Region(
          id: 'r1',
          name: 'Metro Manila',
          south: 14.0,
          west: 120.5,
          north: 15.0,
          east: 121.5,
          created: '2026-01-01T00:00:00',
          source: 'overpass',
          timestamp: '2026-01-01T00:00:00',
          cells: 4,
          bytes: 1000,
          complete: complete,
          squares: squares,
        );

    testWidgets('a complete region with no squares offers Update squares and is badged', (t) async {
      final rdir = Directory('$appDocs/regions/r1')..createSync(recursive: true);
      File('${rdir.path}/region.json')
          .writeAsStringSync(jsonEncode(region(complete: true, squares: 0).toJson()));

      await _show(t, const RegionsScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Update squares'), findsOneWidget);
      expect(find.text('NO SQUARES'), findsOneWidget);
    });

    testWidgets('a region already topped up shows no button, just the badge', (t) async {
      final rdir = Directory('$appDocs/regions/r1')..createSync(recursive: true);
      File('${rdir.path}/region.json')
          .writeAsStringSync(jsonEncode(region(complete: true, squares: 1).toJson()));

      await _show(t, const RegionsScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Update squares'), findsNothing);
      expect(find.text('SQUARES'), findsOneWidget);
    });

    testWidgets('an incomplete region offers Resume, not Update squares', (t) async {
      final rdir = Directory('$appDocs/regions/r1')..createSync(recursive: true);
      File('${rdir.path}/region.json')
          .writeAsStringSync(jsonEncode(region(complete: false, squares: 0).toJson()));

      await _show(t, const RegionsScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Update squares'), findsNothing);
      expect(find.text('Resume'), findsOneWidget);
    });
  });
}
