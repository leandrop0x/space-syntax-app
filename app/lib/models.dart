// Parsed study results, projected to local display metres for the painter.
// Display projection is equirectangular at the pin latitude — DISPLAY ONLY:
// every analysis measurement happens in UTM inside the engine (spec §2).

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'atlas_data.dart'
    show
        measureHasNoValueClass,
        noValueClass,
        quantileClassCount,
        quantileClassOf,
        quantileRanges;
import 'mercator.dart' as merc;

/// Per-line properties of the cleaned network (engine `network_props`),
/// parallel to the preview line array. Used by the inspector.
class LineProps {
  final String? name;
  final String highway;
  final double lengthM;
  LineProps(this.name, this.highway, this.lengthM);
}

class GateMarker {
  final Offset pt; // local metres
  final double lat, lon;
  final bool applied;
  GateMarker(this.pt, this.lat, this.lon, this.applied);
}

/// One segment's measures, read out of the study's single columnar store.
///
/// This used to be a `Map<String, double>` per segment. Fifty-five entries —
/// five measures across eleven radii — cost roughly 2.6 KB of hash table and
/// boxed doubles EACH, so a metropolitan study spent gigabytes on maps whose
/// keys are identical for every segment. The values now live in one flat
/// Float64List for the whole study and this reads a row of it, which is about
/// six times smaller and creates no garbage. `values[key]` still works
/// everywhere it did (P5 item 6).
class SegValues {
  final Float64List _v;
  final Map<String, int> _cols;
  final int _base;
  const SegValues(this._v, this._cols, this._base);

  double? operator [](String key) {
    final c = _cols[key];
    if (c == null) return null;
    final x = _v[_base + c];
    return x.isNaN ? null : x;
  }

  bool containsKey(String key) => this[key] != null;
  Iterable<String> get keys => _cols.keys;

  /// Only for tests and exports — materialising this defeats the point.
  Map<String, double> asMap() {
    final out = <String, double>{};
    _cols.forEach((k, c) {
      final x = _v[_base + c];
      if (!x.isNaN) out[k] = x;
    });
    return out;
  }
}

class SegmentResult {
  final String id;
  final String? name;
  final String highway;
  final double lengthM;
  final bool inStudy;
  final List<Offset> pts; // local metres, y up handled by painter
  final SegValues values; // e.g. values["NACH_R1200"]
  /// v1.4b: optional unsigned grade (%) from Tobler 3D slope (0.0 when flat/disabled).
  final double slopePct;
  /// v1.4b: optional origin/destination attraction weight (1.0 when unweighted).
  final double weight;
  SegmentResult(
    this.id,
    this.name,
    this.highway,
    this.lengthM,
    this.inStudy,
    this.pts,
    this.values, {
    this.slopePct = 0.0,
    this.weight = 1.0,
  });
}

class StudyResults {
  final List<SegmentResult> segments;
  final List<String> radii; // labels: "400"..."n"
  final Map<String, dynamic> cleaning;
  final int inStudyCount;
  final Rect bounds; // of in-study segments, local metres
  final List<GateMarker> gates;
  final double pinLat, pinLon, pinMx, pinMy;

  /// Set when choice was estimated from a sample of origins rather than
  /// computed from all of them (P5 item 8): {fraction, origins_run, seed}.
  /// Null means every number here is exact. Nothing that displays or prints
  /// choice may omit this.
  final Map<String, dynamic>? choiceSampled;

  /// 'vehicular' (default) or 'pedestrian' — the study's own graph_variant
  /// (item 1), passed in by the caller from meta.json or the live
  /// StudyParams rather than re-derived here: the fast results.bin sidecar
  /// (the common path for a finished study) carries no variant of its own,
  /// so this field is never parsed from the payload, only supplied.
  final String graphVariant;
  bool get isPedestrian => graphVariant == 'pedestrian';

  StudyResults(this.segments, this.radii, this.cleaning, this.inStudyCount, this.bounds,
      this.gates, this.pinLat, this.pinLon, this.pinMx, this.pinMy,
      {this.choiceSampled, this.graphVariant = 'vehicular'});

  /// Human-readable note for screens and printed pages, or null when exact.
  String? get samplingNote {
    final cs = choiceSampled;
    if (cs == null) return null;
    final pct = ((cs['fraction'] as num?)?.toDouble() ?? 0) * 100;
    return 'Choice estimated from a ${pct.round()}% sample of origins outside '
        'the study area — unbiased, but carrying sampling error. Node count '
        'and total depth are exact where shown.';
  }

  /// Inverse of the display projection (display only — spec §2).
  (double, double) latLonFromLocal(Offset local) =>
      (merc.latFromMercY(pinMy + local.dy), merc.lonFromMercX(pinMx + local.dx));

  /// Absolute mercator coords of a local display point.
  Offset mercOf(Offset local) => Offset(pinMx + local.dx, pinMy + local.dy);

  /// lat/lon -> local display metres (inverse of latLonFromLocal).
  Offset mercLocal(double lat, double lon) =>
      Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy);

  static StudyResults parse(String engineJson, double pinLat, double pinLon,
      {String? graphVariant}) {
    final v = jsonDecode(engineJson) as Map<String, dynamic>;
    if (v['error'] != null) {
      throw Exception('engine: ${v['error']}');
    }
    final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
    final gates = <GateMarker>[];
    for (final g in (v['gates'] as List? ?? [])) {
      final lat = (g['lat'] as num).toDouble(), lon = (g['lon'] as num).toDouble();
      gates.add(GateMarker(
          Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy),
          lat, lon, g['applied'] == true));
    }
    final feats = v['segments'] as List;
    // Every segment carries the same measure keys, so they are named once and
    // the numbers go into a single flat store (P5 item 6).
    final cols = <String, int>{};
    if (feats.isNotEmpty) {
      final p0 = (feats.first as Map<String, dynamic>)['props'] as Map<String, dynamic>;
      for (final k in p0.keys) {
        if (k.startsWith('NACH_') || k.startsWith('NAIN_') ||
            k.startsWith('CH_') || k.startsWith('TD_') || k.startsWith('NC_')) {
          cols[k] = cols.length;
        }
      }
    }
    final store = Float64List(feats.length * cols.length)
      ..fillRange(0, feats.length * cols.length, double.nan);
    final segs = <SegmentResult>[];
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (var si = 0; si < feats.length; si++) {
      final m = feats[si] as Map<String, dynamic>;
      final props = m['props'] as Map<String, dynamic>;
      final pts = <Offset>[];
      for (final c in (m['coords'] as List)) {
        final lon = (c[0] as num).toDouble(), lat = (c[1] as num).toDouble();
        pts.add(Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy));
      }
      final base = si * cols.length;
      cols.forEach((k, c) {
        final val = props[k];
        if (val is num) store[base + c] = val.toDouble();
      });
      final values = SegValues(store, cols, base);
      final inStudy = props['in_study_area'] == true;
      if (inStudy) {
        for (final p in pts) {
          minX = math.min(minX, p.dx);
          minY = math.min(minY, p.dy);
          maxX = math.max(maxX, p.dx);
          maxY = math.max(maxY, p.dy);
        }
      }
      segs.add(SegmentResult(
        props['segment_id'] as String,
        props['name'] as String?,
        (props['highway'] ?? '') as String,
        (props['length_m'] as num).toDouble(),
        inStudy,
        pts,
        values,
        slopePct: (props['slope_pct'] as num?)?.toDouble() ?? 0.0,
        weight: (props['weight'] as num?)?.toDouble() ?? 1.0,
      ));
    }
    return StudyResults(
      segs,
      (v['radii'] as List).cast<String>(),
      (v['cleaning'] as Map<String, dynamic>?) ?? {},
      (v['counts']?['in_study'] ?? 0) as int,
      minX.isFinite ? Rect.fromLTRB(minX, minY, maxX, maxY) : Rect.zero,
      gates,
      pinLat,
      pinLon,
      pinMx,
      pinMy,
      choiceSampled: v['choice_sampled'] as Map<String, dynamic>?,
      // The caller's own record (meta.json, or the live StudyParams) wins
      // when supplied; the payload's own "variant" key (present in the full
      // JSON, though not in the results.bin trailer) is the fallback.
      graphVariant: graphVariant ?? (v['variant'] as String?) ?? 'vehicular',
    );
  }

  /// results.bin (P3): the same study, read as flat binary in about a
  /// second instead of a metropolitan JSON decode's tens of seconds and
  /// multi-GB transient. Written by the engine beside engine_out.json;
  /// format documented at write_results_bin in ss-ffi. Field-for-field
  /// equivalence with [parse] is covered by the results_bin test.
  static StudyResults parseBin(Uint8List bytes, double pinLat, double pinLon,
      {String? graphVariant}) {
    final d = ByteData.sublistView(bytes);
    var o = 0;
    int u8() => d.getUint8(o++);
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
      throw Exception('results.bin: unknown format');
    }
    final nSeg = u32(), nRad = u32();
    if (nRad > 64 || nSeg > 50000000 || nSeg * (17 + nRad * 40) > bytes.lengthInBytes) {
      throw Exception('results.bin: damaged header');
    }
    final radii = [for (var r = 0; r < nRad; r++) str(u8())];
    const measures = ['NACH', 'NAIN', 'CH', 'TD', 'NC'];

    final cols = <String, int>{};
    for (final r in radii) {
      for (final m in measures) {
        cols['${m}_R$r'] = cols.length;
      }
    }
    final store = Float64List(nSeg * cols.length);

    final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
    final segs = <SegmentResult>[];
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    var inCount = 0;
    for (var i = 0; i < nSeg; i++) {
      final id = str(u16());
      final name = str(u16());
      final highway = str(u16());
      final lengthM = f64();
      final inStudy = u8() != 0;
      final nPts = u16();
      final pts = <Offset>[];
      for (var j = 0; j < nPts; j++) {
        final lon = f64(), lat = f64();
        final p = Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy);
        pts.add(p);
        if (inStudy) {
          minX = math.min(minX, p.dx);
          minY = math.min(minY, p.dy);
          maxX = math.max(maxX, p.dx);
          maxY = math.max(maxY, p.dy);
        }
      }
      if (inStudy) inCount++;
      final base = i * cols.length;
      // written in the same order the columns are indexed
      for (var c = 0; c < cols.length; c++) {
        store[base + c] = f64();
      }
      final values = SegValues(store, cols, base);
      segs.add(SegmentResult(
          id, name.isEmpty ? null : name, highway, lengthM, inStudy, pts, values));
    }
    final trailer = jsonDecode(str(u32())) as Map<String, dynamic>;
    final gates = <GateMarker>[];
    for (final g in (trailer['gates'] as List? ?? [])) {
      final lat = (g['lat'] as num).toDouble(), lon = (g['lon'] as num).toDouble();
      gates.add(GateMarker(
          Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy),
          lat, lon, g['applied'] == true));
    }
    return StudyResults(
      segs,
      radii,
      (trailer['cleaning'] as Map<String, dynamic>?) ?? {},
      inCount,
      minX.isFinite ? Rect.fromLTRB(minX, minY, maxX, maxY) : Rect.zero,
      gates,
      pinLat,
      pinLon,
      pinMx,
      pinMy,
      choiceSampled: trailer['choice_sampled'] as Map<String, dynamic>?,
      // results.bin's trailer carries no variant of its own (only the
      // config-parsing part of ss-ffi's lib.rs was in scope this step, and
      // extending the trailer format was not that) — the caller's own
      // record is the only source here.
      graphVariant: graphVariant ?? 'vehicular',
    );
  }

  /// Number of colour classes, matching the atlas so a printed page and the
  /// screen never disagree about what a colour means.
  static const classCount = quantileClassCount;

  /// Quantile class for a segment under measure+radius, among in-study segs —
  /// the atlas's own rule ([quantileClassOf]).
  List<int> quantileClasses(String key) {
    final raw = <double>[];
    for (final s in segments) {
      if (s.inStudy && s.values[key] != null) raw.add(s.values[key]!);
    }
    final vals = List<double>.of(Float32List.fromList(raw))..sort();
    final f32 = Float32List(1);
    double asF32(double v) {
      f32[0] = v;
      return f32[0];
    }

    final greyNoValue = measureHasNoValueClass(key);
    return [
      for (final s in segments)
        s.values[key] == null && greyNoValue
            ? noValueClass
            : (vals.isEmpty ? 0 : quantileClassOf(vals, asF32(s.values[key] ?? 0))),
    ];
  }

  /// In-study segments drawn as "no value" under [key] (NAIN only; else 0).
  int noValueCount(String key) {
    if (!measureHasNoValueClass(key)) return 0;
    var n = 0;
    for (final s in segments) {
      if (s.inStudy && s.values[key] == null) n++;
    }
    return n;
  }

  /// The legend's value range per class — [AtlasData.classRanges], computed
  /// by the same function over the same values (P25).
  ///
  /// The atlas stores values in single precision (its Float32List); this
  /// study holds them in double. Rounding through single precision first makes
  /// the two print the same digits — single precision holds whole numbers
  /// exactly only up to 2^24 (about 16.7 million), which a total depth at a
  /// large radius passes — so the screen legend and a printed page are equal
  /// value for value, not merely close.
  List<({double lo, double hi, int count})> classRanges(String key) {
    final vals = <double>[];
    for (final s in segments) {
      final v = s.values[key];
      if (s.inStudy && v != null) vals.add(v);
    }
    return quantileRanges(List<double>.of(Float32List.fromList(vals))..sort());
  }

  /// Percentile (0..100) of a segment's value among in-study segments.
  double percentile(SegmentResult seg, String key) {
    final vals = <double>[];
    for (final s in segments) {
      if (s.inStudy && s.values[key] != null) vals.add(s.values[key]!);
    }
    if (vals.isEmpty || seg.values[key] == null) return 0;
    vals.sort();
    final v = seg.values[key]!;
    var below = 0;
    for (final x in vals) {
      if (x <= v) below++;
    }
    return 100.0 * below / vals.length;
  }
}
