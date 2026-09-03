// Studies library (mockup 07): saved pins reopen instantly from local storage.

import 'dart:convert';
import 'dart:io';
import '../paths.dart';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../device_budget.dart';
import '../pipeline.dart';
import '../models.dart';
import '../thumbnail.dart';
import '../cloud_sync.dart';
import '../tiles.dart';
import '../mercator.dart' as merc;
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import '../transfer.dart';
import '../share_anchor.dart';
import 'credits_screen.dart';
import 'regions_screen.dart';
import 'onboarding_screen.dart';
import 'pin_screen.dart';
import 'results_screen.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class StudiesScreen extends StatefulWidget {
  const StudiesScreen({super.key});
  @override
  State<StudiesScreen> createState() => _StudiesScreenState();
}

/// How the library is ordered. Date first because that is what you usually
/// want mid-project; name once a project has enough studies to have a scheme.
enum StudySort { dateDesc, dateAsc, nameAsc }

extension on StudySort {
  String get label => switch (this) {
        StudySort.dateDesc => 'Newest first',
        StudySort.dateAsc => 'Oldest first',
        StudySort.nameAsc => 'Name A-Z',
      };
}

class _StudiesScreenState extends State<StudiesScreen> {
  String get _docs => appDocs;

  bool _grid = true;
  StudySort _sort = StudySort.dateDesc;
  bool _backfilling = false;

  /// One provider for the whole grid: the cards overlap heavily at this zoom,
  /// so sharing the cache means a handful of tiles cover the entire library.
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$_docs/tiles'));

  File get _prefsFile => File('$_docs/library_prefs.json');

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _tiles.addListener(_onTiles);
    // another device changed a pin or a correction
    CloudSync.onRemoteChange(() => _sync());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final flag = File('$_docs/onboarded');
      if (!flag.existsSync()) {
        // First run: explain, then go straight to dropping a pin. Landing on an
        // empty library gives a new user nothing to do.
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const OnboardingScreen()))
            .then((_) {
          flag.writeAsStringSync('1');
          if (!mounted) return;
          Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const PinScreen()))
              .then((_) => setState(() {}));
        });
      } else {
        _sync();
        _backfillThumbs();
      }
    });
  }

  void _onTiles() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tiles.removeListener(_onTiles);
    super.dispose();
  }

  /// Tiles covering one card's 800 m view. Picks the coarsest zoom that still
  /// resolves at card size, so a card needs about four tiles rather than forty.
  List<({ui.Image image, double mx0, double myTop, double size})> _tilesFor(
      StudyThumb t) {
    final out = <({ui.Image image, double mx0, double myTop, double size})>[];
    // card is ~170 px wide for a 2*half box; a 256 px tile should cover roughly
    // half of that on screen
    final want = (2 * t.half) / 2;
    var zoom = (math.log(2 * merc.mercHalf / want) / math.ln2).round();
    zoom = zoom.clamp(3, 17);
    final size = 2 * merc.mercHalf / (1 << zoom);
    final n = 1 << zoom;
    final cx = t.centreMx, cy = t.centreMy;
    final tx0 = ((cx - t.half + merc.mercHalf) / size).floor();
    final tx1 = ((cx + t.half + merc.mercHalf) / size).floor();
    final ty0 = ((merc.mercHalf - (cy + t.half)) / size).floor();
    final ty1 = ((merc.mercHalf - (cy - t.half)) / size).floor();
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
        final img = _tiles.tile(zoom, tx, ty);
        if (img == null) continue;
        out.add((
          image: img,
          mx0: tx * size - merc.mercHalf,
          myTop: merc.mercHalf - ty * size,
          size: size,
        ));
      }
    }
    return out;
  }

  /// Reconcile pins and corrections with the owner's other devices. Results
  /// stay where they were computed; what arrives is a study ready to re-run.
  Future<void> _sync() async {
    try {
      final arrived = await syncStudies(_docs);
      if (!mounted) return;
      setState(() {});
      if (arrived > 0) {
        _snack(arrived == 1
            ? '1 study arrived from another device — open it to run'
            : '$arrived studies arrived from another device');
      }
    } catch (_) {
      // offline or iCloud off: the library is still perfectly usable
    }
  }

  void _loadPrefs() {
    try {
      if (!_prefsFile.existsSync()) return;
      final m = jsonDecode(_prefsFile.readAsStringSync()) as Map<String, dynamic>;
      _grid = m['grid'] != false;
      final i = (m['sort'] as num?)?.toInt() ?? 0;
      if (i >= 0 && i < StudySort.values.length) _sort = StudySort.values[i];
    } catch (_) {}
  }

  void _savePrefs() {
    try {
      _prefsFile.writeAsStringSync(
          jsonEncode({'grid': _grid, 'sort': _sort.index}));
    } catch (_) {}
  }

  /// Studies saved before thumbnails existed have no sketch. Build them once,
  /// off the UI thread and one at a time — the source files are large and this
  /// is cosmetic work that must never compete with real analysis.
  Future<void> _backfillThumbs() async {
    if (_backfilling) return;
    _backfilling = true;
    for (final m in _studies()) {
      final dir = m['_dir'] as String;
      // StudyThumb.read rejects the older normalised sketches, which carried no
      // geography and so cannot be placed against imagery — those get rebuilt.
      // The atlas sidecar is likewise version-checked, not just present: a
      // pre-v2 sidecar lacks the raw measures the atlas now prints.
      if (StudyThumb.read(dir) != null && _atlasSidecarCurrent(dir)) continue;
      final src = File('$dir/engine_out.json');
      if (!src.existsSync()) continue;
      try {
        // builds the thumbnail sketch and the atlas sidecar in one pass, so a
        // later export never has to parse the payload
        await buildStudySidecars(dir);
        if (!mounted) return;
        setState(() {});
      } catch (_) {
        // leave this one without a picture and carry on
      }
    }
    _backfilling = false;
  }

  /// (radii per pass, worker cap) for a re-run of a saved study.
  static (int, int) _rerunPlan(List<double> radii, DeviceBudget budget) {
    final segs = estimateSegmentsForRadius(
        2.0 * radii.reduce((a, b) => a > b ? a : b));
    final per = radiiPerPassFor(segs, radii.length + 1, budget);
    return (per, workerCapFor(segs, per, budget));
  }

  /// True when atlas.bin exists AND carries the current format version.
  static bool _atlasSidecarCurrent(String dir) {
    try {
      final f = File('$dir/atlas.bin');
      if (!f.existsSync()) return false;
      final raf = f.openSync();
      final head = raf.readSync(4);
      raf.closeSync();
      // 'ATL2' — must match AtlasData's magic
      return head.length == 4 &&
          head[0] == 0x41 && head[1] == 0x54 && head[2] == 0x4C && head[3] == 0x32;
    } catch (_) {
      return false;
    }
  }

  String _titleOf(Map<String, dynamic> m) {
    final name = (m['name'] as String?)?.trim();
    if (name != null && name.isNotEmpty) return name;
    return '${(m['lat'] as num).toStringAsFixed(4)}, ${(m['lon'] as num).toStringAsFixed(4)}';
  }

  List<Map<String, dynamic>> _studies() {
    final dir = Directory('$_docs/studies');
    if (!dir.existsSync()) return [];
    final out = <Map<String, dynamic>>[];
    for (final d in dir.listSync().whereType<Directory>()) {
      final meta = File('${d.path}/meta.json');
      if (meta.existsSync()) {
        try {
          final m = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
          m['_dir'] = d.path;
          out.add(m);
        } catch (_) {}
      }
    }
    switch (_sort) {
      case StudySort.dateDesc:
        out.sort((a, b) =>
            (b['saved'] ?? '').toString().compareTo((a['saved'] ?? '').toString()));
      case StudySort.dateAsc:
        out.sort((a, b) =>
            (a['saved'] ?? '').toString().compareTo((b['saved'] ?? '').toString()));
      case StudySort.nameAsc:
        out.sort((a, b) =>
            _titleOf(a).toLowerCase().compareTo(_titleOf(b).toLowerCase()));
    }
    return out;
  }

  Future<void> _pickSort() async {
    final choice = await showModalBottomSheet<StudySort>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          for (final s in StudySort.values)
            ListTile(
              leading: Icon(s == _sort ? Icons.check : null, color: _text, size: 20),
              title: Text(s.label, style: const TextStyle(color: _text, fontSize: 15)),
              onTap: () => Navigator.pop(ctx, s),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choice == null) return;
    setState(() => _sort = choice);
    _savePrefs();
  }

  /// Long-press menu: name it, send it to another device, or both.
  Future<void> _studyMenu(Map<String, dynamic> m) async {
    final name = (m['name'] as String?)?.trim();
    final id = studyIdOf((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble());
    await showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.drive_file_rename_outline, color: _text),
            title: const Text('Rename', style: TextStyle(color: _text, fontSize: 15)),
            onTap: () {
              Navigator.pop(ctx);
              _rename(m);
            },
          ),
          ListTile(
            leading: const Icon(Icons.ios_share, color: _text),
            title: const Text('Send to another device',
                style: TextStyle(color: _text, fontSize: 15)),
            subtitle: const Text('Full study - opens without recomputing',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () async {
              Navigator.pop(ctx);
              try {
                await shareStudy(_docs, id, name,
                    origin: shareAnchor(context));
              } catch (e) {
                _snack('$e');
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.push_pin_outlined, color: _text),
            title: const Text('Share just the pin',
                style: TextStyle(color: _text, fontSize: 15)),
            subtitle: const Text('Tiny file - set up the same study elsewhere',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () async {
              Navigator.pop(ctx);
              try {
                await sharePin(
                    _docs,
                    SharedPin(
                      lat: (m['lat'] as num).toDouble(),
                      lon: (m['lon'] as num).toDouble(),
                      radii: ((m['radii'] as List?) ?? [])
                          .map((r) => (r as num).toDouble())
                          .toList(),
                      includePrivate: m['include_private'] == true,
                      name: name,
                    ),
                    origin: shareAnchor(context));
              } catch (e) {
                _snack('$e');
              }
            },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// Bring in a study or pin someone sent (or that you sent yourself).
  Future<void> _import() async {
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'Study or pin', extensions: ['zip', 'sspin', 'json']),
      ]);
      if (file == null) return;
      final res = await importFile(_docs, file.path);
      if (!mounted) return;
      switch (res.kind) {
        case ImportKind.study:
          setState(() {});
          _snack('${res.message} - ${countEdits(_docs, res.studyId!)} corrections came with it');
        case ImportKind.pin:
          final p = res.pin!;
          Navigator.of(context)
              .push(MaterialPageRoute(
                  builder: (_) => PinScreen(
                      initialLat: p.lat,
                      initialLon: p.lon,
                      initialRadii: p.radii,
                      initialIncludePrivate: p.includePrivate)))
              .then((_) => setState(() {}));
        case ImportKind.unknown:
          _snack(res.message);
      }
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _rename(Map<String, dynamic> m) async {
    final ctl = TextEditingController(text: (m['name'] as String?) ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Name this study',
            style: TextStyle(color: _text, fontSize: 17)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: const TextStyle(color: _text),
          decoration: const InputDecoration(
            hintText: 'e.g. BGC - gates open',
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
    if (name == null) return;
    renameStudy(_docs, studyIdOf((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble()), name);
    setState(() {});
  }

  Future<void> _open(Map<String, dynamic> m) async {
    final lat = (m['lat'] as num).toDouble(), lon = (m['lon'] as num).toDouble();
    final path = '${m['_dir']}/engine_out.json';
    // A study that arrived from another device carries its pin and corrections
    // but no results — those stay where they were computed. Send it to the pin
    // screen set up and ready to run rather than failing to open nothing.
    if (!File(path).existsSync()) {
      await Navigator.of(context)
          .push(MaterialPageRoute(
              builder: (_) => PinScreen(
                    initialLat: lat,
                    initialLon: lon,
                    initialRadii: ((m['radii'] as List?) ?? const [])
                        .map((r) => (r as num).toDouble())
                        .toList(),
                    initialIncludePrivate: m['include_private'] == true,
                  )))
          .then((_) => setState(() {}));
      return;
    }
    // Old numbers deserve a warning BEFORE they are read, not after. A study
    // computed before build 25 holds finite-radius values the engine no longer
    // stands behind (the radius bounded the destination, not the route).
    if (studyNeedsRerun(m, m['_dir'] as String)) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('This study needs re-running',
              style: TextStyle(color: _text, fontSize: 17)),
          content: const Text(
              'It was computed before the radius fix (build 25). Its numbers '
              'at every finite radius were measured the old way and no longer '
              'match depthmapX; Rn is unaffected. Re-running takes the same '
              'time as the original run and replaces the results in place.',
              style: TextStyle(color: _dim, fontSize: 13.5, height: 1.45)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'open'),
                child: const Text('Open anyway',
                    style: TextStyle(color: _dim))),
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'rerun'),
                child: const Text('Re-run now',
                    style: TextStyle(color: _text))),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'rerun') {
        if (!mounted) return;
        // the pin screen owns fetching (region / pre-built / OSM), so a
        // re-run from anywhere in the world gets the right map
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PinScreen(
                  initialLat: lat,
                  initialLon: lon,
                  initialRadii: ((m['radii'] as List?) ?? const [])
                      .map((r) => (r as num).toDouble())
                      .toList(),
                  initialIncludePrivate: m['include_private'] == true,
                )));
        if (mounted) setState(() {});
        return;
      }
    }
    if (!mounted) return;
    // read + decode off the UI thread: big studies are 25-100 MB of JSON
    final results = await parseStudyFileBg(path, lat, lon);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results,
              place: '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}',
              gates: const [],
              studyM: (m['study_m'] as num?)?.toDouble(),
              // L5: routes can be traced on a reopened study — the graph is
              // rebuilt on first use, which needs no analysis
              onPrepareRoute: () => prepareRouting(
                  StudyParams(
                    lat: lat,
                    lon: lon,
                    studyM: (m['study_m'] as num?)?.toDouble() ?? 2000.0,
                    radii: ((m['radii'] as List?)
                            ?.map((r) => (r as num).toDouble())
                            .toList()) ??
                        const [400.0, 800.0, 1200.0, 2000.0],
                    includePrivate: m['include_private'] == true,
                    docs: _docs,
                  ),
                  const []),
              onRerun: (gates, onProgress) async {
                final radii = ((m['radii'] as List?)
                        ?.map((r) => (r as num).toDouble())
                        .toList()) ??
                    [400.0, 800.0, 1200.0, 2000.0];
                final budget = await DeviceBudget.read();
                final p = StudyParams(
                  lat: lat,
                  lon: lon,
                  studyM: (m['study_m'] as num?)?.toDouble() ?? 2000.0,
                  radii: radii,
                  includePrivate: m['include_private'] == true,
                  docs: _docs,
                  radiiPerPass: _rerunPlan(radii, budget).$1,
                  maxThreads: _rerunPlan(radii, budget).$2,
                );
                final extract = '$_docs/extract.json';
                // the engine streams engine_out.json into the study folder
                // itself; nothing metropolitan-sized passes through Dart
                await runFullPipeline(p, extract, gates,
                    onProgress: onProgress);
                // recomputed by the current engine — clear any re-run notice
                stampEngineBuild(m['_dir'] as String);
                return parseStudyFileBg(
                    '${m['_dir']}/engine_out.json', lat, lon);
              },
            )));
  }

  Widget _viewToggle(IconData icon, bool gridValue, String tip) {
    final on = _grid == gridValue;
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: () {
          setState(() => _grid = gridValue);
          _savePrefs();
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 36,
          height: 32,
          decoration: BoxDecoration(
            color: on ? const Color(0xFF232C36) : _surface,
            border: Border.all(color: on ? const Color(0xFF3A4552) : _border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, size: 16, color: on ? _text : _dim),
        ),
      ),
    );
  }

  /// One study as a little map. The picture is the point: a grid of coordinates
  /// tells you nothing, a grid of networks is recognisable at a glance.
  Widget _gridCard(Map<String, dynamic> m) {
    final saved = (m['saved'] ?? '').toString().split('T').first;
    final name = (m['name'] as String?)?.trim();
    final named = name != null && name.isNotEmpty;
    final thumb = StudyThumb.read(m['_dir'] as String);
    final stale = studyNeedsRerun(m, m['_dir'] as String);
    return InkWell(
      onTap: () => _open(m),
      onLongPress: () => _studyMenu(m),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Container(
              color: const Color(0xFF0C1015),
              child: thumb == null
                  ? const Center(
                      child: Icon(Icons.location_on,
                          color: Color(0xFF3A4552), size: 22))
                  : CustomPaint(
                      painter: ThumbPainter(thumb, tiles: _tilesFor(thumb))),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_titleOf(m),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: named ? FontWeight.w600 : FontWeight.normal,
                      fontFamily: named ? null : 'monospace',
                      color: _text)),
              const SizedBox(height: 2),
              Text(
                  m['from_cloud'] == true
                      ? '${((m['study_m'] as num?) ?? 2000) ~/ 1000} km - tap to run'
                      : stale
                          ? '${((m['study_m'] as num?) ?? 2000) ~/ 1000} km - re-run needed'
                          : '${((m['study_m'] as num?) ?? 2000) ~/ 1000} km - $saved',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11,
                      color: m['from_cloud'] == true || stale
                          ? const Color(0xFFE8A28A)
                          : _dim)),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final studies = _studies();
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 16),
                Row(children: [
                  const Text('Studies',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: _text)),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute(
                            builder: (_) => const RegionsScreen()))
                        .then((_) => setState(() {})),
                    child: Container(
                      width: 44,
                      height: 44,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: _surface,
                        border: Border.all(color: _border),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: const Icon(Icons.public,
                          size: 18, color: Color(0xFFB8C2CE)),
                    ),
                  ),
                  InkWell(
                    onTap: _import,
                    child: Container(
                      width: 44,
                      height: 44,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: _surface,
                        border: Border.all(color: _border),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: const Icon(Icons.file_download_outlined,
                          size: 18, color: Color(0xFFB8C2CE)),
                    ),
                  ),
                  InkWell(
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const CreditsScreen())),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _surface,
                        border: Border.all(color: _border),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: const Icon(Icons.menu_book_outlined,
                          size: 18, color: Color(0xFFB8C2CE)),
                    ),
                  ),
                ]),
                Text('${studies.length} saved - on this device - hold a study for options',
                    style: const TextStyle(fontSize: 13, color: _dim)),
                if (studies.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    InkWell(
                      onTap: _pickSort,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: _surface,
                          border: Border.all(color: _border),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.swap_vert, size: 15, color: _dim),
                          const SizedBox(width: 6),
                          Text(_sort.label,
                              style: const TextStyle(fontSize: 12.5, color: _text)),
                        ]),
                      ),
                    ),
                    const Spacer(),
                    _viewToggle(
                        Icons.grid_view_rounded, true, 'Thumbnails'),
                    const SizedBox(width: 6),
                    _viewToggle(
                        Icons.view_list_rounded, false, 'List'),
                  ]),
                ],
                const SizedBox(height: 16),
                Expanded(
                  child: studies.isEmpty
                      ? const Center(
                          child: Text('No studies yet.\nDrop your first pin below.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _dim, fontSize: 14, height: 1.6)))
                      : _grid
                      ? GridView.builder(
                          itemCount: studies.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                            childAspectRatio: 0.82,
                          ),
                          itemBuilder: (_, i) => _gridCard(studies[i]),
                        )
                      : ListView.separated(
                          itemCount: studies.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final m = studies[i];
                            final saved =
                                (m['saved'] ?? '').toString().split('T').first;
                            final name = (m['name'] as String?)?.trim();
                            final stale =
                                studyNeedsRerun(m, m['_dir'] as String);
                            return InkWell(
                              onTap: () => _open(m),
                              onLongPress: () => _studyMenu(m),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: _surface,
                                  border: Border.all(color: _border),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(children: [
                                  const Icon(Icons.location_on,
                                      color: Color(0xFFFF5C38), size: 20),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                              name != null && name.isNotEmpty
                                                  ? name
                                                  : '${(m['lat'] as num).toStringAsFixed(4)}, ${(m['lon'] as num).toStringAsFixed(4)}',
                                              style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: name != null && name.isNotEmpty
                                                      ? FontWeight.w600
                                                      : FontWeight.normal,
                                                  fontFamily: name != null && name.isNotEmpty
                                                      ? null
                                                      : 'monospace',
                                                  color: _text)),
                                          const SizedBox(height: 3),
                                          Text(
                                              '${((m['study_m'] as num?) ?? 2000) ~/ 1000} km - ${m['gates'] ?? 0} gates - $saved${m['include_private'] == true ? ' - private roads in' : ''}',
                                              style: const TextStyle(
                                                  fontSize: 12, color: _dim)),
                                          if (stale) ...[
                                            const SizedBox(height: 3),
                                            const Text(
                                                'Computed before the radius fix - re-run needed',
                                                style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: Color(0xFFE8A28A))),
                                          ],
                                        ]),
                                  ),
                                  const Icon(Icons.chevron_right, color: _dim, size: 18),
                                ]),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _text,
                      foregroundColor: _bg,
                      shape:
                          RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                    ),
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => const PinScreen()))
                        .then((_) => setState(() {})),
                    child: const Text('Drop a new pin',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
