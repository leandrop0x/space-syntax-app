// P23: one width rule for the whole app. Below 700 points every screen keeps
// its phone layout; at or above it the screens use the width. Laid out here at
// a phone (390), a tablet (1024) and a desktop window (1600): the Library's
// column count, Regions and Region download putting the map BESIDE the panel,
// and every touched screen fitting without an overflow (a layout that does not
// fit throws in a widget test — the striped bar a real screen would show).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/screens/breakpoints.dart';
import 'package:foreground/screens/credits_screen.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/onboarding_screen.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/region_download_screen.dart';
import 'package:foreground/screens/regions_screen.dart';
import 'package:foreground/screens/studies_screen.dart';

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

Future<void> _show(WidgetTester t, Size size, Widget screen) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: screen,
    ),
  );
  await t.pump(const Duration(milliseconds: 300));
}

Region _region(String id, double s, double w, double n, double e) => Region(
  id: id,
  name: 'Region $id',
  south: s,
  west: w,
  north: n,
  east: e,
  created: '2026-01-01T00:00:00',
  source: 'overpass',
  timestamp: '2026-01-01T00:00:00',
  cells: 4,
  bytes: 1000,
  complete: true,
  squares: 1,
);

/// The map sits beside the panel: to its left, sharing the same band of the
/// screen, and the larger of the two.
void _expectBeside(WidgetTester t, String mapKey, String panelKey) {
  final map = t.getRect(find.byKey(ValueKey(mapKey)));
  final panel = t.getRect(find.byKey(ValueKey(panelKey)));
  expect(map.right, lessThanOrEqualTo(panel.left), reason: 'map left of panel');
  expect(map.top, closeTo(panel.top, 1), reason: 'same row');
  expect(map.bottom, closeTo(panel.bottom, 1), reason: 'same row');
  expect(map.width, greaterThan(panel.width), reason: 'map takes the width');
  expect(panel.width, sidePanelWidth);
}

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('wide_layouts_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    // skip the first-run onboarding detour so the Library itself renders
    File('$appDocs/onboarded').writeAsStringSync('1');
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    for (final sub in ['studies', 'regions']) {
      final d = Directory('$appDocs/$sub');
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    _mockChannels();
  });

  test('the breakpoint is the results screen\'s 700 points', () {
    expect(wideBreakpoint, 700.0);
    expect(isWide(const BoxConstraints(maxWidth: 699.9)), isFalse);
    expect(isWide(const BoxConstraints(maxWidth: 700)), isTrue);
  });

  test('Library columns: cards about 280-320 wide, never fewer than two', () {
    // the grid's width at the three test sizes: the window less 24 a side
    expect(libraryColumns(1024 - 48), 3);
    expect(libraryColumns(1600 - 48), 5);
    for (var w = 652.0; w <= 3000; w += 1) {
      final n = libraryColumns(w);
      expect(n, greaterThanOrEqualTo(2));
      final card = (w - 10 * (n - 1)) / n;
      expect(card, greaterThanOrEqualTo(280), reason: 'at $w: $n x $card');
      // one more column would squeeze cards under 280
      final tighter = (w - 10 * n) / (n + 1);
      expect(tighter, lessThan(280), reason: 'at $w');
    }
  });

  testWidgets('phone Onboarding keeps its look when the screen has room', (
    t,
  ) async {
    // a phone tall enough for the test font's text: nothing to scroll, the
    // button at the foot of the screen and the text centred above it — the
    // page as it always looked
    const size = Size(390, 1600);
    await _show(t, size, const OnboardingScreen());
    expect(t.takeException(), isNull);
    final scroll = t.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const ValueKey('onboarding-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scroll.position.maxScrollExtent, 0);
    final button = t.getRect(find.text('Drop your first pin'));
    expect(
      size.height - button.bottom,
      lessThan(28 + 52),
      reason: 'the button sits at the foot',
    );
    final headline = t.getRect(
      find.text('See how your streets really connect'),
    );
    expect(
      headline.top,
      greaterThan(28 + 50),
      reason: 'the Spacer above still pushes the text down',
    );
  });

  for (final w in _widths.entries) {
    final wide = w.value.width >= wideBreakpoint;
    final label = '${w.key} (${w.value.width.round()} px)';

    testWidgets('$label: Library grid columns', (t) async {
      for (var i = 0; i < 8; i++) {
        final d = Directory('$appDocs/studies/14.55${i}0_121.0244')
          ..createSync(recursive: true);
        File('${d.path}/meta.json').writeAsStringSync(
          jsonEncode({
            'lat': 14.55 + i / 1000,
            'lon': 121.0244,
            'radii': [400.0],
            'saved': '2026-09-01T00:00:0$i',
            'name': 'Study $i',
          }),
        );
        File('${d.path}/engine_out.json').writeAsStringSync('{}');
      }
      await _show(t, w.value, const StudiesScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      final grid = t.widget<GridView>(find.byType(GridView));
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      final expected = switch (w.key) {
        'phone' => 2,
        'tablet' => 3,
        _ => 5,
      };
      expect(delegate.crossAxisCount, expected);
      // and the Library fills the window instead of a 560 column
      final gridWidth = t.getSize(find.byType(GridView)).width;
      if (wide) {
        expect(gridWidth, w.value.width - 48);
      } else {
        expect(gridWidth, lessThanOrEqualTo(560));
      }
    });

    testWidgets('$label: Regions puts the map beside the list', (t) async {
      for (final r in [
        _region('a', 14.0, 120.5, 15.0, 121.5),
        _region('b', 14.4, 120.9, 14.7, 121.2),
      ]) {
        final d = Directory('$appDocs/regions/${r.id}')
          ..createSync(recursive: true);
        File('${d.path}/region.json').writeAsStringSync(jsonEncode(r.toJson()));
      }
      await _show(t, w.value, const RegionsScreen());
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      expect(find.text('Region a'), findsOneWidget);
      if (!wide) {
        expect(find.byKey(const ValueKey('regions-map')), findsNothing);
        return;
      }
      _expectBeside(t, 'regions-map', 'regions-panel');
      RegionsOverviewPainter painterNow() =>
          t
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byKey(const ValueKey('regions-map')),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as RegionsOverviewPainter;
      final size = t.getSize(find.byKey(const ValueKey('regions-map')));
      // nothing selected: the map fits every region; a tap on its centre
      // lands in the nested, smaller region, a tap in the corner in neither
      expect(painterNow().selected, isNull);
      expect(painterNow().regionAt(size, size.center(Offset.zero))?.id, 'b');
      expect(painterNow().regionAt(size, const Offset(1, 1)), isNull);
      // picking a card selects that region and marks it
      await t.tap(find.text('Region b'));
      await t.pump();
      Color edgeOf(String name) {
        final card = find
            .ancestor(of: find.text(name), matching: find.byType(Container))
            .last;
        final deco = t.widget<Container>(card).decoration! as BoxDecoration;
        return (deco.border! as Border).top.color;
      }

      expect(edgeOf('Region b'), isNot(edgeOf('Region a')));
      expect(painterNow().selected?.id, 'b');
      // picking it again shows them all
      await t.tap(find.text('Region b'));
      await t.pump();
      expect(painterNow().selected, isNull);
      expect(edgeOf('Region b'), edgeOf('Region a'));
    });

    testWidgets(
      '$label: Region download puts the map beside the controls, search above them',
      (t) async {
        await _show(t, w.value, const RegionDownloadScreen());
        expect(t.takeException(), isNull);
        expect(find.text('Download this area'), findsOneWidget);
        expect(find.byKey(const ValueKey('place-search')), findsOneWidget);
        if (!wide) {
          expect(
            find.byKey(const ValueKey('region-download-map')),
            findsNothing,
          );
          return;
        }
        _expectBeside(t, 'region-download-map', 'region-download-panel');
      },
    );

    testWidgets('$label: Pin screen fits, with its search field', (t) async {
      await _show(t, w.value, const PinScreen(initialName: 'test'));
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('place-search')), findsOneWidget);
    });

    testWidgets('$label: Credits keeps a reading measure', (t) async {
      await _show(t, w.value, const CreditsScreen());
      expect(t.takeException(), isNull);
      if (!wide) return;
      final cols = t.getSize(find.byKey(const ValueKey('credits-columns')));
      // two columns, neither wider than a reading line
      expect((cols.width - 32) / 2, lessThanOrEqualTo(readingWidth));
      expect(cols.width, greaterThan(560), reason: 'no longer a phone column');
    });

    testWidgets('$label: Onboarding keeps a reading measure', (t) async {
      await _show(t, w.value, const OnboardingScreen());
      expect(t.takeException(), isNull);
      expect(find.text('Drop your first pin'), findsOneWidget);
      if (!wide) {
        // at 390 x 844 the test font's text is taller than the screen: the
        // page scrolls, and the button at its foot can be reached
        final scroll = t.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('onboarding-scroll')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(scroll.position.maxScrollExtent, greaterThan(0));
        await t.scrollUntilVisible(
          find.text('Drop your first pin'),
          200,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('onboarding-scroll')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(t.takeException(), isNull);
        return;
      }
      final cols = t.getSize(find.byKey(const ValueKey('onboarding-columns')));
      expect((cols.width - 56 - 56) / 2, lessThanOrEqualTo(readingWidth));
      expect(cols.width, greaterThan(480), reason: 'no longer a phone column');
    });
  }
}
