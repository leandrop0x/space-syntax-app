// The Regions page (issue #25): every map area downloaded to this device,
// each with its map, size, vintage and the studies inside it — finished,
// interrupted or left over — with the things you can do about each. Reached
// from the Studies page; "Download a new area" is its own step from here.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../mercator.dart' as merc;
import '../device_budget.dart';
import '../paths.dart';
import '../pipeline.dart' show StudyParams, StudyRun;
import '../regions.dart';
import '../study_store.dart';
import '../tiles.dart';
import 'breakpoints.dart';
import 'nav.dart';
import 'pin_screen.dart';
import 'pipeline_screen.dart' show PipelineScreen, showRunningElsewhere;
import 'region_study_dialog.dart';
import 'region_download_screen.dart';

const _bg = Color(0xFF10141A);
const _mapBg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _teal = Color(0xFF3FB3C6);
const _amber = Color(0xFFE8A28A);
const _green = Color(0xFF7BE38B);

class RegionsScreen extends StatefulWidget {
  /// where to centre the downloader when opened from here
  final double startLat, startLon;
  const RegionsScreen({super.key, this.startLat = 14.55, this.startLon = 121.02});

  @override
  State<RegionsScreen> createState() => _RegionsScreenState();
}

class _Pin {
  final String name;
  final double lat, lon;
  const _Pin(this.name, this.lat, this.lon);
  String get label => name.isNotEmpty
      ? name
      : '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}';
}

class _RegionsScreenState extends State<RegionsScreen> {
  String get _docs => appDocs;
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$_docs/tiles'));
  /// region id -> progress while a resume is running on it
  final Map<String, RegionProgress?> _resuming = {};
  late List<_Pin> _pins = _studyPins();

  /// The saved studies' pins, so each region can say what was made inside it.
  List<_Pin> _studyPins() {
    final dir = Directory('$_docs/studies');
    if (!dir.existsSync()) return [];
    final out = <_Pin>[];
    for (final d in dir.listSync().whereType<Directory>()) {
      // P29: a sample being unpacked is not a study yet
      if (isWorkFolderName(d.uri.pathSegments.where((s) => s.isNotEmpty).last)) continue;
      final f = File('${d.path}/meta.json');
      if (!f.existsSync()) continue;
      try {
        final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        out.add(_Pin(((m['name'] as String?) ?? '').trim(),
            (m['lat'] as num).toDouble(), (m['lon'] as num).toDouble()));
      } catch (_) {}
    }
    return out;
  }

  void _refresh() => setState(() => _pins = _studyPins());

  Future<void> _openDownloader({double? lat, double? lon}) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RegionDownloadScreen(
            startLat: lat ?? widget.startLat, startLon: lon ?? widget.startLon)));
    _refresh();
  }

  void _newStudy(Region r) {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) => PinScreen(
                initialLat: r.centreLat, initialLon: r.centreLon, initialRegionId: r.id)))
        .then((_) => _refresh());
  }

  /// Fetch the cells a region is still missing. Cells on disk are kept, so
  /// this costs only what the interrupted run did not get.
  Future<void> _resume(Region r) async {
    setState(() => _resuming[r.id] = null);
    try {
      final out = await downloadRegion(
        docs: _docs,
        name: r.name,
        id: r.id,
        south: r.south,
        west: r.west,
        north: r.north,
        east: r.east,
        onProgress: (p) {
          if (mounted) setState(() => _resuming[r.id] = p);
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(out.complete
                ? '"${r.name}" is complete and ready to use offline'
                : '"${r.name}": ${out.failed} cells still could not be fetched - try again later')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err')));
      }
    } finally {
      if (mounted) setState(() => _resuming.remove(r.id));
    }
  }

  /// Item 6: top up a downloaded region with square relations it predates
  /// (manifest's `squares` flag flips to 1 only once every touched cell
  /// succeeds — a partial top-up is visible here and can be resumed by
  /// tapping again, the same model as a resumed download).
  Future<void> _topUpSquares(Region r) async {
    setState(() => _resuming[r.id] = null);
    try {
      final updated = await topUpSquares(
        _docs,
        r,
        onProgress: (p) {
          if (mounted) setState(() => _resuming[r.id] = p);
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(updated.squares == 1
                ? '"${r.name}" now includes squares — walkable studies inside it will show them'
                : '"${r.name}": squares could not be added to every cell - try again later')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err')));
      }
    } finally {
      if (mounted) setState(() => _resuming.remove(r.id));
    }
  }

  Future<void> _rename(Region r) async {
    final ctl = TextEditingController(text: r.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Name this region',
            style: TextStyle(color: _text, fontSize: 16, fontWeight: FontWeight.w600)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: const TextStyle(color: _text),
          decoration: const InputDecoration(
            hintText: 'e.g. Metro Manila, Barcelona',
            hintStyle: TextStyle(color: _dim),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctl.text),
              child: const Text('Save', style: TextStyle(color: _text))),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    renameRegion(_docs, r.id, name);
    _refresh();
  }

  Future<void> _delete(Region r) async {
    final mb = (r.bytes / 1e6).toStringAsFixed(0);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: Text('Delete "${r.name}"?',
            style: const TextStyle(color: _text, fontSize: 16, fontWeight: FontWeight.w600)),
        content: Text(
            '$mb MB of map data. Studies already made from it keep their results; '
            'new studies in this area will fetch their map from the network again.',
            style: const TextStyle(color: _dim, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete', style: TextStyle(color: _amber))),
        ],
      ),
    );
    if (ok != true) return;
    deleteRegion(_docs, r.id);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final regions = listRegions(_docs);
    return WindowTitle(
      title: 'Map regions',
      child: _page(regions),
    );
  }

  /// The region selected on a wide screen: its card is marked and the map
  /// zooms to it. Null shows every region.
  String? _selectedId;

  void _select(String? id) => setState(() => _selectedId = id);

  Widget _page(List<Region> regions) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) =>
              isWide(c) ? _wide(regions) : _compact(regions),
        ),
      ),
    );
  }

  /// Phone: one column, the list under the download button (unchanged).
  Widget _compact(List<Region> regions) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _header(regions),
              const SizedBox(height: 14),
              ..._listPanel(regions),
            ]),
          ),
        ),
      );

  /// Tablet and desktop (P23): a map of every downloaded region takes the
  /// window; the download button and the list sit beside it. Tap a card or a
  /// box on the map to select a region, tap open map to see them all again.
  Widget _wide(List<Region> regions) {
    final selected = regions.where((r) => r.id == _selectedId).firstOrNull;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _header(regions),
        const SizedBox(height: 14),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              key: const ValueKey('regions-map'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: LayoutBuilder(
                  builder: (context, c) {
                    final painter = RegionsOverviewPainter(
                      regions,
                      _tiles,
                      selected: selected,
                      pins: [for (final p in _pins) (lat: p.lat, lon: p.lon)],
                      fallbackLat: widget.startLat,
                      fallbackLon: widget.startLon,
                    );
                    return GestureDetector(
                      onTapUp: (d) => _select(
                          painter.regionAt(c.biggest, d.localPosition)?.id),
                      child: CustomPaint(painter: painter, size: c.biggest),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              key: const ValueKey('regions-panel'),
              width: sidePanelWidth,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _listPanel(regions, selectable: true)),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _header(List<Region> regions) => Row(children: [
        const BackHome(),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Map regions',
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w600, color: _text)),
            Text(
                regions.isEmpty
                    ? 'Download an area once - studies inside it need no network'
                    : '${regions.length} on this device - '
                        '${(regions.fold<int>(0, (a, r) => a + r.bytes) / 1e6).toStringAsFixed(0)} MB of map data',
                style: const TextStyle(fontSize: 12, color: _dim)),
          ]),
        ),
      ]);

  /// The download button, the list and its footnote — the whole page on a
  /// phone, the side panel on a wide screen.
  List<Widget> _listPanel(List<Region> regions, {bool selectable = false}) => [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => _openDownloader(),
            style: ElevatedButton.styleFrom(
              backgroundColor: _text,
              foregroundColor: _bg,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Download a new area'),
          ),
        ),
        const SizedBox(height: 16),
        const Text('DOWNLOADED',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.4,
                color: _dim,
                fontFamily: 'IBMPlexMono')),
        const SizedBox(height: 8),
        Expanded(
          child: regions.isEmpty
              ? const Text(
                  'None yet. Without a region, studies download their own '
                  'map each time - slower, and dependent on public OSM servers. '
                  'Download the area you work in once and it stays.',
                  style: TextStyle(color: _dim, fontSize: 12.5, height: 1.5))
              : ListView.separated(
                  itemCount: regions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => selectable
                      ? GestureDetector(
                          onTap: () => _select(
                              regions[i].id == _selectedId ? null : regions[i].id),
                          child: _card(regions[i],
                              selected: regions[i].id == _selectedId),
                        )
                      : _card(regions[i]),
                ),
        ),
        const SizedBox(height: 10),
        const Text(
            'Pre-built maps: all fourteen Philippine regions are served '
            'automatically - no download needed there.',
            style: TextStyle(fontSize: 11.5, color: _dim, height: 1.4)),
      ];

  /// P26: region mode. The analyst picks radii (2 km at most — walkable,
  /// without Rn), sees the size of the run counted from the region's own
  /// cells, and starts it: every street in the region is analysed, and the
  /// streets within the largest radius of its edge are shown faded.
  Future<void> _analyseRegion(Region r) async {
    final live = StudyRun.active;
    if (live != null && live.busy) {
      await showRunningElsewhere(context, live);
      return;
    }
    final box = (south: r.south, west: r.west, north: r.north, east: r.east);
    final existing = readStudy('$_docs/studies/${regionStudyIdFor(box)}');
    var splitCurves = existing?.splitCurvedRoads ?? false;
    final radii = await showDialog<List<double>>(
      context: context,
      builder: (_) => RegionStudyDialog(
        region: r,
        docs: _docs,
        alreadyStudied: existing != null,
        initialSplitCurvedRoads: splitCurves,
        onSplitCurvedRoadsChanged: (v) => splitCurves = v,
      ),
    );
    if (radii == null || radii.isEmpty || !mounted) return;
    final budget = await DeviceBudget.read();
    final segs = await regionSegmentsBg(_docs, box);
    final per = radiiPerPassFor(segs, radii.length, budget);
    final p = StudyParams(
      lat: (r.south + r.north) / 2,
      lon: (r.west + r.east) / 2,
      // not used for a region's in-study test (the box is); recorded as the
      // largest radius, the way a pin study records its own
      studyM: radii.reduce(math.max),
      radii: radii,
      includePrivate: false,
      docs: _docs,
      graphVariant: 'pedestrian',
      splitCurvedRoads: splitCurves,
      name: existing?.name ?? r.name,
      radiiPerPass: per,
      maxThreads: workerCapFor(segs, per, budget),
      studyBox: box,
      regionName: r.name,
    );
    final run = await StudyRun.claim(p);
    if (!mounted) return;
    if (run == null) {
      final other = StudyRun.active;
      if (other != null) await showRunningElsewhere(context, other);
      return;
    }
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PipelineScreen(run: run)));
    _refresh();
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _humanDate(String raw) {
    if (raw.isEmpty || raw == 'unknown' || raw == 'date unknown') return raw;
    final d = raw.split('T').first;
    final parts = d.split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final day = int.tryParse(parts[2]);
      if (y != null && m != null && m >= 1 && m <= 12 && day != null) {
        return '$day\u00A0${_months[m - 1]}\u00A0$y';
      }
    }
    return d.replaceAll('-', '\u2011');
  }

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 9.5, letterSpacing: 1.0, color: color, fontFamily: 'IBMPlexMono')),
      );

  Widget _card(Region r, {bool selected = false}) {
    final busy = _resuming.containsKey(r.id);
    final progress = _resuming[r.id];
    final onDisk = cellFilesIn(_docs, r.id);
    final inside = _pins.where((p) => r.contains(p.lat, p.lon)).toList();
    final vintage =
        r.timestamp == 'unknown' ? 'unknown' : _humanDate(r.timestamp);
    final created = r.created.isEmpty ? '' : _humanDate(r.created);
    final accent = r.complete ? _green : _amber;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: selected ? _teal : _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Tooltip(
            message: r.complete
                ? 'Drop a pin in this region'
                : 'Finish the download to use it',
            child: InkWell(
              onTap: r.complete ? () => _newStudy(r) : null,
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 92,
                height: 92,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CustomPaint(
                      painter: RegionBoxPainter(r, _tiles), size: Size.infinite),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.public, size: 16, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(r.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _text)),
                ),
                if (!busy) ...[
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 28,
                    height: 26,
                    child: PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      tooltip: 'Region options',
                      icon: const Icon(Icons.more_horiz, size: 18, color: _dim),
                      onSelected: (v) {
                        if (v == 'rename') _rename(r);
                        if (v == 'delete') _delete(r);
                      },
                      itemBuilder: (_) => [
                        if (!r.stub)
                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('Rename',
                                style: TextStyle(color: _text, fontSize: 14)),
                          ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete…',
                              style: TextStyle(color: _amber, fontSize: 14)),
                        ),
                      ],
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 4),
              if (busy)
                _badge('RESUMING', _teal)
              else if (r.stub)
                _badge('NO MANIFEST', _amber)
              else if (!r.complete)
                _badge('INCOMPLETE', _amber)
              else if (r.squares == 1)
                _badge('SQUARES', _green)
              else
                _badge('NO SQUARES', _amber),
              const SizedBox(height: 4),
              Text(
                  '${r.widthKm.round()} × ${r.heightKm.round()} km · '
                  '$onDisk${r.complete || r.stub ? '' : ' of ${r.cells}'} cells · '
                  '${(r.bytes / 1e6).toStringAsFixed(0)} MB',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _dim)),
              Text(
                  created.isEmpty || created == vintage
                      ? 'OSM $vintage'
                      : 'OSM $vintage · saved $created',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _dim)),
              const SizedBox(height: 4),
              Text(
                  inside.isEmpty
                      ? 'No studies inside yet'
                      : '${inside.length} ${inside.length == 1 ? 'study' : 'studies'} inside: '
                          '${inside.take(3).map((p) => p.label).join(', ')}'
                          '${inside.length > 3 ? ', +${inside.length - 3}' : ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 12, color: _text, height: 1.35)),
            ]),
          ),
        ]),
        if (r.stub)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
                'Downloaded before region manifests were kept — only the cells on '
                'disk are known. Download again to make it resumable.',
                style: TextStyle(fontSize: 11.5, color: _dim, height: 1.4)),
          ),
        const SizedBox(height: 8),
        if (busy) ...[
          LinearProgressIndicator(
            value: progress == null || progress.total == 0
                ? null
                : progress.done / progress.total,
            minHeight: 4,
            backgroundColor: _border,
            color: _teal,
          ),
          const SizedBox(height: 6),
          Text(
              progress == null
                  ? 'Starting…'
                  : '${progress.done} / ${progress.total} cells · '
                      '${(progress.bytes / 1e6).toStringAsFixed(1)} MB · ${progress.message}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: _dim)),
        ] else
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (r.complete && !r.stub)
              FilledButton.tonalIcon(
                key: ValueKey('analyse-region-${r.id}'),
                onPressed: () => _analyseRegion(r),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal.withValues(alpha: 0.16),
                  foregroundColor: _teal,
                  side: BorderSide(color: _teal.withValues(alpha: 0.45)),
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: const Icon(Icons.directions_walk, size: 16),
                label: const Text('Analyse region',
                    maxLines: 1,
                    softWrap: false,
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            OutlinedButton.icon(
              onPressed: r.complete ? () => _newStudy(r) : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                disabledForegroundColor: _dim,
                side: const BorderSide(color: _border),
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              icon: const Icon(Icons.push_pin_outlined, size: 15),
              label: const Text('New study',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 12.5)),
            ),
            if (!r.complete)
              TextButton.icon(
                onPressed: () => r.stub
                    ? _openDownloader(lat: r.centreLat, lon: r.centreLon)
                    : _resume(r),
                style: TextButton.styleFrom(
                  foregroundColor: _amber,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.download_outlined, size: 16),
                label: Text(r.stub ? 'Download again' : 'Resume',
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 12.5)),
              ),
            if (r.complete && r.squares == 0)
              TextButton.icon(
                onPressed: () => _topUpSquares(r),
                style: TextButton.styleFrom(
                  foregroundColor: _teal,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.crop_square, size: 15),
                label: const Text('Update squares',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 12.5)),
              ),
          ]),
      ]),
    );
  }
}

/// Satellite thumbnail with the region's extent drawn on it.
class RegionBoxPainter extends CustomPainter {
  final Region r;
  final TileProvider tiles;
  RegionBoxPainter(this.r, this.tiles) : super(repaint: tiles);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _mapBg);
    // the region plus a margin of context around it
    final spanM = math.max(r.widthKm, r.heightKm) * 1000 * 1.5;
    final px = math.min(size.width, size.height);
    final mPerPx = spanM / px;
    var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2).round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final cx = merc.mercX(r.centreLon), cy = merc.mercY(r.centreLat);
    double sx(double mx) => (mx - cx) / mPerPx + size.width / 2;
    double sy(double my) => (cy - my) / mPerPx + size.height / 2;
    _paintTiles(canvas, tiles, zi, cx, cy, spanM / 2, sx, sy);
    final rect = Rect.fromPoints(
        Offset(sx(merc.mercX(r.west)), sy(merc.mercY(r.north))),
        Offset(sx(merc.mercX(r.east)), sy(merc.mercY(r.south))));
    final edge = r.complete ? _teal : _amber;
    canvas.drawRect(rect, Paint()..color = edge.withValues(alpha: 0.15));
    canvas.drawRect(
        rect,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(RegionBoxPainter old) =>
      old.r.id != r.id || old.r.complete != r.complete;
}

/// The satellite tiles covering [half] metres either side of (cx, cy), at
/// zoom [zi], placed through the painter's own mercator-to-screen mapping.
void _paintTiles(Canvas canvas, TileProvider tiles, int zi, double cx,
    double cy, double half, double Function(double) sx,
    double Function(double) sy) {
  final t = 2 * merc.mercHalf / (1 << zi);
  final n = 1 << zi;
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
}

/// The wide Regions page's map (P23): every downloaded region's extent on
/// satellite imagery, the selected one picked out, and each saved study as a
/// dot. Fitted to the selected region, or to all of them when none is.
class RegionsOverviewPainter extends CustomPainter {
  final List<Region> regions;
  final TileProvider tiles;
  final Region? selected;
  final List<({double lat, double lon})> pins;

  /// where to look when there is no region yet (the downloader's start)
  final double fallbackLat, fallbackLon;

  RegionsOverviewPainter(this.regions, this.tiles,
      {this.selected,
      this.pins = const [],
      required this.fallbackLat,
      required this.fallbackLon})
      : super(repaint: tiles);

  /// The view: centre in mercator metres and metres per pixel, fitting the
  /// selected region (or every region) with a margin of context.
  ({double cx, double cy, double mPerPx}) _view(Size size) {
    final fit = selected != null ? [selected!] : regions;
    if (fit.isEmpty) {
      return (
        cx: merc.mercX(fallbackLon),
        cy: merc.mercY(fallbackLat),
        mPerPx: 60000 / math.max(1, math.min(size.width, size.height)),
      );
    }
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    for (final r in fit) {
      x0 = math.min(x0, merc.mercX(r.west));
      x1 = math.max(x1, merc.mercX(r.east));
      y0 = math.min(y0, merc.mercY(r.south));
      y1 = math.max(y1, merc.mercY(r.north));
    }
    final mPerPx = math.max(
        (x1 - x0) * 1.3 / math.max(1, size.width),
        (y1 - y0) * 1.3 / math.max(1, size.height));
    return (cx: (x0 + x1) / 2, cy: (y0 + y1) / 2, mPerPx: math.max(mPerPx, 1));
  }

  Rect _box(Region r, Size size) {
    final v = _view(size);
    double sx(double mx) => (mx - v.cx) / v.mPerPx + size.width / 2;
    double sy(double my) => (v.cy - my) / v.mPerPx + size.height / 2;
    return Rect.fromPoints(Offset(sx(merc.mercX(r.west)), sy(merc.mercY(r.north))),
        Offset(sx(merc.mercX(r.east)), sy(merc.mercY(r.south))));
  }

  /// The region under a tap: the smallest one containing it, so a region
  /// nested inside a larger one can still be picked. Null for open map.
  Region? regionAt(Size size, Offset p) {
    Region? best;
    for (final r in regions) {
      if (!_box(r, size).contains(p)) continue;
      if (best == null || r.widthKm * r.heightKm < best.widthKm * best.heightKm) {
        best = r;
      }
    }
    return best;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _mapBg);
    final v = _view(size);
    double sx(double mx) => (mx - v.cx) / v.mPerPx + size.width / 2;
    double sy(double my) => (v.cy - my) / v.mPerPx + size.height / 2;
    var zi = (math.log(2 * merc.mercHalf / 256.0 / v.mPerPx) / math.ln2).round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final half = math.max(size.width, size.height) * v.mPerPx / 2;
    _paintTiles(canvas, tiles, zi, v.cx, v.cy, half, sx, sy);
    for (final r in regions) {
      final rect = _box(r, size);
      final on = selected?.id == r.id;
      final edge = r.complete ? _teal : _amber;
      canvas.drawRect(
          rect, Paint()..color = edge.withValues(alpha: on ? 0.22 : 0.10));
      canvas.drawRect(
          rect,
          Paint()
            ..color = edge.withValues(alpha: selected == null || on ? 1 : 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = on ? 2.5 : 1.5);
    }
    final dot = Paint()..color = _text;
    for (final p in pins) {
      canvas.drawCircle(
          Offset(sx(merc.mercX(p.lon)), sy(merc.mercY(p.lat))), 3, dot);
    }
  }

  @override
  bool shouldRepaint(RegionsOverviewPainter old) =>
      old.selected?.id != selected?.id ||
      old.regions.length != regions.length ||
      old.pins.length != pins.length;
}
