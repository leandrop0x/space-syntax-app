// Builds the tutorial's two bundled sample studies (P29), headless, with the
// app's own pipeline — the same StudyRun a pin study runs through — from fixed
// inputs, never from anyone's app folder:
//
//   Intramuros    pin 14.5908, 120.9762 (the owner's study pin), the published
//                 Manila cells in ~/Dropbox/LRP48GBMiniWorking/ss-extracts/cells
//                 — the app's own input for the Philippines — assembled by the
//                 app's own region-cell code (regionCellsForBox,
//                 cellsToExtractJson), then cut to the study's fetch box, the
//                 same cut as Ciutat Vella. Whole tiles (what a pin study
//                 there assembles) made a 6.75 MB zip over 19,264 segments; the
//                 cut makes 1.69 MB over 4,374, and the 1,195 in-study streets'
//                 11,950 values are identical — an in-study value cannot see
//                 beyond study radius + largest radius (review round 24 Sep,
//                 note 8). Architect's ruling, round 41 step 5.
//   Ciutat Vella  pin 41.3826, 2.1771 (Plaça de Sant Jaume), from
//                 ~/dev/ssa-walkable-data/barcelona.json, cut to the box the
//                 app would fetch for this study (every street with a node in
//                 the box, whole — what an OpenStreetMap bbox query returns).
//
// Both: walkable, study 800 m, R400 + R800, no Rn, private roads included
// (the pin screen's default). Written to app/assets/samples/<slug>.zip as
// study transfers (transfer.dart's format), each with the map it was computed
// on (sample_map.json, so the depth tool works offline) and a sample.json
// saying what it is and where the data came from.
//
// Not part of the test suite (it lives outside test/). Rebuild with:
//   cd app && flutter test tool/samples/make_samples_test.dart
//
// To re-run the whole-tile comparison, write somewhere else instead of the
// assets, once each way, and compare the two engine_out.json files:
//   SAMPLES_OUT=/tmp/cut   flutter test tool/samples/make_samples_test.dart
//   SAMPLES_OUT=/tmp/whole INTRAMUROS_WHOLE_TILES=1 flutter test tool/samples/make_samples_test.dart
// With SAMPLES_OUT set, each sample's engine_out.json is copied beside its zip.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/acquire.dart' show fetchRadiusFor;
import 'package:foreground/pipeline.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/transfer.dart';
import 'package:foreground/tutorial/samples.dart';

final _home = Platform.environment['HOME'] ?? '';
final _manilaCells = '$_home/Dropbox/LRP48GBMiniWorking/ss-extracts/cells';
final _barcelona = '$_home/dev/ssa-walkable-data/barcelona.json';
final _out = Platform.environment['SAMPLES_OUT'];
final _wholeTiles = Platform.environment['INTRAMUROS_WHOLE_TILES'] == '1';

const _studyM = 800.0;
const _radii = [400.0, 800.0];

/// The cells a pin study at [lat],[lon] reads, copied into a scratch region
/// folder so the app's own [regionCellsForBox] assembles them.
String _manilaExtract(String docs, double lat, double lon, double fetchR) {
  final region = Directory('${regionsDir(docs)}/sample_cells')
    ..createSync(recursive: true);
  const step = 0.05;
  final dLat = fetchR / 110600.0;
  final dLon = fetchR / (111320.0 * math.cos(lat * math.pi / 180.0));
  for (
    var la = ((lat - dLat) / step).floor();
    la <= ((lat + dLat) / step).floor();
    la++
  ) {
    for (
      var lo = ((lon - dLon) / step).floor();
      lo <= ((lon + dLon) / step).floor();
      lo++
    ) {
      final name =
          'c${(la * step * 100).round()}_${(lo * step * 100).round()}.json.gz';
      final f = File('$_manilaCells/$name');
      if (f.existsSync()) f.copySync('${region.path}/$name');
    }
  }
  final cells = regionCellsForBox(docs, lat, lon, fetchR);
  // ignore: avoid_print
  print(
    '  Intramuros: ${cells.used} cells, ${cells.missing.length} absent '
    '(no file: open water), ${cells.nodes.length} nodes, ${cells.ways.length} ways',
  );
  final out = '$docs/intramuros_extract.json';
  File(out).writeAsStringSync(cellsToExtractJson(cells, lat, lon, fetchR));
  return out;
}

/// A map cut to the fetch box: every way with a node inside, whole,
/// with all its nodes; the square relations that touch a kept way, with
/// their member ways.
String _cutToFetchBox(
  String docs,
  String from,
  String slug,
  double lat,
  double lon,
  double fetchR,
) {
  final src = jsonDecode(File(from).readAsStringSync()) as Map<String, dynamic>;
  final dLat = fetchR / 110600.0;
  final dLon = fetchR / (111320.0 * math.cos(lat * math.pi / 180.0));
  final nodes = {
    for (final n in (src['nodes'] as List).cast<Map<String, dynamic>>())
      (n['id'] as num).toInt(): n,
  };
  bool inBox(int id) {
    final n = nodes[id];
    if (n == null) return false;
    return ((n['lat'] as num) - lat).abs() <= dLat &&
        ((n['lon'] as num) - lon).abs() <= dLon;
  }

  final allWays = {
    for (final w in (src['ways'] as List).cast<Map<String, dynamic>>())
      (w['id'] as num).toInt(): w,
  };
  final keep = <int>{
    for (final e in allWays.entries)
      if ((e.value['nodes'] as List).any((id) => inBox((id as num).toInt())))
        e.key,
  };
  final rels = [
    for (final r
        in ((src['relations'] as List?) ?? const [])
            .cast<Map<String, dynamic>>())
      if ((r['members'] as List).any(
        (m) => m['type'] == 'way' && keep.contains((m['ref'] as num).toInt()),
      ))
        r,
  ];
  for (final r in rels) {
    for (final m in (r['members'] as List)) {
      final id = (m['ref'] as num).toInt();
      if (m['type'] == 'way' && allWays.containsKey(id)) keep.add(id);
    }
  }
  final ways = [for (final id in keep) allWays[id]!];
  final nodeIds = <int>{
    for (final w in ways)
      for (final id in (w['nodes'] as List)) (id as num).toInt(),
  };
  final out = '$docs/${slug}_cut.json';
  File(out).writeAsStringSync(
    jsonEncode({
      'source': src['source'],
      'timestamp': src['timestamp'],
      'pin_lat': lat,
      'pin_lon': lon,
      'fetch_radius_m': fetchR,
      'nodes': [
        for (final id in nodeIds)
          if (nodes[id] != null) nodes[id],
      ],
      'ways': ways,
      if (rels.isNotEmpty) 'relations': rels,
    }),
  );
  // ignore: avoid_print
  print(
    '  $slug, cut to the fetch box: ${nodeIds.length} nodes, ${ways.length} ways, ${rels.length} square relations',
  );
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
        );
  });

  for (final s in tutorialSamples) {
    test('make the ${s.slug} sample', () async {
      final input = s.slug == 'intramuros' ? _manilaCells : _barcelona;
      if (!FileSystemEntity.isDirectorySync(input) &&
          !File(input).existsSync()) {
        fail('the fixed input is missing: $input');
      }
      final tmp = Directory.systemTemp.createTempSync('make_sample');
      final docs = tmp.path;
      try {
        final fetchR = fetchRadiusFor(_radii.reduce(math.max), _studyM);
        final extract = s.slug != 'intramuros'
            ? _cutToFetchBox(docs, _barcelona, s.slug, s.lat, s.lon, fetchR)
            : _wholeTiles
            ? _manilaExtract(docs, s.lat, s.lon, fetchR)
            : _cutToFetchBox(
                docs,
                _manilaExtract(docs, s.lat, s.lon, fetchR),
                s.slug,
                s.lat,
                s.lon,
                fetchR,
              );
        final p = StudyParams(
          lat: s.lat,
          lon: s.lon,
          studyM: _studyM,
          radii: _radii,
          includePrivate: true,
          docs: docs,
          graphVariant: 'pedestrian',
          name: s.name,
        );
        expect(p.includeRn, isFalse, reason: 'walkable: no Rn');
        final run = (await StudyRun.claim(p, extractPath: extract))!;
        await run.runAll();
        expect(
          run.stages,
          everyElement(StageState.done),
          reason: run.error ?? '',
        );
        await StudyRun.releaseIdle();
        final dir = p.studyDir;
        await buildStudySidecars(dir);

        // the paper's NAIN, checked value by value on what was written
        final out = jsonDecode(
          File('$dir/engine_out.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final segs = (out['segments'] as List).cast<Map<String, dynamic>>();
        var checked = 0, inStudy = 0;
        for (final seg in segs) {
          final pr = seg['props'] as Map<String, dynamic>;
          if (pr['in_study_area'] == true) inStudy++;
          for (final r in ['400', '800']) {
            final nc = (pr['NC_R$r'] as num?)?.toDouble();
            final td = (pr['TD_R$r'] as num?)?.toDouble();
            final nain = pr['NAIN_R$r'];
            if (nc == null || td == null) continue;
            if (td <= 0) {
              expect(nain, isNull);
            } else {
              final want = math.pow(nc + 2, 1.2) / td;
              expect(
                ((nain as num) - want).abs() / want,
                lessThan(1e-5),
                reason: 'NAIN_R$r = (NC + 2)^1.2 / TD',
              );
              checked++;
            }
          }
        }
        expect(checked, greaterThan(0));

        updateStudyMeta(dir, {'sample': s.slug, 'name': s.name});
        File(extract).copySync('$dir/$sampleMapFile');
        final ex = jsonDecode(
          File(extract).readAsStringSync(),
        ) as Map<String, dynamic>;
        File('$dir/$sampleInfoFile').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'kind': 'space-syntax-tutorial-sample',
            'slug': s.slug,
            'name': s.name,
            'place': s.place,
            'pin': [s.lat, s.lon],
            'network': 'walkable',
            'study_m': _studyM,
            'radii': _radii,
            'map_source': ex['source'],
            'map_extent': s.slug == 'intramuros' && _wholeTiles
                ? 'whole published cells'
                : 'cut to the study\'s fetch box (${fetchR.round()} m each way)',
            'map_timestamp': ex['timestamp'],
            'attribution': osmAttribution,
            'made_by': 'app/tool/samples/make_samples_test.dart',
          }),
        );

        final zip = File(
          _out == null ? 'assets/samples/${s.slug}.zip' : '$_out/${s.slug}.zip',
        );
        if (_out != null) {
          File('$dir/engine_out.json')
              .copySync('$_out/${s.slug}_engine_out.json');
        }
        zip.parent.createSync(recursive: true);
        await writeStudyTransfer(
          docs: docs,
          studyId: p.studyId,
          outPath: zip.absolute.path,
        );
        final sizes = {
          for (final f in Directory(dir).listSync().whereType<File>())
            f.uri.pathSegments.last: f.lengthSync(),
        };
        // ignore: avoid_print
        print(
          '  ${s.slug}: ${segs.length} segments, $inStudy in study, $checked NAIN values checked; '
          'zip ${zip.lengthSync()} bytes; files $sizes',
        );
      } finally {
        await StudyRun.releaseIdle();
        tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
