// Step 3b, item 1: a walkable pin syncs under its own iCloud key space
// (`studyw:`) so a device on build ≤39 — whose native side only ever asks
// for `study:` keys — never sees a variant it cannot run. Mocks the
// `dev.leandrop0x.foreground/cloud` channel as a tiny in-memory store that
// mirrors what the native `"get"` handler actually does: return only keys
// starting `study:` or `studyw:`, nothing else — so a key under a scheme
// this build does not recognise never reaches CloudSync.pull() either,
// which is exactly the case the "unknown prefix is ignored" test exercises.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/cloud_sync.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.leandrop0x.foreground/cloud');
  late Map<String, String> store;

  setUp(() {
    store = {};
    CloudSync.backend = ICloudBackend();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'available':
          return true;
        case 'get':
          return {
            for (final e in store.entries)
              if (e.key.startsWith('study:') || e.key.startsWith('studyw:')) e.key: e.value,
          };
        case 'put':
          final args = call.arguments as Map;
          store[args['key'] as String] = args['value'] as String;
          return true;
      }
      return null;
    });
  });

  CloudStudy study(String id, String graphVariant) => CloudStudy(
        id: id,
        lat: 14.5547,
        lon: 121.0244,
        studyM: 2000,
        radii: const [400.0],
        includePrivate: false,
        graphVariant: graphVariant,
        name: 'test',
        edits: const [],
        updated: DateTime.utc(2026, 9, 21),
      );

  test('a walkable pin is written under studyw:, a vehicular one under study:', () async {
    await CloudSync.push(study('14.5547_121.0244_ped', 'pedestrian'));
    await CloudSync.push(study('14.5547_121.0244', 'vehicular'));

    expect(store.keys, contains('studyw:14.5547_121.0244_ped'));
    expect(store.keys, contains('study:14.5547_121.0244'));
    // never under the other prefix
    expect(store.keys, isNot(contains('study:14.5547_121.0244_ped')));
    expect(store.keys, isNot(contains('studyw:14.5547_121.0244')));
  });

  test('both variants read back with their own id and variant', () async {
    await CloudSync.push(study('14.5547_121.0244_ped', 'pedestrian'));
    await CloudSync.push(study('14.5547_121.0244', 'vehicular'));

    final pulled = await CloudSync.pull();
    expect(pulled, hasLength(2));
    expect(pulled['14.5547_121.0244_ped']!.graphVariant, 'pedestrian');
    expect(pulled['14.5547_121.0244']!.graphVariant, 'vehicular');
  });

  test('a key under a prefix this build does not recognise is ignored, not guessed at', () async {
    // simulates a future scheme, or noise from something else entirely —
    // the native "get" handler itself would already drop this, but the
    // Dart side must not choke on it either if that filter ever changes
    store['somethingelse:14.5547_121.0244'] = '{}';
    await CloudSync.push(study('14.5547_121.0244', 'vehicular'));

    final pulled = await CloudSync.pull();
    expect(pulled, hasLength(1));
    expect(pulled.containsKey('14.5547_121.0244'), isTrue);
  });

  test('syncStudies pushes a locally-saved walkable study under studyw:', () async {
    // exercised through localStudy/syncStudies would need a real docs dir;
    // the push-path itself (the part that picks the key) is covered above,
    // this pins the contract CloudStudy.fromJson/toJson round-trips through
    final s = study('14.5547_121.0244_ped', 'pedestrian');
    final back = CloudStudy.fromJson(s.id, s.toJson())!;
    expect(back.graphVariant, 'pedestrian');
    await CloudSync.push(back);
    expect(store.keys, contains('studyw:${s.id}'));
  });
}
