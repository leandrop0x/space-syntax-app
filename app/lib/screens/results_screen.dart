// Results map with adaptive layout (mockups 05/06):
//  - compact portrait: full-bleed map, floating controls, bottom detail sheet
//  - wide (>= 700 pt: iPad any orientation, iPhone landscape): docked left
//    sidebar with controls + detail; the map keeps the full remaining canvas.
// Rendering is custom-painted vector at every zoom.

import 'dart:io';

import '../paths.dart';

import 'dart:math' as math;

import '../atlas_data.dart' show noValueClass, noValueHex;
import '../atlas_pdf.dart';
import '../delta_diff.dart';
import '../gate_counts.dart';
import '../user_profile.dart';
import '../atlas_options.dart';
import '../export_share.dart';
import '../qgis_export.dart';
import '../share_anchor.dart';
import '../pipeline.dart'
    show NetEdit, StudyParams, loadEdits, parseStudyFileBg, prepareRouting, saveEdits, studyIdOf;
import '../study_store.dart'
    show exportLabel, fileSafe, isRegionStudyId, readStudyMeta, walkableMaxRadiusM;
import '../frames.dart';
import '../sheet.dart';
import '../study_names.dart' show NamedLine, suggestStudyName;
import '../rerun.dart';
import '../move_pin.dart';
import 'delta_panel.dart';
import 'drawing_import_sheet.dart';
import 'gate_counter_sheet.dart';
import 'pin_screen.dart' show PinScreen;

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/material.dart';

import 'dart:convert';

import 'package:wakelock_plus/wakelock_plus.dart';

import '../engine.dart' as engine;
import '../location.dart';
import '../mercator.dart' as merc;
import '../models.dart';
import '../tiles.dart';
import 'breakpoints.dart';
import 'nav.dart';
import '../nain.dart';
import 'walkable_cap_dialog.dart';
import '../tutorial/cards.dart' show tutorialAnchors;
import '../tutorial/overlay.dart';
import '../tutorial/tutorial.dart';

/// The classic space syntax spectrum, lowest to highest. Seven equal-count
/// classes, matching the printed atlas exactly — a colour has to mean the same
/// thing on screen as it does on the page.
const _ramp = [
  Color(0xFF7E3FA8), // violet - lowest
  Color(0xFF3B3FA8), // indigo
  Color(0xFF1E7FD4), // blue
  Color(0xFF1FA84C), // green
  Color(0xFFE8C020), // yellow
  Color(0xFFF07C1E), // orange
  Color(0xFFE01B24), // red    - highest
];
const _bg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class ResultsScreen extends StatefulWidget {
  final StudyResults results;

  /// the pin's coordinates, shown under the name: they are the
  /// reproducibility key
  final String place;

  /// what the analyst calls this study (P11); null or empty when unnamed
  final String? studyName;
  final List<Map<String, double>> gates;

  /// §2's Re-run… sheet: add radii exactly, drop radii, or recompute
  /// everything. Null when there is nowhere to write the result back to
  /// (e.g. a read-only preview) — the sheet button does not appear then.
  final Future<StudyResults> Function(
    RerunRequest req,
    void Function(int done, int total) onProgress,
  )?
  onReRun;

  /// §2's Move pin: a full re-run over a new map, inheriting this study's
  /// name, radii, settings, gates and edits into a new linked study. Null
  /// hides the sheet entry the same way onReRun does.
  final VoidCallback? onMovePin;

  /// engine session is alive, so least-angle routes can be traced (§8.5)
  final bool canRoute;

  /// Rebuilds the engine session for a study opened from the library, so it
  /// can trace routes too (L5). Routing reads the cleaned segment map and
  /// nothing else — no traversal — so this costs a load and a clean, not
  /// another analysis. Null when there is nothing to rebuild from.
  final Future<void> Function()? onPrepareRoute;

  /// Study radius in metres — draws the broken white circle that marks the
  /// edge of the effective analysis area (Rmax inside the 2xRmax fetch).
  final double? studyM;

  /// The study's own id, when the caller knows it. A region study's id comes
  /// from its region's box, not its centre (P26), so it cannot be rebuilt
  /// from the pin; a pin study's can, and callers that predate this field
  /// still get that.
  final String? studyId;

  /// P29: the guided tutorial, when this screen is its study; null otherwise.
  final TutorialController? tutorial;

  /// P29: what the analyst chose to end the tutorial with.
  final void Function(TutorialExit exit)? onTutorialExit;
  final bool? splitCurvedRoads;

  /// Optional test seam for "Your location" (defaults to GPS [currentLatLon]).
  final Future<(double, double)> Function()? locate;

  const ResultsScreen({
    super.key,
    required this.results,
    required this.place,
    this.studyName,
    this.gates = const [],
    this.onReRun,
    this.onMovePin,
    this.canRoute = false,
    this.onPrepareRoute,
    this.studyM,
    this.studyId,
    this.splitCurvedRoads,
    this.tutorial,
    this.onTutorialExit,
    this.locate,
  });

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen>
    with SingleTickerProviderStateMixin {
  String measure = 'NACH';
  late StudyResults res = widget.results;
  late List<Map<String, double>> gates = List.of(widget.gates);
  late String radius = res.radii.contains('1200') ? '1200' : res.radii.first;
  bool showNames = false;
  bool recomputing = false;
  bool _locating = false;
  Offset? _myLocationLocal;
  double satOpacity = 0.0;
  SegmentResult? selected;
  final _transform = TransformationController();
  late final TileProvider _tiles = TileProvider(
    esriWorldImagery,
    Directory('$appDocs/tiles'),
  );
  Size _mapSize = Size.zero;

  String get key => '${measure}_R$radius';

  /// This study's id: the caller's, or rebuilt from the pin (P26).
  late final String _studyId =
      widget.studyId ?? studyIdOf(res.pinLat, res.pinLon, res.graphVariant);

  // v1.3b: Field gate counts & live empirical R² / Spearman ρ validation
  late List<GateCount> _fieldGates = loadGateCounts('$appDocs/studies/$_studyId');

  // v1.3a: Before/After Delta Comparison ("Test Alternates")
  StudyResults? _compareBaseline;
  String _compareBaselineName = '';
  String _deltaViewMode = 'delta'; // 'delta' | 'before' | 'after'

  DeltaComparison? get _activeDelta {
    final base = _compareBaseline;
    if (base == null) return null;
    final altName = (widget.studyName?.trim().isNotEmpty ?? false)
        ? widget.studyName!.trim()
        : 'Current';
    return computeDeltaComparison(
      base,
      res,
      key,
      baselineName: _compareBaselineName.isEmpty ? 'Baseline' : _compareBaselineName,
      alternateName: altName,
    );
  }

  // v1.3a / v1.4a: Multi-point Street Sketching & Clear Site Parcel
  String? _sketchMode; // null | 'draw_street' | 'clear_polygon'
  final List<Offset> _sketchLocalPts = [];
  final List<NetEdit> _pendingProposalEdits = [];

  /// P26: a region study — walkable, the whole region, no pin to move and no
  /// vehicular sibling.
  bool get isRegion => isRegionStudyId(_studyId);

  /// What the faded streets of a region study are: the band along its edge
  /// as wide as its largest radius, where catchments are cut by the edge.
  double get _regionBandM {
    final finite = [
      for (final r in res.radii)
        if (r != 'n') double.parse(r),
    ];
    return finite.isEmpty ? 0.0 : finite.reduce(math.max);
  }

  String get _regionNote {
    final rmax = _regionBandM;
    return 'Whole region - streets within ${_distance(rmax)} of its edge are '
        'faded: their catchment is cut by the edge';
  }

  /// Phone: the legend's value rows are folded away until asked for, so the
  /// map keeps its space. The wide layout always shows them.
  bool legendOpen = false;

  // The legend's rows for [key], recomputed only when the key or the study
  // changes: ranging sorts every in-study value, which a rebuild per frame of
  // a pan should not pay for.
  StudyResults? _legendFor;
  String? _legendKey;
  List<({int klass, String range, int count})> _legendRowsCache = const [];

  /// The legend rows the printed atlas would print for this measure and
  /// radius — the same function, over the same values (P25).
  List<({int klass, String range, int count})> get legendRows {
    if (!identical(_legendFor, res) || _legendKey != key) {
      _legendFor = res;
      _legendKey = key;
      _legendRowsCache = atlasLegendRows(
        res.classRanges(key),
        noValue: res.noValueCount(key),
      );
    }
    return _legendRowsCache;
  }

  /// Foreground-network filter (issue #13). Off by default.
  ///
  /// The idea the app is named after: the streets that stay structurally
  /// important no matter what scale you look at. `persistent` is what makes it
  /// mean that — a segment must clear the threshold at *every* radius, not just
  /// the one on screen, so what survives is scale-independent rather than an
  /// artefact of the radius you happened to pick.
  double? threshold;
  bool persistent = true;

  /// Which segments clear the threshold, parallel to `res.segments`.
  List<bool>? _thresholdMask() {
    final t = threshold;
    if (t == null) return null;
    // the same rule the printed foreground pages use (foregroundClears)
    return [
      for (final s in res.segments)
        s.inStudy &&
            foregroundClears(
              (k) => s.values[k],
              measure: measure,
              value: t,
              everyRadius: persistent,
              radii: res.radii,
              currentKey: key,
            ),
    ];
  }

  /// What the atlas should use as foreground: the slider's setting when the
  /// filter is on, otherwise null (no foreground pages in the atlas).
  ForegroundSetting? get _foregroundSetting {
    final t = threshold;
    return t == null
        ? null
        : ForegroundSetting(measure, t, everyRadius: persistent);
  }

  /// Range of the current measure across in-study segments, so the slider
  /// spans what this study actually contains rather than a guessed scale.
  (double, double) _measureRange() {
    var lo = double.infinity, hi = -double.infinity;
    for (final s in res.segments) {
      if (!s.inStudy) continue;
      final v = s.values[key];
      if (v == null) continue;
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    if (lo > hi) return (0, 1.6);
    return (lo, hi);
  }

  String recomputeProgress = '';

  /// null = inspect; 'route' = two-tap least-angle route; 'depth' = one-tap
  /// angular depth from a street (§8.5)
  String? pathMode;
  List<Offset>? routePts; // least-angle route in local metres
  List<Offset>? metricPts; // shortest-distance route, for comparison
  String routeInfo = '';
  (double, double)? routeFrom;
  List<double?>?
  depthVals; // per-segment angular depth, aligned to res.segments
  bool tracing = false;

  /// True once the engine holds a graph for this study, either because the run
  /// just produced one or because [_prepareRoute] rebuilt it (L5).
  late bool routeReady = widget.canRoute;
  bool preparingRoute = false;

  /// Rebuild the graph for a reopened study, once, on first use.
  Future<bool> _prepareRoute() async {
    if (routeReady) return true;
    final prep = widget.onPrepareRoute;
    if (prep == null) return false;
    setState(() => preparingRoute = true);
    try {
      await prep();
      if (mounted) setState(() => routeReady = true);
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
      return false;
    } finally {
      if (mounted) setState(() => preparingRoute = false);
    }
  }

  // ---------- frames (P13) ----------

  /// Frames: named views of this study, kept in its meta.json.
  late final String _studyDir = '$appDocs/studies/$_studyId';
  late List<StudyFrame> frames = readFrames(_studyDir);

  /// P31: the NAIN formula this study's values carry (meta.json; absent is
  /// the formula before build 41). A study with no saved folder yet — a live
  /// run — is this engine's, the paper's.
  /// P33: this study left motorways, expressways and tollways out.
  late final bool _motorwaysOut =
      readStudyMeta(_studyDir)?['exclude_motorways'] == true;
  late bool _splitCurvedRoads = widget.splitCurvedRoads ??
      (readStudyMeta(_studyDir)?['split_curved_roads'] == true);

  late final String _nainFormula = () {
    final m = readStudyMeta(_studyDir);
    return m == null ? nainFormulaPaper : studyNainFormula(m);
  }();

  /// The frame last jumped to; its clip, if any, dims outside it until
  /// another is chosen or it is tapped again.
  StudyFrame? activeFrame;

  /// Live circular focus lens centred in the viewport while zooming & panning,
  /// before freezing into [activeFrame].
  bool circleFocus = false;
  late final AnimationController _flyCtl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  Animation<Matrix4>? _fly;

  @override
  void initState() {
    super.initState();
    _flyCtl.addListener(() {
      final a = _fly;
      if (a != null) _transform.value = a.value;
    });
    final t = widget.tutorial;
    if (t != null) {
      t.addListener(_tutorialChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyCard());
    }
  }

  // ---------- P29: the guided tutorial ----------

  /// The controls the tutorial's cards point at, one key each; only one
  /// layout is built at a time, so each key is used once.
  final Map<String, GlobalKey> _anchors = {
    for (final n in tutorialAnchors) n: GlobalKey(debugLabel: 'tutorial-$n'),
  };

  /// A control, marked so the tutorial can find it on screen (and a test can
  /// find it by name) — in both layouts, whether or not a tutorial is on.
  Widget _anchor(String name, Widget child) => KeyedSubtree(
    key: ValueKey('tutorial-anchor-$name'),
    child: KeyedSubtree(key: _anchors[name], child: child),
  );

  TutorialController? get _tut => widget.tutorial;
  bool get _tutOn => _tut != null && !_tut!.done;

  /// The card whose screen state was last applied.
  String? _appliedCard;
  List<bool>? _bothMask;

  void _tutorialChanged() {
    if (!mounted) return;
    if (_tut!.card.id != _appliedCard) {
      _applyCard();
    } else {
      setState(() {});
    }
  }

  /// Set the screen to what the card talks about: measure, radius, legend,
  /// satellite, the tapped street's depth, card 7's streets.
  void _applyCard() {
    final t = _tut;
    if (t == null || !mounted) return;
    final sc = t.card.screen;
    _appliedCard = t.card.id;
    setState(() {
      if (sc.measure != null) measure = sc.measure!;
      if (sc.radius != null) {
        final finite = [
          for (final r in res.radii)
            if (r != 'n') r,
        ];
        final want = sc.radius == 'max'
            ? (finite.isEmpty
                  ? res.radii.last
                  : finite.reduce(
                      (a, b) => double.parse(a) >= double.parse(b) ? a : b,
                    ))
            : sc.radius!;
        if (res.radii.contains(want)) radius = want;
      }
      if (sc.legendOpen) legendOpen = true;
      satOpacity = sc.satellite ?? 0.0;
      _bothMask = sc.highInBoth ? highInBoth(res, radius) : null;
      if (!sc.awaitGuess) selected = null;
      if (!sc.depthFromGuess) {
        if (pathMode == 'depth') pathMode = null;
        depthVals = null;
        routeInfo = '';
      }
    });
    if (sc.depthFromGuess && t.guess != null) _depthFromGuess(t.guess!);
  }

  Future<void> _depthFromGuess(int i) async {
    if (!await _prepareRoute()) return;
    if (!mounted) return;
    final s = res.segments[i];
    final m = s.pts.length.isOdd
        ? s.pts[s.pts.length ~/ 2]
        : (s.pts[s.pts.length ~/ 2 - 1] + s.pts[s.pts.length ~/ 2]) / 2;
    final (lat, lon) = res.latLonFromLocal(m);
    setState(() => pathMode = 'depth');
    await _depthFrom(lat, lon);
  }

  String _streetName(int i) => res.segments[i].name?.trim().isNotEmpty == true
      ? res.segments[i].name!.trim()
      : 'an unnamed street';

  /// The line under a card that marks the guessed street.
  String? get _guessLine {
    final t = _tut;
    if (t == null) return null;
    final sc = t.card.screen;
    if (!(sc.markGuess || sc.awaitGuess)) return null;
    final g = t.guess;
    if (g == null) {
      return sc.awaitGuess
          ? null
          : 'You did not tap a street on the first card - go Back to choose one.';
    }
    if (sc.awaitGuess) {
      return 'Your guess: ${_streetName(g)} (outlined in blue).';
    }
    if (sc.depthFromGuess) return 'Depth from your guess, ${_streetName(g)}.';
    final v = res.segments[g].values[key];
    if (v == null || !v.isFinite) {
      return 'Your guess, ${_streetName(g)}, has no $measure value here.';
    }
    final k = res.quantileClasses(key)[g] + 1;
    return 'Your guess, ${_streetName(g)}: $measure R$radius ${v.toStringAsFixed(2)} - '
        'colour class $k of ${StudyResults.classCount} (${StudyResults.classCount} is red).';
  }

  String? get _cardNote {
    final t = _tut;
    if (t == null) return null;
    final sc = t.card.screen;
    if (sc.highInBoth) {
      final n = _bothMask?.where((b) => b).length ?? 0;
      return '$n ${n == 1 ? 'street is' : 'streets are'} in the top class of both NACH and '
          'NAIN at R$radius (outlined in white).';
    }
    if (sc.depthFromGuess && t.guess != null && depthVals == null && tracing) {
      return 'Tracing depth from your guess...';
    }
    return null;
  }

  Widget _tutorialLayer(bool wide) => Positioned.fill(
    child: TutorialOverlay(
      ctl: _tut!,
      anchors: _anchors,
      wide: wide,
      guessLine: _guessLine,
      note: _cardNote,
      onSwitch: _tut!.card.screen.switchMeasures
          ? () => setState(() => measure = measure == 'NACH' ? 'NAIN' : 'NACH')
          : null,
      switchLabel: measure == 'NACH' ? 'Show NAIN' : 'Show NACH',
      onExit: (e) => widget.onTutorialExit?.call(e),
    ),
  );

  @override
  void dispose() {
    widget.tutorial?.removeListener(_tutorialChanged);
    _flyCtl.dispose();
    _transform.dispose();
    super.dispose();
  }

  /// Display metres are Web Mercator, stretched by 1/cos(latitude); frames
  /// are kept in ground metres so they mean the same thing on any device.
  double get _groundPerDisplay => math.cos(res.pinLat * math.pi / 180);

  /// What is on screen now, as a frame: the centre and ground extent of the
  /// visible map, and the lens it is seen through.
  StudyFrame _viewAsFrame(String name, FrameClip? clip) {
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final z = _transform.value.getMaxScaleOnAxis();
    final centre = _transform.toScene(_mapSize.center(Offset.zero));
    final (lat, lon) = res.latLonFromLocal(fit.fromCanvas(centre));
    final groundPerPx = _groundPerDisplay / (fit.scale * z);
    return StudyFrame(
      name: name,
      lat: lat,
      lon: lon,
      widthM: _mapSize.width * groundPerPx,
      heightM: _mapSize.height * groundPerPx,
      measure: measure,
      radius: radius,
      threshold: threshold,
      persistent: persistent,
      labels: showNames,
      clip: clip,
    );
  }

  /// The transform that fits a frame's extent into this map, centred — on a
  /// phone or a Mac window alike.
  Matrix4 _matrixFor(StudyFrame f) {
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final c = fit.toCanvas(res.mercLocal(f.lat, f.lon));
    final w = f.widthM / _groundPerDisplay * fit.scale;
    final h = f.heightM / _groundPerDisplay * fit.scale;
    final z = math
        .min(_mapSize.width / w, _mapSize.height / h)
        .clamp(0.5, 40.0);
    return Matrix4.identity()
      ..setEntry(0, 0, z)
      ..setEntry(1, 1, z)
      ..setEntry(0, 3, _mapSize.width / 2 - c.dx * z)
      ..setEntry(1, 3, _mapSize.height / 2 - c.dy * z);
  }

  void _jumpTo(StudyFrame f) {
    setState(() {
      activeFrame = f;
      circleFocus = false;
      if (const ['NACH', 'NAIN', 'CH', 'TD', 'NC'].contains(f.measure)) {
        measure = f.measure;
      }
      if (res.radii.contains(f.radius)) radius = f.radius;
      threshold = f.threshold;
      persistent = f.persistent;
      showNames = f.labels;
      selected = null;
    });
    _fly = Matrix4Tween(
      begin: _transform.value.clone(),
      end: _matrixFor(f),
    ).animate(CurvedAnimation(parent: _flyCtl, curve: Curves.easeInOutCubic));
    _flyCtl.forward(from: 0);
  }

  Matrix4 _matrixForLocation(Offset local) {
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final c = fit.toCanvas(local);
    final wantDisplaySpan = 500.0 / _groundPerDisplay;
    final streetZ = (math.min(_mapSize.width, _mapSize.height) /
            (wantDisplaySpan * fit.scale))
        .clamp(1.0, 40.0);
    final curZ = _transform.value.getMaxScaleOnAxis();
    final z = math.max(curZ, streetZ).clamp(0.5, 40.0);
    return Matrix4.identity()
      ..setEntry(0, 0, z)
      ..setEntry(1, 1, z)
      ..setEntry(0, 3, _mapSize.width / 2 - c.dx * z)
      ..setEntry(1, 3, _mapSize.height / 2 - c.dy * z);
  }

  /// Show the analyst's current GPS position as a blue dot and fly to it when
  /// it falls inside this study's map.
  Future<void> _locateMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final (lat, lon) = await (widget.locate ?? currentLatLon)();
      if (!mounted) return;
      final local = res.mercLocal(lat, lon);
      setState(() => _myLocationLocal = local);
      final b = res.bounds;
      final margin = math.max(b.width, b.height) * 0.15 + 200.0;
      final inside = b.left.isFinite && b.inflate(margin).contains(local);
      if (!inside) {
        final km = (local.distance * _groundPerDisplay) / 1000.0;
        _snack('Your location is ${km.toStringAsFixed(1)} km from this study.');
        return;
      }
      if (_mapSize.width > 0 && _mapSize.height > 0) {
        _fly = Matrix4Tween(
          begin: _transform.value.clone(),
          end: _matrixForLocation(local),
        ).animate(
          CurvedAnimation(parent: _flyCtl, curve: Curves.easeInOutCubic),
        );
        _flyCtl.forward(from: 0);
      }
    } catch (e) {
      if (mounted) _snack('$e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Widget _locateButton({bool labelled = false}) => Tooltip(
    message: 'Centre map on your location',
    child: InkWell(
      key: const ValueKey('results-my-location'),
      onTap: _locating ? null : _locateMe,
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: labelled ? 40 : 44,
        width: labelled ? null : 44,
        padding: labelled
            ? const EdgeInsets.symmetric(horizontal: 12)
            : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: _surface.withValues(alpha: 0.92),
          border: Border.all(
            color: _myLocationLocal != null
                ? const Color(0xFF3FB3C6)
                : _border,
          ),
          borderRadius: BorderRadius.circular(22),
        ),
        child: labelled
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _locating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _dim,
                          ),
                        )
                      : Icon(
                          Icons.my_location,
                          size: 16,
                          color: _myLocationLocal != null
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
                ],
              )
            : Center(
                child: _locating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: _dim,
                        ),
                      )
                    : Icon(
                        Icons.my_location,
                        size: 18,
                        color: _myLocationLocal != null
                            ? const Color(0xFF3FB3C6)
                            : const Color(0xFFB8C2CE),
                      ),
              ),
      ),
    ),
  );

  /// Ground radius (in metres) of the circle inscribed in the current viewport.
  double _liveCircleRadiusM() {
    if (_mapSize.width <= 0 || _mapSize.height <= 0) return 0;
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final z = _transform.value.getMaxScaleOnAxis();
    if (fit.scale <= 0 || z <= 0) return 0;
    final groundPerPx = _groundPerDisplay / (fit.scale * z);
    return math.min(_mapSize.width, _mapSize.height) * groundPerPx / 2;
  }

  bool get _isZoomedIn => _transform.value.getMaxScaleOnAxis() > 1.08;

  bool get _isAtActiveFrame {
    final f = activeFrame;
    if (f == null || _mapSize.width <= 0 || _mapSize.height <= 0) return false;
    final target = _matrixFor(f);
    final cur = _transform.value;
    final zDiff = (cur.storage[0] - target.storage[0]).abs();
    final dxDiff = (cur.storage[12] - target.storage[12]).abs();
    final dyDiff = (cur.storage[13] - target.storage[13]).abs();
    return zDiff < 0.02 * target.storage[0] && dxDiff < 6 && dyDiff < 6;
  }

  void _toggleCircleFocus() {
    setState(() {
      if (activeFrame?.clip == FrameClip.circle) {
        activeFrame = null;
        circleFocus = false;
      } else {
        circleFocus = !circleFocus;
        if (circleFocus && activeFrame != null) {
          activeFrame = null;
        }
      }
    });
  }

  /// Freeze the current zoomed view with a circular focus so it stays anchored
  /// on the map and can be exported directly as a multi-page Atlas PDF or picture.
  void _freezeCurrentView() {
    final suggested = _frameNameSuggestion();
    final rM = _liveCircleRadiusM();
    final rLabel = rM > 0 ? 'r = ${_distance(rM)}' : 'circle';
    final base = suggested == 'Frame' ? 'Focus ($rLabel)' : '$suggested ($rLabel)';
    final name = uniqueFrameName(base, frames);
    final f = _viewAsFrame(name, FrameClip.circle);
    setState(() {
      frames = [...frames, f];
      activeFrame = f;
      circleFocus = false;
    });
    writeFrames(_studyDir, frames);
    _snack('View frozen as "${f.name}" — ready for Atlas PDF export');
  }

  /// A name for the view: the most important named roads near its centre,
  /// from this study's own segments.
  String _frameNameSuggestion() {
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final centre = fit.fromCanvas(
      _transform.toScene(_mapSize.center(Offset.zero)),
    );
    final z = _transform.value.getMaxScaleOnAxis();
    final k = _groundPerDisplay;
    // a quarter of the shorter side, in ground metres
    final r =
        math.min(_mapSize.width, _mapSize.height) / (fit.scale * z) * k / 4;
    final reach = r / k * 3;
    final lines = <NamedLine>[];
    for (final seg in res.segments) {
      final n = seg.name;
      if (n == null || n.isEmpty || seg.pts.isEmpty) continue;
      final p0 = seg.pts.first;
      if ((p0.dx - centre.dx).abs() > reach + seg.lengthM ||
          (p0.dy - centre.dy).abs() > reach + seg.lengthM) {
        continue;
      }
      final xy = Float64List(seg.pts.length * 2);
      for (var i = 0; i < seg.pts.length; i++) {
        xy[2 * i] = (seg.pts[i].dx - centre.dx) * k;
        xy[2 * i + 1] = (seg.pts[i].dy - centre.dy) * k;
      }
      lines.add((name: n, highway: seg.highway, xy: xy));
    }
    return suggestStudyName(lines, radiusM: r) ?? 'Frame';
  }

  Future<void> _saveFrame() async {
    final ctl = TextEditingController(
      text: uniqueFrameName(_frameNameSuggestion(), frames),
    );
    FrameClip? clip = circleFocus ? FrameClip.circle : null;
    final rmax = widget.studyM;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: _surface,
          title: const Text(
            'Save this view as a frame',
            style: TextStyle(color: _text, fontSize: 17),
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctl,
                  autofocus: true,
                  style: const TextStyle(color: _text),
                  decoration: const InputDecoration(
                    hintText: 'e.g. Ayala Triangle',
                    hintStyle: TextStyle(color: _dim),
                  ),
                  onSubmitted: (v) => Navigator.pop(ctx, v),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Around it',
                  style: TextStyle(fontSize: 12.5, color: _dim),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (label, c) in const [
                      ('Nothing dimmed', null),
                      ('Dim outside the view', FrameClip.rect),
                      ('Dim outside a circle', FrameClip.circle),
                    ])
                      _chip(label, clip == c, () => setD(() => clip = c)),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'A frame is how the study is presented. The dashed circle '
                  'does not move: it marks where the numbers are valid'
                  '${rmax == null ? '' : ', within ${_distance(rmax)} of the pin'}.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: _dim,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _dim)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctl.text),
              child: const Text('Save', style: TextStyle(color: _text)),
            ),
          ],
        ),
      ),
    );
    if (name == null || !mounted) return;
    final f = _viewAsFrame(uniqueFrameName(name, frames), clip);
    setState(() {
      frames = [...frames, f];
      activeFrame = f;
      circleFocus = false;
    });
    writeFrames(_studyDir, frames);
  }

  void _replaceFrame(StudyFrame old, StudyFrame now) {
    setState(() {
      frames = [for (final f in frames) f.name == old.name ? now : f];
      if (activeFrame?.name == old.name) activeFrame = now;
    });
    writeFrames(_studyDir, frames);
  }

  Future<void> _frameMenu(StudyFrame f) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              title: Text(
                f.name,
                style: const TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '${f.measure} R${f.radius} - ${_distance(f.widthM)} x ${_distance(f.heightM)}',
                style: const TextStyle(color: _dim, fontSize: 12),
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.drive_file_rename_outline,
                color: _text,
              ),
              title: const Text('Rename', style: TextStyle(color: _text)),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.crop_free, color: _text),
              title: const Text(
                'Replace with the current view',
                style: TextStyle(color: _text),
              ),
              onTap: () => Navigator.pop(ctx, 'update'),
            ),
            for (final (label, c) in const [
              ('Nothing dimmed', null),
              ('Dim outside the view', FrameClip.rect),
              ('Dim outside a circle', FrameClip.circle),
            ])
              ListTile(
                leading: Icon(
                  f.clip == c
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: _text,
                  size: 20,
                ),
                title: Text(label, style: const TextStyle(color: _text)),
                onTap: () => Navigator.pop(ctx, 'clip:${c?.name ?? ''}'),
              ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: Color(0xFFE8A28A),
              ),
              title: const Text(
                'Delete',
                style: TextStyle(color: Color(0xFFE8A28A)),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'rename') {
      final ctl = TextEditingController(text: f.name);
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _surface,
          title: const Text(
            'Rename frame',
            style: TextStyle(color: _text, fontSize: 17),
          ),
          content: TextField(
            controller: ctl,
            autofocus: true,
            style: const TextStyle(color: _text),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _dim)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctl.text),
              child: const Text('Save', style: TextStyle(color: _text)),
            ),
          ],
        ),
      );
      if (name == null || name.trim().isEmpty || name.trim() == f.name) return;
      _replaceFrame(
        f,
        f.copyWith(
          name: uniqueFrameName(name, frames.where((x) => x.name != f.name)),
        ),
      );
    } else if (choice == 'update') {
      _replaceFrame(f, _viewAsFrame(f.name, f.clip));
    } else if (choice.startsWith('clip:')) {
      final c = switch (choice.substring(5)) {
        'rect' => FrameClip.rect,
        'circle' => FrameClip.circle,
        _ => null,
      };
      _replaceFrame(f, f.copyWith(clip: c, clearClip: c == null));
    } else if (choice == 'delete') {
      setState(() {
        frames = [
          for (final x in frames)
            if (x.name != f.name) x,
        ];
        if (activeFrame?.name == f.name) activeFrame = null;
      });
      writeFrames(_studyDir, frames);
    }
  }

  static String _distance(double m) => m >= 1000
      ? '${(m / 1000).toStringAsFixed(m >= 10000 ? 0 : 1)} km'
      : '${m.round()} m';

  /// One frame as a chip: tap to go there — again after wandering off —
  /// and × on the current one to leave it (and its dimming). Hold or
  /// right-click for rename, replace, dimming and delete.
  Widget _frameChip(StudyFrame f) {
    final on = activeFrame?.name == f.name;
    return Tooltip(
      message: f.name,
      child: GestureDetector(
        onTap: () => _jumpTo(f),
        onSecondaryTap: () => _frameMenu(f),
        onLongPress: () => _frameMenu(f),
        child: Container(
          height: 38,
          constraints: const BoxConstraints(maxWidth: 230),
          padding: EdgeInsets.only(left: 12, right: on ? 4 : 12),
          decoration: BoxDecoration(
            color: on ? _text : _surface.withValues(alpha: 0.92),
            border: Border.all(color: on ? _text : _border),
            borderRadius: BorderRadius.circular(19),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (f.clip != null) ...[
                Icon(
                  f.clip == FrameClip.circle
                      ? Icons.circle_outlined
                      : Icons.crop_square,
                  size: 13,
                  color: on ? _bg : _dim,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  f.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: on ? _bg : const Color(0xFFB8C2CE),
                  ),
                ),
              ),
              if (on)
                Tooltip(
                  message: 'Leave this frame',
                  child: InkWell(
                    onTap: () => setState(() => activeFrame = null),
                    borderRadius: BorderRadius.circular(14),
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.close, size: 15, color: _bg),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _circleFocusChip() {
    final on = circleFocus || activeFrame?.clip == FrameClip.circle;
    return Tooltip(
      message: 'Keep a circular focus while zooming in',
      child: GestureDetector(
        key: const ValueKey('circle-focus-chip'),
        onTap: _toggleCircleFocus,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: on ? _text : _surface.withValues(alpha: 0.92),
            border: Border.all(color: on ? _text : _border),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.adjust,
                size: 15,
                color: on ? _bg : _dim,
              ),
              const SizedBox(width: 6),
              Text(
                'Circle focus',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: on ? FontWeight.w600 : FontWeight.normal,
                  color: on ? _bg : _dim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _freezeViewChip() => Tooltip(
    message: 'Freeze this circular view for Atlas PDF and picture export',
    child: GestureDetector(
      key: const ValueKey('freeze-view-chip'),
      onTap: _freezeCurrentView,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2936),
          border: Border.all(color: const Color(0xFF6FD3E0)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 15, color: Color(0xFF6FD3E0)),
            SizedBox(width: 6),
            Text(
              'Freeze view',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF6FD3E0),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _addFrameChip() => Tooltip(
    message: 'Save this view as a frame',
    child: GestureDetector(
      onTap: _saveFrame,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: _surface.withValues(alpha: 0.92),
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bookmark_add_outlined, size: 16, color: _dim),
            SizedBox(width: 6),
            Text('Frame', style: TextStyle(fontSize: 13, color: _dim)),
          ],
        ),
      ),
    ),
  );

  /// §2's Re-run… sheet: what to do to an already-finished study. The
  /// top-level choice, then (for add/remove) a second sheet to pick which
  /// radii, mirroring _frameMenu's two-step idiom.
  Future<void> _showRerunSheet() async {
    if (widget.onReRun == null && widget.onMovePin == null) return;
    // P26: a region study has no pin to move and no vehicular sibling
    final canMove = widget.onMovePin != null && !isRegion;
    final canSwitch = widget.onReRun != null && !isRegion;
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              const ListTile(
                title: Text(
                  'Re-run…',
                  style: TextStyle(color: _text, fontWeight: FontWeight.w600),
                ),
              ),
              if (widget.onReRun != null) ...[
                ListTile(
                  leading: const Icon(Icons.add_circle_outline, color: _text),
                  title: const Text(
                    'Add radii…',
                    style: TextStyle(color: _text),
                  ),
                  subtitle: const Text(
                    'Exact — costs only the new radii',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'add'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.remove_circle_outline,
                    color: _text,
                  ),
                  title: const Text(
                    'Remove radii…',
                    style: TextStyle(color: _text),
                  ),
                  subtitle: const Text(
                    'No compute — just fewer columns',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'remove'),
                ),
                ListTile(
                  leading: const Icon(Icons.refresh, color: _text),
                  title: const Text(
                    'Recompute all',
                    style: TextStyle(color: _text),
                  ),
                  subtitle: const Text(
                    'Whole study, current settings',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'recompute'),
                ),
                ListTile(
                  key: const ValueKey('results-rerun-toggle-curves'),
                  leading: Icon(
                    _splitCurvedRoads ? Icons.timeline : Icons.alt_route,
                    color: const Color(0xFF3FB3C6),
                  ),
                  title: Text(
                    _splitCurvedRoads
                        ? 'Switch curve splitting OFF & recompute'
                        : 'Switch curve splitting ON & recompute',
                    style: const TextStyle(color: _text),
                  ),
                  subtitle: Text(
                    _splitCurvedRoads
                        ? 'Keep curved roads continuous between junctions (default)'
                        : 'Split curved roads at bends (${res.isPedestrian ? "1.5" : "3"} m)',
                    style: const TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'toggle_curves'),
                ),
              ],
              if (canMove)
                ListTile(
                  leading: const Icon(Icons.pin_drop_outlined, color: _text),
                  title: const Text(
                    'Move pin…',
                    style: TextStyle(color: _text),
                  ),
                  subtitle: const Text(
                    'A new study at a new pin — choice depends on every street '
                    'in the map, so this is a full re-run',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'move'),
                ),
              if (canSwitch)
                ListTile(
                  leading: const Icon(Icons.directions_walk, color: _text),
                  title: Text(
                    res.isPedestrian
                        ? 'Run as vehicular network…'
                        : 'Run as walkable network…',
                    style: const TextStyle(color: _text),
                  ),
                  subtitle: const Text(
                    'Same pin, radii and private setting — a sibling study; this one is untouched',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, 'variant'),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'add':
        final existing = [
          for (final r in res.radii)
            if (r != 'n') double.parse(r),
        ];
        final studyM = widget.studyM ?? 2000.0;
        final rmax = existing.isEmpty ? 0.0 : existing.reduce(math.max);
        final picked = await _pickRadii(
          title: 'Add radii',
          candidates: [
            for (final r in PinScreen.allRadii)
              if (!res.radii.contains('${r.round()}') &&
                  // P26: walkable radii stop at 2 km; a region study cannot
                  // exceed its own largest radius (it would widen the faded
                  // edge band — that is Recompute all)
                  (!res.isPedestrian || r <= walkableMaxRadiusM) &&
                  (isRegion ? r <= rmax : radiusFitsMap(studyM, existing, r)))
                r,
          ],
          confirmLabel: 'Add',
        );
        if (picked != null && picked.isNotEmpty) {
          await _runRerun(AddRadii(picked));
        }
      case 'remove':
        final current = [
          for (final r in res.radii)
            if (r != 'n') double.parse(r),
        ];
        if (current.length <= 1) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('A study must keep at least one finite radius'),
            ),
          );
          return;
        }
        final picked = await _pickRadii(
          title: 'Remove radii',
          candidates: current,
          confirmLabel: 'Remove',
        );
        if (picked != null && picked.isNotEmpty) {
          await _runRerun(RemoveRadii(picked));
        }
      case 'recompute':
        // P26: a walkable recompute is capped at 2 km, without Rn. A study
        // saved before that loses those columns — say so before it runs.
        if (!await _confirmWalkableCap(
          res.isPedestrian ? 'pedestrian' : 'vehicular',
          sibling: false,
        )) {
          return;
        }
        await _runRerun(const RecomputeAll());
      case 'toggle_curves':
        if (!await _confirmWalkableCap(
          res.isPedestrian ? 'pedestrian' : 'vehicular',
          sibling: false,
        )) {
          return;
        }
        await _runRerun(RecomputeWithCurveSplitting(!_splitCurvedRoads));
      case 'move':
        widget.onMovePin!();
      case 'variant':
        await _runAsVariant();
    }
  }

  /// Item 5: same pin, radii and private setting, computed as the OTHER
  /// graph variant — a new sibling study, opened on its own screen; this
  /// study's own `res` is never replaced. Step 3b: `onMovePin`/
  /// `onPrepareRoute` on the sibling's screen are built fresh from ITS OWN
  /// meta.json, the same way studies_screen.dart's `_openResults` builds
  /// them for a study opened from the Library — never the closures this
  /// screen's own widget was given, which are bound to THIS study.
  Future<void> _runAsVariant() async {
    if (widget.onReRun == null) return;
    final other = res.isPedestrian ? 'vehicular' : 'pedestrian';
    if (!await _confirmWalkableCap(other, sibling: true)) return;
    WakelockPlus.enable().catchError((_) {});
    setState(() {
      recomputing = true;
      recomputeProgress = '';
    });
    try {
      final sibling = await widget.onReRun!(RunAsVariant(other), (done, total) {
        if (mounted && total > 0) {
          setState(
            () => recomputeProgress =
                '$done / $total origins - ${(100 * done / total).round()}%',
          );
        }
      });
      if (!mounted) return;
      final docs = appDocs;
      final newDir =
          '$docs/studies/${studyIdOf(res.pinLat, res.pinLon, other)}';
      String? newName;
      double newStudyM = widget.studyM ?? 2000.0;
      var radii = <double>[];
      var includePrivate = false;
      var excludeMotorways = false;
      var excludeShadowFootways = true;
      var splitCurvedRoads = _splitCurvedRoads;
      try {
        final m = jsonDecode(
          File('$newDir/meta.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        newName = (m['name'] as String?)?.trim();
        newStudyM = (m['study_m'] as num?)?.toDouble() ?? newStudyM;
        radii = ((m['radii'] as List?) ?? const [])
            .map((r) => (r as num).toDouble())
            .toList();
        includePrivate = m['include_private'] == true;
        excludeMotorways = m['exclude_motorways'] == true;
        excludeShadowFootways = (m['exclude_shadow_footways'] as bool?) ?? true;
        splitCurvedRoads = m['split_curved_roads'] == true;
      } catch (_) {}
      if (radii.isEmpty) radii = const [400.0, 800.0, 1200.0, 2000.0];
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ResultsScreen(
            results: sibling,
            place: widget.place,
            studyName: (newName == null || newName.isEmpty)
                ? widget.studyName
                : newName,
            gates: widget.gates,
            studyM: newStudyM,
            splitCurvedRoads: splitCurvedRoads,
            onReRun: (req, onProgress) =>
                handleRerun(newDir, docs, req, onProgress: onProgress),
            // L5: routes can be traced on the sibling the same way as any
            // other saved study — the graph is rebuilt on first use.
            onPrepareRoute: () => prepareRouting(
              StudyParams(
                lat: res.pinLat,
                lon: res.pinLon,
                studyM: newStudyM,
                radii: radii,
                includePrivate: includePrivate,
                excludeMotorways: excludeMotorways,
                graphVariant: other,
                excludeShadowFootways: excludeShadowFootways,
                splitCurvedRoads: splitCurvedRoads,
                docs: docs,
              ),
              const [],
            ),
            onMovePin: () => _movePinFor(newDir, res.pinLat, res.pinLon),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      WakelockPlus.disable().catchError((_) {});
      if (mounted) setState(() => recomputing = false);
    }
  }

  /// P26: before a walkable run of this study's radii, name what the 2 km
  /// cap leaves out (radii over 2 km, and Rn) and let the analyst decide.
  Future<bool> _confirmWalkableCap(
    String graphVariant, {
    required bool sibling,
  }) {
    final id = widget.studyId ??
        studyIdOf(
            res.pinLat, res.pinLon, res.isPedestrian ? 'pedestrian' : 'vehicular');
    final custom =
        readStudyMeta('$appDocs/studies/$id')?['custom_study_m'] == true;
    return confirmWalkableCap(
      context,
      radii: [
        for (final r in res.radii)
          if (r != 'n') double.parse(r),
      ],
      hasRn: res.radii.contains('n'),
      graphVariant: graphVariant,
      sibling: sibling,
      // P32: the area this study covers now; a region study has none to carry
      studyM: widget.studyM,
      customStudyM: custom,
    );
  }

  /// The same Move pin flow studies_screen.dart's and pipeline_screen.dart's
  /// own `_movePin` implement, parametrised so it can run over the SIBLING's
  /// own study directory rather than the study this results screen was
  /// originally opened for.
  Future<void> _movePinFor(String studyDir, double lat, double lon) async {
    final latCtl = TextEditingController(text: lat.toStringAsFixed(4));
    final lonCtl = TextEditingController(text: lon.toStringAsFixed(4));
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text(
          'Move pin',
          style: TextStyle(color: _text, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Where does the study move to? West and south are negative.',
              style: TextStyle(color: _dim, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: latCtl,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(labelText: 'Latitude'),
            ),
            TextField(
              controller: lonCtl,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(labelText: 'Longitude'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: _dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Next', style: TextStyle(color: _text)),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final newLat = double.tryParse(latCtl.text.trim());
    final newLon = double.tryParse(lonCtl.text.trim());
    if (newLat == null || newLon == null) return;

    final plan = planMovedStudy(appDocs, studyDir, newLat, newLon);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text(
          'New study',
          style: TextStyle(color: _text, fontSize: 17),
        ),
        content: Text(
          plan.summary,
          style: const TextStyle(color: _dim, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: _dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create', style: TextStyle(color: _text)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    applyMovedStudyPlan(plan);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PinScreen(
          initialLat: newLat,
          initialLon: newLon,
          initialStudyM: plan.customStudyM ? plan.studyM : null,
          initialRadii: plan.radii,
          initialIncludePrivate: plan.includePrivate,
          initialExcludeMotorways: plan.excludeMotorways,
          initialGraphVariant: plan.graphVariant,
          initialExcludeShadowFootways: plan.excludeShadowFootways,
          initialSplitCurvedRoads: plan.splitCurvedRoads,
          initialName: plan.suggestedName.isEmpty ? null : plan.suggestedName,
        ),
      ),
    );
  }

  /// Checkbox picker for add/remove radii — a plain dialog rather than a
  /// second bottom sheet, so it reads clearly as "one more decision" on top
  /// of the sheet just dismissed.
  Future<List<double>?> _pickRadii({
    required String title,
    required List<double> candidates,
    required String confirmLabel,
  }) {
    final picked = <double>{};
    return showDialog<List<double>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: _surface,
          title: Text(
            title,
            style: const TextStyle(color: _text, fontSize: 17),
          ),
          content: candidates.isEmpty
              ? const Text('Nothing available.', style: TextStyle(color: _dim))
              : SizedBox(
                  width: 280,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final r in candidates)
                        FilterChip(
                          label: Text('R${r.round()}'),
                          selected: picked.contains(r),
                          onSelected: (v) =>
                              setD(() => v ? picked.add(r) : picked.remove(r)),
                          selectedColor: const Color(0xFFE23B2B),
                          backgroundColor: _bg,
                          labelStyle: TextStyle(
                            color: picked.contains(r) ? _text : _dim,
                            fontSize: 12.5,
                          ),
                          side: BorderSide(
                            color: picked.contains(r)
                                ? const Color(0xFFE23B2B)
                                : _border,
                          ),
                        ),
                    ],
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _dim)),
            ),
            TextButton(
              onPressed: picked.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, picked.toList()),
              child: Text(confirmLabel, style: const TextStyle(color: _text)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runRerun(RerunRequest req) async {
    if (widget.onReRun == null) return;
    WakelockPlus.enable().catchError((_) {}); // gate reruns run minutes on big studies
    setState(() {
      recomputing = true;
      recomputeProgress = '';
    });
    try {
      final r = await widget.onReRun!(req, (done, total) {
        if (mounted && total > 0) {
          setState(
            () => recomputeProgress =
                '$done / $total origins - ${(100 * done / total).round()}%',
          );
        }
      });
      setState(() {
        res = r;
        selected = null;
        if (req is RecomputeWithCurveSplitting) {
          _splitCurvedRoads = req.splitCurvedRoads;
          routeReady = false;
        }
        if (res.radii.isNotEmpty && !res.radii.contains(radius)) {
          radius = res.radii.contains('1200') ? '1200' : res.radii.first;
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      WakelockPlus.disable().catchError((_) {});
      if (mounted) setState(() => recomputing = false);
    }
  }

  String get _title {
    final n = widget.studyName?.trim() ?? '';
    return n.isEmpty ? widget.place : n;
  }

  @override
  Widget build(BuildContext context) {
    return WindowTitle(
      title: '$_title — Results',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = isWide(constraints);
          return Scaffold(
            backgroundColor: wide ? const Color(0xFF10141A) : _bg,
            body: wide ? _buildWide(context) : _buildCompact(context),
          );
        },
      ),
    );
  }

  // ---------- shared map ----------

  /// The foreground network: keep only what clears a chosen value, and see
  /// what structure is left. Off by default — it is a lens, not a default view.
  Widget _foregroundFilter({StateSetter? sheetSet}) {
    final (lo, hi) = _measureRange();
    final on = threshold != null;
    final mask = _thresholdMask();
    final kept = mask == null ? 0 : mask.where((b) => b).length;
    // On the phone this panel lives in a sheet, which is its own route: the
    // map behind and the sheet in front both have to be told about a change.
    void set(VoidCallback f) {
      setState(f);
      sheetSet?.call(() {});
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        border: Border.all(
          color: on ? const Color(0xFF3A4552) : const Color(0xFF232A33),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      // min, or the phone sheet stretches this card into an empty full-height
      // page with the title buried under the status bar
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  on
                      ? 'Foreground · $measure ≥ ${_fmtMetric(measure, threshold)}'
                      : 'Foreground network',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: on ? _text : _dim,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox(
                height: 26,
                child: Switch(
                  value: on,
                  onChanged: (v) => set(() {
                    threshold = v ? lo + (hi - lo) * 0.75 : null;
                  }),
                ),
              ),
            ],
          ),
          if (on) ...[
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                activeTrackColor: const Color(0xFF3FB3C6),
                inactiveTrackColor: const Color(0xFF2A323C),
                thumbColor: _text,
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: threshold!.clamp(lo, hi),
                min: lo,
                max: hi,
                onChanged: (v) => set(() => threshold = v),
              ),
            ),
            Text(
              persistent
                  ? '${_thousandsInt(kept)} segments clear threshold at every radius'
                  : '${_thousandsInt(kept)} segments clear threshold at R$radius',
              style: const TextStyle(fontSize: 11, color: _dim),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: const Color(0xFF10141A),
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _fgScopeTab(
                      'Every radius',
                      persistent,
                      () => set(() => persistent = true),
                    ),
                  ),
                  Expanded(
                    child: _fgScopeTab(
                      'This radius',
                      !persistent,
                      () => set(() => persistent = false),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              persistent
                  ? 'Streets that stay prominent across every analysed scale.'
                  : 'Streets prominent at R$radius only.',
              style: const TextStyle(fontSize: 10.5, color: _dim, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }

  Widget _map() {
    final activeRes =
        (_compareBaseline != null && _deltaViewMode == 'before') ? _compareBaseline! : res;
    final classes = activeRes.quantileClasses(key);
    final mask = _thresholdMask();
    final deltaMap = (_compareBaseline != null && _deltaViewMode == 'delta')
        ? _activeDelta
        : null;
    return LayoutBuilder(
      builder: (context, c) {
        _mapSize = Size(c.maxWidth, c.maxHeight);
        return GestureDetector(
          onTapUp: (d) => _handleTap(d.localPosition),
          child: InteractiveViewer(
            transformationController: _transform,
            maxScale: 40,
            minScale: 0.5,
            child: CustomPaint(
              size: _mapSize,
              painter: _NetworkPainter(
                activeRes,
                classes,
                selected,
                showNames,
                _transform,
                _tiles,
                satOpacity,
                routePts,
                depthVals,
                metricPts,
                mask,
                widget.studyM,
                activeFrame?.clip == null ? null : activeFrame,
                // P29: the tutorial's own marks
                _tutOn && _tut!.card.screen.plain,
                _tutOn &&
                        (_tut!.card.screen.markGuess ||
                            _tut!.card.screen.awaitGuess)
                    ? _tut!.guess
                    : null,
                _tutOn && _tut!.card.screen.highInBoth ? _bothMask : null,
                circleFocus && activeFrame?.clip == null,
                _myLocationLocal,
                deltaMap,
                _fieldGates,
                _sketchLocalPts,
                _sketchMode == 'clear_polygon',
              ),
            ),
          ),
        );
      },
    );
  }

  /// tapped point -> lat/lon (display projection; spec §2)
  (double, double) _latLonAt(Offset screenPos) {
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    final local = fit.fromCanvas(_transform.toScene(screenPos));
    return res.latLonFromLocal(local);
  }

  Future<void> _pathTap(Offset screenPos) async {
    final (lat, lon) = _latLonAt(screenPos);
    if (pathMode == 'depth') {
      await _depthFrom(lat, lon);
      return;
    }
    await _routeTap(lat, lon);
  }

  /// Angular depth from the street nearest [lat],[lon] (§8.5).
  Future<void> _depthFrom(double lat, double lon) async {
    {
      setState(() => tracing = true);
      try {
        final out = await engine.route(
          jsonEncode({'from_lat': lat, 'from_lon': lon, 'depth_only': true}),
        );
        final v = jsonDecode(out) as Map<String, dynamic>;
        if (v['error'] != null) throw Exception(v['error']);
        setState(() {
          depthVals = (v['depth'] as List)
              .map((e) => e == null ? null : (e as num).toDouble())
              .toList();
          routePts = null;
          routeInfo =
              'angular depth from the tapped street - '
              'blue is nearby in turning, red is far';
        });
      } catch (e) {
        _snack('$e');
      } finally {
        if (mounted) setState(() => tracing = false);
      }
    }
  }

  Future<void> _routeTap(double lat, double lon) async {
    // route mode: first tap sets the origin, second traces
    if (routeFrom == null) {
      setState(() {
        routeFrom = (lat, lon);
        routePts = null;
        routeInfo = 'now tap where you want to travel to';
      });
      return;
    }
    final from = routeFrom!;
    setState(() => tracing = true);
    try {
      final out = await engine.route(
        jsonEncode({
          'from_lat': from.$1,
          'from_lon': from.$2,
          'to_lat': lat,
          'to_lon': lon,
        }),
      );
      final v = jsonDecode(out) as Map<String, dynamic>;
      if (v['error'] != null) throw Exception(v['error']);
      final pts = <Offset>[];
      for (final c in (v['coords'] as List)) {
        pts.add(
          res.mercLocal((c[1] as num).toDouble(), (c[0] as num).toDouble()),
        );
      }
      final turns = (v['turns'] as num).toDouble();
      final len = (v['length_m'] as num).toDouble();
      // the shortest-distance route, drawn beside it for comparison
      List<Offset>? mPts;
      String mInfo = '';
      final m = v['metric'] as Map<String, dynamic>?;
      if (m != null) {
        mPts = [
          for (final c in (m['coords'] as List))
            res.mercLocal((c[1] as num).toDouble(), (c[0] as num).toDouble()),
        ];
        final mLen = (m['length_m'] as num).toDouble();
        final mTurns = (m['turns'] as num).toDouble();
        mInfo =
            '\nshortest distance (grey): ${(mLen / 1000).toStringAsFixed(2)} km'
            ' but ${mTurns.toStringAsFixed(1)} turns';
      }
      setState(() {
        routePts = pts;
        metricPts = mPts;
        depthVals = null;
        routeFrom = null;
        routeInfo =
            'simplest route: ${turns.toStringAsFixed(1)} turns'
            ' (${(v['degrees'] as num).round()} deg) - '
            '${(len / 1000).toStringAsFixed(2)} km - ${v['steps']} segments$mInfo';
      });
    } catch (e) {
      _snack('$e');
      setState(() => routeFrom = null);
    } finally {
      if (mounted) setState(() => tracing = false);
    }
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  void _handleTap(Offset screenPos) {
    if (_sketchMode != null) {
      final fit = _NetworkPainter.fitFor(res, _mapSize);
      final local = fit.fromCanvas(_transform.toScene(screenPos));
      setState(() => _sketchLocalPts.add(local));
      return;
    }
    if (pathMode != null) {
      _pathTap(screenPos);
      return;
    }
    final scene = _transform.toScene(screenPos);
    final fit = _NetworkPainter.fitFor(res, _mapSize);
    SegmentResult? best;
    var bestD = 14.0 / _transform.value.getMaxScaleOnAxis();
    // buffer segments are tappable too — inspecting how values decay toward
    // the fetch boundary is the point of showing them (P2)
    for (final s in res.segments) {
      for (var i = 0; i + 1 < s.pts.length; i++) {
        final a = fit.toCanvas(s.pts[i]);
        final b = fit.toCanvas(s.pts[i + 1]);
        final d = _distToSeg(scene, a, b);
        if (d < bestD) {
          bestD = d;
          best = s;
        }
      }
    }
    setState(() => selected = best);
    // P29 card 1: the street the analyst thinks is most connected
    final t = _tut;
    if (best != null && t != null && !t.done && t.card.screen.awaitGuess) {
      t.setGuess(res.segments.indexOf(best));
    }
  }

  double _distToSeg(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.distanceSquared;
    if (len2 == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  // ---------- compact portrait ----------

  Widget _buildCompact(BuildContext context) {
    // Phone layout. The top carries only what you READ - which measure, at what
    // radius. Everything you PRESS lives in a bar along the bottom, inside
    // thumb reach: six controls in the top row overflowed the screen and pushed
    // Export, the one action with a real consequence, off the right edge.
    // the bar plus whatever the device reserves for its home indicator: things
    // that sit "above the bar" have to clear both
    const barH = 62.0;
    final barTotal = barH + MediaQuery.of(context).padding.bottom;
    return Stack(
      children: [
        Positioned.fill(child: _anchor('map', _map())),
        SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    const BackHome(),
                    const SizedBox(width: 8),
                    // five measures beside two buttons is wider than a small phone:
                    // the toggle shrinks to fit rather than overflow
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _anchor('measures', _segmented()),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _anchor(
                'radii',
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final r in res.radii)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _chip(
                            'R$r',
                            r == radius,
                            () => setState(() => radius = r),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // frames & live circle focus, when active or zoomed
              ValueListenableBuilder<Matrix4>(
                valueListenable: _transform,
                builder: (context, _, _) {
                  final canFreeze =
                      (circleFocus || _isZoomedIn) && !_isAtActiveFrame;
                  if (!circleFocus && !canFreeze && frames.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          if (circleFocus)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _circleFocusChip(),
                            ),
                          if (canFreeze)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _freezeViewChip(),
                            ),
                          for (final f in frames)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _frameChip(f),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        Positioned(
          left: 14,
          bottom: (selected == null
                  ? (legendOpen ? barTotal + 58 : barTotal + 12)
                  : barTotal + 162) +
              (pathMode != null && routeInfo.isNotEmpty ? 54 : 0),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: legendOpen
                  ? MediaQuery.sizeOf(context).width - 28.0
                  : math.max(150.0, MediaQuery.sizeOf(context).width - 205.0),
            ),
            child: _anchor('legend', _legend()),
          ),
        ),
        Positioned(
          right: 12,
          bottom: (selected == null ? barTotal + 12 : barTotal + 162) +
              (pathMode != null && routeInfo.isNotEmpty ? 54 : 0),
          child: _anchor('satellite', _satSlider(width: 104)),
        ),
        if (!legendOpen)
          Positioned(
            right: 12,
            bottom: (selected == null ? barTotal + 62 : barTotal + 212) +
                (pathMode != null && routeInfo.isNotEmpty ? 54 : 0),
            child: _locateButton(),
          ),
        if (!legendOpen)
          Positioned(
            left: 12,
            right: 64,
            bottom: (selected == null ? barTotal + 62 : barTotal + 212) +
                (pathMode != null && routeInfo.isNotEmpty ? 54 : 0),
            child: _attribution(),
          ),
        if (selected != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: barTotal,
            child: _detailSheet(selected!),
          ),
        if (pathMode != null && routeInfo.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            bottom: selected == null ? barTotal + 8 : barTotal + 168,
            child: _pathBanner(),
          ),
        if (_activeDelta != null)
          Positioned(
            left: 12,
            top: MediaQuery.paddingOf(context).top + 64,
            child: DeltaComparisonCard(
              delta: _activeDelta!,
              viewMode: _deltaViewMode,
              onViewModeChanged: (m) => setState(() => _deltaViewMode = m),
              onSelectSegment: (seg) => setState(() => selected = seg),
              onClose: () => setState(() => _compareBaseline = null),
            ),
          ),
        if (_sketchMode != null || _pendingProposalEdits.isNotEmpty)
          Positioned(
            left: 12,
            right: 12,
            bottom: barTotal + 8,
            child: _sketchToolbar(),
          ),
        // last, so nothing can cover it: the actions stay reachable even with a
        // street selected and its detail sheet open
        Positioned(left: 0, right: 0, bottom: 0, child: _actionBar()),
        if (recomputing) _recomputeOverlay(),
        if (_tutOn) _tutorialLayer(false),
      ],
    );
  }

  // ---------- wide: docked sidebar (mockup 05) ----------

  Widget _buildWide(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final sidebarW = math.min(380.0, math.max(312.0, w * 0.32));
    return SafeArea(
      child: Row(
        children: [
          SizedBox(
            width: sidebarW,
            child: Container(
              decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: _border)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const BackHome(),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Tooltip(
                                          message: 'Proposal Studio (Sketch, Clear Site, Import CAD/GIS, Δ Compare)',
                                          child: _circleButton(
                                            Icons.edit_road,
                                            _showProposalStudioSheet,
                                            active: _sketchMode != null ||
                                                _compareBaseline != null,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Tooltip(
                                          message: 'Field Gate Counter & Live R² Validation',
                                          child: _circleButton(
                                            Icons.directions_walk,
                                            _showGateCounterSheet,
                                            active: _fieldGates.isNotEmpty,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Tooltip(
                                          message: showNames
                                              ? 'Hide street names'
                                              : 'Show street names',
                                          child: _circleButton(
                                            showNames
                                                ? Icons.label
                                                : Icons.label_off,
                                            () => setState(
                                              () => showNames = !showNames,
                                            ),
                                            active: showNames,
                                          ),
                                        ),
                                        if (widget.onReRun != null ||
                                            widget.onMovePin != null) ...[
                                          const SizedBox(width: 6),
                                          Tooltip(
                                            message: 'Re-run or adjust study',
                                            child: _circleButton(
                                              Icons.history,
                                              _showRerunSheet,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 6),
                                        _exportButton(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            (widget.studyName?.trim() ?? '').isEmpty
                                ? 'Study results'
                                : widget.studyName!.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w600,
                              color: _text,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                widget.place,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'IBMPlexMono',
                                  color: _dim,
                                ),
                              ),
                              if (res.isPedestrian) _walkableBadge(),
                              if (_splitCurvedRoads) _splitCurvesBadge(),
                            ],
                          ),
                          const SizedBox(height: 16),
                          // scales down rather than overflow a tablet's
                          // narrower sidebar, as the phone's top bar does
                          SizedBox(
                            width: double.infinity,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: _anchor('measures', _segmented()),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Radius',
                            style: TextStyle(fontSize: 13, color: _dim),
                          ),
                          const SizedBox(height: 8),
                          _anchor(
                            'radii',
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final r in res.radii)
                                  _chip(
                                    'R$r',
                                    r == radius,
                                    () => setState(() => radius = r),
                                  ),
                              ],
                            ),
                          ),
                          // Route and depth (§8.5) on a wide screen too:
                          // until P29 they lived only in the phone's bottom
                          // bar, so on iPad and Mac they could not be reached.
                          if (routeReady || widget.onPrepareRoute != null) ...[
                            const SizedBox(height: 16),
                            const Text(
                              'Trace',
                              style: TextStyle(fontSize: 13, color: _dim),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                _pathButton('route', Icons.alt_route),
                                const SizedBox(width: 8),
                                _anchor(
                                  'depth',
                                  _pathButton('depth', Icons.blur_on),
                                ),
                              ],
                            ),
                            if (pathMode != null && routeInfo.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                routeInfo,
                                key: const ValueKey('results-route-info'),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: _text,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                          const SizedBox(height: 16),
                          const Text(
                            'Frames',
                            style: TextStyle(fontSize: 13, color: _dim),
                          ),
                          const SizedBox(height: 8),
                          ValueListenableBuilder<Matrix4>(
                            valueListenable: _transform,
                            builder: (context, _, _) {
                              final canFreeze = (circleFocus || _isZoomedIn) &&
                                  !_isAtActiveFrame;
                              final liveR = _liveCircleRadiusM();
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      _circleFocusChip(),
                                      if (canFreeze) _freezeViewChip(),
                                      for (final f in frames) _frameChip(f),
                                      _addFrameChip(),
                                    ],
                                  ),
                                  if (circleFocus && liveR > 0) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      'Circle focus: r = ${_distance(liveR)} — zoom & pan, then Freeze view for PDF',
                                      key: const ValueKey('circle-focus-note'),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF9AD5FF),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                          if (isRegion) ...[
                            const SizedBox(height: 6),
                            Text(
                              _regionNote,
                              key: const ValueKey('region-note'),
                              style: const TextStyle(fontSize: 11, color: _dim),
                            ),
                          ],
                          if ((circleFocus || activeFrame?.clip != null) &&
                              widget.studyM != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              'Values valid within ${_distance(widget.studyM!)} of the pin',
                              style: const TextStyle(fontSize: 11, color: _dim),
                            ),
                          ],
                          const SizedBox(height: 16),
                          _anchor('legend', _legendRows()),
                          const SizedBox(height: 10),
                          _anchor('satellite', _satSlider(width: 170)),
                          const SizedBox(height: 12),
                          _foregroundFilter(),
                          const SizedBox(height: 12),
                          if (selected != null) _detailCard(selected!),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.only(top: 8),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: _border)),
                    ),
                    child: Row(
                      children: [
                        TextButton.icon(
                          key: const ValueKey('results-cleanup-report'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: _showCleaningSheet,
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 15,
                            color: _dim,
                          ),
                          label: const Text(
                            'Cleanup report',
                            style: TextStyle(fontSize: 12, color: _text),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${_thousandsInt(res.inStudyCount)} segs · '
                            '${res.isPedestrian ? 'Walkable' : 'Vehicular'}'
                            '${gates.isNotEmpty ? ' · ${gates.length} gates' : ''}',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: _dim,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ClipRect(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Container(color: _bg, child: _anchor('map', _map())),
                  ),
                  if (_activeDelta != null)
                    Positioned(
                      left: 14,
                      top: 14,
                      child: DeltaComparisonCard(
                        delta: _activeDelta!,
                        viewMode: _deltaViewMode,
                        onViewModeChanged: (m) =>
                            setState(() => _deltaViewMode = m),
                        onSelectSegment: (seg) =>
                            setState(() => selected = seg),
                        onClose: () => setState(() => _compareBaseline = null),
                      ),
                    ),
                  if (_sketchMode != null || _pendingProposalEdits.isNotEmpty)
                    Positioned(
                      left: 14,
                      bottom: 44,
                      child: _sketchToolbar(),
                    ),
                  Positioned(
                    right: 12,
                    bottom: 34,
                    child: _locateButton(labelled: true),
                  ),
                  Positioned(left: 12, right: 10, bottom: 8, child: _attribution()),
                  if (recomputing) _recomputeOverlay(),
                  if (_tutOn) _tutorialLayer(true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _sharing = false;

  /// The phone action bar: everything you press, within thumb reach.
  ///
  /// Export is a labelled button rather than another icon. It is the action you
  /// reach for at the end of a session and the only one that produces something
  /// you keep, so it should not be the smallest, furthest target on screen.
  Widget _actionBar() => Container(
    decoration: const BoxDecoration(
      color: Color(0xF2141A20),
      border: Border(top: BorderSide(color: _border)),
    ),
    child: SafeArea(
      top: false,
      child: SizedBox(
        height: 62,
        child: Row(
          children: [
            // label/filter/route/depth/re-run together (every optional
            // button on, the case a "Run as…" sibling's own screen and any
            // study opened from the Library with routing both reach) no
            // longer reliably fits a narrow phone beside Export — scrolls
            // instead of overflowing, the same fix the Regions card needed.
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    const SizedBox(width: 11),
                    _circleButton(
                      showNames ? Icons.label : Icons.label_off,
                      () => setState(() => showNames = !showNames),
                      active: showNames,
                    ),
                    const SizedBox(width: 7),
                    _circleButton(
                      Icons.adjust,
                      _toggleCircleFocus,
                      onLongPress: _freezeCurrentView,
                      active:
                          circleFocus || activeFrame?.clip == FrameClip.circle,
                    ),
                    const SizedBox(width: 7),
                    _circleButton(
                      threshold == null
                          ? Icons.filter_alt_outlined
                          : Icons.filter_alt,
                      _showFilterSheet,
                      onLongPress: _toggleForeground,
                      active: threshold != null,
                    ),
                    if (routeReady || widget.onPrepareRoute != null) ...[
                      const SizedBox(width: 7),
                      _pathButton('route', Icons.alt_route),
                      const SizedBox(width: 7),
                      _anchor('depth', _pathButton('depth', Icons.blur_on)),
                    ],
                    if (widget.onReRun != null || widget.onMovePin != null) ...[
                      const SizedBox(width: 7),
                      _circleButton(Icons.history, _showRerunSheet),
                    ],
                    const SizedBox(width: 7),
                    _circleButton(
                      Icons.edit_road,
                      _showProposalStudioSheet,
                      active: _sketchMode != null || _compareBaseline != null,
                    ),
                    const SizedBox(width: 7),
                    _circleButton(
                      Icons.directions_walk,
                      _showGateCounterSheet,
                      active: _fieldGates.isNotEmpty,
                    ),
                    const SizedBox(width: 7),
                    _cleanupButton(),
                  ],
                ),
              ),
            ),
            _exportButton(),
            const SizedBox(width: 11),
          ],
        ),
      ),
    ),
  );

  /// v1.3a / v1.3b / v1.4a: Proposal Studio menu (Sketch, Clear Site, Import CAD/GIS, Δ Compare).
  Future<void> _showProposalStudioSheet() async {
    final comparable = listComparableStudies(appDocs, _studyId);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          border: Border(top: BorderSide(color: _border)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              const ListTile(
                title: Text(
                  'Proposal Studio & Delta Compare (v1.3–v1.4)',
                  style: TextStyle(color: _text, fontWeight: FontWeight.w700),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.gesture, color: Color(0xFFF2C94C)),
                title: const Text('Sketch Proposed Street',
                    style: TextStyle(color: _text)),
                subtitle: const Text(
                  'Tap points on the map to draw new streets; auto-stitches into OSM',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'draw_street'),
              ),
              ListTile(
                leading: const Icon(Icons.layers_clear, color: Color(0xFFE63946)),
                title: const Text('Clear Site Parcel (Polygon Eraser)',
                    style: TextStyle(color: _text)),
                subtitle: const Text(
                  'Tap a redevelopment site boundary to clear existing interior streets',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'clear_polygon'),
              ),
              ListTile(
                leading: const Icon(Icons.upload_file, color: Color(0xFF3FB3C6)),
                title: const Text('Import Drawing (.geojson / .dxf)',
                    style: TextStyle(color: _text)),
                subtitle: const Text(
                  'Import CAD or GIS masterplan linework with layer picker & auto-stitch',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'import'),
              ),
              ListTile(
                leading: const Icon(Icons.compare_arrows, color: Color(0xFF7BE38B)),
                title: Text(
                  comparable.isEmpty
                      ? 'Compare Before / After (Δ Map)'
                      : 'Compare Before / After (${comparable.length} study ready)',
                  style: const TextStyle(color: _text),
                ),
                subtitle: Text(
                  comparable.isEmpty
                      ? 'Run a sketched or imported Alternate first to compare Δ'
                      : 'Overlay Blue/Grey/Red change map against baseline or alternate',
                  style: const TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'compare'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'draw_street' || action == 'clear_polygon') {
      setState(() {
        pathMode = null;
        selected = null;
        _sketchMode = action;
        _sketchLocalPts.clear();
      });
      _snack(action == 'draw_street'
          ? 'Tap street points on the map, then tap Finish Street'
          : 'Tap 3+ corners around the site parcel, then tap Close Parcel');
    } else if (action == 'import') {
      final imported = await showModalBottomSheet<DrawingImportResult>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => DrawingImportSheet(
          anchorLat: res.pinLat,
          anchorLon: res.pinLon,
        ),
      );
      if (imported == null || imported.edits.isEmpty || !mounted) return;
      if (imported.runAsAlternate) {
        await _runCreateAlternate(imported.alternateLabel, imported.edits);
      } else {
        final merged = [...loadEdits(appDocs, _studyId), ...imported.edits];
        saveEdits(appDocs, _studyId, merged);
        _snack('Imported ${imported.edits.length} street edit(s) — recomputing…');
        await _runRerun(const RecomputeAll());
      }
    } else if (action == 'compare') {
      await _pickCompareBaseline(comparable);
    }
  }

  Future<void> _pickCompareBaseline(
    List<({String id, String name, String dir, bool isBaseline})> candidates,
  ) async {
    if (candidates.isEmpty) {
      _snack('No sibling baseline or alternate at this site yet — sketch or import a proposal first.');
      return;
    }
    final picked = await showModalBottomSheet<({String id, String name, String dir, bool isBaseline})>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          border: Border(top: BorderSide(color: _border)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Compare Current Study Against…',
                  style: TextStyle(color: _text, fontWeight: FontWeight.w700),
                ),
              ),
              for (final c in candidates)
                ListTile(
                  leading: Icon(
                    c.isBaseline ? Icons.flag_outlined : Icons.compare_arrows,
                    color: c.isBaseline
                        ? const Color(0xFF7BE38B)
                        : const Color(0xFF3FB3C6),
                  ),
                  title: Text(c.name, style: const TextStyle(color: _text)),
                  subtitle: Text(
                    c.isBaseline ? 'Parent baseline study' : c.id,
                    style: const TextStyle(color: _dim, fontSize: 11),
                  ),
                  onTap: () => Navigator.pop(ctx, c),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    try {
      final meta = readStudyMeta(picked.dir);
      final lat = (meta?['lat'] as num?)?.toDouble() ?? res.pinLat;
      final lon = (meta?['lon'] as num?)?.toDouble() ?? res.pinLon;
      final variant = (meta?['graph_variant'] as String?) ?? res.graphVariant;
      final binFile = File('${picked.dir}/results.bin');
      final StudyResults loaded;
      if (binFile.existsSync()) {
        loaded = StudyResults.parseBin(
          await binFile.readAsBytes(),
          lat,
          lon,
          graphVariant: variant,
        );
      } else {
        loaded = await parseStudyFileBg(
          '${picked.dir}/engine_out.json',
          lat,
          lon,
          graphVariant: variant,
        );
      }
      if (!mounted) return;
      setState(() {
        _compareBaseline = loaded;
        _compareBaselineName = picked.name;
        _deltaViewMode = 'delta';
      });
    } catch (e) {
      _snack('Could not load comparison study: $e');
    }
  }

  Future<void> _showGateCounterSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => GateCounterSheet(
        results: res,
        studyDir: _studyDir,
        activeMeasureKey: key,
        initialSegment: selected,
        initialGates: _fieldGates,
        onGatesChanged: (updated) {
          if (mounted) setState(() => _fieldGates = updated);
        },
      ),
    );
  }

  void _commitCurrentSketch() {
    final mode = _sketchMode;
    if (mode == null) return;
    final minPts = mode == 'clear_polygon' ? 3 : 2;
    if (_sketchLocalPts.length < minPts) {
      _snack('Tap at least $minPts points on the map first');
      return;
    }
    final llPts = [
      for (final p in _sketchLocalPts)
        () {
          final (la, lo) = res.latLonFromLocal(p);
          return [la, lo];
        }(),
    ];
    final edit = mode == 'clear_polygon'
        ? NetEdit.clearPolygon(llPts, name: 'Cleared parcel')
        : NetEdit.drawStreet(
            llPts,
            name: 'Proposed street ${_pendingProposalEdits.length + 1}',
          );
    setState(() {
      _pendingProposalEdits.add(edit);
      _sketchLocalPts.clear();
      _sketchMode = null;
    });
  }

  Future<void> _runCreateAlternate(String label, List<NetEdit> extraEdits) async {
    if (recomputing) return;
    final prevResults = res;
    final prevName = (widget.studyName?.trim().isNotEmpty ?? false)
        ? widget.studyName!.trim()
        : 'Baseline';
    setState(() {
      recomputing = true;
      recomputeProgress = 'Creating Alternate "$label"…';
    });
    try {
      final created = await createAlternateStudy(
        _studyDir,
        appDocs,
        label: label,
        extraEdits: extraEdits,
        onProgress: (d, t) {
          if (mounted && t > 0) {
            setState(() => recomputeProgress = 'Alternate: ${(d * 100 / t).floor()}%');
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _pendingProposalEdits.clear();
        _sketchLocalPts.clear();
        _sketchMode = null;
        res = created.results;
        _compareBaseline = prevResults;
        _compareBaselineName = prevName;
        _deltaViewMode = 'delta';
      });
      _snack('Alternate "$label" complete — showing Δ (After − Before)');
    } catch (e) {
      _snack('Alternate failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          recomputing = false;
          recomputeProgress = '';
        });
      }
    }
  }

  Widget _sketchToolbar() {
    final isClear = _sketchMode == 'clear_polygon';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF2C94C).withValues(alpha: 0.65)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            isClear ? Icons.layers_clear : Icons.gesture,
            color: const Color(0xFFF2C94C),
            size: 16,
          ),
          Text(
            _sketchMode != null
                ? '${isClear ? "Clear Site" : "Sketch Street"} (${_sketchLocalPts.length} pts)'
                : '${_pendingProposalEdits.length} proposal edit(s) queued',
            style: const TextStyle(
              color: _text,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (_sketchMode != null && _sketchLocalPts.isNotEmpty)
            TextButton(
              onPressed: () => setState(() => _sketchLocalPts.removeLast()),
              child: const Text('Undo', style: TextStyle(color: _dim, fontSize: 12)),
            ),
          if (_sketchMode != null)
            FilledButton(
              onPressed: _commitCurrentSketch,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF2C94C),
                foregroundColor: _bg,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
              ),
              child: Text(
                isClear ? 'Close Parcel' : 'Finish Street',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          if (_sketchMode == null && _pendingProposalEdits.isNotEmpty) ...[
            OutlinedButton(
              onPressed: () => setState(() => _sketchMode = 'draw_street'),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: _border),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
              ),
              child: const Text('+ Street',
                  style: TextStyle(color: _text, fontSize: 12)),
            ),
            FilledButton(
              onPressed: () => _runCreateAlternate(
                'Proposal',
                List<NetEdit>.of(_pendingProposalEdits),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF3FB3C6),
                foregroundColor: _bg,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
              ),
              child: const Text('Run Alternate (Δ)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ],
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.close, color: _dim, size: 18),
            onPressed: () => setState(() {
              _sketchMode = null;
              _sketchLocalPts.clear();
              _pendingProposalEdits.clear();
            }),
          ),
        ],
      ),
    );
  }

  Widget _exportButton() => InkWell(
    onTap: _sharing ? null : _showShareMenu,
    borderRadius: BorderRadius.circular(21),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: _sharing ? _surface : _text,
        border: Border.all(color: _sharing ? _border : _text),
        borderRadius: BorderRadius.circular(21),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _sharing ? Icons.hourglass_top : Icons.ios_share,
            size: 16,
            color: _sharing ? _dim : _bg,
          ),
          const SizedBox(width: 6),
          Text(
            _sharing ? 'Working' : 'Export',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: _sharing ? _dim : _bg,
            ),
          ),
        ],
      ),
    ),
  );

  void _showShareMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.folder_zip_outlined, color: _text),
                title: const Text(
                  'Study bundle (zip)',
                  style: TextStyle(color: _text, fontSize: 15),
                ),
                subtitle: const Text(
                  'CSV, GeoJSON, cleaning log, manifest',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _shareBundle();
                },
              ),
              ListTile(
                key: const ValueKey('export-qgis-package'),
                leading: const Icon(Icons.map_outlined, color: _text),
                title: const Text(
                  'QGIS package (zip)',
                  style: TextStyle(color: _text, fontSize: 15),
                ),
                subtitle: const Text(
                  'Ready-to-open .qgs project, styled NACH/NAIN layers, GeoJSON & CSV',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _exportQgisPackage();
                },
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined, color: _text),
                title: const Text(
                  'Save this view as a frame',
                  style: TextStyle(color: _text, fontSize: 15),
                ),
                subtitle: const Text(
                  'A named view to come back to, and to export',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _saveFrame();
                },
              ),
              ListTile(
                leading: const Icon(Icons.image_outlined, color: _text),
                title: const Text(
                  'Picture of a frame (JPEG or PNG)',
                  style: TextStyle(color: _text, fontSize: 15),
                ),
                subtitle: const Text(
                  'A page of the atlas for exactly this area',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _exportPicture();
                },
              ),
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined, color: _text),
                title: const Text(
                  'Atlas PDF',
                  style: TextStyle(color: _text, fontSize: 15),
                ),
                subtitle: const Text(
                  'A4 landscape - full study, current circle focus, or a frozen view',
                  style: TextStyle(color: _dim, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _shareAtlas();
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareBundle() async {
    setState(() => _sharing = true);
    try {
      final docs = appDocs;
      final id = _studyId;
      await shareExportBundle(
        docs,
        exportLabel(widget.studyName, id),
        origin: shareAnchor(context),
        studyDir: '$docs/studies/$id',
        title: _title,
        deliver: _deliver,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _exportQgisPackage() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final meta = readStudyMeta(_studyDir) ?? const {};
      final rawName = (widget.studyName?.trim().isNotEmpty ?? false)
          ? widget.studyName!.trim()
          : ((meta['name'] as String?)?.trim().isNotEmpty ?? false)
              ? (meta['name'] as String).trim()
              : _title;
      final safe = fileSafe(rawName).isEmpty
          ? exportLabel(widget.studyName, _studyId)
          : fileSafe(rawName);
      final outDir = Directory('$appDocs/exports')..createSync(recursive: true);
      final zipPath = '${outDir.path}/${safe}_qgis.zip';
      await exportQgisPackage(
        results: res,
        outZipPath: zipPath,
        studyName: rawName,
        studyDir: _studyDir,
        studyM: widget.studyM,
        isRegion: isRegion,
        splitCurvedRoads: _splitCurvedRoads,
        nainFormula: _nainFormula,
        activeMeasure: measure,
        activeRadius: radius,
        deltaComparison: _activeDelta,
      );
      if (!mounted) return;
      await _deliver(
        zipPath,
        '${safe}_qgis.zip',
        'QGIS package - $rawName',
        'application/zip',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('QGIS export failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Hand a finished file to the analyst in the way the platform expects.
  ///
  /// On a phone that is the share sheet. On a Mac it is a save panel: the
  /// app is sandboxed, so a file written to its container is somewhere the
  /// analyst cannot reasonably find, and a share sheet is not how anyone
  /// expects to get a 200 MB PDF off a desktop.
  Future<void> _deliver(
    String path,
    String suggested,
    String subject,
    String mime,
  ) async {
    if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
      final ext = switch (mime) {
        'application/pdf' => 'pdf',
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        _ => 'zip',
      };
      final loc = await getSaveLocation(
        suggestedName: suggested,
        acceptedTypeGroups: [
          XTypeGroup(label: ext.toUpperCase(), extensions: [ext]),
        ],
      );
      if (loc == null) return; // cancelled — not an error
      await File(path).copy(loc.path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text('Saved to ${loc.path}'),
          ),
        );
      }
      return;
    }
    await Share.shareXFiles(
      [XFile(path, mimeType: mime)],
      subject: subject,
      // iPad presents this as a popover and throws without an anchor
      sharePositionOrigin: shareAnchor(context),
    );
  }

  /// A frame as a picture laid out like an atlas page (P14): this view, a
  /// saved frame, or every frame at once; JPEG (default) or PNG; 2048, 3000
  /// or 4096 pixels wide.
  Future<void> _exportPicture() async {
    final here = _viewAsFrame('This view', activeFrame?.clip);
    final picked = await showDialog<(List<StudyFrame>, SheetFormat, int)>(
      context: context,
      builder: (ctx) {
        var which = activeFrame?.name ?? here.name;
        var format = SheetFormat.jpeg;
        var width = 3000;
        return StatefulBuilder(
          builder: (ctx, setD) => AlertDialog(
            backgroundColor: _surface,
            title: const Text(
              'Picture of a frame',
              style: TextStyle(color: _text, fontSize: 17),
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Which',
                      style: TextStyle(fontSize: 12.5, color: _dim),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip(
                          here.name,
                          which == here.name,
                          () => setD(() => which = here.name),
                        ),
                        for (final f in frames)
                          _chip(
                            f.name,
                            which == f.name,
                            () => setD(() => which = f.name),
                          ),
                        if (frames.length > 1)
                          _chip(
                            'All ${frames.length} frames',
                            which == '*',
                            () => setD(() => which = '*'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Format',
                      style: TextStyle(fontSize: 12.5, color: _dim),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip(
                          'JPEG',
                          format == SheetFormat.jpeg,
                          () => setD(() => format = SheetFormat.jpeg),
                        ),
                        _chip(
                          'PNG',
                          format == SheetFormat.png,
                          () => setD(() => format = SheetFormat.png),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Width',
                      style: TextStyle(fontSize: 12.5, color: _dim),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final w in sheetWidths)
                          _chip('$w px', width == w, () => setD(() => width = w)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Laid out as a page of the atlas - title, legend, scale bar, '
                      'north arrow, attribution - with the measure, radius and '
                      'filter each frame was saved with.',
                      style: TextStyle(fontSize: 11.5, color: _dim, height: 1.4),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: _dim)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, (
                  which == '*'
                      ? frames
                      : which == here.name
                      ? [here]
                      : frames.where((f) => f.name == which).toList(),
                  format,
                  width,
                )),
                child: const Text('Export', style: TextStyle(color: _text)),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    final (targets, format, width) = picked;
    setState(() => _sharing = true);
    final written = <String>[];
    try {
      final data = await loadSheetData(_studyDir, res.pinLat, res.pinLon);
      final meta = readStudyMeta(_studyDir) ?? const {};
      final name = (widget.studyName?.trim().isNotEmpty ?? false)
          ? widget.studyName!.trim()
          : (meta['name'] as String?)?.trim();
      final osm = (meta['osm_timestamp'] as String?)?.split('T').first;
      final names = [for (final seg in res.segments) seg.name];
      final outDir = Directory('$appDocs/exports')..createSync(recursive: true);
      final exportStamp = formatExportDateTime(DateTime.now());
      final analystName = UserProfile.loadCurrent()?.fullName;
      for (final f in targets) {
        final spec = SheetSpec(
          frame: f,
          studyName: name,
          pinLat: res.pinLat,
          pinLon: res.pinLon,
          studyM: widget.studyM,
          regionBandM: isRegion ? _regionBandM : null,
          nainFormula: _nainFormula,
          motorwaysOut: _motorwaysOut,
          splitCurvedRoads: _splitCurvedRoads,
          isPedestrian: res.isPedestrian,
          satOpacity: satOpacity,
          date: exportStamp,
          analystName: analystName,
          osmDate: (osm == null || osm == 'unknown') ? null : osm,
          engineBuild: (meta['engine_build'] as num?)?.toInt(),
        );
        final tiles = await loadSheetTiles(spec, data, width, '$appDocs/tiles');
        try {
          final bytes = await renderSheet(
            spec,
            data,
            tiles,
            width,
            format,
            names: names,
          );
          final path = '${outDir.path}/${spec.fileName(width, format)}';
          File(path).writeAsBytesSync(bytes);
          written.add(path);
        } finally {
          for (final t in tiles) {
            t.image.dispose();
          }
        }
      }
      if (!mounted || written.isEmpty) return;
      final mime = format == SheetFormat.png ? 'image/png' : 'image/jpeg';
      if (written.length == 1) {
        await _deliver(
          written.single,
          written.single.split('/').last,
          'Space syntax - ${targets.single.name}',
          mime,
        );
      } else if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
        // every frame into one folder the analyst picks
        final dir = await getDirectoryPath(confirmButtonText: 'Save here');
        if (dir == null) return;
        for (final p in written) {
          await File(p).copy('$dir/${p.split('/').last}');
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 6),
              content: Text('${written.length} pictures saved to $dir'),
            ),
          );
        }
      } else {
        await Share.shareXFiles(
          [for (final p in written) XFile(p, mimeType: mime)],
          subject: 'Space syntax frames',
          sharePositionOrigin: shareAnchor(context),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Count segments overlapping [f]'s A4 landscape map frame so the Atlas PDF
  /// chooser shows an accurate segment count and file-size estimate when zoomed in.
  int _countSegmentsInFrame(StudyFrame f) {
    final k = _groundPerDisplay;
    final c = res.mercLocal(f.lat, f.lon);
    final dM = math.min(f.widthM, f.heightM);
    var vw = (f.clip == FrameClip.circle ? dM : f.widthM) / k;
    var vh = (f.clip == FrameClip.circle ? dM : f.heightM) / k;
    const frameAspect = 746.0 / 500.0;
    if (vw / vh < frameAspect) {
      vw = vh * frameAspect;
    } else {
      vh = vw / frameAspect;
    }
    vw /= 0.96;
    vh /= 0.96;
    final x0 = c.dx - vw / 2, x1 = c.dx + vw / 2;
    final y0 = c.dy - vh / 2, y1 = c.dy + vh / 2;
    var count = 0;
    for (final s in res.segments) {
      if (s.pts.isEmpty) continue;
      var minX = double.infinity, minY = double.infinity;
      var maxX = -double.infinity, maxY = -double.infinity;
      for (final p in s.pts) {
        if (p.dx < minX) minX = p.dx;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dy > maxY) maxY = p.dy;
      }
      if (maxX >= x0 && minX <= x1 && maxY >= y0 && minY <= y1) count++;
    }
    return math.max(1, count);
  }

  Future<void> _shareAtlas() async {
    // Build the selectable views: full study, current live/zoomed circle view,
    // and any frozen/saved frames.
    final views = <AtlasViewOption>[
      AtlasViewOption('full', 'Full study', null, res.segments.length),
    ];
    final liveR = _liveCircleRadiusM();
    final rLabel = liveR > 0 ? 'r = ${_distance(liveR)}' : 'circle';
    if ((circleFocus || _isZoomedIn) && !_isAtActiveFrame) {
      final hereCircle = _viewAsFrame('Circle focus ($rLabel)', FrameClip.circle);
      views.add(
        AtlasViewOption(
          'here_circle',
          'Current circle ($rLabel)',
          hereCircle,
          _countSegmentsInFrame(hereCircle),
        ),
      );
      if (!circleFocus) {
        final hereRect = _viewAsFrame('Current view', null);
        views.add(
          AtlasViewOption(
            'here_rect',
            'Current view',
            hereRect,
            _countSegmentsInFrame(hereRect),
          ),
        );
      }
    }
    for (final f in frames) {
      final label = f.clip == FrameClip.circle ? 'Frozen: ${f.name}' : f.name;
      views.add(
        AtlasViewOption(
          'frame:${f.name}',
          label,
          f,
          _countSegmentsInFrame(f),
        ),
      );
    }
    final initialViewId = (activeFrame != null && _isAtActiveFrame)
        ? 'frame:${activeFrame!.name}'
        : (circleFocus || _isZoomedIn)
        ? 'here_circle'
        : activeFrame != null
        ? 'frame:${activeFrame!.name}'
        : 'full';

    // Ask before building. A metropolitan study printed at every measure and
    // radius is a PDF the builder cannot assemble - it holds the whole
    // document in memory - so the analyst sees the page count and the size
    // first, and prints the pages they actually want.
    final choice = await chooseAtlas(
      context,
      radii: res.radii,
      segments: res.segments.length,
      foregroundSetting: _foregroundSetting,
      views: views.length > 1 ? views : const [],
      initialViewId: views.length > 1 ? initialViewId : null,
    );
    if (choice == null || !mounted) return;
    final chosenFrame = choice.frame;
    setState(() => _sharing = true);
    final docsPath = appDocs;
    final studyId = _studyId;
    final fileSuffix = chosenFrame == null
        ? ''
        : '_${fileSafe(chosenFrame.name)}';
    try {
      final docs = docsPath;
      final id = studyId;
      final payload = '$docs/studies/$id/engine_out.json';
      if (!File(payload).existsSync()) {
        throw Exception('No saved study data - run Normalisation first.');
      }
      final out = '$docs/atlas_$id$fileSuffix.pdf';
      // the study's own name, and the projection it was measured in
      String? name;
      int? epsg;
      try {
        final m = jsonDecode(
          File('$docs/studies/$id/meta.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        name = (m['name'] as String?)?.trim();
        epsg = (m['epsg'] as num?)?.toInt();
      } catch (_) {}
      // Fill the frame: top up any imagery the screen never fetched, so the
      // exported map is not part-covered. The atlas still works offline -
      // whatever cannot be fetched is simply drawn from what is cached.
      const frameAspect = 746.0 / 500.0; // A4 landscape map area, points
      double vw, vh, cx, cy, baseWidth;
      if (chosenFrame == null) {
        final b = res.bounds;
        baseWidth = b.width;
        vw = b.width;
        vh = b.height;
        cx = res.pinMx + b.center.dx;
        cy = res.pinMy + b.center.dy;
      } else {
        final k = _groundPerDisplay;
        final c = res.mercLocal(chosenFrame.lat, chosenFrame.lon);
        final dM = math.min(chosenFrame.widthM, chosenFrame.heightM);
        vw = (chosenFrame.clip == FrameClip.circle ? dM : chosenFrame.widthM) / k;
        vh = (chosenFrame.clip == FrameClip.circle ? dM : chosenFrame.heightM) / k;
        baseWidth = vw;
        cx = res.pinMx + c.dx;
        cy = res.pinMy + c.dy;
      }
      if (vw / vh < frameAspect) {
        vw = vh * frameAspect;
      } else {
        vh = vw / frameAspect;
      }
      vw /= 0.96; // the painter fits at 96%
      vh /= 0.96;
      // the atlas draws at this zoom; keep in step with atlas_pdf's chooser
      final mPerPx = baseWidth / 1400.0;
      final zoom = (math.log(2 * merc.mercHalf / 256.0 / mPerPx) / math.ln2)
          .round()
          .clamp(3, esriWorldImagery.maxZoom);
      try {
        await ensureTilesForArea(
          source: esriWorldImagery,
          cacheDir: Directory('$docs/tiles'),
          minMx: cx - vw / 2,
          minMy: cy - vh / 2,
          maxMx: cx + vw / 2,
          maxMy: cy + vh / 2,
          zoom: zoom,
        );
      } catch (_) {
        // offline: fall through and use the cache
      }
      await buildAtlasPdf(
        enginePayloadPath: payload,
        lat: res.pinLat,
        lon: res.pinLon,
        place: widget.place,
        outPath: out,
        studyName: name,
        epsg: epsg,
        studyM: widget.studyM,
        regionBandM: isRegion ? _regionBandM : null,
        nainFormula: _nainFormula,
        motorwaysOut: _motorwaysOut,
        splitCurvedRoads: _splitCurvedRoads,
        isPedestrian: res.isPedestrian,
        measures: choice.measures,
        radii: choice.radii,
        foregroundSection: choice.foreground,
        foreground: _foregroundSetting,
        foregroundOnly: choice.foregroundOnly,
        frame: chosenFrame,
        analystName: UserProfile.loadCurrent()?.fullName,
        exportedAt: DateTime.now(),
        tilesDir: '$docs/tiles',
        // What is on screen is what prints. The slider is the preview: only the
        // eye can judge whether violet and indigo still separate from a
        // particular aerial, and it should judge against the real study.
        satOpacity: satOpacity,
      );
      if (!mounted) return;
      await _deliver(
        out,
        'atlas_${exportLabel(name ?? widget.studyName, id)}$fileSuffix.pdf',
        'Space syntax atlas $_title${chosenFrame == null ? '' : ' - ${chosenFrame.name}'}',
        'application/pdf',
      );
    } catch (e) {
      if (mounted) {
        // The atlas is written before it is shared, so if only the share failed
        // the file is still there. Say where, rather than leaving the analyst
        // with an exception and nothing to show for the wait.
        final built = File('$docsPath/atlas_$studyId$fileSuffix.pdf').existsSync();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(
              built
                  ? (Platform.isIOS
                        ? 'Could not open the share sheet, but the atlas was built: '
                              'Files > On My iPhone/iPad > StreetGraph > '
                              'atlas_$studyId$fileSuffix.pdf'
                        : 'Could not save, but the atlas was built at '
                              '$docsPath/atlas_$studyId$fileSuffix.pdf')
                  : '$e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Widget _pathButton(String mode, IconData icon) {
    final on = pathMode == mode;
    return InkWell(
      onTap: () async {
        // A study opened from the library has no graph in the engine yet;
        // build it on the first tap rather than refusing (L5).
        if (!on && !routeReady) {
          if (!await _prepareRoute()) return;
        }
        if (!mounted) return;
        setState(() {
          pathMode = on ? null : mode;
          routeFrom = null;
          routePts = null;
          metricPts = null;
          depthVals = null;
          selected = null;
          routeInfo = on
              ? ''
              : (mode == 'route'
                    ? 'Route - tap the street you are travelling FROM'
                    : 'Depth - tap a street to see how far every other street is in turning');
        });
      },
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: on
              ? const Color(0xFF7BE38B)
              : _surface.withValues(alpha: 0.92),
          border: Border.all(color: on ? const Color(0xFF7BE38B) : _border),
          borderRadius: BorderRadius.circular(22),
        ),
        child: preparingRoute && !on
            ? const Padding(
                padding: EdgeInsets.all(13),
                child: CircularProgressIndicator(strokeWidth: 2, color: _dim),
              )
            : Icon(icon, size: 18, color: on ? _bg : const Color(0xFFB8C2CE)),
      ),
    );
  }

  Widget _pathBanner() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF2161B22),
        border: Border.all(color: const Color(0xFF7BE38B)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          if (tracing) ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: _text),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              routeInfo,
              style: const TextStyle(fontSize: 12.5, color: _text),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _recomputeOverlay() => Positioned.fill(
    child: Container(
      color: const Color(0xB30C1015),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: _text),
            ),
            const SizedBox(height: 14),
            const Text(
              'Re-running…',
              style: TextStyle(fontSize: 13.5, color: _dim),
            ),
            if (recomputeProgress.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                recomputeProgress,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontFamily: 'IBMPlexMono',
                  color: _text,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  static String _thousandsInt(int n) {
    final s = '$n';
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String _fmtMetric(String m, double? v) {
    if (v == null || v.isNaN || !v.isFinite) return '—';
    if (m == 'NC') return _thousandsInt(v.round());
    if (m == 'CH' || m == 'TD') {
      return v >= 1000 ? _thousandsInt(v.round()) : v.toStringAsFixed(1);
    }
    return v.toStringAsFixed(3);
  }

  static String _streetTitle(SegmentResult s) {
    final n = s.name?.trim();
    if (n != null && n.isNotEmpty) return n;
    final hw = s.highway.replaceAll('_', ' ');
    return 'Unnamed $hw';
  }

  Widget _fgScopeTab(String label, bool sel, VoidCallback onTap) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(13),
    child: Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: sel ? _text : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: 12,
            fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
            color: sel ? _bg : const Color(0xFFB8C2CE),
          ),
        ),
      ),
    ),
  );

  Widget _detailCard(SegmentResult s) {
    final pct = res.percentile(s, key);
    final isBuffer = !s.inStudy;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _streetTitle(s),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _text,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isBuffer
                      ? const Color(0xFF232C36)
                      : const Color(0xFFE8A28A),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isBuffer ? 'Buffer' : '${pct.toStringAsFixed(0)}th pct',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'IBMPlexMono',
                    color: isBuffer ? _dim : _bg,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: () => setState(() => selected = null),
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(Icons.close, size: 16, color: _dim),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$key ${_fmtMetric(measure, s.values[key])} · ${s.lengthM.toStringAsFixed(0)} m',
            style: const TextStyle(
              fontSize: 12,
              fontFamily: 'IBMPlexMono',
              color: Color(0xFF9AA5B2),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              for (final r in res.radii)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'R$r',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontFamily: 'IBMPlexMono',
                        color: _dim,
                      ),
                    ),
                    Text(
                      _fmtMetric(measure, s.values['${measure}_R$r']),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontFamily: 'IBMPlexMono',
                        color: _text,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------- shared widgets ----------

  Widget _circleButton(
    IconData icon,
    VoidCallback onTap, {
    bool active = false,
    VoidCallback? onLongPress,
  }) => InkWell(
    onTap: onTap,
    onLongPress: onLongPress,
    child: Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: _surface.withValues(alpha: 0.92),
        border: Border.all(color: active ? const Color(0xFFE23B2B) : _border),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Icon(
        icon,
        size: 18,
        color: active ? const Color(0xFFE23B2B) : const Color(0xFFB8C2CE),
      ),
    ),
  );

  /// Owner call 2026-08-28 (second pass): tap opens the panel — the slider
  /// and the every-radius/this-radius choice are the feature, and hiding
  /// them behind a long-press buried it. Long-press is the quick switch,
  /// toggling the filter at the default demanding threshold.
  void _toggleForeground() => setState(() {
    if (threshold != null) {
      threshold = null;
    } else {
      final (lo, hi) = _measureRange();
      threshold = lo + (hi - lo) * 0.75;
    }
  });

  /// Phone layout has no sidebar, so the tuning panel gets a sheet of its own.
  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: _foregroundFilter(sheetSet: setSheet),
          ),
        ),
      ),
    );
  }

  Widget _segmented() => Container(
    height: 44,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: _surface.withValues(alpha: 0.92),
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(22),
    ),
    // NC / TD / CH are the raw layers (P2): the same analysis, before
    // normalisation — and they exist for the whole fetched network, so
    // the buffer is inspectable instead of cropped away.
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final m in ['NACH', 'NAIN', 'CH', 'TD', 'NC'])
          GestureDetector(
            onTap: () => setState(() => measure = m),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: m.length > 2 ? 13 : 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: m == measure ? _text : Colors.transparent,
                borderRadius: BorderRadius.circular(19),
              ),
              child: Text(
                m,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: m == measure ? _bg : _dim,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _chip(String label, bool sel, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: sel ? _text : _surface.withValues(alpha: 0.92),
        border: Border.all(color: sel ? _text : _border),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontFamily: 'IBMPlexMono',
          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
          color: sel ? _bg : const Color(0xFFB8C2CE),
        ),
      ),
    ),
  );

  Widget _satSlider({double width = 150}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: _surface.withValues(alpha: 0.9),
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message:
              'Satellite strength - also used by the printed atlas.\n'
              'Set it where the darkest streets are still readable.',
          child: Icon(
            Icons.satellite_alt,
            size: 15,
            color: satOpacity > 0.05 ? _text : _dim,
          ),
        ),
        SizedBox(
          width: width,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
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
        // The number matters because this value prints: an analyst who found
        // a setting that works for a city should be able to repeat it.
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28),
          child: Text(
            '${(satOpacity * 100).round()}',
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: satOpacity > 0.05 ? _text : _dim,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _attribution() => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (satOpacity > 0.05)
        Text(
          esriWorldImagery.attribution,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 8.5, color: _dim),
        ),
      const Text(
        'Map data (c) OpenStreetMap contributors ODbL',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 8.5, color: _dim),
      ),
    ],
  );

  void _showCleaningSheet() {
    final c = res.cleaning;
    String n(String k) => (c[k] ?? 0).toString();
    showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      // scrolls: the report is taller than a sheet's share of a phone or a
      // landscape tablet, and overflowed both
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Network cleanup',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: _text,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Automatic - fully logged in the exported bundle',
              style: TextStyle(fontSize: 12.5, color: _dim),
            ),
            const SizedBox(height: 14),
            for (final row in [
              (
                'Curved roads',
                _splitCurvedRoads
                    ? 'Split at bends (${res.isPedestrian ? "1.5" : "3"} m)'
                    : 'Continuous polylines (default)',
              ),
              ('T-junctions repaired', n('junctions_induced')),
              ('Duplicate lines removed', n('duplicates_removed')),
              ('Roundabouts simplified', n('roundabouts_collapsed')),
              if (((c['twin_pairs_merged'] ?? 0) as num) > 0)
                (
                  'Twinned carriageways merged',
                  '${n('twin_pairs_merged')} pairs',
                ),
              ('Duplicate slip roads removed', n('slip_roads_removed')),
              ('Broken ends healed', n('endpoints_healed')),
              ('Dangling ends trimmed', n('stubs_trimmed')),
              (
                'Junction clusters consolidated',
                n('junction_clusters_consolidated'),
              ),
              ('Internal edges absorbed', n('internal_edges_dropped')),
              ('Gates applied (yours)', n('gates_applied')),
              (
                'Private network excluded',
                '${(((c['private_excluded_share'] ?? 0) as num) * 100).toStringAsFixed(1)}%',
              ),
              // P33 report: only when the switch was on and left something
              // out, so a study without it reads exactly as before.
              ...motorwayLeftOutRows(c),
              // Item 7: the exclusion itself has no per-way position to mark on
              // the map (ss-core only totals it, in CleaningSummary), so it
              // shows here rather than as a cleanup-map mark.
              if (res.isPedestrian &&
                  ((c['shadow_footways_excluded_ways'] ?? 0) as num) > 0)
                (
                  'Footways excluded as sidewalk (shadowing a street)',
                  '${n('shadow_footways_excluded_ways')} ways, '
                      '${(((c['shadow_footways_excluded_len_m'] ?? 0) as num) / 1000).toStringAsFixed(1)} km',
                ),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        row.$1,
                        style: const TextStyle(fontSize: 14, color: _text),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 165),
                      child: Text(
                        row.$2,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontFamily: 'IBMPlexMono',
                          color: Color(0xFFB8C2CE),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (((c['components_kept'] ?? 1) as num) > 1) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Text(
                  '${c['components_kept']} separate walkable areas — each piece a walker '
                  'never leaves the others to cross between',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF3FB566),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              exportLocationWords(
                isAndroid: Platform.isAndroid,
                isMacOS: Platform.isMacOS,
                isDesktop:
                    Platform.isMacOS || Platform.isWindows || Platform.isLinux,
                docsPath: appDocs,
              ),
              style: TextStyle(fontSize: 11.5, color: _dim),
            ),
          ],
        ),
      ),
    );
  }

  /// Item 4: a walkable study never looks like today's vehicular one — this
  /// mark travels with the study's name wherever it is shown.
  Widget _walkableBadge() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0xFF3FB566).withValues(alpha: 0.15),
      border: Border.all(color: const Color(0xFF3FB566).withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Text(
      'WALKABLE',
      style: TextStyle(
        fontSize: 9,
        letterSpacing: 1.1,
        color: Color(0xFF3FB566),
        fontFamily: 'IBMPlexMono',
      ),
    ),
  );

  Widget _splitCurvesBadge() => Container(
    key: const ValueKey('results-split-curves-badge'),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0xFF3FB3C6).withValues(alpha: 0.15),
      border: Border.all(color: const Color(0xFF3FB3C6).withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Text(
      'SPLIT CURVES',
      style: TextStyle(
        fontSize: 9,
        letterSpacing: 1.1,
        color: Color(0xFF3FB3C6),
        fontFamily: 'IBMPlexMono',
      ),
    ),
  );

  /// The phone's floating legend: measure and radius, then the seven
  /// quantile classes with their value ranges and segment counts — the
  /// printed atlas's legend, on screen (P25). Folded to the colour bar until
  /// tapped, so it does not cover the map it explains.
  Widget _legend() => Container(
    key: const ValueKey('results-legend'),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: _surface.withValues(alpha: 0.9),
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          key: const ValueKey('results-legend-toggle'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => legendOpen = !legendOpen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      '$measure · R$radius',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'IBMPlexMono',
                        color: _dim,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    legendOpen ? Icons.expand_more : Icons.expand_less,
                    size: 14,
                    color: _dim,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (legendOpen)
                _legendRows()
              else ...[
                Container(
                  width: 120,
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    gradient: const LinearGradient(colors: _ramp),
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'tap for values',
                  style: TextStyle(
                    fontSize: 8.5,
                    color: _dim,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (res.isPedestrian) ...[
          const SizedBox(height: 4),
          const Text(
            'Walkable network',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9, color: Color(0xFF3FB566)),
          ),
        ],
        if (isRegion) ...[
          const SizedBox(height: 4),
          Text(
            _regionNote,
            key: const ValueKey('region-note'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8.5, color: _dim),
          ),
        ],
        if (activeFrame?.clip != null && widget.studyM != null) ...[
          const SizedBox(height: 4),
          Text(
            'Valid within ${_distance(widget.studyM!)} of pin',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8.5, color: _dim),
          ),
        ],
        // A sampled study must never look like an exact one, so this sits
        // on the legend, permanently, wherever choice is shown (P5 item 8).
        if (res.choiceSampled != null) ...[
          const SizedBox(height: 5),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.functions, size: 11, color: Color(0xFFE8A28A)),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  'CHOICE SAMPLED '
                  '${(((res.choiceSampled!['fraction'] as num?)?.toDouble() ?? 0) * 100).round()}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 8.5,
                    letterSpacing: 0.8,
                    fontFamily: 'IBMPlexMono',
                    color: Color(0xFFE8A28A),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    ),
  );

  /// The seven classes, highest first: swatch, value range, segment count —
  /// row for row what the atlas prints ([atlasLegendRows]).
  Widget _legendRows() {
    final rows = legendRows;
    return Column(
      key: const ValueKey('results-legend-rows'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          atlasLegendTitle,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: _dim,
          ),
        ),
        const SizedBox(height: 4),
        if (rows.isEmpty)
          const Text(
            'no values in the study area',
            style: TextStyle(fontSize: 10, color: _dim),
          ),
        for (final r in rows)
          Padding(
            key: ValueKey('results-legend-row-${r.klass}'),
            padding: const EdgeInsets.only(bottom: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 16,
                    height: 8,
                    color: r.klass == noValueClass
                        ? const Color(noValueHex)
                        : _ramp[r.klass],
                  ),
                  const SizedBox(width: 6),
                  Text(
                    r.range,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'IBMPlexMono',
                      color: _text,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${r.count}',
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontFamily: 'IBMPlexMono',
                      color: _dim,
                    ),
                  ),
                ],
              ),
            ),
          ),
        // P31: which NAIN — the formula this study's values carry
        if (measure == 'NAIN')
          Padding(
            key: const ValueKey('results-legend-nain-note'),
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              _nainFormula == nainFormulaPaper
                  ? '$nainFormulaLabel\n$nainSourceLabel'
                  : 'NAIN = NC^1.2 / (TD + 2), the formula before build 41',
              style: const TextStyle(fontSize: 8.5, color: _dim, height: 1.3),
            ),
          ),
        if (_splitCurvedRoads)
          Padding(
            key: const ValueKey('results-legend-curves-note'),
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              'Curved roads split at bends (${res.isPedestrian ? '1.5' : '3'} m)',
              style: const TextStyle(fontSize: 8.5, color: _dim, height: 1.3),
            ),
          ),
      ],
    );
  }

  /// The cleanup report's own control. It used to be the legend itself — tap
  /// the colour bar — which the legend's new values made untenable, and which
  /// the wide layout never showed at all.
  Widget _cleanupButton() => Tooltip(
    message: 'Cleanup report',
    child: _circleButton(Icons.cleaning_services_outlined, _showCleaningSheet),
  );

  Widget _detailSheet(SegmentResult s) {
    final pct = res.percentile(s, key);
    final isBuffer = !s.inStudy;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
      decoration: const BoxDecoration(
        color: Color(0xF2161B22),
        border: Border(top: BorderSide(color: _border)),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _streetTitle(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: _text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isBuffer
                      ? const Color(0xFF232C36)
                      : const Color(0xFFE8A28A),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isBuffer ? 'Buffer' : '${pct.toStringAsFixed(0)}th pct',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'IBMPlexMono',
                    color: isBuffer ? _dim : _bg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => setState(() => selected = null),
                child: const Icon(Icons.close, size: 18, color: _dim),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$key ${_fmtMetric(measure, s.values[key])} · ${s.lengthM.toStringAsFixed(0)} m · '
            '${res.isPedestrian ? 'Walkable' : 'Vehicular'}',
            style: const TextStyle(
              fontSize: 12.5,
              fontFamily: 'IBMPlexMono',
              color: Color(0xFF9AA5B2),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final r in res.radii)
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'R$r',
                          style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'IBMPlexMono',
                            color: _dim,
                          ),
                        ),
                        Text(
                          _fmtMetric(measure, s.values['${measure}_R$r']),
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: 'IBMPlexMono',
                            color: _text,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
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
      Offset(
        (local.dx - bounds.left) * scale,
        (bounds.bottom - local.dy) * scale,
      ) +
      origin;
  Offset fromCanvas(Offset canvas) {
    final c = canvas - origin;
    return Offset(bounds.left + c.dx / scale, bounds.bottom - c.dy / scale);
  }
}

class _NetworkPainter extends CustomPainter {
  final StudyResults res;
  final List<int> classes;
  final SegmentResult? selected;
  final bool showNames;
  final TransformationController transform;
  final TileProvider tiles;
  final double satOpacity;
  final List<Offset>? routePts; // traced least-angle route (§8.5)
  final List<double?>? depthVals; // angular depth per segment, or null
  final List<Offset>? metricPts; // shortest-distance route, for comparison
  final List<bool>? highlight; // foreground-network filter (§ threshold)
  final double? studyM; // effective-analysis radius, for the broken circle
  /// a frame with a clip: everything outside it is dimmed, never removed
  final StudyFrame? clipFrame;

  /// P29, tutorial only: every street uncoloured (before the measures are
  /// introduced), the street the analyst guessed, and card 7's streets.
  final bool plain;
  final int? guessIdx;
  final List<bool>? both;

  /// Live circular focus lens centred in the viewport while zooming & panning.
  final bool liveCircleFocus;

  /// Current device GPS location in pin-relative Mercator metres, if requested.
  final Offset? myLocationLocal;

  /// v1.3a: Optional Before/After Delta Comparison overlay.
  final DeltaComparison? deltaComparison;

  /// v1.3b: Recorded field gate counts (`G1..Gn`) rendered as golden map pins.
  final List<GateCount> fieldGates;

  /// v1.3a: Live multi-point sketch or clear-site polygon preview vertices.
  final List<Offset> sketchPts;
  final bool sketchClosed;

  // repaints on pinch (constant screen widths) and on tile arrival
  _NetworkPainter(
    this.res,
    this.classes,
    this.selected,
    this.showNames,
    this.transform,
    this.tiles,
    this.satOpacity, [
    this.routePts,
    this.depthVals,
    this.metricPts,
    this.highlight,
    this.studyM,
    this.clipFrame,
    this.plain = false,
    this.guessIdx,
    this.both,
    this.liveCircleFocus = false,
    this.myLocationLocal,
    this.deltaComparison,
    this.fieldGates = const [],
    this.sketchPts = const [],
    this.sketchClosed = false,
  ]) : super(repaint: Listenable.merge([transform, tiles]));

  Path _pathOf(SegmentResult s, _Fit fit) {
    final path = Path();
    for (var j = 0; j < s.pts.length; j++) {
      final p = fit.toCanvas(s.pts[j]);
      if (j == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    return path;
  }

  /// The frame's clip in scene space.
  Path? _clipPath(_Fit fit) {
    final f = clipFrame;
    final c = f?.clip;
    if (f == null || c == null) return null;
    final k = math.cos(res.pinLat * math.pi / 180);
    final centre = fit.toCanvas(res.mercLocal(f.lat, f.lon));
    final w = f.widthM / k * fit.scale, h = f.heightM / k * fit.scale;
    return switch (c) {
      FrameClip.rect =>
        Path()..addRect(Rect.fromCenter(center: centre, width: w, height: h)),
      FrameClip.circle =>
        Path()..addOval(
          Rect.fromCircle(center: centre, radius: math.min(w, h) / 2),
        ),
    };
  }

  /// Live circle focus in scene space while the analyst is zooming & panning.
  Path? _liveCirclePath(Size size) {
    if (!liveCircleFocus || size.width <= 0 || size.height <= 0) return null;
    final inv = Matrix4.inverted(transform.value);
    final view = MatrixUtils.transformRect(inv, Offset.zero & size);
    return Path()
      ..addOval(
        Rect.fromCircle(
          center: view.center,
          radius: math.min(view.width, view.height) / 2,
        ),
      );
  }

  /// The broken white circle at the study radius: everything inside was
  /// analysed with its full context; outside, values increasingly miss the
  /// network beyond the fetch edge. Making that boundary visible is what
  /// lets edge effects be read instead of suspected.
  void _paintStudyCircle(Canvas canvas, _Fit fit, double z) {
    final r = studyM;
    if (r == null || r <= 0) return;
    // ground metres -> display (web mercator) metres at the pin's latitude
    final lat = merc.latFromMercY(res.pinMy);
    final rDisp = r / math.cos(lat * math.pi / 180.0);
    final centre = fit.toCanvas(Offset.zero);
    final radiusPx = rDisp * fit.scale;
    final circle = Path()
      ..addOval(Rect.fromCircle(center: centre, radius: radiusPx));
    final paint = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..strokeWidth = 1.4 / z
      ..style = PaintingStyle.stroke;
    final dash = 9.0 / z, gap = 7.0 / z;
    for (final metric in circle.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + dash, metric.length)),
          paint,
        );
        d += dash + gap;
      }
    }
  }

  static _Fit fitFor(StudyResults res, Size size) {
    final rawB = res.bounds;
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
    // visible scene rect (the canvas is in scene space under InteractiveViewer)
    final inv = Matrix4.inverted(transform.value);
    final sceneRect = MatrixUtils.transformRect(inv, Offset.zero & size);
    final mPerScreenPx = 1.0 / (fit.scale * viewerScale);
    var zi = (math.log(2 * merc.mercHalf / 256.0 / mPerScreenPx) / math.ln2)
        .round();
    zi = zi.clamp(3, tiles.source.maxZoom);
    final t = 2 * merc.mercHalf / (1 << zi); // tile size in mercator metres
    // scene corners -> local -> absolute mercator
    final tl = res.mercOf(fit.fromCanvas(sceneRect.topLeft));
    final br = res.mercOf(fit.fromCanvas(sceneRect.bottomRight));
    final minMx = math.min(tl.dx, br.dx), maxMx = math.max(tl.dx, br.dx);
    final minMy = math.min(tl.dy, br.dy), maxMy = math.max(tl.dy, br.dy);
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
        final a = fit.toCanvas(Offset(mx0 - res.pinMx, myTop - res.pinMy));
        final b = fit.toCanvas(
          Offset(mx0 + t - res.pinMx, myTop - t - res.pinMy),
        );
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromPoints(a, b),
          paint,
        );
      }
    }
  }

  /// Streets with no value for this measure (NAIN where a street reaches
  /// nothing): neutral grey, never the lowest colour. Drawn first, so the
  /// spectrum sits on top. Follows the same rules as the coloured streets:
  /// in-study ones must pass the foreground filter; the analysed buffer is
  /// faded and thinner, and recedes with everything else when the filter is on.
  void _paintNoValue(Canvas canvas, dynamic fit, double z, bool filterOn) {
    final study = Paint()
      ..color = const Color(noValueHex)
      ..strokeWidth = 0.9 / z
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final buffer = Paint()
      ..color = const Color(noValueHex).withValues(alpha: 0.4)
      ..strokeWidth = 0.9 * 0.7 / z
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < res.segments.length; i++) {
      if (classes[i] != noValueClass) continue;
      final s = res.segments[i];
      final passes = s.inStudy && (highlight?[i] ?? true);
      final colouredBuffer = !s.inStudy && !filterOn;
      if (!passes && !colouredBuffer) continue; // drawn dim with the rest
      canvas.drawPath(_pathOf(s, fit), passes ? study : buffer);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _bg);
    final fit = fitFor(res, size);
    // screen-space stroke widths: divide by the live zoom scale
    final z = transform.value.getMaxScaleOnAxis();
    if (satOpacity > 0.01) {
      _paintTiles(canvas, size, fit, z);
    }
    // Angular-depth mode recolours the whole network from the tapped street
    // (§8.5): 0 turns = blue, deepest = red, unreachable = dim.
    if (depthVals != null && depthVals!.length == res.segments.length) {
      final finite = depthVals!.whereType<double>().toList()..sort();
      final maxD = finite.isEmpty
          ? 1.0
          : finite[(finite.length * 0.98).floor().clamp(0, finite.length - 1)];
      for (var i = 0; i < res.segments.length; i++) {
        final s = res.segments[i];
        final d = depthVals![i];
        final paint = Paint()
          ..strokeWidth = 1.6 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke
          ..color = d == null
              ? const Color(0xFF2A323C)
              : _ramp[((d / (maxD == 0 ? 1 : maxD)) * (_ramp.length - 1))
                    .clamp(0, _ramp.length - 1)
                    .round()];
        final path = Path();
        for (var j = 0; j < s.pts.length; j++) {
          final p = fit.toCanvas(s.pts[j]);
          if (j == 0) {
            path.moveTo(p.dx, p.dy);
          } else {
            path.lineTo(p.dx, p.dy);
          }
        }
        canvas.drawPath(path, paint);
      }
    } else if (deltaComparison != null) {
      // v1.3a: Diverging Before/After Delta Map (Blue relief / Slate ±5% / Red gain / Gold new)
      for (final seg in deltaComparison!.closedSegments) {
        final p = Paint()
          ..color = const Color(0xFF991B1B).withValues(alpha: 0.7)
          ..strokeWidth = 1.6 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawPath(_pathOf(seg, fit), p);
      }
      // Draw neutral segments first, then relief/gained/added on top so changes pop!
      for (final pass in const [0, 1]) {
        for (final d in deltaComparison!.segments) {
          final isNeutral = d.deltaClass == DeltaClass.unchanged;
          if ((pass == 0) != isNeutral) continue;
          final c = deltaColorFor(d);
          final w = switch (d.deltaClass) {
            DeltaClass.unchanged => 0.9,
            DeltaClass.added => 2.8,
            _ => 2.1,
          };
          final p = Paint()
            ..color = d.segment.inStudy ? c : c.withValues(alpha: 0.35)
            ..strokeWidth = w / z
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke;
          canvas.drawPath(_pathOf(d.segment, fit), p);
        }
      }
    } else if (plain) {
      final paint = Paint()
        ..color = const Color(0xFF9AA5B2)
        ..strokeWidth = 1.2 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (final s in res.segments) {
        canvas.drawPath(_pathOf(s, fit), paint);
      }
    } else {
      for (var klass = 0; klass < _ramp.length; klass++) {
        final paint = Paint()
          ..color = _ramp[klass]
          ..strokeWidth = (0.9 + klass * 0.32) / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        // With the filter on, everything below the threshold stays visible but
        // recedes: you need the discarded network as context to see the shape of
        // what survived, so this dims rather than hides.
        final dim = Paint()
          ..color = const Color(0xFF39424E).withValues(alpha: 0.5)
          ..strokeWidth = 0.7 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        // The buffer (analysed but outside the study circle) is drawn in the
        // same spectrum, faded and thinner — it was computed, so it can be
        // inspected, and how its values decay toward the fetch boundary is
        // exactly what edge effects look like (P2). The class breaks still
        // come from in-study segments only, so colours mean the same thing on
        // both sides of the broken circle.
        final buffer = Paint()
          ..color = _ramp[klass].withValues(alpha: 0.4)
          ..strokeWidth = (0.9 + klass * 0.32) * 0.7 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        final filterOn = highlight != null;
        if (klass == 0) _paintNoValue(canvas, fit, z, filterOn);
        for (var i = 0; i < res.segments.length; i++) {
          final s = res.segments[i];
          final passes = s.inStudy && (highlight?[i] ?? true);
          // buffer keeps its spectrum class unless the foreground filter is on,
          // in which case it recedes with everything else below the threshold
          final colouredBuffer = !s.inStudy && !filterOn;
          if (passes || colouredBuffer) {
            if (classes[i] != klass) continue;
          } else if (klass != 0) {
            continue;
          }
          final path = Path();
          for (var j = 0; j < s.pts.length; j++) {
            final p = fit.toCanvas(s.pts[j]);
            if (j == 0) {
              path.moveTo(p.dx, p.dy);
            } else {
              path.lineTo(p.dx, p.dy);
            }
          }
          canvas.drawPath(
            path,
            passes ? paint : (colouredBuffer ? buffer : dim),
          );
        }
      }
    }
    final hi = both;
    if (hi != null && hi.length == res.segments.length) {
      final halo = Paint()
        ..color = Colors.white
        ..strokeWidth = 5.5 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final core = Paint()
        ..color = _ramp.last
        ..strokeWidth = 2.6 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (var i = 0; i < hi.length; i++) {
        if (!hi[i]) continue;
        final path = _pathOf(res.segments[i], fit);
        canvas.drawPath(path, halo);
        canvas.drawPath(path, core);
      }
    }
    final g = guessIdx;
    if (g != null && g >= 0 && g < res.segments.length) {
      final path = _pathOf(res.segments[g], fit);
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF6FD3E0)
          ..strokeWidth = 7 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF0C1015)
          ..strokeWidth = 2.2 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }
    final clip = _clipPath(fit) ?? _liveCirclePath(size);
    if (clip == null) _paintStudyCircle(canvas, fit, z);
    if (selected != null) {
      final glow = Paint()
        ..color = Colors.white
        ..strokeWidth = 5 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var j = 0; j < selected!.pts.length; j++) {
        final p = fit.toCanvas(selected!.pts[j]);
        if (j == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, glow);
    }
    if (metricPts != null && metricPts!.length > 1) {
      final p = Paint()
        ..color = const Color(0xB3FFFFFF)
        ..strokeWidth = 2.4 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var j = 0; j < metricPts!.length; j++) {
        final q = fit.toCanvas(metricPts![j]);
        if (j == 0) {
          path.moveTo(q.dx, q.dy);
        } else {
          path.lineTo(q.dx, q.dy);
        }
      }
      canvas.drawPath(path, p);
    }
    if (routePts != null && routePts!.length > 1) {
      final glow = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 6 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final core = Paint()
        ..color = const Color(0xFF7BE38B)
        ..strokeWidth = 3 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var j = 0; j < routePts!.length; j++) {
        final p = fit.toCanvas(routePts![j]);
        if (j == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, glow);
      canvas.drawPath(path, core);
    }
    // the analyst's own pin, so the site is always locatable on the map
    {
      final p = fit.toCanvas(Offset.zero); // local (0,0) is the pin
      final r = 5.0 / z;
      canvas.drawCircle(
        p + Offset(0, -3.2 * r),
        r * 1.5,
        Paint()..color = const Color(0xFFFFFFFF),
      );
      canvas.drawCircle(
        p + Offset(0, -3.2 * r),
        r * 1.1,
        Paint()..color = const Color(0xFF0C1015),
      );
      canvas.drawCircle(
        p + Offset(0, -3.2 * r),
        r * 0.38,
        Paint()..color = const Color(0xFFFFFFFF),
      );
      final stem = Path()
        ..moveTo(p.dx, p.dy)
        ..lineTo(p.dx - r * 0.8, p.dy - 2.6 * r)
        ..lineTo(p.dx + r * 0.8, p.dy - 2.6 * r)
        ..close();
      canvas.drawPath(stem, Paint()..color = const Color(0xFFFFFFFF));
      canvas.drawPath(
        stem,
        Paint()
          ..color = const Color(0xFF0C1015)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 / z,
      );
    }
    // v1.3a: Live multi-point sketch or site-parcel polygon preview
    if (sketchPts.isNotEmpty) {
      final sp = Path();
      for (var i = 0; i < sketchPts.length; i++) {
        final c = fit.toCanvas(sketchPts[i]);
        if (i == 0) {
          sp.moveTo(c.dx, c.dy);
        } else {
          sp.lineTo(c.dx, c.dy);
        }
      }
      if (sketchClosed && sketchPts.length >= 3) {
        sp.close();
        canvas.drawPath(
          sp,
          Paint()
            ..color = const Color(0xFFE63946).withValues(alpha: 0.18)
            ..style = PaintingStyle.fill,
        );
      }
      canvas.drawPath(
        sp,
        Paint()
          ..color = sketchClosed ? const Color(0xFFE63946) : const Color(0xFFF2C94C)
          ..strokeWidth = 3.0 / z
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
      for (final pt in sketchPts) {
        final c = fit.toCanvas(pt);
        canvas.drawCircle(
          c,
          4.5 / z,
          Paint()..color = sketchClosed ? const Color(0xFFE63946) : const Color(0xFFF2C94C),
        );
      }
    }
    // v1.3b: Recorded field gate badges (G1..Gn)
    for (final fg in fieldGates) {
      final p = fit.toCanvas(res.mercLocal(fg.lat, fg.lon));
      final r = 8.0 / z;
      canvas.drawCircle(p, r, Paint()..color = const Color(0xFFF2C94C));
      canvas.drawCircle(
        p,
        r,
        Paint()
          ..color = _bg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 / z,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: fg.label,
          style: TextStyle(
            color: _bg,
            fontSize: 7.5 / z,
            fontWeight: FontWeight.w800,
            fontFamily: 'IBMPlexMono',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
    for (final g in res.gates) {
      final p = fit.toCanvas(g.pt);
      final r = 7 / z;
      canvas.drawCircle(p, r, Paint()..color = _bg);
      canvas.drawCircle(
        p,
        r,
        Paint()
          ..color = g.applied ? const Color(0xFFE8A28A) : _dim
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 / z,
      );
      final bar = Paint()
        ..color = g.applied ? const Color(0xFFE8A28A) : _dim
        ..strokeWidth = 2.5 / z
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        p + Offset(-4 / z, 4 / z),
        p + Offset(4 / z, -4 / z),
        bar,
      );
    }
    if (showNames) {
      final seen = <String>{};
      for (final s in res.segments) {
        if (!s.inStudy || s.name == null || !seen.add(s.name!)) continue;
        if (s.lengthM * fit.scale * z < 70) continue; // appear as you zoom in
        final mid = fit.toCanvas(s.pts[s.pts.length ~/ 2]);
        final tp = TextPainter(
          text: TextSpan(
            text: s.name,
            style: TextStyle(
              fontSize: 9 / z,
              color: const Color(0xFFB8C2CE),
              fontFamily: 'IBMPlexMono',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, mid + Offset(3 / z, 3 / z));
      }
    }
    if (clip != null) {
      // Everything outside the frame recedes; the study circle is drawn
      // after, undimmed — it says where the numbers are valid, and a frame
      // is only presentation.
      final inv = Matrix4.inverted(transform.value);
      final visible = MatrixUtils.transformRect(
        inv,
        Offset.zero & size,
      ).inflate(4 / z);
      final veil = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(visible)
        ..addPath(clip, Offset.zero);
      canvas.drawPath(veil, Paint()..color = const Color(0xB30C1015));
      canvas.drawPath(
        clip,
        Paint()
          ..color = const Color(0x99FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 / z,
      );
      _paintStudyCircle(canvas, fit, z);
    }
    if (myLocationLocal != null) {
      final p = fit.toCanvas(myLocationLocal!);
      canvas.drawCircle(p, 14.0 / z, Paint()..color = const Color(0x382D8CFF));
      canvas.drawCircle(p, 7.5 / z, Paint()..color = Colors.white);
      canvas.drawCircle(p, 5.5 / z, Paint()..color = const Color(0xFF2D8CFF));
    }
  }

  @override
  bool shouldRepaint(_NetworkPainter old) =>
      old.classes != classes ||
      old.selected != selected ||
      old.showNames != showNames ||
      old.satOpacity != satOpacity ||
      old.routePts != routePts ||
      old.depthVals != depthVals ||
      old.metricPts != metricPts ||
      old.highlight != highlight ||
      old.clipFrame != clipFrame ||
      old.liveCircleFocus != liveCircleFocus ||
      old.myLocationLocal != myLocationLocal ||
      old.plain != plain ||
      old.guessIdx != guessIdx ||
      old.both != both;
}

/// P33 report rows for the cleanup sheet: the km the motorway switch left out
/// and the largest roads by name (the engine sends at most ten, longest
/// first), then the km on ways with no name or ref. Empty when the switch was off, or left nothing out.
List<(String, String)> motorwayLeftOutRows(Map<String, dynamic> cleaning) {
  final len = ((cleaning['motorways_excluded_len_m'] ?? 0) as num).toDouble();
  if (len <= 0) return const [];
  String km(num m) => '${(m / 1000).toStringAsFixed(1)} km';
  final unnamed = ((cleaning['motorways_excluded_unnamed_len_m'] ?? 0) as num);
  return [
    ('Motorways, expressways, tollways left out', km(len)),
    for (final r in ((cleaning['motorways_excluded_top'] as List?) ?? const []))
      ('   ${(r as Map)['name']}', km((r['len_m'] ?? 0) as num)),
    if (unnamed > 0) ('   ways with no name or ref', km(unnamed)),
  ];
}
