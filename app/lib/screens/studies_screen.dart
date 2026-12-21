// Studies library (mockup 07): saved pins reopen instantly from local storage.
// Interrupted runs are listed too, with how far they got and one Continue
// (P9); the study running right now shows its live progress and re-attaches
// on tap (P12).

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';
import '../paths.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../mac_update.dart';
import '../move_pin.dart';
import '../pipeline.dart';
import '../rerun.dart';
import '../study_store.dart';
import '../thumbnail.dart';
import '../cloud_sync.dart';
import '../drive_sync.dart';
import '../tiles.dart';
import '../mercator.dart' as merc;
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import '../transfer.dart';
import '../share_anchor.dart';
import 'credits_screen.dart';
import 'breakpoints.dart';
import 'nav.dart';
import '../nain.dart';
import 'walkable_cap_dialog.dart';
import 'regions_screen.dart';
import '../tutorial/samples.dart' show sampleMapFile;
import '../tutorial/tutorial.dart'
    show isHeldTutorialStudy, releaseTutorialHold, deleteHeldTutorialStudy;
import 'tutorial_screen.dart';
import 'pin_screen.dart';
import '../user_profile.dart';
import 'welcome_profile_screen.dart';
import 'nearby_send_screen.dart';
import 'nearby_receive_screen.dart';
import 'pipeline_screen.dart';
import 'results_screen.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _amber = Color(0xFFE8A28A);
const _teal = Color(0xFF3FB3C6);
const _green = Color(0xFF7BE38B);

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

class _StudiesScreenState extends State<StudiesScreen> with WidgetsBindingObserver {
  String get _docs => appDocs;

  bool _grid = true;
  StudySort _sort = StudySort.dateDesc;
  bool _backfilling = false;
  UpdateInfo? _updateInfo;

  /// One provider for the whole grid: the cards overlap heavily at this zoom,
  /// so sharing the cache means a handful of tiles cover the entire library.
  late final TileProvider _tiles =
      TileProvider(esriWorldImagery, Directory('$_docs/tiles'));

  File get _prefsFile => File('$_docs/library_prefs.json');

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    WidgetsBinding.instance.addObserver(this);
    _tiles.addListener(_onTiles);
    StudyRun.changes.addListener(_onRuns);
    // another device changed a pin or a correction
    CloudSync.onRemoteChange(() => _sync());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final flag = File('$_docs/onboarded');
      if (!flag.existsSync()) {
        // First run (P29): the tutorial — its first card is the one-screen
        // introduction this used to be. Finishing or skipping it writes the
        // flag, so it never opens by itself again; the analyst who skips it
        // goes straight to dropping a pin, as before.
        Navigator.of(context)
            .push<TutorialOutcome>(
                MaterialPageRoute(builder: (_) => const TutorialFlow()))
            .then((out) {
          if (!mounted) return;
          if (out == TutorialOutcome.skippedAtWelcome) {
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const PinScreen()))
                .then((_) => setState(() {}));
          } else {
            setState(() {});
          }
        });
      } else {
        _sync();
        _backfillThumbs();
        _checkMacUpdate();
      }
    });
  }

  /// P22: silent and non-blocking — [checkForUpdate] itself is macOS-only,
  /// throttled and never throws, so there is nothing to guard here.
  void _checkMacUpdate() {
    checkForUpdate(_docs).then((info) {
      if (mounted && info != null) setState(() => _updateInfo = info);
    });
  }

  void _onTiles() {
    if (mounted) setState(() {});
  }

  /// A run's progress changed, or a run started or ended. Coalesced to one
  /// rebuild per frame: the Library re-reads its folders when it builds.
  bool _runRebuildQueued = false;
  void _onRuns() {
    if (!mounted || _runRebuildQueued) return;
    _runRebuildQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runRebuildQueued = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tiles.removeListener(_onTiles);
    StudyRun.changes.removeListener(_onRuns);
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
  DateTime? _lastSync;

  /// P34: Drive has no push channel, so the Library asks again when the app
  /// comes back to the foreground. (iCloud tells us itself.)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && CloudSync.backend.pollsOnForeground) {
      _sync();
    }
  }

  Future<void> _sync({bool force = false}) async {
    // a polling backend is asked at most once a minute
    if (CloudSync.backend.pollsOnForeground) {
      final now = DateTime.now();
      if (!force && _lastSync != null && now.difference(_lastSync!) < const Duration(minutes: 1)) {
        return;
      }
      _lastSync = now;
    }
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

  /// L3.1 (all 5 OSes): the switch for syncing pins through Google Drive.
  /// On Apple devices, zero-login iCloud stays active by default and Google
  /// Drive is an opt-in cross-OS bridge.
  Widget _driveRow() {
    final on = DriveSyncControl.isOn;
    final apple = Platform.isIOS || Platform.isMacOS;
    final label = on
        ? 'Sync pins with Google Drive: on'
        : apple
            ? 'Sync: iCloud · Google Drive: off'
            : 'Sync pins with Google Drive: off';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: InkWell(
        key: const ValueKey('sync-drive-row'),
        onTap: _driveDialog,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
              on || apple
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_off_outlined,
              size: 15,
              color: on ? _teal : _dim,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: on ? _teal : _dim),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// L3.2: warn Apple iCloud users once their KVS usage reaches 80% of 1 MB.
  Widget _quotaBanner() {
    final q = CloudSync.lastQuota;
    if (q == null || !q.nearLimit) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('icloud-quota-banner'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: _amber.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const Icon(Icons.warning_amber_rounded, size: 18, color: _amber),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'iCloud sync is ${q.percent}% full (of Apple\'s 1 MB limit). '
            'Switch to Google Drive sync for unlimited pin & correction storage.',
            style: const TextStyle(fontSize: 12, color: _text, height: 1.35),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: _driveDialog,
          style: TextButton.styleFrom(
            foregroundColor: _teal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Switch', style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }

  Future<void> _driveDialog() async {
    final apple = Platform.isIOS || Platform.isMacOS;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        var on = DriveSyncControl.isOn;
        var busy = false;
        return StatefulBuilder(builder: (ctx, setD2) {
          return AlertDialog(
            backgroundColor: _surface,
            title: const Text('Sync pins with Google Drive',
                style: TextStyle(color: _text, fontSize: 17)),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(on ? 'On' : 'Off', style: const TextStyle(color: _text)),
                value: on,
                onChanged: busy
                    ? null
                    : (v) async {
                        setD2(() => busy = true);
                        if (v) {
                          final why = await DriveSyncControl.turnOn(docs: _docs);
                          if (why != null) _snack(why);
                        } else {
                          await DriveSyncControl.turnOff();
                        }
                        on = DriveSyncControl.isOn;
                        setD2(() => busy = false);
                        if (on || apple) _sync(force: true);
                        if (mounted) setState(() {});
                      },
              ),
              Text(
                apple
                    ? 'Pins and corrections only - results stay on this device. '
                        'Stored in your own Google Drive so Mac, iPhone, iPad, '
                        'Android, Linux and Windows share one library. Existing '
                        'iCloud pins merge into Drive automatically when turned on.'
                    : 'Pins and corrections only - results stay on this device. '
                        'Stored in your own Google Drive.',
                style: const TextStyle(color: _dim, fontSize: 13),
              ),
            ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Done', style: TextStyle(color: _dim))),
            ],
          );
        });
      }),
    );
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
    for (final e in _studies()) {
      if (e.status != StudyStatus.complete) continue;
      // never beside a run: a big payload's parse is gigabytes on its own
      if (StudyRun.active?.busy == true) break;
      // StudyThumb.read rejects the older normalised sketches, which carried no
      // geography and so cannot be placed against imagery — those get rebuilt.
      // The atlas sidecar is likewise version-checked, not just present: a
      // pre-v2 sidecar lacks the raw measures the atlas now prints.
      if (StudyThumb.read(e.dir) != null && _atlasSidecarCurrent(e.dir)) continue;
      if (!File('${e.dir}/engine_out.json').existsSync()) continue;
      try {
        // builds the thumbnail sketch and the atlas sidecar in one pass, so a
        // later export never has to parse the payload
        await buildStudySidecars(e.dir);
        if (!mounted) return;
        setState(() {});
      } catch (_) {
        // leave this one without a picture and carry on
      }
    }
    _backfilling = false;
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

  String? get _liveId {
    final r = StudyRun.active;
    return r != null && r.busy ? r.studyId : null;
  }

  List<StudyEntry> _studies() {
    final out = listStudies(_docs, liveId: _liveId);
    switch (_sort) {
      case StudySort.dateDesc:
        out.sort((a, b) => b.when.compareTo(a.when));
      case StudySort.dateAsc:
        out.sort((a, b) => a.when.compareTo(b.when));
      case StudySort.nameAsc:
        out.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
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
        child: SingleChildScrollView(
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
      ),
    );
    if (choice == null) return;
    setState(() => _sort = choice);
    _savePrefs();
  }

  /// Long-press menu: continue it, name it, send it to another device.
  Future<void> _studyMenu(StudyEntry e) async {
    final unfinished =
        e.status == StudyStatus.interrupted || e.status == StudyStatus.running;
    await showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        // scrolls: with a held tutorial study's two extra choices the menu
        // is taller than a sheet's share of a phone
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          // P29: the tutorial's own study, left behind when the app closed
          // before the tutorial ended — its two endings, here
          if (isHeldTutorialStudy(e.meta)) ...[
            ListTile(
              key: const ValueKey('library-tutorial-keep'),
              leading: const Icon(Icons.check_circle_outline, color: _text),
              title: const Text('Keep this study',
                  style: TextStyle(color: _text, fontSize: 15)),
              subtitle: const Text(
                  'Made by the tutorial - it stays, and syncs like any study',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                releaseTutorialHold(_docs, e.id);
                setState(() {});
              },
            ),
            ListTile(
              key: const ValueKey('library-tutorial-delete'),
              leading: const Icon(Icons.delete_outline, color: _amber),
              title: const Text('Delete it',
                  style: TextStyle(color: _amber, fontSize: 15)),
              subtitle: const Text('It never left this device',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                deleteHeldTutorialStudy(_docs, e.id);
                setState(() {});
              },
            ),
          ],
          if (unfinished)
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded, color: _text),
              title: Text(e.status == StudyStatus.running ? 'Open the running analysis' : 'Continue',
                  style: const TextStyle(color: _text, fontSize: 15)),
              subtitle: Text(e.stateLine(DateTime.now()),
                  style: const TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                _continue(e);
              },
            ),
          if (unfinished && e.hasPayload)
            ListTile(
              leading: const Icon(Icons.map_outlined, color: _text),
              title: const Text('Open the radii finished so far',
                  style: TextStyle(color: _text, fontSize: 15)),
              onTap: () {
                Navigator.pop(ctx);
                _openResults(e);
              },
            ),
          if (e.status == StudyStatus.interrupted && e.checkpoint != null)
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined, color: _amber),
              title: const Text('Discard the saved analysis',
                  style: TextStyle(color: _amber, fontSize: 15)),
              subtitle: const Text('Continuing then starts the analysis from zero',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                _discardSaved(e);
              },
            ),
          if (!e.meta.containsKey('stub'))
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline, color: _text),
              title: const Text('Rename', style: TextStyle(color: _text, fontSize: 15)),
              onTap: () {
                Navigator.pop(ctx);
                _rename(e);
              },
            ),
          if (e.status == StudyStatus.complete)
            ListTile(
              leading: const Icon(Icons.history, color: _text),
              title: const Text('Re-run…', style: TextStyle(color: _text, fontSize: 15)),
              subtitle: const Text('Add or remove radii, recompute, or move the pin',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                _rerunMenu(e);
              },
            ),
          if (e.status == StudyStatus.complete)
            ListTile(
              leading: const Icon(Icons.ios_share, color: _text),
              title: const Text('Send to another device',
                  style: TextStyle(color: _text, fontSize: 15)),
              subtitle: const Text('Full study - opens without recomputing',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () async {
                Navigator.pop(ctx);
                final how = await showModalBottomSheet<String>(
                  context: context,
                  backgroundColor: _surface,
                  builder: (c) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    ListTile(
                      leading: const Icon(Icons.ios_share, color: _text),
                      title: const Text('Share…',
                          style: TextStyle(color: _text, fontSize: 15)),
                      subtitle: const Text('The usual share sheet - AirDrop, Mail, Files',
                          style: TextStyle(color: _dim, fontSize: 12)),
                      onTap: () => Navigator.pop(c, 'share'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.wifi_tethering, color: _text),
                      title: const Text('Nearby (same Wi-Fi)',
                          style: TextStyle(color: _text, fontSize: 15)),
                      subtitle: const Text(
                          'Straight to your other device - any mix of Android, iPhone, iPad, Mac',
                          style: TextStyle(color: _dim, fontSize: 12)),
                      onTap: () => Navigator.pop(c, 'nearby'),
                    ),
                  ])),
                );
                if (how == null || !mounted) return;
                if (how == 'nearby') {
                  final note = await Navigator.of(context).push<String>(
                      MaterialPageRoute(
                          builder: (_) => NearbySendScreen(
                              docs: _docs, studyId: e.id, name: e.name)));
                  if (note != null) _snack(note);
                  return;
                }
                try {
                  await shareStudy(_docs, e.id, e.name,
                      origin: shareAnchor(context));
                } catch (err) {
                  _snack('$err');
                }
              },
            ),
          if (!e.meta.containsKey('stub'))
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
                        lat: e.lat,
                        lon: e.lon,
                        studyM: e.customStudyM ? e.studyM : null,
                        radii: e.radii,
                        includePrivate: e.includePrivate,
                        excludeMotorways: e.excludeMotorways,
                        graphVariant: e.graphVariant,
                        excludeShadowFootways: e.excludeShadowFootways,
                        splitCurvedRoads: e.splitCurvedRoads,
                        name: e.name,
                      ),
                      origin: shareAnchor(context));
                } catch (err) {
                  _snack('$err');
                }
              },
            ),
          if (!isHeldTutorialStudy(e.meta) && e.status != StudyStatus.running)
            ListTile(
              key: const ValueKey('library-study-delete'),
              leading: const Icon(Icons.delete_outline, color: _amber),
              title: const Text('Delete study…',
                  style: TextStyle(color: _amber, fontSize: 15)),
              subtitle: const Text('Remove from this device',
                  style: TextStyle(color: _dim, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                _deleteStudy(e);
              },
            ),
          const SizedBox(height: 8),
        ])),
      ),
    );
  }

  Future<void> _deleteStudy(StudyEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: Text('Delete "${e.title}"?',
            style: const TextStyle(color: _text, fontSize: 17)),
        content: const Text(
          'Removes this study and its saved results from this device. '
          'If cloud sync is on, it is also removed from your other devices.',
          style: TextStyle(color: _dim, fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: _dim))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete', style: TextStyle(color: _amber))),
        ],
      ),
    );
    if (ok != true) return;
    final shouldSyncDelete = studySyncs(_docs, e.id);
    final variant = e.graphVariant;
    final region = e.isRegion;
    try {
      final d = Directory(e.dir);
      if (d.existsSync()) d.deleteSync(recursive: true);
      if (shouldSyncDelete) {
        unawaited(recordStudyDelete(
          _docs,
          e.id,
          graphVariant: variant,
          isRegion: region,
        ));
      }
    } catch (err) {
      _snack('$err');
    }
    if (mounted) setState(() {});
  }

  Future<void> _importMenu() async {
    final how = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined, color: _text),
            title: const Text('Import file…',
                style: TextStyle(color: _text, fontSize: 15)),
            subtitle: const Text('Open a .zip study bundle or .sspin pin file',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          ListTile(
            leading: const Icon(Icons.wifi_tethering, color: _text),
            title: const Text('Receive nearby (same Wi-Fi)',
                style: TextStyle(color: _text, fontSize: 15)),
            subtitle: const Text('Scan QR or enter pairing code from another device',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'nearby'),
          ),
          const SizedBox(height: 8),
        ]),
        ),
      ),
    );
    if (how == null || !mounted) return;
    if (how == 'nearby') {
      await _receiveNearby();
    } else {
      await _import();
    }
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
      await _showImport(await importFile(_docs, file.path));
    } catch (e) {
      _snack('$e');
    }
  }

  /// P35: scan or type a code from a nearby device; the file arrives and is
  /// imported exactly as a picked one is.
  Future<void> _receiveNearby() async {
    try {
      final res = await Navigator.of(context).push<ImportResult>(
          MaterialPageRoute(builder: (_) => NearbyReceiveScreen(docs: _docs)));
      if (res != null) await _showImport(res);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _showImport(ImportResult res) async {
    try {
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
                      initialStudyM: p.studyM,
                      initialRadii: p.radii,
                      initialIncludePrivate: p.includePrivate,
                      initialExcludeMotorways: p.excludeMotorways,
                      initialGraphVariant: p.graphVariant,
                      initialExcludeShadowFootways: p.excludeShadowFootways,
                      initialSplitCurvedRoads: p.splitCurvedRoads,
                      initialName: p.name)))
              .then((_) => setState(() {}));
        case ImportKind.unknown:
          _snack(res.message);
      }
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _rename(StudyEntry e) async {
    final ctl = TextEditingController(text: e.name ?? '');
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
    renameStudy(_docs, e.id, name);
    setState(() {});
  }

  Future<void> _discardSaved(StudyEntry e) async {
    final c = e.checkpoint;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('Discard the saved analysis?',
            style: TextStyle(color: _text, fontSize: 17)),
        content: Text(
            c == null || !c.usable
                ? 'It cannot be continued by this version of the app anyway. '
                    'The study stays, set up and ready to run.'
                : 'It is ${c.percent} done (saved ${savedWhen(c.saved, DateTime.now())}). '
                    'This cannot be undone: continuing starts from zero. The '
                    'study itself stays.',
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
    if (ok != true) return;
    try {
      File('${e.dir}/$checkpointFile').deleteSync();
    } catch (_) {}
    setState(() {});
  }

  Future<void> _continue(StudyEntry e) async {
    await continueStudy(context, e);
    if (mounted) setState(() {});
  }

  /// Open whatever results the study has on disk.
  Future<void> _openResults(StudyEntry e) async {
    // P31: a study computed before the owner's ruling carries NAIN as
    // NC^1.2/(TD+2); it is brought to the paper's formula from its own NC
    // and TD — no re-run — once, the first time it is opened.
    if (studyNainFormula(e.meta) != nainFormulaPaper) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          backgroundColor: _surface,
          content: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: _text)),
            SizedBox(width: 16),
            Flexible(
              child: Text('Updating NAIN to the paper\'s formula - no re-run…',
                  style: TextStyle(color: _text)),
            ),
          ]),
        ),
      );
      try {
        await ensurePaperNain(e.dir, rebuildSidecars: buildStudySidecars);
      } catch (_) {
        // the study opens with the NAIN it has; the legend names which
      } finally {
        if (mounted) Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
    }
    final path = '${e.dir}/engine_out.json';
    // read + decode off the UI thread: big studies are 25-100 MB of JSON
    final results =
        await parseStudyFileBg(path, e.lat, e.lon, graphVariant: e.graphVariant);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultsScreen(
              results: results,
              place: e.coords,
              studyName: e.name,
              gates: const [],
              studyId: e.id,
              // P26: a region study has no circle — its edge band shows as
              // faded streets, from the engine's own in-study flags
              studyM: e.isRegion ? null : e.studyM,
              // L5: routes can be traced on a reopened study — the graph is
              // rebuilt on first use, which needs no analysis
              onPrepareRoute: () => prepareRouting(
                  StudyParams(
                    lat: e.lat,
                    lon: e.lon,
                    studyM: e.studyM,
                    radii: e.radii.isEmpty ? const [400.0, 800.0, 1200.0, 2000.0] : e.radii,
                    includePrivate: e.includePrivate,
                    excludeMotorways: e.excludeMotorways,
                    graphVariant: e.graphVariant,
                    excludeShadowFootways: e.excludeShadowFootways,
                    splitCurvedRoads:
                        readStudyMeta(e.dir)?['split_curved_roads'] == true,
                    docs: _docs,
                    studyBox: e.studyBox,
                    regionName: e.regionName,
                  ),
                  const [],
                  // P29: a kept tutorial sample routes on its own map
                  mapPath: File('${e.dir}/$sampleMapFile').existsSync()
                      ? '${e.dir}/$sampleMapFile'
                      : null),
              onReRun: (req, onProgress) =>
                  handleRerun(e.dir, _docs, req, onProgress: onProgress),
              onMovePin: e.isRegion ? null : () => _movePin(e),
            )));
  }

  /// §2's Move pin: a new pin, then a full re-run — see the matching method
  /// in pipeline_screen.dart, which this mirrors for a study opened straight
  /// from the Library rather than from a live StudyRun.
  Future<void> _movePin(StudyEntry e) async {
    final latCtl = TextEditingController(text: e.lat.toStringAsFixed(4));
    final lonCtl = TextEditingController(text: e.lon.toStringAsFixed(4));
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

    final plan = planMovedStudy(_docs, e.dir, newLat, newLon);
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
    if (mounted) setState(() {});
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

  /// §2's Re-run… sheet, reached from the Library without opening results
  /// first — the same four choices results_screen.dart offers, dispatched
  /// through the same lib/rerun.dart:handleRerun.
  Future<void> _rerunMenu(StudyEntry e) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          const ListTile(
            title: Text('Re-run…', style: TextStyle(color: _text, fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.add_circle_outline, color: _text),
            title: const Text('Add radii…', style: TextStyle(color: _text)),
            subtitle: const Text('Exact — costs only the new radii',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'add'),
          ),
          ListTile(
            leading: const Icon(Icons.remove_circle_outline, color: _text),
            title: const Text('Remove radii…', style: TextStyle(color: _text)),
            subtitle: const Text('No compute — just fewer columns',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'remove'),
          ),
          ListTile(
            leading: const Icon(Icons.refresh, color: _text),
            title: const Text('Recompute all', style: TextStyle(color: _text)),
            subtitle: const Text('Whole study, current settings',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'recompute'),
          ),
          ListTile(
            key: const ValueKey('library-rerun-toggle-curves'),
            leading: Icon(
              e.splitCurvedRoads ? Icons.timeline : Icons.alt_route,
              color: const Color(0xFF3FB3C6),
            ),
            title: Text(
              e.splitCurvedRoads
                  ? 'Switch curve splitting OFF & recompute'
                  : 'Switch curve splitting ON & recompute',
              style: const TextStyle(color: _text),
            ),
            subtitle: Text(
              e.splitCurvedRoads
                  ? 'Keep curved roads continuous between junctions (default)'
                  : 'Split curved roads at bends (${e.isPedestrian ? "1.5" : "3"} m, depthmapX style)',
              style: const TextStyle(color: _dim, fontSize: 12),
            ),
            onTap: () => Navigator.pop(ctx, 'toggle_curves'),
          ),
          // P26: a region study has no pin to move and no vehicular sibling
          if (!e.isRegion)
          ListTile(
            leading: const Icon(Icons.pin_drop_outlined, color: _text),
            title: const Text('Move pin…', style: TextStyle(color: _text)),
            subtitle: const Text(
                'A new study at a new pin — this is always a full re-run',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'move'),
          ),
          if (!e.isRegion)
          ListTile(
            leading: const Icon(Icons.directions_walk, color: _text),
            title: Text(
                e.isPedestrian
                    ? 'Run as vehicular network…'
                    : 'Run as walkable network…',
                style: const TextStyle(color: _text)),
            subtitle: const Text(
                'Same pin, radii and private setting — a sibling study; this one is untouched',
                style: TextStyle(color: _dim, fontSize: 12)),
            onTap: () => Navigator.pop(ctx, 'variant'),
          ),
          const SizedBox(height: 8),
        ]),
        ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'move') {
      await _movePin(e);
      return;
    }
    if (choice == 'variant') {
      await _runAsVariant(e);
      return;
    }
    final current = [for (final r in e.radii) r];
    List<double>? picked;
    if (choice == 'add') {
      picked = await _pickRadiiDialog(
          title: 'Add radii',
          candidates: [
            for (final r in PinScreen.allRadii)
              if (!current.contains(r) &&
                  // P26: walkable stops at 2 km; a region study cannot pass
                  // its own largest radius (that widens its faded band)
                  (!e.isPedestrian || r <= walkableMaxRadiusM) &&
                  (e.isRegion
                      ? r <= current.reduce(math.max)
                      : radiusFitsMap(e.studyM, current, r)))
                r
          ],
          confirmLabel: 'Add');
    } else if (choice == 'remove') {
      if (current.length <= 1) {
        _snack('A study must keep at least one radius');
        return;
      }
      picked = await _pickRadiiDialog(
          title: 'Remove radii', candidates: current, confirmLabel: 'Remove');
    }
    if (choice != 'recompute' &&
        choice != 'toggle_curves' &&
        (picked == null || picked.isEmpty)) {
      return;
    }
    if (!mounted) return;
    if ((choice == 'recompute' || choice == 'toggle_curves') &&
        !await confirmWalkableCap(context,
            radii: current,
            hasRn: e.includeRn,
            graphVariant: e.graphVariant,
            sibling: false,
            studyM: e.isRegion ? null : e.studyM,
            customStudyM: e.customStudyM)) {
      return;
    }

    final req = switch (choice) {
      'add' => AddRadii(picked!),
      'remove' => RemoveRadii(picked!),
      'toggle_curves' => RecomputeWithCurveSplitting(!e.splitCurvedRoads),
      _ => const RecomputeAll(),
    };
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: _surface,
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: _text)),
          SizedBox(width: 16),
          Flexible(child: Text('Re-running…', style: TextStyle(color: _text))),
        ]),
      ),
    );
    try {
      await handleRerun(e.dir, _docs, req, onProgress: (_, _) {});
    } catch (err) {
      if (mounted) _snack('$err');
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) setState(() {});
    }
  }

  /// Item 5: same pin, radii and private setting, computed as the OTHER
  /// graph variant — a new sibling study (its own id), the original
  /// untouched. `handleRerun` returns the SIBLING's results here, not the
  /// study this menu was opened from, so the screen it opens is the new one.
  Future<void> _runAsVariant(StudyEntry e) async {
    final other = e.isPedestrian ? 'vehicular' : 'pedestrian';
    if (!await confirmWalkableCap(context,
        radii: e.radii,
        hasRn: e.includeRn,
        graphVariant: other,
        sibling: true,
        studyM: e.studyM)) {
      return;
    }
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: _surface,
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: _text)),
          SizedBox(width: 16),
          Flexible(child: Text('Running…', style: TextStyle(color: _text))),
        ]),
      ),
    );
    try {
      final results = await handleRerun(e.dir, _docs, RunAsVariant(other), onProgress: (_, _) {});
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      setState(() {});
      final newDir = '$_docs/studies/${studyIdFor(e.lat, e.lon, other)}';
      final sibling = readStudy(newDir);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ResultsScreen(
                results: results,
                place: e.coords,
                studyName: sibling?.name ?? e.name,
                gates: const [],
                studyId: sibling?.id,
                studyM: sibling?.studyM ?? e.studyM,
                splitCurvedRoads: sibling?.splitCurvedRoads ?? e.splitCurvedRoads,
                onPrepareRoute: () => prepareRouting(
                    StudyParams(
                      lat: e.lat,
                      lon: e.lon,
                      studyM: sibling?.studyM ?? e.studyM,
                      radii: (sibling?.radii ?? e.radii).isEmpty
                          ? const [400.0, 800.0, 1200.0, 2000.0]
                          : (sibling?.radii ?? e.radii),
                      includePrivate: e.includePrivate,
                      excludeMotorways: sibling?.excludeMotorways ?? e.excludeMotorways,
                      graphVariant: other,
                      excludeShadowFootways: sibling?.excludeShadowFootways ?? true,
                      splitCurvedRoads: sibling?.splitCurvedRoads ?? e.splitCurvedRoads,
                      docs: _docs,
                    ),
                    const []),
                onReRun: (req, onProgress) =>
                    handleRerun(newDir, _docs, req, onProgress: onProgress),
                onMovePin: () => _movePin(sibling ?? e),
              )));
    } catch (err) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) _snack('$err');
    }
  }

  Future<List<double>?> _pickRadiiDialog(
      {required String title,
      required List<double> candidates,
      required String confirmLabel}) {
    final picked = <double>{};
    return showDialog<List<double>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: _surface,
          title: Text(title, style: const TextStyle(color: _text, fontSize: 17)),
          content: candidates.isEmpty
              ? const Text('Nothing available.', style: TextStyle(color: _dim))
              : SizedBox(
                  width: 280,
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final r in candidates)
                      FilterChip(
                        label: Text('R${r.round()}'),
                        selected: picked.contains(r),
                        onSelected: (v) => setD(() => v ? picked.add(r) : picked.remove(r)),
                        selectedColor: const Color(0xFFE23B2B),
                        backgroundColor: _bg,
                        labelStyle: TextStyle(
                            color: picked.contains(r) ? _text : _dim, fontSize: 12.5),
                        side: BorderSide(color: picked.contains(r) ? const Color(0xFFE23B2B) : _border),
                      ),
                  ]),
                ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: _dim))),
            TextButton(
                onPressed: picked.isEmpty ? null : () => Navigator.pop(ctx, picked.toList()),
                child: Text(confirmLabel, style: const TextStyle(color: _text))),
          ],
        ),
      ),
    );
  }

  Future<void> _open(StudyEntry e) async {
    switch (e.status) {
      case StudyStatus.running:
      case StudyStatus.interrupted:
        // one tap: continue it (or re-attach to it)
        await _continue(e);
        return;
      case StudyStatus.fromCloud when e.isRegion:
        // P26: a region study from another device runs over its region's
        // own cells, which this device may not have. It is started from the
        // Regions page, where the region is (or can be) downloaded.
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: _surface,
            title: const Text('A region study from another device',
                style: TextStyle(color: _text, fontSize: 17)),
            content: Text(
                'Its results stay on the device that computed them. To run it '
                'here, the region${e.regionName == null ? '' : ' "${e.regionName}"'} '
                'must be downloaded on this device - then choose "Analyse this '
                'region" on the Regions page.',
                style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.4)),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Not now', style: TextStyle(color: _dim))),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Open Regions', style: TextStyle(color: _text))),
            ],
          ),
        );
        if (go == true && mounted) {
          await Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const RegionsScreen()));
          if (mounted) setState(() {});
        }
        return;
      case StudyStatus.fromCloud:
        // A study that arrived from another device carries its pin and
        // corrections but no results — those stay where they were computed.
        // Send it to the pin screen set up and ready to run.
        await Navigator.of(context)
            .push(MaterialPageRoute(
                builder: (_) => PinScreen(
                      initialLat: e.lat,
                      initialLon: e.lon,
                      initialStudyM: e.customStudyM ? e.studyM : null,
                      initialRadii: e.radii,
                      initialIncludePrivate: e.includePrivate,
                      initialExcludeMotorways: e.excludeMotorways,
                      initialGraphVariant: e.graphVariant,
                      initialExcludeShadowFootways: e.excludeShadowFootways,
                      initialSplitCurvedRoads: e.splitCurvedRoads,
                      initialName: e.name,
                    )))
            .then((_) => setState(() {}));
        return;
      case StudyStatus.complete:
        break;
    }
    // Old numbers deserve a warning BEFORE they are read, not after. A study
    // computed before build 25 holds finite-radius values the engine no longer
    // stands behind (the radius bounded the destination, not the route).
    if (!mounted) return;
    if (studyNeedsRerun(e.meta, e.dir)) {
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
                  initialLat: e.lat,
                  initialLon: e.lon,
                  initialStudyM: e.customStudyM ? e.studyM : null,
                  initialRadii: e.radii,
                  initialIncludePrivate: e.includePrivate,
                  initialExcludeMotorways: e.excludeMotorways,
                  initialGraphVariant: e.graphVariant,
                  initialExcludeShadowFootways: e.excludeShadowFootways,
                  initialSplitCurvedRoads: e.splitCurvedRoads,
                  initialName: e.name,
                )));
        if (mounted) setState(() {});
        return;
      }
    }
    if (!mounted) return;
    await _openResults(e);
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _humanDate(String raw) {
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
          width: 40,
          height: 38,
          decoration: BoxDecoration(
            color: on ? const Color(0xFF232C36) : _surface,
            border: Border.all(color: on ? const Color(0xFF3A4552) : _border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, size: 17, color: on ? _text : _dim),
        ),
      ),
    );
  }

  /// "Running now - 45%" for the live study, from the run itself.
  String _stateLine(StudyEntry e) {
    if (e.status == StudyStatus.running) {
      final r = StudyRun.active;
      if (r != null && r.studyId == e.id) {
        return r.stages[2] == StageState.running
            ? 'Running now - ${(r.progress * 100).floor()}% analysed'
            : 'Running now - ${r.stages[3] == StageState.running ? 'writing results' : 'preparing the network'}';
      }
    }
    return e.stateLine(DateTime.now());
  }

  Color _stateColor(StudyEntry e) =>
      e.status == StudyStatus.running ? _teal : _amber;

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 9,
                letterSpacing: 1.0,
                color: color,
                fontFamily: 'IBMPlexMono')),
      );

  /// One study as a little map. The picture is the point: a grid of coordinates
  /// tells you nothing, a grid of networks is recognisable at a glance.
  Widget _gridCard(StudyEntry e) {
    final saved = _humanDate(e.when);
    final named = e.name != null;
    final thumb = StudyThumb.read(e.dir);
    final stale = e.status == StudyStatus.complete && studyNeedsRerun(e.meta, e.dir);
    final unfinished =
        e.status == StudyStatus.interrupted || e.status == StudyStatus.running;
    // areaWords, not integer km: a 500 m study read "0 km"
    final km = areaWords(e.studyM);
    return GestureDetector(
      onSecondaryTapUp: (_) => _studyMenu(e),
      child: InkWell(
        onTap: () => _open(e),
        onLongPress: () => _studyMenu(e),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(
                color: unfinished
                    ? _stateColor(e).withValues(alpha: 0.6)
                    : _border),
            borderRadius: BorderRadius.circular(14),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: Container(
                    color: const Color(0xFF0C1015),
                    child: thumb == null
                        ? Center(
                            child: Icon(
                                unfinished
                                    ? Icons.hourglass_bottom
                                    : Icons.location_on,
                                color: const Color(0xFF3A4552),
                                size: 22))
                        : CustomPaint(
                            painter:
                                ThumbPainter(thumb, tiles: _tilesFor(thumb))),
                  ),
                ),
                if (unfinished)
                  Positioned(
                    left: 8,
                    top: 8,
                    right: 8,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: _badge(
                          e.status == StudyStatus.running
                              ? 'RUNNING'
                              : 'INTERRUPTED',
                          _stateColor(e)),
                    ),
                  ),
                if (isHeldTutorialStudy(e.meta) && !unfinished)
                  Positioned(
                    left: 8,
                    top: 8,
                    right: 8,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: _badge('TUTORIAL - NOT KEPT', _amber),
                    ),
                  ),
                if ((e.excludeMotorways && !e.isPedestrian) ||
                    e.isPedestrian ||
                    e.splitCurvedRoads)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    right: 8,
                    // P26: a region study is walkable too; REGION says both
                    // that and that it covers a whole region, not a circle
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (e.isPedestrian)
                          e.isRegion
                              ? _badge('REGION', _teal)
                              : _badge('WALKABLE', _green),
                        if (e.excludeMotorways && !e.isPedestrian)
                          _badge('NO MOTORWAYS', _teal),
                        if (e.splitCurvedRoads) _badge('SPLIT CURVES', _teal),
                      ],
                    ),
                  ),
              ]),
            ),
            if (e.status == StudyStatus.running)
              LinearProgressIndicator(
                value: StudyRun.active?.progress,
                minHeight: 2,
                backgroundColor: _border,
                color: _teal,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 4, 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight:
                                    named ? FontWeight.w600 : FontWeight.normal,
                                fontFamily: named ? null : 'IBMPlexMono',
                                color: _text)),
                        const SizedBox(height: 2),
                        Text(
                            unfinished
                                ? _stateLine(e)
                                : e.status == StudyStatus.fromCloud
                                    ? '$km · tap to run'
                                    : stale
                                        ? '$km · re-run needed'
                                        : '$km · $saved',
                            maxLines: unfinished ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11,
                                color: unfinished
                                    ? _stateColor(e)
                                    : e.status == StudyStatus.fromCloud || stale
                                        ? _amber
                                        : _dim)),
                      ]),
                ),
                SizedBox(
                  width: 30,
                  height: 30,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: 'Study options',
                    icon: const Icon(Icons.more_horiz, size: 17, color: _dim),
                    onPressed: () => _studyMenu(e),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _listCard(StudyEntry e) {
    final saved = _humanDate(e.when);
    final named = e.name != null;
    final stale = e.status == StudyStatus.complete && studyNeedsRerun(e.meta, e.dir);
    final unfinished =
        e.status == StudyStatus.interrupted || e.status == StudyStatus.running;
    final gates = (e.meta['gates'] as num?)?.toInt() ?? 0;
    final badges = <Widget>[
      if (e.isPedestrian)
        e.isRegion ? _badge('REGION', _teal) : _badge('WALKABLE', _green),
      if (e.excludeMotorways && !e.isPedestrian) _badge('NO MOTORWAYS', _teal),
      if (e.splitCurvedRoads) _badge('SPLIT CURVES', _teal),
      if (isHeldTutorialStudy(e.meta)) _badge('TUTORIAL - NOT KEPT', _amber),
    ];
    final metaParts = e.isRegion
        ? <String>[
            e.regionName ?? 'Whole region',
            'up to ${e.radii.isEmpty ? 2 : (e.radii.reduce(math.max) / 1000).toStringAsFixed(1)} km',
            saved,
            if (e.splitCurvedRoads) 'split curves',
          ]
        : <String>[
            areaWords(e.studyM),
            if (gates > 0) '$gates gates',
            if (named) e.coords,
            saved,
            if (e.includePrivate) 'private roads',
            if (e.excludeMotorways) 'no motorways',
            if (e.splitCurvedRoads) 'split curves',
          ];
    return GestureDetector(
      onSecondaryTapUp: (_) => _studyMenu(e),
      child: InkWell(
        onTap: () => _open(e),
        onLongPress: () => _studyMenu(e),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          decoration: BoxDecoration(
            color: _surface,
            border: Border.all(
                color: unfinished
                    ? _stateColor(e).withValues(alpha: 0.6)
                    : _border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            Icon(unfinished ? Icons.hourglass_bottom : Icons.location_on,
                color:
                    unfinished ? _stateColor(e) : const Color(0xFFFF5C38),
                size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight:
                                named ? FontWeight.w600 : FontWeight.normal,
                            fontFamily: named ? null : 'IBMPlexMono',
                            color: _text)),
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Wrap(spacing: 6, runSpacing: 4, children: badges),
                    ],
                    const SizedBox(height: 4),
                    Text(metaParts.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: _dim)),
                    if (unfinished) ...[
                      const SizedBox(height: 3),
                      Text(_stateLine(e),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11.5, color: _stateColor(e))),
                    ],
                    if (stale) ...[
                      const SizedBox(height: 3),
                      const Text('Computed before the radius fix · re-run needed',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: _amber)),
                    ],
                  ]),
            ),
            IconButton(
              tooltip: 'Study options',
              icon: const Icon(Icons.more_horiz, color: _dim, size: 19),
              onPressed: () => _studyMenu(e),
            ),
          ]),
        ),
      ),
    );
  }

  /// P22: a newer Mac build exists. Never shown on iOS — [_updateInfo] is
  /// only ever set from a macOS-only check.
  Widget _updateBanner() {
    final info = _updateInfo;
    if (info == null) return const SizedBox.shrink();
    // info.url is remote data reaching Process.run('open', ...) directly —
    // no button at all beats a best-effort open of something unexpected.
    final canDownload = isTrustedDownloadUrl(info.url);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: 0.1),
        border: Border.all(color: _teal),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.system_update, size: 18, color: _teal),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Build ${info.build} is available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w600, color: _text)),
              if (info.notes.isNotEmpty)
                Text(info.notes,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: _dim, height: 1.3)),
            ]),
          ),
        ]),
        // The project's own rule for identifying a Mac build is its sha256,
        // not its version number — shown so the person can check what they
        // downloaded against it.
        if (info.sha256.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 28),
            child: Text('sha256 ${info.sha256}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10.5, color: _dim, fontFamily: 'IBMPlexMono')),
          ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              TextButton(
                onPressed: () {
                  skipUpdate(_docs, info.build);
                  setState(() => _updateInfo = null);
                },
                child: const Text('Skip this build',
                    style: TextStyle(fontSize: 12.5, color: _dim)),
              ),
              if (canDownload)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _text,
                    foregroundColor: _bg,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () async {
                    try {
                      await Process.run(
                          Platform.isLinux ? 'xdg-open' : 'open', [info.url]);
                    } catch (_) {}
                  },
                  child: const Text('Download',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  /// The top of the Library when a run was cut short (P9): the most recent
  /// interrupted study, what it got to, and Continue. One tap — no pin
  /// screen, no typing.
  Widget _continueBanner(List<StudyEntry> studies) {
    final live = studies.where((e) => e.status == StudyStatus.running).toList();
    final stopped = studies.where((e) => e.status == StudyStatus.interrupted).toList()
      ..sort((a, b) {
        final ta = a.checkpoint?.saved.toIso8601String() ?? a.when;
        final tb = b.checkpoint?.saved.toIso8601String() ?? b.when;
        return tb.compareTo(ta);
      });
    final e = live.isNotEmpty ? live.first : (stopped.isNotEmpty ? stopped.first : null);
    if (e == null) return const SizedBox.shrink();
    final running = e.status == StudyStatus.running;
    final more = stopped.length - (running ? 0 : 1);
    final color = running ? _teal : _green;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        Icon(running ? Icons.sync : Icons.restore, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w600, color: _text)),
            Text(
                '${_stateLine(e)}${more > 0 ? ' · $more more interrupted below' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: _dim, height: 1.3)),
          ]),
        ),
        const SizedBox(width: 8),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _text,
            foregroundColor: _bg,
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          onPressed: () => _continue(e),
          child: Text(running ? 'Open' : 'Continue',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  Future<void> _editProfile() async {
    final updated =
        await showEditProfileDialog(context, UserProfile.load(_docs));
    if (updated == null) return;
    UserProfile.save(_docs, updated);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final studies = _studies();
    final profile = UserProfile.load(_docs);
    return WindowTitle(
      title: profile?.possessiveAppTitle ?? 'SpaceSyntax App',
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            final wide = isWide(c);
            // Phone: the 560-wide column, two cards across (unchanged).
            // Tablet and desktop (P23): the Library fills the window and the
            // grid takes as many columns as the width holds.
            final pad = wide ? 24.0 : 20.0;
            final page = Padding(
                padding: EdgeInsets.all(pad),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  BrandTitleLockup(
                    profile: profile,
                    iconSize: 28,
                    fontSize: 18,
                    onTap: _editProfile,
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    const Expanded(
                      child: Text('Studies',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: _text)),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: RoundNavButton(
                        icon: Icons.public,
                        tooltip: 'Map regions (${Platform.isMacOS ? '⌘' : 'Ctrl+'}R)',
                        onTap: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const RegionsScreen()))
                            .then((_) => setState(() {})),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: RoundNavButton(
                        icon: Icons.file_download_outlined,
                        tooltip: 'Import study or pin',
                        onTap: _importMenu,
                      ),
                    ),
                    RoundNavButton(
                      icon: Icons.menu_book_outlined,
                      tooltip: 'Credits',
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const CreditsScreen())),
                    ),
                  ]),
                  Text('${studies.length} saved on this device',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _dim)),
                  _driveRow(),
                  _quotaBanner(),
                  _continueBanner(studies),
                  _updateBanner(),
                  if (studies.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      Flexible(
                        child: InkWell(
                          onTap: _pickSort,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: _surface,
                              border: Border.all(color: _border),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.swap_vert, size: 15, color: _dim),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(_sort.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, color: _text)),
                              ),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Spacer(),
                      _viewToggle(Icons.grid_view_rounded, true, 'Thumbnails'),
                      const SizedBox(width: 6),
                      _viewToggle(Icons.view_list_rounded, false, 'List'),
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
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: wide
                                      ? libraryColumns(c.maxWidth - 2 * pad)
                                      : 2,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                  childAspectRatio: wide ? 1.04 : 0.86,
                                ),
                                itemBuilder: (_, i) => _gridCard(studies[i]),
                              )
                            : ListView.separated(
                                itemCount: studies.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 10),
                                itemBuilder: (_, i) => _listCard(studies[i]),
                              ),
                  ),
                  const SizedBox(height: 12),
                  // on a wide screen the button keeps a button's width,
                  // bottom right, rather than a 1,500 px bar
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: wide ? sidePanelWidth : double.infinity,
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
                  ),
                ]),
              );
            return wide
                ? page
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: page,
                    ),
                  );
          }),
        ),
      ),
    );
  }
}

/// How many Library cards fit across [available] points on a wide screen:
/// cards about 280-320 points wide, never fewer than the phone's two (P23).
int libraryColumns(double available) =>
    math.max(2, ((available + _gridGap) / (_minCardWidth + _gridGap)).floor());

const _minCardWidth = 280.0;
const _gridGap = 10.0; // the grid's crossAxisSpacing
