// L1.2 (build 52): the coverage file decides, before any request, whether a
// study's cells come from GitHub or Overpass. Tested against the real
// coverage of the published cells (test/fixtures/extract_coverage.json,
// 1,027 Philippine cells in 14 regions, written by ss-extracts'
// make_coverage.py), so the cases are the ones users actually hit.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/extracts.dart';

class _CountingOverrides extends HttpOverrides {
  int clients = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    return super.createHttpClient(context);
  }
}

void main() {
  final cov = ExtractCoverage.parse(
      File('test/fixtures/extract_coverage.json').readAsStringSync())!;

  tearDown(() {
    debugCoverageLoader = null;
    debugResetCoverage();
  });

  group('the coverage file', () {
    test('reads the published coverage: 14 regions, 1,027 cells', () {
      expect(cov.regions, hasLength(14));
      expect(cov.cells, hasLength(1027));
      expect(cov.cells, contains('c1455_12100')); // Makati
    });

    test('a file this build does not understand is ignored, not trusted', () {
      expect(ExtractCoverage.parse('not json'), isNull);
      expect(ExtractCoverage.parse('{"version":2,"step_deg":0.05}'), isNull);
      expect(
          ExtractCoverage.parse(
              '{"version":1,"step_deg":0.1,"regions":[{"bounds":[0,0,1,1]}],"cells":["c0_0"]}'),
          isNull);
      expect(ExtractCoverage.parse('{"version":1,"step_deg":0.05,"regions":[],"cells":[]}'),
          isNull);
    });

    test('cell names match the published files', () {
      expect(cellName(291, 2420), 'c1455_12100');
      expect(cellName(-1, -3), 'c-5_-15'); // south and west of 0
    });
  });

  group('which cells to ask for', () {
    test('Tokyo: not covered, straight to Overpass', () {
      expect(planStaticCells(cellsAround(35.68, 139.76, 3000), cov), isNull);
    });

    test('London at 10 km: not covered either', () {
      expect(planStaticCells(cellsAround(51.508, -0.128, 10000), cov), isNull);
    });

    test('Makati at 5 km: inside coverage, only cells that exist', () {
      final all = cellsAround(14.5547, 121.0244, 5000);
      final plan = planStaticCells(all, cov)!;
      expect(plan, isNotEmpty);
      expect(plan.length, lessThanOrEqualTo(all.length));
      for (final c in plan) {
        expect(cov.cells, contains(cellName(c.la, c.lo)));
      }
      // every cell that exists is still asked for: same data as before
      final existing =
          all.where((c) => cov.cells.contains(cellName(c.la, c.lo))).toList();
      expect(plan, existing);
    });

    test('a study straddling a coverage edge goes to Overpass whole', () {
      // Baguio's box is 16.30-16.50 N; a 5 km study at its northern edge
      // reaches past it, where no cell was built
      expect(planStaticCells(cellsAround(16.48, 120.60, 5000), cov), isNull);
      // the same pin with a small radius stays inside, and is served
      expect(planStaticCells(cellsAround(16.41, 120.60, 1000), cov), isNotNull);
    });

    test('no coverage file: every cell is probed, as before build 52', () {
      final all = cellsAround(35.68, 139.76, 3000);
      expect(planStaticCells(all, null), all);
    });
  });

  group('fetching', () {
    test('a pin outside coverage makes no GitHub request at all', () async {
      debugCoverageLoader = () async => cov;
      final o = _CountingOverrides();
      final r = await HttpOverrides.runZoned(
        () => fetchStaticExtract(lat: 35.68, lon: 139.76, radiusM: 3000),
        createHttpClient: o.createHttpClient,
      );
      expect(r, isNull);
      expect(o.clients, 0);
    });

    test('a cell the coverage does not list is not asked for', () async {
      debugCoverageLoader = () async => cov;
      final o = _CountingOverrides();
      // a Tokyo cell
      final r = await HttpOverrides.runZoned(
        () => fetchStaticCell(713, 2795),
        createHttpClient: o.createHttpClient,
      );
      expect(r, isNull);
      expect(o.clients, 0);
    });
  });
}
