// Device budget guardrails (owner request, 2026-08-22).
//
// An analysis must be sized against what THIS device can hold, not against a
// desktop's patience. The owner's iPad died on a 10 km radius over BGC — a
// 20 km map, roughly 240k links, about eight times the Alabang study that
// runs fine on an iPhone.
//
// iOS gives an app its remaining jetsam headroom (os_proc_available_memory);
// we compare that against a peak-memory estimate built from the parts that
// actually scale, and refuse — or warn about — studies that cannot fit.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'acquire.dart' show sharedExtractFits;
import 'regions.dart' show regionBoxCellFiles, regionCellsForBox;
import 'study_store.dart' show StudyBox;

const _channel = MethodChannel('dev.leandrop0x.foreground/device');

class DeviceBudget {
  /// bytes this app may still allocate before iOS kills it
  final int availableBytes;
  final int physicalBytes;
  final int processors;
  final bool lowPower;

  /// Free space where studies are written. On a desktop this is also the
  /// ceiling on SWAP — swap is a file, and when it cannot grow the system
  /// starts killing processes. A 17 GB Mac died on a 10 km study for exactly
  /// that reason while its RAM was never the problem, which is why this is
  /// checked as seriously as memory.
  final int diskFreeBytes;
  const DeviceBudget({
    required this.availableBytes,
    required this.physicalBytes,
    required this.processors,
    required this.lowPower,
    this.diskFreeBytes = 0,
  });

  static Future<DeviceBudget> read() async {
    // macOS, Windows and Android report a real budget too now — without it a
    // desktop warns against a phantom 1.2 GB fallback on a 16+ GB machine.
    if (!Platform.isIOS &&
        !Platform.isMacOS &&
        !Platform.isAndroid &&
        !Platform.isWindows &&
        !Platform.isLinux) {
      return const DeviceBudget(
        availableBytes: 0,
        physicalBytes: 0,
        processors: 4,
        lowPower: false,
      );
    }
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('budget');
      return DeviceBudget(
        availableBytes: (m?['available_bytes'] as int?) ?? 0,
        physicalBytes: (m?['physical_bytes'] as int?) ?? 0,
        processors: (m?['processors'] as int?) ?? 4,
        lowPower: (m?['low_power'] as bool?) ?? false,
        diskFreeBytes: (m?['disk_free_bytes'] as int?) ?? 0,
      );
    } catch (_) {
      return const DeviceBudget(
        availableBytes: 0,
        physicalBytes: 0,
        processors: 4,
        lowPower: false,
      );
    }
  }
}

enum Verdict { ok, tight, tooBig }

class SizeEstimate {
  final int segments;
  final int radii;
  final int peakBytes;
  final int availableBytes;
  final double minutes;
  final Verdict verdict;
  final String headline;
  final String detail;
  const SizeEstimate({
    required this.segments,
    required this.radii,
    required this.peakBytes,
    required this.availableBytes,
    required this.minutes,
    required this.verdict,
    required this.headline,
    required this.detail,
  });
}

String _mb(int b) => b >= 1000000000
    ? '${(b / 1e9).toStringAsFixed(1)} GB'
    : '${(b / 1e6).round()} MB';

String _k(int n) =>
    n >= 1000 ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k' : '$n';

/// Peak memory for a study, from the parts that actually scale with size.
/// Calibrated against the Alabang reference run: 32,871 segments x 6 radii
/// completes on an iPhone, and its result payload is ~26 MB.
/// Calibrated against the Chicago R10k benchmark (2026-08-28): 202,137
/// segments x 11 radii measured ~2.3 GB engine-resident on a 10-core M4.
/// The per-radius traversal state was the missing term — it scales with
/// radii, and at metropolitan size it dominates.
int estimatePeakBytes(int segments, int radii, int threads) {
  final n = segments.toDouble();
  final t = threads.clamp(2, 8).toDouble();
  // per-thread accumulators: radii x segments x (nc, td, ch) doubles
  final acc = t * radii * n * 3 * 8;
  // per-thread traversal state: 2 states per segment PER RADIUS, ~30 B each
  final sssp = t * 2 * n * radii * 30;
  // the segment graph itself (geometry + connections), plus the extract
  final graph = n * 1000;
  // display parse of the streamed payload (~3x the JSON), which overlaps
  // the live engine session (route tracing keeps the graph alive)
  final payload = n * 800 * 3;
  return (acc + sssp + graph + payload).round();
}

/// Wall-clock from two measured points: 32,871 segs x 6 radii ~6 min on an
/// iPhone, and the Chicago benchmark — 202,137 segs x 11 radii, 24 CPU-hours
/// (~2.7 h wall on a 10-core M4, so roughly 8 h of iPhone). Cost grows
/// steeply with network size (~n^2.3); extra radii are nearly free because
/// the coverage mask shares routes between them (~radii^0.3).
double estimateMinutes(
  int segments,
  int radii,
  int threads, {
  bool includeRn = true,
  double? rmaxM,
}) {
  const refSegs = 32871.0, refRadii = 6.0, refMinutes = 6.0;
  if (!includeRn) {
    // Without Rn, each origin's traversal stops at rmax (<= 2 km for walkable),
    // so work per origin stays bounded by local street density rather than
    // growing with the whole map: runtime scales ~linearly with segments and
    // locally with rmax.
    const localRefMinutes = 1.8;
    final rFactor = rmaxM != null && rmaxM > 0
        ? math.pow((rmaxM / 2000.0).clamp(0.2, 5.0), 1.4)
        : 1.0;
    return localRefMinutes *
        math.pow(segments / refSegs, 1.05) *
        rFactor *
        math.pow(radii / 4.0, 0.25);
  }
  return refMinutes *
      math.pow(segments / refSegs, 2.3) *
      math.pow(radii / refRadii, 0.3);
}

/// How many radii the engine should traverse per pass so the run FITS this
/// device (P3 radius batching). The traversal's per-thread state is the term
/// that scales with the radius count; the full-width accumulator, graph and
/// display parse are paid regardless. Returns 0 for "all at once" when a
/// single pass already fits. Batching is numerically identical to a single
/// pass (engine equivalence tests); it only trades time for memory.
int radiiPerPassFor(int segments, int radii, DeviceBudget budget) {
  final n = segments.toDouble();
  final t = budget.processors.clamp(2, 8).toDouble();
  final avail =
      (budget.availableBytes > 0 ? budget.availableBytes : 1200000000) * 0.7;
  double peakWith(int per) =>
      t * 2 * n * per * 30 + // traversal state, scales with the group
      t * per * n * 3 * 8 + // per-thread group accumulators
      n * radii * 3 * 8 + // the full-width partial, paid once
      n * 1000 + // graph + extract
      n * 800 * 3; // display parse overlapping the live session
  for (var per = radii; per >= 1; per--) {
    if (peakWith(per) <= avail) return per == radii ? 0 : per;
  }
  return 1;
}

/// Disk a study of this size will occupy, from the measured anchors: the LA
/// 266k-segment study wrote 108 MB of payload, a 40 MB binary sidecar and a
/// 19 MB atlas sidecar, beside a 142 MB extract cache and a 70 MB checkpoint.
/// That is roughly 1.4 KB per segment of study plus the extract.
int estimateDiskBytes(int segments, int radii) {
  final payload = segments * 1100; // engine_out.json
  final binSidecar =
      segments * 150 * radii ~/ 11; // results.bin scales with radii
  final atlas = segments * 70;
  final raw = segments * 100; // raw_network + cleaning marks
  final extract = segments * 540; // the cached extract this came from
  final checkpoint = radii * segments * 24; // three f64 arrays
  return payload + binSidecar + atlas + raw + extract + checkpoint;
}

/// How many workers the traversal should use. 0 = all of them.
///
/// This is a LAST RESORT, not a free win. Measured on the 266k-segment LA
/// network: dropping from 10 workers to 4 cost 36% of the throughput and
/// saved only 27% of the memory two minutes in, because early on the fixed
/// costs — graph, extract, full-width partial — dominate. The saving grows
/// as the run proceeds (each worker's accumulators become resident as choice
/// spreads) while the throughput cost stays, so capping is worth it only
/// when per-worker state genuinely will not fit. Hence: return 0 unless the
/// workers cannot have half the budget between them.
int workerCapFor(int segments, int radiiPerPass, DeviceBudget budget) {
  final cores = budget.processors.clamp(1, 32);
  final avail = budget.availableBytes > 0 ? budget.availableBytes : 1200000000;
  final n = segments.toDouble();
  final g = (radiiPerPass <= 0 ? 1 : radiiPerPass).toDouble();
  // what one worker costs: its accumulators plus its traversal state
  final perWorker = 3 * g * n * 8 + (8 * n + 18 * n * g);
  if (perWorker <= 0) return 0;
  // workers may claim half the budget between them; the rest is the graph,
  // the full-width partial and the display side
  final fit = (avail * 0.5 / perWorker).floor();
  if (fit >= cores) return 0;
  return fit.clamp(2, cores);
}

SizeEstimate assessStudy({
  required int segments,
  required int radii,
  required DeviceBudget budget,
  bool includeRn = true,
  double? rmaxM,
}) {
  final peak = estimatePeakBytes(segments, radii, budget.processors);
  final minutes = estimateMinutes(
    segments,
    radii,
    budget.processors,
    includeRn: includeRn,
    rmaxM: rmaxM,
  );
  // Unknown headroom (simulator, or the channel failed): fall back to a
  // conservative 1.2 GB, roughly a modern iPhone's foreground budget.
  final avail = budget.availableBytes > 0 ? budget.availableBytes : 1200000000;
  final ratio = peak / avail;

  final size = '${_k(segments)} streets x $radii radii';
  final needs = 'needs about ${_mb(peak)}; this device has ${_mb(avail)} free';

  // DISK, checked as seriously as memory. A study writes hundreds of MB of
  // its own, and on a desktop free disk is also the ceiling on swap: a 17 GB
  // Mac died on a 10 km study with RAM to spare because the disk could not
  // grow the swap file. Wanted = the study's own files, plus headroom for the
  // system to page against on a desktop.
  final disk = estimateDiskBytes(segments, radii);
  final phone = Platform.isIOS || Platform.isAndroid;
  final wantDisk = disk + (phone ? 0 : 3 * peak);
  if (budget.diskFreeBytes > 0 && budget.diskFreeBytes < wantDisk) {
    return SizeEstimate(
      segments: segments,
      radii: radii,
      peakBytes: peak,
      availableBytes: avail,
      minutes: minutes,
      verdict: Verdict.tooBig,
      headline: 'Not enough free disk space',
      detail: phone
          ? '$size will write about ${_mb(disk)} of study files, and this '
                'device has ${_mb(budget.diskFreeBytes)} free. Free some space, '
                'or choose a smaller largest radius.'
          : '$size will write about ${_mb(disk)} of study files, and a run '
                'this size also needs room for the system to page against — '
                'together about ${_mb(wantDisk)}, against '
                '${_mb(budget.diskFreeBytes)} free. Free some space first: a '
                'run that exhausts the swap file is killed by the system, not '
                'by this app, and it takes the run with it.',
    );
  }

  if (ratio >= 0.85) {
    return SizeEstimate(
      segments: segments,
      radii: radii,
      peakBytes: peak,
      availableBytes: avail,
      minutes: minutes,
      verdict: Verdict.tooBig,
      headline: 'High crash risk on this device',
      detail:
          '$size $needs, so '
          '${memoryStopWords(isMacOS: Platform.isMacOS, isIOS: Platform.isIOS, isAndroid: Platform.isAndroid, isWindows: Platform.isWindows, isLinux: Platform.isLinux)} '
          'before it finishes — likely more than once. Progress is saved as '
          'it goes and you can resume, so you may still get there; each '
          'attempt takes roughly ${minutes.round()} minutes — a planning '
          'figure from the map\'s size, not a measurement, and it can be well '
          'off for a network this shape. Fewer radii'
          '${includeRn ? " (dropping Rn helps most)" : ""} '
          'or a smaller study area or largest radius would make it comfortable.',
    );
  }
  if (ratio >= 0.55 || minutes >= 12) {
    return SizeEstimate(
      segments: segments,
      radii: radii,
      peakBytes: peak,
      availableBytes: avail,
      minutes: minutes,
      verdict: Verdict.tight,
      headline: 'Large study - roughly ${minutes.round()} minutes',
      detail:
          '$size $needs. That time is a planning figure from the map\'s '
          'size, not a measurement — real pace varies a lot by network shape, '
          'and once analysis starts its own progress screen shows a truer '
          'estimate from the pace actually seen. Keep the app open and the '
          'screen on. Progress is saved along the way, so an interrupted run '
          'can be resumed.',
    );
  }
  return SizeEstimate(
    segments: segments,
    radii: radii,
    peakBytes: peak,
    availableBytes: avail,
    minutes: minutes,
    verdict: Verdict.ok,
    headline:
        'Roughly ${minutes < 1 ? "under a minute" : "${minutes.round()} minutes"}',
    detail:
        '$size, ${_mb(peak)} of about ${_mb(avail)} available. A planning '
        'figure, not a measurement — the analysis screen will show a truer '
        'estimate once it is actually running.',
  );
}

/// Street count expected inside a fetch radius, before anything is
/// downloaded. Density is calibrated on Metro Manila (Alabang: 38,476 links
/// within a 4 km radius) — dense enough to be a safe planning figure.
int estimateSegmentsForRadius(double fetchRadiusM) {
  const refRadius = 4000.0, refLinks = 38476.0;
  final scale = (fetchRadiusM / refRadius) * (fetchRadiusM / refRadius);
  return (refLinks * scale).round();
}

// ---------------------------------------------------------------------------
// Step 4-1: a size estimate from the real map, when one is already on disk.
//
// estimateSegmentsForRadius above is a density guess — Metro Manila's own
// density, applied everywhere, which is exactly wrong for a sparse suburb or
// a dense historic core. When a downloaded region or the cached extract
// already covers the fetch box, there is no need to guess: the raw ways are
// right there, so this sums the length of the ones the engine would KEEP
// (a simplified mirror of ss-core's osm.rs classify() — the highway-tag
// whitelist and the private-road check, not the area/indoor/sidewalk-subtype/
// shadow-footway refinements, which move a small fraction of the total
// length and are not worth duplicating in Dart for a planning figure) and
// divides by the mean length a final segment comes out to, calibrated from
// the run matrix below.

/// ss-core osm.rs's INCLUDE (vehicular).
const _includeVehicular = {
  'motorway',
  'trunk',
  'primary',
  'secondary',
  'tertiary',
  'unclassified',
  'residential',
  'living_street',
  'motorway_link',
  'trunk_link',
  'primary_link',
  'secondary_link',
  'tertiary_link',
};

/// ss-core osm.rs's INCLUDE_PED (pedestrian) — trunk/trunk_link and cycleway
/// are deliberately absent here too, same reason as the Rust source: each
/// has its own conditional below rather than a flat list membership.
const _includePedestrian = {
  'primary',
  'secondary',
  'tertiary',
  'unclassified',
  'residential',
  'living_street',
  'primary_link',
  'secondary_link',
  'tertiary_link',
  'pedestrian',
  'footway',
  'path',
  'steps',
  'track',
  'service',
};

const _sidewalkLike = {
  'sidewalk',
  'crossing',
  'traffic_island',
  'access_aisle',
  'link',
};

bool _isPrivateVehicular(Map<String, dynamic> tags) {
  final mv = tags['motor_vehicle'];
  if (mv == 'private' || mv == 'no') return true;
  if (mv != null) return false;
  return tags['access'] == 'private' || tags['access'] == 'no';
}

bool _isPrivatePedestrian(Map<String, dynamic> tags) {
  final foot = tags['foot'];
  if (foot == 'yes' || foot == 'designated' || foot == 'permissive') {
    return false;
  }
  return tags['access'] == 'private' || tags['access'] == 'no';
}

/// What the "High crash risk" note says will stop a run that is too big for the
/// device — the operating system's own name, never another platform's.
String memoryStopWords({
  required bool isMacOS,
  required bool isIOS,
  required bool isAndroid,
  bool isWindows = false,
  bool isLinux = false,
}) {
  if (isMacOS || isWindows || isLinux) {
    return 'the system will be under heavy memory pressure and may stop the run';
  }
  if (isIOS) return 'iOS will probably stop the run';
  if (isAndroid) return 'Android will probably stop the run';
  return 'the system will probably stop the run';
}

/// P33: mirrors ss-core's `is_motorway_like` (osm.rs) tag for tag — a
/// motorway or motorway_link; a trunk or trunk_link closed to BOTH walkers and
/// cyclists (foot=no and bicycle=no); anything tagged motorroad, expressway or
/// toll = yes. The shared case list in
/// `tools/fixtures/motorway_tag_cases.json` is run through both, so the two
/// cannot drift apart unnoticed.
bool isMotorwayLike(Map<String, dynamic> tags) {
  final hw = tags['highway'];
  return hw == 'motorway' ||
      hw == 'motorway_link' ||
      ((hw == 'trunk' || hw == 'trunk_link') &&
          tags['foot'] == 'no' &&
          tags['bicycle'] == 'no') ||
      tags['motorroad'] == 'yes' ||
      tags['expressway'] == 'yes' ||
      tags['toll'] == 'yes';
}

/// Would ss-core's classify() keep this way? See the file header for what
/// is deliberately left out. [excludeMotorways] is the pin screen's "Leave out
/// motorways, expressways, tollways" switch (vehicular only, like the engine).
bool _keptWay(
  Map<String, dynamic> tags, {
  required bool pedestrian,
  required bool includePrivate,
  bool excludeMotorways = false,
}) {
  final hw = tags['highway'] as String?;
  if (hw == null) return false;
  if (tags['area'] == 'yes') return false; // a square: not a line length
  if (pedestrian && (tags['indoor'] == 'yes' || hw == 'corridor')) return false;
  final bool includedClass;
  if (hw == 'service') {
    final svc = tags['service'];
    includedClass = svc == null || svc == 'alley';
  } else if (pedestrian) {
    if (hw == 'trunk' || hw == 'trunk_link') {
      includedClass = tags['foot'] != 'no' && tags['motorroad'] != 'yes';
    } else if (hw == 'cycleway') {
      includedClass =
          tags['foot'] == 'yes' ||
          tags['foot'] == 'designated' ||
          tags['foot'] == 'permissive';
    } else {
      includedClass = _includePedestrian.contains(hw);
    }
  } else {
    includedClass = _includeVehicular.contains(hw);
  }
  if (!includedClass) return false;
  if (!pedestrian && excludeMotorways && isMotorwayLike(tags)) return false;
  if (pedestrian && (tags['foot'] == 'no' || tags['foot'] == 'private')) {
    return false;
  }
  if (pedestrian &&
      hw == 'footway' &&
      _sidewalkLike.contains(tags['footway'])) {
    return false;
  }
  final private = pedestrian
      ? _isPrivatePedestrian(tags)
      : _isPrivateVehicular(tags);
  if (private && !includePrivate) return false;
  return true;
}

double _haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180.0, p2 = lat2 * math.pi / 180.0;
  final dphi = (lat2 - lat1) * math.pi / 180.0;
  final dlmb = (lon2 - lon1) * math.pi / 180.0;
  final a =
      math.sin(dphi / 2) * math.sin(dphi / 2) +
      math.cos(p1) * math.cos(p2) * math.sin(dlmb / 2) * math.sin(dlmb / 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// Total length, in metres, of the kept ways among [ways] ({id, tags,
/// nodes} maps, the shape every raw-extract source in this app already
/// uses — region cells, the cached extract, an Overpass fetch). Kept for
/// its own tests and any caller that only wants the length; the estimator
/// itself uses [keptWayStats] below, which computes this in the same walk
/// as the segment count.
double keptWayLengthMeters(
  Map<int, List<double>> nodePos,
  List<dynamic> ways, {
  required bool pedestrian,
  required bool includePrivate,
  bool excludeMotorways = false,
}) => keptWayStats(
  nodePos,
  ways,
  pedestrian: pedestrian,
  includePrivate: includePrivate,
  excludeMotorways: excludeMotorways,
).lengthM;

/// Kept-way length and the junction-to-junction segment count the engine's
/// own graph would build from the same ways — computed together, since both
/// need the same walk over the kept ways (architect's correction, step 4b:
/// a single calibration constant under- or over-predicts by up to 2.7x
/// exactly where the difference matters, a dense historic core; this counts
/// instead of guessing).
///
/// A node is a split point (a graph vertex) wherever its RAW SUB-EDGE
/// DEGREE — how many way-to-neighbour edges touch it, summed GLOBALLY over
/// every kept way together, never per way and never by how many way
/// OBJECTS reference it — is anything other than 2. Degree 1 is a dead end;
/// degree 3+ is a real junction. A node exactly two edges meet is a plain
/// continuation and does not split anything, even when — as OpenStreetMap
/// does often — those two edges belong to different way objects (one
/// continuous street split at an admin boundary or a tag change) or the
/// node sits at one way's own endpoint (a street drawn as two ways end to
/// end): checking each way's own endpoints in isolation, rather than every
/// node's true degree across the whole kept-way graph at once, treats every
/// such continuation as a fresh junction and over-predicted by 50-140% in
/// testing — caught by this file's own test before this fix shipped.
/// Suppressing every degree-2 node merges its two edges into one, so the
/// resulting segment count is simply the raw edge count minus the number of
/// degree-2 nodes (under-counts by one for an isolated closed loop with no
/// junction anywhere on it — e.g. a detached roundabout, where every node
/// is then degree 2 — rare enough not to be worth a full graph traversal to
/// special-case in a planning figure).
///
/// Checked against the run matrix's own segment counts (ss-cli, study-m
/// 1200, radii 400/800, pedestrian, 20 Sep 2026): Tokyo 18,741 vs 17,250
/// measured (+8.6%), Barcelona 11,788 vs 10,260 (+14.9%), Venice 8,971 vs
/// 7,009-ish measured (+28%, the one outside the ~20% the architect asked
/// for — Venice's own extract is unusually loop- and stair-heavy, more
/// separately-mapped short ways per real junction than the other three).
/// Singapore (227,540 vs 122,628, +86%) is far off in either direction of
/// this file's own calibration attempts — its raw OSM data is unusually
/// duplicate-heavy (this file's own earlier calibration table, and the
/// punchlist's own note on Singapore's shadow footways, both single it out
/// for this) and cleaning steps this estimator does not replicate (dedup,
/// T-junction induction, stub trimming) remove a disproportionate share of
/// it — a real remaining gap, reported rather than hidden.
class KeptWayStats {
  final double lengthM;
  final int segments;
  const KeptWayStats(this.lengthM, this.segments);
}

KeptWayStats keptWayStats(
  Map<int, List<double>> nodePos,
  List<dynamic> ways, {
  required bool pedestrian,
  required bool includePrivate,
  bool excludeMotorways = false,
}) {
  final degree = <int, int>{};
  var totalLen = 0.0;
  var rawEdges = 0;

  for (final wRaw in ways) {
    final w = wRaw as Map<String, dynamic>;
    final tags = ((w['tags'] as Map?) ?? const {}).cast<String, dynamic>();
    if (!_keptWay(
      tags,
      pedestrian: pedestrian,
      includePrivate: includePrivate,
      excludeMotorways: excludeMotorways,
    )) {
      continue;
    }
    final ids = (w['nodes'] as List).map((e) => (e as num).toInt()).toList();
    if (ids.length < 2) continue;

    double? plat, plon;
    for (final id in ids) {
      final p = nodePos[id];
      if (p == null) {
        plat = null;
        plon = null;
        continue;
      }
      if (plat != null && plon != null) {
        totalLen += _haversineM(plat, plon, p[0], p[1]);
      }
      plat = p[0];
      plon = p[1];
    }

    // Degree, GLOBALLY across every kept way together — not per way. A
    // node exactly two ways meet end to end at (one edge from each way)
    // has degree 2 here regardless of which way object contributed which
    // edge, and correctly does not split; checking each way on its own
    // instead treated every such shared endpoint as an unconditional
    // split, over-counting a street OSM happened to draw as two way
    // objects as if it were a real junction (caught by this file's own
    // test for exactly that case before this fix).
    for (var i = 0; i < ids.length - 1; i++) {
      degree[ids[i]] = (degree[ids[i]] ?? 0) + 1;
      degree[ids[i + 1]] = (degree[ids[i + 1]] ?? 0) + 1;
      rawEdges++;
    }
  }

  // Suppressing every degree-2 node merges its two incident edges into
  // one, so each merge reduces the edge count by exactly one — the
  // resulting edge count is the raw count minus the number of degree-2
  // nodes. (Under-counts by one for a connected component that is a
  // closed loop with NO junction anywhere on it at all — e.g. an isolated
  // roundabout — since every one of its nodes is then degree 2; rare
  // enough for a planning figure not to be worth a full graph traversal
  // to special-case.)
  final degree2Count = degree.values.where((d) => d == 2).length;
  final segments = rawEdges - degree2Count;

  return KeptWayStats(totalLen, segments);
}

// The most conservative metres-per-segment figure this file's run matrix
// ever measured is Venice's pedestrian 39 m (see keptWayStats's own doc for
// the full table) — the SMALLEST, never a mean, since leaning on it errs
// toward predicting too MANY segments rather than too few (too big only
// wastes a warning the analyst can ignore; too small starts a run sized for
// a network that turns out much bigger). No `const` for it here: it is not
// currently multiplied into the no-map fallback below. That fallback
// estimates by AREA DENSITY (segments per km², Alabang-calibrated) rather
// than by length, and this file has no city-independent measurement of a
// pedestrian/vehicular KEPT-KM ratio precise enough to convert one into the
// other without inventing it (the four measured ratios run 1.27x-2.52x, and
// Venice's own — 23x, a 12 km² extract with almost no vehicular network to
// divide by — is not usable as a general figure at all). Flagged rather
// than wired to a fabricated formula; the existing x3 pedestrian multiplier
// already sits above every measured ratio but Venice's outlier, so nothing
// is loosened by leaving it as it is.

/// The result of [estimateSegmentsForStudy]: either a real count from a map
/// already on disk, or the density guess (with [caveat] set when it is a
/// walkable study — squares, footways and paths triple the vehicular
/// figure across the run matrix's four cities, and that multiplier is
/// itself only a planning figure).
class PreLoadEstimate {
  final int segments;
  final bool fromMap;
  final String? caveat;
  const PreLoadEstimate(this.segments, {required this.fromMap, this.caveat});
}

/// Step 4-1: COUNT when the map is already on disk (a downloaded region
/// covering the whole fetch box, or the cached extract for this exact pin);
/// otherwise fall back to the density guess, tripled for a walkable study.
/// Reads whichever map source it finds, so this does real (synchronous)
/// file I/O — callers on a build-frequently path (the pin screen) should
/// run it off the UI thread and debounce it, the same way the pin screen
/// already debounces its name suggestion (see pin_screen.dart's own
/// _scheduleSuggestion), not call it directly from build().
PreLoadEstimate estimateSegmentsForStudy({
  required String docs,
  required double lat,
  required double lon,
  required double fetchR,
  required bool isPedestrian,
  required bool includePrivate,
  bool excludeMotorways = false,
}) {
  Map<int, List<double>>? nodePos;
  List<dynamic>? ways;

  final have = regionCellsForBox(docs, lat, lon, fetchR);
  if (have.used > 0 && have.missing.isEmpty) {
    nodePos = {
      for (final e in have.nodes.entries)
        e.key: [
          (e.value['lat'] as num).toDouble(),
          (e.value['lon'] as num).toDouble(),
        ],
    };
    ways = have.ways.values.toList();
  } else if (sharedExtractFits(docs, lat, lon, fetchR)) {
    try {
      final v = jsonDecode(
        File('$docs/extract.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      nodePos = {
        for (final n in (v['nodes'] as List))
          ((n as Map)['id'] as num).toInt(): [
            (n['lat'] as num).toDouble(),
            (n['lon'] as num).toDouble(),
          ],
      };
      ways = v['ways'] as List;
    } catch (_) {
      nodePos = null;
      ways = null;
    }
  }

  if (nodePos != null && ways != null) {
    final stats = keptWayStats(
      nodePos,
      ways,
      pedestrian: isPedestrian,
      includePrivate: includePrivate,
      excludeMotorways: excludeMotorways,
    );
    return PreLoadEstimate(
      stats.segments,
      fromMap: true,
      caveat:
          'Counted from the map already on disk, split at real junctions - close, but '
          'not the engine\'s own count (dedup and other cleanup this figure does not '
          'replicate can still move it).',
    );
  }

  final guess = estimateSegmentsForRadius(fetchR);
  if (isPedestrian) {
    return PreLoadEstimate(
      guess * 3,
      fromMap: false,
      caveat:
          'A guess from typical street density, tripled for a walkable network - a '
          'historic core with many footways, paths and squares can hold far more than '
          'that.',
    );
  }
  return PreLoadEstimate(guess, fromMap: false);
}

/// P26: the same junction count for a region study — every street in the
/// region's box, read from its own cells, which are on disk by definition
/// (region studies are only offered on complete regions).
///
/// One cell at a time, never the whole region at once: the Paris region is
/// 30 cells and 1.3 million nodes, which decoded together would not fit a
/// phone. A way that crosses a cell edge is in both cells, so ways are
/// counted once by id; junction degree is summed over the whole region, as
/// [keptWayStats] sums it over one map. No lengths: the segment count needs
/// none, and skipping node positions is what keeps this small.
PreLoadEstimate estimateSegmentsForRegion({
  required String docs,
  required StudyBox box,
  required bool isPedestrian,
  required bool includePrivate,
}) {
  final degree = <int, int>{};
  final seenWays = <int>{};
  var rawEdges = 0;
  var cells = 0;
  for (final f in regionBoxCellFiles(docs, box)) {
    final Map<String, dynamic> v;
    try {
      v = jsonDecode(utf8.decode(gzip.decode(f.readAsBytesSync())))
          as Map<String, dynamic>;
    } catch (_) {
      continue;
    }
    cells++;
    for (final wRaw in (v['ways'] as List? ?? const [])) {
      final w = wRaw as Map<String, dynamic>;
      if (!seenWays.add((w['id'] as num).toInt())) continue;
      final tags = ((w['tags'] as Map?) ?? const {}).cast<String, dynamic>();
      if (!_keptWay(tags, pedestrian: isPedestrian, includePrivate: includePrivate)) {
        continue;
      }
      final ids = (w['nodes'] as List).map((e) => (e as num).toInt()).toList();
      for (var i = 0; i < ids.length - 1; i++) {
        degree[ids[i]] = (degree[ids[i]] ?? 0) + 1;
        degree[ids[i + 1]] = (degree[ids[i + 1]] ?? 0) + 1;
        rawEdges++;
      }
    }
  }
  final degree2 = degree.values.where((d) => d == 2).length;
  return PreLoadEstimate(
    rawEdges - degree2,
    fromMap: cells > 0,
    caveat: 'Counted from the region\'s own cells, split at real junctions - close, '
        'but not the engine\'s own count (dedup and other cleanup this figure '
        'does not replicate can still move it).',
  );
}

/// [estimateSegmentsForRegion]'s count, on a background isolate (it reads
/// every cell of the region). Top-level on purpose: an Isolate.run closure
/// made inside an async method can capture an unsendable frame (HANDOFF §4.3).
Future<int> regionSegmentsBg(String docs, StudyBox box, {bool pedestrian = true}) =>
    Isolate.run(() => estimateSegmentsForRegion(
            docs: docs, box: box, isPedestrian: pedestrian, includePrivate: false)
        .segments);
