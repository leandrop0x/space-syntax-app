// §2: adding or removing radii from a finished study without recomputing
// anything that does not need it.
//
// The engine's analyze.rs proves (merge_group's doc comment, and the
// add_radii_from_independent_sessions_matches_one_shot test in ss-ffi) that
// each radius's traversal tree is independent of every other: running a
// different, disjoint radius set in a fresh session and stacking its
// accumulator into a study's own is numerically identical to computing them
// together. This file does the same thing one level up, on already-finished
// studies: it unions two results.bin files' per-radius columns VERBATIM,
// never touching a single stored value. See docs/ux-round-2026-09-18.md §2.

import 'dart:convert';
import 'dart:io';

import 'results_bin_io.dart';

/// A study cannot be trusted to merge exactly — either it predates the
/// fingerprint (§2, older than this feature) or the network it would merge
/// with is provably different (a gate, a correction, or the base map
/// changed since). Either way the caller must fall back to Recompute all.
class RadiiMergeRefused implements Exception {
  final String reason;
  const RadiiMergeRefused(this.reason);
  @override
  String toString() => reason;
}

/// Union a study's stored radii with a freshly computed session over the
/// SAME network. [oldBin] is the study as it stands; [addedBin] is a
/// results.bin computed in a fresh session for the radii being added, and
/// only those (see lib/rerun.dart, which is also responsible for checking
/// the two graph_fp/origins_fp trailers match BEFORE calling this — this
/// function trusts that identity check already happened and only verifies
/// shape, as a second line of defence).
RawResultsBin unionRadii(RawResultsBin oldBin, RawResultsBin addedBin) {
  if (oldBin.segments.length != addedBin.segments.length) {
    throw RadiiMergeRefused(
        'the street network is different (${oldBin.segments.length} '
        'segments before, ${addedBin.segments.length} now)');
  }
  final overlap = oldBin.radii.toSet().intersection(addedBin.radii.toSet());
  if (overlap.isNotEmpty) {
    throw RadiiMergeRefused('radii already present: ${overlap.join(", ")}');
  }
  final segs = <RawSeg>[];
  for (var i = 0; i < oldBin.segments.length; i++) {
    final a = oldBin.segments[i], b = addedBin.segments[i];
    if (a.id != b.id) {
      throw RadiiMergeRefused(
          'the street network is different (segment order does not match '
          'at position $i)');
    }
    segs.add(RawSeg(a.id, a.name, a.highway, a.lengthM, a.inStudy, a.lonLat,
        {...a.byRadius, ...b.byRadius}));
  }
  return RawResultsBin([...oldBin.radii, ...addedBin.radii], segs, oldBin.trailer);
}

/// Drop radii from a study — no compute, just fewer columns.
RawResultsBin dropRadii(RawResultsBin bin, Set<String> remove) {
  final keep = bin.radii.where((r) => !remove.contains(r)).toList();
  if (keep.isEmpty) {
    throw const RadiiMergeRefused('a study must keep at least one radius');
  }
  final segs = [
    for (final s in bin.segments)
      RawSeg(s.id, s.name, s.highway, s.lengthM, s.inStudy, s.lonLat,
          {for (final r in keep) r: s.byRadius[r]!}),
  ];
  return RawResultsBin(keep, segs, bin.trailer);
}

/// NaN means "this segment never ran as an origin" (unrun under sampling);
/// the engine's own JSON writer serialises that as `null`, never a number
/// JSON cannot represent, and the app's reader already expects exactly that
/// (StudyResults.parse: only `num` values are stored, everything else stays
/// the Float64List's NaN fill). Keep the two representations in step here.
dynamic _jsonNum(double v) => v.isNaN ? null : v;

/// Write a merged/trimmed study back to disk: the binary sidecar (fast path)
/// and engine_out.json (canonical; buildStudySidecars' atlas/thumbnail
/// rebuild reads THIS file, never results.bin, so both must carry the same
/// radii or the atlas would silently ignore what was just added). [header]
/// is the OLD study's engine_out.json header (see readEngineOutHeader) —
/// everything about the study except which radii and what their values are.
void writeMergedStudy(
  String studyDir,
  RawResultsBin bin,
  Map<String, dynamic> header,
) {
  final radii = [...bin.radii]..sort(compareRadiusLabels);
  writeResultsBinRaw('$studyDir/results.bin', bin);

  final h = {...header};
  h['radii'] = radii;
  h.remove('segments');
  h.remove('partial');
  h.remove('radii_pending');
  h['graph_fp'] = bin.trailer['graph_fp'];
  h['origins_fp'] = bin.trailer['origins_fp'];

  final buf = StringBuffer('{');
  for (final e in h.entries) {
    buf
      ..write(jsonEncode(e.key))
      ..write(':')
      ..write(jsonEncode(e.value))
      ..write(',');
  }
  buf.write('"segments":[');
  for (var i = 0; i < bin.segments.length; i++) {
    if (i > 0) buf.write(',');
    final s = bin.segments[i];
    final props = <String, dynamic>{
      'segment_id': s.id,
      'name': s.name.isEmpty ? null : s.name,
      'highway': s.highway,
      'length_m': s.lengthM,
      'in_study_area': s.inStudy,
    };
    for (final r in radii) {
      final row = s.byRadius[r]!;
      props['NACH_R$r'] = _jsonNum(row[0]);
      props['NAIN_R$r'] = _jsonNum(row[1]);
      props['CH_R$r'] = _jsonNum(row[2]);
      props['TD_R$r'] = _jsonNum(row[3]);
      props['NC_R$r'] = _jsonNum(row[4]);
    }
    final coords = [
      for (var j = 0; j < s.lonLat.length; j += 2) [s.lonLat[j], s.lonLat[j + 1]]
    ];
    buf.write(jsonEncode({'props': props, 'coords': coords}));
  }
  buf.write(']}');

  final path = '$studyDir/engine_out.json';
  final tmp = File('$path.tmp');
  tmp.writeAsStringSync(buf.toString());
  tmp.renameSync(path);
}
