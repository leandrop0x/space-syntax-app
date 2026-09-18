// move_pin.dart: §2's Move pin is a FULL re-run over a new map — this tests
// the planning (which gates/edits still fall inside the new map) and the
// write (derived_from, from_cloud so the Library shows "tap to run", edits
// seeded for the new studyId) without touching the engine at all.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/move_pin.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/study_store.dart';

void main() {
  late Directory tmp;
  late String docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('move_pin_test');
    docs = tmp.path;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String writeOldStudy({
    required double lat,
    required double lon,
    List<double> radii = const [400.0, 800.0],
    List<Map<String, double>> gateList = const [],
    List<NetEdit> edits = const [],
    String name = 'Ayala Avenue',
  }) {
    final id = studyIdOf(lat, lon);
    final dir = Directory('$docs/studies/$id')..createSync(recursive: true);
    File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
      'name': name,
      'lat': lat,
      'lon': lon,
      'study_m': 500.0,
      'include_private': false,
      'radii': radii,
      'gate_list': gateList,
      'status': 'complete',
    }));
    if (edits.isNotEmpty) saveEdits(docs, id, edits);
    return dir.path;
  }

  test('plan carries gates and edits that still fall inside the new map, drops the rest', () {
    // old pin at (14.4200, 121.0200); study_m=500 -> fetch radius from
    // fetchRadiusFor(800, 500) = max(1600, 1300) = 1600 m
    final oldDir = writeOldStudy(
      lat: 14.4200,
      lon: 121.0200,
      gateList: const [
        {'lat': 14.4205, 'lon': 121.0205}, // ~80 m from old pin: near either pin
        {'lat': 14.4500, 'lon': 121.0200}, // ~3.3 km north: far from both
      ],
      edits: const [
        NetEdit('link', 14.4202, 121.0202, 14.4198, 121.0198), // stays close
        NetEdit('gate', 14.4600, 121.0600), // far away
      ],
    );

    // new pin only ~50 m from the old one -> everything nearby still fits
    final plan = planMovedStudy(docs, oldDir, 14.42005, 121.02005);

    expect(plan.derivedFrom, studyIdOf(14.4200, 121.0200));
    expect(plan.newStudyId, studyIdOf(14.42005, 121.02005));
    expect(plan.radii, [400.0, 800.0]);
    expect(plan.suggestedName, 'Ayala Avenue (moved)');

    expect(plan.carriedGates.length, 1);
    expect(plan.droppedGates, 1);
    expect(plan.carriedEdits.length, 1);
    expect(plan.carriedEdits.single.kind, 'link');
    expect(plan.droppedEdits, 1);

    expect(plan.summary, contains('full re-run'));
    expect(plan.summary, contains('2 items'));
    expect(plan.summary, contains('2 fell outside'));
  });

  test('apply writes a new study that reads as "tap to run", linked to the old one', () {
    final oldDir = writeOldStudy(lat: 14.40, lon: 121.00, name: 'Old Study');
    final plan = planMovedStudy(docs, oldDir, 14.41, 121.01);

    applyMovedStudyPlan(plan);

    final newDir = '$docs/studies/${plan.newStudyId}';
    final meta = readStudyMeta(newDir)!;
    expect(meta['derived_from'], studyIdOf(14.40, 121.00));
    expect(meta['name'], 'Old Study (moved)');
    expect(meta['from_cloud'], true);
    expect(File('$newDir/engine_out.json').existsSync(), isFalse,
        reason: 'nothing is computed yet');

    final entry = readStudy(newDir);
    expect(entry, isNotNull);
    expect(entry!.status, StudyStatus.fromCloud);
  });

  test('a link edit is dropped when only one endpoint still fits', () {
    final oldDir = writeOldStudy(
      lat: 14.00,
      lon: 121.00,
      edits: const [NetEdit('link', 14.0001, 121.0001, 14.0500, 121.0500)],
    );
    final plan = planMovedStudy(docs, oldDir, 14.0001, 121.0001);
    expect(plan.carriedEdits, isEmpty);
    expect(plan.droppedEdits, 1);
  });

  test('an unnamed old study suggests no name', () {
    final oldDir = writeOldStudy(lat: 10.0, lon: 100.0, name: '');
    final plan = planMovedStudy(docs, oldDir, 10.01, 100.01);
    expect(plan.suggestedName, isEmpty);
  });
}
