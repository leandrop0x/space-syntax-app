// P9: kill the app mid-run and the Library must still show the study, say how
// far it got, and offer to continue it. These read the same checkpoint bytes
// the engine writes: test/fixtures/ckpt_v3.bin is produced by the engine's
// checkpoint_v3_layout test, so the two sides cannot drift apart silently.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/study_store.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('study_store_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String study(String id, Map<String, dynamic> meta) {
    final d = Directory('$docs/studies/$id')..createSync(recursive: true);
    File('${d.path}/meta.json').writeAsStringSync(jsonEncode(meta));
    return d.path;
  }

  Map<String, dynamic> startManifest() => {
        'name': 'Makati CBD',
        'lat': 14.5547,
        'lon': 121.0244,
        'study_m': 2000.0,
        'radii': [400.0, 2000.0],
        'include_private': true,
        'status': 'running',
        'started': '2026-09-18T10:00:00',
        'analysis_started': true,
      };

  test('reads the checkpoint header the engine writes', () {
    final c = readCheckpointInfo('test/fixtures/ckpt_v3.bin')!;
    expect(c.usable, isTrue);
    expect(c.segments, 3);
    expect(c.origins, 3);
    expect(c.radii, [400.0, double.infinity]);
    expect(c.done, [3, 1]);
    // (3 + 1) radius-origins of 2 x 3
    expect(c.progress, closeTo(4 / 6, 1e-12));
    expect(c.percent, '66%');
    expect(c.finished, isFalse);
  });

  test('an interrupted run is listed with its progress and settings', () {
    final dir = study('14.5547_121.0244', startManifest());
    File('test/fixtures/ckpt_v3.bin').copySync('$dir/$checkpointFile');
    final all = listStudies(docs);
    expect(all, hasLength(1));
    final e = all.single;
    expect(e.status, StudyStatus.interrupted);
    expect(e.title, 'Makati CBD');
    expect(e.radii, [400.0, 2000.0]);
    expect(e.includePrivate, isTrue);
    expect(e.checkpoint!.percent, '66%');
    final line = e.stateLine(DateTime.now());
    expect(line, startsWith('Interrupted - 66% done, saved '));
  });

  test('the study running in this app is not offered as interrupted', () {
    study('14.5547_121.0244', startManifest());
    final e = listStudies(docs, liveId: '14.5547_121.0244').single;
    expect(e.status, StudyStatus.running);
  });

  test('a run that died before its first save still shows, and says so', () {
    study('14.5547_121.0244', startManifest());
    final e = listStudies(docs).single;
    expect(e.status, StudyStatus.interrupted);
    expect(e.checkpoint, isNull);
    expect(e.stateLine(DateTime.now()), contains('before its first save'));
  });

  test('a checkpoint from before SSC3 is recognised and not trusted', () {
    final dir = study('14.5547_121.0244', startManifest());
    final b = ByteData(64)..setUint32(0, 0x53534332, Endian.little);
    File('$dir/$checkpointFile').writeAsBytesSync(b.buffer.asUint8List());
    final e = listStudies(docs).single;
    expect(e.checkpoint!.usable, isFalse);
    expect(e.stateLine(DateTime.now()), contains('older version'));
  });

  test('finished, legacy and cloud studies keep their old meaning', () {
    // a study saved before `status` existed, with results
    final legacy = study('14.4059_121.0237', {
      'lat': 14.4059, 'lon': 121.0237, 'radii': [400.0], 'saved': '2026-09-01T00:00:00',
    });
    File('$legacy/engine_out.json').writeAsStringSync('{}');
    // a pin that arrived from another device
    study('41.8800_-87.6300', {
      'lat': 41.88, 'lon': -87.63, 'radii': [400.0], 'from_cloud': true,
    });
    final byId = {for (final e in listStudies(docs)) e.id: e};
    expect(byId['14.4059_121.0237']!.status, StudyStatus.complete);
    expect(byId['41.8800_-87.6300']!.status, StudyStatus.fromCloud);
    expect(studyIsComplete(byId['14.4059_121.0237']!.meta, legacy), isTrue);
  });

  test('updating a manifest keeps every key it does not name', () {
    final dir = study('14.5547_121.0244', {
      ...startManifest(),
      'frames': [
        {'name': 'Ayala triangle'}
      ],
    });
    updateStudyMeta(dir, {'status': 'complete', 'saved': 'now'},
        remove: ['analysis_started']);
    final m = readStudyMeta(dir)!;
    expect(m['status'], 'complete');
    expect(m['name'], 'Makati CBD');
    expect(m['frames'], hasLength(1));
    expect(m.containsKey('analysis_started'), isFalse);
    expect(File('$dir/meta.json.tmp').existsSync(), isFalse);
  });

  test('saved times read the way people say them', () {
    final now = DateTime(2026, 9, 18, 15, 0);
    expect(savedWhen(DateTime(2026, 9, 18, 10, 53), now), '10:53');
    expect(savedWhen(DateTime(2026, 9, 17, 9, 5), now), 'yesterday 09:05');
    expect(savedWhen(DateTime(2026, 9, 1, 9, 5), now), '2026-09-01');
  });
}
