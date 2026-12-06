// Moving work between devices (issue #26).
//
// Two sizes of thing travel:
//   * a PIN — coordinates, radii, settings, name. Tiny; the fastest way to
//     continue a location on another device (AirDrop, Messages, Files).
//   * a STUDY BUNDLE — the full computed result plus its corrections, gates
//     and audit log. Large, but it means a study computed on one device can
//     be read on another without recomputing.
//
// No account, no server: the files are the transport, which also makes this
// the way to hand a study to a colleague or a reviewer.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:archive/archive_io.dart';
import 'package:share_plus/share_plus.dart';

import 'pipeline.dart' show drainSidecarWrites, studyIdOf;
import 'study_store.dart' show isRegionStudyId, regionStudyIdFor, studyBoxFromJson;

const _maxTransferEntries = 32;
const _maxMetaBytes = 10 * 1024 * 1024;
const _maxUnpackedBytes = 2 * 1024 * 1024 * 1024;

/// A shareable pin: everything needed to set up the same study elsewhere.
class SharedPin {
  final double lat, lon;
  final double? studyM;
  final List<double> radii;
  final bool includePrivate;
  final String graphVariant;
  final bool excludeShadowFootways;
  final String? name;

  /// P33: the vehicular motorway switch
  final bool excludeMotorways;
  final bool splitCurvedRoads;
  const SharedPin({
    required this.lat,
    required this.lon,
    this.studyM,
    required this.radii,
    required this.includePrivate,
    this.graphVariant = 'vehicular',
    this.excludeShadowFootways = true,
    this.name,
    this.excludeMotorways = false,
    this.splitCurvedRoads = false,
  });

  Map<String, dynamic> toJson() => {
        'kind': 'space-syntax-pin',
        // step 3: a build ≤2 reader (no graph_variant key) already treats
        // this pin as vehicular, which is correct for a vehicular pin and
        // the safest available reading for a walkable one too — it cannot
        // configure the walkable variant, so falling back to its own
        // default rather than crashing is the best available outcome.
        'version': 2,
        'lat': lat,
        'lon': lon,
        if (studyM != null) 'study_m': studyM,
        'radii': radii,
        'include_private': includePrivate,
        if (excludeMotorways) 'exclude_motorways': true,
        if (splitCurvedRoads) 'split_curved_roads': true,
        'graph_variant': graphVariant,
        'exclude_shadow_footways': excludeShadowFootways,
        if (name != null && name!.isNotEmpty) 'name': name,
      };

  static SharedPin? tryParse(String text) {
    try {
      final m = jsonDecode(text) as Map<String, dynamic>;
      if (m['kind'] != 'space-syntax-pin') return null;
      final lat = (m['lat'] as num).toDouble();
      final lon = (m['lon'] as num).toDouble();
      if (!lat.isFinite || !lon.isFinite || lat.abs() > 85 || lon.abs() > 180) {
        return null;
      }
      final rawStudyM = (m['study_m'] as num?)?.toDouble();
      return SharedPin(
        lat: lat,
        lon: lon,
        studyM: (rawStudyM != null && rawStudyM.isFinite && rawStudyM > 0)
            ? rawStudyM
            : null,
        radii: ((m['radii'] as List?) ?? [])
            .map((r) => (r as num).toDouble())
            .where((r) => r.isFinite && r > 0)
            .toList(),
        includePrivate: m['include_private'] == true,
        excludeMotorways: m['exclude_motorways'] == true,
        splitCurvedRoads: m['split_curved_roads'] == true,
        graphVariant: (m['graph_variant'] as String?) ?? 'vehicular',
        excludeShadowFootways: (m['exclude_shadow_footways'] as bool?) ?? true,
        name: m['name'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Write a pin file and hand it to the share sheet.
Future<void> sharePin(String docs, SharedPin pin, {Rect? origin}) async {
  final safe = (pin.name ?? '${pin.lat.toStringAsFixed(4)}_${pin.lon.toStringAsFixed(4)}')
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final path = '$docs/pin_$safe.sspin';
  File(path).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(pin.toJson()));
  await Share.shareXFiles(
    [XFile(path, mimeType: 'application/json')],
    subject: 'Space syntax pin${pin.name != null ? ' - ${pin.name}' : ''}',
    text: 'Open in SpaceSyntaxApp to run the same study on another device.',
    sharePositionOrigin: origin,
  );
}

/// Everything a study needs to live on another device, in one zip.
Future<String> writeStudyTransfer({
  required String docs,
  required String studyId,
  required String outPath,
}) async {
  await drainSidecarWrites();
  final dir = Directory('$docs/studies/$studyId');
  if (!dir.existsSync()) {
    throw Exception('That study is not on this device.');
  }
  final old = File(outPath);
  if (old.existsSync()) old.deleteSync();
  final enc = ZipFileEncoder();
  enc.create(outPath);
  // marker so the importer can tell a transfer from a plain export bundle
  final marker = File('$docs/.transfer_manifest.json');
  marker.writeAsStringSync(jsonEncode({
    'kind': 'space-syntax-study',
    'version': 1,
    'study_id': studyId,
    'exported': DateTime.now().toIso8601String(),
  }));
  await enc.addFile(marker, 'transfer.json');
  for (final f in dir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    // the checkpoint is device- and run-specific; never travels. Nor does an
    // unfinished study's own copy of its map (75-150 MB, reproducible from
    // the manifest), nor a half-written file.
    if (name.endsWith('.ckpt') ||
        name.endsWith('.tmp') ||
        name == 'extract.json' ||
        name == 'extract.meta.json') {
      continue;
    }
    // P26: a region study's manifest travels under another name. A build
    // ≤40 looks for a file ending `meta.json`, finds none, and refuses the
    // zip as "not a study transfer" — rather than reading the region's centre
    // as a walkable pin and writing the region's results over a pin study
    // there. This build puts the name back on import.
    await enc.addFile(
        f, name == 'meta.json' && isRegionStudyId(studyId) ? regionStudyManifest : name);
  }
  enc.close();
  marker.deleteSync();
  return outPath;
}

Future<void> shareStudy(String docs, String studyId, String? name,
    {Rect? origin}) async {
  final safe = (name ?? studyId).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final out = '$docs/study_transfer_$safe.zip';
  await writeStudyTransfer(docs: docs, studyId: studyId, outPath: out);
  await Share.shareXFiles(
    [XFile(out, mimeType: 'application/zip')],
    subject: 'Space syntax study${name != null ? ' - $name' : ''}',
    text: 'Open in SpaceSyntaxApp on another device to read this study '
        'without recomputing it. Data (c) OpenStreetMap contributors, ODbL.',
    sharePositionOrigin: origin,
  );
}

/// P26: a region study's meta.json, as it travels (see writeStudyTransfer).
const regionStudyManifest = 'region_study.json';

/// What an incoming file turned out to be.
enum ImportKind { pin, study, unknown }

class ImportResult {
  final ImportKind kind;
  final String message;
  final SharedPin? pin;
  final String? studyId;
  const ImportResult(this.kind, this.message, {this.pin, this.studyId});
}

/// Take a file the user opened (Files, AirDrop, Mail) into the library.
Future<ImportResult> importFile(String docs, String path) async {
  final f = File(path);
  if (!f.existsSync()) {
    return const ImportResult(ImportKind.unknown, 'That file could not be read.');
  }
  // a pin is small JSON
  if (path.toLowerCase().endsWith('.sspin') || path.toLowerCase().endsWith('.json')) {
    final pin = SharedPin.tryParse(f.readAsStringSync());
    if (pin != null) {
      return ImportResult(ImportKind.pin, 'Pin ready', pin: pin);
    }
  }
  // otherwise try it as a study transfer zip
  // Read the zip from the file, not from a copy of it in memory: a study
  // bundle can be several hundred MB (P35). Entries are decompressed one at a
  // time, straight to disk, in _unpackStudy.
  InputFileStream? input;
  try {
    await drainSidecarWrites();
    input = InputFileStream(path);
    final archive = ZipDecoder().decodeBuffer(input);
    if (archive.files.length > _maxTransferEntries) {
      return const ImportResult(
          ImportKind.unknown, 'That zip has too many files to be a study transfer.');
    }
    var totalUnpacked = 0;
    for (final e in archive.files) {
      if (e.isSymbolicLink ||
          e.name.contains('..') ||
          e.name.contains('\\') ||
          e.size < 0) {
        return const ImportResult(
            ImportKind.unknown, 'That zip contains an unsafe file entry.');
      }
      totalUnpacked += e.size;
      if (totalUnpacked > _maxUnpackedBytes) {
        return const ImportResult(
            ImportKind.unknown, 'That study archive exceeds the 2 GB safety limit.');
      }
    }
    final regionEntry = archive.files
        .where((e) => e.name.split('/').last == regionStudyManifest)
        .firstOrNull;
    final hasMeta = regionEntry != null ||
        archive.files.any((e) => e.name.endsWith('meta.json'));
    final hasEngine = archive.files.any((e) => e.name.endsWith('engine_out.json'));
    if (!hasMeta || !hasEngine) {
      return const ImportResult(ImportKind.unknown,
          'That zip is not a study transfer - it needs meta.json and engine_out.json.');
    }
    // read the pin out of meta.json to derive the study id
    final metaEntry = regionEntry ??
        archive.files.firstWhere((e) => e.name.endsWith('meta.json'));
    if (metaEntry.size > _maxMetaBytes) {
      return const ImportResult(
          ImportKind.unknown, 'That study manifest is unexpectedly large.');
    }
    final meta = jsonDecode(utf8.decode(metaEntry.content as List<int>))
        as Map<String, dynamic>;
    final lat = (meta['lat'] as num).toDouble();
    final lon = (meta['lon'] as num).toDouble();
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 85 || lon.abs() > 180) {
      return const ImportResult(
          ImportKind.unknown, 'That study manifest has invalid coordinates.');
    }
    // A pedestrian bundle must land in its OWN folder — deriving the id
    // from lat/lon alone would put it in the vehicular study's folder at
    // the same pin and overwrite its engine_out.json/results.bin in place.
    final graphVariant = (meta['graph_variant'] as String?) ?? 'vehicular';
    // P26: a region study's id comes from its box, never from its centre
    final box = studyBoxFromJson(meta['study_box']);
    if (regionEntry != null && box == null) {
      return const ImportResult(ImportKind.unknown,
          'That region study transfer has no region in its manifest.');
    }
    final id = box != null
        ? regionStudyIdFor(box, graphVariant)
        : studyIdOf(lat, lon, graphVariant);
    Directory('$docs/studies').createSync(recursive: true);
    final dest = Directory('$docs/studies/$id');
    final tmp = Directory('$docs/studies/.$id.import.tmp');
    final backup = Directory('$docs/studies/.$id.old.tmp');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    if (backup.existsSync()) backup.deleteSync(recursive: true);
    try {
      _unpackStudy(archive, tmp);
      if (dest.existsSync()) dest.renameSync(backup.path);
      tmp.renameSync(dest.path);
      if (backup.existsSync()) backup.deleteSync(recursive: true);
    } catch (_) {
      if (!dest.existsSync() && backup.existsSync()) {
        try {
          backup.renameSync(dest.path);
        } catch (_) {}
      }
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }
    final label = (meta['name'] as String?) ?? id;
    return ImportResult(ImportKind.study, 'Imported "$label"', studyId: id);
  } catch (e) {
    return ImportResult(ImportKind.unknown, 'Could not read that file: $e');
  } finally {
    input?.closeSync();
  }
}

/// A transfer's files into [dest], its manifest back under its own name.
void _unpackStudy(Archive archive, Directory dest) {
  dest.createSync(recursive: true);
  for (final e in archive.files) {
    if (!e.isFile || e.isSymbolicLink) continue;
    if (e.name.contains('..') || e.name.contains('\\')) {
      throw const FormatException('unsafe archive path');
    }
    final name = e.name.split('/').last;
    if (name == 'transfer.json' || name.isEmpty || name.startsWith('.')) continue;
    // one entry at a time, decompressed to disk without holding it whole
    final out = OutputFileStream(
        '${dest.path}/${name == regionStudyManifest ? 'meta.json' : name}');
    try {
      // `writeContent` would first read the whole entry into memory; the raw
      // stream is inflated straight into the output file instead.
      final raw = e.rawContent;
      if (raw != null && e.compressionType == ArchiveFile.DEFLATE) {
        Inflate.stream(raw, out);
      } else if (raw != null && e.compressionType == ArchiveFile.STORE) {
        out.writeInputStream(raw);
      } else {
        e.writeContent(out);
      }
    } finally {
      out.closeSync();
    }
  }
}

/// P29: a bundled tutorial sample, imported the way any study transfer is,
/// but into the folder [studyId] the caller names rather than one derived
/// from its pin — a sample of Intramuros must never land on, or overwrite,
/// the analyst's own walkable study at the same pin. Refuses (returns
/// false, touching nothing) when that folder already exists.
bool importSampleStudy(String docs, List<int> zipBytes, String studyId) {
  final dest = Directory('$docs/studies/$studyId');
  if (dest.existsSync()) return false;
  final archive = ZipDecoder().decodeBytes(zipBytes);
  final hasMeta = archive.files.any((e) => e.name.endsWith('meta.json'));
  final hasEngine = archive.files.any((e) => e.name.endsWith('engine_out.json'));
  if (!hasMeta || !hasEngine) {
    throw const FormatException('not a study transfer');
  }
  // unpacked beside, then moved into place whole: a failure part-way never
  // leaves a half-installed sample for the Library to list
  final tmp = Directory('$docs/studies/.$studyId.tmp');
  if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  _unpackStudy(archive, tmp);
  tmp.renameSync(dest.path);
  return true;
}

/// Corrections travel inside the study folder, so nothing extra is needed —
/// this exists so the importer can report what came with it.
int countEdits(String docs, String studyId) {
  final f = File('$docs/studies/$studyId/edits.json');
  if (!f.existsSync()) return 0;
  try {
    return (jsonDecode(f.readAsStringSync()) as List).length;
  } catch (_) {
    return 0;
  }
}
