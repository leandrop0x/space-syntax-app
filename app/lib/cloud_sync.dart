// Pins and corrections across the owner's own devices (issue #26; L3 build 53).
//
// What travels: where a study is, how it was set up, what it is called, and
// every manual correction made to it. That is about two kilobytes, and it is
// everything needed to open the same study on another device and re-run it.
//
// What does not travel: the results. A study payload is 25-100 MB and belongs
// to the device that computed it. Syncing those would spend the owner's cloud
// quota and cellular data to move something reproducible.
//
// Backends:
//   - Apple (iOS / macOS): zero-login iCloud key-value store (1 MB / 1024 keys)
//     by default, or opt-in Google Drive `appDataFolder` for cross-OS sync with
//     Android, Linux, and Windows (with automatic 1-time iCloud -> Drive merge).
//   - Android, Linux, Windows: opt-in Google Drive `appDataFolder`.
//
// L3.2 additions:
//   - Delete tombstones (`{"deleted": true, "updated": ...}`): explicit study
//     deletions propagate cleanly across devices instead of resurrecting. Older
//     clients (<= build 52) safely ignore tombstones because `lat` is absent.
//   - Gzip compression for large `edits` (> 4 KB) with backward-compatible read.
//   - iCloud 1 MB quota measurement & 80% warning guard.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'drive_sync.dart';
import 'pipeline.dart';
import 'study_store.dart'
    show
        StudyBox,
        isRegionStudyId,
        isWorkFolderName,
        sampleStudyPrefix,
        studyBoxFromJson,
        studyBoxToJson,
        studySyncs;

const _channel = MethodChannel('dev.leandrop0x.foreground/cloud');

/// Apple's NSUbiquitousKeyValueStore total size ceiling (1 MiB).
const int iCloudKvsLimitBytes = 1024 * 1024;

/// Warn Apple iCloud users once their synced pins/corrections reach 80% of 1 MB.
const double iCloudKvsWarnRatio = 0.80;

/// Compress `edits` with gzip when its encoded JSON exceeds 4 KiB.
const int editsGzipThresholdBytes = 4096;

/// Step 3b: a walkable pin gets its own iCloud key space (`studyw:`);
/// P26: a region study gets a third (`studyr:`).
String _cloudKeyPrefix(String graphVariant, {bool region = false}) => region
    ? 'studyr:'
    : graphVariant == 'pedestrian'
        ? 'studyw:'
        : 'study:';

/// The id half of a `study:<id>` / `studyw:<id>` / `studyr:<id>` key, or null
/// for anything else.
String? _idFromCloudKey(String key) {
  final id = _idOfCloudKey(key);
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
    return isRegionStudyId(id) ? id : null;
  }
  if (key.startsWith('studyw:')) return key.substring('studyw:'.length);
  if (key.startsWith('study:')) return key.substring('study:'.length);
  return null;
}

/// Snapshot of cloud storage usage, used to warn iCloud users before Apple's
/// 1 MB KVS ceiling silently rejects writes.
class CloudQuotaStatus {
  final int usedBytes;
  final int? limitBytes;
  final int keyCount;
  const CloudQuotaStatus({
    required this.usedBytes,
    required this.limitBytes,
    required this.keyCount,
  });

  double get ratio =>
      limitBytes == null || limitBytes! <= 0 ? 0.0 : usedBytes / limitBytes!;
  int get percent => (ratio * 100).round().clamp(0, 100);
  bool get nearLimit =>
      limitBytes != null && usedBytes >= (limitBytes! * iCloudKvsWarnRatio).round();
}

/// Summary of the most recent [syncStudies] reconciliation.
class CloudSyncSummary {
  final int arrived;
  final int deleted;
  final CloudQuotaStatus? quota;
  const CloudSyncSummary({
    this.arrived = 0,
    this.deleted = 0,
    this.quota,
  });
}

/// One study as it travels: the pin, its settings, its name, its corrections —
/// or a lightweight delete tombstone (`deleted == true`).
class CloudStudy {
  final String id;
  final double lat, lon, studyM;
  final bool customStudyM;
  final List<double> radii;
  final bool includePrivate;

  /// P33: the vehicular motorway switch; false (and absent) for every study
  /// that never had it.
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

  /// L3.2: true when this record is a delete tombstone (`{"deleted": true}`).
  final bool deleted;
  final bool tombstoneRegion;

  bool get isRegion => studyBox != null || tombstoneRegion;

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
    this.deleted = false,
    this.tombstoneRegion = false,
  });

  /// A lightweight tombstone written when the analyst explicitly deletes a
  /// study. Contains no `lat`/`lon`, so older builds (<= 52) ignore it safely.
  factory CloudStudy.tombstone({
    required String id,
    required DateTime updated,
    String graphVariant = 'vehicular',
    bool isRegion = false,
  }) =>
      CloudStudy(
        id: id,
        lat: 0,
        lon: 0,
        studyM: 0,
        radii: const [],
        includePrivate: false,
        graphVariant: graphVariant,
        name: null,
        edits: const [],
        updated: updated.toUtc(),
        deleted: true,
        tombstoneRegion: isRegion || isRegionStudyId(id),
      );

  String get cloudKey => '${_cloudKeyPrefix(graphVariant, region: isRegion)}$id';

  Map<String, dynamic> toJson() {
    if (deleted) {
      return {
        'deleted': true,
        'graph_variant': graphVariant,
        if (isRegion) 'region': true,
        'updated': updated.toUtc().toIso8601String(),
      };
    }
    final editsJson = jsonEncode(edits);
    final useGzip = utf8.encode(editsJson).length > editsGzipThresholdBytes;
    return {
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
      if (useGzip)
        'edits_gz': base64Encode(gzip.encode(utf8.encode(editsJson)))
      else
        'edits': edits,
      'updated': updated.toUtc().toIso8601String(),
      if (studyBox != null) 'study_box': studyBoxToJson(studyBox!),
      if (regionName != null) 'region_name': regionName,
    };
  }

  static List<Map<String, dynamic>> _parseEdits(Map<String, dynamic> m) {
    final gz = m['edits_gz'];
    if (gz is String && gz.isNotEmpty) {
      final raw = utf8.decode(gzip.decode(base64Decode(gz)));
      final decoded = jsonDecode(raw) as List;
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return ((m['edits'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static CloudStudy? fromJson(
    String id,
    Map<String, dynamic> m, {
    String? cloudKey,
  }) {
    try {
      if (m['deleted'] == true) {
        final variant = (m['graph_variant'] as String?) ??
            ((cloudKey?.startsWith('studyw:') == true ||
                    cloudKey?.startsWith('studyr:') == true)
                ? 'pedestrian'
                : 'vehicular');
        final isReg = m['region'] == true ||
            cloudKey?.startsWith('studyr:') == true ||
            isRegionStudyId(id);
        return CloudStudy.tombstone(
          id: id,
          graphVariant: variant,
          isRegion: isReg,
          updated: DateTime.tryParse('${m['updated']}')?.toUtc() ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        );
      }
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
        edits: _parseEdits(m),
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

/// Where the key/value pairs live. Everything above this seam — prefixes,
/// JSON format, gzip edits, tombstones, last-writer-wins — is shared.
abstract class CloudBackend {
  Future<bool> available();
  Future<Map<String, String>> getAll();
  Future<void> put(String key, String value);
  void onRemoteChange(void Function() cb);

  /// True when the backend cannot push notifications, so the Library polls on
  /// open and return to foreground (at most once a minute).
  bool get pollsOnForeground => false;

  /// Hard byte cap of this backend, or null when uncapped (e.g. Google Drive).
  int? get byteLimit => null;
}

/// iOS and macOS: the native iCloud KVS method channel.
class ICloudBackend implements CloudBackend {
  @override
  bool get pollsOnForeground => false;

  @override
  int? get byteLimit => iCloudKvsLimitBytes;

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

/// On Apple devices (iOS & macOS): keeps zero-login iCloud KVS active by
/// default, and seamlessly routes to Google Drive whenever the analyst opts
/// into cross-platform Drive sync.
class AppleCloudBackend implements CloudBackend {
  final CloudBackend icloud;
  final CloudBackend drive;
  final bool Function() useDrive;
  AppleCloudBackend({
    required this.icloud,
    required this.drive,
    required this.useDrive,
  });

  CloudBackend get active => useDrive() ? drive : icloud;

  @override
  bool get pollsOnForeground => active.pollsOnForeground;

  @override
  int? get byteLimit => active.byteLimit;

  @override
  Future<bool> available() => active.available();

  @override
  Future<Map<String, String>> getAll() => active.getAll();

  @override
  Future<void> put(String key, String value) => active.put(key, value);

  @override
  void onRemoteChange(void Function() cb) {
    icloud.onRemoteChange(() {
      if (!useDrive()) cb();
    });
  }
}

CloudBackend _defaultBackend() {
  if (Platform.isIOS || Platform.isMacOS) {
    return AppleCloudBackend(
      icloud: ICloudBackend(),
      drive: crossPlatformDriveBackend(),
      useDrive: () => DriveSyncControl.isOn,
    );
  }
  if (Platform.isAndroid) return androidDriveBackend();
  return crossPlatformDriveBackend();
}

class CloudSync {
  static CloudBackend? _backend;
  static CloudBackend get backend => _backend ??= _defaultBackend();

  /// Quota measured during the latest [pull] (or [measureQuota]).
  static CloudQuotaStatus? lastQuota;

  /// Summary of the latest [syncStudies] run.
  static CloudSyncSummary lastSummary = const CloudSyncSummary();

  @visibleForTesting
  static set backend(CloudBackend b) {
    _backend = b;
    lastQuota = null;
    lastSummary = const CloudSyncSummary();
  }

  @visibleForTesting
  static void resetBackend() {
    _backend = null;
    lastQuota = null;
    lastSummary = const CloudSyncSummary();
  }

  /// iCloud can be off, or the device signed out; Drive can be off (it is, by
  /// default) or not authorised. Then the app is simply local — never an
  /// error, and never a reason to block anything.
  static Future<bool> available() async {
    try {
      return await backend.available();
    } catch (_) {
      return false;
    }
  }

  static CloudQuotaStatus _computeQuota(
      Map<String, String> raw, int? limitBytes) {
    var used = 0;
    raw.forEach((k, v) {
      used += utf8.encode(k).length + utf8.encode(v).length;
    });
    return CloudQuotaStatus(
      usedBytes: used,
      limitBytes: limitBytes,
      keyCount: raw.length,
    );
  }

  /// Everything the cloud currently holds, by study id (including tombstones).
  static Future<Map<String, CloudStudy>> pull({CloudBackend? from}) async {
    final b = from ?? backend;
    final out = <String, CloudStudy>{};
    try {
      final raw = await b.getAll();
      if (identical(b, backend)) {
        lastQuota = _computeQuota(raw, b.byteLimit);
      }
      raw.forEach((k, v) {
        final id = _idFromCloudKey(k);
        if (id == null) return;
        try {
          final s = CloudStudy.fromJson(
            id,
            jsonDecode(v) as Map<String, dynamic>,
            cloudKey: k,
          );
          if (s != null) {
            final prev = out[id];
            if (prev == null || s.updated.isAfter(prev.updated)) {
              out[id] = s;
            }
          }
        } catch (_) {}
      });
    } catch (_) {}
    return out;
  }

  static Future<void> push(CloudStudy s, {CloudBackend? to}) async {
    if (!_idCanTravel(s.id)) return;
    try {
      await (to ?? backend).put(s.cloudKey, jsonEncode(s.toJson()));
    } catch (_) {
      // over the per-key limit, or the cloud unavailable: stay local
    }
  }

  /// Fires when another device changes something (iCloud only; see
  /// [CloudBackend.pollsOnForeground]).
  static void onRemoteChange(void Function() cb) => backend.onRemoteChange(cb);
}

// -------------------------------------------------- local tombstone ledger

File _tombstonesFile(String docs) => File('$docs/studies/.tombstones.json');

/// Reads local delete tombstones recorded when the analyst deleted studies on
/// this device (including while offline).
Map<String, CloudStudy> loadLocalTombstones(String docs) {
  final f = _tombstonesFile(docs);
  if (!f.existsSync()) return {};
  try {
    final raw = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    final out = <String, CloudStudy>{};
    raw.forEach((id, v) {
      if (!_idCanTravel(id) || v is! Map) return;
      final s = CloudStudy.fromJson(
        id,
        {...Map<String, dynamic>.from(v), 'deleted': true},
      );
      if (s != null && s.deleted) out[id] = s;
    });
    return out;
  } catch (_) {
    return {};
  }
}

void _saveLocalTombstones(String docs, Map<String, CloudStudy> map) {
  final dir = Directory('$docs/studies')..createSync(recursive: true);
  final f = File('${dir.path}/.tombstones.json');
  final tmp = File('${f.path}.tmp');
  final out = <String, dynamic>{
    for (final e in map.entries) e.key: e.value.toJson(),
  };
  tmp.writeAsStringSync(jsonEncode(out));
  tmp.renameSync(f.path);
}

/// Records an explicit user deletion of [id] locally (so offline deletes
/// propagate on next sync) and pushes the tombstone to the cloud immediately.
Future<void> recordStudyDelete(
  String docs,
  String id, {
  String graphVariant = 'vehicular',
  bool isRegion = false,
  DateTime? at,
}) async {
  if (!_idCanTravel(id)) return;
  final tomb = CloudStudy.tombstone(
    id: id,
    graphVariant: graphVariant,
    isRegion: isRegion || isRegionStudyId(id),
    updated: (at ?? DateTime.now()).toUtc(),
  );
  try {
    final map = loadLocalTombstones(docs);
    map[id] = tomb;
    _saveLocalTombstones(docs, map);
  } catch (_) {}
  if (await CloudSync.available()) {
    await CloudSync.push(tomb);
  }
}

/// Removes a stale local tombstone when the analyst creates or re-runs [id].
void clearLocalTombstone(String docs, String id) {
  try {
    final map = loadLocalTombstones(docs);
    if (map.remove(id) != null) {
      _saveLocalTombstones(docs, map);
    }
  } catch (_) {}
}

/// Read what this device knows about a study, ready to publish.
CloudStudy? localStudy(String docs, String id) {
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
      updated: DateTime.tryParse('${m['updated'] ?? m['saved']}')?.toUtc() ??
          DateTime.now().toUtc(),
      studyBox: studyBoxFromJson(m['study_box']),
      regionName: m['region_name'] as String?,
    );
  } catch (_) {
    return null;
  }
}

void _applyRemoteStudy(String docs, String id, CloudStudy theirs) {
  final sdir = Directory('$docs/studies/$id')..createSync(recursive: true);
  final metaFile = File('${sdir.path}/meta.json');
  final editsFile = File('${sdir.path}/edits.json');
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
          ((meta['graph_variant'] as String?) ?? 'vehicular') !=
              theirs.graphVariant ||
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
      'include_rn': false,
    },
    if (theirs.regionName != null) 'region_name': theirs.regionName,
    if (theirs.name != null && theirs.name!.isNotEmpty) 'name': theirs.name,
    'updated': theirs.updated.toIso8601String(),
    if (networkChanged) 'engine_build': 0,
  });
  if (!theirs.customStudyM) meta.remove('custom_study_m');
  if (!theirs.splitCurvedRoads) meta.remove('split_curved_roads');
  meta.putIfAbsent('saved', () => theirs.updated.toIso8601String());
  meta.putIfAbsent('gates', () => 0);
  meta['from_cloud'] = !hasPayload;
  final metaTmp = File('${sdir.path}/meta.json.tmp')
    ..writeAsStringSync(jsonEncode(meta));
  metaTmp.renameSync(metaFile.path);
  final editsTmp = File('${sdir.path}/edits.json.tmp')
    ..writeAsStringSync(newEditsJson);
  editsTmp.renameSync(editsFile.path);
}

/// One-time bridge when an Apple user turns Google Drive sync ON: pulls any
/// pins/corrections/tombstones currently in iCloud, reconciles them locally,
/// so the immediately following Drive sync carries every iCloud pin into Drive.
Future<int> mergeICloudIntoLocal(String docs, {CloudBackend? icloud}) async {
  final src = icloud ?? ICloudBackend();
  try {
    if (!await src.available()) return 0;
  } catch (_) {
    return 0;
  }
  final fromICloud = await CloudSync.pull(from: src);
  if (fromICloud.isEmpty) return 0;
  final tombstones = loadLocalTombstones(docs);
  var tombstonesDirty = false;
  var merged = 0;

  for (final entry in fromICloud.entries) {
    final id = entry.key, theirs = entry.value;
    if (!_idCanTravel(id)) continue;
    if (Directory('$docs/studies/$id').existsSync() && !studySyncs(docs, id)) {
      continue;
    }
    final mine = localStudy(docs, id);
    final localTomb = tombstones[id];
    if (theirs.deleted) {
      if (localTomb == null || theirs.updated.isAfter(localTomb.updated)) {
        tombstones[id] = theirs;
        tombstonesDirty = true;
      }
      if (mine != null && theirs.updated.isAfter(mine.updated)) {
        try {
          Directory('$docs/studies/$id').deleteSync(recursive: true);
        } catch (_) {}
      }
      continue;
    }
    if (localTomb != null && !theirs.updated.isAfter(localTomb.updated)) {
      continue;
    }
    if (mine != null && !theirs.updated.isAfter(mine.updated)) continue;
    _applyRemoteStudy(docs, id, theirs);
    if (localTomb != null) {
      tombstones.remove(id);
      tombstonesDirty = true;
    }
    if (mine == null) merged++;
  }
  if (tombstonesDirty) _saveLocalTombstones(docs, tombstones);
  return merged;
}

/// Reconcile the cloud with this device.
///
/// Last writer wins, per study, across both active studies and explicit delete
/// tombstones. Simply missing a folder on disk (e.g. a brand-new or wiped
/// device) never deletes anything from the cloud; only an explicit delete
/// recorded via [recordStudyDelete] creates a tombstone.
///
/// Returns how many studies arrived from other devices.
Future<int> syncStudies(String docs) async {
  if (!await CloudSync.available()) return 0;
  final remote = await CloudSync.pull();
  final dir = Directory('$docs/studies');
  final localIds = <String>{};
  if (dir.existsSync()) {
    for (final d in dir.listSync().whereType<Directory>()) {
      localIds
          .add(d.path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).last);
    }
  }
  final tombstones = loadLocalTombstones(docs);
  var tombstonesDirty = false;

  var arrived = 0;
  var deleted = 0;

  // 1. Push any local study that is missing from the cloud or newer than remote
  //    (including newer than a remote tombstone if the user re-created it).
  for (final id in localIds) {
    final mine = localStudy(docs, id);
    if (mine == null) continue;
    final localTomb = tombstones[id];
    if (localTomb != null && mine.updated.isAfter(localTomb.updated)) {
      tombstones.remove(id);
      tombstonesDirty = true;
    }
    final theirs = remote[id];
    if (theirs == null || mine.updated.isAfter(theirs.updated)) {
      await CloudSync.push(mine);
    }
  }

  // 2. Push any local delete tombstone that is newer than remote (or absent).
  for (final entry in Map<String, CloudStudy>.from(tombstones).entries) {
    final id = entry.key, tomb = entry.value;
    if (localIds.contains(id)) {
      final mine = localStudy(docs, id);
      if (mine != null && mine.updated.isAfter(tomb.updated)) continue;
    }
    final theirs = remote[id];
    if (theirs == null ||
        (!theirs.deleted && tomb.updated.isAfter(theirs.updated))) {
      await CloudSync.push(tomb);
    }
  }

  // 3. Apply anything from the cloud that is newer than local state.
  for (final entry in remote.entries) {
    final id = entry.key, theirs = entry.value;
    if (!_idCanTravel(id)) continue;
    if (Directory('$docs/studies/$id').existsSync() && !studySyncs(docs, id)) {
      continue;
    }
    final mine = localStudy(docs, id);
    final localTomb = tombstones[id];

    if (theirs.deleted) {
      if (localTomb == null || theirs.updated.isAfter(localTomb.updated)) {
        tombstones[id] = theirs;
        tombstonesDirty = true;
      }
      if (mine != null && theirs.updated.isAfter(mine.updated)) {
        try {
          final sdir = Directory('$docs/studies/$id');
          if (sdir.existsSync()) sdir.deleteSync(recursive: true);
          deleted++;
        } catch (_) {}
      }
      continue;
    }

    // Remote is an active study: skip if a newer local tombstone exists.
    if (localTomb != null && !theirs.updated.isAfter(localTomb.updated)) {
      continue;
    }
    if (mine != null && !theirs.updated.isAfter(mine.updated)) continue;

    _applyRemoteStudy(docs, id, theirs);
    if (localTomb != null) {
      tombstones.remove(id);
      tombstonesDirty = true;
    }
    if (mine == null) arrived++;
  }

  if (tombstonesDirty) {
    try {
      _saveLocalTombstones(docs, tombstones);
    } catch (_) {}
  }

  CloudSync.lastSummary = CloudSyncSummary(
    arrived: arrived,
    deleted: deleted,
    quota: CloudSync.lastQuota,
  );
  return arrived;
}
