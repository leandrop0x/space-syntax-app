import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/screens/studies_screen.dart';
import 'package:foreground/screens/welcome_profile_screen.dart';
import 'package:foreground/user_profile.dart';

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
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/apple_search'),
    (_) async => false,
  );
  m.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

StudyResults _sampleResults() {
  final payload = jsonEncode({
    'variant': 'pedestrian',
    'radii': ['400', '800'],
    'counts': {'in_study': 2},
    'cleaning': {
      'junctions_induced': 3,
      'duplicates_removed': 1,
      'roundabouts_collapsed': 0,
      'slip_roads_removed': 0,
      'endpoints_healed': 2,
      'stubs_trimmed': 0,
      'junction_clusters_consolidated': 0,
      'internal_edges_dropped': 0,
      'gates_applied': 0,
      'private_excluded_share': 0.0,
      'shadow_footways_excluded_ways': 14,
      'shadow_footways_excluded_len_m': 1850.0,
      'components_kept': 1,
    },
    'segments': [
      {
        'coords': [
          [121.0200, 14.5540],
          [121.0240, 14.5580],
        ],
        'props': {
          'segment_id': 's1',
          'name': 'Ayala Avenue',
          'highway': 'primary',
          'length_m': 120.0,
          'in_study_area': true,
          'NACH_R400': 1.12,
          'NAIN_R400': 1.24,
          'CH_R400': 80.0,
          'TD_R400': 12.0,
          'NC_R400': 25.0,
          'NACH_R800': 1.18,
          'NAIN_R800': 1.31,
          'CH_R800': 140.0,
          'TD_R800': 19.0,
          'NC_R800': 42.0,
        },
      },
      {
        'coords': [
          [121.0220, 14.5520],
          [121.0220, 14.5590],
        ],
        'props': {
          'segment_id': 's2',
          'name': 'Paseo de Roxas',
          'highway': 'secondary',
          'length_m': 140.0,
          'in_study_area': true,
          'NACH_R400': 0.95,
          'NAIN_R400': 1.05,
          'CH_R400': 40.0,
          'TD_R400': 15.0,
          'NC_R400': 20.0,
          'NACH_R800': 1.02,
          'NAIN_R800': 1.12,
          'CH_R800': 90.0,
          'TD_R800': 22.0,
          'NC_R800': 35.0,
        },
      },
    ],
  });
  return StudyResults.parse(payload, 14.556, 121.022);
}

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('ui_layout_location_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    File('$appDocs/onboarded').writeAsStringSync('1');
    UserProfile.save(
      appDocs,
      UserProfile(
        firstName: 'Christopher',
        lastName: 'Montgomery',
        updated: DateTime.utc(2026, 12, 21),
      ),
    );
  });

  tearDownAll(() => root.deleteSync(recursive: true));

  testWidgets('StudiesScreen & WelcomeProfileScreen fit 360px phone without overflow', (
    tester,
  ) async {
    _mockChannels();
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: WelcomeProfileScreen(
          initial: UserProfile(
            firstName: 'Christopher',
            lastName: 'Montgomery',
            updated: DateTime.utc(2026, 12, 21),
          ),
          onSaved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('brand-title')), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const StudiesScreen()),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Studies'), findsOneWidget);
    // "Studies" gets full Expanded width rather than 50% split against Spacer
    final studiesBox = tester.getSize(find.text('Studies'));
    expect(studiesBox.width, greaterThan(110));
  });

  testWidgets('PinScreen shows labelled Your location pill at 360px phone width', (
    tester,
  ) async {
    _mockChannels();
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const PinScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('pin-my-location')), findsOneWidget);
    expect(find.text('Your location'), findsOneWidget);
  });

  testWidgets('ResultsScreen Your location button works in phone & wide layouts', (
    tester,
  ) async {
    _mockChannels();
    final res = _sampleResults();

    // 1. Phone layout (360x640): locate inside study + open cleanup report
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: ResultsScreen(
          results: res,
          place: '14.5560, 121.0220',
          studyName: 'Makati CBD',
          locate: () async => (14.556, 121.022),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('results-my-location')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('results-my-location')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 2. Wide layout (1000x700): locate outside study shows clear distance snackbar
    tester.view.physicalSize = const Size(1000, 700);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: ResultsScreen(
          results: res,
          place: '14.5560, 121.0220',
          studyName: 'Makati CBD',
          locate: () async => (14.700, 121.022),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Your location'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('results-my-location')));
    await tester.pumpAndSettle();
    expect(find.textContaining('km from this study'), findsOneWidget);
  });

  test('iOS Info.plist includes both location purpose strings (ITMS-90683)', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<key>NSLocationWhenInUseUsageDescription</key>'));
    expect(
      plist,
      contains('<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>'),
    );
  });
}
