// Step 3, items 1 and 2: graph_variant/exclude_shadow_footways travel with
// a study through meta.json, and a vehicular and a walkable study at the
// SAME pin are two separate studies (studyIdFor's `_ped` suffix), not one
// record overwriting the other.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/study_store.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('walkable_identity_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String study(String id, Map<String, dynamic> meta) {
    final d = Directory('$docs/studies/$id')..createSync(recursive: true);
    File('${d.path}/meta.json').writeAsStringSync(jsonEncode(meta));
    return d.path;
  }

  group('studyIdFor / studyIdOf', () {
    test('vehicular id is unchanged — no suffix, four decimal places', () {
      expect(studyIdFor(14.5547, 121.0244), '14.5547_121.0244');
      expect(studyIdFor(14.5547, 121.0244, 'vehicular'), '14.5547_121.0244');
      expect(studyIdOf(14.5547, 121.0244), '14.5547_121.0244');
    });

    test('pedestrian id carries the _ped suffix', () {
      expect(studyIdFor(14.5547, 121.0244, 'pedestrian'), '14.5547_121.0244_ped');
      expect(studyIdOf(14.5547, 121.0244, 'pedestrian'), '14.5547_121.0244_ped');
    });

    test('round-trip through split(\'_\') recovers lat, lon and the ped flag', () {
      for (final id in ['14.5547_121.0244', '14.5547_121.0244_ped']) {
        final parts = id.split('_');
        final ped = parts.length == 3 && parts[2] == 'ped';
        final la = double.parse(parts[0]);
        final lo = double.parse(parts[1]);
        expect(la, 14.5547);
        expect(lo, 121.0244);
        expect(ped, id.endsWith('_ped'));
      }
    });
  });

  group('StudyEntry meta defaults (absent = vehicular / shadow-exclude on)', () {
    test('a study saved before this field existed reads as vehicular', () {
      final dir = study('14.5547_121.0244', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'saved': '2026-09-01T00:00:00',
      });
      File('$dir/engine_out.json').writeAsStringSync('{}');
      final e = listStudies(docs).single;
      expect(e.graphVariant, 'vehicular');
      expect(e.isPedestrian, isFalse);
      expect(e.excludeShadowFootways, isTrue);
    });

    test('a saved pedestrian study reads its own variant and switch back', () {
      final dir = study('14.5547_121.0244_ped', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'saved': '2026-09-01T00:00:00',
        'graph_variant': 'pedestrian', 'exclude_shadow_footways': false,
      });
      File('$dir/engine_out.json').writeAsStringSync('{}');
      final e = listStudies(docs).single;
      expect(e.graphVariant, 'pedestrian');
      expect(e.isPedestrian, isTrue);
      expect(e.excludeShadowFootways, isFalse);
    });
  });

  group('coexistence: both variants at one pin', () {
    test('a vehicular and a walkable study at the same pin are two studies', () {
      final vDir = study('14.5547_121.0244', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'saved': '2026-09-01T00:00:00',
      });
      File('$vDir/engine_out.json').writeAsStringSync('{}');
      final pDir = study('14.5547_121.0244_ped', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'saved': '2026-09-01T00:00:00',
        'graph_variant': 'pedestrian',
      });
      File('$pDir/engine_out.json').writeAsStringSync('{}');

      final all = listStudies(docs);
      expect(all, hasLength(2));
      final byId = {for (final e in all) e.id: e};
      expect(byId['14.5547_121.0244']!.isPedestrian, isFalse);
      expect(byId['14.5547_121.0244_ped']!.isPedestrian, isTrue);
      // same coordinates, genuinely two folders on disk
      expect(byId['14.5547_121.0244']!.dir, isNot(byId['14.5547_121.0244_ped']!.dir));
      expect(byId['14.5547_121.0244']!.lat, byId['14.5547_121.0244_ped']!.lat);
      expect(byId['14.5547_121.0244']!.lon, byId['14.5547_121.0244_ped']!.lon);
    });

    test('interrupted vehicular and walkable runs at one pin are both listed, separately', () {
      final vDir = study('14.5547_121.0244', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'status': 'running',
        'started': '2026-09-18T10:00:00', 'analysis_started': true,
      });
      File('test/fixtures/ckpt_v3.bin').copySync('$vDir/$checkpointFile');
      final pDir = study('14.5547_121.0244_ped', {
        'lat': 14.5547, 'lon': 121.0244, 'radii': [400.0], 'status': 'running',
        'started': '2026-09-18T10:00:00', 'analysis_started': true,
        'graph_variant': 'pedestrian',
      });
      File('test/fixtures/ckpt_v3.bin').copySync('$pDir/$checkpointFile');

      final all = listStudies(docs);
      expect(all, hasLength(2));
      expect(all.every((e) => e.status == StudyStatus.interrupted), isTrue);
    });
  });

  group('StudyParams.cfgJson', () {
    test('carries graph_variant and exclude_shadow_footways for the engine', () {
      final p = StudyParams(
          lat: 14.5547,
          lon: 121.0244,
          studyM: 2000,
          radii: const [400.0],
          includePrivate: false,
          docs: docs,
          graphVariant: 'pedestrian',
          excludeShadowFootways: false);
      final cfg = jsonDecode(p.cfgJson(const [])) as Map<String, dynamic>;
      expect(cfg['graph_variant'], 'pedestrian');
      expect(cfg['exclude_shadow_footways'], false);
      expect(p.studyId, '14.5547_121.0244_ped');
    });

    test('defaults match the engine\'s own default (vehicular, shadow-exclude on)', () {
      final p = StudyParams(
          lat: 14.5547,
          lon: 121.0244,
          studyM: 2000,
          radii: const [400.0],
          includePrivate: false,
          docs: docs);
      expect(p.graphVariant, 'vehicular');
      expect(p.excludeShadowFootways, isTrue);
      expect(p.studyId, '14.5547_121.0244');
    });
  });
}
