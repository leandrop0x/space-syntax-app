// Round 43, step 1 (items 5 and 6): the words a person reads are their own
// platform's, and a study under a kilometre does not read "0 km".
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/device_budget.dart';
import 'package:foreground/location.dart';
import 'package:foreground/study_store.dart';

void main() {
  test('the crash-risk note names the right system', () {
    String w(bool mac, bool ios, bool android) =>
        memoryStopWords(isMacOS: mac, isIOS: ios, isAndroid: android);
    expect(w(false, true, false), 'iOS will probably stop the run');
    expect(w(false, false, true), 'Android will probably stop the run');
    expect(w(true, false, false), contains('memory pressure'));
    expect(
      memoryStopWords(
          isMacOS: false, isIOS: false, isAndroid: false, isLinux: true),
      contains('memory pressure'),
    );
    expect(w(false, false, false), isNot(contains('iOS')));
    expect(w(false, false, true), isNot(contains('iOS')));
  });

  test('the location path is the device\'s own', () {
    String p(bool android, bool mac) =>
        locationSettingsPath(isAndroid: android, isMacOS: mac);
    expect(p(false, false), 'Settings > SpaceSyntaxApp > Location.',
        reason: 'the iPhone words are unchanged');
    expect(p(true, false), contains('Permissions'));
    expect(p(true, false), isNot(equals(p(false, false))));
    expect(p(false, true), contains('Privacy & Security'));
    expect(
      locationSettingsPath(isAndroid: false, isMacOS: false, isLinux: true),
      contains('Location Services'),
    );
  });

  test('a study under 1 km reads in metres, not "0 km"', () {
    expect(areaWords(500), '500 m');
    expect(areaWords(800), '800 m');
    expect(areaWords(1000), '1 km');
    expect(areaWords(1200), '1.2 km');
    expect(areaWords(2000), '2 km');
  });
}
