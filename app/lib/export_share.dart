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

/// Top-level worker (Isolate.run closures must not capture State frames).
Future<String> _zipBundle(String docs, String label) async {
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
  encoder.close();
  return zipPath;
}

Future<void> shareExportBundle(String docs, String label,
    {Rect? origin}) async {
  final zipPath = await Isolate.run(() => _zipBundle(docs, label));
  await Share.shareXFiles(
    [XFile(zipPath, mimeType: 'application/zip')],
    subject: 'SpaceSyntaxApp study $label',
    text: 'Space syntax study bundle (CSV, GeoJSON, cleaning log, manifest). '
        'Data (c) OpenStreetMap contributors, ODbL.',
    // required on iPad: the share sheet is a popover and must be anchored
    sharePositionOrigin: origin,
  );
}
