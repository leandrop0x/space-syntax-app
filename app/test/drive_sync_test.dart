// P34: Android pins/corrections through Google Drive. The Drive backend sits
// behind DriveFiles, faked here; no test touches a Google account or network.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/drive_sync.dart';

class FakeDrive implements DriveFiles {
  final files = <String, ({String name, String content, DateTime modified})>{};
  var _n = 0;
  DateTime clock = DateTime.utc(2026, 10, 16, 8);
  bool signedIn = true;
  final failReadsOf = <String>{};
  int creates = 0, updates = 0, reads = 0, lists = 0;

  DateTime _tick() => clock = clock.add(const Duration(seconds: 1));

  @override
  Future<bool> ready() async => signedIn;
  @override
  Future<List<DriveFile>> list() async {
    lists++;
    await Future<void>.delayed(Duration.zero);
    return [for (final e in files.entries) DriveFile(e.key, e.value.name, e.value.modified)];
  }

  @override
  Future<String> read(String id) async {
    reads++;
    final f = files[id]!;
    if (failReadsOf.contains(f.name)) throw StateError('unreadable');
    return f.content;
  }

  @override
  Future<DriveFile> create(String name, String content) async {
    await Future<void>.delayed(Duration.zero);
    creates++;
    final id = 'f${_n++}';
    final m = _tick();
    files[id] = (name: name, content: content, modified: m);
    return DriveFile(id, name, m);
  }

  @override
  Future<DriveFile> update(String id, String content) async {
    updates++;
    final m = _tick();
    files[id] = (name: files[id]!.name, content: content, modified: m);
    return DriveFile(id, files[id]!.name, m);
  }

  Map<String, String> byName() => {for (final f in files.values) f.name: f.content};
}

/// One "phone": its own docs folder, its own switch, a shared Drive.
class Phone {
  final Directory docs;
  final DriveSyncSwitch sw;
  final DriveCloudBackend backend;
  Phone(this.docs, FakeDrive drive)
      : sw = DriveSyncSwitch(File('${docs.path}/.drive_sync')),
        backend = DriveCloudBackend(drive, () => DriveSyncSwitch(File('${docs.path}/.drive_sync')));

  void use() => CloudSync.backend = backend;

  void study(String id,
      {double lat = 14.5547,
      String variant = 'vehicular',
      String? name,
      String updated = '2026-10-01T00:00:00Z',
      List<Map<String, dynamic>> edits = const [],
      Map<String, dynamic> extra = const {}}) {
    final d = Directory('${docs.path}/studies/$id')..createSync(recursive: true);
    File('${d.path}/meta.json').writeAsStringSync(jsonEncode({
      'lat': lat,
      'lon': 121.0244,
      'radii': [400.0],
      'graph_variant': variant,
      'name': ?name,
      'updated': updated,
      ...extra,
    }));
    if (edits.isNotEmpty) File('${d.path}/edits.json').writeAsStringSync(jsonEncode(edits));
  }

  Map<String, dynamic> meta(String id) =>
      jsonDecode(File('${docs.path}/studies/$id/meta.json').readAsStringSync())
          as Map<String, dynamic>;
  bool has(String id) => Directory('${docs.path}/studies/$id').existsSync();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late FakeDrive drive;
  late Phone a, b;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('drive_');
    drive = FakeDrive();
    a = Phone(Directory('${tmp.path}/a')..createSync(), drive);
    b = Phone(Directory('${tmp.path}/b')..createSync(), drive);
    a.sw.set(true);
    b.sw.set(true);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('off by default: nothing is read, nothing is written', () async {
    final c = Phone(Directory('${tmp.path}/c')..createSync(), drive);
    c.study('14.5547_121.0244');
    c.use();
    expect(await CloudSync.available(), isFalse);
    expect(await syncStudies(c.docs.path), 0);
    expect(drive.lists + drive.creates + drive.reads, 0);
  });

  test('not authorised on this device -> unavailable, app stays local', () async {
    drive.signedIn = false;
    a.study('14.5547_121.0244');
    a.use();
    expect(await CloudSync.available(), isFalse);
    expect(await syncStudies(a.docs.path), 0);
    expect(drive.files, isEmpty);
  });

  test('publish on one phone, arrives on the other: pin, settings, name, corrections', () async {
    const edit = {'kind': 'gate', 'lat': 14.55, 'lon': 121.02};
    a.study('14.5547_121.0244', name: 'BGC', edits: [edit]);
    a.use();
    expect(await syncStudies(a.docs.path), 0);
    // one file per study, named exactly as the iCloud key
    expect(drive.byName().keys, ['study:14.5547_121.0244']);

    b.use();
    expect(await syncStudies(b.docs.path), 1);
    final m = b.meta('14.5547_121.0244');
    expect(m['name'], 'BGC');
    expect(m['lat'], 14.5547);
    expect(m['radii'], [400.0]);
    expect(m['from_cloud'], isTrue); // a pin to re-run: results never travel
    expect(File('${b.docs.path}/studies/14.5547_121.0244/engine_out.json').existsSync(), isFalse);
    expect(jsonDecode(File('${b.docs.path}/studies/14.5547_121.0244/edits.json').readAsStringSync()),
        [edit]);
  });

  test('the file content is exactly the iCloud value', () async {
    a.study('14.5547_121.0244', name: 'BGC');
    a.use();
    await syncStudies(a.docs.path);
    final local = localStudy(a.docs.path, '14.5547_121.0244')!;
    expect(jsonDecode(drive.byName()['study:14.5547_121.0244']!), local.toJson());
  });

  test('last writer wins, per study, in both directions', () async {
    a.study('14.5547_121.0244', name: 'old', updated: '2026-10-01T00:00:00Z');
    a.study('14.5600_121.0244', lat: 14.56, name: 'a-newer', updated: '2026-10-05T00:00:00Z');
    a.use();
    await syncStudies(a.docs.path);
    b.study('14.5547_121.0244', name: 'b-newer', updated: '2026-10-03T00:00:00Z');
    b.study('14.5600_121.0244', lat: 14.56, name: 'b-older', updated: '2026-10-02T00:00:00Z');
    b.use();
    await syncStudies(b.docs.path);
    // b's newer edit went up; a's newer study stayed in Drive and came down
    expect(b.meta('14.5600_121.0244')['name'], 'a-newer');
    expect(jsonDecode(drive.byName()['study:14.5547_121.0244']!)['name'], 'b-newer');
    a.use();
    await syncStudies(a.docs.path);
    expect(a.meta('14.5547_121.0244')['name'], 'b-newer');
  });

  test('syncing never deletes: a study gone from one phone stays in Drive', () async {
    a.study('14.5547_121.0244');
    a.use();
    await syncStudies(a.docs.path);
    Directory('${a.docs.path}/studies/14.5547_121.0244').deleteSync(recursive: true);
    final before = Map.of(drive.byName());
    await syncStudies(a.docs.path);
    expect(drive.byName(), before);
    // and it comes back to a as a pin, not as a deletion
    expect(a.has('14.5547_121.0244'), isTrue);
  });

  test('samples and work folders are never pushed', () async {
    a.study('sample_intramuros_ped', variant: 'pedestrian');
    a.study('.work_1234');
    a.study('14.5547_121.0244', extra: {'tutorial_hold': true});
    a.study('14.5000_121.0000', lat: 14.5);
    a.use();
    await syncStudies(a.docs.path);
    expect(drive.byName().keys, ['study:14.5000_121.0000']);
    // even asked directly
    await CloudSync.push(CloudStudy(
        id: 'sample_x_ped', lat: 1, lon: 1, studyM: 1, radii: const [], includePrivate: false,
        name: null, edits: const [], updated: DateTime.utc(2026)));
    await CloudSync.push(CloudStudy(
        id: '.work_9', lat: 1, lon: 1, studyM: 1, radii: const [], includePrivate: false,
        name: null, edits: const [], updated: DateTime.utc(2026)));
    expect(drive.byName().keys, ['study:14.5000_121.0000']);
  });

  test('vehicular, walkable and region studies keep their separate prefixes', () async {
    const box = (south: 14.5, west: 121.0, north: 14.6, east: 121.1);
    CloudStudy s(String id, String variant, {bool region = false}) => CloudStudy(
        id: id, lat: 14.5, lon: 121, studyM: 2000, radii: const [400], includePrivate: false,
        graphVariant: variant, name: null, edits: const [], updated: DateTime.utc(2026, 10),
        studyBox: region ? box : null);
    a.use();
    await CloudSync.push(s('14.5_121', 'vehicular'));
    await CloudSync.push(s('14.5_121_ped', 'pedestrian'));
    await CloudSync.push(s('region_14.500_121.000_14.600_121.100_ped', 'pedestrian', region: true));
    expect(drive.byName().keys.toSet(), {
      'study:14.5_121',
      'studyw:14.5_121_ped',
      'studyr:region_14.500_121.000_14.600_121.100_ped',
    });
    final back = await CloudSync.pull();
    expect(back['14.5_121']!.graphVariant, 'vehicular');
    expect(back['14.5_121_ped']!.graphVariant, 'pedestrian');
    expect(back['region_14.500_121.000_14.600_121.100_ped']!.isRegion, isTrue);
  });

  test('a malformed file, an unreadable file and a stranger are skipped; the rest arrive', () async {
    a.study('14.5547_121.0244', name: 'good');
    a.use();
    await syncStudies(a.docs.path);
    await drive.create('study:garbage', 'not json at all');
    await drive.create('study:also', '{"lat": "north"}');
    await drive.create('studyw:unreadable_ped', '{}');
    drive.failReadsOf.add('studyw:unreadable_ped');
    await drive.create('somethingelse:1', '{}');
    await drive.create('notes.txt', 'hello');
    b.use();
    expect(await syncStudies(b.docs.path), 1);
    expect(b.has('14.5547_121.0244'), isTrue);
    expect(b.has('garbage'), isFalse);
    expect(b.has('also'), isFalse);
  });

  test('two copies of one name (a race between phones): the newest is used, and updated', () async {
    final old = await drive.create('study:14.5547_121.0244',
        jsonEncode(localOf('14.5547_121.0244', 'old', DateTime.utc(2026, 10, 1))));
    final fresh = await drive.create('study:14.5547_121.0244',
        jsonEncode(localOf('14.5547_121.0244', 'fresh', DateTime.utc(2026, 10, 2))));
    b.use();
    expect((await CloudSync.pull())['14.5547_121.0244']!.name, 'fresh');
    await CloudSync.push(CloudStudy.fromJson('14.5547_121.0244',
        localOf('14.5547_121.0244', 'newer', DateTime.utc(2026, 10, 3)))!);
    expect(drive.files[fresh.id]!.content, contains('newer'));
    expect(drive.files[old.id]!.content, contains('"old"'));
    expect(drive.files.length, 2); // nothing created, nothing deleted
  });

  test('pushes fired together create a study once, and unchanged content is not re-sent', () async {
    a.use();
    final s = CloudStudy.fromJson('14.5547_121.0244',
        localOf('14.5547_121.0244', 'x', DateTime.utc(2026, 10, 1)))!;
    await Future.wait([CloudSync.push(s), CloudSync.push(s), CloudSync.push(s)]);
    expect(drive.creates, 1);
    expect(drive.updates, 0);
    await CloudSync.push(s);
    expect(drive.updates, 0);
    expect(drive.creates, 1);
  });

  test('a second pull re-reads only what changed', () async {
    a.study('14.5547_121.0244');
    a.study('14.5600_121.0244', lat: 14.56);
    a.use();
    await syncStudies(a.docs.path);
    b.use();
    await CloudSync.pull();
    final r1 = drive.reads;
    await CloudSync.pull();
    expect(drive.reads, r1);
  });

  test('Drive failing mid-sync leaves the app working locally', () async {
    a.study('14.5547_121.0244');
    final broken = DriveCloudBackend(_Throwing(), () => a.sw);
    CloudSync.backend = broken;
    expect(await syncStudies(a.docs.path), 0);
    expect(a.has('14.5547_121.0244'), isTrue);
  });

  group('the Apple branch is untouched', () {
    const channel = MethodChannel('dev.leandrop0x.foreground/cloud');
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        return switch (c.method) {
          'available' => true,
          'get' => <String, String>{},
          _ => true,
        };
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    test('ICloudBackend calls the channel exactly as before P34', () async {
      final i = ICloudBackend();
      expect(await i.available(), isTrue);
      expect(await i.getAll(), isEmpty);
      await i.put('study:1_2', '{"a":1}');
      expect(calls.map((c) => c.method), ['available', 'get', 'put']);
      expect(calls[0].arguments, isNull);
      expect(calls[1].arguments, isNull);
      expect(calls[2].arguments, {'key': 'study:1_2', 'value': '{"a":1}'});
      expect(i.pollsOnForeground, isFalse);
    });

    test('on iOS/macOS the default backend is iCloud; remote change comes from the channel', () async {
      if (!(Platform.isMacOS || Platform.isIOS)) return;
      CloudSync.backend = ICloudBackend();
      var fired = 0;
      CloudSync.onRemoteChange(() => fired++);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          channel.name, channel.codec.encodeMethodCall(const MethodCall('changed')), (_) {});
      expect(fired, 1);
    });
  });
}

Map<String, dynamic> localOf(String id, String name, DateTime updated) => {
      'lat': 14.5547,
      'lon': 121.0244,
      'study_m': 2000,
      'radii': [400.0],
      'include_private': false,
      'graph_variant': 'vehicular',
      'name': name,
      'edits': [],
      'updated': updated.toIso8601String(),
    };

class _Throwing implements DriveFiles {
  @override
  Future<bool> ready() async => true;
  @override
  Future<List<DriveFile>> list() async => throw StateError('offline');
  @override
  Future<String> read(String id) async => throw StateError('offline');
  @override
  Future<DriveFile> create(String name, String content) async => throw StateError('offline');
  @override
  Future<DriveFile> update(String id, String content) async => throw StateError('offline');
}
