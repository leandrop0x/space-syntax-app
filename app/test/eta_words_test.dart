// M1: the live in-run ETA (StudyRun.liveEtaMinutes, computed from the pace
// of chunks actually completed) needs the same honest, low-precision wording
// the rest of the app uses for "saved Xm ago" — not a false-precision number
// like "47.3 minutes" that implies a measurement tighter than it is.
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/pipeline.dart';

void main() {
  test('eta words: under a minute', () {
    expect(StudyRun.etaWords(0.5), 'under a minute');
  });

  test('eta words: minutes, rounded, no false precision', () {
    expect(StudyRun.etaWords(1.0), '~1 min');
    expect(StudyRun.etaWords(47.3), '~47 min');
    expect(StudyRun.etaWords(89.6), '~90 min');
  });

  test('eta words: hours once past 90 minutes', () {
    expect(StudyRun.etaWords(91.0), '~1.5 h');
    expect(StudyRun.etaWords(150.0), '~2.5 h');
    expect(StudyRun.etaWords(12 * 60.0), '~12 h');
  });
}
