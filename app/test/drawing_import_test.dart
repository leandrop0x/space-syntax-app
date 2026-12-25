import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/drawing_import.dart';

void main() {
  test('parses GeoJSON LineString & MultiLineString into WGS84 draw_street edits', () {
    const gj = '''
    {
      "type": "FeatureCollection",
      "features": [
        {
          "type": "Feature",
          "properties": {"layer": "ROADS", "name": "Spine Ave"},
          "geometry": {
            "type": "LineString",
            "coordinates": [[121.0500, 14.5500], [121.0520, 14.5500]]
          }
        },
        {
          "type": "Feature",
          "properties": {"layer": "PATHS"},
          "geometry": {
            "type": "MultiLineString",
            "coordinates": [
              [[121.0510, 14.5490], [121.0510, 14.5510]]
            ]
          }
        }
      ]
    }
    ''';
    final doc = parseDrawingFile('plan.geojson', gj);
    expect(doc.format, 'geojson');
    expect(doc.detectedCrs, ImportedCrs.wgs84);
    expect(doc.layerCounts, {'ROADS': 1, 'PATHS': 1});

    final edits = drawingToEdits(
      doc,
      selectedLayers: {'ROADS', 'PATHS'},
      anchorLat: 14.55,
      anchorLon: 121.05,
      clearSiteBounds: true,
    );
    // 1 clear_polygon + 2 draw_street
    expect(edits.length, 3);
    expect(edits.first.kind, 'clear_polygon');
    expect(edits[1].kind, 'draw_street');
    expect(edits[1].name, 'Spine Ave');
    expect(edits[1].points.first[0], closeTo(14.55, 1e-6));
    expect(edits[1].points.first[1], closeTo(121.05, 1e-6));
  });

  test('parses ASCII DXF LINE & closed LWPOLYLINE and applies 2-point similarity transform', () {
    const dxf = '0\nSECTION\n2\nENTITIES\n'
        '0\nLINE\n8\nSTREETS\n10\n0\n20\n0\n11\n100\n21\n0\n'
        '0\nLWPOLYLINE\n8\nPLAZA\n70\n1\n10\n0\n20\n0\n10\n20\n20\n0\n10\n20\n20\n20\n'
        '0\nENDSEC\n0\nEOF\n';
    final doc = parseDrawingFile('masterplan.dxf', dxf);
    expect(doc.format, 'dxf');
    expect(doc.detectedCrs, ImportedCrs.localCad);
    expect(doc.layerCounts, {'STREETS': 1, 'PLAZA': 1});
    expect(doc.paths[1].points.length, 4); // closed repeats start

    final sim = SimilarityTransform2D.fromTwoPoints(
      const Offset(0, 0),
      const Offset(100, 0),
      const Offset(10, 20),
      const Offset(10, 220), // 2x scale + 90 deg CCW
    );
    expect((sim.apply(const Offset(0, 0)) - const Offset(10, 20)).distance, lessThan(1e-9));
    expect((sim.apply(const Offset(100, 0)) - const Offset(10, 220)).distance, lessThan(1e-9));

    final edits = drawingToEdits(
      doc,
      selectedLayers: {'STREETS'},
      anchorLat: 14.55,
      anchorLon: 121.05,
      unitToMeters: 1.0,
      snapM: 10.0,
    );
    expect(edits.length, 1);
    expect(edits.single.kind, 'draw_street');
    expect(edits.single.snapM, 10.0);
  });
}
