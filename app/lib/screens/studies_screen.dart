// Studies library (mockup 07): saved pins reopen instantly from local storage.

import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../pipeline.dart';
import '../models.dart';
import 'package:file_selector/file_selector.dart';
import '../transfer.dart';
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
                await shareStudy(_docs, id, name);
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
                    ));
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
    // read + decode off the UI thread: big studies are 25-100 MB of JSON
    final path = '${m['_dir']}/engine_out.json';
    final results = await parseStudyFileBg(path, lat, lon);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results,
              place: '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}',
              gates: const [],
              onRerun: (gates, onProgress) async {
                final extract = File('$_docs/extract.json').readAsStringSync();
                final p = StudyParams(
                  lat: lat,
                  lon: lon,
                  studyM: (m['study_m'] as num?)?.toDouble() ?? 2000.0,
                  radii: ((m['radii'] as List?)?.map((r) => (r as num).toDouble()).toList()) ??
                      [400.0, 800.0, 1200.0, 2000.0],
                  includePrivate: m['include_private'] == true,
                  docs: _docs,
                );
                final o = await runFullPipeline(p, extract, gates,
                    onProgress: onProgress);
                File('${m['_dir']}/engine_out.json').writeAsStringSync(o);
                return parseResultsBg(o, lat, lon);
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
                            final name = (m['name'] as String?)?.trim();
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
