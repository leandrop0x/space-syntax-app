// Pin & setup screen (walking skeleton): coordinates + study radius + radii,
// then fetch -> analyse -> results. Map-based pin drop arrives with the
// basemap layer (issue #4); numeric entry keeps the skeleton honest.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'package:flutter/material.dart';
import '../tiles.dart';
import 'pin_map.dart';
import '../engine.dart';
import '../models.dart';
import '../extracts.dart';
import '../overpass.dart';
import 'results_screen.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class PinScreen extends StatefulWidget {
  const PinScreen({super.key});
  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  final latCtl = TextEditingController(text: '14.4059');
  final lonCtl = TextEditingController(text: '121.0237');
  late final tiles = TileProvider(
      esriWorldImagery, Directory('${Directory.systemTemp.parent.path}/Documents/tiles'));

  @override
  void initState() {
    super.initState();
    // Test hook: SS_AUTORUN=1 in the environment starts the analysis on launch
    // (used by headless simulator runs and future integration tests).
    // Test hook: a flag file in the app container starts the analysis on
    // launch (simctl env vars do not survive the GUI launch path).
    // Container root derived from tmp dir (iOS apps get no HOME env var).
    final container = Directory.systemTemp.parent.path;
    final flag = File('$container/Documents/ss_autorun').existsSync();
    // ignore: avoid_print
    print('foreground: launch container=$container autorun=$flag');
    if (flag) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }
  static const allRadii = [400.0, 800.0, 1200.0, 1500.0, 2000.0, 2500.0, 3000.0, 5000.0];
  final Set<double> radiiSel = {400.0, 800.0, 1200.0, 1500.0, 2000.0};
  List<double> get radii => allRadii.where(radiiSel.contains).toList();
  double get rmax => radii.isEmpty ? 0 : radii.reduce((a, b) => a > b ? a : b);
  // Derived per practice rule: map = 2 x Rmax; results valid within Rmax.
  double get studyM => rmax;
  double get fetchR => 2.0 * rmax;
  bool includePrivate = true;
  bool running = false;
  String status = '';

  List<Map<String, double>> _loadGates() {
    final f = File('${Directory.systemTemp.parent.path}/Documents/gates.json');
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
    File('${Directory.systemTemp.parent.path}/Documents/gates.json')
        .writeAsStringSync(jsonEncode(gates));
  }

  Future<StudyResults> _analyse(double lat, double lon, String extract,
      List<Map<String, double>> gates) async {
    final docs = '${Directory.systemTemp.parent.path}/Documents';
    final out = await runStudy(
      jsonEncode({
        'pin_lat': lat,
        'pin_lon': lon,
        'study_radius_m': studyM,
        'radii': radii,
        'include_rn': true,
        'include_private_roads': includePrivate,
        'gates': gates,
        'export_dir': '$docs/export_latest',
      }),
      extract,
    );
    // Persist for the Studies library: engine output + meta, instant reopen.
    final id = '${lat.toStringAsFixed(4)}_${lon.toStringAsFixed(4)}';
    final dir = Directory('$docs/studies/$id')..createSync(recursive: true);
    File('${dir.path}/engine_out.json').writeAsStringSync(out);
    File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
      'lat': lat,
      'lon': lon,
      'study_m': studyM,
      'include_private': includePrivate,
      'gates': gates.length,
      'saved': DateTime.now().toIso8601String(),
    }));
    return StudyResults.parse(out, lat, lon);
  }

  Future<void> _run() async {
    final lat = double.tryParse(latCtl.text), lon = double.tryParse(lonCtl.text);
    if (lat == null || lon == null || radii.isEmpty) return;
    setState(() {
      running = true;
      status = 'Preparing…';
    });
    try {
      final rmax = radii.reduce((a, b) => a > b ? a : b);
      // Practice rule (spec S1): map extent = 2 x largest finite radius,
      // and never less than study area + Rmax of hinterland.
      final fetchR = math.max(2.0 * rmax, studyM + rmax);
      // Offline mode (spec §S2): use a cached extract when present, else fetch.
      final container = Directory.systemTemp.parent.path;
      final cache = File('$container/Documents/extract.json');
      String extract;
      // Cache is valid only for (approximately) the same pin and a fetch
      // radius at least as large as this run needs.
      var cacheOk = false;
      String cached = '';
      if (cache.existsSync()) {
        try {
          cached = cache.readAsStringSync();
          final v = jsonDecode(cached) as Map<String, dynamic>;
          final dLat = ((v['pin_lat'] as num).toDouble() - lat).abs() * 110600.0;
          final dLon = ((v['pin_lon'] as num).toDouble() - lon).abs() * 111320.0;
          final r = (v['fetch_radius_m'] as num).toDouble();
          cacheOk = dLat < 250 && dLon < 250 && r >= fetchR * 0.99;
        } catch (_) {
          cacheOk = false;
        }
      }
      if (cacheOk) {
        setState(() => status = 'Using cached network extract…');
        // ignore: avoid_print
        print('foreground: using cached extract');
        extract = cached;
      } else {
        // Prefer pre-built static extracts (seconds); Overpass is the fallback.
        // ignore: avoid_print
        print('foreground: fetching, radius=$fetchR');
        final fast = await fetchStaticExtract(
          lat: lat,
          lon: lon,
          radiusM: fetchR,
          onStatus: (s) => setState(() => status = s),
        );
        if (fast != null) {
          extract = fast;
        } else {
          setState(() => status = 'Area not pre-built — fetching from OpenStreetMap…');
          extract = await fetchExtract(
            lat: lat,
            lon: lon,
            radiusM: fetchR,
            onStatus: (s) => setState(() => status = s),
          );
        }
        cache.writeAsStringSync(extract);
      }
      setState(() => status = 'Cleaning network & running angular analysis…');
      final gates = _loadGates();
      final results = await _analyse(lat, lon, extract, gates);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ResultsScreen(
              results: results,
              place: '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}',
              gates: gates,
              onRerun: (g) {
                _saveGates(g);
                return _analyse(lat, lon, extract, g);
              })));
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

  Widget _mapView({bool rounded = true}) {
    final map = PinMapView(
      initialLat: double.tryParse(latCtl.text) ?? 14.4059,
      initialLon: double.tryParse(lonCtl.text) ?? 121.0237,
      tiles: tiles,
      onMoved: (lat, lon) {
        latCtl.text = lat.toStringAsFixed(5);
        lonCtl.text = lon.toStringAsFixed(5);
      },
    );
    return rounded ? map : ClipRRect(borderRadius: BorderRadius.zero, child: map);
  }

  List<Widget> _controls() => [
        Row(children: [
          Expanded(child: _field('Latitude', latCtl)),
          const SizedBox(width: 12),
          Expanded(child: _field('Longitude', lonCtl)),
        ]),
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
