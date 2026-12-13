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
// grey, in-study segments in the same seven-class quantile ramp the app uses
// on screen, stroke weight rising with class so the foreground network
// carries at print size.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'mercator.dart' as merc;
import 'atlas_data.dart';
import 'frames.dart';

/// The classic space syntax spectrum, lowest to highest: violet, indigo, blue,
/// green, yellow, orange, red. Seven equal-count classes, which is how the
/// field reports and how depthmapX prints — the same seven the on-screen map
/// uses. Values are chosen to hold their identity on a darkened aerial —
/// pure yellow in particular disappears on a pale ground, so it is pulled down
/// towards gold.
const atlasRampHex = [
  0xFF7E3FA8, // violet  - lowest
  0xFF3B3FA8, // indigo
  0xFF1E7FD4, // blue
  0xFF1FA84C, // green
  0xFFE8C020, // yellow
  0xFFF07C1E, // orange
  0xFFE01B24, // red     - highest
];
const _rampHex = atlasRampHex;

// ---- the words and numbers every atlas map page prints ----
//
// Shared with the picture export (sheet.dart), which lays a frame out as a
// page of this atlas: a reader must be able to put the two side by side and
// find the same title, the same legend ranges, the same notes. One source
// for each, and test/sheet_test.dart holds them together.

/// "NACH - R1200 m", "NAIN - Rn"
String atlasMapTitle(String measure, String radius) =>
    '$measure - ${radius == 'n' ? 'Rn' : 'R$radius m'}';

/// The line under the title: the study's name with its coordinates, or the
/// coordinates alone — a name is a label, the pin is data (owner ruling
/// 2026-08-22).
String atlasSubject(String? studyName, double lat, double lon) {
  final coords = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
  return (studyName == null || studyName.isEmpty) ? coords : '$studyName  ($coords)';
}

/// Formats an export timestamp in local date & 24-hour time with timezone,
/// e.g. `"2026-12-13 20:42 PST"`.
String formatExportDateTime(DateTime dt) {
  final l = dt.toLocal();
  String p2(int n) => n.toString().padLeft(2, '0');
  final tz = l.timeZoneName.trim();
  final base =
      '${l.year}-${p2(l.month)}-${p2(l.day)} ${p2(l.hour)}:${p2(l.minute)}';
  return tz.isEmpty ? base : '$base $tz';
}

String atlasAttribution(String date, {String? analystName}) {
  final by = (analystName != null && analystName.trim().isNotEmpty)
      ? '${analystName.trim()} via SpaceSyntaxApp'
      : 'SpaceSyntaxApp';
  return 'Map data (c) OpenStreetMap contributors, ODbL 1.0. Satellite imagery: '
      'Esri, Maxar, Earthstar Geographics. Generated $date by $by.';
}

const atlasMapNote = 'Quantile classes within the study area; the faded spectrum '
    'beyond the broken circle is the analysed buffer - values '
    'there increasingly miss the network past the map edge. ';

/// A metric distance as a note prints it: "800 m", "1.2 km", "2 km".
String _noteDistance(double m) => m >= 1000
    ? '${(m / 1000).toStringAsFixed(m % 1000 == 0 ? 0 : 1)} km'
    : '${m.round()} m';

/// P26: a region study has no circle. Its faded streets are the band along
/// the region's edge, as wide as the largest radius, whose catchment the
/// edge cuts. [regionBandM] null is a pin study: [atlasMapNote], unchanged.
String atlasMapNoteFor({double? regionBandM}) => regionBandM == null
    ? atlasMapNote
    : 'Quantile classes within the study area; the faded spectrum is the band '
        'within ${_noteDistance(regionBandM)} of the region\'s edge - part of '
        'each of those streets\' catchment lies beyond the map, so their values '
        'are incomplete. ';

/// P31: on a NAIN page, which formula the values are. [nainFormula] is the
/// study's own (meta.json `nain_formula`; nain.dart). Empty on other pages,
/// whose footers are unchanged.
String atlasNainNote(String measure, {String nainFormula = '(NC+2)^1.2/TD'}) {
  if (measure != 'NAIN') return '';
  return nainFormula == '(NC+2)^1.2/TD'
      ? 'NAIN = (NC + 2)^1.2 / TD (Hillier & Yang 2012, JOSS 3(2), Appendix 2, eq. 3). '
      : 'NAIN = NC^1.2 / (TD + 2), the formula before build 41. ';
}

/// P33: a study whose motorways were left out says so in the footer of every
/// map page, so a printed sheet cannot be mistaken for the whole network.
String atlasMotorwayNote(bool motorwaysOut) => motorwaysOut
    ? 'Motorways, expressways and tollways left out of this network. '
    : '';

/// Note printed in map footers when a study split curved roads at their bends.
String atlasCurveSplitNote(bool splitCurvedRoads, {bool isPedestrian = false}) =>
    splitCurvedRoads
        ? 'Curved roads split at bends (${isPedestrian ? '1.5' : '3'} m tolerance, depthmapX style). '
        : '';

/// Note printed on every map page when the atlas is framed to a frozen/zoomed view.
String atlasFrameNote(StudyFrame? frame) {
  if (frame == null) return '';
  final extent = frame.clip == FrameClip.circle
      ? 'circle focus r = ${_noteDistance(math.min(frame.widthM, frame.heightM) / 2)}'
      : '${_noteDistance(frame.widthM)} x ${_noteDistance(frame.heightM)}';
  return 'View "${frame.name}" ($extent around '
      '${frame.lat.toStringAsFixed(5)}, ${frame.lon.toStringAsFixed(5)}); '
      'values from the full study area. ';
}

String _frameCoverDescription(StudyFrame frame) {
  final extent = frame.clip == FrameClip.circle
      ? 'circle focus r = ${_noteDistance(math.min(frame.widthM, frame.heightM) / 2)}'
      : '${_noteDistance(frame.widthM)} x ${_noteDistance(frame.heightM)}';
  return '${frame.name} - $extent around '
      '${frame.lat.toStringAsFixed(5)}, ${frame.lon.toStringAsFixed(5)}';
}

typedef _ViewBox = ({
  double left,
  double top,
  double width,
  double height,
  double cx,
  double cy,
});

_ViewBox _viewRect(AtlasData res, StudyFrame? frame) {
  if (frame == null) {
    final b = res.bounds;
    return (
      left: b.left,
      top: b.top,
      width: b.width,
      height: b.height,
      cx: b.center.dx,
      cy: b.center.dy,
    );
  }
  final k = math.cos(res.pinLat * math.pi / 180.0);
  final c = res.mercLocal(frame.lat, frame.lon);
  final dM = math.min(frame.widthM, frame.heightM);
  final fw = (frame.clip == FrameClip.circle ? dM : frame.widthM) / k;
  final fh = (frame.clip == FrameClip.circle ? dM : frame.heightM) / k;
  return (
    left: c.dx - fw / 2,
    top: c.dy - fh / 2,
    width: fw,
    height: fh,
    cx: c.dx,
    cy: c.dy,
  );
}

/// The cover's sentence about the faded streets, for either kind of study.
/// A pin study's is the sentence the atlas has always printed.
String atlasCoverFadeNote({double? regionBandM}) => regionBandM == null
    ? 'and the analysed buffer beyond the broken circle keeps the same colour scale, faded. '
    : 'and the streets within ${_noteDistance(regionBandM)} of the region\'s edge keep the '
        'same colour scale, faded: part of their catchment lies beyond the map. ';

String atlasSampledNote(Map<String, dynamic>? choiceSampled) => choiceSampled == null
    ? ''
    : 'CHOICE SAMPLED: estimated from a '
        '${(((choiceSampled['fraction'] as num?)?.toDouble() ?? 0) * 100).round()}% '
        'sample of origins outside the study area (seed '
        '${choiceSampled['seed']}). Unbiased, but carrying sampling '
        'error; node count and total depth are exact where shown. ';

/// A legend value at the precision its size deserves.
String atlasLegendValue(double v) => v.abs() >= 100
    ? v.toStringAsFixed(0)
    : v.abs() >= 10
        ? v.toStringAsFixed(2)
        : v.toStringAsFixed(3);

/// The legend's rows, highest class first — the order the eye looks for the
/// foreground network — and only the classes something landed in.
///
/// [noValue] is how many in-study streets have no value for the measure (NAIN
/// only): when there are any, one last row — a grey swatch, "no value" and
/// its count — follows the lowest class. Its klass is [noValueClass].
List<({int klass, String range, int count})> atlasLegendRows(
        List<({double lo, double hi, int count})> ranges, {int noValue = 0}) =>
    [
      for (var c = ranges.length - 1; c >= 0; c--)
        if (ranges[c].count > 0)
          (
            klass: c,
            range: '${atlasLegendValue(ranges[c].lo)} - ${atlasLegendValue(ranges[c].hi)}',
            count: ranges[c].count,
          ),
      if (noValue > 0) (klass: noValueClass, range: 'no value', count: noValue),
    ];

/// A legend swatch's colour: the ramp's, or the grey of "no value".
int atlasLegendHex(int klass) => klass == noValueClass ? noValueHex : atlasRampHex[klass];

const atlasLegendTitle = 'Quantiles - equal count per class';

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

Uint8List? _cachedAtlasFontRegular;
Uint8List? _cachedAtlasFontBold;

/// Loads the bundled OFL IBM Plex Sans TTF bytes once on the main isolate so
/// they can be handed across [Isolate.run] to [_buildSync]. Bare Dart unit
/// tests without a Flutter asset bundle fall back to reading the same files
/// directly from `assets/fonts/`.
Future<(Uint8List?, Uint8List?)> _loadAtlasFonts() async {
  if (_cachedAtlasFontRegular != null && _cachedAtlasFontBold != null) {
    return (_cachedAtlasFontRegular, _cachedAtlasFontBold);
  }
  Future<Uint8List?> readOne(String assetPath) async {
    try {
      final bd = await rootBundle.load(assetPath);
      return bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
    } catch (_) {
      final f = File(assetPath);
      if (f.existsSync()) return f.readAsBytesSync();
      return null;
    }
  }
  _cachedAtlasFontRegular ??=
      await readOne('assets/fonts/IBMPlexSans-Regular.ttf');
  _cachedAtlasFontBold ??= await readOne('assets/fonts/IBMPlexSans-Bold.ttf');
  return (_cachedAtlasFontRegular, _cachedAtlasFontBold);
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
  double satOpacity = 0.62,
  double? studyM,
  // P26: a region study's faded band (its largest radius); null for a pin
  // study, whose wording is unchanged
  double? regionBandM,
  // P31: the NAIN formula the study's values carry; named on NAIN pages
  String nainFormula = '(NC+2)^1.2/TD',
  // P33: the study left motorways, expressways and tollways out
  bool motorwaysOut = false,
  bool splitCurvedRoads = false,
  bool isPedestrian = false,
  List<String>? measures,
  List<String>? radii,
  bool foregroundSection = true,
  // round 43: the results screen's Foreground filter (null = filter off: no
  // foreground pages at all), and an atlas of the foreground pages alone
  ForegroundSetting? foreground,
  bool foregroundOnly = false,
  StudyFrame? frame,
  String? analystName,
  DateTime? exportedAt,
  // tests read the page text, which a compressed document hides
  bool compress = true,
  // tests only: build on this isolate, so what the PDF library prints can be
  // captured (a background isolate's output cannot be)
  bool inProcess = false,
}) async {
  final (fontReg, fontBold) = await _loadAtlasFonts();
  final exportTs = exportedAt ?? DateTime.now();
  return inProcess
      ? _buildSync(
          enginePayloadPath: enginePayloadPath,
          lat: lat,
          lon: lon,
          place: place,
          outPath: outPath,
          studyName: studyName,
          epsg: epsg,
          tilesDir: tilesDir,
          satOpacity: satOpacity,
          studyM: studyM,
          regionBandM: regionBandM,
          nainFormula: nainFormula,
          motorwaysOut: motorwaysOut,
          splitCurvedRoads: splitCurvedRoads,
          isPedestrian: isPedestrian,
          measures: measures,
          radii: radii,
          foregroundSection: foregroundSection,
          foreground: foreground,
          foregroundOnly: foregroundOnly,
          frame: frame,
          analystName: analystName,
          exportedAt: exportTs,
          compress: compress,
          fontRegularBytes: fontReg,
          fontBoldBytes: fontBold,
        )
      : Isolate.run(() => _buildSync(
          enginePayloadPath: enginePayloadPath,
          lat: lat,
          lon: lon,
          place: place,
          outPath: outPath,
          studyName: studyName,
          epsg: epsg,
          tilesDir: tilesDir,
          satOpacity: satOpacity,
          studyM: studyM,
          regionBandM: regionBandM,
          nainFormula: nainFormula,
          motorwaysOut: motorwaysOut,
          splitCurvedRoads: splitCurvedRoads,
          isPedestrian: isPedestrian,
          measures: measures,
          radii: radii,
          foregroundSection: foregroundSection,
          foreground: foreground,
          foregroundOnly: foregroundOnly,
          frame: frame,
          analystName: analystName,
          exportedAt: exportTs,
          compress: compress,
          fontRegularBytes: fontReg,
          fontBoldBytes: fontBold,
        ));
}

/// Pages an atlas will have for a given selection — the same arithmetic the
/// builder uses, so the chooser can be honest before anything is built.
///
/// [foregroundOnly]: no measure-by-radius maps, only the foreground pages (the
/// cover and the two cleaning pages stay). [everyRadius]: the foreground is
/// the streets that clear the value at every radius, so there is one page per
/// radius showing that one set and no separate "at every radius" page.
///
/// [foreground] is false while the results screen's Foreground filter is off:
/// there are then no foreground pages and no "foreground only" atlas
/// ([foregroundOnly] is ignored).
int atlasPageCount(int measures, int radii, bool foreground,
        {bool foregroundOnly = false, bool everyRadius = false}) =>
    3 +
    (foreground && foregroundOnly ? 0 : measures * radii) +
    (foreground ? (everyRadius ? radii : radii + 1) : 0);

/// Roughly how large that atlas will be. Measured at ~14 bytes per segment
/// per map page after culling (LA 80k: 82 MB over 69 pages; Chicago 202k:
/// 178 MB over 69). Only map pages carry the network.
int atlasEstimatedBytes(int segments, int measures, int radii, bool foreground,
        {bool foregroundOnly = false, bool everyRadius = false}) =>
    (atlasPageCount(measures, radii, foreground,
                foregroundOnly: foregroundOnly, everyRadius: everyRadius) -
            2) *
        segments *
        14;

/// A legend/title value at the precision a slider can hold: 1.42, 0.5.
String foregroundValueText(double v) {
  var s = v.toStringAsFixed(3);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// What counts as the foreground network: a measure, a value, and whether a
/// street must clear it at EVERY radius or only at the radius of the page.
/// It is the results screen's *Foreground network* filter, nothing else: with
/// the filter off there is no setting and the atlas prints no foreground pages
/// (owner, 8 Oct 2026 - there is no standard foreground value).
class ForegroundSetting {
  final String measure;
  final double value;
  final bool everyRadius;
  const ForegroundSetting(this.measure, this.value, {this.everyRadius = false});

  String get valueText => foregroundValueText(value);

  /// "NACH ≥ 1.42" for the screen — with the rule, when it is the every-radius one.
  String get rule => '$measure ≥ $valueText${everyRadius ? ' at every radius' : ''}';

  /// The same for the atlas PDF, whose built-in Helvetica has no "≥".
  String get pdfRule => '$measure >= $valueText${everyRadius ? ' at every radius' : ''}';

  /// The sentence the atlas sheet shows before building.
  String get sheetWords =>
      'Foreground: $rule${everyRadius ? '' : ' at each page\'s radius'} - from your slider';
}

/// What the atlas sheet says while the results screen's Foreground filter is off.
const atlasForegroundOffWords =
    'Switch on the Foreground filter on the results screen to add foreground pages.';

/// Never used for output: stands in for "no setting" where every use is guarded
/// by [withForeground] below.
const _noForeground = ForegroundSetting('NACH', 0);

/// Does a street clear the foreground threshold? The ONE rule behind the
/// results screen's filter and the printed foreground pages, so they cannot
/// disagree. [valueOf] returns a street's value for a key like `NACH_R400`, or
/// null where it has none; [radii] are all the study's radii; [currentKey] is
/// the measure+radius on show, used when the street need only clear it there.
bool foregroundClears(
  double? Function(String key) valueOf, {
  required String measure,
  required double value,
  required bool everyRadius,
  required List<String> radii,
  required String currentKey,
}) {
  final keys = everyRadius
      ? [for (final r in radii) '${measure}_R$r']
      : <String>[currentKey];
  return keys.every((k) {
    final v = valueOf(k);
    return v != null && v >= value;
  });
}

/// The streets (1 = yes, in-study only) that clear [fg] for the page of
/// [radius]; with [everyRadius], the ones that clear it at every radius of the
/// study. The one rule behind the results screen's filter ([foregroundClears]).
Uint8List atlasForegroundSurvivors(AtlasData res, ForegroundSetting fg, String radius,
    {bool everyRadius = false}) {
  final out = Uint8List(res.segmentCount);
  final stride = res.keys.length;
  for (var i = 0; i < res.segmentCount; i++) {
    if (res.inStudy[i] == 0) continue;
    final ok = foregroundClears(
      (k) {
        final c = res.keys.indexOf(k);
        if (c < 0) return null;
        final v = res.values[i * stride + c];
        return v.isNaN ? null : v;
      },
      measure: fg.measure,
      value: fg.value,
      everyRadius: everyRadius,
      radii: res.radii,
      currentKey: '${fg.measure}_R$radius',
    );
    if (ok) out[i] = 1;
  }
  return out;
}

Future<String> _buildSync({
  required String enginePayloadPath,
  required double lat,
  required double lon,
  required String place,
  required String outPath,
  String? studyName,
  int? epsg,
  String tilesDir = '',
  double satOpacity = 0.62,
  double? studyM,
  double? regionBandM,
  String nainFormula = '(NC+2)^1.2/TD',
  bool motorwaysOut = false,
  bool splitCurvedRoads = false,
  bool isPedestrian = false,
  List<String>? measures,
  List<String>? radii,
  bool foregroundSection = true,
  ForegroundSetting? foreground,
  bool foregroundOnly = false,
  StudyFrame? frame,
  String? analystName,
  DateTime? exportedAt,
  bool compress = true,
  Uint8List? fontRegularBytes,
  Uint8List? fontBoldBytes,
}) async {
  final fg = foreground ?? _noForeground;
  // no filter, no foreground pages (and "foreground only" has nothing to print)
  final withForeground = foreground != null && (foregroundSection || foregroundOnly);
  foregroundOnly = foregroundOnly && foreground != null;
  // Compact, atlas-only view of the study: flat typed arrays, drawn measures
  // only, decoded without materialising the JSON as a string. See atlas_data.dart
  // for the measurements that forced this.
  final res = AtlasData.loadFor(
      File(enginePayloadPath).parent.path, lat, lon);
  final ttfBase = fontRegularBytes != null
      ? pw.Font.ttf(ByteData.sublistView(fontRegularBytes))
      : null;
  final ttfBold = fontBoldBytes != null
      ? pw.Font.ttf(ByteData.sublistView(fontBoldBytes))
      : ttfBase;
  final doc = pw.Document(
    title: 'Space Syntax Baseline Analysis - ${studyName ?? place}',
    producer: 'SpaceSyntaxApp',
    compress: compress,
    theme: ttfBase != null
        ? pw.ThemeData.withFont(base: ttfBase, bold: ttfBold)
        : null,
  );
  final exportStamp = formatExportDateTime(exportedAt ?? DateTime.now());
  final cleaning = res.cleaning;
  // A named study still has to carry its coordinates: the name is a label,
  // the pin is data (owner ruling 2026-08-22).
  final coords = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
  final subject = atlasSubject(studyName, lat, lon);
  final pageSubject = frame == null ? subject : '$subject  -  ${frame.name}';
  final frameNote = atlasFrameNote(frame);

  final attribution = atlasAttribution(exportStamp, analystName: analystName);

  // the site label that sits beside the pin on every map page
  final siteLabel =
      (studyName == null || studyName.isEmpty) ? 'Study pin' : studyName;
  final tiles = _loadTiles(tilesDir, res, doc.document, frame: frame);
  // map furniture (north arrow, scale bar, site label) draws raw text, so it
  // needs a font belonging to THIS document — using the bundled Unicode TTF
  // prevents Helvetica Unicode warnings on accented study names.
  final font = fontRegularBytes != null
      ? PdfTtfFont(doc.document, ByteData.sublistView(fontRegularBytes))
      : PdfFont.helvetica(doc.document);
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
  // every automatic cleaning action that has a position, and the dead ends the
  // rules did not resolve
  var marks = <Map<String, dynamic>>[];
  var deadEnds = <Map<String, dynamic>>[];
  var junctions = <Map<String, dynamic>>[];
  try {
    final f = File('$studyDir/cleaning_marks.json');
    if (f.existsSync()) {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      marks = ((m['marks'] as List?) ?? const []).cast<Map<String, dynamic>>();
      deadEnds =
          ((m['dead_ends'] as List?) ?? const []).cast<Map<String, dynamic>>();
      junctions =
          ((m['junctions'] as List?) ?? const []).cast<Map<String, dynamic>>();
    }
  } catch (_) {}

  // cover + as-mapped (when we kept it) + after-cleaning + one per
  // measure/radius (five measures) + the foreground-network section
  // (one per radius, plus the at-every-radius page)
  final sampledNote = atlasSampledNote(res.choiceSampled);
  // What the analyst asked for. A metropolitan study has a quarter of a
  // million streets, and every map page draws all of them: five measures
  // across eleven radii is seventy pages and a PDF no reader can open. The
  // chooser exists so the atlas is the size of the question being asked.
  final wantMeasures = foregroundOnly ? <String>[] : (measures ?? atlasMeasures);
  final wantRadii = (radii == null || radii.isEmpty)
      ? res.radii
      : res.radii.where(radii.contains).toList();
  final totalPages = 2 +
      (rawLines != null ? 1 : 0) +
      wantMeasures.length * wantRadii.length +
      (withForeground ? (fg.everyRadius ? wantRadii.length : wantRadii.length + 1) : 0);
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
            'CH / TD / NC - raw choice, total depth and node count, before normalisation.\n'
            '${foregroundOnly ? 'This atlas holds the foreground network only - no measure-by-radius maps. Colours are quantiles within the study area, ' : 'One map per measure and radius; colours are quantiles within the study area, '}'
            '${atlasCoverFadeNote(regionBandM: regionBandM)}'
            '${withForeground ? 'The ${foregroundOnly ? '' : 'closing '}pages isolate the foreground network: streets with ${fg.pdfRule} (your setting on the results screen).' : ''}',
            style: const pw.TextStyle(fontSize: 11, lineSpacing: 2)),
        pw.SizedBox(height: 16),
        if (analystName != null && analystName.trim().isNotEmpty)
          _coverRow('Analyst', analystName.trim()),
        _coverRow('Exported', exportStamp),
        _coverRow('Location', coords),
        if (frame != null) _coverRow('Framed view', _frameCoverDescription(frame)),
        _coverRow(
            'Projection',
            epsg != null
                ? 'EPSG:$epsg - every distance in this atlas is measured here'
                : 'UTM zone of the pin'),
        _coverRow('Radii', res.radii.map((r) => r == 'n' ? 'Rn' : '$r m').join(', ')),
        _coverRow('Segments',
            '${res.segmentCount} analysed, ${res.inStudyCount} reported in the study area'),
        _coverRow(
            'Curve rule',
            splitCurvedRoads
                ? 'Split at bends (${isPedestrian ? '1.5' : '3'} m Ramer-Douglas-Peucker, depthmapX style)'
                : 'Continuous polylines between junctions (default)'),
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

  // A study run before the engine recorded positions has a cleaning summary but
  // no marks. Drawing an almost-empty key beside a cover page that reports
  // hundreds of repairs reads as "nothing was done", which is the opposite of
  // the truth. Say plainly that the marks are missing and how to get them.
  final ruleActions = ((cleaning['junctions_induced'] ?? 0) as num).toInt() +
      ((cleaning['endpoints_healed'] ?? 0) as num).toInt() +
      ((cleaning['duplicates_removed'] ?? 0) as num).toInt() +
      ((cleaning['stubs_trimmed'] ?? 0) as num).toInt();
  final marksMissing = marks.isEmpty && ruleActions > 0;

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
            pw.Text(pageSubject,
                style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
          ]),
          pw.SizedBox(height: 5),
          pw.Expanded(
            child: pw.Container(
              decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
              child: pw.Stack(children: [
                pw.Positioned.fill(
                  child: pw.CustomPaint(
                    painter: (PdfGraphics g, PdfPoint size) => _paintNetwork(
                        g, size, res, tiles, font, siteLabel, satOpacity,
                        rawLines: raw ? rawLines : null,
                        edits: raw ? const [] : edits,
                        marks: raw ? const [] : marks,
                        deadEnds: raw ? const [] : deadEnds,
                        junctions: raw ? const [] : junctions,
                        frame: frame),
                    child: pw.SizedBox.expand(),
                  ),
                ),
                if (!raw)
                  pw.Positioned(
                      left: 14,
                      bottom: 34,
                      child: _editLegend(edits, marks, deadEnds.length,
                          junctions.length,
                          marksMissing: marksMissing)),
              ]),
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
      marksMissing
          ? 'The graph the analysis actually ran on. This study was computed '
              'before the engine recorded WHERE each cleaning rule acted, so only '
              'manual corrections can be drawn - the $ruleActions automatic '
              'actions on the cover page are real but have no positions. Re-run '
              'the study to record them. '
          : 'The graph the analysis actually ran on, with every cleaning action '
              'and every manual correction marked - see the key. Dead ends '
              'include the context network beyond the study radius, and are shown '
              'because a real cul-de-sac and a street the data simply stopped '
              'drawing look identical to the software. '
          '${edits.isEmpty ? "No manual corrections were made." : "${edits.length} correction(s) in total."}',
      false);

  // ---- map pages: all NACH radii, then all NAIN (owner ruling), then the
  // raw layers CH / TD / NC, drawn for the WHOLE fetched network — the
  // buffer in a faded spectrum, the broken circle marking the effective
  // analysis edge (P2 print parity, owner request 2026-08-28) ----
  for (final measure in wantMeasures) {
    for (final radius in wantRadii) {
      final key = '${measure}_R$radius';
      final classes = res.quantileClasses(key);
      final ranges = res.classRanges(key);
      final myPage = pageNo++;
      doc.addPage(pw.Page(
        pageTheme: _theme(const pw.EdgeInsets.fromLTRB(24, 20, 24, 14)),
        build: (ctx) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                pw.Text(atlasMapTitle(measure, radius),
                    style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(width: 10),
                pw.Text(pageSubject,
                    style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
              ]),
              pw.SizedBox(height: 5),
              // The legend FLOATS over the map rather than sitting above it.
              // In the header its height varied with the number of classes, so
              // every page cropped its map differently and the sequence could
              // not be compared page to page. Now the frame is identical on all
              // of them and only the overlay changes.
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
                  child: pw.Stack(children: [
                    pw.Positioned.fill(
                      child: pw.CustomPaint(
                        painter: (PdfGraphics g, PdfPoint size) => _paintMap(g, size, res, classes, tiles,
                            font, siteLabel, satOpacity, studyM: studyM, frame: frame),
                        child: pw.SizedBox.expand(),
                      ),
                    ),
                    // bottom left, clear of the scale bar beneath it
                    pw.Positioned(left: 14, bottom: 34, child: _legend(ranges, noValue: res.noValueCount(key))),
                  ]),
                ),
              ),
              pw.SizedBox(height: 4),
              _footer(
                  '$sampledNote$frameNote${atlasMapNoteFor(regionBandM: regionBandM)}'
                  '${atlasNainNote(measure, nainFormula: nainFormula)}'
                  '${atlasMotorwayNote(motorwaysOut)}'
                  '${atlasCurveSplitNote(splitCurvedRoads, isPedestrian: isPedestrian)}'
                  '$attribution',
                  myPage, totalPages),
            ],
          );
        },
      ));
    }
  }

  // ---- foreground network: the filter's measure >= its value, one page per radius, then
  // the streets that clear it at EVERY radius — the scale-independent
  // structure the app is named for (owner request 2026-08-28) ----
  Uint8List survivorsFor(String radius, {bool everyRadius = false}) =>
      atlasForegroundSurvivors(res, fg, radius, everyRadius: everyRadius);

  final fgEvery = fg.everyRadius;
  final everyRadiusSet = fgEvery && wantRadii.isNotEmpty
      ? survivorsFor(wantRadii.last, everyRadius: true)
      : null;
  final fgPages = <({String title, String radius, Uint8List survivors})>[
    if (withForeground)
      for (final radius in wantRadii)
        (
          title: fgEvery
              ? 'Foreground network - ${fg.pdfRule} - ${radius == 'n' ? 'Rn' : 'R$radius m'}'
              : 'Foreground network - ${fg.measure} >= ${fg.valueText} - '
                  '${radius == 'n' ? 'Rn' : 'R$radius m'}',
          radius: radius,
          survivors: everyRadiusSet ?? survivorsFor(radius),
        ),
  ];
  // at every radius: the intersection of all the per-radius networks. With the
  // slider's own "at every radius" choice the pages above already show it, so
  // there is no separate page; with its per-radius choice this page
  // intersects every radius of the study, as the screen's filter does.
  if (withForeground && fgPages.isNotEmpty && !fgEvery) {
    final everywhere = Uint8List(res.segmentCount)..fillRange(0, res.segmentCount, 1);
    for (final r in res.radii) {
      final sv = survivorsFor(r);
      for (var i = 0; i < res.segmentCount; i++) {
        if (sv[i] == 0) everywhere[i] = 0;
      }
    }
    fgPages.add((
      title: 'Foreground network - ${fg.measure} >= ${fg.valueText} at EVERY radius',
      radius: wantRadii.last,
      survivors: everywhere,
    ));
  }

  for (final page in fgPages) {
    final classes = res.quantileClasses('${fg.measure}_R${page.radius}');
    final kept = page.survivors.where((s) => s == 1).length;
    final share = res.inStudyCount == 0
        ? 0
        : (100 * kept / res.inStudyCount).round();
    final myPage = pageNo++;
    doc.addPage(pw.Page(
      pageTheme: _theme(const pw.EdgeInsets.fromLTRB(24, 20, 24, 14)),
      build: (ctx) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text(page.title,
                  style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(width: 10),
              pw.Text(pageSubject,
                  style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
            ]),
            pw.SizedBox(height: 5),
            pw.Expanded(
              child: pw.Container(
                decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey400, width: 0.5)),
                child: pw.Stack(children: [
                  pw.Positioned.fill(
                    child: pw.CustomPaint(
                      painter: (PdfGraphics g, PdfPoint size) => _paintMap(
                          g, size, res, classes, tiles, font, siteLabel,
                          satOpacity,
                          studyM: studyM, survivors: page.survivors, frame: frame),
                      child: pw.SizedBox.expand(),
                    ),
                  ),
                  pw.Positioned(
                    left: 14,
                    bottom: 34,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      color: const PdfColor.fromInt(0xD9101418),
                      child: pw.Text(
                          '$kept of ${res.inStudyCount} streets clear '
                          '${fg.measure} ${fg.valueText}'
                          '${fg.everyRadius ? ' at every radius' : ''} ($share%)',
                          style: const pw.TextStyle(
                              fontSize: 8, color: PdfColors.grey300)),
                    ),
                  ),
                ]),
              ),
            ),
            pw.SizedBox(height: 4),
            _footer(
                '$sampledNote$frameNote'
                'Streets at or above ${fg.pdfRule} keep their '
                'spectrum colour; everything below recedes as context. '
                '${atlasCurveSplitNote(splitCurvedRoads, isPedestrian: isPedestrian)}'
                '$attribution',
                myPage,
                totalPages),
          ],
        );
      },
    ));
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

/// Legend for a measure page: one swatch per class with the value range it
/// covers, highest first — the order the eye looks for the foreground network.
///
/// Ranges matter. "low to high" tells a reader nothing about whether the red
/// streets are marginally ahead or in a different league; the numbers do.
pw.Widget _legend(List<({double lo, double hi, int count})> ranges, {int noValue = 0}) {
  final shown = atlasLegendRows(ranges, noValue: noValue);
  if (shown.isEmpty) {
    return pw.Row(children: [
      pw.Text('low ', style: const pw.TextStyle(fontSize: 7.5)),
      for (final h in _rampHex)
        pw.Container(width: 13, height: 6, color: _c(h)),
      pw.Text(' high', style: const pw.TextStyle(fontSize: 7.5)),
    ]);
  }
  return pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(6, 4, 6, 4),
    decoration: pw.BoxDecoration(
      color: _c(0xFF101418),
      borderRadius: pw.BorderRadius.circular(2),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Text(atlasLegendTitle,
            style: pw.TextStyle(
                fontSize: 6.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey300)),
        pw.SizedBox(height: 2),
        for (final r in shown)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 1),
            child: pw.Row(children: [
              pw.Container(width: 16, height: 7, color: _c(atlasLegendHex(r.klass))),
              pw.SizedBox(width: 4),
              pw.Text(r.range,
                  style: const pw.TextStyle(
                      fontSize: 7, color: PdfColors.white)),
              pw.SizedBox(width: 4),
              pw.Text('${r.count}',
                  style: const pw.TextStyle(
                      fontSize: 6, color: PdfColors.grey500)),
            ]),
          ),
      ],
    ),
  );
}


/// Key for the cleaned-network page, drawing the SAME glyphs the map draws.
/// A legend that redraws its symbols by hand is a legend that eventually lies.
pw.Widget _editLegend(List<Map<String, dynamic>> edits,
    List<Map<String, dynamic>> marks, int deadEnds, int junctions,
    {bool marksMissing = false}) {
  // ordered as the reader meets them: repairs, then removals, then residue
  const rows = [
    ('junction_induced', 'T-junction repaired'),
    ('endpoint_healed', 'Gap healed'),
    ('extend', 'Extended by hand'),
    ('straighten', 'Kink straightened'),
    ('keep_roundabout', 'Roundabout kept'),
    ('link', 'Linked by hand'),
    ('unlink', 'Unlinked (crossing, not a junction)'),
    ('gate', 'Gated (movement severed)'),
    ('duplicate_removed', 'Duplicate line removed'),
    ('stub_trimmed', 'Stub trimmed'),
    ('slip_road_removed', 'Slip road removed'),
    ('twins_merged', 'Dual carriageway merged'),
    ('roundabout_collapsed', 'Roundabout collapsed'),
    ('junction_consolidated', 'Junction cluster merged'),
    ('junction', 'Junction - streets genuinely meet'),
    ('dead_end', 'Dead end left as found'),
    // Item 7 (walkable step): R-AREA — squares joined into, or opened as,
    // walking space, and the entries/relations that could not be.
    ('square_entry_joined', 'Square entry joined to the street'),
    ('square_opened', 'Square opened as a walking space'),
    ('square_entry_unjoined', 'Square entry left unjoined'),
    ('square_open_failed', 'Square could not be opened'),
    ('relation_square_unchainable', 'Square relation could not be chained'),
  ];
  final counts = <String, int>{};
  for (final e in edits) {
    final k = (e['kind'] ?? '').toString();
    counts[k] = (counts[k] ?? 0) + 1;
  }
  for (final m in marks) {
    var k = (m['kind'] ?? '').toString();
    if (k == 'gate_cut') k = 'gate';
    counts[k] = (counts[k] ?? 0) + 1;
  }
  if (deadEnds > 0) counts['dead_end'] = deadEnds;
  if (junctions > 0) counts['junction'] = junctions;
  // only what this study actually contains: a key full of absent symbols is
  // harder to read than a short one
  final present = [for (final (k, l) in rows) if (counts[k] != null) (k, l)];
  if (present.isEmpty) return pw.SizedBox();
  return pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(7, 5, 7, 5),
    decoration: pw.BoxDecoration(
      color: _c(0xFF0B0E12),
      borderRadius: pw.BorderRadius.circular(2),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Text('What the cleaning did',
            style: pw.TextStyle(
                fontSize: 7, fontWeight: pw.FontWeight.bold,
                color: PdfColors.white)),
        if (marksMissing)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 1, bottom: 1.5),
            child: pw.Text('manual corrections only -\nre-run to record the rest',
                style: pw.TextStyle(
                    fontSize: 5.8, color: _c(0xFFFFB86B))),
          ),
        pw.SizedBox(height: 2.5),
        for (final (kind, label) in present)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 1.2),
            child: pw.Row(children: [
              pw.SizedBox(
                width: 13,
                height: 10,
                child: pw.CustomPaint(
                  painter: (PdfGraphics g, PdfPoint sz) => _editGlyph(
                      g, kind, sz.x / 2, sz.y / 2, null, null, null, null,
                      legend: true),
                ),
              ),
              pw.SizedBox(width: 3),
              pw.Text('$label  ${counts[kind]}',
                  style: const pw.TextStyle(
                      fontSize: 6.3, color: PdfColors.white)),
            ]),
          ),
      ],
    ),
  );
}


/// Colour by what the action did, not by which rule did it:
///   green  joined or repaired      blue  separated
///   orange closed                  pink  removed
///   white  left unresolved (a dead end nothing could fix)
PdfColor _editColor(String kind) => switch (kind) {
      'unlink' => _c(0xFF9AD5FF), // as the cleanup editor draws it
      'gate' || 'gate_cut' => _c(0xFFE8A28A),
      'duplicate_removed' ||
      'stub_trimmed' ||
      'slip_road_removed' ||
      'twins_merged' =>
        _c(0xFFFF5FA2),
      'roundabout_collapsed' ||
      'junction_consolidated' ||
      'keep_roundabout' =>
        _c(0xFFC792EA),
      'dead_end' => _c(0xFFE8A28A), // editor's peach diamond
      'junction' => _c(0xFFFFFFFF),
      // R-AREA (walkable step): teal for a square joined or opened
      // successfully, red for one the rules could not resolve — distinct
      // from every vehicular cleaning colour above.
      'square_entry_joined' || 'square_opened' => _c(0xFF3FB3C6),
      'square_entry_unjoined' || 'square_open_failed' ||
      'relation_square_unchainable' =>
        _c(0xFFE23B2B),
      _ => _c(0xFF7BE38B),
    };

/// One correction marker. `res`/`px`/`py` are only needed for a link, which is
/// the one kind that spans two points.
void _editGlyph(PdfGraphics g, String kind, double x, double y,
    Map<String, dynamic>? e, AtlasData? res,
    double Function(double)? px, double Function(double)? py,
    {bool legend = false, bool small = false}) {
  // Sized to be findable on an A4 sheet holding thousands of streets. At the
  // first size (2.5-3 pt) a correction was invisible at print scale, which
  // defeats the point of a page whose whole job is to show what was changed.
  // Automatic actions run to hundreds on a real study, so they are drawn
  // smaller than the analyst's own corrections. The page should read as
  // "the rules touched all of this, and I decided these few".
  final residue = kind == 'dead_end' || kind == 'junction';
  final r = legend
      ? 4.5
      : residue
          ? 2.6
          : small
              ? 4.0
              : 9.0;
  // halo first, so the marker reads over network lines of any colour
  g.setStrokeColor(_c(0xFF0B0E12));
  g.setLineWidth(legend ? 3.0 : (residue ? 1.4 : (small ? 2.4 : 5.4)));
  _editPath(g, kind, x, y, r, e, res, px, py);
  g.strokePath();
  g.setStrokeColor(_editColor(kind));
  g.setLineWidth(legend ? 1.4 : (residue ? 0.55 : (small ? 1.0 : 2.6)));
  _editPath(g, kind, x, y, r, e, res, px, py);
  g.strokePath();
}

void _editPath(PdfGraphics g, String kind, double x, double y, double r,
    Map<String, dynamic>? e, AtlasData? res,
    double Function(double)? px, double Function(double)? py) {
  switch (kind) {
    case 'link':
      final lat2 = (e?['lat2'] as num?)?.toDouble();
      final lon2 = (e?['lon2'] as num?)?.toDouble();
      if (lat2 != null && lon2 != null && res != null && px != null && py != null) {
        final q = res.mercLocal(lat2, lon2);
        g.moveTo(x, y);
        g.lineTo(px(q.dx), py(q.dy));
      }
      g.drawEllipse(x, y, r * 0.5, r * 0.5);
    case 'extend':
      // an arrow: the street carries on the way it was heading
      g.moveTo(x - r, y - r);
      g.lineTo(x + r, y);
      g.lineTo(x - r, y + r);
      g.closePath();
    case 'straighten':
      // a kink replaced by a straight line
      g.moveTo(x - r, y + r * 0.7);
      g.lineTo(x, y - r * 0.2);
      g.lineTo(x + r, y - r * 0.7);
    case 'keep_roundabout':
      g.drawEllipse(x, y, r * 0.9, r * 0.9);
      g.drawEllipse(x, y, r * 0.3, r * 0.3);
    case 'unlink':
      g.drawEllipse(x, y, r, r);
    case 'gate':
    case 'gate_cut':
      g.drawRect(x - r * 0.8, y - r * 0.8, r * 1.6, r * 1.6);
    case 'junction_induced':
    case 'endpoint_healed':
      // a repaired join: two short arms meeting
      g.moveTo(x - r, y);
      g.lineTo(x + r, y);
      g.moveTo(x, y - r);
      g.lineTo(x, y + r);
    case 'duplicate_removed':
    case 'slip_road_removed':
    case 'twins_merged':
      // something taken away: a cross
      g.moveTo(x - r * 0.7, y - r * 0.7);
      g.lineTo(x + r * 0.7, y + r * 0.7);
      g.moveTo(x - r * 0.7, y + r * 0.7);
      g.lineTo(x + r * 0.7, y - r * 0.7);
    case 'stub_trimmed':
      // a trimmed dangle: a short stroke with a bar across its end
      g.moveTo(x - r, y);
      g.lineTo(x + r * 0.3, y);
      g.moveTo(x + r * 0.3, y - r * 0.7);
      g.lineTo(x + r * 0.3, y + r * 0.7);
    case 'roundabout_collapsed':
    case 'junction_consolidated':
      g.drawEllipse(x, y, r * 0.85, r * 0.85);
      g.moveTo(x - r * 0.35, y);
      g.lineTo(x + r * 0.35, y);
    case 'junction':
      g.drawEllipse(x, y, r * 0.55, r * 0.55);
    case 'dead_end':
      // the residue: a diamond, deliberately unlike every repair shape
      g.moveTo(x, y - r * 0.8);
      g.lineTo(x + r * 0.8, y);
      g.lineTo(x, y + r * 0.8);
      g.lineTo(x - r * 0.8, y);
      g.closePath();
    case 'square_entry_joined':
      // a small closed square - the shape the mark is named after
      g.drawRect(x - r * 0.6, y - r * 0.6, r * 1.2, r * 1.2);
    case 'square_opened':
      // the same square with one side left open, for "opened up"
      g.moveTo(x - r * 0.6, y + r * 0.6);
      g.lineTo(x - r * 0.6, y - r * 0.6);
      g.lineTo(x + r * 0.6, y - r * 0.6);
      g.lineTo(x + r * 0.6, y + r * 0.6);
    case 'square_entry_unjoined':
      // a square with a gap at its corner: reached, but not tied in
      g.moveTo(x - r * 0.6, y);
      g.lineTo(x - r * 0.6, y - r * 0.6);
      g.lineTo(x + r * 0.6, y - r * 0.6);
      g.lineTo(x + r * 0.6, y + r * 0.6);
      g.lineTo(x, y + r * 0.6);
    case 'square_open_failed':
      // a square with a cross through it: attempted, refused
      g.drawRect(x - r * 0.6, y - r * 0.6, r * 1.2, r * 1.2);
      g.moveTo(x - r * 0.55, y - r * 0.55);
      g.lineTo(x + r * 0.55, y + r * 0.55);
      g.moveTo(x - r * 0.55, y + r * 0.55);
      g.lineTo(x + r * 0.55, y - r * 0.55);
    case 'relation_square_unchainable':
      // a triangle: the warning shape, unlike any square glyph above
      g.moveTo(x, y - r * 0.8);
      g.lineTo(x + r * 0.8, y + r * 0.6);
      g.lineTo(x - r * 0.8, y + r * 0.6);
      g.closePath();
    default:
      g.drawEllipse(x, y, r * 0.6, r * 0.6);
  }
}

/// Pull the cached satellite tiles covering the study area. They are already
/// on disk from viewing the study, so the atlas needs no network.
List<_Tile> _loadTiles(String tilesDir, AtlasData res, PdfDocument doc,
    {StudyFrame? frame}) {
  if (tilesDir.isEmpty || !Directory(tilesDir).existsSync()) return [];
  final b = _viewRect(res, frame);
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
  final cx = res.pinMx + b.cx;
  final cy = res.pinMy + b.cy;
  for (var zi = ideal; zi >= 8; zi--) {
    final t = 2 * merc.mercHalf / (1 << zi);
    final n = 1 << zi;
    final tx0 = ((cx - vw / 2 + merc.mercHalf) / t).floor();
    final tx1 = ((cx + vw / 2 + merc.mercHalf) / t).floor();
    final ty0 = ((merc.mercHalf - (cy + vh / 2)) / t).floor();
    final ty1 = ((merc.mercHalf - (cy - vh / 2)) / t).floor();
    final expected = (tx1 - tx0 + 1) * (ty1 - ty0 + 1);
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
    // accept this level only if it genuinely covers the area (including tight
    // zoomed frames that sit inside 1-3 tiles at high zoom)
    if (out.isNotEmpty && (out.length >= 4 || out.length >= expected)) {
      return out;
    }
  }
  return [];
}

/// Dim everything outside a frozen view's circle or rectangle on the PDF page,
/// matching the on-screen and picture-export presentation.
void _paintFrameClip(PdfGraphics g, PdfPoint size, AtlasData res,
    StudyFrame? frame, double Function(double) px, double Function(double) py,
    double scale) {
  final clip = frame?.clip;
  if (frame == null || clip == null) return;
  final k = math.cos(res.pinLat * math.pi / 180.0);
  final c = res.mercLocal(frame.lat, frame.lon);
  final cx = px(c.dx), cy = py(c.dy);
  final fw = (frame.widthM / k) * scale;
  final fh = (frame.heightM / k) * scale;
  final r = math.min(fw, fh) / 2;

  g.saveContext();
  g.setGraphicState(const PdfGraphicState(fillOpacity: 0.70));
  g.setFillColor(_c(0xFF0C1015));
  g.drawRect(-2, -2, size.x + 4, size.y + 4);
  if (clip == FrameClip.circle) {
    g.drawEllipse(cx, cy, r, r);
  } else {
    g.drawRect(cx - fw / 2, cy - fh / 2, fw, fh);
  }
  g.fillPath(evenOdd: true);
  g.restoreContext();

  g.saveContext();
  g.setGraphicState(const PdfGraphicState(strokeOpacity: 0.60));
  g.setStrokeColor(PdfColors.white);
  g.setLineWidth(0.8);
  if (clip == FrameClip.circle) {
    g.drawEllipse(cx, cy, r, r);
  } else {
    g.drawRect(cx - fw / 2, cy - fh / 2, fw, fh);
  }
  g.strokePath();
  g.restoreContext();
}

/// The before/after pages: the network as OpenStreetMap drew it, then the
/// network the analysis actually ran on, with every correction marked.
///
/// A space syntax result is only as trustworthy as the graph under it, and this
/// method's cleaning step is where reviewers are entitled to be sceptical.
/// Showing both states, over the same imagery, is what lets a reader judge the
/// cleaning instead of taking it on faith.
void _paintNetwork(PdfGraphics g, PdfPoint size, AtlasData res,
    List<_Tile> tiles, PdfFont font, String siteLabel, double satOpacity,
    {List<List<List<double>>>? rawLines,
    List<Map<String, dynamic>> edits = const [],
    List<Map<String, dynamic>> marks = const [],
    List<Map<String, dynamic>> deadEnds = const [],
    List<Map<String, dynamic>> junctions = const [],
    StudyFrame? frame}) {
  final b = _viewRect(res, frame);
  if (b.width <= 0 || b.height <= 0) return;
  g.saveContext();
  g.drawRect(0, 0, size.x, size.y);
  g.clipPath();
  // A dark cartographic ground, whether or not there is imagery. The spectrum
  // is the point of the page and it does not survive on white: yellow and pale
  // green vanish and everything else loses its separation. Printed space syntax
  // maps are drawn on a dark ground for exactly this reason.
  g.setFillColor(_c(0xFF0E1116));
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
    g.setGraphicState(PdfGraphicState(opacity: satOpacity.clamp(0.0, 1.0)));
    for (final t in tiles) {
      final x0 = px(t.mx0 - res.pinMx);
      final y1 = py(t.myTop - res.pinMy);
      final x1 = px(t.mx0 + t.size - res.pinMx);
      final y0 = py(t.myTop - t.size - res.pinMy);
      if (x1 < 0 || x0 > size.x || y1 < 0 || y0 > size.y) continue;
      g.drawImage(t.image, x0, y0, x1 - x0, y1 - y0);
    }
    g.restoreContext();
  }

  if (rawLines != null) {
    // as mapped: one weight, no measure colouring — this page is about
    // geometry, not results
    g.setStrokeColor(_c(0xFFA8B6C4));
    g.setLineWidth(0.5);
    for (final ln in rawLines) {
      if (ln.length < 2) continue;
      var minX = double.infinity, minY = double.infinity;
      var maxX = -double.infinity, maxY = -double.infinity;
      final pts = <({double x, double y})>[];
      for (final c in ln) {
        final p = res.mercLocal(c[1], c[0]);
        final x = px(p.dx), y = py(p.dy);
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        pts.add((x: x, y: y));
      }
      if (maxX < -4 || minX > size.x + 4 || maxY < -4 || minY > size.y + 4) {
        continue;
      }
      for (var i = 0; i < pts.length; i++) {
        if (i == 0) {
          g.moveTo(pts[i].x, pts[i].y);
        } else {
          g.lineTo(pts[i].x, pts[i].y);
        }
      }
      g.strokePath();
    }
  } else {
    g.setStrokeColor(_c(0xFF5A646E));
    g.setLineWidth(0.35);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 1) continue;
      if (!_onPage(res, i, px, py, size)) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    g.setStrokeColor(_c(0xFFE2EAF2));
    g.setLineWidth(0.55);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 0) continue;
      if (!_onPage(res, i, px, py, size)) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    // Everything the cleaning did, drawn by the same code the legend draws, so
    // the key on the page can never disagree with the marks on the map.
    //
    // Order matters: the residue first and faintest, then what the rules did,
    // then what the analyst did by hand. A reader should be able to separate
    // "the software decided this" from "a person decided this" at a glance.
    bool markerOnPage(double x, double y) =>
        x >= -12 && x <= size.x + 12 && y >= -12 && y <= size.y + 12;
    for (final j in junctions) {
      final lat = (j['lat'] as num?)?.toDouble(), lon = (j['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final p = res.mercLocal(lat, lon);
      final x = px(p.dx), y = py(p.dy);
      if (!markerOnPage(x, y)) continue;
      _editGlyph(g, 'junction', x, y, null, null, null, null,
          small: true);
    }
    for (final d in deadEnds) {
      final lat = (d['lat'] as num?)?.toDouble(), lon = (d['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final p = res.mercLocal(lat, lon);
      final x = px(p.dx), y = py(p.dy);
      if (!markerOnPage(x, y)) continue;
      _editGlyph(g, 'dead_end', x, y, null, null, null, null,
          small: true);
    }
    for (final m in marks) {
      final lat = (m['lat'] as num?)?.toDouble(), lon = (m['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final p = res.mercLocal(lat, lon);
      final x = px(p.dx), y = py(p.dy);
      if (!markerOnPage(x, y)) continue;
      _editGlyph(g, (m['kind'] ?? '').toString(), x, y,
          null, null, null, null, small: true);
    }
    for (final e in edits) {
      final lat = (e['lat'] as num?)?.toDouble(), lon = (e['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final p = res.mercLocal(lat, lon);
      final x = px(p.dx), y = py(p.dy);
      if (!markerOnPage(x, y)) continue;
      _editGlyph(g, (e['kind'] ?? '').toString(), x, y,
          e, res, px, py);
    }
  }

  _paintFrameClip(g, size, res, frame, px, py, scale);
  _sitePin(g, px(0), py(0));
  _northArrow(g, size, font);
  _scaleBar(g, size, atlasPointsPerGroundMetre(scale, res.pinLat), font);
  g.restoreContext();
}

/// Each spectrum colour blended toward the dark ground, for the analysed
/// buffer beyond the study circle — coloured, but clearly secondary.
int _dimmedHex(int hex) => atlasDimmedHex(hex);

/// A ramp colour blended toward the map ground: the analysed buffer's
/// spectrum, faded so the study area reads first.
int atlasDimmedHex(int hex) {
  const g = 0xFF0E1116;
  int mix(int shift) {
    final a = (hex >> shift) & 0xFF, b = (g >> shift) & 0xFF;
    return (a * 0.42 + b * 0.58).round();
  }

  return 0xFF000000 | (mix(16) << 16) | (mix(8) << 8) | mix(0);
}

void _paintMap(PdfGraphics g, PdfPoint size, AtlasData res,
    Uint8List classes, List<_Tile> tiles, PdfFont font, String siteLabel,
    double satOpacity,
    {double? studyM, Uint8List? survivors, StudyFrame? frame}) {
  final b = _viewRect(res, frame);
  if (b.width <= 0 || b.height <= 0) return;
  g.saveContext();
  g.drawRect(0, 0, size.x, size.y);
  g.clipPath();
  // A dark cartographic ground, whether or not there is imagery. The spectrum
  // is the point of the page and it does not survive on white: yellow and pale
  // green vanish and everything else loses its separation. Printed space syntax
  // maps are drawn on a dark ground for exactly this reason.
  g.setFillColor(_c(0xFF0E1116));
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
    // Imagery over a dark ground, at whatever strength the analyst set on the
    // results screen. The screen draws its tiles the same way over the same
    // ground, so the map on screen IS the preview: how well violet and indigo
    // survive the photograph is a judgement only the eye can make, and it is
    // made against the actual study rather than guessed here.
    g.setGraphicState(PdfGraphicState(opacity: satOpacity.clamp(0.0, 1.0)));
    for (final t in tiles) {
      final x0 = px(t.mx0 - res.pinMx);
      final y1 = py(t.myTop - res.pinMy);
      final x1 = px(t.mx0 + t.size - res.pinMx);
      final y0 = py(t.myTop - t.size - res.pinMy);
      if (x1 < 0 || x0 > size.x || y1 < 0 || y0 > size.y) continue;
      g.drawImage(t.image, x0, y0, x1 - x0, y1 - y0);
    }
    g.restoreContext();
  }

  if (survivors != null) {
    // Foreground-network page: everything below the threshold recedes to one
    // pale context weight — buffer included — and only the survivors keep
    // their spectrum class. The discarded network stays visible because its
    // shape is the context the foreground is read against.
    g.setStrokeColor(_c(0xFF39424E));
    g.setLineWidth(0.3);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 1 && survivors[i] == 1) continue;
      if (!_onPage(res, i, px, py, size)) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    for (var klass = 0; klass < _rampHex.length; klass++) {
      g.setStrokeColor(_c(_rampHex[klass]));
      g.setLineWidth(0.55 + klass * 0.28);
      for (var i = 0; i < res.segmentCount; i++) {
        if (res.inStudy[i] == 0 || survivors[i] == 0 || classes[i] != klass) {
          continue;
        }
        if (!_onPage(res, i, px, py, size)) continue;
        _poly(g, res, i, px, py);
        g.strokePath();
      }
    }
  } else {
    // The analysed buffer first, in the same spectrum but blended toward the
    // ground and thinner (P2 print parity: the class breaks come from the
    // study area, so a colour means the same thing on both sides of the
    // broken circle); then the study area ascending so high values sit on top.
    for (var klass = 0; klass < _rampHex.length; klass++) {
      g.setStrokeColor(_c(_dimmedHex(_rampHex[klass])));
      g.setLineWidth(0.3 + klass * 0.18);
      for (var i = 0; i < res.segmentCount; i++) {
        if (res.inStudy[i] == 1 || classes[i] != klass) continue;
        if (!_onPage(res, i, px, py, size)) continue;
        _poly(g, res, i, px, py);
        g.strokePath();
      }
    }
    // streets with no value: neutral grey, under the spectrum (they carry no
    // information to put on top)
    g.setStrokeColor(_c(_dimmedHex(noValueHex)));
    g.setLineWidth(0.3);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 1 || classes[i] != noValueClass) continue;
      if (!_onPage(res, i, px, py, size)) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    g.setStrokeColor(_c(noValueHex));
    g.setLineWidth(0.45);
    for (var i = 0; i < res.segmentCount; i++) {
      if (res.inStudy[i] == 0 || classes[i] != noValueClass) continue;
      if (!_onPage(res, i, px, py, size)) continue;
      _poly(g, res, i, px, py);
      g.strokePath();
    }
    for (var klass = 0; klass < _rampHex.length; klass++) {
      g.setStrokeColor(_c(_rampHex[klass]));
      // weight rises with class so the foreground network carries at print size
      g.setLineWidth(0.45 + klass * 0.28);
      for (var i = 0; i < res.segmentCount; i++) {
        if (res.inStudy[i] == 0 || classes[i] != klass) continue;
        if (!_onPage(res, i, px, py, size)) continue;
        _poly(g, res, i, px, py);
        g.strokePath();
      }
    }
  }

  _paintFrameClip(g, size, res, frame, px, py, scale);

  // The broken white circle at the study radius: inside it every value has
  // its full context; outside, edge effects grow toward the map edge.
  if (studyM != null && studyM > 0) {
    final rPx =
        (studyM / math.cos(res.pinLat * math.pi / 180.0)) * scale;
    g.saveContext();
    g.setStrokeColor(_c(0xCCFFFFFF));
    g.setLineWidth(0.8);
    g.setLineDashPattern([4, 3], 0);
    g.drawEllipse(px(0.0), py(0.0), rPx, rPx);
    g.strokePath();
    g.restoreContext();
  }

  // the study pin sits at local (0,0) by construction
  _sitePin(g, px(0.0), py(0.0));
  _northArrow(g, size, font);
  _scaleBar(g, size, atlasPointsPerGroundMetre(scale, res.pinLat), font);
  g.restoreContext();
}

/// The pin the analyst dropped: a black marker with a white halo so it reads
/// over both the colour ramp and the satellite underlay, labelled with the
/// site name (owner request 2026-08-22).
void _sitePin(PdfGraphics g, double x, double y) {
  g.saveContext();
  // The pin marks a point the reader already knows about from the cover, so it
  // does not need naming twice. Held at partial opacity because it sits over
  // the one place on the map the reader most wants to see.
  g.setGraphicState(const PdfGraphicState(opacity: 0.78));
  for (final pass in [0, 1]) {
    final outline = pass == 0;
    g.setFillColor(outline ? PdfColors.white : _c(0xFF11151A));
    final r = outline ? 5.6 : 4.0;
    final tip = outline ? 13.0 : 10.4;
    g.drawEllipse(x, y + tip - r, r, r);
    g.fillPath();
    g.moveTo(x, y);
    g.lineTo(x - r * 0.72, y + tip - r * 0.9);
    g.lineTo(x + r * 0.72, y + tip - r * 0.9);
    g.fillPath();
  }
  g.setFillColor(PdfColors.white);
  g.drawEllipse(x, y + 9.0, 1.5, 1.5);
  g.fillPath();
  g.restoreContext();
}

/// North is straight up: the projection is UTM, whose grid north differs from
/// true north by well under a degree at these extents.
void _northArrow(PdfGraphics g, PdfPoint size, PdfFont font) {
  // Upper LEFT: a reader entering the page at the title finds it without
  // crossing the map. Drawn white on the dark ground rather than on a plate,
  // so it floats over the imagery instead of punching a hole in it.
  const x = 22.0;
  final y = size.y - 34.0;
  g.saveContext();
  // a soft dark halo keeps it legible over pale imagery
  g.setStrokeColor(_c(0xFF0B0E12));
  g.setLineWidth(2.6);
  g.moveTo(x, y + 20);
  g.lineTo(x - 5, y + 2);
  g.lineTo(x, y + 6);
  g.lineTo(x + 5, y + 2);
  g.closePath();
  g.strokePath();
  g.setFillColor(PdfColors.white);
  g.moveTo(x, y + 20);
  g.lineTo(x - 5, y + 2);
  g.lineTo(x, y + 6);
  g.lineTo(x + 5, y + 2);
  g.fillPath();
  g.setColor(PdfColors.white);
  g.drawString(font, 8, 'N', x - 2.6, y - 10);
  g.restoreContext();
}

/// Page points per GROUND metre, from points per display metre.
///
/// The page is drawn in Web Mercator display metres, which are stretched by
/// 1/cos(latitude). Until 2026-09-18 the scale bar took display metres for
/// ground metres, so a bar labelled 500 m spanned 500 x cos(lat) m of ground
/// — 3% short in Manila, 26% in Chicago, 38% in London. The broken circle
/// beside it always converted; now the bar does too.
double atlasPointsPerGroundMetre(double pointsPerDisplayMetre, double lat) =>
    pointsPerDisplayMetre / math.cos(lat * math.pi / 180.0);

/// A bar in round numbers, sized from this page's own points per ground
/// metre.
void _scaleBar(PdfGraphics g, PdfPoint size, double scale, PdfFont font) {
  const candidates = [20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0];
  var metres = candidates.first;
  for (final c in candidates) {
    if (c * scale <= size.x * 0.22) metres = c;
  }
  final w = metres * scale;
  const x = 18.0, y = 18.0;
  g.saveContext();
  // White on the dark ground, with a dark halo instead of a white plate: map
  // furniture should float over the imagery, not cut a hole in it.
  g.setStrokeColor(_c(0xFF0B0E12));
  g.setLineWidth(3.2);
  g.drawRect(x, y, w, 4);
  g.strokePath();
  // alternating halves, the cartographic convention
  g.setFillColor(PdfColors.white);
  g.drawRect(x, y, w / 2, 4);
  g.fillPath();
  g.setStrokeColor(PdfColors.white);
  g.setLineWidth(0.7);
  g.drawRect(x, y, w, 4);
  g.strokePath();
  final label = metres >= 1000
      ? '${(metres / 1000).toStringAsFixed(metres % 1000 == 0 ? 0 : 1)} km'
      : '${metres.round()} m';
  for (final halo in [true, false]) {
    g.setColor(halo ? _c(0xFF0B0E12) : PdfColors.white);
    for (final d in halo ? const [-0.35, 0.35] : const [0.0]) {
      g.drawString(font, 7, '0', x - 1.5 + d, y + 7);
      g.drawString(font, 7, label, x + w + 4 + d, y - 0.5);
    }
  }
  g.restoreContext();
}

/// True when any part of this segment could land on the page.
///
/// The atlas frames the STUDY area, but the analysed network reaches twice as
/// far — the 2xRmax fetch — so on a metropolitan study most segments fall
/// outside the page entirely. They were still being written into the PDF,
/// clipped only when the reader drew them: a 202k-segment atlas came to
/// 383 MB. Culling here is invisible on the page and removes most of that.
bool _onPage(AtlasData res, int seg, double Function(double) px,
    double Function(double) py, PdfPoint size) {
  final s = res.start[seg], n = res.count[seg];
  if (n == 0) return false;
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (var j = 0; j < n; j++) {
    final x = px(res.xs[s + j]);
    final y = py(res.ys[s + j]);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }
  // a stroke's width can bring a just-off-page segment into view
  const pad = 4.0;
  return maxX >= -pad && minX <= size.x + pad && maxY >= -pad && minY <= size.y + pad;
}

void _poly(PdfGraphics g, AtlasData res, int seg, double Function(double) px,
    double Function(double) py) {
  final s = res.start[seg], n = res.count[seg];
  // Drop vertices that land closer together than a third of a point. OSM
  // geometry is surveyed at metre precision; at 1:20,000 on A4 that is far
  // finer than the page can hold, and writing every vertex made a
  // metropolitan atlas hundreds of megabytes for detail no printer resolves.
  // The last vertex is always kept, so no line ends short.
  const minStep = 0.33;
  var lastX = 0.0, lastY = 0.0;
  var started = false;
  for (var j = 0; j < n; j++) {
    final x = px(res.xs[s + j]);
    final y = py(res.ys[s + j]);
    if (!started) {
      g.moveTo(x, y);
      lastX = x;
      lastY = y;
      started = true;
      continue;
    }
    final last = j == n - 1;
    if (!last && (x - lastX).abs() < minStep && (y - lastY).abs() < minStep) {
      continue;
    }
    g.lineTo(x, y);
    lastX = x;
    lastY = y;
  }
}
