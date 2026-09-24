// P26 / step 3b: the printed atlas and the picture export describe the faded
// streets truthfully for either kind of study. A pin study keeps the words it
// has always printed — frozen here verbatim from main — and a region study,
// which has no circle, names the band along its edge.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/frames.dart';
import 'package:foreground/sheet.dart';

const _fixture = '../tools/fixtures-irregular.json';

// main's own wording (atlas_pdf.dart at 8a6b226), copied verbatim
const _mainMapNote =
    'Quantile classes within the study area; the faded spectrum '
    'beyond the broken circle is the analysed buffer - values '
    'there increasingly miss the network past the map edge. ';
const _mainCoverFade =
    'and the analysed buffer beyond the broken circle keeps the same colour scale, faded. ';

/// Every text string a PDF draws, in order (the document is uncompressed).
List<String> _pdfStrings(String path) =>
    RegExp(r'\((?:[^()\\]|\\.)*\)')
        .allMatches(latin1.decode(File(path).readAsBytesSync()))
        .map((m) => m.group(0)!)
        .toList();

SheetSpec _spec({double? band}) => SheetSpec(
  frame: const StudyFrame(
    name: 'F',
    measure: 'NACH',
    radius: '400',
    lat: 14.42,
    lon: 121.02,
    widthM: 800,
    heightM: 600,
  ),
  studyName: 'Irregular',
  pinLat: 14.42,
  pinLon: 121.02,
  studyM: band == null ? 400 : null,
  regionBandM: band,
  satOpacity: 0.6,
  date: '2026-09-24',
);

void main() {
  test('a pin study\'s words are main\'s, verbatim', () {
    expect(atlasMapNoteFor(), _mainMapNote);
    expect(atlasMapNote, _mainMapNote);
    expect(atlasCoverFadeNote(), _mainCoverFade);
    expect(_spec().footer(null), contains(_mainMapNote));
  });

  test('a region study names the band along its edge, and no circle', () {
    for (final (band, words) in [
      (800.0, '800 m'),
      (2000.0, '2 km'),
      (1200.0, '1.2 km'),
    ]) {
      final note = atlasMapNoteFor(regionBandM: band);
      expect(note, contains('within $words of the region\'s edge'));
      expect(note, isNot(contains('circle')));
      final cover = atlasCoverFadeNote(regionBandM: band);
      expect(cover, contains('within $words of the region\'s edge'));
      expect(cover, isNot(contains('circle')));
      final footer = _spec(band: band).footer(null);
      expect(footer, contains(note));
      expect(footer, isNot(contains('circle')));
    }
  });

  test(
    'in a built atlas: the circle for a pin study, the edge band for a region',
    () async {
      if (!File(_fixture).existsSync()) {
        markTestSkipped('no fixture at $_fixture');
        return;
      }
      final dir = Directory.systemTemp.createTempSync('atlas_wording');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/engine_out.json').writeAsStringSync(
        await engine.runStudy(
          jsonEncode({
            'pin_lat': 14.42,
            'pin_lon': 121.02,
            'study_radius_m': 400.0,
            'radii': [100.0, 250.0, 400.0],
            'include_rn': false,
          }),
          File(_fixture).readAsStringSync(),
        ),
      );
      Future<List<String>> build(String name, {double? band}) async {
        await buildAtlasPdf(
          enginePayloadPath: '${dir.path}/engine_out.json',
          lat: 14.42,
          lon: 121.02,
          place: '14.4200, 121.0200',
          outPath: '${dir.path}/$name.pdf',
          studyName: 'Irregular',
          epsg: 32651,
          studyM: band == null ? 400 : null,
          regionBandM: band,
          measures: const ['NACH'],
          radii: const ['400'],
          foregroundSection: false,
          compress: false,
        );
        return _pdfStrings('${dir.path}/$name.pdf');
      }

      final pin = await build('pin');
      final region = await build('region', band: 400);
      // the pdf writes each word as its own string
      expect(pin, contains('(circle)'));
      expect(pin, isNot(contains('(edge;)')));
      expect(region, isNot(contains('(circle)')));
      expect(region.where((s) => s == '(region\'s)'), isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
