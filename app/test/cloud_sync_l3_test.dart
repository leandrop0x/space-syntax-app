// L3.1 & L3.2 (Build 53 candidate):
//   - Delete tombstones (delete on A -> sync on B -> recreate on A)
//   - Large edits gzip compression (> 4 KB) & backward compatibility
//   - iCloud 1 MB quota calculation & 80% warning threshold
//   - Apple iCloud -> Google Drive 1-time bridge & AppleCloudBackend switching
//   - RFC 8252 loopback PKCE OAuth flow, state validation, and token refresh
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/drive_oauth.dart';
import 'package:foreground/drive_sync.dart';

class _FakeBackend implements CloudBackend {
  final Map<String, String> store = {};
  @override
  final int? byteLimit;
  @override
  final bool pollsOnForeground;
  bool isAvailable = true;

  _FakeBackend({this.byteLimit, this.pollsOnForeground = false});

  @override
  Future<bool> available() async => isAvailable;

  @override
  Future<Map<String, String>> getAll() async => Map<String, String>.from(store);

  @override
  Future<void> put(String key, String value) async => store[key] = value;

  @override
  void onRemoteChange(void Function() cb) {}
}

void _writeStudy(
  Directory docs,
  String id, {
  String name = 'Study',
  String updated = '2026-12-01T00:00:00Z',
  String variant = 'vehicular',
  List<Map<String, dynamic>> edits = const [],
  Map<String, dynamic> extra = const {},
}) {
  final d = Directory('${docs.path}/studies/$id')..createSync(recursive: true);
  File('${d.path}/meta.json').writeAsStringSync(jsonEncode({
    'lat': 14.5547,
    'lon': 121.0244,
    'study_m': 2000.0,
    'radii': [400.0, 800.0],
    'graph_variant': variant,
    'name': name,
    'updated': updated,
    ...extra,
  }));
  File('${d.path}/edits.json').writeAsStringSync(jsonEncode(edits));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Directory devA;
  late Directory devB;
  late _FakeBackend cloud;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cloud_l3_');
    devA = Directory('${tmp.path}/a')..createSync();
    devB = Directory('${tmp.path}/b')..createSync();
    cloud = _FakeBackend();
    CloudSync.backend = cloud;
  });

  tearDown(() {
    CloudSync.resetBackend();
    tmp.deleteSync(recursive: true);
  });

  group('L3.2 delete tombstones', () {
    test('delete on A propagates to B and does not resurrect', () async {
      const id = '14.5547_121.0244';
      _writeStudy(devA, id, name: 'Makati', updated: '2026-12-01T10:00:00Z');
      await syncStudies(devA.path);
      expect(await syncStudies(devB.path), 1);
      expect(Directory('${devB.path}/studies/$id').existsSync(), isTrue);

      // Explicit delete on A (newer timestamp)
      Directory('${devA.path}/studies/$id').deleteSync(recursive: true);
      await recordStudyDelete(
        devA.path,
        id,
        at: DateTime.utc(2026, 12, 2, 10),
      );

      // Tombstone JSON omits `lat`/`lon` so older builds safely ignore it
      final rawTomb =
          jsonDecode(cloud.store['study:$id']!) as Map<String, dynamic>;
      expect(rawTomb['deleted'], isTrue);
      expect(rawTomb.containsKey('lat'), isFalse);

      // Re-syncing A must NOT resurrect the deleted study
      expect(await syncStudies(devA.path), 0);
      expect(Directory('${devA.path}/studies/$id').existsSync(), isFalse);

      // Syncing B deletes the study on B too
      expect(await syncStudies(devB.path), 0);
      expect(CloudSync.lastSummary.deleted, 1);
      expect(Directory('${devB.path}/studies/$id').existsSync(), isFalse);
    });

    test('offline delete on A propagates once back online', () async {
      const id = '14.5547_121.0244';
      _writeStudy(devA, id, updated: '2026-12-01T10:00:00Z');
      await syncStudies(devA.path);
      await syncStudies(devB.path);

      // Go offline on A, delete locally
      cloud.isAvailable = false;
      Directory('${devA.path}/studies/$id').deleteSync(recursive: true);
      await recordStudyDelete(
        devA.path,
        id,
        at: DateTime.utc(2026, 12, 2, 12),
      );

      // Back online: sync pushes the offline tombstone and removes on B
      cloud.isAvailable = true;
      await syncStudies(devA.path);
      expect(Directory('${devA.path}/studies/$id').existsSync(), isFalse);
      await syncStudies(devB.path);
      expect(Directory('${devB.path}/studies/$id').existsSync(), isFalse);
    });

    test('re-creating a study with a newer timestamp supersedes a tombstone',
        () async {
      const id = '14.5547_121.0244';
      _writeStudy(devA, id, name: 'v1', updated: '2026-12-01T10:00:00Z');
      await syncStudies(devA.path);
      Directory('${devA.path}/studies/$id').deleteSync(recursive: true);
      await recordStudyDelete(
        devA.path,
        id,
        at: DateTime.utc(2026, 12, 2, 10),
      );
      await syncStudies(devB.path);
      expect(Directory('${devB.path}/studies/$id').existsSync(), isFalse);

      // User runs a brand-new study at the same pin on A later
      clearLocalTombstone(devA.path, id);
      _writeStudy(devA, id, name: 'v2', updated: '2026-12-03T10:00:00Z');
      await syncStudies(devA.path);
      expect(await syncStudies(devB.path), 1);
      final metaB = jsonDecode(
        File('${devB.path}/studies/$id/meta.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(metaB['name'], 'v2');
    });

    test('tutorial samples and held studies are never tombstoned or deleted',
        () async {
      _writeStudy(devB, 'sample_intramuros_ped', variant: 'pedestrian');
      _writeStudy(devB, '14.5000_121.0000', extra: {'tutorial_hold': true});
      await recordStudyDelete(
        devA.path,
        'sample_intramuros_ped',
        graphVariant: 'pedestrian',
        at: DateTime.utc(2026, 12, 5),
      );
      // Even if a rogue tombstone appears in the cloud for a held study:
      cloud.store['study:14.5000_121.0000'] = jsonEncode(
        CloudStudy.tombstone(
          id: '14.5000_121.0000',
          updated: DateTime.utc(2026, 12, 5),
        ).toJson(),
      );
      await syncStudies(devB.path);
      expect(
        Directory('${devB.path}/studies/sample_intramuros_ped').existsSync(),
        isTrue,
      );
      expect(
        Directory('${devB.path}/studies/14.5000_121.0000').existsSync(),
        isTrue,
      );
    });
  });

  group('L3.2 gzip edits compression & iCloud 1 MB quota guard', () {
    test('small edits stay plain JSON; large edits (>4 KB) gzip-compress and round-trip',
        () {
      final small = CloudStudy(
        id: '1_2',
        lat: 1,
        lon: 2,
        studyM: 2000,
        radii: const [400],
        includePrivate: false,
        name: 'Small',
        edits: const [
          {'kind': 'gate', 'lat': 1.001, 'lon': 2.001},
        ],
        updated: DateTime.utc(2026, 12, 1),
      );
      final smallJson = small.toJson();
      expect(smallJson.containsKey('edits'), isTrue);
      expect(smallJson.containsKey('edits_gz'), isFalse);

      final bigEdits = [
        for (var i = 0; i < 150; i++)
          {
            'kind': 'gate',
            'lat': 14.55 + i * 0.0001,
            'lon': 121.02 + i * 0.0001,
            'note': 'manual junction correction number $i along Ayala Avenue',
          },
      ];
      final rawBytes = utf8.encode(jsonEncode(bigEdits)).length;
      expect(rawBytes, greaterThan(editsGzipThresholdBytes));

      final big = CloudStudy(
        id: '1_2',
        lat: 1,
        lon: 2,
        studyM: 2000,
        radii: const [400],
        includePrivate: false,
        name: 'Big',
        edits: bigEdits,
        updated: DateTime.utc(2026, 12, 1),
      );
      final encoded = big.toJson();
      expect(encoded.containsKey('edits_gz'), isTrue);
      expect(encoded.containsKey('edits'), isFalse);
      expect(
        utf8.encode(jsonEncode(encoded)).length,
        lessThan(rawBytes ~/ 3),
      );

      final decoded = CloudStudy.fromJson('1_2', encoded)!;
      expect(decoded.edits, hasLength(150));
      expect(decoded.edits.last['note'], bigEdits.last['note']);
    });

    test('iCloud quota status warns at >= 80% of 1 MB; Drive has no 1 MB cap',
        () async {
      final icloud = _FakeBackend(byteLimit: iCloudKvsLimitBytes);
      CloudSync.backend = icloud;
      // Put ~860 KB (> 80% of 1 MiB) across 9 entries
      final bigValue = 'x' * 98000;
      for (var i = 0; i < 9; i++) {
        icloud.store['study:14.${i}_121.0'] = '{"name":"$bigValue"}';
      }
      await CloudSync.pull();
      expect(CloudSync.lastQuota, isNotNull);
      expect(CloudSync.lastQuota!.nearLimit, isTrue);
      expect(CloudSync.lastQuota!.percent, greaterThanOrEqualTo(80));

      // Uncapped Drive backend never flags nearLimit
      final drive = _FakeBackend(byteLimit: null);
      drive.store.addAll(icloud.store);
      CloudSync.backend = drive;
      await CloudSync.pull();
      expect(CloudSync.lastQuota!.limitBytes, isNull);
      expect(CloudSync.lastQuota!.nearLimit, isFalse);
    });
  });

  group('L3.1 Apple iCloud -> Drive bridge & RFC 8252 loopback PKCE', () {
    test('AppleCloudBackend defaults to iCloud and merges into Drive when switched on',
        () async {
      final icloud = _FakeBackend(byteLimit: iCloudKvsLimitBytes);
      final drive = _FakeBackend(pollsOnForeground: true);
      var driveOn = false;
      final apple = AppleCloudBackend(
        icloud: icloud,
        drive: drive,
        useDrive: () => driveOn,
      );
      CloudSync.backend = apple;

      // Existing Apple pin lives in iCloud only
      icloud.store['study:14.5547_121.0244'] = jsonEncode(
        CloudStudy(
          id: '14.5547_121.0244',
          lat: 14.5547,
          lon: 121.0244,
          studyM: 2000,
          radii: const [400],
          includePrivate: false,
          name: 'From iCloud',
          edits: const [],
          updated: DateTime.utc(2026, 12, 1),
        ).toJson(),
      );
      expect(apple.byteLimit, iCloudKvsLimitBytes);
      expect(apple.pollsOnForeground, isFalse);

      // User turns Google Drive sync ON: 1-time merge pulls iCloud -> local,
      // then Drive sync pushes it into Drive for Android/Linux/Windows!
      final merged = await mergeICloudIntoLocal(devA.path, icloud: icloud);
      expect(merged, 1);
      driveOn = true;
      expect(apple.byteLimit, isNull);
      expect(apple.pollsOnForeground, isTrue);

      await syncStudies(devA.path);
      expect(drive.store.keys, contains('study:14.5547_121.0244'));

      // Android/Linux device on Drive receives the Mac's iCloud pin
      CloudSync.backend = drive;
      expect(await syncStudies(devB.path), 1);
      final metaB = jsonDecode(
        File('${devB.path}/studies/14.5547_121.0244/meta.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(metaB['name'], 'From iCloud');
    });

    test('PKCE challenge matches RFC 7636 S256 test vector', () {
      // RFC 7636 Appendix B test vector
      expect(
        pkceChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('desktop loopback PKCE flow signs in, exchanges code, and refreshes expired tokens',
        () async {
      final store = MemoryTokenStore();
      final tokenCalls = <Map<String, String>>[];
      late Uri openedUrl;

      final client = DriveOAuthClient(
        store: store,
        clientId: () => 'test-desktop-client.apps.googleusercontent.com',
        clientSecret: () => 'test-secret',
        launchBrowser: (uri) async {
          openedUrl = uri;
          // Simulate Google redirecting the browser back to 127.0.0.1:<port>/callback
          final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
          final state = uri.queryParameters['state']!;
          final cb = redirect.replace(queryParameters: {
            'code': 'auth-code-123',
            'state': state,
          });
          // Fire a real loopback HTTP GET directly over Socket (bypassing
          // flutter_test's mock HttpOverrides) to exercise the real HttpServer.
          Future<void>.microtask(() async {
            final sock =
                await Socket.connect(InternetAddress.loopbackIPv4, cb.port);
            sock.write(
              'GET ${cb.path}?${cb.query} HTTP/1.1\r\n'
              'Host: 127.0.0.1:${cb.port}\r\n'
              'Connection: close\r\n\r\n',
            );
            await sock.flush();
            final rawResp = utf8.decode(await sock.expand((c) => c).toList());
            sock.destroy();
            expect(rawResp, contains('200 OK'));
            expect(rawResp, contains('SpaceSyntaxApp connected'));
          });
          return true;
        },
        post: (uri, body) async {
          tokenCalls.add(Map<String, String>.from(body));
          if (body['grant_type'] == 'authorization_code') {
            return (
              statusCode: 200,
              body: jsonEncode({
                'access_token': 'acc-1',
                'refresh_token': 'ref-1',
                'expires_in': 3600,
              }),
            );
          }
          return (
            statusCode: 200,
            body: jsonEncode({
              'access_token': 'acc-2',
              'expires_in': 3600,
            }),
          );
        },
      );

      final err = await client.signIn(timeout: const Duration(seconds: 5));
      expect(err, isNull);
      expect(openedUrl.queryParameters['scope'], driveAppDataScope);
      expect(openedUrl.queryParameters['code_challenge_method'], 'S256');
      expect(tokenCalls.single['code'], 'auth-code-123');
      expect(tokenCalls.single['code_verifier'], isNotEmpty);
      expect(await client.validAccessToken(), 'acc-1');

      // Force-expire stored token -> automatic refresh using refresh_token
      await store.write(OAuthTokens(
        accessToken: 'acc-1',
        refreshToken: 'ref-1',
        expiresAt: DateTime.utc(2020, 1, 1),
      ));
      expect(await client.validAccessToken(), 'acc-2');
      expect(tokenCalls.last['grant_type'], 'refresh_token');
      expect(tokenCalls.last['refresh_token'], 'ref-1');

      await client.signOut();
      expect(await store.read(), isNull);
    });
  });
}
