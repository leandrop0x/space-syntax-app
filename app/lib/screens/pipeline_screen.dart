// The pipeline screen: a view of a [StudyRun]. It shows the four stages and
// the network as it exists at each, and it can be left at any time — the run
// carries on and the Library re-attaches to it (P12). Also here: one-tap
// Continue for an interrupted study (P9).

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../acquire.dart' show fetchRadiusFor;
import '../device_budget.dart';
import '../mercator.dart' as merc;
import '../move_pin.dart';
import '../paths.dart';
import '../pipeline.dart';
import '../rerun.dart';
import '../study_store.dart';
import '../tiles.dart';
import 'inspector_screen.dart';
import 'breakpoints.dart';
import 'nav.dart';
import 'pin_screen.dart';
import 'results_screen.dart';

const _bg = Color(0xFF10141A);
const _mapBg = Color(0xFF0C1015);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _green = Color(0xFF7BE38B);
const _amber = Color(0xFFE8A28A);

/// One analysis at a time: say which one is running, and offer to open it.
Future<void> showRunningElsewhere(BuildContext context, StudyRun live) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: _surface,
      title: const Text('Another study is running',
          style: TextStyle(color: _text, fontSize: 17)),
      content: Text(
          '"${live.displayName}" is ${(live.progress * 100).floor()}% through its '
          'analysis. The engine runs one study at a time: let it finish, or open '
          'it and stop it (its progress is saved), then start this one.',
          style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.45)),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('OK', style: TextStyle(color: _dim))),
        TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Open it', style: TextStyle(color: _text))),
      ],
    ),
  );
  if (open == true && context.mounted) {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PipelineScreen(run: live)));
  }
}

/// Continue an interrupted study with one tap (P9): every parameter comes
/// from its manifest, its own copy of the map is used when it has one, and
/// the pipeline runs straight through — stage 3 resumes from the checkpoint.
/// A study running right now is simply re-attached.
Future<void> continueStudy(BuildContext context, StudyEntry e) async {
  final live = StudyRun.active;
  if (live != null && live.studyId == e.id) {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PipelineScreen(run: live)));
    return;
  }
  if (live != null && live.busy) {
    await showRunningElsewhere(context, live);
    return;
  }
  final m = e.meta;
  final plan = (m['plan'] as Map?) ?? const {};
  final radii = e.radii;
  if (radii.isEmpty) {
    // a folder from before manifests carried the radii: set it up again
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PinScreen(
              initialLat: e.lat,
              initialLon: e.lon,
              initialSplitCurvedRoads: e.splitCurvedRoads,
            )));
    return;
  }
  // Plan the grouping from TODAY's free memory. The checkpoint no longer
  // cares how the radii were grouped when it was saved (audit C1), so a
  // tighter device simply runs smaller passes.
  final budget = await DeviceBudget.read();
  final rmax = radii.reduce(math.max);
  final segs = e.checkpoint?.usable == true && e.checkpoint!.segments > 0
      ? e.checkpoint!.segments
      : estimateSegmentsForRadius(fetchRadiusFor(rmax, e.studyM));
  final per =
      radiiPerPassFor(segs, radii.length + (e.includeRn ? 1 : 0), budget);
  final p = StudyParams(
    lat: e.lat,
    lon: e.lon,
    studyM: e.studyM,
    customStudyM: e.customStudyM,
    radii: radii,
    includePrivate: e.includePrivate,
    excludeMotorways: e.excludeMotorways,
    docs: appDocs,
    graphVariant: e.graphVariant,
    excludeShadowFootways: e.excludeShadowFootways,
    splitCurvedRoads: e.splitCurvedRoads,
    name: e.name ?? '',
    radiiPerPass: per,
    maxThreads: workerCapFor(segs, per, budget),
    // sampling decides WHICH origins run, so it must be what it was
    choiceSample: (plan['choice_sample'] as num?)?.toDouble() ?? 1.0,
    // P26: a region study continues over its own region; and a run keeps
    // the Rn setting it was started with (absent = the pre-P26 default, Rn
    // included), so its own checkpoint still fits
    studyBox: e.studyBox,
    regionName: e.regionName,
    includeRn: e.includeRn,
  );
  final own = File('${e.dir}/$ownExtractFile');
  final gates = ((m['gate_list'] as List?) ?? const [])
      .map((g) => {
            'lat': ((g as Map)['lat'] as num).toDouble(),
            'lon': (g['lon'] as num).toDouble(),
          })
      .toList();
  final run = await StudyRun.claim(p,
      // no copy of its own (it predates them, or was tidied away): Load
      // fetches the map exactly as the pin screen would
      extractPath: own.existsSync() ? own.path : null,
      gates: gates);
  if (run == null) {
    if (context.mounted && StudyRun.active != null) {
      await showRunningElsewhere(context, StudyRun.active!);
    }
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PipelineScreen(run: run, autoRun: true)));
}

class PipelineScreen extends StatefulWidget {
  final StudyRun run;
  final bool autoRun;

  /// P29: the tutorial's first card, taught while the map comes in.
  final Widget? banner;

  /// P29: called once when every stage has finished — the tutorial moves on
  /// to the results with its guided layer. Null: the screen behaves as ever.
  final void Function(StudyRun run)? onFinished;

  const PipelineScreen({
    super.key,
    required this.run,
    this.autoRun = false,
    this.banner,
    this.onFinished,
  });

  @override
  State<PipelineScreen> createState() => _PipelineScreenState();
}

class _PipelineScreenState extends State<PipelineScreen> {
  StudyRun get run => widget.run;
  DeviceBudget? _budget;

  /// satellite underlay for the preview panel (owner request: network and
  /// cleanup views need imagery underneath)
  bool previewSat = false;
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$appDocs/tiles'));
  CheckpointRefusal? _askedAbout;

  @override
  void initState() {
    super.initState();
    run.attach();
    run.addListener(_onRun);
    DeviceBudget.read().then((b) {
      if (mounted) setState(() => _budget = b);
    });
    if (widget.autoRun && !run.busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) => run.runAll());
    }
  }

  @override
  void dispose() {
    run.removeListener(_onRun);
    // the run carries on if it is working; an idle one gives the engine back
    run.detach();
    super.dispose();
  }

  bool _handedOver = false;

  void _onRun() {
    if (!mounted) return;
    setState(() {});
    final done = widget.onFinished;
    if (done != null &&
        !_handedOver &&
        !run.busy &&
        run.results != null &&
        run.stages.every((s) => s == StageState.done)) {
      _handedOver = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) done(run);
      });
    }
    final r = run.refusal;
    if (r != null && r != _askedAbout) {
      _askedAbout = r;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askAboutRefusal(r));
    }
  }

  /// The engine will not continue a saved analysis made for something else.
  /// Hours of work may be at stake, so it is the analyst's call.
  Future<void> _askAboutRefusal(CheckpointRefusal r) async {
    if (!mounted) return;
    final pct = (r.progress * 100).floor();
    final start = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('The saved analysis cannot be continued',
            style: TextStyle(color: _text, fontSize: 17)),
        content: Text(
            '${pct > 0 ? 'It was $pct% done, but' : 'It cannot be used:'} ${r.reason}. '
            'Continuing it would mix two different computations, so the engine '
            'will not. Start over to analyse with the current settings - the '
            'saved work is discarded.',
            style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.45)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep it for now', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Start over', style: TextStyle(color: _amber))),
        ],
      ),
    );
    if (start == true) {
      unawaited(run.discardCheckpointAndRun());
    } else {
      run.keepRefusedCheckpoint();
    }
  }

  Future<void> _confirmDiscard(CheckpointInfo c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Discard the saved analysis?',
            style: TextStyle(color: _text, fontSize: 17)),
        content: Text(
            'It is ${c.percent} done (saved ${savedWhen(c.saved, DateTime.now())}). '
            'Discarding it cannot be undone: the next run starts from zero.',
            style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.45)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep it', style: TextStyle(color: _text))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard', style: TextStyle(color: _amber))),
        ],
      ),
    );
    if (ok == true) run.discardCheckpoint();
  }

  Future<void> _rename() async {
    final ctl = TextEditingController(text: run.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Name this study', style: TextStyle(color: _text, fontSize: 17)),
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
    if (name != null) run.rename(name);
  }

  /// Exact device guardrail, once Load has told us the real street count
  /// (the pin screen could only estimate from area). Null when the study
  /// comfortably fits this device.
  SizeEstimate? get _exactEstimate {
    final edges = (run.preview?.counts['edges'] as num?)?.toInt() ?? 0;
    if (edges == 0 || _budget == null) return null;
    final e = assessStudy(
        segments: edges,
        radii: run.params.radii.length + (run.params.includeRn ? 1 : 0),
        budget: _budget!,
        includeRn: run.params.includeRn,
        rmaxM: run.params.rmax);
    return e.verdict == Verdict.ok ? null : e;
  }

  String? get _sizeWarning {
    final e = _exactEstimate;
    return e == null ? null : '${e.headline}. ${e.detail}';
  }

  String get _coords =>
      '${run.params.lat.toStringAsFixed(4)}, ${run.params.lon.toStringAsFixed(4)}';

  void _openInspector() {
    final pv = run.preview;
    if (pv == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => InspectorScreen(
              lines: pv.lines,
              props: pv.props,
              rawLines: run.previewIsCleaned ? run.rawPreview?.lines : null,
              summary: run.previewIsCleaned
                  ? run.notes[1]
                  : 'as mapped - run Cleanup to see the repaired graph',
              pinLat: run.params.lat,
              pinLon: run.params.lon,
              edits: run.edits,
              studyName: run.displayName,
              onApply: run.previewIsCleaned ? run.applyEdits : null,
            )));
  }

  /// Open the radii published so far, while the run continues. Read from the
  /// file the engine wrote, so nothing large crosses back through Dart.
  Future<void> _openPartial() async {
    try {
      final res = await parseStudyFileBg('${run.studyDir}/engine_out.json',
          run.params.lat, run.params.lon,
          graphVariant: run.params.graphVariant);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ResultsScreen(
                results: res,
                place: _coords,
                studyName: run.name,
                gates: run.gates,
                studyId: run.params.studyId,
                studyM: run.params.isRegion ? null : run.params.studyM,
                splitCurvedRoads: run.params.splitCurvedRoads,
              )));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    }
  }

  void _openResults() {
    final results = run.results;
    if (results == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results,
              place: _coords,
              studyName: run.name,
              gates: run.gates,
              canRoute: true,
              studyId: run.params.studyId,
              // P26: a region study draws no circle and has no pin to move
              studyM: run.params.isRegion ? null : run.params.studyM,
              splitCurvedRoads: run.params.splitCurvedRoads,
              onReRun: (req, onProgress) =>
                  handleRerun(run.studyDir, run.params.docs, req, onProgress: onProgress),
              onMovePin: run.params.isRegion ? null : _movePin,
            )));
  }

  /// §2's Move pin: a new pin, then a full re-run, name/radii/settings
  /// carried verbatim and gates/edits carried where the new map still
  /// covers them (move_pin.dart). Coordinates only, not a map — dragging a
  /// pin visually is what the ordinary pin screen is for, and that is
  /// exactly where this hands off to once the new study exists.
  Future<void> _movePin() async {
    final latCtl = TextEditingController(text: run.params.lat.toStringAsFixed(4));
    final lonCtl = TextEditingController(text: run.params.lon.toStringAsFixed(4));
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Move pin', style: TextStyle(color: _text, fontSize: 17)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
              'Where does the study move to? West and south are negative.',
              style: TextStyle(color: _dim, fontSize: 12.5)),
          const SizedBox(height: 12),
          TextField(
              controller: latCtl,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(labelText: 'Latitude')),
          TextField(
              controller: lonCtl,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(labelText: 'Longitude')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Next', style: TextStyle(color: _text))),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final newLat = double.tryParse(latCtl.text.trim());
    final newLon = double.tryParse(lonCtl.text.trim());
    if (newLat == null || newLon == null) return;

    final plan = planMovedStudy(run.params.docs, run.studyDir, newLat, newLon);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('New study', style: TextStyle(color: _text, fontSize: 17)),
        content: Text(plan.summary, style: const TextStyle(color: _dim, fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create', style: TextStyle(color: _text))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    applyMovedStudyPlan(plan);
    Navigator.of(context).push(MaterialPageRoute(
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
    return WindowTitle(
      title: '${run.displayName} — Pipeline',
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            // Wide screens (Mac, iPad): the map owns the canvas and the stages
            // live in a side rail, the way the pin screen already does it.
            return isWide(c) ? _buildWide() : _buildCompact();
          }),
        ),
      ),
    );
  }

  Widget _buildCompact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _headerRow(),
              const SizedBox(height: 12),
              ..._banners(),
              SizedBox(height: 220, child: _mapPanel()),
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
          width: sidePanelWidth,
          child: Container(
            decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: _border))),
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
        const BackHome(),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: _rename,
            borderRadius: BorderRadius.circular(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(run.name.isEmpty ? 'Unnamed study' : run.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: run.name.isEmpty ? _dim : _text)),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.edit_outlined, size: 14, color: _dim),
              ]),
              // the coordinates stay: they are the reproducibility key
              Text('$_coords - ${run.gates.length} gates',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, fontFamily: 'IBMPlexMono', color: _dim)),
            ]),
          ),
        ),
      ]);

  Widget _banner(
          {required Color color,
          required IconData icon,
          required String text,
          Widget? action}) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 12, color: _text, height: 1.35))),
          ?action,
        ]),
      );

  List<Widget> _banners() {
    final stage3 = run.stages[2];
    final ckpt = stage3 == StageState.idle ? readCheckpointInfo(run.checkpointPath) : null;
    return [
      if (widget.banner != null) ...[widget.banner!, const SizedBox(height: 10)],
      if (ckpt != null && run.refusal == null)
        _banner(
          color: _green,
          icon: Icons.restore,
          text: !ckpt.usable
              ? 'An analysis saved by an older version of the app is here. It '
                  'cannot be continued safely; running the analysis will ask '
                  'before discarding it.'
              : ckpt.finished
                  ? 'The analysis finished before the app closed. Run it and the '
                      'results are written without recomputing anything.'
                  : 'Saved analysis: ${ckpt.percent} done (saved '
                      '${savedWhen(ckpt.saved, DateTime.now())}). Segment analysis '
                      'continues from there.',
          action: TextButton(
            onPressed: () => _confirmDiscard(ckpt),
            child: const Text('Discard', style: TextStyle(fontSize: 12, color: _dim)),
          ),
        ),
      if (run.resumedRun && stage3 == StageState.running)
        _banner(
          color: _green,
          icon: Icons.play_circle_outline,
          text: 'Continued from the saved analysis at '
              '${(run.resumedAt * 100).floor()}% - nothing before it is recomputed.',
        ),
      if (run.refusal != null)
        _banner(
          color: _amber,
          icon: Icons.report_outlined,
          text: 'The saved analysis cannot be continued: ${run.refusal!.reason}.',
          action: TextButton(
            onPressed: () => _askAboutRefusal(run.refusal!),
            child: const Text('Decide', style: TextStyle(fontSize: 12, color: _text)),
          ),
        ),
      if (_sizeWarning != null)
        _banner(color: _amber, icon: Icons.warning_amber_rounded, text: _sizeWarning!),
    ];
  }

  Widget _mapPanel() {
    final pv = run.preview;
    return Container(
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
            child: pv == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                          run.stages[0] == StageState.running && run.notes[0].isNotEmpty
                              ? run.notes[0]
                              : 'Network preview appears here after Load',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _dim, fontSize: 13)),
                    ),
                  )
                : CustomPaint(
                    painter: _PreviewPainter(
                        pv.lines,
                        run.previewIsCleaned,
                        run.ncLive,
                        run.ncCuts,
                        run.anDone,
                        previewSat ? _tiles : null,
                        run.params.lat,
                        run.params.lon),
                    size: Size.infinite,
                  ),
          ),
          if (pv != null)
            Positioned(
              left: 10,
              top: 10,
              child: InkWell(
                onTap: () => setState(() => previewSat = !previewSat),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: previewSat ? _text : _surface.withValues(alpha: 0.92),
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.satellite_alt,
                      size: 16,
                      color: previewSat ? _mapBg : const Color(0xFFB8C2CE)),
                ),
              ),
            ),
          if (pv != null)
            Positioned(
              right: 10,
              top: 10,
              child: InkWell(
                onTap: _openInspector,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _surface.withValues(alpha: 0.92),
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.search, size: 14, color: Color(0xFFB8C2CE)),
                    const SizedBox(width: 6),
                    Text(run.previewIsCleaned ? 'Inspect / edit' : 'Inspect',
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
  }

  List<Widget> _tailCards() => [
        if (run.orphans != null && run.stages[2] != StageState.done) ...[
          _banner(
              color: _amber,
              icon: Icons.scatter_plot_outlined,
              text: run.orphans!),
        ],
        if (run.error != null) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0x33E23B2B),
              border: Border.all(color: const Color(0xFFE23B2B)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(run.error!,
                maxLines: 4,
                style: const TextStyle(fontSize: 12, color: _text, fontFamily: 'IBMPlexMono')),
          ),
        ],
        const SizedBox(height: 10),
        for (var i = 0; i < 4; i++) _stageCard(i),
        // Item 4: the finite radii are computed and written long before Rn
        // finishes, so offer them rather than making the analyst wait.
        if (run.results == null && run.radiiReady > 0) ...[
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                side: const BorderSide(color: Color(0xFF3A4552)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23)),
              ),
              onPressed: _openPartial,
              child: Text(
                  'Open the first ${run.radiiReady} ${run.radiiReady == 1 ? "radius" : "radii"} now',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
        if (run.results != null) ...[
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
        if (run.busy) ...[
          const SizedBox(height: 10),
          const Text(
              'You can leave this screen: the analysis keeps running and the '
              'Studies page shows its progress.',
              style: TextStyle(fontSize: 11.5, color: _dim, height: 1.4)),
        ],
      ];

  Widget _stageCard(int i) {
    final enabled = !run.busy && (i == 0 || run.stages[i - 1] == StageState.done);
    final s = run.stages[i];
    final stopping = i == 2 && run.stopRequested;
    final noteText = run.notes[i].isEmpty ? subtitles[i] : run.notes[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(
            color: s == StageState.failed ? const Color(0xFFE23B2B) : _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: s == StageState.done
                    ? const Color(0xFF3FB566)
                    : s == StageState.running
                        ? const Color(0xFF3FB3C6)
                        : const Color(0xFF1E252E),
                borderRadius: BorderRadius.circular(8),
              ),
              child: s == StageState.done
                  ? const Icon(Icons.check, size: 15, color: _bg)
                  : Text('${i + 1}',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'IBMPlexMono',
                          color: s == StageState.running
                              ? _bg
                              : const Color(0xFFB8C2CE))),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(titles[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: _text)),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 34,
              child: s == StageState.running
                  ? (i == 2
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _text,
                            side: const BorderSide(color: _border),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(17)),
                          ),
                          onPressed: stopping ? null : run.requestStop,
                          child: Text(stopping ? 'Saving…' : 'Stop',
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600)),
                        )
                      : const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                          child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Color(0xFF3FB3C6))),
                        ))
                  : OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: s == StageState.done ? _dim : _bg,
                        backgroundColor:
                            s == StageState.done ? Colors.transparent : _text,
                        side: BorderSide(
                            color: s == StageState.done ? _border : _text),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(17)),
                      ),
                      onPressed: !enabled ? null : () => run.runStage(i),
                      child: Text(
                          s == StageState.done
                              ? 'Re-run'
                              : s == StageState.failed
                                  ? 'Retry'
                                  : i == 2 &&
                                          readCheckpointInfo(run.checkpointPath)
                                                  ?.usable ==
                                              true
                                      ? 'Continue'
                                      : 'Run',
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ),
            ),
          ]),
          const SizedBox(height: 6),
          Text(noteText,
              style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: run.notes[i].isEmpty ? _dim : const Color(0xFFAEB8C5),
                  fontFeatures: const [FontFeature.tabularFigures()])),
          if (i == 2 && run.subStep.isNotEmpty && s != StageState.idle) ...[
            const SizedBox(height: 3),
            Text(run.subStep,
                style: const TextStyle(
                    fontSize: 11.5, fontStyle: FontStyle.italic, color: _green)),
          ],
          if (i == 2 && s == StageState.running && run.anTotal > 0) ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: run.progress,
                minHeight: 4,
                backgroundColor: const Color(0xFF1E252E),
                color: const Color(0xFF3FB3C6),
              ),
            ),
          ],
        ],
      ),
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
        while (k < 4 && v > cuts![k]) {
          k++;
        }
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
