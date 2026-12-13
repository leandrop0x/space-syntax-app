// First-start personalisation ("[Logo] Leandro's SpaceSyntax App") plus
// analyst name & exact date/time stamped on PDF Atlases, frame sheets, and
// REPRODUCE.txt exports.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/export_share.dart';
import 'package:foreground/frames.dart';
import 'package:foreground/screens/welcome_profile_screen.dart';
import 'package:foreground/sheet.dart';
import 'package:foreground/user_profile.dart';

import 'pdf_text_helper.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

void main() {
  group('UserProfile persistence & possessive title', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('profile_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('formats possessive title and persists to profile.json', () {
      final p = UserProfile(
        firstName: 'Leandro',
        lastName: 'Poco',
        updated: DateTime.utc(2026, 12, 13, 12, 40),
      );
      expect(p.possessiveAppTitle, "Leandro's SpaceSyntax App");
      expect(p.fullName, 'Leandro Poco');

      final endsWithS = UserProfile(
        firstName: 'Carlos',
        lastName: 'Reyes',
        updated: DateTime.utc(2026, 12, 13),
      );
      expect(endsWithS.possessiveAppTitle, "Carlos' SpaceSyntax App");

      expect(UserProfile.load(tmp.path), isNull);
      UserProfile.save(tmp.path, p);
      final back = UserProfile.load(tmp.path)!;
      expect(back.firstName, 'Leandro');
      expect(back.lastName, 'Poco');
      expect(back.possessiveAppTitle, "Leandro's SpaceSyntax App");
    });

    test('rejects incomplete profile JSON', () {
      expect(UserProfile.fromJson({'first_name': 'Leandro', 'last_name': ''}), isNull);
      expect(UserProfile.fromJson({'first_name': '   ', 'last_name': 'Poco'}), isNull);
    });
  });

  group('ProfileGate & BrandTitleLockup widget flow', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('profile_ui_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    testWidgets('requires first & last name on first start, renders Logo before title, and remembers it',
        (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: ProfileGate(
            docsPath: tmp.path,
            child: const Scaffold(body: Text('APP_HOME_REACHED')),
          ),
        ),
      );
      expect(find.text('APP_HOME_REACHED'), findsNothing);
      expect(find.byKey(const ValueKey('brand-logo')), findsOneWidget);
      expect(find.text('SpaceSyntax App'), findsOneWidget);

      // Logo must sit to the LEFT of the title text
      final logoPos = t.getTopLeft(find.byKey(const ValueKey('brand-logo')));
      final titlePos = t.getTopLeft(find.byKey(const ValueKey('brand-title')));
      expect(logoPos.dx, lessThan(titlePos.dx));

      // Submitting blank fields is blocked
      await t.tap(find.byKey(const ValueKey('profile-continue')));
      await t.pump();
      expect(find.byKey(const ValueKey('profile-error')), findsOneWidget);
      expect(find.text('APP_HOME_REACHED'), findsNothing);

      // Typing first name updates live preview immediately
      await t.enterText(find.byKey(const ValueKey('profile-first-name')), 'Leandro');
      await t.pump();
      expect(find.text("Leandro's SpaceSyntax App"), findsOneWidget);

      // Still blocked without last name
      await t.tap(find.byKey(const ValueKey('profile-continue')));
      await t.pump();
      expect(find.byKey(const ValueKey('profile-error')), findsOneWidget);

      // Enter last name -> saves profile.json and enters app
      await t.enterText(find.byKey(const ValueKey('profile-last-name')), 'Poco');
      await t.tap(find.byKey(const ValueKey('profile-continue')));
      await t.pumpAndSettle();
      expect(find.text('APP_HOME_REACHED'), findsOneWidget);
      expect(UserProfile.load(tmp.path)?.fullName, 'Leandro Poco');

      // Subsequent launch skips welcome screen directly
      await t.pumpWidget(
        MaterialApp(
          home: ProfileGate(
            docsPath: tmp.path,
            child: const Scaffold(body: Text('APP_HOME_SECOND_LAUNCH')),
          ),
        ),
      );
      expect(find.text('APP_HOME_SECOND_LAUNCH'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-first-name')), findsNothing);
    });
  });

  group('Export analyst credit & export date/time', () {
    test('REPRODUCE.txt and frame sheet include analyst name and date/time', () {
      final ts = DateTime(2026, 12, 13, 20, 45);
      final stamp = formatExportDateTime(ts);
      expect(stamp, contains('2026-12-13 20:45'));

      final note = reproduceNoteForTest(
        false,
        analystName: 'Leandro Poco',
        exportedAt: ts,
      );
      expect(note, contains('Analyst:  Leandro Poco'));
      expect(note, contains('Exported: $stamp'));

      final spec = SheetSpec(
        frame: const StudyFrame(
          name: 'CBD',
          measure: 'NACH',
          radius: '800',
          lat: _lat,
          lon: _lon,
          widthM: 800,
          heightM: 600,
        ),
        studyName: 'Makati',
        pinLat: _lat,
        pinLon: _lon,
        studyM: 1000,
        satOpacity: 0.6,
        date: stamp,
        analystName: 'Leandro Poco',
      );
      final ftr = spec.footer(null);
      expect(ftr, contains(stamp));
      expect(ftr, contains('Leandro Poco via SpaceSyntaxApp'));
    });

    test('PDF Atlas cover stamps Analyst name and Exported date/time', () async {
      if (!File(_fixture).existsSync()) return;
      final dir = Directory.systemTemp.createTempSync('atlas_credit_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final outJson = await engine.runStudy(
        jsonEncode({
          'pin_lat': _lat,
          'pin_lon': _lon,
          'study_radius_m': 400.0,
          'radii': ['400'],
        }),
        File(_fixture).readAsStringSync(),
      );
      File('${dir.path}/engine_out.json').writeAsStringSync(outJson);

      final ts = DateTime(2026, 12, 13, 20, 45);
      final pdfPath = '${dir.path}/credited.pdf';
      await buildAtlasPdf(
        enginePayloadPath: '${dir.path}/engine_out.json',
        lat: _lat,
        lon: _lon,
        place: '$_lat, $_lon',
        outPath: pdfPath,
        studyName: 'Ayala',
        epsg: 32651,
        studyM: 400,
        measures: const ['NACH'],
        radii: const ['400'],
        foregroundSection: false,
        analystName: 'Leandro Poco',
        exportedAt: ts,
        compress: false,
        inProcess: true,
      );
      final text = extractPdfText(pdfPath);
      expect(text, contains('Analyst'));
      expect(text, contains('Leandro Poco'));
      expect(text, contains('Exported'));
      expect(text, contains('2026-12-13 20:45'));
    });
  });
}
