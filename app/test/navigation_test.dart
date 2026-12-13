// P12 and P9 on screen, without a display: the Library lists an interrupted
// study with its progress and a Continue; every screen can be left; Esc, ⌘[,
// ⌘⇧H and ⌘R go where they say; and the Mac window title follows the screen.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/main.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/user_profile.dart';

final titles = <String>[];

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(const MethodChannel('dev.leandrop0x.foreground/window'),
      (call) async {
    if (call.method == 'setTitle') titles.add(call.arguments as String);
    return null;
  });
  // the Mac menu bar, the iCloud and device channels have no host side here
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/cloud'), (_) async => false);
  m.setMockMethodCallHandler(
      const MethodChannel('dev.leandrop0x.foreground/device'), (_) async => null);
  m.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]));
}

Future<void> _chord(WidgetTester t, List<LogicalKeyboardKey> mods, LogicalKeyboardKey key) async {
  for (final k in mods) {
    await t.sendKeyDownEvent(k);
  }
  await t.sendKeyEvent(key);
  for (final k in mods.reversed) {
    await t.sendKeyUpEvent(k);
  }
  await t.pumpAndSettle();
}

void main() {
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('nav_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    File('$appDocs/onboarded').writeAsStringSync('1');
    UserProfile.save(
      appDocs,
      UserProfile(
        firstName: 'Leandro',
        lastName: 'Poco',
        updated: DateTime.utc(2026, 12, 13),
      ),
    );
    // an analysis the app did not survive: a start manifest and a checkpoint
    final dir = '$appDocs/studies/14.5547_121.0244';
    updateStudyMeta(dir, {
      'name': 'Makati CBD',
      'lat': 14.5547,
      'lon': 121.0244,
      'study_m': 2000.0,
      'radii': [400.0, 2000.0],
      'include_private': true,
      'status': 'running',
      'started': '2026-09-18T10:00:00',
      'analysis_started': true,
    });
    File('test/fixtures/ckpt_v3.bin').copySync('$dir/$checkpointFile');
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    titles.clear();
    _mockChannels();
  });

  testWidgets('Studies lists the interrupted study with its progress and Continue',
      (t) async {
    await t.pumpWidget(const ForegroundApp());
    await t.pumpAndSettle();
    expect(find.text('Studies'), findsWidgets);
    expect(find.text('INTERRUPTED'), findsOneWidget);
    expect(find.text('Makati CBD'), findsWidgets);
    expect(find.textContaining('Interrupted - 66% done, saved'), findsWidgets);
    expect(find.widgetWithText(FilledButton, 'Continue'), findsOneWidget);
    expect(titles.last, "Leandro's SpaceSyntax App");
  });

  testWidgets('Esc and ⌘[ go back, ⌘R opens Regions, ⌘⇧H goes home', (t) async {
    await t.pumpWidget(const ForegroundApp());
    await t.pumpAndSettle();
    // ⌘R: Regions, from anywhere
    await _chord(t, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyR);
    expect(find.text('Map regions'), findsOneWidget);
    expect(titles.last, 'Map regions');
    // Esc: back to Studies, and the title follows
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Map regions'), findsNothing);
    expect(titles.last, "Leandro's SpaceSyntax App");
    // two screens deep, then ⌘⇧H straight home
    await _chord(t, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyR);
    await t.tap(find.text('Download a new area'));
    await t.pumpAndSettle();
    expect(titles.last, 'Download an area');
    await _chord(t, [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.shiftLeft],
        LogicalKeyboardKey.keyH);
    expect(find.text('Download an area'), findsNothing);
    expect(find.text('Map regions'), findsNothing);
    expect(titles.last, "Leandro's SpaceSyntax App");
    // ⌘[ : back
    await _chord(t, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyR);
    await _chord(t, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.bracketLeft);
    expect(find.text('Map regions'), findsNothing);
  });

  testWidgets('the pin screen can be left: back and home are there', (t) async {
    await t.pumpWidget(const ForegroundApp());
    await t.pumpAndSettle();
    await t.tap(find.text('Drop a new pin'));
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    expect(find.text('Drop a pin'), findsOneWidget);
    expect(find.text('Study name'), findsOneWidget);
    expect(titles.last, 'New study');
    await t.tap(find.byIcon(Icons.home_outlined));
    await t.pumpAndSettle();
    expect(find.text('Drop a pin'), findsNothing);
    expect(titles.last, "Leandro's SpaceSyntax App");
  });

  testWidgets('Esc in a text box leaves the box, not the screen', (t) async {
    await t.pumpWidget(const ForegroundApp());
    await t.pumpAndSettle();
    await t.tap(find.text('Drop a new pin'));
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    await t.tap(find.byType(TextField).first);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Drop a pin'), findsOneWidget, reason: 'still on the pin screen');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Drop a pin'), findsNothing);
  });

  testWidgets('on a Mac the menu bar carries Go: Studies, Regions, Back', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final sent = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.menu, (call) async {
      if (call.method == 'Menu.setMenus') sent.add(call.arguments);
      return null;
    });
    await t.pumpWidget(const ForegroundApp());
    await t.pumpAndSettle();
    final menus = '${sent.last}';
    for (final label in ['Go', 'Studies', 'Regions', 'Back', 'SpaceSyntaxApp', 'Window']) {
      expect(menus, contains(label));
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
