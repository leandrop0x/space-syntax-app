import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/qgis_export.dart';
import 'package:foreground/screens/results_screen.dart';
import 'package:foreground/user_profile.dart';

void _mockChannels() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/window'),
    (_) async => null,
  );
  m.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/cloud'),
    (_) async => false,
  );
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/device'),
    (_) async => null,
  );
  m.setMockMethodCallHandler(
    const MethodChannel('dev.leandrop0x.foreground/apple_search'),
    (_) async => false,
  );
  m.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

StudyResults _sampleOrchardResults() {
  final payload = jsonEncode({
    'variant': 'pedestrian',
    'radii': ['400', '800'],
    'counts': {'in_study': 2},
    'cleaning': {'components_kept': 1},
    'gates': [
      {'lat': 1.3010, 'lon': 103.8390, 'applied': true},
      {'lat': 1.3020, 'lon': 103.8400, 'applied': false},
    ],
    'segments': [
      {
        'coords': [
          [103.8380, 1.3000],
          [103.8400, 1.3010],
        ],
        'props': {
          'segment_id': 's1',
          'name': 'Orchard "Central" & Plaza, Rd <West>',
          'highway': 'footway',
          'length_m': 245.5,
          'in_study_area': true,
          'NACH_R400': 1.15,
          'NAIN_R400': 1.30,
          'CH_R400': 88.0,
          'TD_R400': 10.0,
          'NC_R400': 25.0,
          'NACH_R800': 1.22,
          'NAIN_R800': 1.38,
          'CH_R800': 180.0,
          'TD_R800': 18.0,
          'NC_R800': 48.0,
        },
      },
      {
        'coords': [
          [103.8395, 1.2995],
          [103.8410, 1.3015],
        ],
        'props': {
          'segment_id': 's2',
          'name': 'Somerset Link',
          'highway': 'pedestrian',
          'length_m': 180.0,
          'in_study_area': true,
          'NACH_R400': 0.85,
          'NAIN_R400': 0.98,
          'CH_R400': 32.0,
          'TD_R400': 14.0,
          'NC_R400': 18.0,
          'NACH_R800': 0.94,
          'NAIN_R800': 1.07,
          'CH_R800': 74.0,
          'TD_R800': 24.0,
          'NC_R800': 32.0,
        },
      },
      {
        'coords': [
          [103.8450, 1.3050],
          [103.8470, 1.3060],
        ],
        'props': {
          'segment_id': 's_buf',
          'name': 'Buffer Street',
          'highway': 'residential',
          'length_m': 310.0,
          'in_study_area': false,
          'NACH_R400': 0.50,
          'NAIN_R400': 0.60,
          'CH_R400': 10.0,
          'TD_R400': 20.0,
          'NC_R400': 10.0,
          'NACH_R800': 0.55,
          'NAIN_R800': 0.65,
          'CH_R800': 15.0,
          'TD_R800': 30.0,
          'NC_R800': 14.0,
        },
      },
    ],
  });
  return StudyResults.parse(payload, 1.3007, 103.8396);
}

void main() {
  group('UTM helper', () {
    test('picks accurate EPSG and projection for northern & southern cities', () {
      // Manila -> UTM 51N (EPSG:32651)
      final manila = utmInfoFor(14.556, 121.022);
      expect(manila.zone, 51);
      expect(manila.north, isTrue);
      expect(manila.epsg, 32651);
      final (me, mn) = projectToUtm(14.556, 121.022, manila.zone, manila.north);
      expect(me, inInclusiveRange(280000, 300000));
      expect(mn, inInclusiveRange(1600000, 1620000));

      // Singapore -> UTM 48N (EPSG:32648)
      final sg = utmInfoFor(1.3007, 103.8396);
      expect(sg.zone, 48);
      expect(sg.north, isTrue);
      expect(sg.epsg, 32648);
      final (se, sn) = projectToUtm(1.3007, 103.8396, sg.zone, sg.north);
      expect(se, inInclusiveRange(365000, 375000));
      expect(sn, inInclusiveRange(140000, 148000));

      // Sydney -> UTM 56S (EPSG:32756)
      final syd = utmInfoFor(-33.8688, 151.2093);
      expect(syd.zone, 56);
      expect(syd.north, isFalse);
      expect(syd.epsg, 32756);
      final (sye, syn) = projectToUtm(-33.8688, 151.2093, syd.zone, syd.north);
      expect(sye, inInclusiveRange(330000, 340000));
      expect(syn, inInclusiveRange(6245000, 6255000));
    });
  });

  group('exportQgisPackage', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('qgis_export_test_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('produces complete self-contained QGIS 3.x package zip', () async {
      final studyDir = Directory('${tmp.path}/study')..createSync();
      File('${studyDir.path}/meta.json')
          .writeAsStringSync(jsonEncode({'name': 'Orchard Central', 'engine_build': 55}));
      File('${studyDir.path}/edits.json')
          .writeAsStringSync(jsonEncode({'gates': []}));

      final res = _sampleOrchardResults();
      final outZip = '${tmp.path}/exports/Orchard_Central_qgis.zip';
      final written = await exportQgisPackage(
        results: res,
        outZipPath: outZip,
        studyName: 'Orchard & Central <SG>',
        studyDir: studyDir.path,
        studyM: 1200,
        isRegion: false,
        splitCurvedRoads: false,
        activeMeasure: 'NAIN',
        activeRadius: '800',
        analystName: 'Leandro Poco',
        exportedAt: DateTime(2026, 12, 21, 22, 15),
      );

      expect(written, outZip);
      expect(File(outZip).existsSync(), isTrue);

      final archive = ZipDecoder().decodeBytes(File(outZip).readAsBytesSync());
      final byName = <String, ArchiveFile>{
        for (final f in archive)
          if (f.isFile) f.name: f,
      };
      String readText(String suffix) {
        final match = byName.entries.firstWhere(
          (e) => e.key.endsWith(suffix),
          orElse: () => throw StateError('Missing archive entry ending in $suffix. Found: ${byName.keys.toList()}'),
        );
        return utf8.decode(match.value.content as List<int>);
      }

      // Required files present
      final qgsEntry = byName.keys.firstWhere((k) => k.endsWith('.qgs'));
      expect(qgsEntry, contains('_qgis/'));
      expect(byName.keys.any((k) => k.endsWith('/data/segments.geojson')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/data/study_pin.geojson')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/data/study_boundary.geojson')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/data/gates.geojson')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/tables/segments.csv')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/tables/summary_stats.csv')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/styles/NACH_R400.qml')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/styles/NAIN_R400.qml')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/styles/NACH_R800.qml')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/styles/NAIN_R800.qml')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/audit/meta.json')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/audit/edits.json')), isTrue);
      expect(byName.keys.any((k) => k.endsWith('/README_QGIS.txt')), isTrue);

      // 1. Validate GeoJSON content and NAIN_tk / NAIN_mt derivation
      final geo = jsonDecode(readText('/data/segments.geojson')) as Map<String, dynamic>;
      expect(geo['type'], 'FeatureCollection');
      final features = geo['features'] as List;
      expect(features.length, 3);
      final p0 = (features[0] as Map<String, dynamic>)['properties'] as Map<String, dynamic>;
      expect(p0['segment_id'], 's1');
      expect(p0['in_study_area'], isTrue);
      expect(p0['in_study'], 1);
      expect(p0['graph_variant'], 'pedestrian');
      expect(p0['NACH_R400'], closeTo(1.15, 1e-6));
      expect(p0['NAIN_tk_R400'], closeTo(math.pow(25.0, 1.2) / 12.0, 1e-5));
      expect(p0['NAIN_mt_R400'], closeTo(math.pow(25.0, 1.2) / 10.0, 1e-5));
      final pBuf = (features[2] as Map<String, dynamic>)['properties'] as Map<String, dynamic>;
      expect(pBuf['in_study_area'], isFalse);
      expect(pBuf['in_study'], 0);

      // Boundary LineString is closed
      final boundary = jsonDecode(readText('/data/study_boundary.geojson')) as Map<String, dynamic>;
      final boundaryGeom = ((boundary['features'] as List).first as Map)['geometry'] as Map;
      expect(boundaryGeom['type'], 'LineString');
      final ring = boundaryGeom['coordinates'] as List;
      expect(ring.length, greaterThanOrEqualTo(65));
      expect(ring.first, ring.last);

      // Gates exported
      final gatesJson = jsonDecode(readText('/data/gates.geojson')) as Map<String, dynamic>;
      expect((gatesJson['features'] as List).length, 2);

      // 2. Validate CSV with proper quoting and WKT
      final csv = readText('/tables/segments.csv').trim().split('\n');
      expect(csv.length, 4); // header + 3 segments
      expect(csv.first, contains('NAIN_tk_R400'));
      expect(csv.first, contains('NAIN_mt_R800'));
      expect(csv.first, endsWith(',wkt'));
      expect(csv[1], contains('"Orchard ""Central"" & Plaza, Rd <West>"'));
      expect(csv[1], contains('LINESTRING ('));

      // 3. Validate summary_stats.csv excludes buffer segment (n = 2)
      final stats = readText('/tables/summary_stats.csv').trim().split('\n');
      expect(stats.first, 'measure,radius,in_study_count,valid_count,min,p10,p25,median,mean,p75,p90,max,sd');
      final nach400Line = stats.firstWhere((l) => l.startsWith('NACH,R400,'));
      expect(nach400Line, startsWith('NACH,R400,2,2,0.850000,'));

      // 4. Validate .qgs structure, CRS, escaping, relative paths & active layer
      final qgs = utf8.decode(byName[qgsEntry]!.content as List<int>);
      expect(qgs, contains('<!DOCTYPE qgis PUBLIC'));
      expect(qgs, contains('<authid>EPSG:32648</authid>'));
      expect(qgs, contains('./data/segments.geojson'));
      expect(qgs, contains('<subsetString>in_study = 1</subsetString>'));
      expect(qgs, contains('Orchard &amp; Central &lt;SG&gt;'));
      expect(qgs, contains('Esri World Imagery'));
      expect(qgs, contains('OpenStreetMap'));
      expect(qgs, contains('name="NAIN R800 (in-study)" checked="Qt::Checked"'));
      expect(qgs, contains('name="NACH R400 (in-study)" checked="Qt::Unchecked"'));

      // 5. Validate standalone .qml style
      final qml = readText('/styles/NAIN_R800.qml');
      expect(qml, contains('<qgis version="3.34.0-Prizren" styleCategories="Symbology">'));
      expect(qml, contains('attr="NAIN_R800"'));
      expect(qml, contains('type="graduatedSymbol"'));
      expect(qml, contains('224,27,36,255'));

      // 6. Validate README credits and metadata
      final readme = readText('/README_QGIS.txt');
      expect(readme, contains('Analyst:        Leandro Poco'));
      expect(readme, contains('EPSG:32648'));
      expect(readme, contains('NAIN_tk_R*'));
      expect(readme, contains('NAIN_mt_R*'));

      // 7. Strict XML well-formedness check on .qgs and every .qml via python3
      //    when available (macOS & Linux CI).
      if (!Platform.isWindows) {
        final check = Process.runSync('python3', [
          '-c',
          'import sys, zipfile, xml.etree.ElementTree as ET\n'
              'with zipfile.ZipFile(sys.argv[1]) as z:\n'
              '    xml_names = [n for n in z.namelist() if n.endswith((".qgs", ".qml"))]\n'
              '    assert len(xml_names) >= 5, xml_names\n'
              '    for n in xml_names:\n'
              '        ET.fromstring(z.read(n))\n'
              'print(f"XML OK: {len(xml_names)} files")\n',
          outZip,
        ]);
        expect(
          check.exitCode,
          0,
          reason: 'XML parse failed: ${check.stdout}\n${check.stderr}',
        );
      }
    });
  });

  group('ResultsScreen Export menu', () {
    late Directory root;

    setUpAll(() {
      root = Directory.systemTemp.createTempSync('qgis_export_widget_');
      containerRoot = root.path;
      Directory(appDocs).createSync(recursive: true);
      File('$appDocs/onboarded').writeAsStringSync('1');
      UserProfile.save(
        appDocs,
        UserProfile(
          firstName: 'Leandro',
          lastName: 'Poco',
          updated: DateTime.utc(2026, 12, 21),
        ),
      );
    });

    tearDownAll(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    testWidgets('shows QGIS package (zip) option without overflow on compact phone',
        (tester) async {
      _mockChannels();
      final errors = <FlutterErrorDetails>[];
      final oldOnError = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);
      addTearDown(() => FlutterError.onError = oldOnError);

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: ResultsScreen(
            results: _sampleOrchardResults(),
            place: '1.3007, 103.8396',
            studyM: 1200,
            studyName: 'Orchard Central',
            canRoute: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('export-qgis-package')), findsOneWidget);
      expect(find.text('QGIS package (zip)'), findsOneWidget);
      expect(
        errors.where((e) => e.exceptionAsString().contains('overflowed')),
        isEmpty,
      );
    });
  });
}
