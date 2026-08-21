// Bundle sharing: zip Documents/export_latest and hand it to the iOS share
// sheet (AirDrop, Files, Mail, ...). Answers "how does it export?" visibly.

import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:share_plus/share_plus.dart';

Future<void> shareExportBundle(String docs, String label) async {
  final src = Directory('$docs/export_latest');
  if (!src.existsSync()) {
    throw Exception('No export yet — run Normalisation first.');
  }
  final zipPath = '$docs/study_$label.zip';
  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  for (final f in src.listSync().whereType<File>()) {
    await encoder.addFile(f);
  }
  encoder.close();
  await Share.shareXFiles(
    [XFile(zipPath, mimeType: 'application/zip')],
    subject: 'SpaceSyntaxApp study $label',
    text: 'Space syntax study bundle (CSV, GeoJSON, cleaning log, manifest). '
        'Data (c) OpenStreetMap contributors, ODbL.',
  );
}
