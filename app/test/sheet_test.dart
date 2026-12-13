// P14: a frame exports as a picture a reader could mistake for a page of the
// atlas. The two painters are separate — the PDF keeps its own — so this
// holds them together: the same titles and the same legend, value for
// value, for every measure and radius of a real (small) study; and the
// picture itself is the size asked for, drawn, and a valid JPEG or PNG.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_pdf.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/frames.dart';
import 'package:foreground/sheet.dart';

import 'pdf_text_helper.dart';
import 'package:image/image.dart' as img;

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory study;
  late AtlasData data;

  setUpAll(() async {
    study = Directory.systemTemp.createTempSync('sheet_test');
    if (!File(_fixture).existsSync()) return;
    final out = await engine.runStudy(
        jsonEncode({
          'pin_lat': _lat,
          'pin_lon': _lon,
          'study_radius_m': 400.0,
          'radii': [100.0, 250.0, 400.0],
          'include_rn': true,
        }),
        File(_fixture).readAsStringSync());
    File('${study.path}/engine_out.json').writeAsStringSync(out);
    File('${study.path}/meta.json')
        .writeAsStringSync(jsonEncode({'lat': _lat, 'lon': _lon, 'name': 'Irregular'}));
    data = AtlasData.load('${study.path}/engine_out.json', _lat, _lon);
  });
  tearDownAll(() => study.deleteSync(recursive: true));

  SheetSpec spec(String measure, String radius) => SheetSpec(
        frame: StudyFrame(
            name: 'Whole study',
            lat: _lat,
            lon: _lon,
            widthM: 900,
            heightM: 600,
            measure: measure,
            radius: radius),
        studyName: 'Irregular',
        pinLat: _lat,
        pinLon: _lon,
        studyM: 400,
        satOpacity: 0.6,
        date: '2026-09-18',
      );

  test('the picture prints what the atlas prints: titles and every legend value',
      () async {
    if (!File(_fixture).existsSync()) return;
    final pdf = '${study.path}/atlas.pdf';
    await buildAtlasPdf(
      enginePayloadPath: '${study.path}/engine_out.json',
      lat: _lat,
      lon: _lon,
      place: '$_lat, $_lon',
      outPath: pdf,
      studyName: 'Irregular',
      studyM: 400,
      foregroundSection: false,
      compress: false,
    );
    final text = extractPdfTokens(pdf).map((t) => '($t)').join(' ');
    var checked = 0;
    for (final m in atlasMeasures) {
      for (final r in data.radii) {
        final sp = spec(m, r);
        // same words, from the same function
        expect(sp.title, atlasMapTitle(m, r));
        final rows = sheetLegendRows(sp, data);
        expect(rows,
            atlasLegendRows(data.classRanges(sp.key), noValue: data.noValueCount(sp.key)));
        // and they really are on the atlas's pages: every number the
        // picture's legend prints is a word the PDF drew
        for (final row in rows) {
          for (final word in row.range.split(' - ')) {
            expect(text, contains('($word)'), reason: '$m R$r legend "$word"');
          }
          checked++;
        }
      }
    }
    expect(checked, greaterThan(20));
  });

  testWidgets('a sheet renders at the width asked, drawn, as JPEG and PNG', (t) async {
    if (!File(_fixture).existsSync()) return;
    final sp = spec('NACH', '400');
    final jpg = (await t.runAsync(() => renderSheet(sp, data, const [], 2048, SheetFormat.jpeg)))!;
    expect(jpg.sublist(0, 3), [0xFF, 0xD8, 0xFF], reason: 'a JPEG');
    final png = (await t.runAsync(() => renderSheet(sp, data, const [], 2048, SheetFormat.png)))!;
    expect(png.sublist(1, 4), 'PNG'.codeUnits);
    final im = img.decodePng(Uint8List.fromList(png))!;
    expect(im.width, 2048);
    expect(im.height, (2048 * sheetPageH / sheetPageW).round());
    // the page is white, the map ground dark, and the network is drawn in
    // the spectrum: count pixels near the highest class colour
    final corner = im.getPixel(4, 4);
    expect(corner.r, greaterThan(240));
    final centre = im.getPixel(im.width ~/ 2, im.height ~/ 2);
    expect(centre.r + centre.g + centre.b, lessThan(3 * 200));
    var red = 0;
    for (var y = 0; y < im.height; y += 3) {
      for (var x = 0; x < im.width; x += 3) {
        final p = im.getPixel(x, y);
        if (p.r > 200 && p.g < 60 && p.b < 60) red++;
      }
    }
    expect(red, greaterThan(50), reason: 'the top class is drawn');
    expect(sp.fileName(2048, SheetFormat.jpeg),
        'Irregular_Whole_study_NACH_R400_2048px.jpg');
  });
}
