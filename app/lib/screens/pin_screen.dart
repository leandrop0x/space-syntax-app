// Pin & setup screen (walking skeleton): coordinates + study radius + radii,
// then fetch -> analyse -> results. Map-based pin drop arrives with the
// basemap layer (issue #4); numeric entry keeps the skeleton honest.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:io';
import '../paths.dart';
import 'package:flutter/material.dart';
import '../acquire.dart';
import '../device_budget.dart';
import '../regions.dart';
import '../study_names.dart';
import '../study_store.dart';
import '../tiles.dart';
import 'breakpoints.dart';
import 'nav.dart';
import 'place_search_field.dart';
import 'pin_map.dart';
import 'pipeline_screen.dart';
import '../location.dart';
import '../pipeline.dart';

/// Top-level so the isolate captures nothing but its arguments.
Future<String?> _suggestFromCells(List<String> paths, double lat, double lon) =>
    paths.isEmpty
        ? Future.value(null)
        : Isolate.run(() => suggestStudyName(namedLinesFromCells(paths, lat, lon)));

/// Top-level for the same reason: a closure written inline in a State
/// method's Timer callback shares that method's context, so `Isolate.run`
/// tries to send the State's own Timer field along with it (unsendable) —
/// a real failure, caught by navigation_test.dart's fake-async harness.
Future<PreLoadEstimate> _estimateFromDisk(String docs, double lat, double lon, double fetchR,
        bool isPedestrian, bool includePrivate, bool excludeMotorways) =>
    Isolate.run(() => estimateSegmentsForStudy(
        docs: docs,
        lat: lat,
        lon: lon,
        fetchR: fetchR,
        isPedestrian: isPedestrian,
        includePrivate: includePrivate,
        excludeMotorways: excludeMotorways));

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class PinScreen extends StatefulWidget {
  /// Optional starting values, e.g. from a pin shared by another device.
  final double? initialLat, initialLon;
  final double? initialStudyM;
  final List<double>? initialRadii;
  final bool? initialIncludePrivate;

  /// P33: the vehicular motorway switch, when a study carries one over
  final bool? initialExcludeMotorways;
  /// 'vehicular' (default) or 'pedestrian' — from a shared pin, a moved
  /// study, or "Run as walkable/vehicular network…".
  final String? initialGraphVariant;
  final bool? initialExcludeShadowFootways;
  final bool? initialSplitCurvedRoads;
  /// a name that came with the pin (a shared pin, a study from another
  /// device); otherwise one is suggested from the map
  final String? initialName;
  /// a downloaded region to frame the map on, so the pin is dropped inside
  /// it by eye rather than by typing coordinates (from the Regions page)
  final String? initialRegionId;

  /// The standard radius chips, public because §2's Add radii sheet
  /// (results_screen.dart) offers the same set for a finished study.
  static const allRadii = [400.0, 800.0, 1200.0, 1500.0, 2000.0, 2500.0, 3000.0, 4000.0, 5000.0, 10000.0];

  /// Optional larger study-area radii (metres around the pin), decoupled from
  /// the analysis radii so e.g. a 5 km or 10 km walkable circle can be
  /// analysed using only fast local pedestrian ranges.
  static const studyAreaRadii = [1000.0, 2000.0, 3000.0, 5000.0, 10000.0];

  const PinScreen({
    super.key,
    this.initialLat,
    this.initialLon,
    this.initialStudyM,
    this.initialRadii,
    this.initialIncludePrivate,
    this.initialExcludeMotorways,
    this.initialGraphVariant,
    this.initialExcludeShadowFootways,
    this.initialSplitCurvedRoads,
    this.initialRegionId,
    this.initialName,
  });
  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  final latCtl = TextEditingController(text: '14.4059');
  final lonCtl = TextEditingController(text: '121.0237');
  final _mapKey = GlobalKey<PinMapViewState>();
  bool _locating = false;
  (double, double)? _myLocation;
  /// downloaded regions, outlined on the map and offered as places to drop
  /// the pin; read once — the pin screen does not download regions itself
  late final List<Region> _regions = listRegions(appDocs);
  /// the crosshair, for the one line that updates as the map moves (a
  /// whole-screen setState per drag frame would be needlessly heavy)
  late final _pin = ValueNotifier<(double, double)>((
    double.tryParse(latCtl.text) ?? 14.4059,
    double.tryParse(lonCtl.text) ?? 121.0237,
  ));
  late final tiles = TileProvider(
      esriWorldImagery, Directory('$appDocs/tiles'));

  /// The study's name (P11): suggested from the map's major roads near the
  /// pin while the analyst has not typed one, and theirs once they have.
  final nameCtl = TextEditingController();
  bool _nameTyped = false;
  String? _suggested;
  Timer? _suggestDebounce;
  int _suggestSeq = 0;

  /// Step 4-1: the real segment count from whatever map is already on disk
  /// (device_budget.dart's estimateSegmentsForStudy) — null until the
  /// debounce fires, or when no map covers this pin yet, in which case
  /// `_estimate` below falls back to the density guess. Reading a region's
  /// cells or the cached extract is real file I/O, so this runs off the UI
  /// thread on the same debounce/sequence pattern as `_scheduleSuggestion`,
  /// never from build().
  int? _diskSegments;
  String? _estimateCaveat;
  Timer? _estimateDebounce;
  int _estimateSeq = 0;
  (double, double, double, String, bool, bool)? _lastEstimateKey;

  @override
  void initState() {
    super.initState();
    DeviceBudget.read().then((b) {
      if (mounted) setState(() => _budget = b);
    });
    // adopt a shared pin, if we were opened with one
    if (widget.initialLat != null) latCtl.text = widget.initialLat!.toStringAsFixed(4);
    if (widget.initialLon != null) lonCtl.text = widget.initialLon!.toStringAsFixed(4);
    if (widget.initialStudyM != null && widget.initialStudyM! > 0) {
      customStudyM = widget.initialStudyM;
    }
    if (widget.initialRadii != null && widget.initialRadii!.isNotEmpty) {
      radiiSel
        ..clear()
        ..addAll(widget.initialRadii!.where(PinScreen.allRadii.contains));
    }
    if (widget.initialIncludePrivate != null) {
      includePrivate = widget.initialIncludePrivate!;
    }
    if (widget.initialExcludeMotorways != null) {
      excludeMotorways = widget.initialExcludeMotorways!;
    }
    if (widget.initialGraphVariant != null) {
      graphVariant = widget.initialGraphVariant!;
    }
    if (widget.initialExcludeShadowFootways != null) {
      excludeShadowFootways = widget.initialExcludeShadowFootways!;
    }
    if (widget.initialSplitCurvedRoads != null) {
      splitCurvedRoads = widget.initialSplitCurvedRoads!;
    }
    final given = widget.initialName?.trim() ?? '';
    if (given.isNotEmpty) {
      nameCtl.text = given;
      _nameTyped = true;
    } else {
      _scheduleSuggestion();
    }
    // opened from a region: frame the map on it once the map has a size
    if (widget.initialRegionId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _frameRegion(widget.initialRegionId!));
    }
    // Test hook (audit L5): a flag file in the app container starts the
    // analysis as soon as this screen opens — how headless simulator runs
    // drive the app, since simctl environment variables do not reach a GUI
    // launch. Nothing creates this file but a test.
    if (File('$appDocs/ss_autorun').existsSync()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _estimateDebounce?.cancel();
    latCtl.dispose();
    lonCtl.dispose();
    nameCtl.dispose();
    _pin.dispose();
    tiles.dispose();
    super.dispose();
  }

  /// Cheap key comparison, called once per build; only schedules the real
  /// (file-I/O) refresh when the pin, variant or private setting actually
  /// changed since the last one — so this is safe to call unconditionally
  /// from build() without re-reading a region's cells every frame.
  void _maybeScheduleEstimateRefresh() {
    final key = (
      _pin.value.$1,
      _pin.value.$2,
      fetchR,
      graphVariant,
      includePrivate,
      excludeMotorways,
    );
    if (key == _lastEstimateKey) return;
    _lastEstimateKey = key;
    _scheduleEstimateRefresh();
  }

  /// Step 4-1: count kept-way length from the map already on disk, once the
  /// pin settles — same debounce idea as `_scheduleSuggestion`, kept
  /// separate because a stale name suggestion and a stale size estimate
  /// fail differently and there is no reason to couple their timers.
  void _scheduleEstimateRefresh() {
    _estimateDebounce?.cancel();
    _estimateDebounce = Timer(const Duration(milliseconds: 450), () async {
      final (lat, lon) = _pin.value;
      final fr = fetchR;
      final ped = isPedestrian;
      final priv = includePrivate;
      final noMotorways = excludeMotorways && !ped;
      final seq = ++_estimateSeq;
      final est = await _estimateFromDisk(appDocs, lat, lon, fr, ped, priv, noMotorways);
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _diskSegments = est.fromMap ? est.segments : null;
        _estimateCaveat = est.caveat;
      });
    });
  }

  /// Re-suggest a name once the pin settles. Only local data is read: the
  /// cells of a downloaded region around the pin. Elsewhere the name comes
  /// from the map itself once Load has read it, in the pipeline.
  void _scheduleSuggestion() {
    if (_nameTyped) return;
    _suggestDebounce?.cancel();
    _suggestDebounce = Timer(const Duration(milliseconds: 450), () async {
      final (lat, lon) = _pin.value;
      final seq = ++_suggestSeq;
      Region? region;
      for (final r in _regions) {
        if (r.complete && r.contains(lat, lon)) {
          region = r;
          break;
        }
      }
      String? name;
      if (region != null) {
        final roads = await _suggestFromCells(
            regionCellPaths(appDocs, region, lat, lon, 600), lat, lon);
        name = composeStudyName(region.name, roads);
      }
      if (!mounted || seq != _suggestSeq || _nameTyped) return;
      setState(() {
        _suggested = name;
        nameCtl.text = name ?? '';
      });
    });
  }
  final Set<double> radiiSel = {400.0, 800.0, 1200.0, 1500.0, 2000.0};
  /// The radii this run uses. P26: a walkable run is capped at 2 km (and
  /// runs without Rn, StudyParams' default for it); the larger selections
  /// stay remembered, so switching back to vehicular restores them.
  List<double> get radii => PinScreen.allRadii
      .where((r) => radiiSel.contains(r) && (!isPedestrian || r <= walkableMaxRadiusM))
      .toList();
  double get rmax => radii.isEmpty ? 0 : radii.reduce((a, b) => a > b ? a : b);
  double? customStudyM;
  double? get _effectiveCustomStudyM =>
      customStudyM != null && customStudyM! > rmax ? customStudyM : null;
  // Practice rule (spec S1): by default studyM = Rmax and map = 2 x Rmax;
  // when a larger study area is explicitly chosen, map = max(2 x Rmax, studyM + Rmax).
  double get studyM => _effectiveCustomStudyM ?? rmax;
  double get fetchR => radii.isEmpty ? 0 : fetchRadiusFor(rmax, studyM);
  bool includePrivate = true;

  /// P33: off by default; vehicular only
  bool excludeMotorways = false;
  /// 'vehicular' (today's network, the default) or 'pedestrian' (everything
  /// walkable — squares, footways, paths, twinned carriageways kept).
  String graphVariant = 'vehicular';
  bool get isPedestrian => graphVariant == 'pedestrian';
  bool excludeShadowFootways = true;
  /// Off by default (continuous polylines between junctions, matching build 46);
  /// when on, simplifies GPS jitter and splits remaining bends (3 m / 1.5 m).
  bool splitCurvedRoads = false;
  // v1.4b Research Options (all OFF by default — byte-identical baseline!)
  bool _researchOptionsOpen = false;
  String weightMode = 'none'; // 'none' | 'length' | 'transit' | 'custom_pins'
  final List<Map<String, dynamic>> anchorPins = [];
  bool slopeEnabled = false;
  double slopeStrength = 1.0;
  bool running = false;
  String status = '';
  DeviceBudget? _budget;

  /// Step 4-1: the real count when a map is already on disk (_diskSegments,
  /// filled in by the debounce above); otherwise the same density guess as
  /// before, tripled for a walkable study — squares, footways and paths
  /// roughly triple the vehicular figure across the run matrix's four
  /// cities (device_budget.dart's estimateSegmentsForStudy has the figures).
  int get _segmentsEstimate {
    final disk = _diskSegments;
    final base = disk ??
        (isPedestrian
            ? estimateSegmentsForRadius(fetchR) * 3
            : estimateSegmentsForRadius(fetchR));
    return splitCurvedRoads ? (base * 1.35).round() : base;
  }

  SizeEstimate? get _estimate {
    if (radii.isEmpty) return null;
    return assessStudy(
      segments: _segmentsEstimate,
      radii: radii.length + (isPedestrian ? 0 : 1),
      budget: _budget ??
          const DeviceBudget(
              availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false),
      includeRn: !isPedestrian,
      rmaxM: rmax,
    );
  }

  /// (radii per pass, worker cap) for this study on this device — the two
  /// levers that decide whether a big run fits (P5 items 2 and 3).
  (int, int) get _plan {
    final b = _budget ??
        const DeviceBudget(
            availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false);
    final segs = _segmentsEstimate;
    final per = radiiPerPassFor(segs, radii.length + (isPedestrian ? 0 : 1), b);
    return (per, workerCapFor(segs, per, b));
  }

  List<Map<String, double>> _loadGates() {
    final f = File('$appDocs/gates.json');
    if (!f.existsSync()) return [];
    try {
      return (jsonDecode(f.readAsStringSync()) as List)
          .map((g) => {
                'lat': (g['lat'] as num).toDouble(),
                'lon': (g['lon'] as num).toDouble()
              })
          .toList();
    } catch (_) {
      return [];
    }
  }

  void _saveGates(List<Map<String, double>> gates) {
    File('$appDocs/gates.json')
        .writeAsStringSync(jsonEncode(gates));
  }


  /// Words for a radius set, for the "this discards it" warning.
  static String _radiiWords(List<double> rs) => rs
      .map((r) => r >= 1000
          ? '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)} km'
          : '${r.round()} m')
      .join(', ');

  /// An interrupted study already lives at this pin (P9). With the same
  /// settings, Run simply continues it — no new fetch, which could hand the
  /// engine a different map than the checkpoint was computed on. With
  /// different settings the checkpoint would be discarded, so say so first.
  /// Returns true when the caller should go ahead with a fresh run.
  Future<bool> _checkInterrupted(double lat, double lon) async {
    // Step 3: scoped by variant too — a vehicular study interrupted at this
    // pin must not be offered (or discarded!) when setting up a walkable
    // one at the SAME pin; the two coexist as separate studies.
    final e = readStudy('$appDocs/studies/${studyIdOf(lat, lon, graphVariant)}');
    if (e == null || e.status != StudyStatus.interrupted) return true;
    final c = e.checkpoint;
    if (c == null || !c.usable) return true; // nothing worth keeping
    final same = e.studyM == studyM &&
        e.includePrivate == includePrivate &&
        (e.excludeMotorways == (excludeMotorways && !isPedestrian)) &&
        e.splitCurvedRoads == splitCurvedRoads &&
        e.radii.length == radii.length &&
        List.generate(radii.length, (i) => e.radii[i] == radii[i]).every((b) => b);
    if (!mounted) return false;
    if (same) {
      await continueStudy(context, e);
      return false;
    }
    final changes = <String>[
      if (e.studyM != studyM)
        'study area ${areaWords(e.studyM)} -> ${areaWords(studyM)}',
      if (!(e.radii.length == radii.length &&
          List.generate(radii.length, (i) => e.radii[i] == radii[i]).every((b) => b)))
        'radii ${_radiiWords(e.radii)} -> ${_radiiWords(radii)}',
      if (e.includePrivate != includePrivate)
        includePrivate ? 'private roads now included' : 'private roads now left out',
      if (e.excludeMotorways != (excludeMotorways && !isPedestrian))
        excludeMotorways ? 'motorways now left out' : 'motorways now included',
      if (e.splitCurvedRoads != splitCurvedRoads)
        splitCurvedRoads
            ? 'curved roads now split at bends'
            : 'curved roads now kept continuous',
    ];
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: Text('"${e.title}" has a saved analysis',
            style: const TextStyle(color: _text, fontSize: 17)),
        content: Text(
            'It is ${c.percent} done (saved ${savedWhen(c.saved, DateTime.now())}). '
            'Running with these settings discards it: ${changes.join('; ')}.',
            style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.45)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: const Text('Discard it and run these',
                  style: TextStyle(color: Color(0xFFE8A28A)))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'continue'),
              child: const Text('Continue the saved one',
                  style: TextStyle(color: _text))),
        ],
      ),
    );
    if (choice == 'continue' && mounted) {
      await continueStudy(context, e);
      return false;
    }
    if (choice != 'discard') return false;
    for (final f in [checkpointFile, ownExtractFile, ownExtractMetaFile]) {
      try {
        final file = File('${e.dir}/$f');
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
    return true;
  }

  /// Buffer sampling rate chosen for this run: 1.0 unless the analyst took
  /// the sampled-choice offer on a long study.
  double _choiceSample = 1.0;

  Future<void> _run() async {
    final lat = double.tryParse(latCtl.text), lon = double.tryParse(lonCtl.text);
    if (lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 85 ||
        lon.abs() > 180 ||
        radii.isEmpty) {
      return;
    }
    // one engine per app: a study that is running must finish or be stopped
    final live = StudyRun.active;
    if (live != null && live.busy) {
      await showRunningElsewhere(context, live);
      return;
    }
    if (!await _checkInterrupted(lat, lon)) return;
    if (!mounted) return;
    // Device guardrail: refuse a study this device cannot hold, and say what
    // to change. Confirm (do not block) a merely large one.
    final est = _estimate;
    if (est != null && est.verdict != Verdict.ok) {
      final proceed = await showDialog<Object>(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF161B22),
              title: Text(est.headline,
                  style: const TextStyle(color: Color(0xFFEDF1F6), fontSize: 17)),
              content: Text(est.detail,
                  style: const TextStyle(color: Color(0xFF9AA5B2), fontSize: 13.5, height: 1.45)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Change settings',
                        style: TextStyle(color: Color(0xFFEDF1F6)))),
                // The trade, offered only when the run is long enough to be
                // worth it. About 2.8x, not more: the study area is a quarter
                // of the fetched map and every one of its segments must run
                // as an origin for its own node count and total depth.
                if (est.minutes >= 120)
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, 'sample'),
                      child: Text(
                          'Sample choice (~${(est.minutes / 2.8 / 60).round()} h)',
                          style: const TextStyle(color: Color(0xFFE8A28A)))),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(
                        est.verdict == Verdict.tooBig
                            ? 'Run anyway'
                            : 'Run',
                        style: const TextStyle(color: Color(0xFF8B95A3)))),
              ],
            ),
          ) ??
          false;
      if (proceed == false) return;
      _choiceSample = proceed == 'sample' ? 0.15 : 1.0;
    }
    setState(() {
      running = true;
      status = 'Preparing…';
    });
    try {
      final rmax = radii.reduce(math.max);
      // Practice rule (spec S1): map extent = 2 x largest finite radius,
      // and never less than study area + Rmax of hinterland.
      final extract = await acquireExtract(
        docs: appDocs,
        lat: lat,
        lon: lon,
        fetchR: fetchRadiusFor(rmax, studyM),
        onStatus: (s) {
          if (mounted) setState(() => status = s);
        },
      );
      final gates = _loadGates();
      final autoRun = File('$appDocs/ss_autorun').existsSync();
      final run = await StudyRun.claim(
        StudyParams(
          lat: lat,
          lon: lon,
          studyM: studyM,
          customStudyM: _effectiveCustomStudyM != null,
          radii: radii,
          includePrivate: includePrivate,
          excludeMotorways: excludeMotorways && !isPedestrian,
          docs: appDocs,
          graphVariant: graphVariant,
          excludeShadowFootways: excludeShadowFootways,
          splitCurvedRoads: splitCurvedRoads,
          weightMode: weightMode,
          anchorPins: List<Map<String, dynamic>>.of(anchorPins),
          slopeEnabled: slopeEnabled,
          slopeStrength: slopeStrength,
          name: nameCtl.text.trim(),
          // split the radii into passes when a single pass would not fit
          // this device (0 = no split needed)
          radiiPerPass: _plan.$1,
          maxThreads: _plan.$2,
          choiceSample: _choiceSample,
        ),
        extractPath: extract,
        gates: gates,
        onGatesSaved: _saveGates,
      );
      if (!mounted) return;
      if (run == null) {
        final other = StudyRun.active;
        if (other != null) await showRunningElsewhere(context, other);
        return;
      }
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PipelineScreen(run: run, autoRun: autoRun)));
    } catch (e) {
      // ignore: avoid_print
      print('foreground: run failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted) {
        setState(() {
          running = false;
          status = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _maybeScheduleEstimateRefresh();
    return WindowTitle(
      title: 'New study',
      child: LayoutBuilder(builder: (context, c) {
        final wide = isWide(c);
        return Scaffold(
          backgroundColor: _bg,
          body: SafeArea(
            child: wide ? _buildWide() : _buildCompact(),
          ),
        );
      }),
    );
  }

  Widget _buildCompact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ..._header(),
                        _search(),
                        const SizedBox(height: 10),
                        SizedBox(height: 190, child: _mapView()),
                        const SizedBox(height: 12),
                        ..._controls(),
                      ]),
                ),
              ),
              _runFooter(compact: true),
            ],
          ),
        ),
      );

  /// iPad / landscape: controls rail on the left with pinned footer, map on the right.
  Widget _buildWide() => Row(children: [
        SizedBox(
          width: sidePanelWidth,
          child: Container(
            decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: _border))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ..._header(),
                          _search(),
                          const SizedBox(height: 14),
                          ..._controls(),
                        ]),
                  ),
                ),
                _runFooter(compact: false),
              ],
            ),
          ),
        ),
        Expanded(child: _mapView(rounded: false)),
      ]);

  List<Widget> _header() => const [
        Row(children: [
          BackHome(),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ANALYSIS ORIGIN',
                    style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 1.5,
                        fontFamily: 'IBMPlexMono',
                        color: Color(0xFF6E7987))),
                SizedBox(height: 2),
                Text('Drop a pin',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        color: _text)),
              ],
            ),
          ),
        ]),
        SizedBox(height: 12),
      ];

  /// P24: find a street, square or place and put the crosshair on it.
  Widget _search() => PlaceSearchField(
        near: () => (lat: _pin.value.$1, lon: _pin.value.$2),
        onPick: (lat, lon, _) {
          latCtl.text = lat.toStringAsFixed(5);
          lonCtl.text = lon.toStringAsFixed(5);
          _mapKey.currentState?.moveTo(lat, lon);
        },
      );

  /// Typed coordinates move the map. Without this the binding is one-way
  /// (map -> fields) and entering a far-away place leaves the satellite view
  /// glued to wherever the map last was — which reads as a fetch failure.
  void _applyTypedCoords() {
    final lat = double.tryParse(latCtl.text.trim());
    final lon = double.tryParse(lonCtl.text.trim());
    if (lat == null || lon == null || lat.abs() > 85 || lon.abs() > 180) return;
    _mapKey.currentState?.moveTo(lat, lon);
  }

  /// Centre the map and the coordinate fields on where the device is now.
  Future<void> _locate() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final (lat, lon) = await currentLatLon();
      latCtl.text = lat.toStringAsFixed(5);
      lonCtl.text = lon.toStringAsFixed(5);
      if (mounted) setState(() => _myLocation = (lat, lon));
      _mapKey.currentState?.moveTo(lat, lon);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Frame the map on a downloaded region and put the crosshair at its
  /// centre; the map reports the move, so the coordinate fields follow.
  void _frameRegion(String id) {
    for (final r in _regions) {
      if (r.id == id) {
        _mapKey.currentState?.fitBounds(r.south, r.west, r.north, r.east);
        return;
      }
    }
  }

  /// The one line that answers "will this pin's map load offline?", kept
  /// live as the crosshair moves. Full cover means the whole 2 x Rmax map
  /// comes from downloaded cells; a map that only partly overlaps a region
  /// now uses those cells and fetches just the gap (P19), not the whole
  /// map again; outside every region, the map comes from pre-built cells
  /// (Philippines) or OpenStreetMap.
  Widget _regionStatus() => ValueListenableBuilder<(double, double)>(
        valueListenable: _pin,
        builder: (_, pin, _) {
          if (_regions.isEmpty) return const SizedBox.shrink();
          final (lat, lon) = pin;
          final full = regionFor(appDocs, lat, lon, fetchR);
          String text;
          Color color;
          if (full != null) {
            text = 'Inside "${full.name}" - the map loads offline from it';
            color = const Color(0xFF7BE38B);
          } else {
            final (used, missing) = regionCellCoverage(appDocs, lat, lon, fetchR);
            if (used > 0) {
              text = 'Uses $used downloaded cells and fetches $missing more '
                  'from the network';
              color = const Color(0xFFE8A28A);
            } else {
              text = 'Not in a downloaded region - map from pre-built cells or OpenStreetMap';
              color = _dim;
            }
          }
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              Icon(Icons.public, size: 13, color: color),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(text,
                      maxLines: 2,
                      style: TextStyle(fontSize: 11.5, color: color, height: 1.3))),
            ]),
          );
        },
      );

  /// Step 3, item 3: a walkable study over a region downloaded before
  /// squares existed would silently miss every plaza in it (S3) — say so
  /// plainly rather than let San Marco vanish without a word. Only ever
  /// shown for a pin fully inside a COMPLETE region; a pin outside every
  /// region, or only partly covered, already gets its own map-source line
  /// from `_regionStatus` and squares are not this warning's concern there.
  Widget _squaresWarning() => ValueListenableBuilder<(double, double)>(
        valueListenable: _pin,
        builder: (_, pin, _) {
          if (!isPedestrian) return const SizedBox.shrink();
          final (lat, lon) = pin;
          Region? full;
          for (final r in _regions) {
            if (r.complete && r.contains(lat, lon)) {
              full = r;
              break;
            }
          }
          if (full == null || full.squares == 1) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFE8A28A)),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(
                      'This region was downloaded before squares were included - '
                      'update it on the Regions page for plazas to appear as through spaces.',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFFE8A28A), height: 1.3))),
            ]),
          );
        },
      );

  /// Chips for the downloaded regions: tap one and the map frames it with
  /// the pin at its centre — no coordinates involved.
  List<Widget> _regionChips() {
    if (_regions.isEmpty) return const [];
    return [
      const Text('Drop the pin in a downloaded region',
          style: TextStyle(fontSize: 13, color: _dim)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final r in _regions)
          Tooltip(
            message: r.complete
                ? '${r.widthKm.round()} x ${r.heightKm.round()} km, OSM ${r.timestamp.split("T").first}'
                : 'incomplete - finish it on the Regions page to use it offline',
            child: _chip(r.complete ? r.name : '${r.name} (incomplete)', false,
                () => _frameRegion(r.id)),
          ),
      ]),
      const SizedBox(height: 14),
    ];
  }

  Widget _zoomButton(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xE6161B22),
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(icon, size: 18, color: const Color(0xFFB8C2CE)),
          ),
        ),
      );

  Widget _mapView({bool rounded = true}) {
    final map = PinMapView(
      key: _mapKey,
      initialLat: double.tryParse(latCtl.text) ?? 14.4059,
      initialLon: double.tryParse(lonCtl.text) ?? 121.0237,
      tiles: tiles,
      regions: _regions,
      myLocation: _myLocation,
      rounded: rounded,
      onMoved: (lat, lon) {
        latCtl.text = lat.toStringAsFixed(5);
        lonCtl.text = lon.toStringAsFixed(5);
        _pin.value = (lat, lon);
        _scheduleSuggestion();
      },
    );
    return Stack(children: [
      Positioned.fill(child: map),
      Positioned(
        right: 10,
        top: 10,
        child: Column(children: [
          _zoomButton(Icons.add, 'Zoom in', () => _mapKey.currentState?.zoomBy(1.6)),
          const SizedBox(height: 6),
          _zoomButton(Icons.remove, 'Zoom out', () => _mapKey.currentState?.zoomBy(1 / 1.6)),
        ]),
      ),
      Positioned(
        right: 10,
        bottom: 10,
        child: _locateButton(),
      ),
    ]);
  }

  Widget _locateButton() => Tooltip(
        message: 'Centre map on your location',
        child: InkWell(
          key: const ValueKey('pin-my-location'),
          onTap: _locating ? null : _locate,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xE6161B22),
              border: Border.all(
                  color: _myLocation != null ? const Color(0xFF3FB3C6) : _border),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _locating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: _dim),
                    )
                  : Icon(
                      Icons.my_location,
                      size: 16,
                      color: _myLocation != null
                          ? const Color(0xFF3FB3C6)
                          : const Color(0xFFB8C2CE),
                    ),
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
      );

  List<Widget> _controls() => [
        ..._regionChips(),
        _nameField(),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _field('Latitude', latCtl)),
          const SizedBox(width: 12),
          Expanded(child: _field('Longitude', lonCtl)),
        ]),
        const SizedBox(height: 4),
        const Text('Drag the map to place the pin - the fields follow. West and south are negative (Chicago: 41.88, -87.63)',
            style: TextStyle(fontSize: 11, color: Color(0xFF6E7987))),
        _regionStatus(),
        const SizedBox(height: 14),
        const Text('Network', style: TextStyle(fontSize: 13, color: _dim)),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(children: [
            Expanded(
              child: _segmentTab(
                'Streets for vehicles',
                graphVariant == 'vehicular',
                () => setState(() => graphVariant = 'vehicular'),
              ),
            ),
            Expanded(
              child: _segmentTab(
                'Everything walkable',
                graphVariant == 'pedestrian',
                () => setState(() => graphVariant = 'pedestrian'),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(
            isPedestrian
                ? 'Squares, footways, paths and steps are kept as walking space; both carriageways of a divided road are kept.'
                : 'Road network only — footways, paths and squares are left out.',
            style: const TextStyle(fontSize: 12, color: _dim, height: 1.35)),
        _squaresWarning(),
        const SizedBox(height: 14),
        const Text('Ranges of analysis (metric radii)',
            style: TextStyle(fontSize: 13, color: _dim)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in PinScreen.allRadii)
            if (!isPedestrian || r <= walkableMaxRadiusM)
            _chip(
                r >= 1000
                    ? '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)}km'
                    : '${r.toInt()}m',
                radiiSel.contains(r),
                () => setState(() =>
                    radiiSel.contains(r) ? radiiSel.remove(r) : radiiSel.add(r))),
        ]),
        if (isPedestrian) ...[
          const SizedBox(height: 6),
          const Text(
              key: ValueKey('walkable-cap-note'),
              'Walkable networks use radii up to 2 km, without Rn - which is what '
              'lets a walkable analysis cover a whole region.',
              style: TextStyle(fontSize: 11.5, color: _dim, height: 1.3)),
        ],
        const SizedBox(height: 14),
        ..._studyAreaControls(),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              _switchRow(
                label: 'Include gated / private roads',
                value: includePrivate,
                onChanged: (v) => setState(() => includePrivate = v),
              ),
              if (!isPedestrian) ...[
                const Divider(height: 1, color: _border),
                _switchRow(
                  label: motorwaySwitchWords,
                  labelKey: const ValueKey('pin-exclude-motorways-label'),
                  switchKey: const ValueKey('pin-exclude-motorways'),
                  tooltip:
                      'Excludes motorway and motorway_link, plus ways tagged motorroad, expressway or toll. Plain trunk roads stay.',
                  value: excludeMotorways,
                  onChanged: (v) => setState(() => excludeMotorways = v),
                ),
              ],
              if (isPedestrian) ...[
                const Divider(height: 1, color: _border),
                _switchRow(
                  label: 'Treat footways that shadow a street as its sidewalk',
                  tooltip:
                      'An untagged footway running close beside a kept street for most of its length is merged as that street\'s sidewalk.',
                  value: excludeShadowFootways,
                  onChanged: (v) => setState(() => excludeShadowFootways = v),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text('Curved streets',
            style: TextStyle(fontSize: 13, color: _dim)),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(
              color: splitCurvedRoads
                  ? const Color(0xFF3FB3C6).withValues(alpha: 0.65)
                  : _border,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: InkWell(
            onTap: () => setState(() => splitCurvedRoads = !splitCurvedRoads),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          splitCurvedRoadsWords,
                          key: const ValueKey('pin-split-curves-label'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: _text,
                            height: 1.25,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        key: const ValueKey('pin-split-curves-state'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: splitCurvedRoads
                              ? const Color(0xFF3FB3C6).withValues(alpha: 0.16)
                              : const Color(0xFF232A33),
                          border: Border.all(
                            color: splitCurvedRoads
                                ? const Color(0xFF3FB3C6).withValues(alpha: 0.7)
                                : const Color(0xFF3A4552),
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          splitCurvedRoads ? 'ON' : 'OFF',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            fontFamily: 'IBMPlexMono',
                            color: splitCurvedRoads
                                ? const Color(0xFF3FB3C6)
                                : _dim,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Switch(
                        key: const ValueKey('pin-split-curves'),
                        value: splitCurvedRoads,
                        onChanged: (v) => setState(() => splitCurvedRoads = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    splitCurvedRoadsSubtext,
                    style: TextStyle(fontSize: 11.5, color: _dim, height: 1.3),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    splitCurvedRoads
                        ? 'Current: ON — bends split into straight segments (${isPedestrian ? "1.5" : "3"} m)'
                        : 'Current: OFF — curved roads stay continuous polylines between junctions (default)',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: splitCurvedRoads
                          ? const Color(0xFF3FB3C6)
                          : const Color(0xFFB8C2CE),
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // v1.4b: Optional Research Options (Weighting & 3D Slope), collapsed & OFF by default.
        Container(
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(
              color: (weightMode != 'none' || slopeEnabled)
                  ? const Color(0xFF3FB3C6).withValues(alpha: 0.65)
                  : _border,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                key: const ValueKey('pin-research-options-toggle'),
                onTap: () => setState(
                    () => _researchOptionsOpen = !_researchOptionsOpen),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(
                    children: [
                      const Icon(Icons.science_outlined,
                          size: 16, color: Color(0xFF3FB3C6)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Research options (weighting & 3D slope)',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: _text,
                          ),
                        ),
                      ),
                      Text(
                        (weightMode == 'none' && !slopeEnabled)
                            ? 'OFF'
                            : 'ACTIVE',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'IBMPlexMono',
                          color: (weightMode == 'none' && !slopeEnabled)
                              ? _dim
                              : const Color(0xFF3FB3C6),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _researchOptionsOpen
                            ? Icons.expand_less
                            : Icons.expand_more,
                        size: 18,
                        color: _dim,
                      ),
                    ],
                  ),
                ),
              ),
              if (_researchOptionsOpen) ...[
                const Divider(height: 1, color: _border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Origin / destination weighting (Brandes 2001)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final opt in const [
                            ('none', 'None (Default)'),
                            ('length', 'Segment Length'),
                            ('transit', 'Transit Hubs'),
                            ('custom_pins', 'Custom Pins'),
                          ])
                            ChoiceChip(
                              key: ValueKey('pin-weight-${opt.$1}'),
                              label: Text(opt.$2,
                                  style: const TextStyle(fontSize: 11.5)),
                              selected: weightMode == opt.$1,
                              onSelected: (_) =>
                                  setState(() => weightMode = opt.$1),
                            ),
                        ],
                      ),
                      if (weightMode == 'custom_pins') ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${anchorPins.length} attraction pin(s) placed',
                                style: const TextStyle(
                                    fontSize: 11.5, color: _dim),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                final pLat = double.tryParse(latCtl.text) ?? 0.0;
                                final pLon = double.tryParse(lonCtl.text) ?? 0.0;
                                setState(() {
                                  anchorPins.add({
                                    'lat': pLat,
                                    'lon': pLon,
                                    'weight': 5.0,
                                    'name': 'Anchor ${anchorPins.length + 1}',
                                  });
                                });
                              },
                              icon: const Icon(Icons.add_location_alt,
                                  size: 15, color: Color(0xFF3FB3C6)),
                              label: const Text('+ Add at pin (5×)',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF3FB3C6))),
                            ),
                          ],
                        ),
                        if (anchorPins.isNotEmpty)
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (var i = 0; i < anchorPins.length; i++)
                                Chip(
                                  label: Text(
                                    '${anchorPins[i]['name']} (${(anchorPins[i]['weight'] as num).toStringAsFixed(0)}×)',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onDeleted: () =>
                                      setState(() => anchorPins.removeAt(i)),
                                ),
                            ],
                          ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '3D slope impedance (Tobler 1993)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: _text,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Asymmetric uphill/downhill effort from free AWS Mapzen Terrarium DEM tiles (cached offline)',
                                  style: TextStyle(
                                      fontSize: 11, color: _dim, height: 1.3),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            key: const ValueKey('pin-slope-toggle'),
                            value: slopeEnabled,
                            onChanged: (v) => setState(() => slopeEnabled = v),
                          ),
                        ],
                      ),
                      if (slopeEnabled) ...[
                        Row(
                          children: [
                            const Text('Slope strength',
                                style: TextStyle(fontSize: 11.5, color: _dim)),
                            Expanded(
                              child: Slider(
                                value: slopeStrength,
                                min: 0.25,
                                max: 2.5,
                                divisions: 9,
                                activeColor: const Color(0xFF3FB3C6),
                                onChanged: (v) =>
                                    setState(() => slopeStrength = v),
                              ),
                            ),
                            Text(
                              '${slopeStrength.toStringAsFixed(2)}×',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'IBMPlexMono',
                                color: _text,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (radii.isEmpty)
          const Text('Select at least one range',
              style: TextStyle(fontSize: 12.5, color: Color(0xFFE8A28A)))
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _metaPill('Map: ${areaWords(fetchR)}'),
              _metaPill('Valid: ≤ ${areaWords(studyM)} (${areaWords(studyM * 2)} across)'),
              if (!isPedestrian) _metaPill('Includes Rn'),
              _metaPill(splitCurvedRoads ? 'Split curves' : 'Continuous curves'),
              if (weightMode != 'none') _metaPill('Weighted: $weightMode'),
              if (slopeEnabled)
                _metaPill('3D Slope (${slopeStrength.toStringAsFixed(1)}×)'),
            ],
          ),
        const SizedBox(height: 8),
      ];

  List<Widget> _studyAreaControls() {
    final opts = <double>{
      ...PinScreen.studyAreaRadii,
      ?customStudyM,
    }.where((s) => s > rmax).toList()
      ..sort();
    return [
      const Text('Study area (radius around pin)',
          style: TextStyle(fontSize: 13, color: _dim)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _chip(
          radii.isEmpty ? 'Auto' : 'Auto (${areaWords(rmax)})',
          _effectiveCustomStudyM == null,
          () => setState(() => customStudyM = null),
          key: const ValueKey('study-area-auto'),
        ),
        for (final s in opts)
          _chip(
            areaWords(s),
            _effectiveCustomStudyM == s,
            () => setState(() =>
                customStudyM = _effectiveCustomStudyM == s ? null : s),
            key: ValueKey('study-area-${s.round()}'),
          ),
      ]),
      if (_effectiveCustomStudyM != null) ...[
        const SizedBox(height: 6),
        Text(
          key: const ValueKey('custom-study-area-note'),
          'Covers ${areaWords(studyM)} around the pin (${areaWords(studyM * 2)} across) '
          'using only the ranges above · fetches ${areaWords(fetchR)} radius with edge buffer.',
          style: const TextStyle(fontSize: 11.5, color: _dim, height: 1.3),
        ),
      ],
    ];
  }

  Widget _segmentTab(String label, bool sel, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(19),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: sel ? _text : Colors.transparent,
            borderRadius: BorderRadius.circular(19),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                color: sel ? _bg : const Color(0xFFB8C2CE),
              ),
            ),
          ),
        ),
      );

  Widget _switchRow({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    String? subtitle,
    Key? labelKey,
    Key? switchKey,
    String? tooltip,
  }) =>
      InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(label,
                          key: labelKey,
                          style: const TextStyle(
                              fontSize: 13.5, color: _text, height: 1.25)),
                    ),
                    if (tooltip != null)
                      Tooltip(
                        message: tooltip,
                        child: const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(Icons.info_outline, size: 15, color: _dim),
                        ),
                      ),
                  ]),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        subtitle,
                        style: const TextStyle(
                            fontSize: 11.5, color: _dim, height: 1.3),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              key: switchKey,
              value: value,
              onChanged: onChanged,
            ),
          ]),
        ),
      );

  Widget _metaPill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 11.5,
                color: _dim,
                fontFeatures: [FontFeature.tabularFigures()])),
      );

  Widget _runFooter({required bool compact}) {
    final e = _estimate;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 10, 20, compact ? 14 : 16),
      decoration: const BoxDecoration(
        color: _bg,
        border: Border(top: BorderSide(color: _border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (e != null) ...[
            Builder(builder: (_) {
              final (bg, fg) = switch (e.verdict) {
                Verdict.ok => (const Color(0x143FB566), const Color(0xFF7BE38B)),
                Verdict.tight =>
                  (const Color(0x1AE8A28A), const Color(0xFFE8A28A)),
                Verdict.tooBig =>
                  (const Color(0x1AE23B2B), const Color(0xFFE23B2B)),
              };
              final tip = [
                e.detail,
                ?_estimateCaveat,
              ].join('\n\n');
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: bg,
                  border: Border.all(color: fg.withValues(alpha: 0.65)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  Icon(
                      e.verdict == Verdict.ok
                          ? Icons.check_circle_outline
                          : e.verdict == Verdict.tight
                              ? Icons.schedule
                              : Icons.block,
                      size: 15,
                      color: fg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${e.headline} · ~${(e.segments / 1000).toStringAsFixed(e.segments >= 10000 ? 0 : 1)}k streets · ~${(e.peakBytes / 1e6).round()} MB RAM',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          color: _text,
                          height: 1.3,
                          fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ),
                  Tooltip(
                    message: tip,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.info_outline, size: 15, color: _dim),
                    ),
                  ),
                ]),
              );
            }),
          ],
          if (running) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Color(0xFF3FB3C6))),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: _dim))),
              ]),
            ),
          ],
          SizedBox(
            height: 50,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _text,
                foregroundColor: _bg,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25)),
              ),
              onPressed: running || radii.isEmpty ? null : _run,
              child: const Text('Run analysis',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  /// What the study is called, before anything is computed (P11).
  Widget _nameField() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Study name', style: TextStyle(fontSize: 12, color: _dim)),
          const SizedBox(height: 6),
          TextField(
            controller: nameCtl,
            style: const TextStyle(color: _text, fontSize: 15),
            onChanged: (v) {
              // the analyst's own name is never overwritten by a suggestion
              _nameTyped = v.trim().isNotEmpty && v != _suggested;
              if (v.trim().isEmpty) _scheduleSuggestion();
            },
            decoration: InputDecoration(
              filled: true,
              fillColor: _surface,
              hintText: 'Auto-named from nearby major roads',
              hintStyle: const TextStyle(color: Color(0xFF6E7987), fontSize: 13),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _dim)),
            ),
          ),
          if (!_nameTyped && _suggested != null)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Suggested from the roads near the pin - edit freely',
                  style: TextStyle(fontSize: 11, color: Color(0xFF6E7987))),
            ),
        ],
      );

  Widget _field(String label, TextEditingController ctl) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: _dim)),
          const SizedBox(height: 6),
          TextField(
            controller: ctl,
            style: const TextStyle(fontFamily: 'IBMPlexMono', color: _text, fontSize: 15),
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            onSubmitted: (_) => _applyTypedCoords(),
            onTapOutside: (_) {
              _applyTypedCoords();
              FocusManager.instance.primaryFocus?.unfocus();
            },
            decoration: InputDecoration(
              filled: true,
              fillColor: _surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _dim)),
            ),
          ),
        ],
      );

  Widget _chip(String label, bool sel, VoidCallback onTap, {Key? key}) =>
      GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: sel ? _text : const Color(0xFF1B212A),
            border: Border.all(color: sel ? _text : const Color(0xFF2A313B)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                  color: sel ? _bg : const Color(0xFFB8C2CE))),
        ),
      );
}
