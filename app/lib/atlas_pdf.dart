// Atlas PDF export (issue #8; owner rulings 2026-08-21): A4 LANDSCAPE, one
// full-bleed vector map per measure x radius, ALL NACH radii in sequence then
// ALL NAIN, each page carrying legend, provenance and the ODbL footer.
//
// Pure Dart (package:pdf) - no native plugin, no new FFI symbols, and the
// whole build runs in a background isolate (a 30k-segment atlas takes
// seconds; the UI thread must never pay for it - issue #11's lesson).
//
// Print conventions: white background (community practice for printed space
// syntax maps - depthmapX EPS and OpenMapping styles are light), context
// network in pale grey, in-study segments coloured by the same 5-class
// quantile ramp the app screens use.

import 'dart:io';
import 'dart:isolate';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'models.dart';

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

/// Build the atlas for a saved study, fully off the UI thread.
/// Returns the written PDF path.
Future<String> buildAtlasPdf({
  required String enginePayloadPath,
  required double lat,
  required double lon,
  required String place,
  required String outPath,
}) =>
    Isolate.run(() => _buildSync(
          enginePayloadPath: enginePayloadPath,
          lat: lat,
          lon: lon,
          place: place,
          outPath: outPath,
        ));

Future<String> _buildSync({
  required String enginePayloadPath,
  required double lat,
  required double lon,
  required String place,
  required String outPath,
}) async {
  final res = StudyResults.parse(
      File(enginePayloadPath).readAsStringSync(), lat, lon);
  final doc = pw.Document(
    title: 'Space syntax atlas - $place',
    producer: 'SpaceSyntaxApp',
  );
  final now = DateTime.now().toIso8601String().split('T').first;
  final cleaning = res.cleaning;

  // ---- cover page ----
  doc.addPage(pw.Page(
    pageTheme: _theme(const pw.EdgeInsets.all(36)),
    build: (ctx) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('Space syntax atlas',
            style: pw.TextStyle(fontSize: 30, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text(place, style: const pw.TextStyle(fontSize: 16)),
        pw.SizedBox(height: 18),
        pw.Text(
            'Angular segment analysis (tulip 1024) on OpenStreetMap road-centre lines.\n'
            'Measures: NACH (normalised angular choice - through-movement potential) and\n'
            'NAIN (normalised angular integration - to-movement potential), one page per\n'
            'measure and radius; colours are quantiles within the study area.',
            style: const pw.TextStyle(fontSize: 11)),
        pw.SizedBox(height: 14),
        pw.Text('Radii: ${res.radii.map((r) => r == 'n' ? 'Rn' : '${r} m').join(', ')}',
            style: const pw.TextStyle(fontSize: 11)),
        pw.Text('Segments: ${res.segments.length} analysed, ${res.inStudyCount} in study area',
            style: const pw.TextStyle(fontSize: 11)),
        pw.SizedBox(height: 14),
        pw.Text('Network cleanup (all actions audit-logged in the study bundle):',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        pw.Text(
            '${cleaning['junctions_induced'] ?? 0} T-junctions repaired - '
            '${cleaning['endpoints_healed'] ?? 0} gaps healed - '
            '${cleaning['duplicates_removed'] ?? 0} duplicates removed - '
            '${cleaning['gates_applied'] ?? 0} gates applied',
            style: const pw.TextStyle(fontSize: 11)),
        pw.Spacer(),
        pw.Text(
            'Generated $now by SpaceSyntaxApp. Map data (c) OpenStreetMap contributors, '
            'ODbL 1.0 - this atlas and the underlying network are open data under the '
            'same licence. Values are computed on-device; validation against depthmapX '
            'v0.9.1 is tracked in the project methods specification.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ],
    ),
  ));

  // ---- map pages: all NACH radii, then all NAIN (owner ruling) ----
  for (final measure in ['NACH', 'NAIN']) {
    for (final radius in res.radii) {
      final key = '${measure}_R$radius';
      final classes = res.quantileClasses(key);
      doc.addPage(pw.Page(
        pageTheme: _theme(const pw.EdgeInsets.all(24)),
        build: (ctx) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('$measure - ${radius == 'n' ? 'Rn' : 'R$radius m'}',
                      style: pw.TextStyle(
                          fontSize: 18, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(width: 12),
                  pw.Text(place,
                      style: const pw.TextStyle(
                          fontSize: 10, color: PdfColors.grey700)),
                  pw.Spacer(),
                  _legend(),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
                  child: pw.CustomPaint(
                    painter: (PdfGraphics g, PdfPoint size) =>
                        _paintMap(g, size, res, classes),
                    child: pw.SizedBox.expand(),
                  ),
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                  'Quantile classes within the study area. Grey = context network beyond the '
                  'study radius. Map data (c) OpenStreetMap contributors, ODbL.',
                  style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700)),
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

pw.Widget _legend() {
  return pw.Row(children: [
    pw.Text('low ', style: const pw.TextStyle(fontSize: 8)),
    for (final h in _rampHex)
      pw.Container(width: 18, height: 7, color: _c(h)),
    pw.Text(' high', style: const pw.TextStyle(fontSize: 8)),
  ]);
}

void _paintMap(PdfGraphics g, PdfPoint size, StudyResults res, List<int> classes) {
  final b = res.bounds;
  if (b.width <= 0 || b.height <= 0) return;
  // clip to the frame (pw.CustomPaint does not clip for us) and lay down an
  // explicit white ground so every viewer and printer agrees
  g.saveContext();
  g.drawRect(0, 0, size.x, size.y);
  g.clipPath();
  g.setFillColor(PdfColors.white);
  g.drawRect(0, 0, size.x, size.y);
  g.fillPath();
  final scale =
      0.96 * (size.x / b.width < size.y / b.height ? size.x / b.width : size.y / b.height);
  final ox = (size.x - b.width * scale) / 2;
  final oy = (size.y - b.height * scale) / 2;
  double px(double x) => (x - b.left) * scale + ox;
  double py(double y) => (y - b.top) * scale + oy; // PDF y-up == local y-up

  // context first (pale), then classes in ascending order so high values top
  g.setStrokeColor(PdfColors.grey300);
  g.setLineWidth(0.4);
  for (final s in res.segments) {
    if (s.inStudy) continue;
    _poly(g, s, px, py);
    g.strokePath();
  }
  for (var klass = 0; klass < 5; klass++) {
    g.setStrokeColor(_c(_rampHex[klass]));
    g.setLineWidth(0.5 + klass * 0.28);
    for (var i = 0; i < res.segments.length; i++) {
      final s = res.segments[i];
      if (!s.inStudy || classes[i] != klass) continue;
      _poly(g, s, px, py);
      g.strokePath();
    }
  }
  g.restoreContext();
}

void _poly(PdfGraphics g, SegmentResult s,
    double Function(double) px, double Function(double) py) {
  for (var j = 0; j < s.pts.length; j++) {
    final x = px(s.pts[j].dx);
    final y = py(s.pts[j].dy);
    if (j == 0) {
      g.moveTo(x, y);
    } else {
      g.lineTo(x, y);
    }
  }
}
