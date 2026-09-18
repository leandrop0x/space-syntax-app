// Pin & setup screen (walking skeleton): coordinates + study radius + radii,
// then fetch -> analyse -> results. Map-based pin drop arrives with the
// basemap layer (issue #4); numeric entry keeps the skeleton honest.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import '../paths.dart';
import 'package:flutter/material.dart';
import '../device_budget.dart';
import '../regions.dart';
import '../tiles.dart';
import 'pin_map.dart';
import '../engine.dart';
import '../extracts.dart';
import '../location.dart';
import '../pipeline.dart';
import '../overpass.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class PinScreen extends StatefulWidget {
  /// Optional starting values, e.g. from a pin shared by another device.
  final double? initialLat, initialLon;
  final List<double>? initialRadii;
  final bool? initialIncludePrivate;
  /// a downloaded region to frame the map on, so the pin is dropped inside
  /// it by eye rather than by typing coordinates (from the Regions page)
  final String? initialRegionId;
  const PinScreen({
    super.key,
    this.initialLat,
    this.initialLon,
    this.initialRadii,
    this.initialIncludePrivate,
    this.initialRegionId,
  });
  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  final latCtl = TextEditingController(text: '14.4059');
  final lonCtl = TextEditingController(text: '121.0237');
  final _mapKey = GlobalKey<PinMapViewState>();
  bool _locating = false;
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

  @override
  void initState() {
    super.initState();
    // Test hook: SS_AUTORUN=1 in the environment starts the analysis on launch
    // (used by headless simulator runs and future integration tests).
    // Test hook: a flag file in the app container starts the analysis on
    // launch (simctl env vars do not survive the GUI launch path).
    // Container root derived from tmp dir (iOS apps get no HOME env var).
    DeviceBudget.read().then((b) {
      if (mounted) setState(() => _budget = b);
    });
    // adopt a shared pin, if we were opened with one
    if (widget.initialLat != null) latCtl.text = widget.initialLat!.toStringAsFixed(4);
    if (widget.initialLon != null) lonCtl.text = widget.initialLon!.toStringAsFixed(4);
    if (widget.initialRadii != null && widget.initialRadii!.isNotEmpty) {
      radiiSel
        ..clear()
        ..addAll(widget.initialRadii!.where(allRadii.contains));
    }
    if (widget.initialIncludePrivate != null) {
      includePrivate = widget.initialIncludePrivate!;
    }
    // opened from a region: frame the map on it once the map has a size
    if (widget.initialRegionId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _frameRegion(widget.initialRegionId!));
    }
    final container = containerRoot;
    final flag = File('$container/Documents/ss_autorun').existsSync();
    // ignore: avoid_print
    print('foreground: launch container=$container autorun=$flag');
    if (flag) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }
  static const allRadii = [400.0, 800.0, 1200.0, 1500.0, 2000.0, 2500.0, 3000.0, 4000.0, 5000.0, 10000.0];
  final Set<double> radiiSel = {400.0, 800.0, 1200.0, 1500.0, 2000.0};
  List<double> get radii => allRadii.where(radiiSel.contains).toList();
  double get rmax => radii.isEmpty ? 0 : radii.reduce((a, b) => a > b ? a : b);
  // Derived per practice rule: map = 2 x Rmax; results valid within Rmax.
  double get studyM => rmax;
  double get fetchR => 2.0 * rmax;
  bool includePrivate = true;
  bool running = false;
  String status = '';
  DeviceBudget? _budget;
  SizeEstimate? get _estimate {
    if (radii.isEmpty) return null;
    return assessStudy(
      segments: estimateSegmentsForRadius(fetchR),
      radii: radii.length + 1, // + Rn
      budget: _budget ??
          const DeviceBudget(
              availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false),
    );
  }

  /// (radii per pass, worker cap) for this study on this device — the two
  /// levers that decide whether a big run fits (P5 items 2 and 3).
  (int, int) get _plan {
    final b = _budget ??
        const DeviceBudget(
            availableBytes: 0, physicalBytes: 0, processors: 4, lowPower: false);
    final segs = estimateSegmentsForRadius(fetchR);
    final per = radiiPerPassFor(segs, radii.length + 1, b);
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


  /// Buffer sampling rate chosen for this run: 1.0 unless the analyst took
  /// the sampled-choice offer on a long study.
  double _choiceSample = 1.0;

  Future<void> _run() async {
    final lat = double.tryParse(latCtl.text), lon = double.tryParse(lonCtl.text);
    if (lat == null || lon == null || radii.isEmpty) return;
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
      final rmax = radii.reduce((a, b) => a > b ? a : b);
      // Practice rule (spec S1): map extent = 2 x largest finite radius,
      // and never less than study area + Rmax of hinterland.
      final fetchR = math.max(2.0 * rmax, studyM + rmax);
      // Offline mode (spec §S2): use a cached extract when present, else
      // fetch. The extract always ends up in the cache FILE and travels as a
      // path — the engine reads it off disk itself, so a metropolitan
      // extract (>100 MB) never sits in Dart as a string.
      final container = containerRoot;
      final cache = File('$container/Documents/extract.json');
      final meta = File('$container/Documents/extract.meta.json');
      void writeMeta() => meta.writeAsStringSync(jsonEncode(
          {'pin_lat': lat, 'pin_lon': lon, 'fetch_radius_m': fetchR}));
      // Cache is valid only for (approximately) the same pin and a fetch
      // radius at least as large as this run needs. The tiny meta sidecar
      // answers that without decoding the whole extract.
      var cacheOk = false;
      if (cache.existsSync()) {
        try {
          final v = jsonDecode(meta.existsSync()
              ? meta.readAsStringSync()
              : cache.readAsStringSync()) as Map<String, dynamic>;
          final dLat = ((v['pin_lat'] as num).toDouble() - lat).abs() * 110600.0;
          final dLon = ((v['pin_lon'] as num).toDouble() - lon).abs() * 111320.0;
          final r = (v['fetch_radius_m'] as num).toDouble();
          cacheOk = dLat < 250 && dLon < 250 && r >= fetchR * 0.99;
        } catch (_) {
          cacheOk = false;
        }
      }
      // A downloaded region always wins: it is local, complete and dated.
      final region = regionFor(container + '/Documents', lat, lon, fetchR);
      String? fromRegion;
      if (region != null) {
        setState(() => status = 'Using downloaded region "${region.name}"…');
        fromRegion = extractFromRegion(
          docs: '$container/Documents',
          region: region,
          lat: lat,
          lon: lon,
          radiusM: fetchR,
          onStatus: (s) => setState(() => status = s),
        );
      }
      if (fromRegion != null) {
        cache.writeAsStringSync(fromRegion);
        writeMeta();
      } else if (cacheOk) {
        setState(() => status = 'Using cached network extract…');
        // ignore: avoid_print
        print('foreground: using cached extract');
      } else {
        // Prefer pre-built static extracts (seconds); Overpass is the fallback.
        // ignore: avoid_print
        print('foreground: fetching, radius=$fetchR');
        var extract = await fetchStaticExtract(
          lat: lat,
          lon: lon,
          radiusM: fetchR,
          onStatus: (s) => setState(() => status = s),
        );
        if (extract == null) {
          setState(() => status = 'Area not pre-built — fetching from OpenStreetMap…');
          extract = await fetchExtract(
            lat: lat,
            lon: lon,
            radiusM: fetchR,
            onStatus: (s) => setState(() => status = s),
          );
        }
        cache.writeAsStringSync(extract);
        writeMeta();
      }
      final gates = _loadGates();
      final autoRun = File('$appDocs/ss_autorun').existsSync();
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PipelineScreen(
                params: StudyParams(
                  lat: lat,
                  lon: lon,
                  studyM: studyM,
                  radii: radii,
                  includePrivate: includePrivate,
                  docs: appDocs,
                  // split the radii into passes when a single pass would not
                  // fit this device (0 = no split needed)
                  radiiPerPass: _plan.$1,
                  maxThreads: _plan.$2,
                  choiceSample: _choiceSample,
                ),
                extractPath: cache.path,
                gates: gates,
                onGatesSaved: _saveGates,
                autoRun: autoRun,
              )));
    } catch (e) {
      // ignore: avoid_print
      print('foreground: run failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e', maxLines: 3)));
      }
    } finally {
      if (mounted)

        setState(() {
          running = false;
          status = '';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 700;
      return Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: wide ? _buildWide() : _buildCompact(),
        ),
      );
    });
  }

  Widget _buildCompact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ..._header(),
                    SizedBox(height: 240, child: _mapView()),
                    const SizedBox(height: 12),
                    ..._controls(),
                  ]),
            ),
          ),
        ),
      );

  /// iPad / landscape: controls rail on the left, the map owns the canvas.
  Widget _buildWide() => Row(children: [
        SizedBox(
          width: 400,
          child: Container(
            decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: _border))),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [..._header(), ..._controls()]),
            ),
          ),
        ),
        Expanded(child: _mapView(rounded: false)),
      ]);

  List<Widget> _header() => const [
        SizedBox(height: 16),
        Text('ANALYSIS ORIGIN',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.6,
                fontFamily: 'monospace',
                color: Color(0xFF6E7987))),
        SizedBox(height: 8),
        Text('Drop a pin',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: _text)),
        SizedBox(height: 16),
      ];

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
  /// comes from the region; a pin inside a region whose map runs past the
  /// edge fetches the rest from the network; outside every region, the map
  /// comes from pre-built cells (Philippines) or OpenStreetMap.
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
            Region? partial;
            for (final r in _regions) {
              if (r.complete && r.contains(lat, lon)) {
                partial = r;
                break;
              }
            }
            if (partial != null) {
              text = 'Pin is in "${partial.name}" but the ${(fetchR / 1000).toStringAsFixed(0)} km map '
                  'runs past its edge - the rest comes from the network';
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
      onMoved: (lat, lon) {
        latCtl.text = lat.toStringAsFixed(5);
        lonCtl.text = lon.toStringAsFixed(5);
        _pin.value = (lat, lon);
      },
    );
    final stack = Stack(children: [
      Positioned.fill(child: map),
      // zoom buttons: a mouse has no pinch, and the scroll wheel is not
      // something everyone discovers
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
    return rounded ? stack : ClipRRect(borderRadius: BorderRadius.zero, child: stack);
  }

  Widget _locateButton() => Tooltip(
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
                    child: CircularProgressIndicator(strokeWidth: 2, color: _dim))
                : const Icon(Icons.my_location, size: 18, color: Color(0xFFB8C2CE)),
          ),
        ),
      );

  List<Widget> _controls() => [
        ..._regionChips(),
        Row(children: [
          Expanded(child: _field('Latitude', latCtl)),
          const SizedBox(width: 12),
          Expanded(child: _field('Longitude', lonCtl)),
        ]),
        const SizedBox(height: 4),
        const Text('Drag the map to place the pin - the fields follow. West and south are negative (Chicago: 41.88, -87.63)',
            style: TextStyle(fontSize: 11, color: Color(0xFF6E7987))),
        _regionStatus(),
        const SizedBox(height: 16),
        const Text('Ranges of analysis (metric radii)',
            style: TextStyle(fontSize: 13, color: _dim)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in allRadii)
            _chip(
                r >= 1000
                    ? '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)}km'
                    : '${r.toInt()}m',
                radiiSel.contains(r),
                () => setState(() =>
                    radiiSel.contains(r) ? radiiSel.remove(r) : radiiSel.add(r))),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          const Expanded(
              child: Text('Include gated / private roads',
                  style: TextStyle(fontSize: 14.5, color: _text))),
          Switch(
            value: includePrivate,
            activeColor: const Color(0xFF3FB566),
            onChanged: (v) => setState(() => includePrivate = v),
          ),
        ]),
        const SizedBox(height: 6),
        Text(
            radii.isEmpty
                ? 'Select at least one range'
                : 'Downloads a ${(fetchR / 1000).toStringAsFixed(0)} km map - results reported within ${(studyM / 1000).toStringAsFixed(1)} km of the pin - Rn included',
            style: const TextStyle(fontSize: 12.5, color: _dim, fontFamily: 'monospace')),
        if (_estimate != null) ...[
          const SizedBox(height: 8),
          Builder(builder: (_) {
            final e = _estimate!;
            final (bg, fg) = switch (e.verdict) {
              Verdict.ok => (const Color(0x143FB566), const Color(0xFF7BE38B)),
              Verdict.tight => (const Color(0x1AE8A28A), const Color(0xFFE8A28A)),
              Verdict.tooBig => (const Color(0x1AE23B2B), const Color(0xFFE23B2B)),
            };
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: fg),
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
                  child: Text('${e.headline} - ${e.detail}',
                      style: const TextStyle(fontSize: 11.5, color: _text, height: 1.35)),
                ),
              ]),
            );
          }),
        ],
        const SizedBox(height: 12),
        if (running) ...[
          Row(children: [
            const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: _dim)),
            const SizedBox(width: 10),
            Expanded(
                child: Text(status, style: const TextStyle(fontSize: 13, color: _dim))),
          ]),
          const SizedBox(height: 14),
        ],
        SizedBox(
          width: double.infinity,
          height: 52,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _text,
              foregroundColor: _bg,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
            ),
            onPressed: running || radii.isEmpty ? null : _run,
            child: const Text('Run analysis',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      ];

  Widget _field(String label, TextEditingController ctl) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: _dim)),
          const SizedBox(height: 6),
          TextField(
            controller: ctl,
            style: const TextStyle(fontFamily: 'monospace', color: _text, fontSize: 15),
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

  Widget _chip(String label, bool sel, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: sel ? _text : const Color(0xFF1B212A),
            border: Border.all(color: sel ? _text : const Color(0xFF2A313B)),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Center(
              widthFactor: 1,
              child: Text(label,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                      color: sel ? _bg : const Color(0xFFB8C2CE)))),
        ),
      );
}
