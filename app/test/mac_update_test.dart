// P22: the Mac update notice (docs/mac-auto-update-2026-09-21.md). Every
// test here is offline — no real network call and no real app bundle; the
// manifest fetch and the clock are both injected.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/mac_update.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mac_update_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String plist(String version) => '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleShortVersionString</key>
	<string>1.0.0</string>
	<key>CFBundleVersion</key>
	<string>$version</string>
</dict>
</plist>
''';

  String manifest({Object build = 41, String url = 'https://example.com/x.dmg'}) {
    final b = build is String ? '"$build"' : '$build';
    return '{"build": $b, "short": "1.0.0", "url": "$url", "sha256": "abc", '
        '"notes": "Adds the walkable network."}';
  }

  group('readOwnBuildNumber', () {
    test('reads CFBundleVersion from a real-shaped Info.plist', () {
      final p = '$docs/Info.plist';
      File(p).writeAsStringSync(plist('40'));
      expect(readOwnBuildNumber(path: p), 40);
    });

    test('a missing file is null, not a crash', () {
      expect(readOwnBuildNumber(path: '$docs/nope.plist'), isNull);
    });

    test('a plist with no CFBundleVersion key is null', () {
      final p = '$docs/Info.plist';
      File(p).writeAsStringSync('<plist><dict></dict></plist>');
      expect(readOwnBuildNumber(path: p), isNull);
    });

    test('reads build_number from a Linux bundle version.json', () {
      final p = '$docs/version.json';
      File(p).writeAsStringSync(
          '{"app_name":"foreground","version":"1.1.0","build_number":"51"}');
      expect(readLinuxBuildNumber(path: p), 51);
      expect(readLinuxBuildNumber(path: '$docs/missing.json'), isNull);
    });
  });

  group('parseManifest', () {
    test('a well-formed manifest parses', () {
      final info = parseManifest(manifest(build: 41));
      expect(info, isNotNull);
      expect(info!.build, 41);
      expect(info.url, 'https://example.com/x.dmg');
      expect(info.notes, 'Adds the walkable network.');
    });

    test('truncated JSON is ignored, not a crash', () {
      expect(parseManifest('{"build": 41, "url": "https://e'), isNull);
    });

    test('a mistyped key is ignored (no "build" in the decoded map)', () {
      expect(
          parseManifest('{"buidl": 41, "url": "https://example.com/x.dmg"}'),
          isNull);
    });

    test('a build that is not a number is ignored', () {
      expect(parseManifest(manifest(build: 'forty-one')), isNull);
    });

    test('a manifest with no url is ignored', () {
      expect(parseManifest('{"build": 41}'), isNull);
    });

    test('a manifest with no sha256 still parses, sha256 empty', () {
      final info = parseManifest(
          '{"build": 41, "url": "https://example.com/x.dmg", "notes": "n"}');
      expect(info, isNotNull);
      expect(info!.sha256, isEmpty);
    });
  });

  group('isTrustedDownloadUrl', () {
    const good =
        'https://github.com/leandrop0x/ss-extracts/releases/download/mac-41/SpaceSyntaxApp-41.dmg';

    test('a genuine ss-extracts release asset is trusted', () {
      expect(isTrustedDownloadUrl(good), isTrue);
    });

    test('http (not https) is not trusted', () {
      expect(isTrustedDownloadUrl(good.replaceFirst('https', 'http')), isFalse);
    });

    test('a file:// url is not trusted', () {
      expect(isTrustedDownloadUrl('file:///etc/passwd'), isFalse);
    });

    test('a wrong host is not trusted', () {
      expect(
          isTrustedDownloadUrl(
              'https://not-github.com/leandrop0x/ss-extracts/releases/download/mac-41/x.dmg'),
          isFalse);
    });

    test('a look-alike host is not trusted', () {
      expect(
          isTrustedDownloadUrl(
              'https://github.com.evil.example/leandrop0x/ss-extracts/x'),
          isFalse);
    });

    test('the right host but a different repo is not trusted', () {
      expect(
          isTrustedDownloadUrl(
              'https://github.com/someone-else/other-repo/releases/download/x/y.dmg'),
          isFalse);
    });

    test('a leading-dash value is not trusted, before it ever reaches open',
        () {
      expect(isTrustedDownloadUrl('-exec'), isFalse);
      expect(isTrustedDownloadUrl('--reveal'), isFalse);
    });

    test('garbage that fails to parse as a URL is not trusted, not a crash',
        () {
      expect(isTrustedDownloadUrl(''), isFalse);
    });
  });

  group('checkForUpdate', () {
    test('a higher build triggers a notice', () async {
      final info = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 41), ownBuild: 40);
      expect(info?.build, 41);
    });

    test('an equal build does not', () async {
      final info = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 40), ownBuild: 40);
      expect(info, isNull);
    });

    test('a lower build does not', () async {
      final info = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 39), ownBuild: 40);
      expect(info, isNull);
    });

    test('no network is silent', () async {
      final info = await checkForUpdate(docs,
          fetchManifest: () async => null, ownBuild: 40);
      expect(info, isNull);
    });

    test('a bad manifest is silent, not a crash', () async {
      final info = await checkForUpdate(docs,
          fetchManifest: () async => 'not json at all {', ownBuild: 40);
      expect(info, isNull);
    });

    test('skipping a build suppresses only that build, not the next one',
        () async {
      var now = DateTime(2026, 9, 21, 8);

      final first = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 41),
          ownBuild: 40,
          now: () => now);
      expect(first?.build, 41);
      skipUpdate(docs, 41);

      // Same build, well past the throttle: still suppressed.
      now = now.add(const Duration(hours: 25));
      final second = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 41),
          ownBuild: 40,
          now: () => now);
      expect(second, isNull);

      // A newer build is not suppressed by skipping 41.
      now = now.add(const Duration(hours: 25));
      final third = await checkForUpdate(docs,
          fetchManifest: () async => manifest(build: 42),
          ownBuild: 40,
          now: () => now);
      expect(third?.build, 42);
    });

    test('throttles to at most one check per 24 hours', () async {
      var calls = 0;
      Future<String?> fetch() async {
        calls++;
        return manifest(build: 41);
      }

      final t0 = DateTime(2026, 9, 21, 8);
      final first = await checkForUpdate(docs,
          fetchManifest: fetch, ownBuild: 40, now: () => t0);
      expect(first?.build, 41);
      expect(calls, 1);

      // 1 hour later: throttled, no new fetch attempted.
      final t1 = t0.add(const Duration(hours: 1));
      final second = await checkForUpdate(docs,
          fetchManifest: fetch, ownBuild: 40, now: () => t1);
      expect(second, isNull);
      expect(calls, 1);

      // 25 hours after the first check: due again.
      final t2 = t0.add(const Duration(hours: 25));
      final third = await checkForUpdate(docs,
          fetchManifest: fetch, ownBuild: 40, now: () => t2);
      expect(third?.build, 41);
      expect(calls, 2);
    });
  });
}
