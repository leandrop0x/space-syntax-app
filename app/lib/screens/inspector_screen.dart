// Cleaned-network inspector (issue #7): the cleaned graph over satellite,
// pinch-zoom with constant screen strokes, tap a line for its name / class /
// length. Opens from the pipeline screen after cleanup and stays usable while
// stage 3 runs underneath (it works on its own snapshot of the network).

import 'dart:io';
import '../paths.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../location.dart';
import '../mercator.dart' as merc;
import '../models.dart' show LineProps;
import '../pipeline.dart' show NetEdit;
import 'nav.dart';
import '../tiles.dart';

const _bg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class InspectorScreen extends StatefulWidget {
  final List<List<Offset>> lines; // cleaned network, pin-relative mercator m
  final List<LineProps> props; // parallel to lines (may be empty)
  final List<List<Offset>>? rawLines; // original network for the flick toggle
  final String summary; // cleanup note shown under the title
  final double pinLat, pinLon;
  /// current corrections; edited in place by the tools
  final List<NetEdit> edits;
  /// called when the analyst asks to re-clean with the new corrections
  final Future<void> Function(List<NetEdit> edits)? onApply;
  /// for the window title (P11/P12)
  final String? studyName;
  const InspectorScreen(
      {super.key,
      required this.lines,
      required this.props,
      required this.summary,
      required this.pinLat,
      required this.pinLon,
      this.rawLines,
      this.edits = const [],
      this.onApply,
      this.studyName});

  @override
  State<InspectorScreen> createState() => _InspectorScreenState();
}

class _InspectorScreenState extends State<InspectorScreen> {
  final _transform = TransformationController();
  late final TileProvider _tiles = TileProvider(
      esriWorldImagery, Directory('$appDocs/tiles'));
  double satOpacity = 0.5;
  int? selected;
  Size _mapSize = Size.zero;
  late final Rect bounds = _boundsOf(widget.lines);
  /// null = inspect; otherwise 'link' | 'unlink' | 'gate'
  String? tool;
  late List<NetEdit> edits = List.of(widget.edits);
  Offset? pendingLink; // first tap of a link, in local metres
  bool showRaw = false;
  bool applying = false;
  bool showNames = false;
  bool _locating = false;
  Offset? _myLocationLocal;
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
    if (!minX.isFinite || !minY.isFinite) {
      return const Rect.fromLTRB(-500, -500, 500, 500);
    }
    if (maxX - minX < 1.0) {
      minX -= 50;
      maxX += 50;
    }
    if (maxY - minY < 1.0) {
      minY -= 50;
      maxY += 50;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  @override
  void dispose() {
    _transform.dispose();
    _tiles.dispose();
    super.dispose();
  }

  /// screen -> local metres -> lat/lon (display projection; spec §2)
  (double, double) _latLonAt(Offset screenPos) {
    final fit = _InspectorPainter.fitFor(bounds, _mapSize);
    final local = fit.fromCanvas(_transform.toScene(screenPos));
    return (
      merc.latFromMercY(merc.mercY(widget.pinLat) + local.dy),
      merc.lonFromMercX(merc.mercX(widget.pinLon) + local.dx),
    );
  }

  Offset _localAt(Offset screenPos) {
    final fit = _InspectorPainter.fitFor(bounds, _mapSize);
    return fit.fromCanvas(_transform.toScene(screenPos));
  }

  void _toolTap(Offset screenPos) {
    final (lat, lon) = _latLonAt(screenPos);
    switch (tool) {
      case 'gate':
        setState(() => edits.add(NetEdit('gate', lat, lon)));
      case 'unlink':
        setState(() => edits.add(NetEdit('unlink', lat, lon)));
      case 'extend':
        setState(() => edits.add(NetEdit('extend', lat, lon)));
      case 'straighten':
        setState(() => edits.add(NetEdit('straighten', lat, lon)));
      // L7: the simplified preset collapses roundabouts to a point. When it
      // takes one that should have stayed, this spares it — the rule is told
      // to leave it alone on every future run, rather than anything being
      // undone after the fact.
      case 'keep_roundabout':
        setState(() => edits.add(NetEdit('keep_roundabout', lat, lon)));
      case 'link':
        if (pendingLink == null) {
          setState(() => pendingLink = _localAt(screenPos));
        } else {
          final a = pendingLink!;
          final la1 = merc.latFromMercY(merc.mercY(widget.pinLat) + a.dy);
          final lo1 = merc.lonFromMercX(merc.mercX(widget.pinLon) + a.dx);
          setState(() {
            edits.add(NetEdit('link', la1, lo1, lat, lon));
            pendingLink = null;
          });
        }
    }
  }

  /// remove the correction nearest the tap (within ~20 screen px)
  bool _removeEditNear(Offset screenPos) {
    if (edits.isEmpty) return false;
    final local = _localAt(screenPos);
    final slop = 20.0 / (_InspectorPainter.fitFor(bounds, _mapSize).scale *
        _transform.value.getMaxScaleOnAxis());
    int? hit;
    var bestD = slop;
    for (var i = 0; i < edits.length; i++) {
      final e = edits[i];
      final p = Offset(merc.mercX(e.lon) - merc.mercX(widget.pinLon),
          merc.mercY(e.lat) - merc.mercY(widget.pinLat));
      final d = (p - local).distance;
      if (d < bestD) {
        bestD = d;
        hit = i;
      }
    }
    if (hit == null) return false;
    setState(() => edits.removeAt(hit!));
    return true;
  }

  void _handleTap(Offset screenPos) {
    if (tool != null) {
      if (_removeEditNear(screenPos)) return;
      _toolTap(screenPos);
      return;
    }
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

  Future<void> _locateMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final (lat, lon) = await currentLatLon();
      if (!mounted) return;
      final local = Offset(
        merc.mercX(lon) - merc.mercX(widget.pinLon),
        merc.mercY(lat) - merc.mercY(widget.pinLat),
      );
      setState(() => _myLocationLocal = local);
      final margin = math.max(bounds.width, bounds.height) * 0.15 + 200.0;
      if (!bounds.inflate(margin).contains(local)) {
        final km =
            (local.distance * math.cos(widget.pinLat * math.pi / 180)) / 1000.0;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Your location is ${km.toStringAsFixed(1)} km from this network.',
            ),
          ),
        );
        return;
      }
      if (_mapSize.width > 0 && _mapSize.height > 0) {
        final fit = _InspectorPainter.fitFor(bounds, _mapSize);
        final c = fit.toCanvas(local);
        final groundPerDisp = math.cos(widget.pinLat * math.pi / 180);
        final wantSpan = 500.0 / groundPerDisp;
        final streetZ = (math.min(_mapSize.width, _mapSize.height) /
                (wantSpan * fit.scale))
            .clamp(1.0, 40.0);
        final z = math.max(_transform.value.getMaxScaleOnAxis(), streetZ).clamp(0.5, 40.0);
        _transform.value = Matrix4.identity()
          ..setEntry(0, 0, z)
          ..setEntry(1, 1, z)
          ..setEntry(0, 3, _mapSize.width / 2 - c.dx * z)
          ..setEntry(1, 3, _mapSize.height / 2 - c.dy * z);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return WindowTitle(
      title: '${widget.studyName ?? 'Study'} — Network',
      child: _page(context),
    );
  }

  Widget _page(BuildContext context) {
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final barBase = bottomSafe + 62.0;
    final extraLift = (selected != null || tool != null) ? 74.0 : 0.0;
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
                  painter: _InspectorPainter(
                      showRaw ? (widget.rawLines ?? widget.lines) : widget.lines,
                      bounds,
                      selected,
                      _transform,
                      _tiles,
                      satOpacity,
                      widget.pinLat,
                      widget.pinLon,
                      showRaw ? const [] : _markers.$1,
                      showRaw ? const [] : _markers.$2,
                      edits,
                      pendingLink,
                      showRaw,
                      showNames,
                      widget.props,
                      _myLocationLocal),
                ),
              ),
            );
          }),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              const BackHome(),
              const SizedBox(width: 10),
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
                    Text(showRaw ? 'Original network (as mapped)' : 'Cleaned network',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w600, color: _text)),
                    Text(widget.summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'IBMPlexMono', color: _dim)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        Positioned(
          right: 12,
          top: MediaQuery.paddingOf(context).top + 74,
          bottom: barBase + extraLift + 90,
          child: SingleChildScrollView(child: _toolbar()),
        ),
        Positioned(right: 12, bottom: barBase + extraLift + 42, child: _satSlider()),
        Positioned(
          left: 12,
          right: 12,
          bottom: barBase + extraLift + 14,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _legend(),
            ),
          ),
        ),
        Positioned(left: 14, bottom: barBase + extraLift, child: _attribution()),
        if (tool != null)
          Positioned(left: 0, right: 0, bottom: barBase + 4, child: _toolBanner()),
        Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar()),
        if (selected != null && tool == null)
          Positioned(left: 0, right: 0, bottom: barBase + 4, child: _detailChip(selected!)),
        if (applying)
          Positioned.fill(
            child: Container(
              color: const Color(0xCC0C1015),
              child: const Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.4, color: _text)),
                  SizedBox(height: 12),
                  Text('Re-cleaning with your corrections…',
                      style: TextStyle(fontSize: 13, color: _dim)),
                ]),
              ),
            ),
          ),
      ])),
    );
  }

  Widget _toolBtn(String id, IconData icon, String tip) {
    final on = tool == id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() {
            tool = on ? null : id;
            pendingLink = null;
            selected = null;
          }),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: on ? const Color(0xFFE8A28A) : _surface.withValues(alpha: 0.92),
              border: Border.all(color: on ? const Color(0xFFE8A28A) : _border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 18, color: on ? _bg : const Color(0xFFB8C2CE)),
          ),
        ),
      ),
    );
  }

  Widget _toolbar() => Column(children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Tooltip(
            message: showNames ? 'Hide street names' : 'Show street names',
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => showNames = !showNames),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: showNames ? _text : _surface.withValues(alpha: 0.92),
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(showNames ? Icons.label : Icons.label_off,
                    size: 18, color: showNames ? _bg : const Color(0xFFB8C2CE)),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Tooltip(
            message: 'Your location',
            child: InkWell(
              key: const ValueKey('inspector-my-location'),
              borderRadius: BorderRadius.circular(12),
              onTap: _locating ? null : _locateMe,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _surface.withValues(alpha: 0.92),
                  border: Border.all(
                      color: _myLocationLocal != null
                          ? const Color(0xFF3FB3C6)
                          : _border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _locating
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: _dim),
                      )
                    : Icon(Icons.my_location,
                        size: 18,
                        color: _myLocationLocal != null
                            ? const Color(0xFF3FB3C6)
                            : const Color(0xFFB8C2CE)),
              ),
            ),
          ),
        ),
        if (widget.onApply != null) ...[
          _toolBtn('extend', Icons.trending_flat, 'Extend dead end'),
          _toolBtn('straighten', Icons.straighten, 'Straighten false kink'),
          _toolBtn('link', Icons.add_link, 'Link street ends'),
          _toolBtn('unlink', Icons.link_off, 'Unlink crossing'),
          _toolBtn('gate', Icons.block, 'Add gate / sever street'),
          _toolBtn('keep_roundabout', Icons.circle_outlined, 'Keep roundabout ring'),
        ],
      ]);

  Widget _toolBanner() {
    final msg = switch (tool) {
      'link' => pendingLink == null
          ? 'Link · tap the first street end'
          : 'Link · now tap where it should connect',
      'unlink' => 'Unlink · tap a crossing that should not connect',
      'keep_roundabout' =>
        'Keep roundabout · tap a collapsed roundabout to keep its ring',
      'extend' => 'Extend · tap a cut-off street end to carry it to the next street',
      'straighten' =>
        'Straighten · tap a false kink (real curves are kept)',
      'gate' => 'Gate · tap a street to sever it',
      _ => '',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xF2161B22),
          border: Border.all(color: const Color(0xFFE8A28A)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text('$msg · tap any marker to remove',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: _text)),
      ),
    );
  }

  Widget _bottomBar() {
    final n = edits.length;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        color: const Color(0xE60C1015),
        child: Row(children: [
          if (widget.rawLines != null)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => showRaw = !showRaw),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: showRaw ? _text : _surface,
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.compare_arrows,
                      size: 16, color: showRaw ? _bg : const Color(0xFFB8C2CE)),
                  const SizedBox(width: 6),
                  Text(showRaw ? 'Original' : 'Cleaned',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: showRaw ? _bg : const Color(0xFFB8C2CE))),
                ]),
              ),
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                widget.onApply == null
                    ? 'Read-only preview'
                    : n == 0
                        ? 'No edits yet'
                        : '$n edit${n == 1 ? '' : 's'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: _dim)),
          ),
          if (widget.onApply != null && n > 0) ...[
            Tooltip(
              message: 'Undo last edit',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: applying
                    ? null
                    : () => setState(() {
                          edits.removeLast();
                          pendingLink = null;
                        }),
                child: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _surface,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.undo, size: 17, color: _text),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (widget.onApply != null)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: n == 0 || applying ? null : _apply,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                decoration: BoxDecoration(
                  color: n == 0 ? _surface : _text,
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                    n == 0 ? 'Apply' : 'Apply ($n)',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: n == 0 ? _dim : _bg)),
              ),
            ),
        ]),
      ),
    );
  }

  Future<void> _apply() async {
    setState(() => applying = true);
    try {
      await widget.onApply!(edits);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => applying = false);
    }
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
        Text('▷', style: TextStyle(fontSize: 12, color: Color(0xFF7BE38B))),
        SizedBox(width: 4),
        Text('extend', style: TextStyle(fontSize: 10.5, color: _dim)),
        SizedBox(width: 10),
        Text('○', style: TextStyle(fontSize: 12, color: Color(0xFF9AD5FF))),
        SizedBox(width: 4),
        Text('unlink', style: TextStyle(fontSize: 10.5, color: _dim)),
        SizedBox(width: 10),
        Text('▣', style: TextStyle(fontSize: 12, color: Color(0xFFE8A28A))),
        SizedBox(width: 4),
        Text('gate', style: TextStyle(fontSize: 10.5, color: _dim)),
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
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF2161B22),
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 14.5, fontWeight: FontWeight.w600, color: _text)),
            const SizedBox(height: 2),
            Text(
                '${p?.highway ?? '?'} - ${p == null ? '?' : p.lengthM.toStringAsFixed(0)} m',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12, fontFamily: 'IBMPlexMono', color: Color(0xFF9AA5B2))),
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
  final List<NetEdit> edits;
  final Offset? pendingLink;
  final bool showRaw;
  final bool showNames;
  final List<LineProps> props;
  final Offset? myLocationLocal;
  late final double pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
  _InspectorPainter(this.lines, this.bounds, this.selected, this.transform,
      this.tiles, this.satOpacity, this.pinLat, this.pinLon, this.junctions,
      this.deadEnds, this.edits, this.pendingLink, this.showRaw, this.showNames,
      this.props, [this.myLocationLocal])
      : super(repaint: Listenable.merge([transform, tiles]));

  Offset _localOf(double lat, double lon) =>
      Offset(merc.mercX(lon) - pinMx, merc.mercY(lat) - pinMy);

  static _Fit fitFor(Rect rawB, Size size) {
    final b = (!rawB.left.isFinite || rawB.width <= 0 || rawB.height <= 0)
        ? const Rect.fromLTRB(-500, -500, 500, 500)
        : rawB;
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
    // Street names, zoom-gated so the overview stays readable.
    if (showNames && !showRaw && props.length == lines.length) {
      final seen = <String>{};
      for (var i = 0; i < lines.length; i++) {
        final nm = props[i].name;
        if (nm == null || nm.isEmpty || !seen.add(nm)) continue;
        if (props[i].lengthM * fit.scale * z < 70) continue;
        final l = lines[i];
        final mid = fit.toCanvas(l[l.length ~/ 2]);
        final tp = TextPainter(
          text: TextSpan(
              text: nm,
              style: TextStyle(
                  fontSize: 9 / z,
                  color: const Color(0xFFE8EEF6),
                  fontFamily: 'IBMPlexMono')),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, mid + Offset(3 / z, 3 / z));
      }
    }
    // Analyst corrections, always visible (owner legend spec, issue #12):
    // links = drawn connection, unlinks = empty circles, gates = boxes.
    for (final e in edits) {
      final p = fit.toCanvas(_localOf(e.lat, e.lon));
      switch (e.kind) {
        case 'link':
          if (e.lat2 != null && e.lon2 != null) {
            final q = fit.toCanvas(_localOf(e.lat2!, e.lon2!));
            canvas.drawLine(
                p,
                q,
                Paint()
                  ..color = const Color(0xFF7BE38B)
                  ..strokeWidth = 2.4 / z
                  ..strokeCap = StrokeCap.round);
            for (final end in [p, q]) {
              canvas.drawCircle(end, 3.0 / z, Paint()..color = const Color(0xFF7BE38B));
            }
          }
        case 'extend':
          final r = 5.0 / z;
          final tri = Path()
            ..moveTo(p.dx - r, p.dy - r)
            ..lineTo(p.dx + r, p.dy)
            ..lineTo(p.dx - r, p.dy + r)
            ..close();
          canvas.drawPath(
              tri,
              Paint()
                ..color = const Color(0xFF7BE38B)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.0 / z);
        case 'straighten':
          // a short ruler stroke: the kink replaced by a straight line
          final r = 5.5 / z;
          final pen = Paint()
            ..color = const Color(0xFF7BE38B)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 / z
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(Offset(p.dx - r, p.dy + r), Offset(p.dx + r, p.dy - r), pen);
          canvas.drawLine(Offset(p.dx - r, p.dy + r), Offset(p.dx - r * 0.4, p.dy + r), pen);
          canvas.drawLine(Offset(p.dx + r, p.dy - r), Offset(p.dx + r * 0.4, p.dy - r), pen);
        case 'unlink':
          canvas.drawCircle(
              p,
              6.0 / z,
              Paint()
                ..color = const Color(0xFF9AD5FF)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.0 / z);
        case 'gate':
          final r = 5.0 / z;
          final box = Rect.fromCenter(center: p, width: r * 2, height: r * 2);
          canvas.drawRect(box, Paint()..color = const Color(0x330C1015));
          canvas.drawRect(
              box,
              Paint()
                ..color = const Color(0xFFE8A28A)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.0 / z);
        case 'keep_roundabout':
          final r = 6.0 / z;
          final pen = Paint()
            ..color = const Color(0xFFC792EA)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 / z;
          canvas.drawCircle(p, r, pen);
          canvas.drawCircle(p, r * 0.35, Paint()..color = const Color(0xFFC792EA));
      }
    }
    if (pendingLink != null) {
      final p = fit.toCanvas(pendingLink!);
      canvas.drawCircle(
          p,
          7.0 / z,
          Paint()
            ..color = const Color(0xFF7BE38B)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 / z);
    }
    if (myLocationLocal != null) {
      final p = fit.toCanvas(myLocationLocal!);
      canvas.drawCircle(p, 14.0 / z, Paint()..color = const Color(0x382D8CFF));
      canvas.drawCircle(p, 7.5 / z, Paint()..color = Colors.white);
      canvas.drawCircle(p, 5.5 / z, Paint()..color = const Color(0xFF2D8CFF));
    }
  }

  @override
  bool shouldRepaint(_InspectorPainter old) =>
      old.lines != lines ||
      old.selected != selected ||
      old.satOpacity != satOpacity ||
      old.showRaw != showRaw ||
      old.pendingLink != pendingLink ||
      old.showNames != showNames ||
      old.myLocationLocal != myLocationLocal ||
      old.edits.length != edits.length;
}
