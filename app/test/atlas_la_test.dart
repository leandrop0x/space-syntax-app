// Downtown LA at 10 km — 250,000 segments — is the study that took the Mac
// down: the atlas reached 636 MB and the export ate 48 GB before it was
// force-quit (2026-09-05). This builds that same atlas under the chooser's
// default selection and reports what it costs, so the fix is measured.
//
//   ATLAS_STUDY=/path/to/a/COPY/of/studies/34.0578_-118.2454 \
//     flutter test test/atlas_la_test.dart
//
// Point it at a copy of the study folder, never the app's live container:
// the OS can hold that folder while the app is open, and a test reading it
// hangs (round 41, step 3b).

import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/atlas_data.dart';
import 'package:foreground/atlas_options.dart';
import 'package:foreground/atlas_pdf.dart';

String mb(int b) => '${(b / 1048576).toStringAsFixed(0)} MB';

void main() {
  final dir = Platform.environment['ATLAS_STUDY'] ?? '';

  test('the big-city atlas builds within budget', () async {
    if (dir.isEmpty || !File('$dir/engine_out.json').existsSync()) {
      markTestSkipped('set ATLAS_STUDY to a saved study directory');
      return;
    }
    final meta = jsonDecode(File('$dir/meta.json').readAsStringSync())
        as Map<String, dynamic>;
    final lat = (meta['lat'] as num).toDouble();
    final lon = (meta['lon'] as num).toDouble();
    final data = AtlasData.loadFor(dir, lat, lon);
    final choice = defaultAtlasChoice(data.radii, data.segmentCount);
    // ignore: avoid_print
    print('study     : ${data.segmentCount} segments, ${data.radii.length} radii');
    // ignore: avoid_print
    print('selection : ${choice.measures.join("+")} x ${choice.radii.length} radii, '
        'foreground ${choice.foreground ? "on" : "off"} '
        '= ${atlasPageCount(choice.measures.length, choice.radii.length, choice.foreground)} pages');

    final out = '${Directory.systemTemp.path}/atlas_la.pdf';
    final t = DateTime.now();
    await buildAtlasPdf(
      enginePayloadPath: '$dir/engine_out.json',
      lat: lat,
      lon: lon,
      place: 'Los Angeles',
      outPath: out,
      epsg: (meta['epsg'] as num?)?.toInt(),
      studyM: (meta['study_m'] as num?)?.toDouble(),
      measures: choice.measures,
      radii: choice.radii,
      foregroundSection: choice.foreground,
    );
    final size = File(out).lengthSync();
    // ignore: avoid_print
    print('built     : ${mb(size)} in ${DateTime.now().difference(t).inSeconds}s');
    // ignore: avoid_print
    print('peak rss  : ${mb(ProcessInfo.maxRss)}');
    expect(size, lessThan(300 * 1024 * 1024));
    expect(ProcessInfo.maxRss, lessThan(6 * 1024 * 1024 * 1024));
  }, timeout: const Timeout(Duration(minutes: 30)));
}
