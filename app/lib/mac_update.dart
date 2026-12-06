// Mac update notice (P22, docs/mac-auto-update-2026-09-21.md). iPhone and
// iPad already update through TestFlight; the Mac app has no path of any
// kind today, so a new DMG changes only the download link until someone
// happens to go and fetch it.
//
// Sparkle was declined for this build: a new EdDSA signing key in a project
// that has already lost one and burned another, for a benefit — a dragless
// install — smaller than just telling the analyst. Instead: a small manifest
// at a fixed tag, the same URL shape the app already uses for map cells, so
// no new host and no GitHub API call.
//
// The app never downloads or replaces itself. Writing into /Applications
// needs privileges this app does not have, and a self-replace that fails
// half way destroys a working install — the DMG is still fetched by the
// person, in the browser, as now.

import 'dart:convert';
import 'dart:io';

const _macManifestUrl =
    'https://github.com/leandrop0x/ss-extracts/releases/download/mac-latest/mac-latest.json';
const _linuxManifestUrl =
    'https://github.com/leandrop0x/ss-extracts/releases/download/linux-latest/linux-latest.json';

String get _manifestUrl =>
    Platform.isLinux ? _linuxManifestUrl : _macManifestUrl;

const _throttle = Duration(hours: 24);

class UpdateInfo {
  final int build;
  final String short;
  final String url;
  final String sha256;
  final String notes;
  const UpdateInfo({
    required this.build,
    required this.short,
    required this.url,
    required this.sha256,
    required this.notes,
  });
}

/// Overridable so tests never touch the network.
typedef ManifestFetcher = Future<String?> Function();

/// This app's own build number, read from the `Info.plist` beside
/// `Platform.resolvedExecutable` (the same bundle-relative idiom
/// `engine.dart` uses for the engine library) — no `package_info_plus`.
/// [path] overrides the file for tests; production always reads the real
/// bundle. Anything short of a clean `CFBundleVersion` integer — a missing
/// file, a stripped key, a non-numeric value — is null, not a crash.
int? readOwnBuildNumber({String? path}) {
  if (path == null && Platform.isLinux) {
    return readLinuxBuildNumber();
  }
  try {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final p = path ?? '${exeDir.parent.path}/Info.plist';
    final xml = File(p).readAsStringSync();
    final m = RegExp(r'<key>CFBundleVersion</key>\s*<string>([^<]*)</string>')
        .firstMatch(xml);
    if (m == null) return null;
    return int.tryParse(m.group(1)!.trim());
  } catch (_) {
    return null;
  }
}

/// Reads the build number from a Flutter Linux bundle's `version.json`
/// (`data/flutter_assets/version.json` beside the executable).
int? readLinuxBuildNumber({String? path}) {
  try {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final p = path ?? '${exeDir.path}/data/flutter_assets/version.json';
    final m = jsonDecode(File(p).readAsStringSync());
    if (m is! Map) return null;
    final raw = m['build_number'];
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  } catch (_) {
    return null;
  }
}

Future<String?> _fetchManifestHttp() async {
  HttpClient? client;
  try {
    client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final req = await client
        .getUrl(Uri.parse(_manifestUrl))
        .timeout(const Duration(seconds: 15));
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      await resp.drain<void>().timeout(const Duration(seconds: 5));
      return null;
    }
    final bytes = <int>[];
    await for (final c in resp.timeout(const Duration(seconds: 15))) {
      bytes.addAll(c);
      if (bytes.length > 65536) return null;
    }
    return utf8.decode(bytes);
  } catch (_) {
    return null;
  } finally {
    client?.close(force: true);
  }
}

/// Parses a `mac-latest.json` body. Truncated JSON, a mistyped key, or a
/// `build` that is not a number all come back null rather than throwing —
/// an update notice is not worth a crash, and a manifest missing its own
/// download `url` is as useless as no manifest at all.
UpdateInfo? parseManifest(String raw) {
  try {
    final m = jsonDecode(raw);
    if (m is! Map) return null;
    final build = m['build'];
    final url = m['url'];
    if (build is! num || url is! String || url.isEmpty) return null;
    return UpdateInfo(
      build: build.toInt(),
      short: (m['short'] as String?) ?? '',
      url: url,
      sha256: (m['sha256'] as String?) ?? '',
      notes: (m['notes'] as String?) ?? '',
    );
  } catch (_) {
    return null;
  }
}

/// True only for a URL the Download button may actually open: `https`, on
/// `github.com`, under the `ss-extracts` repo this app already trusts for
/// its own map cells and DMGs. `info.url` is remote data handed straight to
/// `Process.run('open', ...)` — a wrong host, a non-`https` scheme, or a
/// value crafted to read as a flag rather than a URL (`open` treats a
/// leading `-` as one of its own options) all get no button at all, rather
/// than a best-effort open of something unexpected.
bool isTrustedDownloadUrl(String url) {
  if (url.startsWith('-')) return false;
  Uri uri;
  try {
    uri = Uri.parse(url);
  } catch (_) {
    return false;
  }
  return uri.scheme == 'https' &&
      uri.host == 'github.com' &&
      !uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.pathSegments.contains('..') &&
      !uri.pathSegments.contains('.') &&
      uri.path.startsWith('/leandrop0x/ss-extracts/');
}

File _stateFile(String docsDir) => File('$docsDir/mac_update.json');

({int? lastChecked, int? skippedBuild}) _loadState(String docsDir) {
  try {
    final f = _stateFile(docsDir);
    if (f.existsSync()) {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return (
        lastChecked: (m['lastChecked'] as num?)?.toInt(),
        skippedBuild: (m['skippedBuild'] as num?)?.toInt(),
      );
    }
  } catch (_) {}
  return (lastChecked: null, skippedBuild: null);
}

void _saveState(String docsDir, {int? lastChecked, int? skippedBuild}) {
  try {
    _stateFile(docsDir).writeAsStringSync(jsonEncode(
        {'lastChecked': lastChecked, 'skippedBuild': skippedBuild}));
  } catch (_) {}
}

/// Remembers [build] so [checkForUpdate] never offers it again — a build
/// newer than this one still will.
void skipUpdate(String docsDir, int build) {
  final s = _loadState(docsDir);
  _saveState(docsDir, lastChecked: s.lastChecked, skippedBuild: build);
}

/// The one entry point the Library screen calls on launch. macOS only, at
/// most one network call per 24 hours, and never throws: offline is the
/// normal case in the field, and every failure mode along the way (no
/// network, a bad manifest, no `Info.plist`) is indistinguishable from "no
/// update" to the caller.
Future<UpdateInfo?> checkForUpdate(
  String docsDir, {
  ManifestFetcher fetchManifest = _fetchManifestHttp,
  DateTime Function() now = DateTime.now,
  int? ownBuild,
}) async {
  if (!Platform.isMacOS && !Platform.isLinux && ownBuild == null) return null;
  final state = _loadState(docsDir);
  final last = state.lastChecked;
  if (last != null &&
      now().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
          _throttle) {
    return null;
  }
  final raw = await fetchManifest();
  if (raw == null) return null;
  _saveState(docsDir,
      lastChecked: now().millisecondsSinceEpoch,
      skippedBuild: state.skippedBuild);
  final info = parseManifest(raw);
  if (info == null) return null;
  final own = ownBuild ?? readOwnBuildNumber();
  if (own == null || info.build <= own) return null;
  if (info.build == state.skippedBuild) return null;
  return info;
}
