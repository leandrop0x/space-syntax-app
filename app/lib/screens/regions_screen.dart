// Map regions (issue #25): download an area once, anywhere in the world, and
// every study inside it loads from disk instead of waiting on OSM servers.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../location.dart';
import '../mercator.dart' as merc;
import '../regions.dart';
import '../tiles.dart';

const _bg = Color(0xFF10141A);
const _mapBg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class RegionsScreen extends StatefulWidget {
  /// where to centre the picker when opened fresh
  final double startLat, startLon;
  const RegionsScreen({super.key, this.startLat = 14.55, this.startLon = 121.02});

  @override
  State<RegionsScreen> createState() => _RegionsScreenState();
}

class _RegionsScreenState extends State<RegionsScreen> {
  String get _docs => '${Directory.systemTemp.parent.path}/Documents';
  late double _lat = widget.startLat, _lon = widget.startLon;
  double _sizeKm = 20;
  final _nameCtl = TextEditingController();
  bool _downloading = false;
  bool _locating = false;
  RegionProgress? _progress;
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$_docs/tiles'));

  // the square being offered, from the centre and the chosen width
  (double, double, double, double) get _bbox {
    final dLat = (_sizeKm * 1000) / 2 / 110600.0;
    final dLon =
        (_sizeKm * 1000) / 2 / (111320.0 * math.cos(_lat * math.pi / 180));
    return (_lat - dLat, _lon - dLon, _lat + dLat, _lon + dLon);
  }

  /// Centre the region square on where the device is now — the natural first
  /// step when downloading the area you are standing in, anywhere on earth.
  Future<void> _locate() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final (lat, lon) = await currentLatLon();
      setState(() {
        _lat = lat;
        _lon = lon;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _download() async {
    final (s, w, n, e) = _bbox;
    final name = _nameCtl.text.trim().isEmpty
        ? '${_lat.toStringAsFixed(2)}, ${_lon.toStringAsFixed(2)}'
        : _nameCtl.text.trim();
    setState(() {
      _downloading = true;
      _progress = null;
    });
    try {
      await downloadRegion(
        docs: _docs,
        name: name,
        south: s,
        west: w,
        north: n,
        east: e,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('"$name" is ready to use offline')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$err')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final regions = listRegions(_docs);
    final (s, w, n, e) = _bbox;
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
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
                      child: const Icon(Icons.arrow_back,
                          size: 18, color: Color(0xFFB8C2CE)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Map regions',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w600, color: _text)),
                      Text('Download an area once - studies inside it need no network',
                          style: TextStyle(fontSize: 12, color: _dim)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                // picker map
                SizedBox(
                  height: 240,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Stack(children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _RegionPainter(_lat, _lon, _sizeKm, _tiles),
                          size: Size.infinite,
                        ),
                      ),
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: Tooltip(
                          message: 'Use my location',
                          child: InkWell(
                            onTap: _locating ? null : _locate,
                            borderRadius: BorderRadius.circular(22),
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: const Color(0xE6161B22),
                                border: Border.all(color: _border),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: _locating
                                  ? const Padding(
                                      padding: EdgeInsets.all(12),
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: _dim))
                                  : const Icon(Icons.my_location,
                                      size: 18, color: Color(0xFFB8C2CE)),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _nameCtl,
                      style: const TextStyle(color: _text, fontSize: 14),
                      decoration: const InputDecoration(
                        labelText: 'Region name',
                        labelStyle: TextStyle(color: _dim, fontSize: 13),
                        hintText: 'e.g. Metro Manila, Barcelona',
                        hintStyle: TextStyle(color: _dim, fontSize: 13),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  const Text('Centre', style: TextStyle(color: _dim, fontSize: 13)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: _lat.toStringAsFixed(4)),
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: _text, fontSize: 14, fontFamily: 'monospace'),
                      onSubmitted: (v) =>
                          setState(() => _lat = double.tryParse(v) ?? _lat),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: _lon.toStringAsFixed(4)),
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: _text, fontSize: 14, fontFamily: 'monospace'),
                      onSubmitted: (v) =>
                          setState(() => _lon = double.tryParse(v) ?? _lon),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Text('${_sizeKm.round()} km across',
                      style: const TextStyle(color: _text, fontSize: 13.5)),
                  Expanded(
                    child: Slider(
                      value: _sizeKm,
                      min: 5,
                      max: 60,
                      divisions: 11,
                      onChanged: (v) => setState(() => _sizeKm = v),
                    ),
                  ),
                ]),
                Text(estimateRegionSize(s, w, n, e),
                    style: const TextStyle(fontSize: 12, color: _dim)),
                const SizedBox(height: 10),
                if (_downloading) ...[
                  LinearProgressIndicator(
                    value: _progress == null || _progress!.total == 0
                        ? null
                        : _progress!.done / _progress!.total,
                    minHeight: 4,
                    backgroundColor: _border,
                    color: const Color(0xFF3FB3C6),
                  ),
                  const SizedBox(height: 6),
                  Text(
                      _progress == null
                          ? 'Starting…'
                          : '${_progress!.done} / ${_progress!.total} cells - '
                              '${(_progress!.bytes / 1e6).toStringAsFixed(1)} MB - '
                              '${_progress!.message}',
                      style: const TextStyle(fontSize: 12, color: _dim)),
                ] else
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _download,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _text,
                        foregroundColor: _bg,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Download this area'),
                    ),
                  ),
                const SizedBox(height: 14),
                const Text('DOWNLOADED',
                    style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.4,
                        color: _dim,
                        fontFamily: 'monospace')),
                const SizedBox(height: 6),
                Expanded(
                  child: regions.isEmpty
                      ? const Text(
                          'None yet. Without a region, studies download their own '
                          'map each time - slower, and dependent on public OSM servers.',
                          style: TextStyle(color: _dim, fontSize: 12.5, height: 1.5))
                      : ListView.separated(
                          itemCount: regions.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final r = regions[i];
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _surface,
                                border: Border.all(color: _border),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(children: [
                                const Icon(Icons.public, size: 18, color: Color(0xFF7BE38B)),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(r.name,
                                            style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w600,
                                                color: _text)),
                                        Text(
                                            '${r.widthKm.round()} x ${r.heightKm.round()} km - '
                                            '${(r.bytes / 1e6).toStringAsFixed(0)} MB - '
                                            'OSM ${r.timestamp.split("T").first}',
                                            style: const TextStyle(
                                                fontSize: 11.5, color: _dim)),
                                      ]),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 18, color: _dim),
                                  onPressed: () {
                                    deleteRegion(_docs, r.id);
                                    setState(() {});
                                  },
                                ),
                              ]),
                            );
                          },
                        ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Satellite preview with the chosen square drawn on it.
class _RegionPainter extends CustomPainter {
  final double lat, lon, sizeKm;
  final TileProvider tiles;
  _RegionPainter(this.lat, this.lon, this.sizeKm, this.tiles)
      : super(repaint: tiles);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _mapBg);
    // show roughly twice the chosen square so the context is visible
    final spanM = sizeKm * 1000 * 2;
    final mPerPx = spanM / size.width;
    var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2).round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final t = 2 * merc.mercHalf / (1 << zi);
    final cx = merc.mercX(lon), cy = merc.mercY(lat);
    double sx(double mx) => (mx - cx) / mPerPx + size.width / 2;
    double sy(double my) => (cy - my) / mPerPx + size.height / 2;
    final n = 1 << zi;
    final half = spanM / 2;
    final tx0 = ((cx - half + merc.mercHalf) / t).floor();
    final tx1 = ((cx + half + merc.mercHalf) / t).floor();
    final ty0 = ((merc.mercHalf - (cy + half)) / t).floor();
    final ty1 = ((merc.mercHalf - (cy - half)) / t).floor();
    final paint = Paint()..filterQuality = FilterQuality.medium;
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
        final img = tiles.tile(zi, tx, ty);
        if (img == null) continue;
        final mx0 = tx * t - merc.mercHalf;
        final myTop = merc.mercHalf - ty * t;
        canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromPoints(Offset(sx(mx0), sy(myTop)),
                Offset(sx(mx0 + t), sy(myTop - t))),
            paint);
      }
    }
    // the square being offered
    final halfPx = (sizeKm * 1000 / 2) / mPerPx;
    final rect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: halfPx * 2,
        height: halfPx * 2);
    canvas.drawRect(
        rect,
        Paint()
          ..color = const Color(0x223FB3C6)
          ..style = PaintingStyle.fill);
    canvas.drawRect(
        rect,
        Paint()
          ..color = const Color(0xFF3FB3C6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_RegionPainter old) =>
      old.lat != lat || old.lon != lon || old.sizeKm != sizeKm;
}
