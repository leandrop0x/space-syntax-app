// Cleaned-network inspector (issue #7): the cleaned graph over satellite,
// pinch-zoom with constant screen strokes, tap a line for its name / class /
// length. Opens from the pipeline screen after cleanup and stays usable while
// stage 3 runs underneath (it works on its own snapshot of the network).

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/material.dart';
import '../mercator.dart' as merc;
import '../models.dart' show LineProps;
import '../tiles.dart';

const _bg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class InspectorScreen extends StatefulWidget {
  final List<List<Offset>> lines; // pin-relative mercator metres
  final List<LineProps> props; // parallel to lines (may be empty)
  final String summary; // cleanup note shown under the title
  final double pinLat, pinLon;
  const InspectorScreen(
      {super.key,
      required this.lines,
      required this.props,
      required this.summary,
      required this.pinLat,
      required this.pinLon});

  @override
  State<InspectorScreen> createState() => _InspectorScreenState();
}

class _InspectorScreenState extends State<InspectorScreen> {
  final _transform = TransformationController();
  late final TileProvider _tiles = TileProvider(
      esriWorldImagery, Directory('${Directory.systemTemp.parent.path}/Documents/tiles'));
  double satOpacity = 0.5;
  int? selected;
  Size _mapSize = Size.zero;
  late final Rect bounds = _boundsOf(widget.lines);
  // Junction grips (degree >= 3) and dead-end glyphs (degree == 1),
  // computed from line-endpoint coincidence (owner legend spec, issue #12).
  late final (List<Offset>, List<Offset>) _markers = _computeMarkers(widget.lines);

  static (List<Offset>, List<Offset>) _computeMarkers(List<List<Offset>> lines) {
    final degree = <(int, int), int>{};
    final pos = <(int, int), Offset>{};
    (int, int) key(Offset p) => ((p.dx * 100).round(), (p.dy * 100).round());
    for (final l in lines) {
      for (final p in [l.first, l.last]) {
        final k = key(p);
        degree[k] = (degree[k] ?? 0) + 1;
        pos[k] = p;
      }
    }
    final junctions = <Offset>[];
    final deadEnds = <Offset>[];
    degree.forEach((k, d) {
      if (d >= 3) {
        junctions.add(pos[k]!);
      } else if (d == 1) {
        deadEnds.add(pos[k]!);
      }
    });
    return (junctions, deadEnds);
  }

  static Rect _boundsOf(List<List<Offset>> lines) {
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
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  void _handleTap(Offset screenPos) {
    final fit = _InspectorPainter.fitFor(bounds, _mapSize);
    final scene = _transform.toScene(screenPos);
    int? best;
    var bestD = 14.0 / _transform.value.getMaxScaleOnAxis();
    for (var i = 0; i < widget.lines.length; i++) {
      final l = widget.lines[i];
      for (var j = 0; j + 1 < l.length; j++) {
        final a = fit.toCanvas(l[j]);
        final b = fit.toCanvas(l[j + 1]);
        final d = _distToSeg(scene, a, b);
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
    }
    setState(() => selected = best);
  }

  double _distToSeg(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.distanceSquared;
    if (len2 == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SizedBox.expand(
          child: Stack(children: [
        Positioned.fill(
          child: LayoutBuilder(builder: (context, c) {
            _mapSize = Size(c.maxWidth, c.maxHeight);
            return GestureDetector(
              onTapUp: (d) => _handleTap(d.localPosition),
              child: InteractiveViewer(
                transformationController: _transform,
                maxScale: 40,
                minScale: 0.5,
                child: CustomPaint(
                  size: _mapSize,
                  painter: _InspectorPainter(widget.lines, bounds, selected,
                      _transform, _tiles, satOpacity, widget.pinLat, widget.pinLon,
                      _markers.$1, _markers.$2),
                ),
              ),
            );
          }),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(children: [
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
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: _surface.withValues(alpha: 0.92),
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('Cleaned network',
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _text)),
                    Text(widget.summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace', color: _dim)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        Positioned(right: 12, bottom: selected == null ? 24 : 120, child: _satSlider()),
        Positioned(left: 16, bottom: selected == null ? 44 : 140, child: _legend()),
        Positioned(left: 16, bottom: selected == null ? 28 : 124, child: _attribution()),
        if (selected != null)
          Positioned(left: 0, right: 0, bottom: 0, child: _detailChip(selected!)),
      ])),
    );
  }

  Widget _satSlider() {
    return Container(
      width: 130,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: _surface.withValues(alpha: 0.92),
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const Icon(Icons.satellite_alt, size: 14, color: _dim),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: SliderComponentShape.noOverlay,
              activeTrackColor: _text,
              inactiveTrackColor: _border,
              thumbColor: _text,
            ),
            child: Slider(
              value: satOpacity,
              onChanged: (v) => setState(() => satOpacity = v),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _legend() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: _surface.withValues(alpha: 0.9),
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 8, color: _text),
        SizedBox(width: 4),
        Text('junction', style: TextStyle(fontSize: 10.5, color: _dim)),
        SizedBox(width: 10),
        Text('◇', style: TextStyle(fontSize: 12, color: Color(0xFFE8A28A))),
        SizedBox(width: 4),
        Text('dead end', style: TextStyle(fontSize: 10.5, color: _dim)),
        SizedBox(width: 10),
        Text('zoom in to see', style: TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, color: _dim)),
      ]),
    );
  }

  Widget _attribution() {
    return Text('Esri World Imagery - (c) OpenStreetMap contributors',
        style: TextStyle(fontSize: 9, color: _dim.withValues(alpha: 0.8)));
  }

  Widget _detailChip(int i) {
    final p = i < widget.props.length ? widget.props[i] : null;
    final name = (p?.name?.isNotEmpty ?? false) ? p!.name! : 'Unnamed way';
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xF2161B22),
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  style: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.w600, color: _text)),
              const SizedBox(height: 2),
              Text(
                  '${p?.highway ?? '?'} - ${p == null ? '?' : p.lengthM.toStringAsFixed(0)} m',
                  style: const TextStyle(
                      fontSize: 12, fontFamily: 'monospace', color: Color(0xFF9AA5B2))),
            ]),
          ),
          InkWell(
            onTap: () => setState(() => selected = null),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.close, size: 18, color: _dim),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Fit {
  final double scale;
  final Offset origin;
  final Rect bounds;
  _Fit(this.scale, this.origin, this.bounds);
  Offset toCanvas(Offset local) =>
      Offset((local.dx - bounds.left) * scale, (bounds.bottom - local.dy) * scale) + origin;
  Offset fromCanvas(Offset canvas) {
    final c = canvas - origin;
    return Offset(bounds.left + c.dx / scale, bounds.bottom - c.dy / scale);
  }
}

class _InspectorPainter extends CustomPainter {
  final List<List<Offset>> lines;
  final Rect bounds;
  final int? selected;
  final TransformationController transform;
  final TileProvider tiles;
  final double satOpacity;
  final double pinLat, pinLon;
  final List<Offset> junctions;
  final List<Offset> deadEnds;
  late final double pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
  _InspectorPainter(this.lines, this.bounds, this.selected, this.transform,
      this.tiles, this.satOpacity, this.pinLat, this.pinLon, this.junctions,
      this.deadEnds)
      : super(repaint: Listenable.merge([transform, tiles]));

  static _Fit fitFor(Rect b, Size size) {
    final scale = 0.92 * math.min(size.width / b.width, size.height / b.height);
    final origin = Offset(
      (size.width - b.width * scale) / 2,
      (size.height - b.height * scale) / 2,
    );
    return _Fit(scale, origin, b);
  }

  void _paintTiles(Canvas canvas, Size size, _Fit fit, double viewerScale) {
    final inv = Matrix4.inverted(transform.value);
    final sceneRect = MatrixUtils.transformRect(inv, Offset.zero & size);
    final mPerScreenPx = 1.0 / (fit.scale * viewerScale);
    var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerScreenPx) / math.ln2).round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final t = 2 * merc.mercHalf / (1 << zi);
    final tl = fit.fromCanvas(sceneRect.topLeft);
    final br = fit.fromCanvas(sceneRect.bottomRight);
    final minMx = math.min(tl.dx, br.dx) + pinMx, maxMx = math.max(tl.dx, br.dx) + pinMx;
    final minMy = math.min(tl.dy, br.dy) + pinMy, maxMy = math.max(tl.dy, br.dy) + pinMy;
    final tx0 = ((minMx + merc.mercHalf) / t).floor();
    final tx1 = ((maxMx + merc.mercHalf) / t).floor();
    final ty0 = ((merc.mercHalf - maxMy) / t).floor();
    final ty1 = ((merc.mercHalf - minMy) / t).floor();
    final n = 1 << zi;
    final paint = Paint()
      ..color = Color.fromRGBO(255, 255, 255, satOpacity)
      ..filterQuality = FilterQuality.medium;
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
        final img = tiles.tile(zi, tx, ty);
        if (img == null) continue;
        final mx0 = tx * t - merc.mercHalf;
        final myTop = merc.mercHalf - ty * t;
        final a = fit.toCanvas(Offset(mx0 - pinMx, myTop - pinMy));
        final b = fit.toCanvas(Offset(mx0 + t - pinMx, myTop - t - pinMy));
        canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromPoints(a, b),
            paint);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _bg);
    final fit = fitFor(bounds, size);
    final z = transform.value.getMaxScaleOnAxis();
    if (satOpacity > 0.01) {
      _paintTiles(canvas, size, fit, z);
    }
    final paint = Paint()
      ..color = const Color(0xFF3FB3C6)
      ..strokeWidth = 1.0 / z
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final all = Path();
    for (final l in lines) {
      for (var j = 0; j < l.length; j++) {
        final p = fit.toCanvas(l[j]);
        if (j == 0) {
          all.moveTo(p.dx, p.dy);
        } else {
          all.lineTo(p.dx, p.dy);
        }
      }
    }
    canvas.drawPath(all, paint);
    if (selected != null && selected! < lines.length) {
      final glow = Paint()
        ..color = Colors.white
        ..strokeWidth = 4 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      final l = lines[selected!];
      for (var j = 0; j < l.length; j++) {
        final p = fit.toCanvas(l[j]);
        if (j == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, glow);
    }
    // Topology markers (issue #12 legend): junction grips as filled dots,
    // dead-ends as hollow diamonds. Zoom-gated so the far view stays clean.
    if (z >= 3.0) {
      final jPaint = Paint()..color = const Color(0xFFEDF1F6);
      final jRing = Paint()
        ..color = const Color(0xFF0C1015)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0 / z;
      for (final j in junctions) {
        final p = fit.toCanvas(j);
        canvas.drawCircle(p, 2.6 / z, jPaint);
        canvas.drawCircle(p, 2.6 / z, jRing);
      }
      final dPaint = Paint()
        ..color = const Color(0xFFE8A28A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 / z;
      for (final d in deadEnds) {
        final p = fit.toCanvas(d);
        final r = 3.2 / z;
        final diamond = Path()
          ..moveTo(p.dx, p.dy - r)
          ..lineTo(p.dx + r, p.dy)
          ..lineTo(p.dx, p.dy + r)
          ..lineTo(p.dx - r, p.dy)
          ..close();
        canvas.drawPath(diamond, dPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_InspectorPainter old) =>
      old.lines != lines || old.selected != selected || old.satOpacity != satOpacity;
}
