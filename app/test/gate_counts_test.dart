import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/gate_counts.dart';
import 'package:foreground/models.dart';

void main() {
  test('Pearson r, R² and Spearman ρ match exact analytical values', () {
    final p = pearsonStats([1, 2, 3, 4, 5], [2, 4, 6, 8, 10]);
    expect(p.r, closeTo(1.0, 1e-9));
    expect(p.slope, closeTo(2.0, 1e-9));
    expect(p.intercept, closeTo(0.0, 1e-9));

    // Monotonic non-linear -> Spearman ρ == 1.0 exactly
    final rho = spearmanRho([1, 2, 3, 4, 5], [1, 8, 27, 64, 125]);
    expect(rho, closeTo(1.0, 1e-9));

    // Tie handling with midranks
    final rhoTies = spearmanRho([1, 2, 2, 4], [10, 20, 20, 40]);
    expect(rhoTies, closeTo(1.0, 1e-9));
  });

  test('Gate counts persist, normalize to hourly rates, correlate, and export CSV/GeoJSON', () {
    final tmp = Directory.systemTemp.createTempSync('sg_gates_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final cols = {'NACH_R400': 0, 'NAIN_R400': 1};
    final store = Float64List.fromList([0.8, 0.9, 1.0, 1.0, 1.2, 1.1, 1.4, 1.3]);
    final segs = [
      for (var i = 0; i < 4; i++)
        SegmentResult(
          's$i',
          'Street $i',
          'residential',
          100,
          true,
          [Offset(i * 50.0, 0), Offset(i * 50.0 + 40, 0)],
          SegValues(store, cols, i * 2),
        ),
    ];
    final res = StudyResults(
      segs,
      const ['400'],
      const {},
      4,
      const Rect.fromLTRB(0, -10, 200, 10),
      const [],
      14.55,
      121.05,
      0,
      0,
    );

    final gates = [
      const GateCount(
        id: 'g1', label: 'G1', segmentId: 's0', segmentName: 'Street 0',
        lat: 14.55, lon: 121.05, startedUtc: '2026-12-25T08:00:00Z',
        durationSec: 300, ped: 10, bike: 1, veh: 2, tag: 'AM Peak',
      ),
      const GateCount(
        id: 'g2', label: 'G2', segmentId: 's1', segmentName: 'Street 1',
        lat: 14.55, lon: 121.051, startedUtc: '2026-12-25T08:10:00Z',
        durationSec: 300, ped: 30, bike: 2, veh: 5, tag: 'AM Peak',
      ),
      const GateCount(
        id: 'g3', label: 'G3', segmentId: 's2', segmentName: 'Street 2',
        lat: 14.55, lon: 121.052, startedUtc: '2026-12-25T08:20:00Z',
        durationSec: 300, ped: 90, bike: 4, veh: 8, tag: 'AM Peak',
      ),
      const GateCount(
        id: 'g4', label: 'G4', segmentId: 's3', segmentName: 'Street 3',
        lat: 14.55, lon: 121.053, startedUtc: '2026-12-25T08:30:00Z',
        durationSec: 300, ped: 270, bike: 6, veh: 15, tag: 'AM Peak',
      ),
    ];

    saveGateCounts(tmp.path, gates);
    final loaded = loadGateCounts(tmp.path);
    expect(loaded.length, 4);
    expect(loaded[0].ratePerHour(mode: 'ped'), closeTo(120.0, 1e-6));

    final val = correlateGates(res, loaded, 'NACH_R400', mode: 'ped');
    expect(val.valid, isTrue);
    expect(val.n, 4);
    expect(val.rSquared, greaterThan(0.99));
    expect(val.spearmanRho, closeTo(1.0, 1e-9));

    final ranked = rankAllRadiiValidation(res, loaded, mode: 'ped');
    expect(ranked.length, 2);
    expect(gateCountsToCsv(res, loaded), contains('NACH_R400'));
    expect(gateCountsToGeoJson(res, loaded), contains('streetgraph_field_gates'));
  });
}
