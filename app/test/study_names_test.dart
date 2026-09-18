// P11: studies and regions are named from the map itself, never from a
// geocoder — and the suggestion must pick the roads an urbanist would.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/regions.dart';
import 'package:foreground/study_names.dart';

NamedLine line(String name, String hw, List<double> xy) =>
    (name: name, highway: hw, xy: Float64List.fromList(xy));

void main() {
  test('major roads near the pin win, by class and then by presence', () {
    final lines = [
      // a residential street right at the pin: a fallback, never first
      line('Acacia Lane', 'residential', [-50, 0, 50, 0]),
      // two primary roads crossing near the pin
      line('Ayala Avenue', 'primary', [-400, 100, 400, 100]),
      line('Ayala Avenue', 'primary', [400, 100, 900, 100]),
      line('Paseo de Roxas', 'primary', [100, -500, 100, 500]),
      // a trunk road out of range
      line('EDSA', 'trunk', [2000, -2000, 2000, 2000]),
      // a secondary road in range: outranked by the primaries
      line('Makati Avenue', 'secondary', [-300, -300, 300, 300]),
    ];
    expect(suggestStudyName(lines), 'Ayala Avenue · Paseo de Roxas');
  });

  test('a road that only passes near, with no vertex inside, still counts', () {
    // a long straight trunk whose vertices are 5 km apart but which passes
    // 300 m from the pin
    final lines = [line('South Luzon Expressway', 'trunk', [-5000, 300, 5000, 300])];
    expect(suggestStudyName(lines), 'South Luzon Expressway');
  });

  test('a quiet suburb is named after its own streets', () {
    final lines = [
      line('Acacia Lane', 'residential', [-50, 0, 50, 0]),
      line('Narra Street', 'residential', [0, -80, 0, 80]),
      line('Narra Street', 'residential', [0, 80, 0, 160]),
      line('Service road', 'service', [0, 0, 10, 10]),
    ];
    expect(suggestStudyName(lines), 'Narra Street · Acacia Lane');
  });

  test('nothing named nearby gives no suggestion', () {
    expect(suggestStudyName([line('', 'primary', [0, 0, 10, 0])]), isNull);
    expect(suggestStudyName([line('Far Road', 'primary', [5000, 0, 6000, 0])]), isNull);
  });

  test('region prefix and roads compose, either may be missing', () {
    expect(composeStudyName('London', 'Oxford Street · Regent Street'),
        'London — Oxford Street · Regent Street');
    expect(composeStudyName(null, 'Ayala Avenue'), 'Ayala Avenue');
    expect(composeStudyName('London', null), 'London');
    expect(composeStudyName(' ', ''), isNull);
  });

  test('a region is named after its most frequent main road', () {
    Map<String, dynamic> w(String name, String hw) => {
          'tags': {'name': name, 'highway': hw}
        };
    expect(
        suggestRegionName([
          w('Oxford Street', 'primary'),
          w('Oxford Street', 'primary'),
          w('Euston Road', 'trunk'),
          w('Quiet Mews', 'residential'),
        ]),
        'Oxford Street area');
    // no trunk or primary: fall back to secondary
    expect(suggestRegionName([w('High Street', 'secondary')]), 'High Street area');
    expect(suggestRegionName([w('Quiet Mews', 'residential')]), isNull);
  });

  test('names are read from a downloaded region cell around the pin', () {
    final tmp = Directory.systemTemp.createTempSync('names_cells');
    try {
      final cell = File('${tmp.path}/c1455_12100.json.gz');
      cell.writeAsBytesSync(gzip.encode(utf8.encode(jsonEncode({
        'nodes': [
          {'id': 1, 'lat': 14.5540, 'lon': 121.0200},
          {'id': 2, 'lat': 14.5540, 'lon': 121.0300},
          {'id': 3, 'lat': 14.5500, 'lon': 121.0240},
          {'id': 4, 'lat': 14.5600, 'lon': 121.0240},
        ],
        'ways': [
          {'id': 10, 'nodes': [1, 2], 'tags': {'highway': 'primary', 'name': 'Ayala Avenue'}},
          {'id': 11, 'nodes': [3, 4], 'tags': {'highway': 'secondary', 'name': 'Makati Avenue'}},
          {'id': 12, 'nodes': [3, 2], 'tags': {'highway': 'footway', 'name': 'Walk'}},
        ],
      }))));
      final lines = namedLinesFromCells([cell.path], 14.5547, 121.0244);
      expect(lines.map((l) => l.name).toSet(), {'Ayala Avenue', 'Makati Avenue'});
      expect(suggestStudyName(lines), 'Ayala Avenue · Makati Avenue');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('a region keeps its folder when renamed, and a nameless one gets a place id', () {
    expect(regionIdFor('Metro Manila', 14.5, 121.0), 'metro_manila');
    expect(regionIdFor('', 51.5, -0.12), 'r_51.50_-0.12');
    final tmp = Directory.systemTemp.createTempSync('rename_region');
    try {
      final d = Directory('${tmp.path}/regions/london')..createSync(recursive: true);
      File('${d.path}/region.json').writeAsStringSync(jsonEncode(const Region(
        id: 'london', name: 'london', south: 51.4, west: -0.3, north: 51.6, east: 0.1,
        created: '2026-09-18T12:00:00', source: 'overpass', timestamp: 'x',
        cells: 1, bytes: 1,
      ).toJson()));
      renameRegion(tmp.path, 'london', 'Central London');
      final r = listRegions(tmp.path).single;
      expect(r.name, 'Central London');
      expect(r.id, 'london');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
