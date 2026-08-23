// On iPad the share sheet is a popover and UIActivityViewController refuses to
// present without a source rectangle. Every share in this app was missing one,
// so the atlas and the export bundle were built correctly and then discarded at
// the final step. This guards against a future share arriving unanchored.

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every shareXFiles call passes sharePositionOrigin', () {
    final offenders = <String>[];
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      var i = 0;
      while ((i = src.indexOf('shareXFiles', i)) != -1) {
        // the call runs to its closing ");" — good enough for a source guard
        final end = src.indexOf(');', i);
        final call = end == -1 ? src.substring(i) : src.substring(i, end);
        if (!call.contains('sharePositionOrigin')) {
          final line = '\n'.allMatches(src.substring(0, i)).length + 1;
          offenders.add('${f.path}:$line');
        }
        i += 'shareXFiles'.length;
      }
    }
    expect(offenders, isEmpty,
        reason: 'these shares will throw on iPad:\n  ${offenders.join('\n  ')}');
  });
}
