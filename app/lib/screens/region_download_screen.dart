// Download a map region (issue #25): pick anywhere in the world, choose an
// area 5 to 60 km across, and fetch it once as 0.05-degree cells. This is the
// "new area" step off the Regions page; the page itself lists what is
// downloaded.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../location.dart';
import '../mercator.dart' as merc;
import '../paths.dart';
import '../regions.dart';
import '../tiles.dart';
import 'breakpoints.dart';
import 'nav.dart';
import 'place_search_field.dart';

const _bg = Color(0xFF10141A);
const _mapBg = Color(0xFF0C1015);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class RegionDownloadScreen extends StatefulWidget {
  /// where to centre the picker when opened
  final double startLat, startLon;
  const RegionDownloadScreen(
      {super.key, this.startLat = 14.55, this.startLon = 121.02});

  @override
  State<RegionDownloadScreen> createState() => _RegionDownloadScreenState();
}

class _RegionDownloadScreenState extends State<RegionDownloadScreen> {
  String get _docs => appDocs;
  late double _lat = widget.startLat, _lon = widget.startLon;
  double _sizeKm = 20;
  final _nameCtl = TextEditingController();
  late final _latCtl = TextEditingController(text: _lat.toStringAsFixed(4));
  late final _lonCtl = TextEditingController(text: _lon.toStringAsFixed(4));
  bool _downloading = false;
  bool _stopping = false;
  bool _locating = false;
  RegionProgress? _progress;
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$_docs/tiles'));

  @override
  void dispose() {
    _nameCtl.dispose();
    _latCtl.dispose();
    _lonCtl.dispose();
    _tiles.dispose();
    super.dispose();
  }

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
        _latCtl.text = _lat.toStringAsFixed(4);
        _lonCtl.text = _lon.toStringAsFixed(4);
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
    // Named before anything is fetched when the analyst typed a name; else
    // named from the map's own main roads once the first cells arrive (P11)
    // — never from a geocoding service, and always renameable.
    final typed = _nameCtl.text.trim();
    final name = typed.isEmpty
        ? '${_lat.toStringAsFixed(2)}, ${_lon.toStringAsFixed(2)}'
        : typed;
    setState(() {
      _downloading = true;
      _stopping = false;
      _progress = null;
    });
    var ok = false;
    try {
      final r = await downloadRegion(
        docs: _docs,
        name: name,
        id: regionIdFor(typed, _lat, _lon),
        south: s,
        west: w,
        north: n,
        east: e,
        suggestName: typed.isEmpty,
        shouldStop: () => _stopping,
        onNamed: (named) {
          if (mounted) setState(() => _nameCtl.text = named);
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      ok = r.complete;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(r.complete
                ? '"${r.name}" is ready to use offline'
                : _stopping
                    ? '"${r.name}" paused and saved — Resume anytime from Regions'
                    : '"${r.name}": ${r.failed} of ${r.cells} cells could not be fetched · '
                        'Resume from Regions to retry')));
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
          _stopping = false;
          _progress = null;
        });
      }
    }
    // back to the Regions page, which lists the result either way
    if (mounted) Navigator.of(context).pop(ok);
  }

  @override
  Widget build(BuildContext context) {
    return WindowTitle(
      title: 'Download an area',
      // leaving mid-download would orphan it; the back button already said
      // so by greying out, and Esc and Studies now ask the same way
      child: PopScope(canPop: !_downloading, child: _page()),
    );
  }

  Widget _page() {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => isWide(c) ? _wide() : _compact(),
        ),
      ),
    );
  }

  /// Phone: one scrollable column so smaller viewports and open keyboards never overflow.
  Widget _compact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(),
                  const SizedBox(height: 12),
                  _search(),
                  const SizedBox(height: 10),
                  _pickerMap(height: 220),
                  ..._controls(),
                ]),
          ),
        ),
      );

  /// Tablet and desktop (P23): the map takes the window; the name, centre,
  /// size and download sit beside it in a side panel.
  Widget _wide() => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _header(),
          const SizedBox(height: 12),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                key: const ValueKey('region-download-map'),
                child: _pickerMap(height: double.infinity),
              ),
              const SizedBox(width: 16),
              SizedBox(
                key: const ValueKey('region-download-panel'),
                width: sidePanelWidth,
                child: SingleChildScrollView(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [_search(), ..._controls()]),
                ),
              ),
            ]),
          ),
        ]),
      );

  /// P24: find a street, square or place and centre the area on it.
  Widget _search() => PlaceSearchField(
        near: () => (lat: _lat, lon: _lon),
        onPick: (lat, lon, _) => setState(() {
          _lat = lat;
          _lon = lon;
          _latCtl.text = _lat.toStringAsFixed(4);
          _lonCtl.text = _lon.toStringAsFixed(4);
        }),
      );

  Widget _header() => Row(children: [
        BackHome(
            enabled: !_downloading,
            onBack: () => Navigator.of(context).pop(false)),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Download an area',
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w600, color: _text)),
            Text('Anywhere in the world, once - studies inside it then need no network',
                style: TextStyle(fontSize: 12, color: _dim)),
          ]),
        ),
      ]);

  Widget _pickerMap({required double height}) => SizedBox(
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _PickerPainter(_lat, _lon, _sizeKm, _tiles),
                size: Size.infinite,
              ),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: Tooltip(
                message: 'Centre map on your location',
                child: InkWell(
                  key: const ValueKey('region-my-location'),
                  onTap: _locating ? null : _locate,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xE6161B22),
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _locating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: _dim),
                            )
                          : const Icon(Icons.my_location,
                              size: 16, color: Color(0xFFB8C2CE)),
                      const SizedBox(width: 6),
                      const Text(
                        'Your location',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: _text,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      );

  List<Widget> _controls() {
    final (s, w, n, e) = _bbox;
    return [
      const SizedBox(height: 10),
      TextField(
        controller: _nameCtl,
        style: const TextStyle(color: _text, fontSize: 14),
        decoration: const InputDecoration(
          labelText: 'Region name',
          labelStyle: TextStyle(color: _dim, fontSize: 13),
          hintText: 'Optional — auto-named from main streets',
          hintStyle: TextStyle(color: _dim, fontSize: 13),
        ),
      ),
      const SizedBox(height: 10),
      Row(children: [
        const Text('Centre', style: TextStyle(color: _dim, fontSize: 13)),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: _latCtl,
            keyboardType: const TextInputType.numberWithOptions(
                signed: true, decimal: true),
            style: const TextStyle(
                color: _text, fontSize: 14, fontFamily: 'IBMPlexMono'),
            onChanged: (v) {
              final p = double.tryParse(v);
              if (p != null && p.isFinite && p.abs() <= 85) {
                setState(() => _lat = p);
              }
            },
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: _lonCtl,
            keyboardType: const TextInputType.numberWithOptions(
                signed: true, decimal: true),
            style: const TextStyle(
                color: _text, fontSize: 14, fontFamily: 'IBMPlexMono'),
            onChanged: (v) {
              final p = double.tryParse(v);
              if (p != null && p.isFinite && p.abs() <= 180) {
                setState(() => _lon = p);
              }
            },
          ),
        ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 104),
          child: Text('${_sizeKm.round()} km across',
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                  color: _text,
                  fontSize: 13.5,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ),
        Expanded(
          child: Slider(
            value: _sizeKm,
            min: 5,
            max: 60,
            divisions: 11,
            onChanged:
                _downloading ? null : (v) => setState(() => _sizeKm = v),
          ),
        ),
      ]),
      Text(estimateRegionSize(s, w, n, e),
          style: const TextStyle(fontSize: 12, color: _dim)),
      const SizedBox(height: 12),
      if (_downloading) ...[
        LinearProgressIndicator(
          value: _progress == null || _progress!.total == 0
              ? null
              : _progress!.done / _progress!.total,
          minHeight: 4,
          backgroundColor: _border,
          color: const Color(0xFF3FB3C6),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: Text(
                _stopping
                    ? 'Finishing current cell and saving…'
                    : _progress == null
                        ? 'Starting…'
                        : '${_progress!.done} / ${_progress!.total} cells · '
                            '${(_progress!.bytes / 1e6).toStringAsFixed(1)} MB · '
                            '${_progress!.message}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: _dim)),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _stopping ? null : () => setState(() => _stopping = true),
            style: OutlinedButton.styleFrom(
              foregroundColor: _text,
              side: const BorderSide(color: _border),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Stop & save', style: TextStyle(fontSize: 12.5)),
          ),
        ]),
        const SizedBox(height: 6),
        const Text(
            'Each cell is saved as it arrives — you can resume anytime from Regions.',
            style: TextStyle(fontSize: 11.5, color: _dim, height: 1.35)),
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
    ];
  }
}

/// Satellite preview with the chosen square drawn on it.
class _PickerPainter extends CustomPainter {
  final double lat, lon, sizeKm;
  final TileProvider tiles;
  _PickerPainter(this.lat, this.lon, this.sizeKm, this.tiles)
      : super(repaint: tiles);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _mapBg);
    // ground metres -> Web Mercator metres at this latitude (1 / cos(lat))
    final cosLat = math.cos(lat * math.pi / 180.0).clamp(0.05, 1.0);
    // show roughly twice the chosen square so the context is visible
    final spanM = (sizeKm * 1000 * 2) / cosLat;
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
    final halfPx = ((sizeKm * 1000 / 2) / cosLat) / mPerPx;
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
  bool shouldRepaint(_PickerPainter old) =>
      old.lat != lat || old.lon != lon || old.sizeKm != sizeKm;
}
