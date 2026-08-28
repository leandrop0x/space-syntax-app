// Pin-drop map: satellite tiles, drag to pan / pinch to zoom, the crosshair
// centre IS the pin (mockup 01). Reports the centre lat/lon as you move.

import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../mercator.dart' as merc;
import '../tiles.dart';

class PinMapView extends StatefulWidget {
  final double initialLat, initialLon;
  final TileProvider tiles;
  final void Function(double lat, double lon) onMoved;
  const PinMapView(
      {super.key,
      required this.initialLat,
      required this.initialLon,
      required this.tiles,
      required this.onMoved});

  @override
  State<PinMapView> createState() => PinMapViewState();
}

class PinMapViewState extends State<PinMapView> {
  late double cx = merc.mercX(widget.initialLon); // centre, mercator metres
  late double cy = merc.mercY(widget.initialLat);
  double mPerPx = 8.0; // zoom level as resolution
  Offset? _lastFocal;
  double _lastScale = 1.0;

  void _report() =>
      widget.onMoved(merc.latFromMercY(cy), merc.lonFromMercX(cx));

  /// Jump the crosshair to a coordinate (the "use my location" button).
  /// Zooms in to street level if the map was zoomed out past it — arriving
  /// at your own position shown as a whole continent helps nobody.
  void moveTo(double lat, double lon) {
    setState(() {
      cx = merc.mercX(lon);
      cy = merc.mercY(lat);
      if (mPerPx > 16.0) mPerPx = 8.0;
    });
    _report();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: GestureDetector(
        onScaleStart: (d) {
          _lastFocal = d.focalPoint;
          _lastScale = 1.0;
        },
        onScaleUpdate: (d) {
          setState(() {
            final delta = d.focalPoint - (_lastFocal ?? d.focalPoint);
            _lastFocal = d.focalPoint;
            cx -= delta.dx * mPerPx;
            cy += delta.dy * mPerPx;
            final s = d.scale / _lastScale;
            _lastScale = d.scale;
            mPerPx = (mPerPx / s).clamp(0.3, 5000.0);
          });
          _report();
        },
        child: CustomPaint(
          painter: _PinMapPainter(widget.tiles, cx, cy, mPerPx),
          child: Stack(children: [
            // crosshair pin at centre
            Center(
              child: IgnorePointer(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.location_on, color: Color(0xFFFF5C38), size: 34),
                  Container(width: 4, height: 4,
                      decoration: const BoxDecoration(
                          color: Color(0xFFFF5C38), shape: BoxShape.circle)),
                  const SizedBox(height: 34),
                ]),
              ),
            ),
            Positioned(
              right: 6,
              bottom: 4,
              child: Text(widget.tiles.source.attribution,
                  style: const TextStyle(fontSize: 8, color: Color(0xCCEDF1F6), shadows: [
                    Shadow(color: Colors.black, blurRadius: 3)
                  ])),
            ),
          ]),
        ),
      ),
    );
  }
}

class _PinMapPainter extends CustomPainter {
  final TileProvider tiles;
  final double cx, cy, mPerPx;
  _PinMapPainter(this.tiles, this.cx, this.cy, this.mPerPx) : super(repaint: tiles);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0C1015));
    var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2).round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final t = 2 * merc.mercHalf / (1 << zi);
    final n = 1 << zi;
    final halfW = size.width / 2 * mPerPx;
    final halfH = size.height / 2 * mPerPx;
    final tx0 = ((cx - halfW + merc.mercHalf) / t).floor();
    final tx1 = ((cx + halfW + merc.mercHalf) / t).floor();
    final ty0 = ((merc.mercHalf - (cy + halfH)) / t).floor();
    final ty1 = ((merc.mercHalf - (cy - halfH)) / t).floor();
    final paint = Paint()..filterQuality = FilterQuality.medium;
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
        final img = tiles.tile(zi, tx, ty);
        if (img == null) continue;
        final mx0 = tx * t - merc.mercHalf;
        final myTop = merc.mercHalf - ty * t;
        final a = Offset(
            size.width / 2 + (mx0 - cx) / mPerPx, size.height / 2 - (myTop - cy) / mPerPx);
        final b = Offset(size.width / 2 + (mx0 + t - cx) / mPerPx,
            size.height / 2 - (myTop - t - cy) / mPerPx);
        canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromPoints(a, b),
            paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PinMapPainter old) =>
      old.cx != cx || old.cy != cy || old.mPerPx != mPerPx;
}
