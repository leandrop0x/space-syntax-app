// Step 3, items 1 and 2: a shared pin and a study-transfer bundle carry
// graph_variant, and importing one never lands a walkable bundle in (or
// overwrites) the vehicular study's own folder at the same pin, or the
// reverse — the bug transfer.dart's importFile had before this step, since
// it derived the destination id from lat/lon alone.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/transfer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('walkable_transfer_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('SharedPin', () {
    test('round-trips graph_variant and exclude_shadow_footways', () {
      const pin = SharedPin(
          lat: 14.5547,
          lon: 121.0244,
          radii: [400.0, 800.0],
          includePrivate: true,
          graphVariant: 'pedestrian',
          excludeShadowFootways: false,
          name: 'Makati CBD');
      final json = pin.toJson();
      expect(json['version'], 2);
      expect(json['graph_variant'], 'pedestrian');
      expect(json['exclude_shadow_footways'], false);

      final back = SharedPin.tryParse(jsonEncode(json))!;
      expect(back.graphVariant, 'pedestrian');
      expect(back.excludeShadowFootways, isFalse);
      expect(back.lat, 14.5547);
    });

    test('a vehicular pin (or one from before this field existed) defaults safely', () {
      final json = {
        'kind': 'space-syntax-pin',
        'version': 1,
        'lat': 14.5547,
        'lon': 121.0244,
        'radii': [400.0],
        'include_private': false,
      };
      final back = SharedPin.tryParse(jsonEncode(json))!;
      expect(back.graphVariant, 'vehicular');
      expect(back.excludeShadowFootways, isTrue);
    });
  });

  group('study transfer', () {
    Future<String> makeBundle(String docs, String id, String variant, String marker) async {
      final dir = Directory('$docs/studies/$id')..createSync(recursive: true);
      File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
        'lat': 14.5547,
        'lon': 121.0244,
        'radii': [400.0],
        'graph_variant': variant,
        'name': marker,
      }));
      File('${dir.path}/engine_out.json')
          .writeAsStringSync(jsonEncode({'marker': marker}));
      final zipPath = '$docs/out_$id.zip';
      await writeStudyTransfer(docs: docs, studyId: id, outPath: zipPath);
      return zipPath;
    }

    test('importing both variants at the same pin creates two studies, neither overwritten', () async {
      final srcDocs = '${tmp.path}/src';
      final dstDocs = '${tmp.path}/dst';
      Directory(srcDocs).createSync(recursive: true);
      Directory(dstDocs).createSync(recursive: true);

      final vehZip = await makeBundle(
          srcDocs, '14.5547_121.0244', 'vehicular', 'vehicular-data');
      final pedZip = await makeBundle(
          srcDocs, '14.5547_121.0244_ped', 'pedestrian', 'pedestrian-data');

      final vehRes = await importFile(dstDocs, vehZip);
      expect(vehRes.kind, ImportKind.study);
      expect(vehRes.studyId, '14.5547_121.0244');

      final pedRes = await importFile(dstDocs, pedZip);
      expect(pedRes.kind, ImportKind.study);
      expect(pedRes.studyId, '14.5547_121.0244_ped');

      final vehOut = jsonDecode(
              File('$dstDocs/studies/14.5547_121.0244/engine_out.json').readAsStringSync())
          as Map<String, dynamic>;
      final pedOut = jsonDecode(
              File('$dstDocs/studies/14.5547_121.0244_ped/engine_out.json').readAsStringSync())
          as Map<String, dynamic>;
      expect(vehOut['marker'], 'vehicular-data');
      expect(pedOut['marker'], 'pedestrian-data');
    });
  });
}
