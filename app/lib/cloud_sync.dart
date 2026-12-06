// Pins and corrections across the owner's own devices (issue #26).
//
// What travels: where a study is, how it was set up, what it is called, and
// every manual correction made to it. That is about two kilobytes, and it is
// everything needed to open the same study on another device and re-run it.
//
// What does not travel: the results. A study payload is 25-100 MB and belongs
// to the device that computed it. Syncing those would spend the owner's iCloud
// quota and their cellular data to move something reproducible.
//
// The mechanism is the iCloud key-value store rather than a document container:
// no files to reconcile, no conflict UI, and iOS does the syncing. Its budget
// is 1 MB across 1024 keys, which at this size is several hundred studies.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'drive_sync.dart';

import 'pipeline.dart';
import 'study_store.dart'
    show StudyBox, isRegionStudyId, isWorkFolderName, sampleStudyPrefix, studyBoxFromJson,
        studyBoxToJson, studySyncs;

const _channel = MethodChannel('dev.leandrop0x.foreground/cloud');

/// Step 3b: a walkable pin gets its own iCloud key space. Both native sides
/// (`AppDelegate.swift`, `MainFlutterWindow.swift`) already pass through only
/// keys starting `study:` or `studyw:`; this is the Dart side of that split
/// — a build ≤39 never asks for `studyw:` keys at all, so it never sees a
/// variant it cannot run (see docs/walkable-step3-2026-09.md's cloud_sync
/// finding for why the old `study:`-only scheme let a synced walkable pin
/// confuse an old device into starting a vehicular run over it).
///
/// P26: a region study gets a third, `studyr:`, the same way and for the same
/// reason — a build ≤40 never asks for it, so a region study never reaches a
/// device that would read it as a pin at the region's centre.
String _cloudKeyPrefix(String graphVariant, {bool region = false}) => region
    ? 'studyr:'
    : graphVariant == 'pedestrian'
        ? 'studyw:'
        : 'study:';

/// The id half of a `study:<id>` / `studyw:<id>` key, or null for anything
/// else — a key an older or newer scheme wrote that this build does not
/// recognise is skipped, not guessed at.
String? _idFromCloudKey(String key) {
  final id = _idOfCloudKey(key);
  // P29: a sample or a work folder never travels; one that somehow did is
  // not rebuilt here from its recipe
  if (id == null || !_idCanTravel(id)) return null;
  return id;
}

bool _idCanTravel(String id) =>
    id.isNotEmpty &&
    !id.contains('/') &&
    !id.contains('\\') &&
    !id.contains('..') &&
    !isWorkFolderName(id) &&
    !id.startsWith(sampleStudyPrefix);

String? _idOfCloudKey(String key) {
  if (key.startsWith('studyr:')) {
    final id = key.substring('studyr:'.length);
    // only a region study's own id may live under the region prefix
    return isRegionStudyId(id) ? id : null;
  }
  if (key.startsWith('studyw:')) return key.substring('studyw:'.length);
  if (key.startsWith('study:')) return key.substring('study:'.length);
  return null;
}

/// One study as it travels: the pin, its settings, its name, its corrections.
class CloudStudy {
  final String id;
  final double lat, lon, studyM;
  final bool customStudyM;
  final List<double> radii;
  final bool includePrivate;

  /// P33: the vehicular motorway switch; false (and absent) for every study
  /// that never had it
  final bool excludeMotorways;
  final bool splitCurvedRoads;
  final String graphVariant;
  final bool excludeShadowFootways;
  final String? name;
  final List<Map<String, dynamic>> edits;
  final DateTime updated;

  /// P26: a region study's box and region name; null for a pin study.
  final StudyBox? studyBox;
  final String? regionName;
  bool get isRegion => studyBox != null;

  CloudStudy({
    required this.id,
    required this.lat,
    required this.lon,
    required this.studyM,
    this.customStudyM = false,
    required this.radii,
    required this.includePrivate,
    this.excludeMotorways = false,
    this.splitCurvedRoads = false,
    this.graphVariant = 'vehicular',
    this.excludeShadowFootways = true,
    required this.name,
    required this.edits,
    required this.updated,
    this.studyBox,
    this.regionName,
  });

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lon': lon,
        'study_m': studyM,
        if (customStudyM) 'custom_study_m': true,
        'radii': radii,
        'include_private': includePrivate,
        if (excludeMotorways) 'exclude_motorways': true,
        if (splitCurvedRoads) 'split_curved_roads': true,
        'graph_variant': graphVariant,
        'exclude_shadow_footways': excludeShadowFootways,
        if (name != null && name!.isNotEmpty) 'name': name,
        'edits': edits,
        'updated': updated.toUtc().toIso8601String(),
        if (studyBox != null) 'study_box': studyBoxToJson(studyBox!),
        if (regionName != null) 'region_name': regionName,
      };

  static CloudStudy? fromJson(String id, Map<String, dynamic> m) {
    try {
      return CloudStudy(
        id: id,
        lat: (m['lat'] as num).toDouble(),
        lon: (m['lon'] as num).toDouble(),
        studyM: (m['study_m'] as num?)?.toDouble() ?? 2000,
        customStudyM: m['custom_study_m'] == true,
        radii: ((m['radii'] as List?) ?? const [])
            .map((r) => (r as num).toDouble())
            .toList(),
        includePrivate: m['include_private'] == true,
        excludeMotorways: m['exclude_motorways'] == true,
        splitCurvedRoads: m['split_curved_roads'] == true,
        graphVariant: (m['graph_variant'] as String?) ?? 'vehicular',
        excludeShadowFootways: (m['exclude_shadow_footways'] as bool?) ?? true,
        name: m['name'] as String?,
        edits: ((m['edits'] as List?) ?? const [])
            .cast<Map<String, dynamic>>(),
        updated: DateTime.tryParse('${m['updated']}')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        studyBox: studyBoxFromJson(m['study_box']),
        regionName: m['region_name'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Where the key/value pairs live. iCloud's key-value store on iOS and macOS
/// (the original, unchanged), the user's Google Drive app-data folder on
/// Android (P34), nothing elsewhere. Everything above this seam - prefixes,
/// the JSON, last-writer-wins - is shared.
abstract class CloudBackend {
  Future<bool> available();
  Future<Map<String, String>> getAll();
  Future<void> put(String key, String value);
  void onRemoteChange(void Function() cb);

  /// True when the backend cannot tell us about remote changes, so the Library
  /// asks again on open and on return to the foreground (at most once a
  /// minute).
  bool get pollsOnForeground => false;
}

/// iOS and macOS: the native method channel, exactly as before P34.
class ICloudBackend implements CloudBackend {
  @override
  bool get pollsOnForeground => false;

  @override
  Future<bool> available() async =>
      (await _channel.invokeMethod<bool>('available')) ?? false;

  @override
  Future<Map<String, String>> getAll() async =>
      (await _channel.invokeMapMethod<String, String>('get')) ?? const {};

  @override
  Future<void> put(String key, String value) =>
      _channel.invokeMethod('put', {'key': key, 'value': value});

  @override
  void onRemoteChange(void Function() cb) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') cb();
    });
  }
}

class _NoBackend implements CloudBackend {
  @override
  bool get pollsOnForeground => false;
  @override
  Future<bool> available() async => false;
  @override
  Future<Map<String, String>> getAll() async => const {};
  @override
  Future<void> put(String key, String value) async {}
  @override
  void onRemoteChange(void Function() cb) {}
}

CloudBackend _defaultBackend() {
  if (Platform.isIOS || Platform.isMacOS) return ICloudBackend();
  if (Platform.isAndroid) return androidDriveBackend();
  return _NoBackend();
}

class CloudSync {
  static CloudBackend? _backend;
  static CloudBackend get backend => _backend ??= _defaultBackend();

  @visibleForTesting
  static set backend(CloudBackend b) => _backend = b;

  /// iCloud can be off, or the device signed out; Drive can be off (it is, by
  /// default) or not authorised. Then the app is simply local - never an
  /// error, and never a reason to block anything.
  static Future<bool> available() async {
    try {
      return await backend.available();
    } catch (_) {
      return false;
    }
  }

  /// Everything the cloud currently holds, by study id.
  static Future<Map<String, CloudStudy>> pull() async {
    final out = <String, CloudStudy>{};
    try {
      final raw = await backend.getAll();
      raw.forEach((k, v) {
        final id = _idFromCloudKey(k);
        if (id == null) return;
        try {
          final s = CloudStudy.fromJson(
              id, jsonDecode(v) as Map<String, dynamic>);
          if (s != null) out[id] = s;
        } catch (_) {}
      });
    } catch (_) {}
    return out;
  }

  static Future<void> push(CloudStudy s) async {
    // P29: samples and work folders stay on this device, whoever asks
    if (!_idCanTravel(s.id)) return;
    try {
      await backend.put(
        '${_cloudKeyPrefix(s.graphVariant, region: s.isRegion)}${s.id}',
        jsonEncode(s.toJson()),
      );
    } catch (_) {
      // over the per-key limit, or the cloud unavailable: stay local
    }
  }

  /// Fires when another device changes something (iCloud only; see
  /// [CloudBackend.pollsOnForeground]).
  static void onRemoteChange(void Function() cb) => backend.onRemoteChange(cb);
}

/// Read what this device knows about a study, ready to publish.
CloudStudy? localStudy(String docs, String id) {
  // P29: what may not travel has no cloud form — every push goes through
  // here (the run's save, corrections, renames, the Library's sync)
  if (!studySyncs(docs, id)) return null;
  try {
    final meta = File('$docs/studies/$id/meta.json');
    if (!meta.existsSync()) return null;
    final m = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
    return CloudStudy(
      id: id,
      lat: (m['lat'] as num).toDouble(),
      lon: (m['lon'] as num).toDouble(),
      studyM: (m['study_m'] as num?)?.toDouble() ?? 2000,
      customStudyM: m['custom_study_m'] == true,
      radii: ((m['radii'] as List?) ?? const [])
          .map((r) => (r as num).toDouble())
          .toList(),
      includePrivate: m['include_private'] == true,
      excludeMotorways: m['exclude_motorways'] == true,
      splitCurvedRoads: m['split_curved_roads'] == true,
      graphVariant: (m['graph_variant'] as String?) ?? 'vehicular',
      excludeShadowFootways: (m['exclude_shadow_footways'] as bool?) ?? true,
      name: m['name'] as String?,
      edits: loadEdits(docs, id).map((e) => e.toJson()).toList(),
      // the sync clock, which a rename or a correction bumps without
      // restating when the study was actually computed
      updated: DateTime.tryParse('${m['updated'] ?? m['saved']}')?.toUtc() ??
          DateTime.now().toUtc(),
      studyBox: studyBoxFromJson(m['study_box']),
      regionName: m['region_name'] as String?,
    );
  } catch (_) {
    return null;
  }
}

/// Reconcile the cloud with this device.
///
/// Last writer wins, per study. That is the right rule here because there is
/// one person on both ends: a genuine conflict means the same study was edited
/// in two places within the sync interval, which is rare, and the newer edit is
/// what they meant. Nothing is ever deleted by syncing — a study that exists
/// only locally is published, and one that exists only in the cloud arrives as
/// a pin to re-run, never as a deletion.
///
/// Returns how many studies arrived from other devices.
Future<int> syncStudies(String docs) async {
  if (!await CloudSync.available()) return 0;
  final remote = await CloudSync.pull();
  final dir = Directory('$docs/studies');
  final localIds = <String>{};
  if (dir.existsSync()) {
    for (final d in dir.listSync().whereType<Directory>()) {
      localIds.add(d.path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).last);
    }
  }

  var arrived = 0;

  // anything here that the cloud does not have, or that is newer here
  for (final id in localIds) {
    final mine = localStudy(docs, id);
    if (mine == null) continue;
    final theirs = remote[id];
    if (theirs == null || mine.updated.isAfter(theirs.updated)) {
      await CloudSync.push(mine);
    }
  }

  // anything the cloud has that is missing or stale here
  for (final entry in remote.entries) {
    final id = entry.key, theirs = entry.value;
    // P29: never rebuild a sample or a work folder from a recipe, and never
    // write over the tutorial's own study while it is held on this device
    if (!_idCanTravel(id)) continue;
    if (Directory('$docs/studies/$id').existsSync() && !studySyncs(docs, id)) continue;
    final mine = localStudy(docs, id);
    if (mine != null && !theirs.updated.isAfter(mine.updated)) continue;

    final sdir = Directory('$docs/studies/$id')..createSync(recursive: true);
    final metaFile = File('${sdir.path}/meta.json');
    final editsFile = File('${sdir.path}/edits.json');
    // Keep any results this device already computed: only the setup travels,
    // so a stale local payload is still this study's payload unless the
    // synced setup changed what network was analysed.
    var meta = <String, dynamic>{};
    if (metaFile.existsSync()) {
      try {
        meta = jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
      } catch (_) {}
    }
    final hasPayload = File('${sdir.path}/engine_out.json').existsSync();
    final newEditsJson = jsonEncode(theirs.edits);
    var oldEditsJson = '[]';
    if (editsFile.existsSync()) {
      try {
        oldEditsJson = jsonEncode(jsonDecode(editsFile.readAsStringSync()));
      } catch (_) {}
    }
    final networkChanged = hasPayload &&
        meta.isNotEmpty &&
        (((meta['study_m'] as num?)?.toDouble() ?? 2000) != theirs.studyM ||
            (meta['include_private'] == true) != theirs.includePrivate ||
            (meta['exclude_motorways'] == true) != theirs.excludeMotorways ||
            (meta['split_curved_roads'] == true) != theirs.splitCurvedRoads ||
            ((meta['graph_variant'] as String?) ?? 'vehicular') != theirs.graphVariant ||
            ((meta['exclude_shadow_footways'] as bool?) ?? true) !=
                theirs.excludeShadowFootways ||
            oldEditsJson != newEditsJson);
    meta.addAll({
      'lat': theirs.lat,
      'lon': theirs.lon,
      'study_m': theirs.studyM,
      if (theirs.customStudyM) 'custom_study_m': true,
      'include_private': theirs.includePrivate,
      'exclude_motorways': theirs.excludeMotorways,
      if (theirs.splitCurvedRoads) 'split_curved_roads': true,
      'graph_variant': theirs.graphVariant,
      'exclude_shadow_footways': theirs.excludeShadowFootways,
      'radii': theirs.radii,
      if (theirs.studyBox != null) ...{
        'study_box': studyBoxToJson(theirs.studyBox!),
        // a region study is walkable, capped, without Rn (P26)
        'include_rn': false,
      },
      if (theirs.regionName != null) 'region_name': theirs.regionName,
      if (theirs.name != null && theirs.name!.isNotEmpty) 'name': theirs.name,
      'updated': theirs.updated.toIso8601String(),
      if (networkChanged) 'engine_build': 0,
    });
    if (!theirs.customStudyM) meta.remove('custom_study_m');
    if (!theirs.splitCurvedRoads) meta.remove('split_curved_roads');
    // `saved` means "when this was computed". A study that arrived here has not
    // been computed on this device, so it only gets one if it had none.
    meta.putIfAbsent('saved', () => theirs.updated.toIso8601String());
    meta.putIfAbsent('gates', () => 0);
    meta['from_cloud'] = !hasPayload;
    final metaTmp = File('${sdir.path}/meta.json.tmp')
      ..writeAsStringSync(jsonEncode(meta));
    metaTmp.renameSync(metaFile.path);
    final editsTmp = File('${sdir.path}/edits.json.tmp')
      ..writeAsStringSync(newEditsJson);
    editsTmp.renameSync(editsFile.path);
    if (mine == null) arrived++;
  }
  return arrived;
}
