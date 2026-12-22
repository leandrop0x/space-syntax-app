// A study on disk: its manifest, what state it is in, and how far an
// interrupted run got (P9, docs/ux-round-2026-09-18.md §9).
//
// The manifest-first rule, applied to studies as it already was to regions:
// meta.json is written when a run STARTS, with everything needed to run it
// again — pin, name, radii, settings, gates, the plan — and `status:
// running`. Completion rewrites it as `complete`. So an app that dies
// mid-run leaves a study the Library can see and continue with one tap,
// instead of a folder holding a checkpoint and not one byte saying what
// produced it (which is what two interruptions on 2026-09-18 left behind).
//
// Pure Dart on purpose: the Library, the pin screen and the tests all read
// studies through here.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The saved analysis beside a study, and the study's own copy of its map.
const checkpointFile = 'analysis.ckpt';
const ownExtractFile = 'extract.json';
const ownExtractMetaFile = 'extract.meta.json';

/// Step 3: vehicular ids are unchanged (`lat_lon`, so transfer, iCloud pins
/// and every study already on any device stay valid); a walkable study's id
/// carries a `_ped` suffix so the two variants of one pin never collide and
/// both can exist side by side. `graphVariant` takes the engine's own
/// string ('vehicular' | 'pedestrian') so callers never need a separate enum.
String studyIdFor(double lat, double lon, [String graphVariant = 'vehicular']) {
  final base = '${lat.toStringAsFixed(4)}_${lon.toStringAsFixed(4)}';
  return graphVariant == 'pedestrian' ? '${base}_ped' : base;
}

/// P26: every NEW walkable run, and every walkable re-run, uses radii of
/// 2,000 m or less and no Rn (owner, review round 2026-09-24). A finite
/// radius costs in proportion to the network, Rn with its square; without Rn
/// a whole region can be analysed walkable. Studies already on the device
/// keep the results they have — this governs what runs next, never what was
/// saved. Vehicular studies are unaffected.
const walkableMaxRadiusM = 2000.0;

/// The radii a walkable run may use: those of [walkableMaxRadiusM] or less.
List<double> capWalkableRadii(Iterable<double> radii) =>
    [for (final r in radii) if (r <= walkableMaxRadiusM) r];

/// P33: the switch's one wording, wherever it is named.
const motorwaySwitchWords = 'Leave out motorways, expressways, tollways';

/// P33: what a study whose motorways were left out says about itself.
const motorwayStudyNote = 'Motorways, expressways and tollways left out '
    '(highway motorway and motorway_link, or tagged motorroad, expressway or toll). '
    'Plain trunk roads are kept.';

/// Per-study curve-splitting switch (owner ruling, 6 Dec 2026): off by default
/// (continuous polylines between junctions, matching build 46); when on,
/// simplifies sub-tolerance jitter (3 m vehicular, 1.5 m walkable) and splits
/// curved roads at remaining bends into straight segments (depthmapX style).
const splitCurvedRoadsWords = 'Split curved roads at their bends';
const splitCurvedRoadsSubtext =
    'Curves become straight segments (3 m vehicular, 1.5 m walkable) so '
    'turning depth accumulates along bends. Results differ from studies made without it.';

double simplifyToleranceFor(String graphVariant,
        {required bool splitCurvedRoads}) =>
    !splitCurvedRoads ? -1.0 : (graphVariant == 'pedestrian' ? 1.5 : 3.0);

/// P32: a walkable pin study's area is its largest radius after the 2 km
/// cap — the pin screen's own rule for a fresh study (map = 2 x Rmax, values
/// valid within Rmax), applied wherever settings are carried from another
/// study. Never larger than the area it was carried from. With no radius at
/// or under the cap there is nothing to size by, and the carried area stays.
double walkableStudyArea(double carriedStudyM, Iterable<double> radii) {
  final kept = capWalkableRadii(radii);
  if (kept.isEmpty) return carriedStudyM;
  final rmax = kept.reduce((a, b) => a > b ? a : b);
  return carriedStudyM < rmax ? carriedStudyM : rmax;
}

/// A distance as the analyst reads it: "2 km", "800 m".
String areaWords(double m) {
  if (m < 1000) return '${m.round()} m';
  final km = m / 1000;
  return '${km == km.roundToDouble() ? km.round().toString() : km.toStringAsFixed(1)} km';
}

/// P32: the one line a confirmation carries when a walkable copy covers less
/// than the study it was carried from; null when the area does not shrink.
/// [carried] names where the larger area came from, e.g. "the vehicular study
/// covers" or "it covers now".
String? walkableAreaLine(double carriedStudyM, Iterable<double> radii, String carried) {
  final area = walkableStudyArea(carriedStudyM, radii);
  if (area >= carriedStudyM) return null;
  return 'Walkable study: ${areaWords(area)} around the same pin '
      '($carried ${areaWords(carriedStudyM)}).';
}

/// A region study's extent (P26): its downloaded region's box, in degrees.
typedef StudyBox = ({double south, double west, double north, double east});

StudyBox? studyBoxFromJson(Object? v) {
  if (v is! Map) return null;
  final s = v['south'], w = v['west'], n = v['north'], e = v['east'];
  if (s is! num || w is! num || n is! num || e is! num) return null;
  return (south: s.toDouble(), west: w.toDouble(), north: n.toDouble(), east: e.toDouble());
}

Map<String, double> studyBoxToJson(StudyBox b) =>
    {'south': b.south, 'west': b.west, 'north': b.north, 'east': b.east};

/// P26: a region study's id comes from its BOX, not from the region's folder
/// name (which is chosen per device and survives a rename) — the same region
/// downloaded on two devices is the same study on both, so sync and transfer
/// agree. It starts `region_`, which no pin study's id (`lat_lon`, or
/// `lat_lon_ped`: a number first) can, so the two can never collide. The
/// `_ped` suffix names the network, as it does for a walkable pin; region
/// studies are walkable only today.
String regionStudyIdFor(StudyBox b, [String graphVariant = 'pedestrian']) {
  String f(double v) => v.toStringAsFixed(3);
  final base = 'region_${f(b.south)}_${f(b.west)}_${f(b.north)}_${f(b.east)}';
  return graphVariant == 'pedestrian' ? '${base}_ped' : base;
}

bool isRegionStudyId(String id) => id.startsWith('region_');

/// A study name as part of a file name: "Makati CBD — Ayala Ave" becomes
/// "Makati_CBD_Ayala_Ave". Empty when nothing usable is left.
String fileSafe(String name) {
  var s = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
  s = s.replaceAll(RegExp(r'_+'), '_').replaceAll(RegExp(r'^_|_$'), '');
  return s.length > 60 ? s.substring(0, 60) : s;
}

/// `name_id` for files a study exports, or just the id when unnamed —
/// the id stays in every file name because it is the reproducibility key.
String exportLabel(String? name, String id) {
  final n = fileSafe(name ?? '');
  return n.isEmpty ? id : '${n}_$id';
}

Map<String, dynamic>? readStudyMeta(String dir) {
  final f = File('$dir/meta.json');
  if (!f.existsSync()) return null;
  try {
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

/// Merge [changes] into meta.json, keeping every key this call does not
/// name — the name, frames, derived_from and whatever a later feature adds
/// must survive a status update. Written beside and swapped in whole, so a
/// crash mid-write never leaves a study the Library cannot read.
void updateStudyMeta(String dir, Map<String, dynamic> changes,
    {List<String> remove = const []}) {
  Directory(dir).createSync(recursive: true);
  final m = readStudyMeta(dir) ?? <String, dynamic>{};
  m.addAll(changes);
  for (final k in remove) {
    m.remove(k);
  }
  final tmp = File('$dir/meta.json.tmp');
  tmp.writeAsStringSync(jsonEncode(m));
  tmp.renameSync('$dir/meta.json');
}

/// Does this study hold finished results? Studies from before `status`
/// existed are finished if they have a payload that is not a partial one
/// (a partial publish is only ever followed by more of the same run).
bool studyIsComplete(Map<String, dynamic> meta, String dir) {
  final s = meta['status'];
  if (s == 'complete') return true;
  if (s == 'running') return false;
  return File('$dir/engine_out.json').existsSync();
}

/// How far a saved analysis got, read from the checkpoint's header without
/// touching its arrays. Layout: `CKPT_MAGIC` in ss-ffi/src/lib.rs — the
/// ckpt_v3 fixture test on each side keeps the two in step.
class CheckpointInfo {
  /// false for a file this app cannot continue (an older format, damaged)
  final bool usable;
  final int segments, origins;
  final List<double> radii; // ascending, Rn as infinity
  final List<int> done; // origins finished, per radius
  final DateTime saved;
  final int bytes;
  const CheckpointInfo({
    required this.usable,
    required this.segments,
    required this.origins,
    required this.radii,
    required this.done,
    required this.saved,
    required this.bytes,
  });

  double get progress {
    if (!usable || origins == 0 || radii.isEmpty) return 0;
    var s = 0;
    for (final d in done) {
      s += d < origins ? d : origins;
    }
    return s / (radii.length * origins);
  }

  /// All radii finished: the analysis is done and only its results are
  /// still to be written.
  bool get finished => usable && done.every((d) => d >= origins);

  String get percent => '${(progress * 100).floor()}%';
}

const _magicV3 = 0x53534333; // "SSC3", little-endian on disk
const _magicV2 = 0x53534332;

CheckpointInfo? readCheckpointInfo(String path) {
  final f = File(path);
  if (!f.existsSync()) return null;
  RandomAccessFile? raf;
  try {
    raf = f.openSync();
    final len = raf.lengthSync();
    final saved = f.lastModifiedSync();
    CheckpointInfo unusable() => CheckpointInfo(
        usable: false,
        segments: 0,
        origins: 0,
        radii: const [],
        done: const [],
        saved: saved,
        bytes: len);
    final head = raf.readSync(60);
    if (head.length < 4) return unusable();
    final bd = ByteData.sublistView(head);
    final magic = bd.getUint32(0, Endian.little);
    if (magic == _magicV2 || magic != _magicV3 || head.length < 60) {
      return unusable();
    }
    final n = bd.getUint64(4, Endian.little);
    final nr = bd.getUint64(12, Endian.little);
    final no = bd.getUint64(20, Endian.little);
    if (nr == 0 || nr > 64 || n == 0 || no > n) return unusable();
    final rest = raf.readSync(16 * nr);
    if (rest.length < 16 * nr) return unusable();
    final rb = ByteData.sublistView(rest);
    return CheckpointInfo(
      usable: true,
      segments: n,
      origins: no,
      radii: [for (var i = 0; i < nr; i++) rb.getFloat64(8 * i, Endian.little)],
      done: [for (var i = 0; i < nr; i++) rb.getUint64(8 * (nr + i), Endian.little)],
      saved: saved,
      bytes: len,
    );
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}

enum StudyStatus {
  /// finished results on disk
  complete,
  /// a run was started here and has not finished — the app died, was
  /// stopped, or iOS ended it; one tap continues it
  interrupted,
  /// running right now in this app
  running,
  /// a pin set up on another device: nothing computed here yet
  fromCloud,
}

/// One study as the Library shows it.
class StudyEntry {
  final String id;
  final String dir;
  final Map<String, dynamic> meta;
  final StudyStatus status;
  final CheckpointInfo? checkpoint;
  /// engine_out.json exists — finished results, or the radii published so
  /// far by a run that has not finished
  final bool hasPayload;
  const StudyEntry({
    required this.id,
    required this.dir,
    required this.meta,
    required this.status,
    required this.checkpoint,
    required this.hasPayload,
  });

  double get lat => (meta['lat'] as num).toDouble();
  double get lon => (meta['lon'] as num).toDouble();
  String? get name {
    final n = (meta['name'] as String?)?.trim();
    return n == null || n.isEmpty ? null : n;
  }

  String get coords => '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}';
  String get title =>
      name ?? (isRegion ? 'Region: ${regionName ?? coords}' : coords);
  List<double> get radii => ((meta['radii'] as List?) ?? const [])
      .map((r) => (r as num).toDouble())
      .toList();
  bool get includePrivate => meta['include_private'] == true;

  /// P33: motorways, expressways and tollways were left out of this
  /// (vehicular) study. Absent means they were in, as ever.
  bool get excludeMotorways => meta['exclude_motorways'] == true;

  /// Curve splitting at bends (depthmapX style). Absent means off.
  bool get splitCurvedRoads => meta['split_curved_roads'] == true;

  /// Step 3: absent means vehicular — every study saved before this field
  /// existed reads the same as it always ran.
  String get graphVariant => (meta['graph_variant'] as String?) ?? 'vehicular';
  bool get isPedestrian => graphVariant == 'pedestrian';
  bool get excludeShadowFootways => (meta['exclude_shadow_footways'] as bool?) ?? true;
  double get studyM => (meta['study_m'] as num?)?.toDouble() ?? 2000.0;
  bool get customStudyM => meta['custom_study_m'] == true;

  /// P26: a region study's box; null for every pin study.
  StudyBox? get studyBox => studyBoxFromJson(meta['study_box']);
  bool get isRegion => studyBox != null;

  /// The downloaded region a region study analyses, by name.
  String? get regionName => meta['region_name'] as String?;

  /// Whether this study's runs include Rn. Absent means yes: every study
  /// saved before P26 computed Rn, walkable ones included.
  bool get includeRn => (meta['include_rn'] as bool?) ?? true;

  /// For sorting: when it was computed, or, if it never finished, when it
  /// was started.
  String get when => (meta['saved'] ?? meta['started'] ?? '').toString();

  /// "Interrupted - 32% done, saved 10:53" and the like.
  String stateLine(DateTime now) {
    switch (status) {
      case StudyStatus.complete:
      case StudyStatus.fromCloud:
        return '';
      case StudyStatus.running:
        return 'Running now';
      case StudyStatus.interrupted:
        final c = checkpoint;
        if (c == null) {
          return meta['analysis_started'] == true
              ? 'Interrupted before its first save - Continue starts the analysis again'
              : 'Set up, not analysed yet';
        }
        if (!c.usable) {
          return 'Interrupted - its saved analysis is from an older version and must start over';
        }
        if (c.finished) {
          return 'Analysis finished - results still to be written';
        }
        return 'Interrupted - ${c.percent} done, saved ${savedWhen(c.saved, now)}';
    }
  }
}

/// "10:53" today, "yesterday 10:53", else the date.
String savedWhen(DateTime t, DateTime now) {
  String hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final ago = today.difference(day).inDays;
  if (ago == 0) return hm(t);
  if (ago == 1) return 'yesterday ${hm(t)}';
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

StudyEntry? readStudy(String dir, {String? liveId}) {
  final id = dir.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).last;
  var meta = readStudyMeta(dir);
  if (meta == null) {
    // A run started before manifests were written first leaves a folder
    // with a checkpoint and nothing else. Its pin is its name; list it, so
    // nothing that occupies space is invisible (the regions rule). A
    // walkable study's own id has a third part ('ped') — recognised the
    // same way, so a pre-manifest walkable stub is not silently invisible.
    final parts = id.split('_');
    final ped = parts.length == 3 && parts[2] == 'ped';
    final la = (parts.length == 2 || ped) ? double.tryParse(parts[0]) : null;
    final lo = (parts.length == 2 || ped) ? double.tryParse(parts[1]) : null;
    if (la == null || lo == null || !File('$dir/$checkpointFile').existsSync()) {
      return null;
    }
    meta = {
      'lat': la,
      'lon': lo,
      'status': 'running',
      'stub': true,
      if (ped) 'graph_variant': 'pedestrian',
    };
  }
  if (meta['lat'] is! num || meta['lon'] is! num) return null;
  final hasPayload = File('$dir/engine_out.json').existsSync();
  final StudyStatus status;
  if (id == liveId) {
    status = StudyStatus.running;
  } else if (meta['status'] == 'running') {
    status = StudyStatus.interrupted;
  } else if (meta['from_cloud'] == true && !hasPayload) {
    status = StudyStatus.fromCloud;
  } else {
    status = StudyStatus.complete;
  }
  return StudyEntry(
    id: id,
    dir: dir,
    meta: meta,
    status: status,
    checkpoint: status == StudyStatus.interrupted || status == StudyStatus.running
        ? readCheckpointInfo('$dir/$checkpointFile')
        : null,
    hasPayload: hasPayload,
  );
}

/// P29: a folder name starting with a dot is work in progress (a sample
/// being unpacked, `.sample_…_ped.tmp`), never a study.
bool isWorkFolderName(String name) => name.startsWith('.');

/// P29: the tutorial's bundled samples live in `studies/sample_<slug>_ped`.
const sampleStudyPrefix = 'sample_';

/// P29: set in a tutorial-made study's meta.json until the analyst keeps it.
const tutorialHoldKey = 'tutorial_hold';

/// P29: does this study travel to iCloud? Not a sample — every device has
/// the samples bundled, kept or not — not a work folder, and not the
/// tutorial's own study until the analyst chooses *Keep this study*.
bool studySyncs(String docs, String id) {
  if (isWorkFolderName(id) || id.startsWith(sampleStudyPrefix)) return false;
  return readStudyMeta('$docs/studies/$id')?[tutorialHoldKey] != true;
}

/// Every study on this device, including the ones whose run never finished.
/// [liveId] is the study running in this app right now, if any.
List<StudyEntry> listStudies(String docs, {String? liveId}) {
  final root = Directory('$docs/studies');
  if (!root.existsSync()) return [];
  final out = <StudyEntry>[];
  for (final d in root.listSync().whereType<Directory>()) {
    if (isWorkFolderName(d.uri.pathSegments.where((s) => s.isNotEmpty).last)) continue;
    final e = readStudy(d.path, liveId: liveId);
    if (e != null) out.add(e);
  }
  return out;
}
