// P26: the walkable 2 km cap and region studies — everything on the app side.
//
// The engine's own half (in-study = the box less the largest radius; a pin
// study's flags unchanged bit for bit) is proven in core/ss-core's tests and
// by the vehicular byte-identity run; here the same rule is checked once more
// END TO END, through the app's own FFI call with a region box, so the
// config the app sends is the config the engine reads.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/acquire.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/device_budget.dart';
import 'package:foreground/engine.dart' as engine;
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/radii_merge.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/region_study_dialog.dart';
import 'package:foreground/screens/regions_screen.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/study_store.dart';
import 'package:foreground/transfer.dart';

const _cell = 'test/fixtures/cell_trafalgar.json.gz';

/// The Trafalgar cell's region: one 0.05-degree cell, c5150_-15.
const StudyBox _cellBox = (
  south: 51.50,
  west: -0.15,
  north: 51.55,
  east: -0.10,
);

Region _region(String id, StudyBox b, {bool complete = true}) => Region(
  id: id,
  name: 'Westminster',
  south: b.south,
  west: b.west,
  north: b.north,
  east: b.east,
  created: '2026-09-24T00:00:00',
  source: 'overpass',
  timestamp: '2026-09-18T00:00:00Z',
  cells: 1,
  bytes: 1,
  complete: complete,
  squares: 1,
);

void _putRegion(String docs, Region r, Map<String, List<int>> cells) {
  final dir = Directory('${regionsDir(docs)}/${r.id}')
    ..createSync(recursive: true);
  File('${dir.path}/region.json').writeAsStringSync(jsonEncode(r.toJson()));
  cells.forEach(
    (name, bytes) => File('${dir.path}/$name.json.gz').writeAsBytesSync(bytes),
  );
}

/// The cell as an engine map: a cell has no pin or fetch radius of its own
/// (the app adds them when it assembles one, as writeRegionExtract does).
String _extract() => jsonEncode({
  ..._cellJson(),
  'pin_lat': 51.508,
  'pin_lon': -0.128,
  'fetch_radius_m': 0,
});

Map<String, dynamic> _cellJson() =>
    jsonDecode(utf8.decode(gzip.decode(File(_cell).readAsBytesSync())))
        as Map<String, dynamic>;

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/window'),
    (_) async => null,
  );
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/device'),
    (_) async => null,
  );
  m.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUpAll(() {
    root = Directory.systemTemp.createTempSync('region_study_test');
    containerRoot = root.path;
    Directory(appDocs).createSync(recursive: true);
    File('$appDocs/onboarded').writeAsStringSync('1');
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    for (final sub in ['studies', 'regions']) {
      final d = Directory('$appDocs/$sub');
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    for (final f in ['extract.json', 'extract.meta.json']) {
      final x = File('$appDocs/$f');
      if (x.existsSync()) x.deleteSync();
    }
    _mockChannels();
  });

  group('ids', () {
    test(
      'a region study\'s id comes from its box and never looks like a pin',
      () {
        expect(
          regionStudyIdFor(_cellBox),
          'region_51.500_-0.150_51.550_-0.100_ped',
        );
        expect(isRegionStudyId(regionStudyIdFor(_cellBox)), isTrue);
        // pin ids begin with a number (or a minus sign): never `region_`
        for (final (lat, lon) in [(51.5, -0.15), (-33.9, 151.2), (0.0, 0.0)]) {
          for (final v in ['vehicular', 'pedestrian']) {
            expect(isRegionStudyId(studyIdFor(lat, lon, v)), isFalse);
            expect(studyIdFor(lat, lon, v), isNot(regionStudyIdFor(_cellBox)));
          }
        }
        final p = StudyParams(
          lat: 51.525,
          lon: -0.125,
          studyM: 2000,
          radii: const [400.0],
          includePrivate: false,
          docs: appDocs,
          graphVariant: 'pedestrian',
          studyBox: _cellBox,
        );
        expect(p.studyId, regionStudyIdFor(_cellBox));
        expect(
          p.studyDir.endsWith('/studies/${regionStudyIdFor(_cellBox)}'),
          isTrue,
        );
      },
    );
  });

  group('the 2 km cap', () {
    test('walkable runs default to no Rn; vehicular keep it', () {
      StudyParams p(String v) => StudyParams(
        lat: 1,
        lon: 1,
        studyM: 800,
        radii: const [400.0, 800.0],
        includePrivate: false,
        docs: appDocs,
        graphVariant: v,
      );
      expect(p('pedestrian').includeRn, isFalse);
      expect(p('vehicular').includeRn, isTrue);
      expect(
        jsonDecode(p('pedestrian').cfgJson(const []))['include_rn'],
        isFalse,
      );
      expect(
        jsonDecode(p('vehicular').cfgJson(const []))['include_rn'],
        isTrue,
      );
      // continuing a run saved before P26 keeps what it was saved with
      final old = StudyParams(
        lat: 1,
        lon: 1,
        studyM: 800,
        radii: const [400.0],
        includePrivate: false,
        docs: appDocs,
        graphVariant: 'pedestrian',
        includeRn: true,
      );
      expect(jsonDecode(old.cfgJson(const []))['include_rn'], isTrue);
    });

    test('a pin study\'s config carries no box, as before', () {
      final p = StudyParams(
        lat: 1,
        lon: 1,
        studyM: 800,
        radii: const [400.0],
        includePrivate: false,
        docs: appDocs,
      );
      final cfg = jsonDecode(p.cfgJson(const [])) as Map<String, dynamic>;
      expect(cfg.containsKey('study_box'), isFalse);
      final r = StudyParams(
        lat: 51.525,
        lon: -0.125,
        studyM: 400,
        radii: const [400.0],
        includePrivate: false,
        docs: appDocs,
        graphVariant: 'pedestrian',
        studyBox: _cellBox,
      );
      expect(jsonDecode(r.cfgJson(const []))['study_box'], {
        'south': 51.5,
        'west': -0.15,
        'north': 51.55,
        'east': -0.1,
      });
    });

    test('what a walkable run leaves out, named', () {
      expect(capWalkableRadii([400, 2000, 2500, 5000]), [400, 2000]);
      expect(
        walkableCapDrops(
          radii: [400, 2000, 5000],
          hasRn: true,
          graphVariant: 'pedestrian',
        ),
        ['R5000', 'Rn'],
      );
      expect(
        walkableCapDrops(
          radii: [400, 2000],
          hasRn: false,
          graphVariant: 'pedestrian',
        ),
        isEmpty,
      );
      expect(
        walkableCapDrops(radii: [5000], hasRn: true, graphVariant: 'vehicular'),
        isEmpty,
        reason: 'vehicular is unchanged',
      );
    });

    Future<String> savedStudy(Map<String, dynamic> meta) async {
      final dir = Directory('$appDocs/studies/s_${meta.hashCode}')
        ..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(jsonEncode(meta));
      return dir.path;
    }

    test('Add radii refuses a walkable radius over 2 km', () async {
      final dir = await savedStudy({
        'lat': 1.0,
        'lon': 1.0,
        'study_m': 800.0,
        'radii': [400.0, 800.0],
        'graph_variant': 'pedestrian',
        'engine_build': engineNumbersBuild,
        'graph_fp': 'x',
        'origins_fp': 'y',
      });
      await expectLater(
        addRadii(dir, appDocs, [2500.0]),
        throwsA(
          isA<RadiiMergeRefused>().having(
            (e) => e.reason,
            'reason',
            contains('2 km'),
          ),
        ),
      );
    });

    test(
      'Add radii refuses a region study a radius past its largest',
      () async {
        final dir = await savedStudy({
          'lat': 51.525,
          'lon': -0.125,
          'study_m': 800.0,
          'radii': [400.0, 800.0],
          'graph_variant': 'pedestrian',
          'engine_build': engineNumbersBuild,
          'graph_fp': 'x',
          'origins_fp': 'y',
          'study_box': studyBoxToJson(_cellBox),
        });
        await expectLater(
          addRadii(dir, appDocs, [1200.0]),
          throwsA(
            isA<RadiiMergeRefused>().having(
              (e) => e.reason,
              'reason',
              contains('faded band'),
            ),
          ),
        );
      },
    );

    test('a region study has no vehicular sibling', () async {
      final dir = await savedStudy({
        'lat': 51.525,
        'lon': -0.125,
        'study_m': 800.0,
        'radii': [400.0],
        'graph_variant': 'pedestrian',
        'study_box': studyBoxToJson(_cellBox),
      });
      await expectLater(
        runAsVariant(dir, appDocs, 'vehicular'),
        throwsA(isA<RadiiMergeRefused>()),
      );
    });

    test(
      'a walkable sibling of a study with nothing under 2 km is refused',
      () async {
        final dir = await savedStudy({
          'lat': 1.0,
          'lon': 1.0,
          'study_m': 5000.0,
          'radii': [5000.0],
          'graph_variant': 'vehicular',
        });
        await expectLater(
          runAsVariant(dir, appDocs, 'pedestrian'),
          throwsA(
            isA<RadiiMergeRefused>().having(
              (e) => e.reason,
              'reason',
              contains('none'),
            ),
          ),
        );
      },
    );
  });

  group('the region\'s map', () {
    test(
      'every node, way and square relation once, across overlapping cells',
      () {
        final cell = _cellJson();
        // the neighbouring cell repeats every street of this one (as cells
        // repeat the streets that cross their edge) and adds a square relation
        final neighbour = Map<String, dynamic>.from(cell)
          ..['relations'] = [
            {
              'type': 'relation',
              'id': 777,
              'members': [
                {
                  'type': 'way',
                  'ref': (cell['ways'] as List).first['id'],
                  'role': 'outer',
                },
              ],
              'tags': {
                'type': 'multipolygon',
                'highway': 'pedestrian',
                'name': 'A square',
              },
            },
          ];
        final box = (south: 51.50, west: -0.15, north: 51.55, east: -0.05);
        _putRegion(appDocs, _region('two', box), {
          'c5150_-15': gzip.encode(utf8.encode(jsonEncode(cell))),
          'c5150_-10': gzip.encode(utf8.encode(jsonEncode(neighbour))),
        });
        expect(regionBoxCellFiles(appDocs, box), hasLength(2));
        final out = '${root.path}/region_extract.json';
        final st = writeRegionExtract(
          appDocs,
          box,
          out,
          pinLat: 51.525,
          pinLon: -0.1,
        );
        expect(st.cells, 2);
        expect(st.nodes, (cell['nodes'] as List).length);
        expect(st.ways, (cell['ways'] as List).length);
        expect(st.relations, 1);
        final v =
            jsonDecode(File(out).readAsStringSync()) as Map<String, dynamic>;
        expect((v['nodes'] as List).length, st.nodes);
        expect((v['ways'] as List).length, st.ways);
        expect((v['relations'] as List).single['id'], 777);
        expect(v['pin_lat'], 51.525);
        // ids unique, and each element exactly as the cell had it
        final ids = {for (final w in v['ways'] as List) w['id']};
        expect(ids.length, st.ways);
        expect((v['ways'] as List).first, (cell['ways'] as List).first);
      },
    );

    test('its cache is never mistaken for a pin study\'s map', () async {
      _putRegion(appDocs, _region('w', _cellBox), {
        'c5150_-15': File(_cell).readAsBytesSync(),
      });
      final path = await acquireRegionExtract(
        docs: appDocs,
        box: _cellBox,
        lat: 51.525,
        lon: -0.125,
      );
      expect(regionExtractFits(appDocs, _cellBox), isTrue);
      // same centre, any radius: a pin study must fetch its own map
      expect(sharedExtractFits(appDocs, 51.525, -0.125, 100), isFalse);
      // and asking again reuses it
      final t = File(path).lastModifiedSync();
      await acquireRegionExtract(
        docs: appDocs,
        box: _cellBox,
        lat: 51.525,
        lon: -0.125,
      );
      expect(File(path).lastModifiedSync(), t);
    });

    test('a region with no cells here says so', () async {
      await expectLater(
        acquireRegionExtract(
          docs: appDocs,
          box: _cellBox,
          lat: 51.525,
          lon: -0.125,
        ),
        throwsA(
          isA<Exception>().having((e) => '$e', 'message', contains('Download')),
        ),
      );
    });
  });

  group('the engine, through the app\'s own call', () {
    test(
      'in-study is the box less the largest radius, nothing cut away',
      () async {
        // a box inside the fixture's 250 m of streets, about 400 m square,
        // so streets fall inside, in the band and beyond it
        const b = (
          south: 51.5062,
          west: -0.1310,
          north: 51.5098,
          east: -0.1252,
        );
        const rmax = 100.0;
        final extract = _extract();
        Future<StudyResults> run(StudyBox? box) async => StudyResults.parse(
          await engine.runStudy(
            jsonEncode({
              'pin_lat': 51.508,
              'pin_lon': -0.128,
              'study_radius_m': 300.0,
              'radii': [50.0, rmax],
              'include_rn': false,
              'graph_variant': 'pedestrian',
              'study_box': ?(box == null ? null : studyBoxToJson(box)),
            }),
            extract,
          ),
          51.508,
          -0.128,
          graphVariant: 'pedestrian',
        );
        final region = await run(b);
        final circle = await run(null);
        // the same network is analysed either way: a region cuts nothing away
        expect(region.segments.length, circle.segments.length);
        double edgeM(double lat, double lon) {
          final k = math.cos(lat * math.pi / 180) * 111320.0;
          return [
            (lat - b.south) * 110600.0,
            (b.north - lat) * 110600.0,
            (lon - b.west) * k,
            (b.east - lon) * k,
          ].reduce(math.min);
        }

        var inside = 0, band = 0, beyond = 0, unclear = 0;
        // read the midpoints from the engine's own GeoJSON-shaped payload
        final payload = jsonDecode(
          await engine.runStudy(
            jsonEncode({
              'pin_lat': 51.508,
              'pin_lon': -0.128,
              'study_radius_m': 300.0,
              'radii': [50.0, rmax],
              'include_rn': false,
              'graph_variant': 'pedestrian',
              'study_box': studyBoxToJson(b),
            }),
            extract,
          ),
        ) as Map<String, dynamic>;
        for (final f in payload['segments'] as List) {
          final coords = (f['coords'] as List).cast<List>();
          final a = coords.first, z = coords.last;
          final lat = ((a[1] as num) + (z[1] as num)) / 2;
          final lon = ((a[0] as num) + (z[0] as num)) / 2;
          final flag = f['props']['in_study_area'] == true;
          final e = edgeM(lat, lon);
          // chord midpoints and projection differ from the engine's by a few
          // metres; only judge streets clear of the thresholds
          if ((e - rmax).abs() < 15 || e.abs() < 15) {
            unclear++;
            continue;
          }
          if (e > rmax) {
            expect(flag, isTrue, reason: 'inside, $e m from the edge');
            inside++;
          } else if (e > 0) {
            expect(flag, isFalse, reason: 'in the band, $e m from the edge');
            band++;
          } else {
            expect(flag, isFalse, reason: 'beyond the box');
            beyond++;
          }
        }
        expect(inside, greaterThan(20));
        expect(band, greaterThan(20));
        expect(beyond, greaterThan(20));
        expect(unclear, lessThan(inside + band + beyond));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('transfer and sync', () {
    Directory regionStudy() {
      final id = regionStudyIdFor(_cellBox);
      final dir = Directory('$appDocs/studies/$id')
        ..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(
        jsonEncode({
          'lat': 51.525,
          'lon': -0.125,
          'study_m': 800.0,
          'radii': [400.0, 800.0],
          'graph_variant': 'pedestrian',
          'include_rn': false,
          'study_box': studyBoxToJson(_cellBox),
          'region_name': 'Westminster',
          'name': 'Westminster',
          'updated': '2026-09-24T00:00:00Z',
        }),
      );
      File('${dir.path}/engine_out.json').writeAsStringSync('{"segments":[]}');
      return dir;
    }

    test(
      'a build ≤40 refuses a region transfer; this build restores it',
      () async {
        regionStudy();
        final out = '${root.path}/t.zip';
        await writeStudyTransfer(
          docs: appDocs,
          studyId: regionStudyIdFor(_cellBox),
          outPath: out,
        );
        final names = ZipDecoder()
            .decodeBytes(File(out).readAsBytesSync())
            .files
            .map((f) => f.name)
            .toList();
        expect(names, contains(regionStudyManifest));
        // build 40's importer test, verbatim: any file ending `meta.json`?
        expect(
          names.any((n) => n.endsWith('meta.json')),
          isFalse,
          reason: 'an old build must find no manifest and refuse the zip',
        );

        // a pin study at the region's centre, which an old reading would hit
        final pin = Directory(
          '$appDocs/studies/${studyIdFor(51.525, -0.125, 'pedestrian')}',
        )..createSync(recursive: true);
        File('${pin.path}/meta.json')
            .writeAsStringSync('{"lat":51.525,"lon":-0.125}');
        Directory('$appDocs/studies/${regionStudyIdFor(_cellBox)}')
            .deleteSync(recursive: true);

        final r = await importFile(appDocs, out);
        expect(r.kind, ImportKind.study);
        expect(r.studyId, regionStudyIdFor(_cellBox));
        final back = readStudy('$appDocs/studies/${r.studyId}')!;
        expect(back.isRegion, isTrue);
        expect(back.studyBox, _cellBox);
        expect(
          File('${pin.path}/meta.json').readAsStringSync(),
          '{"lat":51.525,"lon":-0.125}',
          reason: 'the pin study is untouched',
        );
      },
    );

    group('iCloud', () {
      const channel = MethodChannel('dev.leandrop0x.foreground/cloud');
      late Map<String, String> store;

      void native({required bool build41}) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'available':
                  return true;
                case 'get':
                  // exactly what each build's native `get` passes through
                  return {
                    for (final e in store.entries)
                      if (e.key.startsWith('study:') ||
                          e.key.startsWith('studyw:') ||
                          (build41 && e.key.startsWith('studyr:')))
                        e.key: e.value,
                  };
                case 'put':
                  final a = call.arguments as Map;
                  store[a['key'] as String] = a['value'] as String;
                  return true;
              }
              return null;
            });
      }

      setUp(() {
        store = {};
        CloudSync.backend = ICloudBackend();
      });

      test('a region study syncs under studyr:, carrying its box', () async {
        native(build41: true);
        regionStudy();
        final mine = localStudy(appDocs, regionStudyIdFor(_cellBox))!;
        expect(mine.isRegion, isTrue);
        await CloudSync.push(mine);
        expect(store.keys.single, 'studyr:${regionStudyIdFor(_cellBox)}');
        final back = (await CloudSync.pull())[regionStudyIdFor(_cellBox)]!;
        expect(back.studyBox, _cellBox);
        expect(back.regionName, 'Westminster');
      });

      test('a device on build ≤40 never sees it', () async {
        store['studyr:${regionStudyIdFor(_cellBox)}'] =
            '{"lat":51.525,"lon":-0.125}';
        native(build41: false);
        expect(await CloudSync.pull(), isEmpty);
      });

      test('only a region id may use the region prefix', () async {
        native(build41: true);
        store['studyr:51.5250_-0.1250_ped'] = '{"lat":51.525,"lon":-0.125}';
        expect(await CloudSync.pull(), isEmpty);
      });

      test(
        'arriving here, it is a region study, walkable without Rn',
        () async {
          native(build41: true);
          final s = CloudStudy(
            id: regionStudyIdFor(_cellBox),
            lat: 51.525,
            lon: -0.125,
            studyM: 800,
            radii: const [400.0, 800.0],
            includePrivate: false,
            graphVariant: 'pedestrian',
            name: 'Westminster',
            edits: const [],
            updated: DateTime.utc(2026, 9, 24),
            studyBox: _cellBox,
            regionName: 'Westminster',
          );
          store['studyr:${s.id}'] = jsonEncode(s.toJson());
          expect(await syncStudies(appDocs), 1);
          final e = readStudy('$appDocs/studies/${s.id}')!;
          expect(e.isRegion, isTrue);
          expect(e.includeRn, isFalse);
          expect(e.regionName, 'Westminster');
        },
      );
    });
  });

  group('the estimator', () {
    test('counts a region from its cells, each street once', () {
      final one = (south: 51.50, west: -0.15, north: 51.55, east: -0.10);
      _putRegion(appDocs, _region('one', one), {
        'c5150_-15': File(_cell).readAsBytesSync(),
      });
      final single = estimateSegmentsForRegion(
        docs: appDocs,
        box: one,
        isPedestrian: true,
        includePrivate: false,
      );
      final cell = _cellJson();
      final direct = keptWayStats(
        {
          for (final n in cell['nodes'] as List)
            (n['id'] as num).toInt(): [
              (n['lat'] as num).toDouble(),
              (n['lon'] as num).toDouble(),
            ],
        },
        cell['ways'] as List,
        pedestrian: true,
        includePrivate: false,
      );
      expect(single.fromMap, isTrue);
      expect(single.segments, direct.segments);
      // the same streets again in a neighbouring cell add nothing
      final two = (south: 51.50, west: -0.15, north: 51.55, east: -0.05);
      _putRegion(appDocs, _region('two', two), {
        'c5150_-10': File(_cell).readAsBytesSync(),
      });
      expect(
        estimateSegmentsForRegion(
          docs: appDocs,
          box: two,
          isPedestrian: true,
          includePrivate: false,
        ).segments,
        direct.segments,
      );
    });

    test('the owner\'s Paris region against the engine (this machine only)', () {
      // A COPY of the owner's Paris region cells, never the app's live
      // folder: the OS can hold that folder while the app is open, and a
      // test reading it hung the whole suite (step 3b). Copied once with
      //   cp -p <app container>/Documents/regions/r_48.87_2.30/{c*.json.gz,region.json} \
      //     ~/dev/ssa-walkable-data/paris_region/
      final src = Directory(
          '${Platform.environment['HOME']}/dev/ssa-walkable-data/paris_region');
      if (!File('${src.path}/region.json').existsSync()) {
        markTestSkipped('no copy of the Paris region at ${src.path}');
        return;
      }
      const paris = (south: 48.75, west: 2.15, north: 49.0, east: 2.45);
      final docs = Directory('${root.path}/paris_docs');
      final dest = Directory('${docs.path}/regions/r_48.87_2.30')
        ..createSync(recursive: true);
      for (final f in src.listSync().whereType<File>()) {
        f.copySync('${dest.path}/${f.uri.pathSegments.last}');
      }
      final e = estimateSegmentsForRegion(
        docs: docs.path,
        box: paris,
        isPedestrian: true,
        includePrivate: false,
      );
      // the engine's own count for this region, walkable, R400-R2000
      // (ss-cli --region-box, 24 Sep 2026): 219,101 segments
      const engineCount = 219101;
      expect(
        e.segments / engineCount,
        inInclusiveRange(0.8, 1.25),
        reason: 'estimate ${e.segments} vs engine $engineCount',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('screens', () {
    Future<void> show(
      WidgetTester t,
      Widget w, {
      Size size = const Size(390, 1400),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: w,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('pin screen: walkable hides radii over 2 km and says why', (
      t,
    ) async {
      await show(t, const PinScreen(initialName: 'test'));
      expect(find.text('5km'), findsOneWidget);
      expect(find.byKey(const ValueKey('walkable-cap-note')), findsNothing);
      await t.tap(find.text('Everything walkable'));
      await t.pump();
      expect(find.text('5km'), findsNothing);
      expect(find.text('2.5km'), findsNothing);
      expect(find.text('2km'), findsOneWidget);
      expect(find.byKey(const ValueKey('walkable-cap-note')), findsOneWidget);
      // back to vehicular: the larger radii are still chosen
      await t.tap(find.text('Streets for vehicles'));
      await t.pump();
      expect(find.text('5km'), findsOneWidget);
    });

    testWidgets(
      'Regions: a complete region offers the analysis, an incomplete one not',
      (t) async {
        _putRegion(appDocs, _region('done', _cellBox), {
          'c5150_-15': File(_cell).readAsBytesSync(),
        });
        _putRegion(
          appDocs,
          _region('half', (
            south: 10.0,
            west: 10.0,
            north: 10.05,
            east: 10.05,
          ), complete: false),
          {},
        );
        await show(t, const RegionsScreen());
        await t.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const ValueKey('analyse-region-done')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('analyse-region-half')), findsNothing);
      },
    );

    testWidgets(
      'the region dialog: radii to 2 km, the band named, the size shown',
      (t) async {
        List<double>? chosen;
        await show(
          t,
          Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () async => chosen = await showDialog<List<double>>(
                  context: ctx,
                  builder: (_) => RegionStudyDialog(
                    region: _region('done', _cellBox),
                    docs: appDocs,
                    countSegments: () async => 12345,
                    readBudget: () async => const DeviceBudget(
                      availableBytes: 4000000000,
                      physicalBytes: 8000000000,
                      processors: 8,
                      lowPower: false,
                      diskFreeBytes: 100000000000,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        for (final r in regionStudyRadii) {
          expect(r, lessThanOrEqualTo(walkableMaxRadiusM));
          expect(
            find.byKey(ValueKey('region-radius-${r.toInt()}')),
            findsOneWidget,
          );
        }
        expect(
          find.textContaining('within 2 km of the region'),
          findsOneWidget,
        );
        // step 3b / P30: the measured time is said before the run, plainly,
        // and the old "11 minutes to clean" is gone
        expect(
          find.byKey(const ValueKey('region-cleaning-note')),
          findsOneWidget,
        );
        expect(find.textContaining('11 minutes'), findsNothing);
        expect(
          find.textContaining('Preparing the network now takes seconds'),
          findsOneWidget,
        );
        expect(find.textContaining('took about 4 minutes for the whole run on a Mac'),
            findsOneWidget);
        expect(find.textContaining('A phone is slower, and has not been measured'),
            findsOneWidget);
        expect(find.textContaining('12'), findsWidgets);
        // drop 2 km: the band narrows to the new largest radius
        await t.tap(find.byKey(const ValueKey('region-radius-2000')));
        await t.pump();
        expect(
          find.textContaining('within 1.2 km of the region'),
          findsOneWidget,
        );
        await t.tap(find.byKey(const ValueKey('region-analyse')));
        await t.pumpAndSettle();
        expect(chosen, [400.0, 800.0, 1200.0]);
      },
    );

    testWidgets(
      'results: a region study has no Move pin and no vehicular sibling, '
      'and Add radii stops at its largest radius',
      (t) async {
        final extract = _extract();
        final out = await t.runAsync(
          () => engine.runStudy(
            jsonEncode({
              'pin_lat': 51.525,
              'pin_lon': -0.125,
              'study_radius_m': 800.0,
              'radii': [400.0, 800.0],
              'include_rn': false,
              'graph_variant': 'pedestrian',
              'study_box': studyBoxToJson(_cellBox),
            }),
            extract,
          ),
        );
        final res = StudyResults.parse(
          out!,
          51.525,
          -0.125,
          graphVariant: 'pedestrian',
        );
        final picked = <String>[];
        await show(
          t,
          ResultsScreen(
            results: res,
            place: 'Westminster',
            studyId: regionStudyIdFor(_cellBox),
            onReRun: (req, _) async {
              picked.add('$req');
              return res;
            },
            onMovePin: () => picked.add('move'),
          ),
          size: const Size(1280, 800),
        );
        expect(find.byKey(const ValueKey('region-note')), findsOneWidget);
        expect(find.textContaining('within 800 m of its edge'), findsOneWidget);
        await t.tap(find.byIcon(Icons.history).first);
        await t.pumpAndSettle();
        expect(find.text('Move pin…'), findsNothing);
        expect(find.text('Run as vehicular network…'), findsNothing);
        await t.tap(find.text('Add radii…'));
        await t.pumpAndSettle();
        // 400 and 800 are in the study; nothing up to 800 is left to add,
        // and nothing larger is offered
        expect(find.text('Nothing available.'), findsOneWidget);
        expect(find.text('R1200'), findsNothing);
        expect(find.text('R2000'), findsNothing);
      },
    );

    testWidgets(
      'results: recomputing an older walkable study names what it drops',
      (t) async {
        final extract = _extract();
        final out = await t.runAsync(
          () => engine.runStudy(
            jsonEncode({
              'pin_lat': 51.508,
              'pin_lon': -0.128,
              'study_radius_m': 300.0,
              'radii': [100.0, 2500.0],
              'include_rn': true,
              'graph_variant': 'pedestrian',
            }),
            extract,
          ),
        );
        final res = StudyResults.parse(
          out!,
          51.508,
          -0.128,
          graphVariant: 'pedestrian',
        );
        final picked = <String>[];
        await show(
          t,
          ResultsScreen(
            results: res,
            place: 'old walkable study',
            onReRun: (req, _) async {
              picked.add(req.runtimeType.toString());
              return res;
            },
          ),
          size: const Size(1280, 800),
        );
        await t.tap(find.byIcon(Icons.history).first);
        await t.pumpAndSettle();
        await t.tap(find.text('Recompute all'));
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('walkable-cap-dialog')),
          findsOneWidget,
        );
        expect(
          find.textContaining('keep R100 and drop R2500 and Rn'),
          findsOneWidget,
        );
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(
          picked,
          isEmpty,
          reason: 'nothing runs until the analyst agrees',
        );
        await t.tap(find.byIcon(Icons.history).first);
        await t.pumpAndSettle();
        await t.tap(find.text('Recompute all'));
        await t.pumpAndSettle();
        await t.tap(find.text('Recompute'));
        await t.pumpAndSettle();
        expect(picked, ['RecomputeAll']);
      },
    );
  });
}
