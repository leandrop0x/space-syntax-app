// Compact study geometry for the atlas.
//
// Why this exists: the atlas runs in its own isolate, which means its own heap,
// and it was loading the study through the same StudyResults path the results
// screen uses. Measured on a 33,000-segment study that costs 345 MB — a 56 MB
// string, 112 MB of decoded JSON, and 177 MB of objects — while the main
// isolate is still holding an identical copy for the map on screen. Two copies
// plus the PDF buffer is what iOS was killing the app for.
//
// Almost none of that weight is geometry: 33,000 segments carry only 126,000
// vertices between them. It is per-object overhead, and above all a 30-entry
// value map per segment (five measures x six radii) when the atlas draws just
// two of those measures.
//
// So this holds the same information in flat typed arrays, keeps only the
// measures that get drawn, and decodes UTF-8 straight to objects without
// materialising the string. The result is a few megabytes instead of hundreds.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'mercator.dart' as merc;

/// The measures the atlas prints. All five since 2026-08-28 (owner request):
/// the raw CH/TD/NC pages show the whole fetched network, buffer included,
/// so the computation already paid for reaches the printed page too.
const atlasMeasures = ['NACH', 'NAIN', 'CH', 'TD', 'NC'];

class AtlasData {
  /// All vertices, concatenated, in local display metres relative to the pin.
  final Float32List xs, ys;

  /// Slice of [xs]/[ys] belonging to each segment.
  final Int32List start, count;

  /// 1 when the segment is inside the study radius and carries values.
  final Uint8List inStudy;

  /// Values, indexed `seg * keys.length + keyIndex`. NaN where absent.
  final Float32List values;
  final List<String> keys; // e.g. NACH_R400 ... NAIN_Rn
  final List<String> radii;

  final Rect bounds; // of in-study segments, local metres
  final double pinLat, pinLon, pinMx, pinMy;
  final int inStudyCount;
  final Map<String, dynamic> cleaning;

  /// Set when choice was estimated from a sample of origins (P5 item 8), so
  /// the printed pages can say so. Null means every number is exact.
  final Map<String, dynamic>? choiceSampled;

  AtlasData({
    required this.xs,
    required this.ys,
    required this.start,
    required this.count,
    required this.inStudy,
    required this.values,
    required this.keys,
    required this.radii,
    required this.bounds,
    required this.pinLat,
    required this.pinLon,
    required this.pinMx,
    required this.pinMy,
    required this.inStudyCount,
    required this.cleaning,
    this.choiceSampled,
  });

  int get segmentCount => start.length;

  /// lat/lon -> local display metres, matching StudyResults.mercLocal so the
  /// atlas and the on-screen map agree.
  Offset mercLocal(double lat, double lon) =>
      Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy);

  /// Magic + version for the sidecar. Any mismatch means "rebuild from JSON"
  /// rather than "fail": the sidecar is a cache, never the source of truth.
  /// v3: 4-byte padded sections + explicit little-endian headers so Float32/
  /// Int32 sublistViews never fail on non-multiple-of-4 lengths.
  static const _magic = 0x41544C33; // 'ATL3'

  static int _pad4(int len) => (4 - (len & 3)) & 3;

  /// Prefer the compact sidecar; fall back to the study payload.
  ///
  /// This matters more than it looks. Parsing the payload costs a transient
  /// 180 MB on a 33,000-segment study, in an isolate that runs while the main
  /// one still holds the same study for the map on screen — which is what got
  /// the app killed mid-export. Reading the sidecar costs about four.
  static AtlasData loadFor(String studyDir, double pinLat, double pinLon) {
    final bin = File('$studyDir/atlas.bin');
    if (bin.existsSync()) {
      try {
        return _fromBinary(bin.readAsBytesSync(), pinLat, pinLon);
      } catch (_) {
        // stale or truncated sidecar: fall through and rebuild
      }
    }
    return load('$studyDir/engine_out.json', pinLat, pinLon);
  }

  /// Write the sidecar beside the study.
  void writeBinary(String studyDir) {
    final b = BytesBuilder(copy: false);
    final head = ByteData(24);
    head.setUint32(0, _magic, Endian.little);
    head.setUint32(4, segmentCount, Endian.little);
    head.setUint32(8, xs.length, Endian.little);
    head.setUint32(12, keys.length, Endian.little);
    head.setUint32(16, inStudyCount, Endian.little);
    head.setUint32(20, 0, Endian.little); // reserved
    b.add(head.buffer.asUint8List());

    void strAligned(String s) {
      final bytes = utf8.encode(s);
      final n = ByteData(4)..setUint32(0, bytes.length, Endian.little);
      b.add(n.buffer.asUint8List());
      b.add(bytes);
      final pad = _pad4(bytes.length);
      if (pad > 0) b.add(Uint8List(pad));
    }

    strAligned(jsonEncode({
      'radii': radii,
      'keys': keys,
      'cleaning': cleaning,
      if (choiceSampled != null) 'choice_sampled': choiceSampled,
    }));
    b.add(xs.buffer.asUint8List(xs.offsetInBytes, xs.lengthInBytes));
    b.add(ys.buffer.asUint8List(ys.offsetInBytes, ys.lengthInBytes));
    b.add(start.buffer.asUint8List(start.offsetInBytes, start.lengthInBytes));
    b.add(count.buffer.asUint8List(count.offsetInBytes, count.lengthInBytes));
    b.add(inStudy);
    final inPad = _pad4(inStudy.length);
    if (inPad > 0) b.add(Uint8List(inPad));
    b.add(values.buffer.asUint8List(values.offsetInBytes, values.lengthInBytes));

    // write beside, then rename: a half-written sidecar must never be read
    final tmp = File('$studyDir/atlas.bin.tmp');
    tmp.writeAsBytesSync(b.takeBytes());
    tmp.renameSync('$studyDir/atlas.bin');
  }

  static AtlasData _fromBinary(Uint8List bytes, double pinLat, double pinLon) {
    if (bytes.lengthInBytes < 28) {
      throw const FormatException('truncated atlas sidecar');
    }
    final d = ByteData.sublistView(bytes);
    if (d.getUint32(0, Endian.little) != _magic) {
      throw const FormatException('not an atlas sidecar');
    }
    final n = d.getUint32(4, Endian.little), verts = d.getUint32(8, Endian.little);
    final nk = d.getUint32(12, Endian.little), inCount = d.getUint32(16, Endian.little);
    var o = 24;
    final metaLen = d.getUint32(o, Endian.little);
    o += 4;
    final meta = jsonDecode(utf8.decode(bytes.sublist(o, o + metaLen)))
        as Map<String, dynamic>;
    o += metaLen + _pad4(metaLen);

    Float32List f32(int len) {
      final v = Float32List.sublistView(bytes, o, o + len * 4);
      o += len * 4;
      return v;
    }

    Int32List i32(int len) {
      final v = Int32List.sublistView(bytes, o, o + len * 4);
      o += len * 4;
      return v;
    }

    final xs = f32(verts), ys = f32(verts);
    final start = i32(n), count = i32(n);
    final inStudy = Uint8List.sublistView(bytes, o, o + n);
    o += n + _pad4(n);
    final values = f32(n * nk);

    final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < n; i++) {
      if (inStudy[i] == 0) continue;
      for (var j = start[i]; j < start[i] + count[i]; j++) {
        if (xs[j] < minX) minX = xs[j];
        if (xs[j] > maxX) maxX = xs[j];
        if (ys[j] < minY) minY = ys[j];
        if (ys[j] > maxY) maxY = ys[j];
      }
    }
    return AtlasData(
      xs: xs,
      ys: ys,
      start: start,
      count: count,
      inStudy: inStudy,
      values: values,
      keys: (meta['keys'] as List).cast<String>(),
      radii: (meta['radii'] as List).cast<String>(),
      bounds: minX.isFinite ? Rect.fromLTRB(minX, minY, maxX, maxY) : Rect.zero,
      pinLat: pinLat,
      pinLon: pinLon,
      pinMx: pinMx,
      pinMy: pinMy,
      inStudyCount: inCount,
      cleaning: (meta['cleaning'] as Map<String, dynamic>?) ?? const {},
      choiceSampled: meta['choice_sampled'] as Map<String, dynamic>?,
    );
  }

  static AtlasData load(String path, double pinLat, double pinLon) {
    // Decode bytes straight to objects: fusing the two decoders skips building
    // a 56 MB UTF-16 string for a 28 MB file.
    final v = utf8.decoder
        .fuse(json.decoder)
        .convert(File(path).readAsBytesSync()) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');

    final radii = (v['radii'] as List).cast<String>();
    final keys = <String>[
      for (final m in atlasMeasures)
        for (final r in radii) '${m}_R$r',
    ];
    final segsIn = v['segments'] as List;
    final n = segsIn.length;

    final start = Int32List(n);
    final count = Int32List(n);
    final inStudy = Uint8List(n);
    final values = Float32List(n * keys.length)..fillRange(0, n * keys.length, double.nan);

    // one pass to size the vertex arrays, so they are allocated exactly once
    var total = 0;
    for (final f in segsIn) {
      total += ((f as Map<String, dynamic>)['coords'] as List).length;
    }
    final xs = Float32List(total), ys = Float32List(total);

    final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    var w = 0, inCount = 0;

    for (var i = 0; i < n; i++) {
      final m = segsIn[i] as Map<String, dynamic>;
      final props = m['props'] as Map<String, dynamic>;
      final coords = m['coords'] as List;
      start[i] = w;
      count[i] = coords.length;
      final within = props['in_study_area'] == true;
      inStudy[i] = within ? 1 : 0;
      if (within) inCount++;
      for (final c in coords) {
        final x = merc.mercX((c[0] as num).toDouble()) - pinMx;
        final y = merc.mercY((c[1] as num).toDouble()) - pinMy;
        xs[w] = x;
        ys[w] = y;
        if (within) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
        w++;
      }
      for (var k = 0; k < keys.length; k++) {
        final val = props[keys[k]];
        if (val is num) values[i * keys.length + k] = val.toDouble();
      }
    }

    return AtlasData(
      xs: xs,
      ys: ys,
      start: start,
      count: count,
      inStudy: inStudy,
      values: values,
      keys: keys,
      radii: radii,
      bounds: minX.isFinite
          ? Rect.fromLTRB(minX, minY, maxX, maxY)
          : Rect.zero,
      pinLat: pinLat,
      pinLon: pinLon,
      pinMx: pinMx,
      pinMy: pinMy,
      inStudyCount: (v['counts']?['in_study'] as num?)?.toInt() ?? inCount,
      cleaning: (v['cleaning'] as Map<String, dynamic>?) ?? const {},
      choiceSampled: v['choice_sampled'] as Map<String, dynamic>?,
    );
  }

  /// Number of colour classes: [quantileClassCount].
  static const classCount = quantileClassCount;

  /// The value range each class actually covers, taken from the segments that
  /// landed in it — not from the quantile positions.
  ///
  /// This matters on real data. Dead ends and unreachable streets have a choice
  /// value of exactly zero, and there are usually many of them, so several
  /// positional breaks land on 0 and a legend built from them prints
  /// "0.000 - 0.000" for classes that hold nothing. Reading the ranges back off
  /// the classification cannot lie about what a colour means.
  ///
  /// Returns one record per class, lowest first; `count` is 0 for a class no
  /// segment reached, which the legend then omits.
  List<({double lo, double hi, int count})> classRanges(String key) =>
      quantileRanges(_inStudyValues(key));

  /// This key's in-study values, sorted, at the precision the atlas stores.
  List<double> _inStudyValues(String key) {
    final k = keys.indexOf(key);
    final vals = <double>[];
    if (k < 0) return vals;
    for (var i = 0; i < segmentCount; i++) {
      if (inStudy[i] == 0) continue;
      final v = values[i * keys.length + k];
      if (!v.isNaN) vals.add(v);
    }
    return vals..sort();
  }

  /// Quantile class per segment for one key, over in-study segments.
  /// Equal count per class — the convention the field reports in.
  ///
  /// A segment with no NAIN value (it reaches nothing at this radius) gets
  /// [noValueClass], drawn in neutral grey, rather than the lowest class: it
  /// is not the least integrated street, it has no value (round 43).
  Uint8List quantileClasses(String key) {
    final k = keys.indexOf(key);
    final out = Uint8List(segmentCount);
    if (k < 0) return out;
    final vals = _inStudyValues(key);
    final greyNoValue = measureHasNoValueClass(key);
    for (var i = 0; i < segmentCount; i++) {
      final v = values[i * keys.length + k];
      if (v.isNaN && greyNoValue) {
        out[i] = noValueClass;
      } else if (vals.isNotEmpty) {
        out[i] = quantileClassOf(vals, v.isNaN ? 0.0 : v);
      }
    }
    return out;
  }

  /// In-study segments with no value for [key] and drawn as "no value"
  /// (NAIN only); 0 for every other measure.
  int noValueCount(String key) {
    final k = keys.indexOf(key);
    if (k < 0 || !measureHasNoValueClass(key)) return 0;
    var n = 0;
    for (var i = 0; i < segmentCount; i++) {
      if (inStudy[i] != 0 && values[i * keys.length + k].isNaN) n++;
    }
    return n;
  }

}

/// The "class" of a street that has no value for the measure (NAIN where the
/// street reaches nothing at that radius — the owner's ruling, round 41). It is
/// not one of the seven quantile classes: the screen, the atlas and the
/// picture export draw it in [noValueHex] and say so in the legend.
const noValueClass = 255;
const noValueHex = 0xFF8C8C8C;

/// Only NAIN has "no value"; for every other measure a missing value keeps
/// the colour it has always had.
bool measureHasNoValueClass(String key) => key.startsWith('NAIN');

// ---- the one quantile rule: the atlas, the picture export and the screen ----
//
// The printed atlas, the picture export and the results screen each colour a
// study and each print (or now show) a legend. They all classify through these
// two functions, so a colour cannot mean one range on screen and another on a
// printed page (review round 2026-09-24, P25).

/// Seven equal-count classes, following the spectrum convention the space
/// syntax literature prints in (violet lowest through red highest).
const quantileClassCount = 7;

/// The class of [v] among [sorted] (the in-study values, ascending): its rank
/// — how many values are <= it — scaled to [quantileClassCount] classes.
/// Equal count per class, the convention the field reports in.
int quantileClassOf(List<double> sorted, double v) {
  if (sorted.isEmpty || v <= sorted.first) return 0;
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] <= v) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return math.min(
      quantileClassCount - 1, (lo * quantileClassCount) ~/ (sorted.length + 1));
}

/// The value range each class actually covers, from the values that landed in
/// it — see [AtlasData.classRanges] for why not from the cut positions.
/// [sorted] is the in-study values, ascending. One record per class, lowest
/// first; a class nothing reached is (0, 0, count 0).
List<({double lo, double hi, int count})> quantileRanges(List<double> sorted) {
  final lo = List<double>.filled(quantileClassCount, double.infinity);
  final hi = List<double>.filled(quantileClassCount, -double.infinity);
  final n = List<int>.filled(quantileClassCount, 0);
  for (final v in sorted) {
    final c = quantileClassOf(sorted, v);
    if (v < lo[c]) lo[c] = v;
    if (v > hi[c]) hi[c] = v;
    n[c]++;
  }
  return [
    for (var c = 0; c < quantileClassCount; c++)
      (lo: n[c] == 0 ? 0.0 : lo[c], hi: n[c] == 0 ? 0.0 : hi[c], count: n[c]),
  ];
}
