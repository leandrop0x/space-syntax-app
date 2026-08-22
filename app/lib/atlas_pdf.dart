// Atlas PDF export (issue #8; owner rulings 2026-08-21/22): A4 LANDSCAPE,
// one full-bleed map per measure x radius, ALL NACH radii in sequence then
// ALL NAIN, over a faded satellite underlay, each page carrying its title,
// legend, north arrow, scale bar, page number and the same attribution
// footer.
//
// Pure Dart (package:pdf) - no native plugin, no new FFI symbols - and the
// whole build runs in a background isolate (a 30k-segment atlas takes
// seconds; the UI thread must never pay for it - issue #11's lesson).
//
// Print conventions: white ground, satellite imagery faded back so the
// network reads over it, context network beyond the study radius in pale
// grey, in-study segments in the same five-class quantile ramp the app uses
// on screen, stroke weight rising with class so the foreground network
// carries at print size.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'mercator.dart' as merc;
import 'atlas_data.dart';

const _rampHex = [0xFF2E55D4, 0xFF3FB3C6, 0xFF3FB566, 0xFFC9C83B, 0xFFE23B2B];

PdfColor _c(int argb) => PdfColor.fromInt(argb);

/// A4 landscape with an explicit white ground. Without this the page is
/// transparent, and viewers that composite onto dark backgrounds hide the
/// black titles entirely.
pw.PageTheme _theme(pw.EdgeInsets margin) => pw.PageTheme(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: margin,
      buildBackground: (ctx) => pw.FullPage(
        ignoreMargins: true,
        child: pw.Container(color: PdfColors.white),
      ),
    );

/// One cached satellite tile, ready to place on a page.
class _Tile {
  final PdfImage image;
  final double mx0, myTop, size; // mercator metres
  _Tile(this.image, this.mx0, this.myTop, this.size);
}

Future<String> buildAtlasPdf({
  required String enginePayloadPath,
  required double lat,
  required double lon,
  required String place,
  required String outPath,
  String? studyName,
  int? epsg,
  String tilesDir = '',
}) =>
    Isolate.run(() => _buildSync(
          enginePayloadPath: enginePayloadPath,
          lat: lat,
          lon: lon,
          place: place,
          outPath: outPath,
          studyName: studyName,
          epsg: epsg,
          tilesDir: tilesDir,
        ));

Future<String> _buildSync({
  required String enginePayloadPath,
  required double lat,
  required double lon,
  required String place,
  required String outPath,
  String? studyName,
  int? epsg,
  String tilesDir = '',
}) async {
  // Compact, atlas-only view of the study: flat typed arrays, drawn measures
  // only, decoded without materialising the JSON as a string. See atlas_data.dart
  // for the measurements that forced this.
  final res = AtlasData.loadFor(
      File(enginePayloadPath).parent.path, lat, lon);
  final doc = pw.Document(
    title: 'Space Syntax Baseline Analysis - ${studyName ?? place}',
    producer: 'SpaceSyntaxApp',
  );
  final now = DateTime.now().toIso8601String().split('T').first;
  final cleaning = res.cleaning;
  // A named study still has to carry its coordinates: the name is a label,
  // the pin is data (owner ruling 2026-08-22).
  final coords = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
  final subject = (studyName == null || studyName.isEmpty)
      ? coords
      : '$studyName  ($coords)';

  final attribution =
      'Map data (c) OpenStreetMap contributors, ODbL 1.0. Satellite imagery: '
      'Esri, Maxar, Earthstar Geographics. Generated $now by SpaceSyntaxApp.';

  // the site label that sits beside the pin on every map page
  final siteLabel =
      (studyName == null || studyName.isEmpty) ? 'Study pin' : studyName;
  final tiles = _loadTiles(tilesDir, res, doc.document);
  // map furniture (north arrow, scale bar) draws raw text, so it needs a font
  // belonging to THIS document - one created from a throwaway PdfDocument
  // produces a malformed font reference that some readers reject.
  final font = PdfFont.helvetica(doc.document);
  // ---- transparency pages: what the cleaning did, before any results ----
  final studyDir = File(enginePayloadPath).parent.path;
  List<List<List<double>>>? rawLines;
  try {
    final f = File('$studyDir/raw_network.json');
    if (f.existsSync()) {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      rawLines = [
        for (final ln in (m['lines'] as List))
          [for (final c in (ln as List)) [(c[0] as num).toDouble(), (c[1] as num).toDouble()]]
      ];
    }
  } catch (_) {}
  var edits = <Map<String, dynamic>>[];
  try {
    final f = File('$studyDir/edits.json');
    if (f.existsSync()) {
      edits = (jsonDecode(f.readAsStringSync()) as List).cast<Map<String, dynamic>>();
    }
  } catch (_) {}

  // cover + as-mapped (when we kept it) + after-cleaning + one per measure/radius
  final totalPages =
      2 + (rawLines != null ? 1 : 0) + res.radii.length * 2;
  var pageNo = 1;

  // ---- cover ----
  doc.addPage(pw.Page(
    pageTheme: _theme(const pw.EdgeInsets.fromLTRB(40, 36, 40, 24)),
    build: (ctx) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('Space Syntax Baseline Analysis',
            style: pw.TextStyle(fontSize: 28, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text(subject, style: const pw.TextStyle(fontSize: 15)),
        pw.SizedBox(height: 20),
        pw.Text(
            'Angular segment analysis (tulip 1024) on OpenStreetMap road-centre lines.\n'
            'NACH - normalised angular choice - through-movement potential.\n'
            'NAIN - normalised angular integration - to-movement potential.\n'
            'One map per measure and radius; colours are quantiles within the study area.',
            style: const pw.TextStyle(fontSize: 11, lineSpacing: 2)),
        pw.SizedBox(height: 16),
        _coverRow('Location', coords),
        _coverRow(
            'Projection',
            epsg != null
                ? 'EPSG:$epsg - every distance in this atlas is measured here'
                : 'UTM zone of the pin'),
        _coverRow('Radii', res.radii.map((r) => r == 'n' ? 'Rn' : '$r m').join(', ')),
        _coverRow('Segments',
            '${res.segmentCount} analysed, ${res.inStudyCount} reported in the study area'),
        _coverRow(
            'Network cleanup',
            '${cleaning['junctions_induced'] ?? 0} T-junctions repaired, '
                '${cleaning['endpoints_healed'] ?? 0} gaps healed, '
                '${cleaning['duplicates_removed'] ?? 0} duplicates removed, '
                '${cleaning['gates_applied'] ?? 0} gates applied'),
        pw.SizedBox(height: 14),
        pw.Text(
            'Every cleaning and correction action is recorded in the audit log inside the '
            'study bundle. Values are computed on-device; validation against depthmapX '
            'v0.9.1 is tracked in the project methods specification.',
            style: const pw.TextStyle(
                fontSize: 9.5, color: PdfColors.grey700, lineSpacing: 1.6)),
        pw.Spacer(),
        _footer(attribution, pageNo++, totalPages),
      ],
    ),
  ));

  void transparencyPage(String title, String note, bool raw) {
    final myPage = pageNo++;
    doc.addPage(pw.Page(
      pageTheme: _theme(const pw.EdgeInsets.fromLTRB(24, 20, 24, 14)),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text(title,
                style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(width: 10),
            pw.Text(subject,
                style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
          ]),
          pw.SizedBox(height: 5),
          pw.Expanded(
            child: pw.Container(
              decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
              child: pw.CustomPaint(
                painter: (PdfGraphics g, PdfPoint size) => _paintNetwork(
                    g, size, res, tiles, font, siteLabel,
                    rawLines: raw ? rawLines : null,
                    edits: raw ? const [] : edits),
                child: pw.SizedBox.expand(),
              ),
            ),
          ),
          pw.SizedBox(height: 4),
          _footer('$note $attribution', myPage, totalPages),
        ],
      ),
    ));
  }

  if (rawLines != null) {
    transparencyPage(
        'Network as mapped',
        'The street network exactly as OpenStreetMap holds it, before any '
            'cleaning rule was applied. Compare with the next page.',
        true);
  }
  transparencyPage(
      'Network after cleaning',
      'The graph the analysis actually ran on. Markers show every manual '
          'correction: triangle = extended, diagonal = straightened, circle with '
          'line = link, open circle = unlink, square = gate. '
          '${edits.isEmpty ? "No manual corrections were made." : "${edits.length} manual correction(s)."}',
      false);

  // ---- map pages: all NACH radii, then all NAIN (owner ruling) ----
  for (final measure in ['NACH', 'NAIN']) {
    for (final radius in res.radii) {
      final key = '${measure}_R$radius';
      final classes = res.quantileClasses(key);
      final myPage = pageNo++;
      doc.addPage(pw.Page(
        pageTheme: _theme(const pw.EdgeInsets.fromLTRB(24, 20, 24, 14)),
        build: (ctx) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                pw.Text('$measure - ${radius == 'n' ? 'Rn' : 'R$radius m'}',
                    style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(width: 10),
                pw.Text(subject,
                    style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
                pw.Spacer(),
                _legend(),
              ]),
              pw.SizedBox(height: 5),
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
                  child: pw.CustomPaint(
                    painter: (PdfGraphics g, PdfPoint size) => _paintMap(
                        g, size, res, classes, tiles, font, siteLabel),
                    child: pw.SizedBox.expand(),
                  ),
                ),
              ),
              pw.SizedBox(height: 4),
              _footer(
                  'Quantile classes within the study area; grey = context network beyond '
                  'the study radius. $attribution',
                  myPage,
                  totalPages),
            ],
          );
        },
      ));
    }
  }

  final bytes = await doc.save();
  File(outPath).writeAsBytesSync(bytes);
  return outPath;
}

pw.Widget _coverRow(String label, String value) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.SizedBox(
          width: 112,
          child: pw.Text(label,
              style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
        ),
        pw.Expanded(
            child: pw.Text(value, style: const pw.TextStyle(fontSize: 10.5))),
      ]),
    );

/// The same footer on every page: what the reader is looking at, whose data
/// it is, and where they are in the document.
pw.Widget _footer(String text, int page, int total) => pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Text(text,
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700)),
        ),
        pw.SizedBox(width: 12),
        pw.Text('$page / $total',
            style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700)),
      ],
    );

pw.Widget _legend() => pw.Row(children: [
      pw.Text('low ', style: const pw.TextStyle(fontSize: 8)),
      for (final h in _rampHex) pw.Container(width: 17, height: 7, color: _c(h)),
      pw.Text(' high', style: const pw.TextStyle(fontSize: 8)),
    ]);

/// Pull the cached satellite tiles covering the study area. They are already
/// on disk from viewing the study, so the atlas needs no network.
List<_Tile> _loadTiles(String tilesDir, AtlasData res, PdfDocument doc) {
  if (tilesDir.isEmpty || !Directory(tilesDir).existsSync()) return [];
  final b = res.bounds;
  if (b.width <= 0 || b.height <= 0) return [];
  // The atlas must work offline, so it uses whatever the tile cache already
  // holds from viewing the study. Start at the zoom that would look best in
  // print and walk down until a level is actually present on disk.
  final mPerPx = b.width / 1400.0;
  final ideal = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2)
      .round()
      .clamp(3, 19);
  // Look across the whole visible frame, not just the study bounds: the page
  // is wider than most study areas and the painter clips the excess.
  const frameAspect = 746.0 / 500.0;
  var vw = b.width, vh = b.height;
  if (vw / vh < frameAspect) {
    vw = vh * frameAspect;
  } else {
    vh = vw / frameAspect;
  }
  vw /= 0.96;
  vh /= 0.96;
  final cx = res.pinMx + b.center.dx;
  final cy = res.pinMy + b.center.dy;
  for (var zi = ideal; zi >= 8; zi--) {
    final t = 2 * merc.mercHalf / (1 << zi);
    final n = 1 << zi;
    final tx0 = ((cx - vw / 2 + merc.mercHalf) / t).floor();
    final tx1 = ((cx + vw / 2 + merc.mercHalf) / t).floor();
    final ty0 = ((merc.mercHalf - (cy + vh / 2)) / t).floor();
    final ty1 = ((merc.mercHalf - (cy - vh / 2)) / t).floor();
    final out = <_Tile>[];
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
        final f = File('$tilesDir/$zi-$tx-$ty.jpg');
        if (!f.existsSync()) continue;
        try {
          out.add(_Tile(PdfImage.file(doc, bytes: f.readAsBytesSync()),
              tx * t - merc.mercHalf, merc.mercHalf - ty * t, t));
        } catch (_) {}
        if (out.length >= 400) return out; // sanity cap
      }
    }
    // accept this level only if it genuinely covers the area
    if (out.length >= 4) return out;
  }
  return [];
}

/// The before/after pages: the network as OpenStreetMap drew it, then the
/// network the analysis actually ran on, with every correction marked.
///
/// A space syntax result is only as trustworthy as the graph under it, and this
/// method's cleaning step is where reviewers are entitled to be sceptical.
/// Showing both states, over the same imagery, is what lets a reader judge the
/// cleaning instead of taking it on faith.
void _paintNetwork(PdfGraphics g, PdfPoint size, AtlasData res,
    List<_Tile> tiles, PdfFont font, String siteLabel,
    {List<List<List<double>>>? rawLines,
    List<Map<String, dynamic>> edits = const []}) {
  final b = res.bounds;
  if (b.width <= 0 || b.height <= 0) return;
  g.saveContext();
  g.drawRect(0, 0, size.x, size.y);
  g.clipPath();
  g.setFillColor(PdfColors.white);
  g.drawRect(0, 0, size.x, size.y);
  g.fillPath();

  final scale = 0.96 *
      (size.x / b.width < size.y / b.height ? size.x / b.width : size.y / b.height);
  final ox = (size.x - b.width * scale) / 2;
  final oy = (size.y - b.height * scale) / 2;
  double px(double x) => (x - b.left) * scale + ox;
  double py(double y) => (y - b.top) * scale + oy;

  if (tiles.isNotEmpty) {
    g.saveContext();
    g.setGraphicState(const PdfGraphicState(opacity: 0.32));
    for (final t in tiles) {
      final x0 = px(t.mx0 - res.pinMx);
      final y1 = py(t.myTop - res.pinMy);
      final x1 = px(t.mx0 + t.size - res.pinMx);
      final y0 = py(t.myTop - t.size - res.pinMy);
      g.drawImage(t.image, x0, y0, x1 - x0, y1 - y0);
    }
    g.restoreContext();
  }

  if (rawLines != null) {
    // as mapped: one weight, no measure colouring — this page is about
    // geometry, not results
    g.setStrokeColor(PdfColors.blueGrey700);
    g.setLineWidth(0.5);
    for (final ln in rawLines) {
      if (ln.length < 2) continue;
      var started = false;
      for (final c in ln) {
        final p = res.mercLocal(c[1], c[0]);
        if (!started) {
          g.moveTo(px(p.dx), py(p.dy));
          started = true;
        } else {
          g.lineTo(px(p.dx), py(p.dy));
        }
      }
      g.strokePath();
    }
  } else {
    g.setStrokeColor(PdfColors.grey500);
    g.setLineWidth(0.35);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 1) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    g.setStrokeColor(PdfColors.blueGrey800);
    g.setLineWidth(0.55);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 0) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    // corrections, each in its own shape so the page is readable in grey scale
    for (final e in edits) {
      final lat = (e['lat'] as num?)?.toDouble(), lon = (e['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final p = res.mercLocal(lat, lon);
      final (x, y) = (px(p.dx), py(p.dy));
      final kind = (e['kind'] ?? '').toString();
      g.setLineWidth(1.0);
      switch (kind) {
        case 'link':
          g.setStrokeColor(PdfColors.green800);
          final lat2 = (e['lat2'] as num?)?.toDouble();
          final lon2 = (e['lon2'] as num?)?.toDouble();
          if (lat2 != null && lon2 != null) {
            final q = res.mercLocal(lat2, lon2);
            g.moveTo(x, y);
            g.lineTo(px(q.dx), py(q.dy));
            g.strokePath();
          }
          _ring(g, x, y, 2.2);
        case 'extend':
          g.setStrokeColor(PdfColors.green800);
          g.moveTo(x - 3, y - 3);
          g.lineTo(x + 3, y);
          g.lineTo(x - 3, y + 3);
          g.closePath();
          g.strokePath();
        case 'straighten':
          g.setStrokeColor(PdfColors.green800);
          g.moveTo(x - 3, y + 3);
          g.lineTo(x + 3, y - 3);
          g.strokePath();
        case 'unlink':
          g.setStrokeColor(PdfColors.blue700);
          _ring(g, x, y, 3.0);
        case 'gate':
          g.setStrokeColor(PdfColors.orange800);
          g.drawRect(x - 2.5, y - 2.5, 5, 5);
          g.strokePath();
      }
    }
  }

  _sitePin(g, px(0), py(0), font, siteLabel);
  _northArrow(g, size, font);
  _scaleBar(g, size, scale, font);
  g.restoreContext();
}

void _ring(PdfGraphics g, double x, double y, double r) {
  g.drawEllipse(x, y, r, r);
  g.strokePath();
}

void _paintMap(PdfGraphics g, PdfPoint size, AtlasData res,
    Uint8List classes, List<_Tile> tiles, PdfFont font, String siteLabel) {
  final b = res.bounds;
  if (b.width <= 0 || b.height <= 0) return;
  g.saveContext();
  g.drawRect(0, 0, size.x, size.y);
  g.clipPath();
  g.setFillColor(PdfColors.white);
  g.drawRect(0, 0, size.x, size.y);
  g.fillPath();

  final scale = 0.96 *
      (size.x / b.width < size.y / b.height ? size.x / b.width : size.y / b.height);
  final ox = (size.x - b.width * scale) / 2;
  final oy = (size.y - b.height * scale) / 2;
  double px(double x) => (x - b.left) * scale + ox;
  double py(double y) => (y - b.top) * scale + oy; // PDF y-up == local y-up

  // Satellite underlay, faded back so the network reads over it.
  if (tiles.isNotEmpty) {
    g.saveContext();
    g.setGraphicState(const PdfGraphicState(opacity: 0.32));
    for (final t in tiles) {
      final x0 = px(t.mx0 - res.pinMx);
      final y1 = py(t.myTop - res.pinMy);
      final x1 = px(t.mx0 + t.size - res.pinMx);
      final y0 = py(t.myTop - t.size - res.pinMy);
      g.drawImage(t.image, x0, y0, x1 - x0, y1 - y0);
    }
    g.restoreContext();
  }

  // context first (pale), then classes ascending so high values sit on top
  g.setStrokeColor(PdfColors.grey500);
  g.setLineWidth(0.4);
  for (var i = 0; i < res.segmentCount; i++) {
    if (res.inStudy[i] == 1) continue;
    _poly(g, res, i, px, py);
    g.strokePath();
  }
  for (var klass = 0; klass < 5; klass++) {
    g.setStrokeColor(_c(_rampHex[klass]));
    g.setLineWidth(0.6 + klass * 0.3);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 0 || classes[i] != klass) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
  }

  // the study pin sits at local (0,0) by construction
  _sitePin(g, px(0.0), py(0.0), font, siteLabel);
  _northArrow(g, size, font);
  _scaleBar(g, size, scale, font);
  g.restoreContext();
}

/// The pin the analyst dropped: a black marker with a white halo so it reads
/// over both the colour ramp and the satellite underlay, labelled with the
/// site name (owner request 2026-08-22).
void _sitePin(PdfGraphics g, double x, double y, PdfFont font, String label) {
  g.saveContext();
  // teardrop: a disc over a tapering point, drawn white-then-black so it
  // survives any background
  for (final pass in [0, 1]) {
    final outline = pass == 0;
    g.setFillColor(outline ? PdfColors.white : PdfColors.black);
    final r = outline ? 6.4 : 4.6;
    final tip = outline ? 15.0 : 12.0;
    g.drawEllipse(x, y + tip - r, r, r);
    g.fillPath();
    g.moveTo(x, y);
    g.lineTo(x - r * 0.72, y + tip - r * 0.9);
    g.lineTo(x + r * 0.72, y + tip - r * 0.9);
    g.fillPath();
  }
  // white dot in the centre so the marker reads as a pin, not a blob
  g.setFillColor(PdfColors.white);
  g.drawEllipse(x, y + 10.4, 1.7, 1.7);
  g.fillPath();
  // label on a white plate, to the right of the pin
  final w = label.length * 4.6 + 8;
  g.setFillColor(PdfColors.white);
  g.drawRect(x + 8, y + 5, w, 12);
  g.fillPath();
  g.setStrokeColor(PdfColors.black);
  g.setLineWidth(0.4);
  g.drawRect(x + 8, y + 5, w, 12);
  g.strokePath();
  g.setColor(PdfColors.black);
  g.drawString(font, 8, label, x + 12, y + 8.4);
  g.restoreContext();
}

/// North is straight up: the projection is UTM, whose grid north differs from
/// true north by well under a degree at these extents.
void _northArrow(PdfGraphics g, PdfPoint size, PdfFont font) {
  final x = size.x - 26.0, y = size.y - 40.0;
  g.saveContext();
  g.setFillColor(PdfColors.white);
  g.drawRect(x - 9, y - 11, 18, 34);
  g.fillPath();
  g.setFillColor(PdfColors.black);
  g.moveTo(x, y + 21);
  g.lineTo(x - 5, y + 3);
  g.lineTo(x, y + 7);
  g.lineTo(x + 5, y + 3);
  g.fillPath();
  g.setColor(PdfColors.black);
  g.drawString(font, 8, 'N', x - 2.6, y - 9);
  g.restoreContext();
}

/// A bar in round numbers, sized from this page's own metres-per-point.
void _scaleBar(PdfGraphics g, PdfPoint size, double scale, PdfFont font) {
  const candidates = [100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0];
  var metres = candidates.first;
  for (final c in candidates) {
    if (c * scale <= size.x * 0.22) metres = c;
  }
  final w = metres * scale;
  const x = 14.0, y = 16.0;
  g.saveContext();
  g.setFillColor(PdfColors.white);
  g.drawRect(x - 5, y - 6, w + 44, 20);
  g.fillPath();
  // alternating halves, the cartographic convention
  g.setFillColor(PdfColors.black);
  g.drawRect(x, y, w / 2, 4);
  g.fillPath();
  g.setStrokeColor(PdfColors.black);
  g.setLineWidth(0.6);
  g.drawRect(x, y, w, 4);
  g.strokePath();
  g.setColor(PdfColors.black);
  g.drawString(font, 7, '0', x - 1.5, y + 7);
  g.drawString(
      font,
      7,
      metres >= 1000
          ? '${(metres / 1000).toStringAsFixed(metres % 1000 == 0 ? 0 : 1)} km'
          : '${metres.round()} m',
      x + w + 4,
      y - 0.5);
  g.restoreContext();
}

void _poly(PdfGraphics g, AtlasData res, int seg, double Function(double) px,
    double Function(double) py) {
  final s = res.start[seg], n = res.count[seg];
  for (var j = 0; j < n; j++) {
    final x = px(res.xs[s + j]);
    final y = py(res.ys[s + j]);
    if (j == 0) {
      g.moveTo(x, y);
    } else {
      g.lineTo(x, y);
    }
  }
}
