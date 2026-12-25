// Bundle sharing: zip Documents/export_latest and hand it to the iOS share
// sheet (AirDrop, Files, Mail, ...). Answers "how does it export?" visibly.
//
// The zip is built in a BACKGROUND ISOLATE: large studies produce hundreds of
// MB of CSV/GeoJSON, and compressing that on the UI thread froze the app long
// enough for iOS's watchdog to kill it (field report, issue #11).

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Rect;
import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:share_plus/share_plus.dart';

import 'atlas_pdf.dart' show formatExportDateTime;
import 'user_profile.dart';

/// Where the last run's bundle sits, in the words of the person's own device
/// (the cleanup sheet's footer). The iPhone/iPad words are the ones it has
/// always had; Android keeps it in the app's private storage, which Files does
/// not show; on the Mac it is a real folder, so the path is given.
String exportLocationWords({
  required bool isAndroid,
  required bool isMacOS,
  required String docsPath,
  bool isDesktop = false,
}) {
  if (isAndroid) {
    return 'Bundle written to the app\'s private storage on every run (it does '
        'not show in Files) - use Share to send it out.';
  }
  if (isMacOS || isDesktop) {
    return 'Bundle exported to $docsPath/export_latest on every run.';
  }
  return 'Bundle exported to Files > StreetGraph > export_latest on every run.';
}

/// What is in the bundle and how to run it again. Written for someone who has
/// never seen the app — a reviewer, or the analyst in two years.
///
/// Item 4 (step 3): names the graph variant this study was run as, and the
/// shadow-footway switch when it applies, so a walkable bundle's own
/// reproduce command does not silently ask ss-cli for the vehicular network.
@visibleForTesting
String reproduceNoteForTest(bool hasEdits,
        {String graphVariant = 'vehicular',
        bool includeRn = true,
        bool nainPaper = true,
        bool excludeMotorways = false,
        bool splitCurvedRoads = false,
        String? analystName,
        DateTime? exportedAt}) =>
    _reproduceNote(hasEdits,
        graphVariant: graphVariant,
        includeRn: includeRn,
        nainPaper: nainPaper,
        excludeMotorways: excludeMotorways,
        splitCurvedRoads: splitCurvedRoads,
        analystName: analystName,
        exportedAt: exportedAt);

String _reproduceNote(bool hasEdits,
    {String graphVariant = 'vehicular',
    bool excludeShadowFootways = true,
    bool includeRn = true,
    bool nainPaper = true,
    bool excludeMotorways = false,
    bool splitCurvedRoads = false,
    String weightMode = 'none',
    bool slopeEnabled = false,
    double slopeStrength = 1.0,
    String? analystName,
    DateTime? exportedAt}) {
  final corrections = hasEdits
      ? '  corrections.json       manual corrections - link, unlink, extend,\n'
          '                         straighten, gate, draw_street, clear_polygon -\n'
          '                         replayed in this order on every run. WITHOUT\n'
          '                         THIS FILE THE STUDY CANNOT BE REPRODUCED.\n'
      : '';
  final editsFlag = hasEdits ? ' --edits corrections.json' : '';
  final isPedestrian = graphVariant == 'pedestrian';
  final variantFlag = isPedestrian ? ' --variant pedestrian' : '';
  final shadowFlag = isPedestrian && !excludeShadowFootways ? ' --no-shadow-footways' : '';
  // P33: the vehicular motorway switch
  final motorwayFlag = !isPedestrian && excludeMotorways ? ' --no-motorways' : '';
  final simplifyFlag =
      splitCurvedRoads ? ' --simplify-m ${isPedestrian ? '1.5' : '3'}' : '';
  // P26: a walkable study since build 41 runs without Rn
  final rnFlag = includeRn ? ' --rn' : '';
  // P31: which NAIN the tables carry — read from their own manifest
  final nainNote = nainPaper
      ? 'NAIN\n'
          '\n'
          '  NAIN_Rr = (NC + 2)^1.2 / TD - Hillier & Yang (2012), "Normalising\n'
          '  least angle choice in Depthmap", JOSS 3(2), Appendix 2, equation 3.\n'
          '  It has no value (an empty cell) where TD is 0: a segment that reaches\n'
          '  nothing at any angular depth. Two other conventions are carried\n'
          '  beside it, for comparison with other tools:\n'
          '    NAIN_tk_Rr = NC^1.2 / (TD + 2)   QGIS Space Syntax Toolkit; this\n'
          '                                     app\'s NAIN up to build 40\n'
          '    NAIN_mt_Rr = NC^1.2 / TD         the paper\'s main text\n'
          '  NACH_Rr = log(CH + 1) / log(TD + 3), the same paper\'s equation 2.\n'
          '\n'
      : 'NAIN\n'
          '\n'
          '  These tables were written before build 41: NAIN_Rr = NC^1.2 / (TD + 2)\n'
          '  (the QGIS Space Syntax Toolkit convention). From build 41, NAIN_Rr is\n'
          '  (NC + 2)^1.2 / TD - Hillier & Yang (2012), JOSS 3(2), Appendix 2, eq. 3.\n'
          '  Re-run the study to export it.\n'
          '\n';
  final variantNote = isPedestrian
      ? 'GRAPH VARIANT\n'
          '\n'
          '  This is a walkable network (squares, footways, paths and twinned\n'
          '  carriageways kept) - the reproduce command below carries --variant\n'
          '  pedestrian; running it without that flag reproduces a different,\n'
          '  vehicular-only study at the same pin.\n'
          '  Footways that shadow a kept street were '
          '${excludeShadowFootways ? 'treated as its sidewalk (the default; --no-shadow-footways turns it off)' : 'kept as independent paths (--no-shadow-footways, set for this study)'}.\n'
          '\n'
      : excludeMotorways
          ? 'MOTORWAYS LEFT OUT\n'
              '\n'
              '  This study was run with "Leave out motorways, expressways, tollways":\n'
              '  a way is left out if its highway tag is motorway or motorway_link, or\n'
              '  it is tagged motorroad=yes, expressway=yes or toll=yes. Plain trunk\n'
              '  roads are kept. The reproduce command below carries --no-motorways;\n'
              '  without it the same pin gives the whole vehicular network.\n'
              '\n'
          : '';
  final curveNote = splitCurvedRoads
      ? 'CURVE SPLITTING\n'
          '\n'
          '  This study was run with "Split curved roads at their bends":\n'
          '  sub-tolerance GPS jitter (${isPedestrian ? '1.5' : '3'} m) was simplified and remaining bends\n'
          '  were split into straight segments. The reproduce command below carries\n'
          ' $simplifyFlag; without it the engine keeps continuous polylines\n'
          '  between junctions (the default).\n'
          '\n'
      : '';
  final researchNotes = StringBuffer();
  if (weightMode != 'none') {
    researchNotes.write(
      'ORIGIN / DESTINATION WEIGHTING (Brandes 2001)\n'
      '\n'
      '  Mode: $weightMode. Each origin-destination pair contributes\n'
      '  w(origin) * w(destination) to Choice and weighted Total Depth.\n'
      '\n',
    );
  }
  if (slopeEnabled) {
    researchNotes.write(
      '3D SLOPE IMPEDANCE (Tobler 1993 Hiking Function)\n'
      '\n'
      '  Enabled (strength = ${slopeStrength.toStringAsFixed(2)}). Directed edge\n'
      '  effort uses Tobler (1993) v(s) = 6 * exp(-3.5 * |s + 0.05|) km/h\n'
      '  sampled from public AWS Open Data / Mapzen Terrarium DEM tiles.\n'
      '\n',
    );
  }
  final expTime = exportedAt ?? DateTime.now();
  final exportMeta = StringBuffer();
  if (analystName != null && analystName.trim().isNotEmpty) {
    exportMeta.writeln('Analyst:  ${analystName.trim()}');
  }
  exportMeta.writeln(
      'Exported: ${formatExportDateTime(expTime)} (${expTime.toUtc().toIso8601String()})');
  return 'StreetGraph study bundle\n'
      '========================\n'
      '$exportMeta'
      '\n'
      'WHAT IS HERE\n'
      '\n'
      '  manifest.json          every parameter this study was run with: the\n'
      '                         pin, the radii, the study radius, the\n'
      '                         projection (EPSG), the cleaning preset and\n'
      '                         thresholds, and the OpenStreetMap extract own\n'
      '                         source and timestamp.\n'
      '  results_*.csv          one row per segment: node count, total depth\n'
      '                         and choice at every radius, plus NACH and NAIN\n'
      '                         (see NAIN below).\n'
      '  results_*.geojson      the same values carried on the geometry, for GIS.\n'
      '  summary_stats.csv      per-radius summary.\n'
      '  cleaning_log.csv       every automatic change, by rule, with its reason.\n'
      '  cleaning_marks.json    where each of those changes happened.\n'
      '  gates.json             manual gates: streets cut to model real exclusion.\n'
      '$corrections'
      '\n'
      '$variantNote'
      '$curveNote'
      '$researchNotes'
      '$nainNote'
      'HOW TO REPRODUCE IT\n'
      '\n'
      '  The analysis uses StreetGraph\'s independent continuous-angle segment\n'
      '  engine (Dijkstra with Pareto metric-radius bounds and Brandes 2001\n'
      '  symmetric fractional betweenness; MIT / Apache-2.0).\n'
      '  Source: github.com/leandrop0x/streetgraph\n'
      '\n'
      '    ss-cli run --extract <extract.json> \\\n'
      '      --lat <manifest pin_lat> --lon <manifest pin_lon> \\\n'
      '      --study-m <manifest study_radius_m> \\\n'
      '      --radii <manifest radii>$rnFlag$variantFlag$shadowFlag$motorwayFlag$simplifyFlag \\\n'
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

/// The tables in export_latest are written by the most recent run — which
/// is not necessarily the study on screen. Until 2026-09-18 a bundle made
/// from an older study silently carried another study's CSV and GeoJSON.
/// Refuse instead, and say why.
void _checkExportIsThisStudy(String docs, String studyDir) {
  double? coord(Map? m, String k) => (m?[k] as num?)?.toDouble();
  Map<String, dynamic>? read(String path) {
    try {
      return jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  final manifest = read('$docs/export_latest/manifest.json');
  final pin = manifest?['pin'] as Map?;
  final meta = read('$studyDir/meta.json');
  final la = coord(pin, 'lat'), lo = coord(pin, 'lon');
  final sla = coord(meta, 'lat'), slo = coord(meta, 'lon');
  if (la == null || lo == null || sla == null || slo == null) return;
  if ((la - sla).abs() * 110600 > 25 || (lo - slo).abs() * 111320 > 25) {
    throw Exception('The exported tables on this device are from your most '
        'recent run (${la.toStringAsFixed(4)}, ${lo.toStringAsFixed(4)}), not '
        'this study. Run this study again to export its tables; its atlas '
        'and "Send to another device" work as they are.');
  }
  // Step 3: a vehicular and a walkable study can share the same pin (item 2)
  // — the pin-only check above would pass a vehicular export_latest off as
  // this walkable study's own tables (or the reverse), so the variant is
  // checked too.
  final exportVariant = (manifest?['graph_variant'] as String?) ?? 'vehicular';
  final studyVariant = (meta?['graph_variant'] as String?) ?? 'vehicular';
  if (exportVariant != studyVariant) {
    throw Exception('The exported tables on this device are from your most '
        'recent run, a $exportVariant study, not this $studyVariant one. '
        'Run this study again to export its tables; its atlas and "Send to '
        'another device" work as they are.');
  }
  if (manifest != null && manifest.containsKey('split_curved_roads')) {
    final exportSplit = manifest['split_curved_roads'] == true;
    final studySplit = meta?['split_curved_roads'] == true;
    if (exportSplit != studySplit) {
      throw Exception('The exported tables on this device were run with a '
          'different curve-splitting setting than this study. Run Recompute all '
          'to refresh the CSV and GeoJSON tables; its atlas and "Send to '
          'another device" work as they are.');
    }
  }
  final exportRadii = manifest?['radii_m'];
  final metaRadii = meta?['radii'];
  if (exportRadii is List && metaRadii is List) {
    final gotSet = exportRadii.map((e) => '$e').toSet();
    final includeRn =
        (meta?['include_rn'] as bool?) ?? (studyVariant != 'pedestrian');
    final wantSet = <String>{
      for (final r in metaRadii)
        if (r is num) r.toInt().toString(),
      if (includeRn) 'n',
    };
    if (gotSet.length != wantSet.length || !gotSet.containsAll(wantSet)) {
      throw Exception('The exported tables on this device do not match this '
          'study\'s current radii. Run Recompute all to refresh the CSV and '
          'GeoJSON tables; its atlas and "Send to another device" work as they are.');
    }
  }
}

/// Top-level worker (Isolate.run closures must not capture State frames).
Future<String> _zipBundle(String docs, String label, String studyDir) async {
  final src = Directory('$docs/export_latest');
  if (!src.existsSync()) {
    throw Exception('No export yet — run Normalisation first.');
  }
  _checkExportIsThisStudy(docs, studyDir);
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
  var graphVariant = 'vehicular';
  var excludeShadowFootways = true;
  var includeRn = true;
  var excludeMotorways = false;
  var splitCurvedRoads = false;
  try {
    final m = jsonDecode(File('$studyDir/meta.json').readAsStringSync())
        as Map<String, dynamic>;
    graphVariant = (m['graph_variant'] as String?) ?? 'vehicular';
    excludeShadowFootways = (m['exclude_shadow_footways'] as bool?) ?? true;
    includeRn = (m['include_rn'] as bool?) ?? true;
    excludeMotorways = m['exclude_motorways'] == true;
    splitCurvedRoads = m['split_curved_roads'] == true;
  } catch (_) {}
  // the tables' own manifest says which NAIN they carry (P31)
  var nainPaper = false;
  try {
    final man = jsonDecode(File('${src.path}/manifest.json').readAsStringSync())
        as Map<String, dynamic>;
    nainPaper = (man['nain_formula'] as Map?)?['NAIN'] == '(NC + 2)^1.2 / TD';
  } catch (_) {}
  final analystName = UserProfile.load(docs)?.fullName;
  encoder.addArchiveFile(ArchiveFile.string(
      'REPRODUCE.txt',
      _reproduceNote(hasEdits,
          graphVariant: graphVariant,
          excludeShadowFootways: excludeShadowFootways,
          includeRn: includeRn,
          nainPaper: nainPaper,
          excludeMotorways: excludeMotorways,
          splitCurvedRoads: splitCurvedRoads,
          analystName: analystName,
          exportedAt: DateTime.now())));
  encoder.close();
  return zipPath;
}

/// Build the bundle and hand it over. [deliver] lets the caller choose how —
/// a save panel on a desktop, the share sheet on a phone; without it this
/// falls back to the share sheet.
Future<void> shareExportBundle(String docs, String label,
    {Rect? origin,
    String studyDir = '',
    String? title,
    Future<void> Function(String path, String suggested, String subject,
            String mime)?
        deliver}) async {
  final dir = studyDir.isEmpty ? '$docs/studies/$label' : studyDir;
  final zipPath = await Isolate.run(() => _zipBundle(docs, label, dir));
  final subject = 'StreetGraph study ${title ?? label}';
  if (deliver != null) {
    await deliver(zipPath, 'study_$label.zip', subject, 'application/zip');
    return;
  }
  await Share.shareXFiles(
    [XFile(zipPath, mimeType: 'application/zip')],
    subject: subject,
    text: 'Space syntax study bundle: results (CSV, GeoJSON), the cleaning '
        'log, the manual corrections that were replayed, and REPRODUCE.txt '
        'saying how to run it again. Data (c) OpenStreetMap contributors, ODbL.',
    // required on iPad: the share sheet is a popover and must be anchored
    sharePositionOrigin: origin,
  );
}
