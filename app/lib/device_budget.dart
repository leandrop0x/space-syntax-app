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

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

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
    // macOS and Android report a real budget too now — without it the Mac was
    // warning against a phantom 1.2 GB fallback on a 16 GB machine.
    if (!Platform.isIOS && !Platform.isMacOS && !Platform.isAndroid) {
      return const DeviceBudget(
          availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false);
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
          availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false);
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

String _k(int n) => n >= 1000
    ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k'
    : '$n';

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
double estimateMinutes(int segments, int radii, int threads) {
  const refSegs = 32871.0, refRadii = 6.0, refMinutes = 6.0;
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
  final binSidecar = segments * 150 * radii ~/ 11; // results.bin scales with radii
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
}) {
  final peak = estimatePeakBytes(segments, radii, budget.processors);
  final minutes = estimateMinutes(segments, radii, budget.processors);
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
      detail: '$size $needs, so '
          '${Platform.isMacOS ? 'the system will be under heavy memory pressure and may stop the run' : 'iOS will probably stop the run'} '
          'before it finishes — likely more than once. Progress is saved as '
          'it goes and you can resume, so you may still get there; each '
          'attempt takes roughly ${minutes.round()} minutes — a planning '
          'figure from the map\'s size, not a measurement, and it can be well '
          'off for a network this shape. Fewer radii (dropping Rn helps '
          'most) or a smaller largest radius would make it comfortable.',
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
      detail: '$size $needs. That time is a planning figure from the map\'s '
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
    detail: '$size, ${_mb(peak)} of about ${_mb(avail)} available. A planning '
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
