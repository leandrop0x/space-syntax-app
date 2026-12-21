// Pin-drop map: satellite tiles, drag to pan, pinch / scroll wheel / buttons
// to zoom; the crosshair centre IS the pin (mockup 01). Reports the centre
// lat/lon as you move. Downloaded regions are drawn as outlines, so a pin can
// be placed inside one by eye instead of by typing coordinates.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../mercator.dart' as merc;
import '../regions.dart';
import '../tiles.dart';

class PinMapView extends StatefulWidget {
  final double initialLat, initialLon;
  final TileProvider tiles;
  final void Function(double lat, double lon) onMoved;
  /// downloaded regions to outline on the map (complete in teal, incomplete
  /// in amber); empty when there are none
  final List<Region> regions;
  /// device GPS coordinate (blue dot) when the analyst taps "Your location"
  final (double, double)? myLocation;
  final bool rounded;
  const PinMapView(
      {super.key,
      required this.initialLat,
      required this.initialLon,
      required this.tiles,
      required this.onMoved,
      this.regions = const [],
      this.myLocation,
      this.rounded = true});

  @override
  State<PinMapView> createState() => PinMapViewState();
}

class PinMapViewState extends State<PinMapView> {
  late double cx = merc.mercX(widget.initialLon); // centre, mercator metres
  late double cy = merc.mercY(widget.initialLat);
  double mPerPx = 8.0; // zoom level as resolution
  Offset? _lastFocal;
  double _lastScale = 1.0;
  Size _size = Size.zero; // last laid-out size, for fitBounds and cursor zoom

  static const _minMPerPx = 0.3, _maxMPerPx = 5000.0;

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

  /// Zoom by a factor (> 1 zooms in), about a point on the map if given —
  /// the mouse wheel keeps whatever is under the cursor where it is — or
  /// about the crosshair, which then does not move.
  void zoomBy(double factor, {Offset? at}) {
    setState(() {
      final next = (mPerPx / factor).clamp(_minMPerPx, _maxMPerPx);
      if (at != null && _size != Size.zero) {
        final dx = at.dx - _size.width / 2, dy = at.dy - _size.height / 2;
        cx += dx * (mPerPx - next);
        cy -= dy * (mPerPx - next);
      }
      mPerPx = next;
    });
    _report();
  }

  /// Frame a bounding box — a downloaded region — with a little margin, and
  /// put the crosshair at its centre.
  void fitBounds(double south, double west, double north, double east) {
    final x0 = merc.mercX(west), x1 = merc.mercX(east);
    final y0 = merc.mercY(south), y1 = merc.mercY(north);
    setState(() {
      cx = (x0 + x1) / 2;
      cy = (y0 + y1) / 2;
      if (_size != Size.zero) {
        mPerPx = (math.max((x1 - x0) / _size.width, (y1 - y0) / _size.height) * 1.15)
            .clamp(_minMPerPx, _maxMPerPx);
      }
    });
    _report();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      _size = Size(c.maxWidth, c.maxHeight);
      return ClipRRect(
        borderRadius:
            widget.rounded ? BorderRadius.circular(16) : BorderRadius.zero,
        child: Listener(
          // scroll wheel and two-finger scroll: zoom about the cursor. Without
          // this a Mac with a mouse could not zoom the pin map at all, which
          // is why coordinates were being typed instead of pins dropped.
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              zoomBy(math.exp(-e.scrollDelta.dy / 300), at: e.localPosition);
            }
          },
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
                mPerPx = (mPerPx / s).clamp(_minMPerPx, _maxMPerPx);
              });
              _report();
            },
            child: CustomPaint(
              painter: _PinMapPainter(
                widget.tiles,
                cx,
                cy,
                mPerPx,
                widget.regions,
                widget.myLocation,
              ),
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
                  left: 10,
                  right: 146,
                  bottom: 6,
                  child: Text(widget.tiles.source.attribution,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.left,
                      style: const TextStyle(fontSize: 8.5, color: Color(0xCCEDF1F6), shadows: [
                        Shadow(color: Colors.black, blurRadius: 3)
                      ])),
                ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

class _PinMapPainter extends CustomPainter {
  final TileProvider tiles;
  final double cx, cy, mPerPx;
  final List<Region> regions;
  final (double, double)? myLocation;
  _PinMapPainter(
    this.tiles,
    this.cx,
    this.cy,
    this.mPerPx,
    this.regions,
    this.myLocation,
  ) : super(repaint: tiles);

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
    // downloaded regions: outline, faint fill, and the name when there is room
    for (final r in regions) {
      final rect = Rect.fromPoints(
        Offset(size.width / 2 + (merc.mercX(r.west) - cx) / mPerPx,
            size.height / 2 - (merc.mercY(r.north) - cy) / mPerPx),
        Offset(size.width / 2 + (merc.mercX(r.east) - cx) / mPerPx,
            size.height / 2 - (merc.mercY(r.south) - cy) / mPerPx),
      );
      if (!rect.overlaps(Offset.zero & size)) continue;
      final edge = r.complete ? const Color(0xFF3FB3C6) : const Color(0xFFE8A28A);
      canvas.drawRect(rect, Paint()..color = edge.withValues(alpha: 0.10));
      canvas.drawRect(
          rect,
          Paint()
            ..color = edge
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
      if (rect.width > 70 && rect.height > 30) {
        final tp = TextPainter(
          text: TextSpan(
              text: r.complete ? r.name : '${r.name} (incomplete)',
              style: TextStyle(
                  color: edge,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: const [Shadow(color: Colors.black, blurRadius: 3)])),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: rect.width - 12);
        tp.paint(canvas, rect.topLeft + const Offset(6, 4));
      }
    }
    if (myLocation != null) {
      final (lat, lon) = myLocation!;
      final pt = Offset(
        size.width / 2 + (merc.mercX(lon) - cx) / mPerPx,
        size.height / 2 - (merc.mercY(lat) - cy) / mPerPx,
      );
      if ((Offset.zero & size).inflate(20).contains(pt)) {
        canvas.drawCircle(pt, 14, Paint()..color = const Color(0x382D8CFF));
        canvas.drawCircle(pt, 7.5, Paint()..color = Colors.white);
        canvas.drawCircle(pt, 5.5, Paint()..color = const Color(0xFF2D8CFF));
      }
    }
  }

  @override
  bool shouldRepaint(_PinMapPainter old) =>
      old.cx != cx ||
      old.cy != cy ||
      old.mPerPx != mPerPx ||
      old.regions.length != regions.length ||
      old.myLocation != myLocation;
}
