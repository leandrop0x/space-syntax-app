// Staged analysis pipeline (user-facing): four explicit steps with the data
// shown as it exists at each stage, run by separate buttons —
//   1. Load     network + satellite context collected
//   2. Cleanup  automatic simplification + gates
//   3. Analyze  raw angular measures (NC / TD / CH)
//   4. Normalize NACH / NAIN, exports, results screen
// Also provides the headless runner used by gate re-runs and saved studies.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'paths.dart';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'engine.dart' as engine;
import 'mercator.dart' as merc;
import 'device_budget.dart';
import 'models.dart';
import 'thumbnail.dart';
import 'atlas_data.dart';
import 'cloud_sync.dart';
import 'tiles.dart';
import 'screens/inspector_screen.dart';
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

  /// Radius batching (P3): radii the engine traverses per pass, chosen from
  /// the device budget so a big study fits instead of dying. 0 = all at once.
  /// Numerically identical either way — proven by the engine's equivalence
  /// tests, batched vs single-pass, bitwise.
  final int radiiPerPass;

  /// Workers the traversal may use; 0 = all cores. Memory scales linearly
  /// with workers and wall-clock does not, so a big study on a tight device
  /// spends fewer of them (P5 item 3).
  final int maxThreads;

  /// Fraction of BUFFER origins to run when estimating choice (P5 item 8).
  /// 1.0 = exact. In-study origins always run whatever this says, because
  /// node count and total depth belong to the origin and cannot be estimated
  /// — which also caps the speedup at about 4x, since the study circle is a
  /// quarter of the fetched area by the 2xRmax rule.
  final double choiceSample;
  StudyParams({
    required this.lat,
    required this.lon,
    required this.studyM,
    required this.radii,
    required this.includePrivate,
    required this.docs,
    this.radiiPerPass = 0,
    this.maxThreads = 0,
    this.choiceSample = 1.0,
  });

  String cfgJson(List<Map<String, double>> gates,
          {List<Map<String, dynamic>> edits = const [], String? extractPath}) =>
      jsonEncode({
        'pin_lat': lat,
        'pin_lon': lon,
        'study_radius_m': studyM,
        'radii': radii,
        'include_rn': true,
        'include_private_roads': includePrivate,
        'gates': gates,
        'edits': edits,
        if (radiiPerPass > 0) 'radii_per_pass': radiiPerPass,
        if (maxThreads > 0) 'max_threads': maxThreads,
        if (choiceSample < 1.0) 'choice_sample': choiceSample,
        if (extractPath != null) 'extract_path': extractPath,
      });
}

/// One analyst correction, persisted with the study and replayed on re-runs.
class NetEdit {
  final String kind; // link | unlink | gate
  final double lat, lon;
  final double? lat2, lon2;
  const NetEdit(this.kind, this.lat, this.lon, [this.lat2, this.lon2]);
  Map<String, dynamic> toJson() => {
        'kind': kind,
        'lat': lat,
        'lon': lon,
        if (lat2 != null) 'lat2': lat2,
        if (lon2 != null) 'lon2': lon2,
      };
  static NetEdit fromJson(Map<String, dynamic> m) => NetEdit(
        m['kind'] as String,
        (m['lat'] as num).toDouble(),
        (m['lon'] as num).toDouble(),
        (m['lat2'] as num?)?.toDouble(),
        (m['lon2'] as num?)?.toDouble(),
      );
}

List<NetEdit> loadEdits(String docs, String studyId) {
  final f = File('$docs/studies/$studyId/edits.json');
  if (!f.existsSync()) return [];
  try {
    return (jsonDecode(f.readAsStringSync()) as List)
        .map((e) => NetEdit.fromJson(e as Map<String, dynamic>))
        .toList();
  } catch (_) {
    return [];
  }
}

void saveEdits(String docs, String studyId, List<NetEdit> edits) {
  final dir = Directory('$docs/studies/$studyId')..createSync(recursive: true);
  File('${dir.path}/edits.json')
      .writeAsStringSync(jsonEncode(edits.map((e) => e.toJson()).toList()));
  // corrections are the analyst's judgement and are worth carrying between
  // devices, so bump the sync clock and publish
  final meta = File('${dir.path}/meta.json');
  if (meta.existsSync()) {
    try {
      final m = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
      m['updated'] = DateTime.now().toUtc().toIso8601String();
      meta.writeAsStringSync(jsonEncode(m));
    } catch (_) {}
  }
  final mine = localStudy(docs, studyId);
  if (mine != null) unawaited(CloudSync.push(mine));
}

String studyIdOf(double lat, double lon) =>
    '${lat.toStringAsFixed(4)}_${lon.toStringAsFixed(4)}';

/// The build whose engine last changed what the numbers MEAN — build 25's
/// route-bounded radius (spec §8.1a). Stamped into meta.json when results are
/// saved; a study with results and a lower stamp (or none, which is every
/// study saved before this field existed) was computed the old way and its
/// finite-radius numbers need re-running. Bump ONLY when an engine change
/// makes saved numbers non-comparable, and update the punchlist note when
/// you do.
const int engineNumbersBuild = 25;

/// Does this saved study predate the current engine numbers? Only studies
/// that actually hold results can be stale — a pin synced from another device
/// has nothing to re-run yet and already says "tap to run".
bool studyNeedsRerun(Map<String, dynamic> meta, String dir) {
  if (!File('$dir/engine_out.json').existsSync()) return false;
  return ((meta['engine_build'] as num?)?.toInt() ?? 0) < engineNumbersBuild;
}

/// Record that a study's results were just recomputed by the current engine
/// (used by re-run paths that write engine_out.json without going through
/// saveStudy).
void stampEngineBuild(String dir) {
  final f = File('$dir/meta.json');
  if (!f.existsSync()) return;
  try {
    final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    m['engine_build'] = engineNumbersBuild;
    f.writeAsStringSync(jsonEncode(m));
  } catch (_) {}
}

/// Rebuild the engine's graph for a study that was opened from the library,
/// so it can trace routes (L5). Load and clean only — routing reads the
/// cleaned segment map and never the analysis — so this is seconds, not
/// another run. Throws with a readable reason when the cached map is not the
/// one this study was computed from.
Future<void> prepareRouting(StudyParams p, List<Map<String, double>> gates) async {
  final cache = File('${p.docs}/extract.json');
  final meta = File('${p.docs}/extract.meta.json');
  if (!cache.existsSync()) {
    throw Exception('The map this study used is no longer on the device. '
        'Re-run it to trace routes.');
  }
  // the cache holds ONE extract — the last one fetched. Routing on someone
  // else's network would draw confident nonsense, so check the pin first.
  try {
    final v = jsonDecode(meta.existsSync()
        ? meta.readAsStringSync()
        : cache.readAsStringSync()) as Map<String, dynamic>;
    final dLat = ((v['pin_lat'] as num).toDouble() - p.lat).abs() * 110600.0;
    final dLon = ((v['pin_lon'] as num).toDouble() - p.lon).abs() * 111320.0;
    if (dLat > 250 || dLon > 250) {
      throw Exception('The map on this device is for a different study. '
          'Re-run this one to trace routes.');
    }
  } catch (e) {
    if (e is Exception && '$e'.contains('different study')) rethrow;
  }
  await engine.stageFree();
  void check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  final eds = loadEdits(p.docs, studyIdOf(p.lat, p.lon));
  check(await engine.stageLoad(
      p.cfgJson(gates,
          edits: eds.map((e) => e.toJson()).toList(), extractPath: cache.path),
      ''));
  check(await engine.stageClean());
}

/// Headless full pipeline (gate re-runs, saved-study re-runs). Analysis runs
/// chunked so callers can show real progress — a silent multi-minute rerun
/// read as a hang in the field (issue #10).
Future<String> runFullPipeline(
    StudyParams p, String extractPath, List<Map<String, double>> gates,
    {void Function(int done, int total)? onProgress,
    List<NetEdit>? edits}) async {
  await engine.stageFree();
  void check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  final eds = edits ?? loadEdits(p.docs, studyIdOf(p.lat, p.lon));
  check(await engine.stageLoad(
      p.cfgJson(gates,
          edits: eds.map((e) => e.toJson()).toList(), extractPath: extractPath),
      ''));
  // The clean payload is the ONLY place cleaning positions exist. Discarding it
  // here meant a re-run silently produced a study whose atlas could show no
  // cleaning at all, while its cover page reported hundreds of repairs.
  final cleanOut = await engine.stageClean();
  check(cleanOut);
  writeCleaningMarks(
      '${p.docs}/studies/${studyIdOf(p.lat, p.lon)}', cleanOut);
  var complete = false;
  var total = 0;
  while (!complete) {
    final count = total == 0 ? 400 : math.max(400, total ~/ 60);
    final out = await engine.stageAnalyzeChunk(jsonEncode({'count': count}));
    check(out);
    final v = jsonDecode(out) as Map<String, dynamic>;
    total = (v['total'] as num).toInt();
    complete = v['complete'] == true;
    onProgress?.call((v['done'] as num).toInt(), total);
  }
  check(await engine.stageAnalyze()); // sealed - fetches payload only
  // The engine streams the payload straight into the study folder — at
  // metropolitan scale it is hundreds of MB, and holding it as a Dart string
  // (let alone twice, write-then-parse) is what killed the Chicago R10k run.
  final sdir =
      Directory('${p.docs}/studies/${studyIdOf(p.lat, p.lon)}')..createSync(recursive: true);
  final out = await engine.stageNormalize(jsonEncode({
    'export_dir': '${p.docs}/export_latest',
    'payload_path': '${sdir.path}/engine_out.json',
    'results_bin_path': '${sdir.path}/results.bin',
  }));
  check(out);
  await engine.stageFree();
  return out;
}

/// Pass null as [finalPayload] when the engine has already streamed
/// engine_out.json to disk itself (the payload_path flow) — then only the
/// metadata is written here.
void saveStudy(StudyParams p, List<Map<String, double>> gates, String? finalPayload,
    {int? epsg}) {
  final id = '${p.lat.toStringAsFixed(4)}_${p.lon.toStringAsFixed(4)}';
  final dir = Directory('${p.docs}/studies/$id')..createSync(recursive: true);
  // keep any name the analyst gave this study across re-runs
  String? existingName;
  final metaFile = File('${dir.path}/meta.json');
  if (metaFile.existsSync()) {
    try {
      existingName =
          (jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>)['name']
              as String?;
    } catch (_) {}
  }
  if (finalPayload != null) {
    File('${dir.path}/engine_out.json').writeAsStringSync(finalPayload);
  }
  metaFile.writeAsStringSync(jsonEncode({
    if (existingName != null && existingName.isNotEmpty) 'name': existingName,
    'lat': p.lat,
    'lon': p.lon,
    'study_m': p.studyM,
    'include_private': p.includePrivate,
    'radii': p.radii,
    'gates': gates.length,
    if (epsg != null) 'epsg': epsg,
    'engine_build': engineNumbersBuild,
    'saved': DateTime.now().toIso8601String(),
  }));
}

/// Build the small files the library and the atlas read, off the UI thread.
///
/// Both are derived from the study payload, and deriving them is the expensive
/// part — a 33,000-segment payload costs a transient 180 MB to decode. Doing it
/// once here, in a background isolate, means the library never opens a study to
/// draw a card and the atlas never parses the payload at export time. That
/// parse, running beside the copy the results screen already holds, is what got
/// the app killed mid-export.
Future<void> buildStudySidecars(String studyDir) => Isolate.run(() {
      final payload = File('$studyDir/engine_out.json');
      if (!payload.existsSync()) return;
      writeThumbnail(studyDir, payload.readAsStringSync());
      try {
        final meta = jsonDecode(
            File('$studyDir/meta.json').readAsStringSync()) as Map<String, dynamic>;
        AtlasData.load('$studyDir/engine_out.json',
                (meta['lat'] as num).toDouble(), (meta['lon'] as num).toDouble())
            .writeBinary(studyDir);
      } catch (_) {
        // no sidecar: the atlas falls back to the payload, just more expensively
      }
    });

/// Give a study a legible name (owner request: studies should not be
/// identified by coordinates). Stored in meta.json and preserved on re-runs.
void renameStudy(String docs, String studyId, String name) {
  final f = File('$docs/studies/$studyId/meta.json');
  if (!f.existsSync()) return;
  try {
    final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    if (name.trim().isEmpty) {
      m.remove('name');
    } else {
      m['name'] = name.trim();
    }
    // `saved` is when the study was computed and is shown in the library;
    // `updated` is the sync clock, so renaming does not restate the date.
    m['updated'] = DateTime.now().toUtc().toIso8601String();
    f.writeAsStringSync(jsonEncode(m));
    final mine = localStudy(docs, studyId);
    if (mine != null) unawaited(CloudSync.push(mine));
  } catch (_) {}
}

class _NetPreview {
  final List<List<Offset>> lines;
  final Map<String, dynamic> counts;
  final List<LineProps> props; // parallel to lines; empty when absent
  _NetPreview(this.lines, this.counts, this.props);
}

_NetPreview _parsePreview(String payload, double pinLat, double pinLon) {
  final v = jsonDecode(payload) as Map<String, dynamic>;
  final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
  final lines = <List<Offset>>[];
  final props = <LineProps>[];
  final rawProps = v['network_props'] as List? ?? [];
  var idx = 0;
  for (final line in (v['network'] as List? ?? [])) {
    final pts = <Offset>[];
    for (final c in (line as List)) {
      pts.add(Offset(merc.mercX((c[0] as num).toDouble()) - pinMx,
          merc.mercY((c[1] as num).toDouble()) - pinMy));
    }
    if (pts.length >= 2) {
      lines.add(pts);
      if (idx < rawProps.length) {
        final p = rawProps[idx] as Map<String, dynamic>;
        props.add(LineProps(p['n'] as String?, (p['h'] ?? '') as String,
            ((p['l'] ?? 0) as num).toDouble()));
      }
    }
    idx++;
  }
  return _NetPreview(
      lines, (v['counts'] as Map<String, dynamic>?) ?? {}, props);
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

/// Public: heavy JSON decode off the UI thread (watchdog safety - a 26 MB+
/// engine payload decoded on the main thread freezes the app long enough
/// for iOS to kill it on big studies).
Future<StudyResults> parseResultsBg(String payload, double lat, double lon) =>
    Isolate.run(() => StudyResults.parse(payload, lat, lon));

/// Read AND decode a saved study fully off the UI thread (file read of a
/// 100 MB study also blocks long enough to matter).
Future<StudyResults> parseStudyFileBg(String path, double lat, double lon) =>
    Isolate.run(() {
      // Prefer the binary sidecar: same study, read in about a second where
      // a metropolitan JSON decode takes tens of seconds and a multi-GB
      // transient. Any problem with it falls back to the canonical JSON.
      final bin = File(path.replaceFirst(
          RegExp(r'engine_out\.json$'), 'results.bin'));
      if (bin.path != path && bin.existsSync()) {
        try {
          final js = File(path);
          if (!js.existsSync() ||
              !bin.lastModifiedSync().isBefore(js.lastModifiedSync())) {
            return StudyResults.parseBin(bin.readAsBytesSync(), lat, lon);
          }
        } catch (_) {
          // fall through to JSON
        }
      }
      final s = File(path).readAsStringSync();
      return StudyResults.parse(s, lat, lon);
    });

enum _St { idle, running, done, failed }

class PipelineScreen extends StatefulWidget {
  final StudyParams params;

  /// Path to the extract file. The engine reads it off disk itself — a
  /// metropolitan extract is >100 MB and never belongs in a Dart string.
  final String extractPath;
  final List<Map<String, double>> gates;
  final void Function(List<Map<String, double>>)? onGatesSaved;
  final bool autoRun;
  const PipelineScreen(
      {super.key,
      required this.params,
      required this.extractPath,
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

  /// L6: what the topology close excluded, said plainly at the cleanup stage
  /// rather than left for the analyst to notice. Null when nothing was.
  String? orphans;
  StudyResults? results;
  // Live stage-3 state: NC at the smallest radius per origin (== preview line
  // index), quantile cuts for coloring, and progress counters.
  List<double?>? ncLive;
  List<double>? ncCuts;
  int anDone = 0, anTotal = 0;
  int? _epsg;
  /// raw (as-loaded) network kept for the editor's original/cleaned toggle
  _NetPreview? rawPreview;
  /// stage-3 sub-step label (segment map / traversal / finalising)
  String subStep = '';
  DeviceBudget? _budget;
  /// milestone save state
  bool resumedRun = false;
  DateTime? lastSave;

  /// How many radii already have a published, openable study on disk while the
  /// rest of the run continues (P5 item 4). Rn sorts last and is most of the
  /// compute, so the finite radii are readable hours before the run ends.
  int radiiReady = 0;
  /// satellite underlay for the preview panel (owner request: network and
  /// cleanup views need imagery underneath)
  bool previewSat = false;
  late final TileProvider _tiles = TileProvider(esriWorldImagery,
      Directory('$appDocs/tiles'));
  /// analyst corrections, persisted per study and replayed on every run
  late List<NetEdit> edits =
      loadEdits(widget.params.docs, studyIdOf(widget.params.lat, widget.params.lon));

  @override
  void initState() {
    super.initState();
    DeviceBudget.read().then((b) {
      if (mounted) setState(() => _budget = b);
    });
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

  String get _checkpointPath =>
      '${widget.params.docs}/studies/${studyIdOf(widget.params.lat, widget.params.lon)}/analysis.ckpt';

  static String _ago(DateTime t) {
    final s = DateTime.now().difference(t).inSeconds;
    return s < 60 ? '${s}s ago' : '${(s / 60).floor()}m ago';
  }

  /// A milestone save from an interrupted run, if one is waiting.
  bool get _hasCheckpoint => File(_checkpointPath).existsSync();

  /// Exact device guardrail, once Load has told us the real street count
  /// (the pin screen could only estimate from area). Null when the study
  /// comfortably fits this device.
  SizeEstimate? get _exactEstimate {
    final edges = (preview?.counts['edges'] as num?)?.toInt() ?? 0;
    if (edges == 0 || _budget == null) return null;
    final e = assessStudy(
        segments: edges,
        radii: widget.params.radii.length + 1,
        budget: _budget!);
    return e.verdict == Verdict.ok ? null : e;
  }

  String? get _sizeWarning {
    final e = _exactEstimate;
    return e == null ? null : '${e.headline}. ${e.detail}';
  }

  Future<void> _runStage(int i) async {
    // hold the screen awake: iOS suspends (and then kills) backgrounded apps
    // mid-analysis - the likeliest cause of unexplained field crashes
    WakelockPlus.enable();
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
              widget.params.cfgJson(widget.gates,
                  edits: edits.map((e) => e.toJson()).toList(),
                  extractPath: widget.extractPath),
              '');
          _check(out);
          final pv = await _parsePreviewBg(out, la, lo);
          rawPreview = pv;
          // keep the as-mapped network for the atlas's before/after pages: it
          // only exists at this stage and is not in the final payload
          final studyDir =
              '${widget.params.docs}/studies/${studyIdOf(la, lo)}';
          Directory(studyDir).createSync(recursive: true);
          writeRawNetwork(studyDir, out);
          final hdr = jsonDecode(out) as Map<String, dynamic>;
          final epsg = (hdr['epsg'] as num?)?.toInt();
          _epsg = epsg;
          final utmOk = hdr['utm_ok'] != false;
          setState(() {
            preview = pv;
            previewIsCleaned = false;
            // the projection is chosen from the pin, so it changes with
            // location - show which one measured this study
            note[0] =
                '${pv.counts['edges']} raw links - ${pv.counts['network_km']} km - '
                '${hdr['source'] ?? '?'} @ ${(hdr['timestamp'] ?? '').toString().split('T').first}'
                '${epsg != null ? ' - measured in EPSG:$epsg' : ''}'
                '${utmOk ? '' : ' - WARNING: beyond UTM limits, distances unreliable'}';
          });
        case 1:
          final out = await engine.stageClean();
          _check(out);
          final v = jsonDecode(out) as Map<String, dynamic>;
          final sum = (v['summary'] as Map<String, dynamic>?) ?? {};
          // keep every cleaning action's position for the atlas: this payload
          // is the only place they exist
          writeCleaningMarks(
              '${widget.params.docs}/studies/${studyIdOf(la, lo)}', out);
          final pv = await _parsePreviewBg(out, la, lo);
          setState(() {
            preview = pv;
            previewIsCleaned = true;
            ncLive = null;
            ncCuts = null;
            final parts = <String>[
              '${sum['junctions_induced'] ?? 0} T-joins',
              '${sum['endpoints_healed'] ?? 0} healed',
              '${sum['duplicates_removed'] ?? 0} dupes',
              if ((sum['roundabouts_collapsed'] ?? 0) != 0)
                '${sum['roundabouts_collapsed']} roundabouts',
              if ((sum['twin_pairs_merged'] ?? 0) != 0)
                '${sum['twin_pairs_merged']} twin pairs',
              if ((sum['slip_roads_removed'] ?? 0) != 0)
                '${sum['slip_roads_removed']} slips',
              if ((sum['stubs_trimmed'] ?? 0) != 0) '${sum['stubs_trimmed']} stubs',
              '${sum['gates_applied']} gates',
            ];
            note[1] = parts.join(' - ');
            // L6: fragments the topology close excluded. Usually digitisation
            // gaps a manual link would rescue, occasionally genuine islands —
            // either way the analyst should see them before the analysis runs
            // on a network they were silently removed from.
            final orphanLines = (jsonDecode(out) as Map<String, dynamic>)['orphans'];
            final orphanCount = (orphanLines as List?)?.length ?? 0;
            if (orphanCount > 0) {
              final km = (((jsonDecode(out) as Map<String, dynamic>)['orphan_len_m']
                          as num?)
                      ?.toDouble() ??
                  0) /
                  1000.0;
              orphans = '$orphanCount stranded '
                  '${orphanCount == 1 ? 'fragment' : 'fragments'} '
                  '(${km.toStringAsFixed(km < 1 ? 2 : 1)} km) were excluded — '
                  'open Inspect / edit to link any that are gaps in the map';
            } else {
              orphans = null;
            }
          });
        case 2:
          // The size verdict is shown, not enforced: the analyst decides
          // (owner ruling 2026-08-22). Milestone saves make an interrupted
          // run recoverable rather than lost.
          // Chunked run: NC per origin is final as soon as its chunk lands
          // (colored at the smallest radius); choice needs every origin, so
          // the full measures seal only when the last chunk completes.
          anDone = 0;
          anTotal = 0;
          var complete = false;
          final ckpt = _checkpointPath;
          while (!complete) {
            final count = anTotal == 0 ? 400 : math.max(400, anTotal ~/ 60);
            final sdirEarly = '${widget.params.docs}/studies/${studyIdOf(la, lo)}';
            Directory(sdirEarly).createSync(recursive: true);
            final out = await engine.stageAnalyzeChunk(jsonEncode({
              'count': count,
              'checkpoint_path': ckpt,
              'checkpoint_every': 6,
              // P5 item 4: when a radius group finishes, write a study of the
              // radii done so far. Rn sorts last and is most of the compute,
              // so this is what turns "wait days for anything" into "the
              // finite radii are ready in hours".
              'payload_path': '$sdirEarly/engine_out.json',
              'results_bin_path': '$sdirEarly/results.bin',
            }));
            _check(out);
            final v = jsonDecode(out) as Map<String, dynamic>;
            anDone = (v['done'] as num).toInt();
            anTotal = (v['total'] as num).toInt();
            complete = v['complete'] == true;
            if (v['resumed'] == true) resumedRun = true;
            if (v['checkpointed'] == true) lastSave = DateTime.now();
            final pubd = (v['radii_published'] as num?)?.toInt() ?? 0;
            if (pubd > radiiReady) {
              // a study of the finished radii is now on disk and openable
              saveStudy(widget.params, widget.gates, null, epsg: _epsg);
              setState(() => radiiReady = pubd);
            }
            final ph = (v['phase'] ?? '') as String;
            subStep = switch (ph) {
              'segment_map' => '3a - building the segment map',
              'traversing' => '3b - angular traversal from every street',
              'finalising' => '3c - finalising choice and depth',
              _ => subStep,
            };
            final pv = v['nc_preview'] as List? ?? [];
            if (pv.isNotEmpty) {
              ncLive ??= List<double?>.filled(anTotal, null);
              if (ncLive!.length == anTotal) {
                for (final e in pv) {
                  final o = ((e as List)[0] as num).toInt();
                  if (o < ncLive!.length) ncLive![o] = (e[1] as num).toDouble();
                }
                final vals = ncLive!.whereType<double>().toList()..sort();
                if (vals.length >= 25) {
                  ncCuts = [
                    for (var q = 1; q < 5; q++)
                      vals[math.min(vals.length - 1, vals.length * q ~/ 5)]
                  ];
                }
              }
            }
            if (!mounted) return;
            setState(() {
              if (!complete) {
                final saved = lastSave == null
                    ? ''
                    : ' - saved ${_ago(lastSave!)}';
                note[2] =
                    '$anDone / $anTotal origins - ${(100 * anDone / math.max(1, anTotal)).toStringAsFixed(0)}%$saved';
              }
            });
          }
          final out = await engine.stageAnalyze(); // sealed - fetches payload only
          _check(out);
          final counts = await _parseCountsBg(out);
          setState(() {
            note[2] =
                '${counts['segments']} segments - ${counts['in_study']} in study area - NC/TD/CH computed';
          });
        case 3:
          // Engine streams the payload to disk; Dart never holds it as a
          // string. Display parses it back from the file, off the UI thread.
          final sid0 = studyIdOf(la, lo);
          final sdir = Directory('${widget.params.docs}/studies/$sid0')
            ..createSync(recursive: true);
          final payloadPath = '${sdir.path}/engine_out.json';
          final out = await engine.stageNormalize(jsonEncode({
            'export_dir': '${widget.params.docs}/export_latest',
            'payload_path': payloadPath,
            'results_bin_path': '${sdir.path}/results.bin',
          }));
          _check(out);
          final res = await parseStudyFileBg(payloadPath, la, lo);
          saveStudy(widget.params, widget.gates, null, epsg: _epsg);
          final sid = studyIdOf(la, lo);
          final mine = localStudy(widget.params.docs, sid);
          if (mine != null) unawaited(CloudSync.push(mine));
          unawaited(buildStudySidecars(
              '${widget.params.docs}/studies/${studyIdOf(la, lo)}'));
          // session deliberately NOT freed: route tracing (§8.5) needs the
          // same segment graph the analysis used. Freed in dispose().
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
    } finally {
      if (!st.contains(_St.running)) {
        WakelockPlus.disable();
      }
    }
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    engine.stageFree();
    super.dispose();
  }

  void _check(String out) {
    final v = jsonDecode(out) as Map<String, dynamic>;
    if (v['error'] != null) throw Exception('engine: ${v['error']}');
  }

  void _openInspector() {
    final pv = preview;
    if (pv == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => InspectorScreen(
              lines: pv.lines,
              props: pv.props,
              rawLines: previewIsCleaned ? rawPreview?.lines : null,
              summary: previewIsCleaned
                  ? note[1]
                  : 'as mapped - run Cleanup to see the repaired graph',
              pinLat: widget.params.lat,
              pinLon: widget.params.lon,
              edits: edits,
              onApply: previewIsCleaned ? _applyEdits : null,
            )));
  }

  /// Persist the analyst's corrections and re-run Load+Cleanup so the
  /// cleaned graph on screen reflects them (analysis stages reset - the
  /// user reviews the corrected network before spending minutes on it).
  Future<void> _applyEdits(List<NetEdit> newEdits) async {
    edits = List.of(newEdits);
    saveEdits(widget.params.docs, studyIdOf(widget.params.lat, widget.params.lon),
        edits);
    setState(() {
      st[2] = _St.idle;
      st[3] = _St.idle;
      note[2] = '';
      note[3] = '';
      ncLive = null;
      ncCuts = null;
      results = null;
    });
    await engine.stageFree();
    await _runStage(0);
    if (st[0] == _St.done) await _runStage(1);
  }

  /// Open the radii published so far, while the run continues. Read from the
  /// file the engine wrote, so nothing large crosses back through Dart.
  Future<void> _openPartial() async {
    final sdir =
        '${widget.params.docs}/studies/${studyIdOf(widget.params.lat, widget.params.lon)}';
    try {
      final res = await parseStudyFileBg(
          '$sdir/engine_out.json', widget.params.lat, widget.params.lon);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ResultsScreen(
                results: res,
                place:
                    '${widget.params.lat.toStringAsFixed(4)}, ${widget.params.lon.toStringAsFixed(4)}',
                gates: widget.gates,
                studyM: widget.params.studyM,
              )));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    }
  }

  void _openResults() {
    if (results == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results!,
              place:
                  '${widget.params.lat.toStringAsFixed(4)}, ${widget.params.lon.toStringAsFixed(4)}',
              gates: widget.gates,
              canRoute: true,
              studyM: widget.params.studyM,
              onRerun: (g, onProgress) async {
                widget.onGatesSaved?.call(g);
                final p = widget.params;
                await runFullPipeline(p, widget.extractPath, g,
                    onProgress: onProgress);
                final sdir = '${p.docs}/studies/${studyIdOf(p.lat, p.lon)}';
                saveStudy(p, g, null);
                unawaited(buildStudySidecars(sdir));
                return parseStudyFileBg('$sdir/engine_out.json', p.lat, p.lon);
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
        child: LayoutBuilder(builder: (context, c) {
          // Wide screens (Mac, iPad): the map owns the canvas and the stages
          // live in a side rail, the way the pin screen already does it.
          return c.maxWidth >= 700 ? _buildWide() : _buildCompact();
        }),
      ),
    );
  }

  Widget _buildCompact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _headerRow(),
              const SizedBox(height: 12),
              ..._banners(),
              Expanded(child: _mapPanel()),
              ..._tailCards(),
            ]),
          ),
        ),
      );

  Widget _buildWide() => Row(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
            child: _mapPanel(),
          ),
        ),
        SizedBox(
          width: 400,
          child: Container(
            decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: _border))),
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _headerRow(),
                    const SizedBox(height: 12),
                    ..._banners(),
                    ..._tailCards(),
                  ]),
            ),
          ),
        ),
      ]);

  Widget _headerRow() => Row(children: [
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
                ]);

  List<Widget> _banners() => [
                if (_hasCheckpoint && st[2] != _St.done)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0x1A7BE38B),
                      border: Border.all(color: const Color(0xFF7BE38B)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(children: [
                      const Icon(Icons.restore, size: 17, color: Color(0xFF7BE38B)),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                            'An interrupted analysis was saved. Run stage 3 again '
                            'and it continues from where it stopped.',
                            style: TextStyle(fontSize: 12, color: _text)),
                      ),
                      TextButton(
                        onPressed: () {
                          final f = File(_checkpointPath);
                          if (f.existsSync()) f.deleteSync();
                          setState(() {});
                        },
                        child: const Text('Discard',
                            style: TextStyle(fontSize: 12, color: _dim)),
                      ),
                    ]),
                  ),
                if (_sizeWarning != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0x1AE8A28A),
                      border: Border.all(color: const Color(0xFFE8A28A)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 17, color: Color(0xFFE8A28A)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_sizeWarning!,
                            style: const TextStyle(fontSize: 12, color: _text)),
                      ),
                    ]),
                  ),
              ];

  Widget _mapPanel() => Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: _mapBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(children: [
                        Positioned.fill(
                          child: preview == null
                              ? const Center(
                                  child: Text('Network preview appears here after Load',
                                      style: TextStyle(color: _dim, fontSize: 13)))
                              : CustomPaint(
                                  painter: _PreviewPainter(
                                      preview!.lines,
                                      previewIsCleaned,
                                      ncLive,
                                      ncCuts,
                                      anDone,
                                      previewSat ? _tiles : null,
                                      widget.params.lat,
                                      widget.params.lon),
                                  size: Size.infinite,
                                ),
                        ),
                        if (preview != null)
                          Positioned(
                            left: 10,
                            top: 10,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => previewSat = !previewSat),
                              child: Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: previewSat
                                      ? _text
                                      : _surface.withValues(alpha: 0.92),
                                  border: Border.all(color: _border),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(Icons.satellite_alt,
                                    size: 16,
                                    color: previewSat
                                        ? _mapBg
                                        : const Color(0xFFB8C2CE)),
                              ),
                            ),
                          ),
                        if (preview != null)
                          Positioned(
                            right: 10,
                            top: 10,
                            child: InkWell(
                              onTap: _openInspector,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: _surface.withValues(alpha: 0.92),
                                  border: Border.all(color: _border),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Icon(Icons.search,
                                      size: 14, color: Color(0xFFB8C2CE)),
                                  const SizedBox(width: 6),
                                  Text(previewIsCleaned ? 'Inspect / edit' : 'Inspect',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFFB8C2CE))),
                                ]),
                              ),
                            ),
                          ),
                      ]),
                    ),
                  );

  List<Widget> _tailCards() => [
        if (orphans != null && st[2] != _St.done) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0x1AE8A28A),
              border: Border.all(color: const Color(0xFFE8A28A)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              const Icon(Icons.scatter_plot_outlined,
                  size: 17, color: Color(0xFFE8A28A)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(orphans!,
                    style: const TextStyle(fontSize: 12, color: _text, height: 1.35)),
              ),
            ]),
          ),
        ],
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
                // Item 4: the finite radii are computed and written long
                // before Rn finishes, so offer them rather than making the
                // analyst wait for the whole run.
                if (results == null && radiiReady > 0) ...[
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _text,
                        side: const BorderSide(color: Color(0xFF3A4552)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(23)),
                      ),
                      onPressed: _openPartial,
                      child: Text(
                          'Open the first $radiiReady ${radiiReady == 1 ? "radius" : "radii"} now',
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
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
              ];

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
            if (i == 2 && subStep.isNotEmpty && s != _St.idle) ...[
              const SizedBox(height: 3),
              Text(subStep,
                  style: const TextStyle(
                      fontSize: 11, fontStyle: FontStyle.italic, color: Color(0xFF7BE38B))),
            ],
            if (i == 2 && s == _St.running && anTotal > 0) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: anDone / anTotal,
                  minHeight: 3,
                  backgroundColor: const Color(0xFF1E252E),
                  color: const Color(0xFF3FB3C6),
                ),
              ),
            ],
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

// Same 5-class quantile ramp as the results screen.
const _previewRamp = [
  Color(0xFF2E55D4), Color(0xFF3FB3C6), Color(0xFF3FB566),
  Color(0xFFC9C83B), Color(0xFFE23B2B),
];

class _PreviewPainter extends CustomPainter {
  final List<List<Offset>> lines;
  final bool cleaned;
  // Live stage-3 coloring: nc[i] is NC (smallest radius) for preview line i,
  // null while that origin is still pending; cuts = 4 ascending thresholds.
  final List<double?>? nc;
  final List<double>? cuts;
  final int rev; // nc is mutated in place - rev drives repaint
  final TileProvider? tiles; // satellite underlay when enabled
  final double pinLat, pinLon;
  _PreviewPainter(this.lines, this.cleaned,
      [this.nc, this.cuts, this.rev = 0, this.tiles, this.pinLat = 0, this.pinLon = 0])
      : super(repaint: tiles);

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
    // Satellite underlay: lines are pin-relative mercator metres, so tiles
    // place with the same linear transform (display space only; spec §2).
    final tp = tiles;
    if (tp != null) {
      final pinMx = merc.mercX(pinLon), pinMy = merc.mercY(pinLat);
      double sx(double mx) => (mx - pinMx - minX) * scale + ox;
      double sy(double my) => (maxY - (my - pinMy)) * scale + oy;
      final mPerPx = 1.0 / scale;
      var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2).round();
      zi = zi.clamp(3, tp.source.maxZoom);
      final t = 2 * merc.mercHalf / (1 << zi);
      final n = 1 << zi;
      final tx0 = ((pinMx + minX + merc.mercHalf) / t).floor();
      final tx1 = ((pinMx + maxX + merc.mercHalf) / t).floor();
      final ty0 = ((merc.mercHalf - (pinMy + maxY)) / t).floor();
      final ty1 = ((merc.mercHalf - (pinMy + minY)) / t).floor();
      final paint = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..filterQuality = FilterQuality.medium;
      for (var tx = tx0; tx <= tx1; tx++) {
        for (var ty = ty0; ty <= ty1; ty++) {
          if (tx < 0 || ty < 0 || tx >= n || ty >= n) continue;
          final img = tp.tile(zi, tx, ty);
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
    // The engine guarantees preview line i == segment/origin i; if the counts
    // ever disagree, fall back to the uncolored network rather than mis-map.
    final live = nc != null && cuts != null && nc!.length == lines.length;
    final base = Paint()
      ..color = live
          ? const Color(0xFF39424E)
          : cleaned
              ? const Color(0xFF3FB3C6)
              : const Color(0xFF55606E)
      ..strokeWidth = 0.7
      ..style = PaintingStyle.stroke;
    // Bucket lines into one path per class so a 30k-line network repaints
    // with 6 draw calls instead of 30k.
    final basePath = Path();
    final classPaths = List.generate(5, (_) => Path());
    for (var i = 0; i < lines.length; i++) {
      final v = live ? nc![i] : null;
      Path target = basePath;
      if (v != null) {
        var k = 0;
        while (k < 4 && v > cuts![k]) k++;
        target = classPaths[k];
      }
      final l = lines[i];
      for (var j = 0; j < l.length; j++) {
        final x = (l[j].dx - minX) * scale + ox;
        final y = (maxY - l[j].dy) * scale + oy;
        if (j == 0) {
          target.moveTo(x, y);
        } else {
          target.lineTo(x, y);
        }
      }
    }
    canvas.drawPath(basePath, base);
    for (var k = 0; k < 5; k++) {
      canvas.drawPath(
          classPaths[k],
          Paint()
            ..color = _previewRamp[k]
            ..strokeWidth = 0.8
            ..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.lines != lines ||
      old.cleaned != cleaned ||
      old.rev != rev ||
      old.nc != nc ||
      old.tiles != tiles;
}
