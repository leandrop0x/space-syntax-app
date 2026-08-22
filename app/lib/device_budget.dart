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

import 'package:flutter/services.dart';

const _channel = MethodChannel('dev.leandrop0x.foreground/device');

class DeviceBudget {
  /// bytes this app may still allocate before iOS kills it
  final int availableBytes;
  final int physicalBytes;
  final int processors;
  final bool lowPower;
  const DeviceBudget({
    required this.availableBytes,
    required this.physicalBytes,
    required this.processors,
    required this.lowPower,
  });

  static Future<DeviceBudget> read() async {
    if (!Platform.isIOS) {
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
int estimatePeakBytes(int segments, int radii, int threads) {
  final n = segments.toDouble();
  final t = threads.clamp(2, 8).toDouble();
  // per-thread accumulators: radii x segments x (nc, td, ch) doubles
  final acc = t * radii * n * 3 * 8;
  // per-thread shortest-path state: 2 states per segment, ~60 B each
  final sssp = t * 2 * n * 60;
  // the segment graph itself (geometry + connections)
  final graph = n * 400;
  // the result payload, and the Dart objects parsed out of it (~3x the JSON)
  final payload = n * 800 * (1 + 3);
  return (acc + sssp + graph + payload).round();
}

/// Rough wall-clock, from the measured reference: ~6 minutes for
/// 32,871 segments x 6 radii on an iPhone.
double estimateMinutes(int segments, int radii, int threads) {
  const refSegs = 32871.0, refRadii = 6.0, refMinutes = 6.0;
  final scale = (segments / refSegs) * (radii / refRadii);
  // traversal cost grows a little faster than linearly with network size
  return refMinutes * scale * (segments > refSegs ? 1.25 : 1.0);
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

  if (ratio >= 0.85) {
    return SizeEstimate(
      segments: segments,
      radii: radii,
      peakBytes: peak,
      availableBytes: avail,
      minutes: minutes,
      verdict: Verdict.tooBig,
      headline: 'High crash risk on this device',
      detail: '$size $needs, so iOS will probably stop the run before it '
          'finishes — likely more than once. Progress is saved as it goes and '
          'you can resume, so you may still get there; each attempt takes '
          'about ${minutes.round()} minutes. Fewer radii (dropping Rn helps '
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
      headline: 'Large study - about ${minutes.round()} minutes',
      detail: '$size $needs. Keep the app open and the screen on. Progress is '
          'saved along the way, so an interrupted run can be resumed.',
    );
  }
  return SizeEstimate(
    segments: segments,
    radii: radii,
    peakBytes: peak,
    availableBytes: avail,
    minutes: minutes,
    verdict: Verdict.ok,
    headline: 'About ${minutes < 1 ? "under a minute" : "${minutes.round()} minutes"}',
    detail: '$size, ${_mb(peak)} of about ${_mb(avail)} available.',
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
