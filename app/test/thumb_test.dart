// The thumbnail is the first thing seen in the library, and it has been wrong
// once already (strokes drawn 3-12 px wide on a 160 px card). This renders one
// to a PNG so the result can actually be looked at.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/thumbnail.dart';

void main() {
  final dir = Platform.environment['ATLAS_DIR'] ?? '/tmp/ssatlas/big';

  test('thumbnail sketch builds and renders', () async {
    if (!File('$dir/engine_out.json').existsSync()) {
      markTestSkipped('no fixture in $dir — run tools/make-atlas-fixture.sh');
      return;
    }
    writeThumbnail(dir, File('$dir/engine_out.json').readAsStringSync());
    final f = File('$dir/thumb.json');
    expect(f.existsSync(), isTrue, reason: 'no sketch written');
    // ignore: avoid_print
    print('sketch: ${(f.lengthSync() / 1024).round()} KB');

    final t = StudyThumb.read(dir);
    expect(t, isNotNull, reason: 'sketch did not read back');
    // ignore: avoid_print
    print('segments: ${t!.seg.length ~/ 5}, half-extent ${t.half.round()} m '
        '(mercator), centre ${t.lat.toStringAsFixed(4)}, ${t.lon.toStringAsFixed(4)}');

    // render at the real card size
    const w = 170.0, h = 150.0;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawRect(
        const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF0C1015));
    // load whatever the tile cache holds for this view, the same way the grid
    // does, so the underlay's georeferencing is exercised
    const mercHalf = 20037508.342789244;
    final tiles = <({ui.Image image, double mx0, double myTop, double size})>[];
    final want = t.half;
    var zoom = (math.log(2 * mercHalf / want) / math.ln2).round().clamp(3, 17);
    final tsize = 2 * mercHalf / (1 << zoom);
    final tx0 = ((t.centreMx - t.half + mercHalf) / tsize).floor();
    final tx1 = ((t.centreMx + t.half + mercHalf) / tsize).floor();
    final ty0 = ((mercHalf - (t.centreMy + t.half)) / tsize).floor();
    final ty1 = ((mercHalf - (t.centreMy - t.half)) / tsize).floor();
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        final tf = File('$dir/tiles/$zoom-$tx-$ty.jpg');
        if (!tf.existsSync()) continue;
        final codec = await ui.instantiateImageCodec(tf.readAsBytesSync());
        final frame = await codec.getNextFrame();
        tiles.add((
          image: frame.image,
          mx0: tx * tsize - mercHalf,
          myTop: mercHalf - ty * tsize,
          size: tsize,
        ));
      }
    }
    // ignore: avoid_print
    print('zoom $zoom, tiles found: ${tiles.length}');
    ThumbPainter(t, tiles: tiles).paint(canvas, const Size(w, h));
    final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    expect(png, isNotNull);
    final out = File('$dir/thumb_preview.png')
      ..writeAsBytesSync(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('rendered ${out.path} (${png.lengthInBytes} bytes)');
    expect(out.lengthSync(), greaterThan(1000));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
