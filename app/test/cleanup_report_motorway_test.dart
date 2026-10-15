// Round 43, step 1 (item 3): the cleanup report names what the motorway
// switch left out — and says nothing at all when it was off.
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/screens/results_screen.dart';

void main() {
  test('switch off: no rows, so the report reads exactly as before', () {
    expect(motorwayLeftOutRows({'roundabouts_collapsed': 3}), isEmpty);
    expect(motorwayLeftOutRows({'motorways_excluded_len_m': 0}), isEmpty);
  });

  test('switch on: the km, then the largest roads by name', () {
    final rows = motorwayLeftOutRows({
      'motorways_excluded_len_m': 444200.0,
      'motorways_excluded_top': [
        {'name': 'Skyway', 'len_m': 71000.0},
        {'name': 'A 86', 'len_m': 1234.0},
      ],
      'motorways_excluded_unnamed_len_m': 5600.0,
    });
    expect(rows.length, 4);
    expect(rows[0], ('Motorways, expressways, tollways left out', '444.2 km'));
    expect(rows[1].$1.trim(), 'Skyway');
    expect(rows[1].$2, '71.0 km');
    expect(rows[2], ('   A 86', '1.2 km'));
    expect(rows[3], ('   ways with no name or ref', '5.6 km'));
  });
}
