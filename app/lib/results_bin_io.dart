// A raw, byte-preserving read/write of results.bin (P3's SSRB format,
// documented at write_results_bin in core/ss-ffi/src/lib.rs). Separate from
// models.dart's StudyResults.parseBin, which is for DISPLAY — it re-projects
// coordinates into local display metres and throws the original lon/lat
// away. This reader keeps every field exactly as the engine wrote it,
// including the raw lon/lat pairs and the raw per-radius bytes, because §2's
// add-radii and remove-radii carry a study's already-computed numbers
// forward untouched: nothing here may round, reproject, or recompute a
// single value — see lib/radii_merge.dart for why that is safe.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One segment's raw fields plus its per-radius rows, keyed by radius label
/// ("400", "n", ...). Each row is [NACH, NAIN, CH, TD, NC] — the order
/// results.bin stores them in, and the order write_results_bin computes
/// them in (NC/TD/NACH/NAIN may be NaN for a segment that never ran as an
/// origin under sampling; CH never is).
class RawSeg {
  final String id, name, highway;
  final double lengthM;
  final bool inStudy;
  final List<double> lonLat; // pairs: lon0, lat0, lon1, lat1, ...
  final Map<String, List<double>> byRadius;
  RawSeg(this.id, this.name, this.highway, this.lengthM, this.inStudy,
      this.lonLat, this.byRadius);
}

class RawResultsBin {
  final List<String> radii; // labels, in stored order
  final List<RawSeg> segments;
  final Map<String, dynamic> trailer;
  const RawResultsBin(this.radii, this.segments, this.trailer);
}

RawResultsBin readResultsBinRaw(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  var o = 0;
  int u8() {
    final v = d.getUint8(o);
    o += 1;
    return v;
  }

  int u16() {
    final v = d.getUint16(o, Endian.little);
    o += 2;
    return v;
  }

  int u32() {
    final v = d.getUint32(o, Endian.little);
    o += 4;
    return v;
  }

  double f64() {
    final v = d.getFloat64(o, Endian.little);
    o += 8;
    return v;
  }

  String str(int len) {
    final s = utf8.decode(Uint8List.sublistView(bytes, o, o + len));
    o += len;
    return s;
  }

  if (bytes.lengthInBytes < 16 || str(4) != 'SSRB' || u32() != 1) {
    throw const FormatException('results.bin: unknown format');
  }
  final nSeg = u32(), nRad = u32();
  if (nRad > 64 || nSeg > 50000000 || nSeg * (17 + nRad * 40) > bytes.lengthInBytes) {
    throw const FormatException('results.bin: damaged header');
  }
  final radii = [for (var r = 0; r < nRad; r++) str(u8())];
  final segs = <RawSeg>[];
  for (var i = 0; i < nSeg; i++) {
    final id = str(u16());
    final name = str(u16());
    final highway = str(u16());
    final lengthM = f64();
    final inStudy = u8() != 0;
    final nPts = u16();
    final lonLat = <double>[];
    for (var j = 0; j < nPts; j++) {
      lonLat.add(f64());
      lonLat.add(f64());
    }
    final byRadius = <String, List<double>>{};
    for (final r in radii) {
      byRadius[r] = [for (var k = 0; k < 5; k++) f64()];
    }
    segs.add(RawSeg(id, name, highway, lengthM, inStudy, lonLat, byRadius));
  }
  final trailer = jsonDecode(str(u32())) as Map<String, dynamic>;
  return RawResultsBin(radii, segs, trailer);
}

/// The engine's own sort: ascending, "n" (infinite / Rn) last. Matches
/// radius_label/the sort in stage_load.
double radiusValue(String label) => label == 'n' ? double.infinity : double.parse(label);

int compareRadiusLabels(String a, String b) => radiusValue(a).compareTo(radiusValue(b));

void writeResultsBinRaw(String path, RawResultsBin r) {
  final radii = [...r.radii]..sort(compareRadiusLabels);
  final out = BytesBuilder();
  void u8(int v) => out.addByte(v & 0xff);
  void u16(int v) {
    final b = ByteData(2)..setUint16(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  void u32(int v) {
    final b = ByteData(4)..setUint32(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  void f64(double v) {
    final b = ByteData(8)..setFloat64(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  void str16(String s) {
    final bytes = utf8.encode(s);
    u16(bytes.length);
    out.add(bytes);
  }

  out.add(utf8.encode('SSRB'));
  u32(1);
  u32(r.segments.length);
  u32(radii.length);
  for (final l in radii) {
    final b = utf8.encode(l);
    u8(b.length);
    out.add(b);
  }
  for (final sg in r.segments) {
    str16(sg.id);
    str16(sg.name);
    str16(sg.highway);
    f64(sg.lengthM);
    u8(sg.inStudy ? 1 : 0);
    u16(sg.lonLat.length ~/ 2);
    for (final v in sg.lonLat) {
      f64(v);
    }
    for (final l in radii) {
      final row = sg.byRadius[l];
      if (row == null) {
        throw StateError('segment ${sg.id} has no data for radius $l');
      }
      for (final v in row) {
        f64(v);
      }
    }
  }
  final tb = utf8.encode(jsonEncode(r.trailer));
  u32(tb.length);
  out.add(tb);

  final tmp = File('$path.tmp');
  tmp.writeAsBytesSync(out.toBytes());
  tmp.renameSync(path);
}

/// The header of an engine_out.json — everything except "segments" — read
/// without decoding the segments array, which is the expensive part (P17:
/// a metropolitan payload is hundreds of MB). write_payload_streaming always
/// writes the header keys first and "segments":[ last, so a bounded prefix
/// read finds it; only a very small or hand-written file falls back to a
/// full decode.
Map<String, dynamic> readEngineOutHeader(String path) {
  const marker = '"segments":[';
  final f = File(path).openSync();
  try {
    const chunk = 1 << 16; // generously more than any header
    final buf = BytesBuilder();
    var text = '';
    var idx = -1;
    while (idx < 0) {
      final part = f.readSync(chunk);
      if (part.isEmpty) break;
      buf.add(part);
      text = utf8.decode(buf.toBytes(), allowMalformed: true);
      idx = text.indexOf(marker);
    }
    if (idx < 0) {
      return jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    }
    var head = text.substring(0, idx).trimRight();
    if (head.endsWith(',')) head = head.substring(0, head.length - 1);
    return jsonDecode('$head}') as Map<String, dynamic>;
  } finally {
    f.closeSync();
  }
}
