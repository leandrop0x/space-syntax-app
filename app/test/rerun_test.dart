// rerun.dart's pure helpers. radiusFitsMap in particular: found missing from
// the results screen's own candidate filter during the build-3 click-through
// (R10000 was offered for a 5 km study whose map cannot cover it) — the
// check existed in rerun.dart's addRadii but the UI never called it, so a
// candidate that would always be refused was shown as if it were free. This
// pins the check itself so a screen wiring it can be trusted to filter
// correctly.
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/rerun.dart';

void main() {
  group('radiusFitsMap', () {
    test('a radius no bigger than the study already has always fits', () {
      expect(radiusFitsMap(5000, [1200, 5000], 400), isTrue);
      expect(radiusFitsMap(5000, [1200, 5000], 5000), isTrue);
    });

    test('a radius needing a bigger fetch than the study already has does not fit', () {
      // fetchRadiusFor(5000, 5000) = max(10000, 10000) = 10000
      // fetchRadiusFor(10000, 5000) = max(20000, 15000) = 20000 > 10000
      expect(radiusFitsMap(5000, [1200, 5000], 10000), isFalse);
    });

    test('an empty study (nothing fetched yet) fits anything', () {
      expect(radiusFitsMap(2000, [], 10000), isTrue);
    });

    test('exactly at the boundary fits (rounding slack)', () {
      // fetchRadiusFor(1200, 2000) = max(2400, 3200) = 3200
      // fetchRadiusFor(1200, 2000) again for the same radius: exactly equal
      expect(radiusFitsMap(2000, [1200], 1200), isTrue);
    });
  });

  group('radiusLabelOf', () {
    test('matches the engine\'s radius_label convention', () {
      expect(radiusLabelOf(400.0), '400');
      expect(radiusLabelOf(10000.0), '10000');
      expect(radiusLabelOf(double.infinity), 'n');
    });
  });
}
