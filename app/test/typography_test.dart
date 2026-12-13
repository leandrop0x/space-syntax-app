// L2.1 & L2.2 (Build 53 candidate): bundled OFL IBM Plex Sans + Mono fonts,
// full Unicode PDF atlas rendering with zero font warnings, clean open-source
// package metadata, and untouched store bundle IDs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;

import 'pdf_text_helper.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

void main() {
  group('L2.1 bundled OFL fonts', () {
    test('all four IBM Plex TTF assets and OFL licence exist', () {
      for (final f in [
        'assets/fonts/IBMPlexSans-Regular.ttf',
        'assets/fonts/IBMPlexSans-Bold.ttf',
        'assets/fonts/IBMPlexMono-Regular.ttf',
        'assets/fonts/IBMPlexMono-Bold.ttf',
        'assets/fonts/OFL-IBM-Plex.txt',
      ]) {
        expect(File(f).existsSync(), isTrue, reason: 'missing $f');
        expect(File(f).lengthSync(), greaterThan(1000));
      }
    });

    test('PDF atlas renders accented Unicode study names with zero warnings',
        () async {
      if (!File(_fixture).existsSync()) return;
      final dir = Directory.systemTemp.createTempSync('unicode_atlas');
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

      final captured = <String>[];
      final oldDebugPrint = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) captured.add(m);
      };
      final pdfPath = '${dir.path}/unicode.pdf';
      try {
        await runZoned(
          () => buildAtlasPdf(
            enginePayloadPath: '${dir.path}/engine_out.json',
            lat: _lat,
            lon: _lon,
            place: '$_lat, $_lon',
            outPath: pdfPath,
            studyName: 'Plaça de Catalunya — Straße Ñ',
            epsg: 32651,
            studyM: 400,
            measures: const ['NACH'],
            radii: const ['400'],
            foregroundSection: false,
            compress: false,
            inProcess: true,
          ),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => captured.add(line),
          ),
        );
      } finally {
        debugPrint = oldDebugPrint;
      }

      expect(captured, isEmpty,
          reason: 'Expected zero PDF font/Unicode warnings, got: $captured');
      final text = extractPdfText(pdfPath);
      expect(text, contains('Plaça'));
      expect(text, contains('Catalunya'));
      expect(text, contains('Straße'));
      expect(text, contains('Ñ'));
    });
  });

  group('L2.2 open-source metadata & store ID guardrail', () {
    test('pubspec.yaml has open-source description and declares bundled fonts',
        () {
      final pub = File('pubspec.yaml').readAsStringSync();
      expect(pub, contains('name: foreground'));
      expect(pub, isNot(contains('A new Flutter project.')));
      expect(pub, contains('family: IBMPlexSans'));
      expect(pub, contains('family: IBMPlexMono'));
      // Owner ruling: keep app independent and unbranded from commercial studio
      expect(pub.toLowerCase(), isNot(contains('placewright')));
      expect(pub.toLowerCase(), isNot(contains('consilio')));
    });

    test('store application/bundle ID dev.leandrop0x.foreground is untouched',
        () {
      final androidGradle =
          File('android/app/build.gradle.kts').readAsStringSync();
      expect(androidGradle, contains('dev.leandrop0x.foreground'));
      final iosPbx =
          File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(iosPbx, contains('dev.leandrop0x.foreground'));
      final macPbx =
          File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(macPbx, contains('dev.leandrop0x.foreground'));
    });
  });
}
