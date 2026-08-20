// Studies library (mockup 07): saved pins reopen instantly from local storage.

import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../engine.dart' as engine;
import '../models.dart';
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

class _StudiesScreenState extends State<StudiesScreen> {
  String get _docs => '${Directory.systemTemp.parent.path}/Documents';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final flag = File('$_docs/onboarded');
      if (!flag.existsSync()) {
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const OnboardingScreen()))
            .then((_) => flag.writeAsStringSync('1'));
      }
    });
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
    out.sort((a, b) => (b['saved'] ?? '').toString().compareTo((a['saved'] ?? '').toString()));
    return out;
  }

  Future<void> _open(Map<String, dynamic> m) async {
    final out = File('${m['_dir']}/engine_out.json').readAsStringSync();
    final lat = (m['lat'] as num).toDouble(), lon = (m['lon'] as num).toDouble();
    final results = StudyResults.parse(out, lat, lon);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results,
              place: '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}',
              gates: const [],
              onRerun: (gates) async {
                final extract = File('$_docs/extract.json');
                final o = await engine.runStudy(
                  jsonEncode({
                    'pin_lat': lat,
                    'pin_lon': lon,
                    'study_radius_m': (m['study_m'] as num?)?.toDouble() ?? 2000.0,
                    'radii': [400.0, 800.0, 1200.0, 1500.0, 2000.0, 2500.0, 3000.0, 5000.0],
                    'include_rn': true,
                    'include_private_roads': m['include_private'] == true,
                    'gates': gates,
                    'export_dir': '$_docs/export_latest',
                  }),
                  extract.readAsStringSync(),
                );
                File('${m['_dir']}/engine_out.json').writeAsStringSync(o);
                return StudyResults.parse(o, lat, lon);
              },
            )));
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
                const Text('Studies',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: _text)),
                Text('${studies.length} saved - on this device',
                    style: const TextStyle(fontSize: 13, color: _dim)),
                const SizedBox(height: 16),
                Expanded(
                  child: studies.isEmpty
                      ? const Center(
                          child: Text('No studies yet.\nDrop your first pin below.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _dim, fontSize: 14, height: 1.6)))
                      : ListView.separated(
                          itemCount: studies.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final m = studies[i];
                            final saved =
                                (m['saved'] ?? '').toString().split('T').first;
                            return InkWell(
                              onTap: () => _open(m),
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
                                              '${(m['lat'] as num).toStringAsFixed(4)}, ${(m['lon'] as num).toStringAsFixed(4)}',
                                              style: const TextStyle(
                                                  fontSize: 15,
                                                  fontFamily: 'monospace',
                                                  color: _text)),
                                          const SizedBox(height: 3),
                                          Text(
                                              '${((m['study_m'] as num?) ?? 2000) ~/ 1000} km - ${m['gates'] ?? 0} gates - $saved${m['include_private'] == true ? ' - private roads in' : ''}',
                                              style: const TextStyle(
                                                  fontSize: 12, color: _dim)),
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
