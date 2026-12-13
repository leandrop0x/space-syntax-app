// A frame as a picture, laid out as a page of the atlas (P14, §4).
//
// "Export individual jpegs - similar formatting and legend to the pdfs but
// showing specifically a certain area we zoom into." One sheet layout, two
// painters: the atlas keeps its PDF painter, and this draws the same page
// with dart:ui so it can be rasterised. They must agree — same class
// breaks, colours, legend text, titles and furniture positions — so the
// geometry here is the atlas's own, in PDF points on an A4-landscape page,
// scaled to whatever pixel width is asked for; and every word and number
// comes from the atlas's shared functions (atlas_pdf.dart). test/sheet_test.dart
// holds the two together.

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

import 'atlas_data.dart';
import 'atlas_pdf.dart'
    show
        atlasAttribution,
        atlasDimmedHex,
        atlasLegendHex,
        atlasLegendRows,
        atlasLegendTitle,
        atlasMapNoteFor,
        atlasCurveSplitNote,
        atlasMotorwayNote,
        atlasNainNote,
        atlasMapTitle,
        atlasPointsPerGroundMetre,
        atlasRampHex,
        atlasSampledNote,
        atlasSubject;
import 'frames.dart';
import 'mercator.dart' as merc;
import 'study_store.dart' show fileSafe;
import 'tiles.dart';

/// The atlas page: A4 landscape, in PDF points.
const sheetPageW = 842.0, sheetPageH = 595.0;

/// Pixel widths offered on export.
const sheetWidths = [2048, 3000, 4096];

enum SheetFormat { jpeg, png }

/// Everything one sheet shows.
class SheetSpec {
  final StudyFrame frame;
  final String? studyName;
  final double pinLat, pinLon;
  final double? studyM;

  /// P26: a region study's faded band (its largest radius); null for a pin
  /// study, whose footer wording is unchanged.
  final double? regionBandM;

  /// P31: the study's NAIN formula, named when the frame shows NAIN.
  final String nainFormula;

  /// P33: the study left motorways, expressways and tollways out
  final bool motorwaysOut;
  final bool splitCurvedRoads;
  final bool isPedestrian;
  final double satOpacity;
  final String date; // yyyy-mm-dd HH:MM TZ (or yyyy-mm-dd)
  final String? analystName;
  final String? osmDate; // the OpenStreetMap snapshot, when known
  final String appVersion; // "1.0.0 (38)"
  final int? engineBuild; // the engine whose numbers these are
  const SheetSpec({
    required this.frame,
    required this.studyName,
    required this.pinLat,
    required this.pinLon,
    required this.studyM,
    this.regionBandM,
    this.nainFormula = '(NC+2)^1.2/TD',
    this.motorwaysOut = false,
    this.splitCurvedRoads = false,
    this.isPedestrian = false,
    required this.satOpacity,
    required this.date,
    this.analystName,
    this.osmDate,
    this.appVersion = '',
    this.engineBuild,
  });

  String get key => '${frame.measure}_R${frame.radius}';
  String get title => atlasMapTitle(frame.measure, frame.radius);

  /// The atlas's subject line, with the frame named after it.
  String get subject => '${atlasSubject(studyName, pinLat, pinLon)}  —  ${frame.name}';

  String footer(Map<String, dynamic>? choiceSampled) {
    final size = '${_distance(frame.widthM)} x ${_distance(frame.heightM)}';
    final osm = osmDate == null ? '' : ' OpenStreetMap data of $osmDate.';
    return '${atlasSampledNote(choiceSampled)}Frame "${frame.name}": $size around '
        '${frame.lat.toStringAsFixed(5)}, ${frame.lon.toStringAsFixed(5)}. '
        '${atlasMapNoteFor(regionBandM: regionBandM)}'
        '${atlasNainNote(frame.measure, nainFormula: nainFormula)}'
        '${atlasMotorwayNote(motorwaysOut)}'
        '${atlasCurveSplitNote(splitCurvedRoads, isPedestrian: isPedestrian)}'
        '${atlasAttribution(date, analystName: analystName)}$osm';
  }

  String get pageLabel => [
        if (appVersion.isNotEmpty) 'SpaceSyntaxApp $appVersion',
        if (engineBuild != null) 'engine numbers of build $engineBuild',
      ].join(' - ');

  /// `<study>_<frame>_<measure>_R<radius>_<width>px.jpg`
  String fileName(int widthPx, SheetFormat format) {
    final parts = [
      if ((studyName ?? '').isNotEmpty) fileSafe(studyName!),
      fileSafe(frame.name),
      frame.measure,
      'R${frame.radius}',
      '${widthPx}px',
    ].where((p) => p.isNotEmpty);
    return '${parts.join('_')}.${format == SheetFormat.png ? 'png' : 'jpg'}';
  }
}

String _distance(double m) =>
    m >= 1000 ? '${(m / 1000).toStringAsFixed(m >= 10000 ? 0 : 1)} km' : '${m.round()} m';

/// One satellite tile for a sheet.
class SheetTile {
  final ui.Image image;
  final double mx0, myTop, size; // Web Mercator metres
  const SheetTile(this.image, this.mx0, this.myTop, this.size);
}

/// Where things go on the page, in points, once the header and footer have
/// been measured — the atlas's margins and gaps exactly.
class _Layout {
  final TextPainter title, subject, footer, pageLabel;
  final Rect map;
  _Layout(this.title, this.subject, this.footer, this.pageLabel, this.map);
}

const _grey700 = Color(0xFF616161);
const _grey400 = Color(0xFFBDBDBD);
const _grey300 = Color(0xFFE0E0E0);
const _grey500 = Color(0xFF9E9E9E);
const _ground = Color(0xFF0E1116);

TextPainter _text(String s, double size,
    {Color color = const Color(0xFF000000), bool bold = false, double? maxWidth}) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        fontFamily: 'IBMPlexSans',
        height: 1.15,
      ),
    ),
    textDirection: TextDirection.ltr,
  );
  tp.layout(maxWidth: maxWidth ?? double.infinity);
  return tp;
}

_Layout _layout(SheetSpec spec, Map<String, dynamic>? choiceSampled) {
  // the atlas map page: margins 24 / 20 / 24 / 14, a 5 pt gap under the
  // title row, 4 pt above the footer
  const left = 24.0, top = 20.0, right = sheetPageW - 24.0, bottom = sheetPageH - 14.0;
  final title = _text(spec.title, 17, bold: true);
  final subject = _text(spec.subject, 9.5, color: _grey700,
      maxWidth: right - left - title.width - 10);
  final pageLabel = _text(spec.pageLabel, 7, color: _grey700);
  final footer = _text(spec.footer(choiceSampled), 7,
      color: _grey700, maxWidth: right - left - 12 - pageLabel.width);
  final headH = math.max(title.height, subject.height);
  final mapTop = top + headH + 5;
  final mapBottom = bottom - footer.height - 4;
  return _Layout(title, subject, footer, pageLabel,
      Rect.fromLTRB(left, mapTop, right, mapBottom));
}

/// Which segments are drawn in their class colour: all of the study area,
/// or, with the frame's foreground filter on, only the streets clearing it
/// (at every radius, or at this one) — as the atlas's foreground pages do.
Uint8List? _survivors(AtlasData d, StudyFrame f) {
  final t = f.threshold;
  if (t == null) return null;
  final keys = f.persistent
      ? [for (final r in d.radii) d.keys.indexOf('${f.measure}_R$r')]
      : [d.keys.indexOf('${f.measure}_R${f.radius}')];
  final out = Uint8List(d.segmentCount);
  for (var i = 0; i < d.segmentCount; i++) {
    if (d.inStudy[i] == 0) continue;
    var ok = true;
    for (final k in keys) {
      if (k < 0) {
        ok = false;
        break;
      }
      final v = d.values[i * d.keys.length + k];
      if (v.isNaN || v < t) {
        ok = false;
        break;
      }
    }
    if (ok) out[i] = 1;
  }
  return out;
}

/// Paint one sheet onto [canvas], [pixelSize] wide (the page's aspect).
/// [names], parallel to the segments, draws street labels when the frame
/// has them on.
void paintSheet(ui.Canvas canvas, Size pixelSize, SheetSpec spec, AtlasData d,
    List<SheetTile> tiles, {List<String?>? names}) {
  final s = pixelSize.width / sheetPageW;
  canvas.save();
  canvas.scale(s);
  // the atlas's explicit white page
  canvas.drawRect(const Rect.fromLTWH(0, 0, sheetPageW, sheetPageH),
      Paint()..color = const Color(0xFFFFFFFF));
  final lay = _layout(spec, d.choiceSampled);
  // title row, bottoms aligned as the atlas's Row(crossAxisAlignment: end)
  final headH = math.max(lay.title.height, lay.subject.height);
  lay.title.paint(canvas, Offset(24, 20 + headH - lay.title.height));
  lay.subject.paint(canvas,
      Offset(24 + lay.title.width + 10, 20 + headH - lay.subject.height));
  // footer and the page's own label where the atlas prints "page / total"
  lay.footer.paint(canvas, Offset(24, lay.map.bottom + 4));
  lay.pageLabel.paint(
      canvas, Offset(sheetPageW - 24 - lay.pageLabel.width, lay.map.bottom + 4));

  final m = lay.map;
  canvas.save();
  canvas.clipRect(m);
  _paintMap(canvas, m, spec, d, tiles, names);
  canvas.restore();
  canvas.drawRect(
      m,
      Paint()
        ..color = _grey400
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5);
  canvas.restore();
}

void _paintMap(ui.Canvas canvas, Rect m, SheetSpec spec, AtlasData d,
    List<SheetTile> tiles, List<String?>? names) {
  final f = spec.frame;
  canvas.drawRect(m, Paint()..color = _ground);
  // The frame's extent, fitted whole into the map: nothing the analyst
  // framed is cropped, and the longer side of the page shows a little more.
  final k = math.cos(d.pinLat * math.pi / 180.0); // ground per display metre
  final dM = math.min(f.widthM, f.heightM);
  final fw = (f.clip == FrameClip.circle ? dM : f.widthM) / k;
  final fh = (f.clip == FrameClip.circle ? dM : f.heightM) / k;
  final scale = (f.clip == FrameClip.circle ? 0.96 : 1.0) *
      math.min(m.width / fw, m.height / fh); // points per display metre
  final c = d.mercLocal(f.lat, f.lon);
  final cx = m.center.dx, cy = m.center.dy;
  double px(double x) => cx + (x - c.dx) * scale;
  double py(double y) => cy - (y - c.dy) * scale;

  // satellite underlay at the strength set on the results screen
  if (tiles.isNotEmpty && spec.satOpacity > 0.01) {
    final paint = Paint()
      ..color = Color.fromRGBO(255, 255, 255, spec.satOpacity.clamp(0.0, 1.0))
      ..filterQuality = FilterQuality.medium;
    for (final t in tiles) {
      final r = Rect.fromLTRB(px(t.mx0 - d.pinMx), py(t.myTop - d.pinMy),
          px(t.mx0 + t.size - d.pinMx), py(t.myTop - t.size - d.pinMy));
      if (!r.overlaps(m)) continue;
      canvas.drawImageRect(
          t.image,
          Rect.fromLTWH(0, 0, t.image.width.toDouble(), t.image.height.toDouble()),
          r,
          paint);
    }
  }

  final classes = d.quantileClasses(spec.key);
  final survivors = _survivors(d, f);
  // one path per class, culled to the map: a metropolitan study is a
  // quarter of a million segments and a sheet shows a few thousand
  bool onMap(int i) {
    final st = d.start[i], n = d.count[i];
    if (n == 0) return false;
    var x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
    for (var j = 0; j < n; j++) {
      final x = px(d.xs[st + j]), y = py(d.ys[st + j]);
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
    }
    return x1 >= m.left - 4 && x0 <= m.right + 4 && y1 >= m.top - 4 && y0 <= m.bottom + 4;
  }

  void addPoly(Path p, int i) {
    final st = d.start[i], n = d.count[i];
    for (var j = 0; j < n; j++) {
      final x = px(d.xs[st + j]), y = py(d.ys[st + j]);
      if (j == 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
  }

  // the last path slot holds the "no value" streets
  int slot(int c) => c == noValueClass ? atlasRampHex.length : c;

  Paint stroke(int argb, double w) => Paint()
    ..color = Color(argb)
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.butt;

  final visible = <int>[
    for (var i = 0; i < d.segmentCount; i++)
      if (onMap(i)) i,
  ];
  if (survivors != null) {
    // the atlas's foreground page: below the threshold recedes to one pale
    // context weight, the survivors keep their spectrum class
    final context = Path();
    final byClass = List.generate(atlasRampHex.length + 1, (_) => Path());
    for (final i in visible) {
      if (d.inStudy[i] == 1 && survivors[i] == 1) {
        addPoly(byClass[slot(classes[i])], i);
      } else {
        addPoly(context, i);
      }
    }
    canvas.drawPath(context, stroke(0xFF39424E, 0.3));
    for (var klass = 0; klass < atlasRampHex.length; klass++) {
      canvas.drawPath(byClass[klass], stroke(atlasRampHex[klass], 0.55 + klass * 0.28));
    }
  } else {
    // the analysed buffer first, faded and thinner; then the study area
    // ascending, so high values sit on top
    final buffer = List.generate(atlasRampHex.length + 1, (_) => Path());
    final study = List.generate(atlasRampHex.length + 1, (_) => Path());
    for (final i in visible) {
      addPoly(d.inStudy[i] == 1 ? study[slot(classes[i])] : buffer[slot(classes[i])], i);
    }
    // streets with no value: neutral grey, under the spectrum
    canvas.drawPath(buffer[atlasRampHex.length], stroke(atlasDimmedHex(noValueHex), 0.3));
    canvas.drawPath(study[atlasRampHex.length], stroke(noValueHex, 0.45));
    for (var klass = 0; klass < atlasRampHex.length; klass++) {
      canvas.drawPath(buffer[klass],
          stroke(atlasDimmedHex(atlasRampHex[klass]), 0.3 + klass * 0.18));
    }
    for (var klass = 0; klass < atlasRampHex.length; klass++) {
      canvas.drawPath(study[klass], stroke(atlasRampHex[klass], 0.45 + klass * 0.28));
    }
  }

  if (f.labels && names != null && names.length == d.segmentCount) {
    final seen = <String>{};
    for (final i in visible) {
      final n = names[i];
      if (d.inStudy[i] == 0 || n == null || n.isEmpty || !seen.add(n)) continue;
      final st = d.start[i], cnt = d.count[i];
      final a = Offset(px(d.xs[st]), py(d.ys[st]));
      final b = Offset(px(d.xs[st + cnt - 1]), py(d.ys[st + cnt - 1]));
      if ((b - a).distance < 40) continue; // too short on this sheet to carry a name
      final mid = st + cnt ~/ 2;
      final at = Offset(px(d.xs[mid]), py(d.ys[mid])) + const Offset(2, 2);
      final halo = _text(n, 5, color: const Color(0xFF0B0E12), bold: true);
      for (final o in const [Offset(-0.4, 0), Offset(0.4, 0), Offset(0, -0.4), Offset(0, 0.4)]) {
        halo.paint(canvas, at + o);
      }
      _text(n, 5, color: const Color(0xFFEDF1F6), bold: true).paint(canvas, at);
    }
  }

  // the frame's clip: everything outside it dimmed, never removed
  if (f.clip != null) {
    final centre = Offset(px(c.dx), py(c.dy));
    final w = fw * scale, h = fh * scale;
    final shape = f.clip == FrameClip.circle
        ? (Path()..addOval(Rect.fromCircle(center: centre, radius: math.min(w, h) / 2)))
        : (Path()..addRect(Rect.fromCenter(center: centre, width: w, height: h)));
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(m)
          ..addPath(shape, Offset.zero),
        Paint()..color = const Color(0xB30C1015));
    canvas.drawPath(shape, stroke(0x99FFFFFF, 0.8));
  }

  // The broken white circle at the study radius — drawn after any clip, so
  // a frame never hides where the numbers are valid.
  final sm = spec.studyM;
  if (sm != null && sm > 0) {
    final r = sm / k * scale;
    final circle = Path()..addOval(Rect.fromCircle(center: Offset(px(0), py(0)), radius: r));
    final p = stroke(0xCCFFFFFF, 0.8);
    for (final metric in circle.computeMetrics()) {
      for (var t = 0.0; t < metric.length; t += 7) {
        canvas.drawPath(metric.extractPath(t, math.min(t + 4, metric.length)), p);
      }
    }
  }

  _sitePin(canvas, Offset(px(0), py(0)));
  _northArrow(canvas, m);
  _scaleBar(canvas, m, atlasPointsPerGroundMetre(scale, d.pinLat));
  _legend(canvas, m, sheetLegendRows(spec, d), survivors == null ? null : _kept(d, survivors));
}

String _kept(AtlasData d, Uint8List survivors) {
  final kept = survivors.where((s) => s == 1).length;
  final share = d.inStudyCount == 0 ? 0 : (100 * kept / d.inStudyCount).round();
  return '$kept of ${d.inStudyCount} streets clear the filter ($share%)';
}

/// The atlas's site pin, y turned downwards.
void _sitePin(ui.Canvas canvas, Offset p) {
  canvas.saveLayer(null, Paint()..color = const Color(0xC7FFFFFF)); // 0.78
  for (final outline in [true, false]) {
    final paint = Paint()..color = outline ? const Color(0xFFFFFFFF) : const Color(0xFF11151A);
    final r = outline ? 5.6 : 4.0;
    final tip = outline ? 13.0 : 10.4;
    canvas.drawCircle(Offset(p.dx, p.dy - (tip - r)), r, paint);
    canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy)
          ..lineTo(p.dx - r * 0.72, p.dy - (tip - r * 0.9))
          ..lineTo(p.dx + r * 0.72, p.dy - (tip - r * 0.9))
          ..close(),
        paint);
  }
  canvas.drawCircle(Offset(p.dx, p.dy - 9), 1.5, Paint()..color = const Color(0xFFFFFFFF));
  canvas.restore();
}

/// Upper left, white with a dark halo — the atlas's position and shape.
void _northArrow(ui.Canvas canvas, Rect m) {
  final x = m.left + 22.0, y = m.top + 34.0; // the atlas: 34 pt below the map top
  final arrow = Path()
    ..moveTo(x, y - 20)
    ..lineTo(x - 5, y - 2)
    ..lineTo(x, y - 6)
    ..lineTo(x + 5, y - 2)
    ..close();
  canvas.drawPath(
      arrow,
      Paint()
        ..color = const Color(0xFF0B0E12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6);
  canvas.drawPath(arrow, Paint()..color = const Color(0xFFFFFFFF));
  final n = _text('N', 8, color: const Color(0xFFFFFFFF));
  n.paint(canvas, Offset(x - 2.6, y + 10 - n.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
}

/// Bottom left, round numbers, alternating halves — sized in GROUND metres.
void _scaleBar(ui.Canvas canvas, Rect m, double pointsPerGroundMetre) {
  const candidates = [20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0];
  var metres = candidates.first;
  for (final c in candidates) {
    if (c * pointsPerGroundMetre <= m.width * 0.22) metres = c;
  }
  final w = metres * pointsPerGroundMetre;
  final x = m.left + 18.0, yTop = m.bottom - 18.0 - 4.0;
  final bar = Rect.fromLTWH(x, yTop, w, 4);
  canvas.drawRect(
      bar,
      Paint()
        ..color = const Color(0xFF0B0E12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2);
  canvas.drawRect(Rect.fromLTWH(x, yTop, w / 2, 4), Paint()..color = const Color(0xFFFFFFFF));
  canvas.drawRect(
      bar,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7);
  final label = metres >= 1000
      ? '${(metres / 1000).toStringAsFixed(metres % 1000 == 0 ? 0 : 1)} km'
      : '${metres.round()} m';
  for (final halo in [true, false]) {
    final colour = halo ? const Color(0xFF0B0E12) : const Color(0xFFFFFFFF);
    for (final dx in halo ? const [-0.35, 0.35] : const [0.0]) {
      final zero = _text('0', 7, color: colour);
      final lab = _text(label, 7, color: colour);
      // the atlas's baselines: "0" 7 pt above the bar's base, the label beside it
      zero.paint(canvas,
          Offset(x - 1.5 + dx, yTop + 4 - 7 - zero.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
      lab.paint(canvas,
          Offset(x + w + 4 + dx, yTop + 4 + 0.5 - lab.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    }
  }
}

/// The atlas legend, floating bottom left (14 pt in, 34 pt up), highest class
/// first, the same rows the PDF prints.
void _legend(ui.Canvas canvas, Rect m, List<({int klass, String range, int count})> rows,
    String? note) {
  if (rows.isEmpty) return;
  final title = _text(atlasLegendTitle, 6.5, color: _grey300, bold: true);
  final texts = [
    for (final r in rows)
      (
        r.klass,
        _text(r.range, 7, color: const Color(0xFFFFFFFF)),
        _text('${r.count}', 6, color: _grey500),
      ),
  ];
  final noteTp = note == null ? null : _text(note, 6, color: _grey300);
  var w = title.width;
  var h = title.height + 2;
  for (final (_, a, b) in texts) {
    w = math.max(w, 16 + 4 + a.width + 4 + b.width);
    h += math.max(7.0, a.height) + 1;
  }
  if (noteTp != null) {
    w = math.max(w, noteTp.width);
    h += noteTp.height + 2;
  }
  final box = Rect.fromLTWH(m.left + 14, m.bottom - 34 - (h + 8), w + 12, h + 8);
  canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(2)),
      Paint()..color = const Color(0xFF101418));
  var y = box.top + 4;
  title.paint(canvas, Offset(box.left + 6, y));
  y += title.height + 2;
  for (final (klass, a, b) in texts) {
    final rowH = math.max(7.0, a.height);
    canvas.drawRect(Rect.fromLTWH(box.left + 6, y + (rowH - 7) / 2, 16, 7),
        Paint()..color = Color(atlasLegendHex(klass)));
    a.paint(canvas, Offset(box.left + 6 + 20, y + (rowH - a.height) / 2));
    b.paint(canvas, Offset(box.left + 6 + 20 + a.width + 4, y + (rowH - b.height) / 2 + 0.5));
    y += rowH + 1;
  }
  if (noteTp != null) noteTp.paint(canvas, Offset(box.left + 6, y + 2));
}

/// The legend rows a sheet prints for its frame — the atlas's own.
List<({int klass, String range, int count})> sheetLegendRows(SheetSpec spec, AtlasData d) =>
    atlasLegendRows(d.classRanges(spec.key), noValue: d.noValueCount(spec.key));

/// The study's compact atlas data, off the UI thread. Top-level so the
/// isolate captures nothing but its arguments.
Future<AtlasData> loadSheetData(String studyDir, double lat, double lon) =>
    Isolate.run(() => AtlasData.loadFor(studyDir, lat, lon));

/// The satellite tiles a sheet needs, topped up at the zoom its pixel width
/// deserves so an export never shows grey squares; whatever cannot be
/// fetched (offline) comes from what is cached.
Future<List<SheetTile>> loadSheetTiles(
    SheetSpec spec, AtlasData d, int widthPx, String tilesDir) async {
  final f = spec.frame;
  final k = math.cos(d.pinLat * math.pi / 180.0);
  // the whole map rectangle, not just the frame: the page's aspect shows more
  final lay = _layout(spec, d.choiceSampled);
  final dM = math.min(f.widthM, f.heightM);
  final fw = (f.clip == FrameClip.circle ? dM : f.widthM) / k;
  final fh = (f.clip == FrameClip.circle ? dM : f.heightM) / k;
  final scale = (f.clip == FrameClip.circle ? 0.96 : 1.0) *
      math.min(lay.map.width / fw, lay.map.height / fh);
  final visW = lay.map.width / scale, visH = lay.map.height / scale;
  final c = d.mercLocal(f.lat, f.lon);
  final cx = d.pinMx + c.dx, cy = d.pinMy + c.dy;
  final pxPerMetre = scale * widthPx / sheetPageW; // image pixels per display metre
  var zoom = (math.log(2 * merc.mercHalf / 256.0 * pxPerMetre) / math.ln2).ceil();
  zoom = zoom.clamp(3, esriWorldImagery.maxZoom);
  // keep a metropolitan sheet to a sane number of requests
  while (zoom > 3) {
    final t = 2 * merc.mercHalf / (1 << zoom);
    if ((visW / t + 1) * (visH / t + 1) <= 600) break;
    zoom--;
  }
  try {
    await ensureTilesForArea(
      source: esriWorldImagery,
      cacheDir: Directory(tilesDir),
      minMx: cx - visW / 2,
      minMy: cy - visH / 2,
      maxMx: cx + visW / 2,
      maxMy: cy + visH / 2,
      zoom: zoom,
    );
  } catch (_) {
    // offline: whatever the cache holds
  }
  final t = 2 * merc.mercHalf / (1 << zoom);
  final n = 1 << zoom;
  final tx0 = ((cx - visW / 2 + merc.mercHalf) / t).floor();
  final tx1 = ((cx + visW / 2 + merc.mercHalf) / t).floor();
  final ty0 = ((merc.mercHalf - (cy + visH / 2)) / t).floor();
  final ty1 = ((merc.mercHalf - (cy - visH / 2)) / t).floor();
  final out = <SheetTile>[];
  for (var tx = tx0; tx <= tx1; tx++) {
    for (var ty = ty0; ty <= ty1; ty++) {
      if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
      final file = File('$tilesDir/$zoom-$tx-$ty.jpg');
      if (!file.existsSync()) continue;
      try {
        final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
        final frame = await codec.getNextFrame();
        out.add(SheetTile(frame.image, tx * t - merc.mercHalf, merc.mercHalf - ty * t, t));
      } catch (_) {}
    }
  }
  return out;
}

/// Render a sheet at [widthPx] and encode it: PNG from the engine, JPEG
/// (quality 92) in a background isolate — a 4096 px sheet is 47 MB of
/// pixels and a few seconds of pure-Dart encoding.
Future<Uint8List> renderSheet(SheetSpec spec, AtlasData d, List<SheetTile> tiles,
    int widthPx, SheetFormat format, {List<String?>? names}) async {
  final heightPx = (widthPx * sheetPageH / sheetPageW).round();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  paintSheet(canvas, Size(widthPx.toDouble(), heightPx.toDouble()), spec, d, tiles,
      names: names);
  final picture = recorder.endRecording();
  final image = await picture.toImage(widthPx, heightPx);
  picture.dispose();
  try {
    if (format == SheetFormat.png) {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png!.buffer.asUint8List();
    }
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return await Isolate.run(() => _jpeg(rgba!.buffer.asUint8List(), widthPx, heightPx));
  } finally {
    image.dispose();
  }
}

Uint8List _jpeg(Uint8List rgba, int w, int h) {
  final im = img.Image.fromBytes(
      width: w, height: h, bytes: rgba.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  return img.encodeJpg(im, quality: 92);
}
