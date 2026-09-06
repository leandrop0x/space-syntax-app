// Bundle sharing: zip Documents/export_latest and hand it to the iOS share
// sheet (AirDrop, Files, Mail, ...). Answers "how does it export?" visibly.
//
// The zip is built in a BACKGROUND ISOLATE: large studies produce hundreds of
// MB of CSV/GeoJSON, and compressing that on the UI thread froze the app long
// enough for iOS's watchdog to kill it (field report, issue #11).

import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Rect;
import 'package:archive/archive_io.dart';
import 'package:share_plus/share_plus.dart';

/// What is in the bundle and how to run it again. Written for someone who has
/// never seen the app — a reviewer, or the analyst in two years.
String _reproduceNote(bool hasEdits) {
  final corrections = hasEdits
      ? '  corrections.json       manual corrections - link, unlink, extend,\n'
          '                         straighten, gate - replayed in this order on\n'
          '                         every run. WITHOUT THIS FILE THE STUDY\n'
          '                         CANNOT BE REPRODUCED.\n'
      : '';
  final editsFlag = hasEdits ? ' --edits corrections.json' : '';
  return 'SpaceSyntaxApp study bundle\n'
      '===========================\n'
      '\n'
      'WHAT IS HERE\n'
      '\n'
      '  manifest.json          every parameter this study was run with: the\n'
      '                         pin, the radii, the study radius, the\n'
      '                         projection (EPSG), the cleaning preset and\n'
      '                         thresholds, and the OpenStreetMap extract own\n'
      '                         source and timestamp.\n'
      '  results_*.csv          one row per segment: node count, total depth\n'
      '                         and choice at every radius, plus NACH and NAIN.\n'
      '  results_*.geojson      the same values carried on the geometry, for GIS.\n'
      '  summary_stats.csv      per-radius summary.\n'
      '  cleaning_log.csv       every automatic change, by rule, with its reason.\n'
      '  cleaning_marks.json    where each of those changes happened.\n'
      '  gates.json             manual gates: streets cut to model real exclusion.\n'
      '$corrections'
      '\n'
      'HOW TO REPRODUCE IT\n'
      '\n'
      '  The analysis is an independent implementation of angular segment\n'
      '  analysis (tulip-1024), held to exact agreement with depthmapX on node\n'
      '  count, total depth and choice at every radius tested.\n'
      '  Source: github.com/leandrop0x/space-syntax-app\n'
      '\n'
      '    ss-cli run --extract <extract.json> \\\n'
      '      --lat <manifest pin_lat> --lon <manifest pin_lon> \\\n'
      '      --study-m <manifest study_radius_m> \\\n'
      '      --radii <manifest radii> --rn \\\n'
      '      --gates gates.json$editsFlag \\\n'
      '      --out ./out\n'
      '\n'
      '  The extract itself is not included: it can be hundreds of megabytes.\n'
      '  manifest.json names its source and timestamp so the same data can be\n'
      '  fetched again for the same pin and radius.\n'
      '\n'
      'IF CHOICE WAS SAMPLED\n'
      '\n'
      '  A study may estimate choice from a random sample of origins outside\n'
      '  the study area, which is unbiased but carries sampling error. When it\n'
      '  does, every map says so and names the sampling fraction and the seed;\n'
      '  re-running with that seed reproduces it exactly. Node count and total\n'
      '  depth are never sampled.\n'
      '\n'
      'DATA\n'
      '\n'
      '  Street network (c) OpenStreetMap contributors, ODbL 1.0.\n'
      '  Satellite imagery (c) Esri and its data providers.\n';
}

/// Top-level worker (Isolate.run closures must not capture State frames).
Future<String> _zipBundle(String docs, String label, String studyDir) async {
  final src = Directory('$docs/export_latest');
  if (!src.existsSync()) {
    throw Exception('No export yet — run Normalisation first.');
  }
  final zipPath = '$docs/study_$label.zip';
  final old = File(zipPath);
  if (old.existsSync()) old.deleteSync();
  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  for (final f in src.listSync().whereType<File>()) {
    await encoder.addFile(f);
  }
  // L3: the analyst's own corrections. They were replayed on every run and
  // written to the audit log, but never left the device — so a reviewer
  // holding the bundle could see THAT the network had been corrected and
  // never reproduce it. This is the same file the app replays.
  final edits = File('$studyDir/edits.json');
  final hasEdits = edits.existsSync();
  if (hasEdits) {
    await encoder.addFile(edits, 'corrections.json');
  }
  // and the marks that say where each automatic rule acted
  final marks = File('$studyDir/cleaning_marks.json');
  if (marks.existsSync()) {
    await encoder.addFile(marks, 'cleaning_marks.json');
  }
  encoder.addArchiveFile(
      ArchiveFile.string('REPRODUCE.txt', _reproduceNote(hasEdits)));
  encoder.close();
  return zipPath;
}

/// Build the bundle and hand it over. [deliver] lets the caller choose how —
/// a save panel on a desktop, the share sheet on a phone; without it this
/// falls back to the share sheet.
Future<void> shareExportBundle(String docs, String label,
    {Rect? origin,
    String studyDir = '',
    Future<void> Function(String path, String suggested, String subject,
            String mime)?
        deliver}) async {
  final dir = studyDir.isEmpty ? '$docs/studies/$label' : studyDir;
  final zipPath = await Isolate.run(() => _zipBundle(docs, label, dir));
  if (deliver != null) {
    await deliver(zipPath, 'study_$label.zip',
        'SpaceSyntaxApp study $label', 'application/zip');
    return;
  }
  await Share.shareXFiles(
    [XFile(zipPath, mimeType: 'application/zip')],
    subject: 'SpaceSyntaxApp study $label',
    text: 'Space syntax study bundle: results (CSV, GeoJSON), the cleaning '
        'log, the manual corrections that were replayed, and REPRODUCE.txt '
        'saying how to run it again. Data (c) OpenStreetMap contributors, ODbL.',
    // required on iPad: the share sheet is a popover and must be anchored
    sharePositionOrigin: origin,
  );
}
