// Staged analysis pipeline (user-facing): four explicit steps with the data
// shown as it exists at each stage, run by separate buttons —
//   1. Load     network + satellite context collected
//   2. Cleanup  automatic simplification + gates
//   3. Analyze  raw angular measures (NC / TD / CH)
//   4. Normalize NACH / NAIN, exports, results screen
// Also provides the headless runner used by gate re-runs and saved studies.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/material.dart';
import 'engine.dart' as engine;
import 'mercator.dart' as merc;
import 'models.dart';
import 'screens/results_screen.dart';

const _bg = Color(0xFF10141A);
const _mapBg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class StudyParams {
  final double lat, lon, studyM;
  final List<double> radii;
  final bool includePrivate;
  final String docs;
  StudyParams({
    required this.lat,
    required this.lon,
    required this.studyM,
    required this.radii,
    required this.includePrivate,
    required this.docs,
  });

  String cfgJson(List<Map<String, double>> gates) => jsonEncode({
        'pin_lat': lat,
        'pin_lon': lon,
        'study_radius_m': studyM,
        'radii': radii,
        'include_rn': true,
        'include_private_roads': includePrivate,
        'gates': gates,
      });
}

/// Headless full pipeline (gate re-runs, saved-study re-runs).
Future<String> runFullPipeline(
    StudyParams p, String extract, List<Map<String, double>> gates) async {
  await engine.stageFree();
  void check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  check(await engine.stageLoad(p.cfgJson(gates), extract));
  check(await engine.stageClean());
  check(await engine.stageAnalyze());
  final out = await engine.stageNormalize(
      jsonEncode({'export_dir': '${p.docs}/export_latest'}));
  check(out);
  await engine.stageFree();
  return out;
}

void saveStudy(StudyParams p, List<Map<String, double>> gates, String finalPayload) {
  final id = '${p.lat.toStringAsFixed(4)}_${p.lon.toStringAsFixed(4)}';
  final dir = Directory('${p.docs}/studies/$id')..createSync(recursive: true);
  File('${dir.path}/engine_out.json').writeAsStringSync(finalPayload);
  File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
    'lat': p.lat,
    'lon': p.lon,
    'study_m': p.studyM,
    'include_private': p.includePrivate,
    'radii': p.radii,
    'gates': gates.length,
    'saved': DateTime.now().toIso8601String(),
  }));
}

class _NetPreview {
  final List<List<Offset>> lines;
  final Map<String, dynamic> counts;
  _NetPreview(this.lines, this.counts);
}

_NetPreview _parsePreview(String payload, double pinLat, double pinLon) {
  final v = jsonDecode(payload) as Map<String, dynamic>;
  final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
  final lines = <List<Offset>>[];
  for (final line in (v['network'] as List? ?? [])) {
    final pts = <Offset>[];
    for (final c in (line as List)) {
      pts.add(Offset(merc.mercX((c[0] as num).toDouble()) - pinMx,
          merc.mercY((c[1] as num).toDouble()) - pinMy));
    }
    if (pts.length >= 2) lines.add(pts);
  }
  return _NetPreview(lines, (v['counts'] as Map<String, dynamic>?) ?? {});
}

// Top-level isolate wrappers: closures created here capture a clean context
// (State-method closures capture async frames, which are unsendable).
Future<_NetPreview> _parsePreviewBg(String payload, double lat, double lon) =>
    Isolate.run(() => _parsePreview(payload, lat, lon));

Future<Map<String, dynamic>> _parseCountsBg(String payload) =>
    Isolate.run(() {
      final v = jsonDecode(payload) as Map<String, dynamic>;
      return (v['counts'] as Map<String, dynamic>?) ?? {};
    });

Future<StudyResults> _parseResultsBg(String payload, double lat, double lon) =>
    Isolate.run(() => StudyResults.parse(payload, lat, lon));

enum _St { idle, running, done, failed }

class PipelineScreen extends StatefulWidget {
  final StudyParams params;
  final String extract;
  final List<Map<String, double>> gates;
  final void Function(List<Map<String, double>>)? onGatesSaved;
  final bool autoRun;
  const PipelineScreen(
      {super.key,
      required this.params,
      required this.extract,
      this.gates = const [],
      this.onGatesSaved,
      this.autoRun = false});

  @override
  State<PipelineScreen> createState() => _PipelineScreenState();
}

class _PipelineScreenState extends State<PipelineScreen> {
  final st = List<_St>.filled(4, _St.idle);
  final note = List<String>.filled(4, '');
  String? error;
  _NetPreview? preview;
  bool previewIsCleaned = false;
  String? finalPayload;
  StudyResults? results;

  @override
  void initState() {
    super.initState();
    engine.stageFree();
    if (widget.autoRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runAll());
    }
  }

  Future<void> _runAll() async {
    for (var i = 0; i < 4; i++) {
      if (st[i] != _St.done) {
        await _runStage(i);
        if (st[i] == _St.failed) return;
      }
    }
  }

  Future<void> _runStage(int i) async {
    setState(() {
      st[i] = _St.running;
      error = null;
    });
    // locals only: Isolate.run closures must not capture `widget`/`this`
    final la = widget.params.lat, lo = widget.params.lon;
    try {
      switch (i) {
        case 0:
          final out = await engine.stageLoad(
              widget.params.cfgJson(widget.gates), widget.extract);
          _check(out);
          final pv = await _parsePreviewBg(out, la, lo);
          final hdr = jsonDecode(out) as Map<String, dynamic>;
          setState(() {
            preview = pv;
            previewIsCleaned = false;
            note[0] =
                '${pv.counts['edges']} raw links - ${pv.counts['network_km']} km - ${hdr['source'] ?? '?'} @ ${(hdr['timestamp'] ?? '').toString().split('T').first}';
          });
        case 1:
          final out = await engine.stageClean();
          _check(out);
          final v = jsonDecode(out) as Map<String, dynamic>;
          final sum = (v['summary'] as Map<String, dynamic>?) ?? {};
          final pv = await _parsePreviewBg(out, la, lo);
          setState(() {
            preview = pv;
            previewIsCleaned = true;
            note[1] =
                '${sum['roundabouts_collapsed']} roundabouts - ${sum['twin_pairs_merged']} twin pairs - ${sum['stubs_trimmed']} stubs - ${sum['gates_applied']} gates';
          });
        case 2:
          final out = await engine.stageAnalyze();
          _check(out);
          final counts = await _parseCountsBg(out);
          setState(() {
            note[2] =
                '${counts['segments']} segments - ${counts['in_study']} in study area - NC/TD/CH computed';
          });
        case 3:
          final out = await engine.stageNormalize(
              jsonEncode({'export_dir': '${widget.params.docs}/export_latest'}));
          _check(out);
          final res = await _parseResultsBg(out, la, lo);
          finalPayload = out;
          saveStudy(widget.params, widget.gates, out);
          await engine.stageFree();
          setState(() {
            results = res;
            note[3] = 'NACH & NAIN across ${res.radii.length} radii - bundle exported to Files';
          });
      }
      setState(() => st[i] = _St.done);
    } catch (e) {
      setState(() {
        st[i] = _St.failed;
        error = '$e';
      });
    }
  }

  void _check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  void _openResults() {
    if (results == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results!,
              place:
                  '${widget.params.lat.toStringAsFixed(4)}, ${widget.params.lon.toStringAsFixed(4)}',
              gates: widget.gates,
              onRerun: (g) async {
                widget.onGatesSaved?.call(g);
                final p = widget.params;
                final out = await runFullPipeline(p, widget.extract, g);
                saveStudy(p, g, out);
                return _parseResultsBg(out, p.lat, p.lon);
              },
            )));
  }

  static const titles = ['Load network', 'Network cleanup', 'Segment analysis', 'Normalisation'];
  static const subtitles = [
    'Street lines + satellite context for the study area',
    'Roundabouts, twins, slip roads, stubs - and your gates',
    'Angular choice, total depth, node count per radius',
    'NACH / NAIN - the comparable measures - and export',
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _surface,
                        border: Border.all(color: _border),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: const Icon(Icons.arrow_back, size: 18, color: Color(0xFFB8C2CE)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Study pipeline',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: _text)),
                      Text(
                          '${widget.params.lat.toStringAsFixed(4)}, ${widget.params.lon.toStringAsFixed(4)} - ${widget.gates.length} gates',
                          style: const TextStyle(fontSize: 12, fontFamily: 'monospace', color: _dim)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: _mapBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: preview == null
                          ? const Center(
                              child: Text('Network preview appears here after Load',
                                  style: TextStyle(color: _dim, fontSize: 13)))
                          : CustomPaint(
                              painter: _PreviewPainter(preview!.lines, previewIsCleaned),
                              size: Size.infinite,
                            ),
                    ),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0x33E23B2B),
                      border: Border.all(color: const Color(0xFFE23B2B)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(error!,
                        maxLines: 4,
                        style: const TextStyle(fontSize: 12, color: _text, fontFamily: 'monospace')),
                  ),
                ],
                const SizedBox(height: 10),
                for (var i = 0; i < 4; i++) _stageCard(i),
                if (results != null) ...[
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _text,
                        foregroundColor: _bg,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
                      ),
                      onPressed: _openResults,
                      child: const Text('Open results',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stageCard(int i) {
    final enabled = i == 0 || st[i - 1] == _St.done;
    final s = st[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: s == _St.failed ? const Color(0xFFE23B2B) : _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: s == _St.done ? const Color(0xFF3FB566) : const Color(0xFF1E252E),
            borderRadius: BorderRadius.circular(9),
          ),
          child: s == _St.done
              ? const Icon(Icons.check, size: 16, color: _bg)
              : Text('${i + 1}',
                  style: const TextStyle(
                      fontSize: 13, fontFamily: 'monospace', color: Color(0xFFB8C2CE))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titles[i],
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _text)),
            Text(note[i].isEmpty ? subtitles[i] : note[i],
                style: TextStyle(
                    fontSize: 11.5,
                    color: note[i].isEmpty ? _dim : const Color(0xFF9AA5B2),
                    fontFamily: note[i].isEmpty ? null : 'monospace')),
          ]),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 38,
          child: s == _St.running
              ? const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                      width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: _dim)),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: s == _St.done ? _dim : _bg,
                    backgroundColor: s == _St.done ? Colors.transparent : _text,
                    side: BorderSide(color: s == _St.done ? _border : _text),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
                  ),
                  onPressed: !enabled
                      ? null
                      : () => _runStage(i),
                  child: Text(s == _St.done ? 'Re-run' : s == _St.failed ? 'Retry' : 'Run',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ),
        ),
      ]),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  final List<List<Offset>> lines;
  final bool cleaned;
  _PreviewPainter(this.lines, this.cleaned);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _mapBg);
    if (lines.isEmpty) return;
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final l in lines) {
      for (final p in l) {
        minX = math.min(minX, p.dx);
        minY = math.min(minY, p.dy);
        maxX = math.max(maxX, p.dx);
        maxY = math.max(maxY, p.dy);
      }
    }
    final scale = 0.95 * math.min(size.width / (maxX - minX), size.height / (maxY - minY));
    final ox = (size.width - (maxX - minX) * scale) / 2;
    final oy = (size.height - (maxY - minY) * scale) / 2;
    final paint = Paint()
      ..color = cleaned ? const Color(0xFF3FB3C6) : const Color(0xFF55606E)
      ..strokeWidth = 0.7
      ..style = PaintingStyle.stroke;
    for (final l in lines) {
      final path = Path();
      for (var i = 0; i < l.length; i++) {
        final x = (l[i].dx - minX) * scale + ox;
        final y = (maxY - l[i].dy) * scale + oy;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => old.lines != lines || old.cleaned != cleaned;
}
