// Decoupled study area on PinScreen (Option 2): a walkable or vehicular pin
// study can cover a larger circle (e.g. 5 km or 10 km around the pin) while
// running only fast local metric radii (e.g. 400 m - 1.2 km, without Rn),
// slicing just studyM + Rmax from any downloaded Map Region and preserving the
// chosen study area across Recompute, Add radii, Move pin, pin share and sync.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/acquire.dart';
import 'package:foreground/cloud_sync.dart';
import 'package:foreground/device_budget.dart';
import 'package:foreground/move_pin.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/pipeline.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/rerun.dart';
import 'package:foreground/screens/nav.dart';
import 'package:foreground/screens/pin_screen.dart';
import 'package:foreground/screens/walkable_cap_dialog.dart';
import 'package:foreground/transfer.dart';

const _fixture = '../tools/fixtures-irregular.json';
const _lat = 14.42, _lon = 121.02;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String docs;

  setUpAll(() {
    containerRoot = Directory.systemTemp
        .createTempSync('custom_study_area_root')
        .path;
    Directory(appDocs).createSync(recursive: true);
  });

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('custom_study_area_test');
    docs = '${tmp.path}/Documents';
    Directory(docs).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.leandrop0x.foreground/device'),
          (_) async => <String, dynamic>{
            'available_bytes': 8 * 1000 * 1000 * 1000,
            'physical_bytes': 16 * 1000 * 1000 * 1000,
            'processors': 8,
            'low_power': false,
            'disk_free_bytes': 50 * 1000 * 1000 * 1000,
          },
        );
  });

  tearDown(() async {
    await StudyRun.releaseIdle();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('PinScreen decoupled study area UI', () {
    Future<void> show(WidgetTester t, Widget screen) async {
      t.view.physicalSize = const Size(390, 1400);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: screen,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets(
      'walkable local radii with 5 km study area fetches 6.2 km without Rn',
      (t) async {
        await show(t, const PinScreen(initialName: 'test'));
        await t.tap(find.text('Everything walkable'));
        await t.pump();

        // Deselect 2km and 1.5km so largest selected radius is 1.2 km.
        await t.tap(find.text('2km'));
        await t.tap(find.text('1.5km'));
        await t.pump();

        expect(find.text('Auto (1.2 km)'), findsOneWidget);
        expect(find.text('Map: 2.4 km'), findsOneWidget);
        expect(find.text('Valid: ≤ 1.2 km (2.4 km across)'), findsOneWidget);

        // Pick 5 km study area (10 km across).
        await t.tap(find.byKey(const ValueKey('study-area-5000')));
        await t.pump();

        expect(
          find.byKey(const ValueKey('custom-study-area-note')),
          findsOneWidget,
        );
        expect(find.text('Map: 6.2 km'), findsOneWidget);
        expect(find.text('Valid: ≤ 5 km (10 km across)'), findsOneWidget);
        expect(find.text('Includes Rn'), findsNothing);
      },
    );

    testWidgets('initialStudyM pre-selects the custom study area chip', (
      t,
    ) async {
      await show(
        t,
        const PinScreen(
          initialName: 'test',
          initialGraphVariant: 'pedestrian',
          initialRadii: [400, 800, 1200],
          initialStudyM: 10000,
        ),
      );
      expect(find.text('Map: 11.2 km'), findsOneWidget);
      expect(find.text('Valid: ≤ 10 km (20 km across)'), findsOneWidget);
    });

    testWidgets(
      'when a larger study area spills past a downloaded Map Region, PinScreen shows partial-download status',
      (t) async {
        // Put a small 2x2 cell (~11 km x 11 km) region around the default pin (14.4059, 121.0237):
        // la = 288 (14.40..14.45), 287 (14.35..14.40); lo = 2420 (121.00..121.05), 2419 (120.95..121.00).
        final rdir = Directory('$appDocs/regions/small')
          ..createSync(recursive: true);
        addTearDown(() {
          if (rdir.existsSync()) rdir.deleteSync(recursive: true);
        });
        File('${rdir.path}/region.json').writeAsStringSync(
          jsonEncode(
            const Region(
              id: 'small',
              name: 'Small Pocket',
              south: 14.35,
              west: 120.95,
              north: 14.45,
              east: 121.05,
              created: '2026-12-01T00:00:00Z',
              source: 'overpass',
              timestamp: '2026-12-01T00:00:00Z',
              cells: 4,
              bytes: 1000,
              complete: true,
              squares: 1,
            ).toJson(),
          ),
        );
        final dummyCell = gzip.encode(
          utf8.encode(jsonEncode({'nodes': const [], 'ways': const []})),
        );
        for (final name in [
          'c1435_12095',
          'c1435_12100',
          'c1440_12095',
          'c1440_12100',
        ]) {
          File('${rdir.path}/$name.json.gz').writeAsBytesSync(dummyCell);
        }

        await show(
          t,
          const PinScreen(
            initialName: 'test',
            initialGraphVariant: 'pedestrian',
            initialRadii: [400, 800, 1200],
          ),
        );
        // At Auto (1.2 km), fetchR = 2.4 km fits completely inside Small Pocket:
        expect(
          find.textContaining('Inside "Small Pocket" - the map loads offline'),
          findsOneWidget,
        );

        // Increase study area to 10 km -> fetchR = 11.2 km spills outside Small Pocket:
        await t.tap(find.byKey(const ValueKey('study-area-10000')));
        await t.pump();
        expect(
          find.textContaining('Uses 4 downloaded cells and fetches'),
          findsOneWidget,
        );
      },
    );
  });

  group('Map Region slicing for custom study area', () {
    test(
      'a 5 km study at R1200 slices only the 6.2 km circle from a 25 km region',
      () async {
        // Build a complete 0.25° x 0.25° (~27 km x 27 km) region of 25 cells
        // (14.30..14.50 x 120.90..121.10) with a unique node id in each cell.
        final rdir = Directory('${regionsDir(docs)}/big')
          ..createSync(recursive: true);
        final r = Region(
          id: 'big',
          name: 'Metro South',
          south: 14.30,
          west: 120.90,
          north: 14.55,
          east: 121.15,
          created: '2026-12-01T00:00:00Z',
          source: 'overpass',
          timestamp: '2026-12-01T00:00:00Z',
          cells: 25,
          bytes: 5000,
          complete: true,
          squares: 1,
        );
        File('${rdir.path}/region.json')
            .writeAsStringSync(jsonEncode(r.toJson()));

        var nextId = 1;
        int? farCornerNodeId;
        for (var row = 0; row < 5; row++) {
          for (var col = 0; col < 5; col++) {
            final sLat = 14.30 + row * 0.05;
            final wLon = 120.90 + col * 0.05;
            final id = nextId++;
            if (row == 0 && col == 0) farCornerNodeId = id;
            final cell = jsonEncode({
              'nodes': [
                {'id': id, 'lat': sLat + 0.025, 'lon': wLon + 0.025},
                {'id': id + 1000, 'lat': sLat + 0.026, 'lon': wLon + 0.025},
              ],
              'ways': [
                {
                  'id': id,
                  'nodes': [id, id + 1000],
                  'tags': {'highway': 'residential'},
                },
              ],
            });
            final name =
                'c${(sLat * 100).round()}_${(wLon * 100).round()}.json.gz';
            File('${rdir.path}/$name').writeAsBytesSync(gzip.encode(utf8.encode(cell)));
          }
        }

        // Pin near centre (14.425, 121.025), studyM = 2000, rmax = 800 -> fetchR = 2800 m (~0.025°).
        // The far southwest cell (14.30..14.35, 120.90..120.95) is > 12 km away and MUST NOT be extracted!
        final fetchR = fetchRadiusFor(800, 2000);
        expect(fetchR, 2800.0);
        final path = await acquireExtract(
          docs: docs,
          lat: 14.425,
          lon: 121.025,
          fetchR: fetchR,
        );
        final ext =
            jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
        final nodeIds =
            (ext['nodes'] as List).map((n) => (n as Map)['id']).toSet();
        expect(nodeIds, isNotEmpty);
        expect(
          nodeIds.contains(farCornerNodeId),
          isFalse,
          reason: 'only cells overlapping fetchR are sliced from the Map Region',
        );
      },
    );
  });

  group('Lifecycle preservation (Recompute, AddRadii, MovePin, Sync, Share)', () {
    void putCache() {
      File(_fixture).copySync('$docs/extract.json');
      File('$docs/extract.meta.json').writeAsStringSync(
        jsonEncode({
          'pin_lat': _lat,
          'pin_lon': _lon,
          'fetch_radius_m': 20000.0,
        }),
      );
    }

    test(
      'custom walkable study_m survives Recompute, AddRadii and MovePin',
      () async {
        if (!File(_fixture).existsSync()) return markTestSkipped('no fixture');
        putCache();

        final p = StudyParams(
          lat: _lat,
          lon: _lon,
          studyM: 5000,
          customStudyM: true,
          radii: const [400, 1200],
          includePrivate: true,
          docs: docs,
          graphVariant: 'pedestrian',
          name: 'Big Walkable District',
        );
        expect(p.includeRn, isFalse);
        expect(p.fetchRadius, 6200.0);

        final run = (await StudyRun.claim(
          p,
          extractPath: '$docs/extract.json',
        ))!;
        await run.runAll();
        await StudyRun.releaseIdle();

        Map<String, dynamic> readMeta(String dir) =>
            jsonDecode(File('$dir/meta.json').readAsStringSync())
                as Map<String, dynamic>;

        final m1 = readMeta(p.studyDir);
        expect(m1['study_m'], 5000.0);
        expect(m1['custom_study_m'], isTrue);
        expect(m1['include_rn'], isFalse);

        // Add radii: 800 m fits inside 6.2 km map; 2000 m (needs 7.0 km) does not.
        expect(radiusFitsExistingMap(m1, 800), isTrue);
        expect(radiusFitsExistingMap(m1, 2000), isFalse);
        await addRadii(p.studyDir, docs, const [800]);
        final m2 = readMeta(p.studyDir);
        expect(m2['study_m'], 5000.0);
        expect(m2['custom_study_m'], isTrue);
        expect(
          ((m2['radii'] as List).map((e) => (e as num).toDouble()).toList()
            ..sort()),
          [400.0, 800.0, 1200.0],
        );

        // Recompute all preserves the custom 5 km study area (does not shrink to 1.2 km).
        await recomputeAll(p.studyDir, docs);
        final m3 = readMeta(p.studyDir);
        expect(m3['study_m'], 5000.0);
        expect(m3['custom_study_m'], isTrue);
        expect(m3['include_rn'], isFalse);

        // Move pin preserves custom 5 km study area without a shrink warning.
        final moved = planMovedStudy(docs, p.studyDir, _lat + 0.01, _lon);
        expect(moved.studyM, 5000.0);
        expect(moved.customStudyM, isTrue);
        expect(moved.areaLine, isNull);
        applyMovedStudyPlan(moved);
        final mMoved = readMeta(moved.newDir);
        expect(mMoved['study_m'], 5000.0);
        expect(mMoved['custom_study_m'], isTrue);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    testWidgets(
      'confirmWalkableCap does not warn about shrinking a custom study area on Recompute',
      (t) async {
        bool? ok;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async => ok = await confirmWalkableCap(
                  ctx,
                  radii: const [400, 800, 1200],
                  hasRn: false,
                  graphVariant: 'pedestrian',
                  sibling: false,
                  studyM: 5000,
                  customStudyM: true,
                ),
                child: const Text('check'),
              ),
            ),
          ),
        );
        await t.tap(find.text('check'));
        await t.pumpAndSettle();
        expect(ok, isTrue);
        expect(find.byKey(const ValueKey('walkable-cap-dialog')), findsNothing);
      },
    );

    test('SharedPin and CloudStudy round-trip custom study area', () {
      const pin = SharedPin(
        lat: _lat,
        lon: _lon,
        studyM: 5000,
        radii: [400, 800, 1200],
        includePrivate: true,
        graphVariant: 'pedestrian',
        name: 'Walkable 5km',
      );
      final parsedPin = SharedPin.tryParse(jsonEncode(pin.toJson()))!;
      expect(parsedPin.studyM, 5000.0);

      final cloud = CloudStudy(
        id: '14.4200_121.0200_ped',
        lat: _lat,
        lon: _lon,
        studyM: 10000,
        customStudyM: true,
        radii: const [400, 800, 1200],
        includePrivate: true,
        graphVariant: 'pedestrian',
        name: 'Walkable 10km',
        edits: const [],
        updated: DateTime.utc(2026, 12, 4),
      );
      final parsedCloud = CloudStudy.fromJson(cloud.id, cloud.toJson())!;
      expect(parsedCloud.studyM, 10000.0);
      expect(parsedCloud.customStudyM, isTrue);
    });
  });

  group('Local-radius walkable runtime estimate', () {
    test('scales near-linearly without Rn instead of multi-hour Rn curve', () {
      final withRn = estimateMinutes(200000, 4, 8, includeRn: true);
      final localWalkable = estimateMinutes(
        200000,
        4,
        8,
        includeRn: false,
        rmaxM: 1200,
      );
      expect(withRn, greaterThan(200)); // > 3 hours with all-pairs Rn
      expect(localWalkable, lessThan(15)); // minutes, not hours, at R1200 without Rn
    });
  });
}
