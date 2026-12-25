import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/dem_tiles.dart';
import 'package:foreground/pipeline.dart';
import 'package:image/image.dart' as img;

void main() {
  test('Terrarium RGB decoder matches exact specification', () {
    // Sea level: 0 m => 32768 = 128*256 + 0 + 0/256
    expect(decodeTerrariumRgb(128, 0, 0), closeTo(0.0, 1e-6));
    // 100.5 m => 32868.5 => R=128, G=100, B=128
    expect(decodeTerrariumRgb(128, 100, 128), closeTo(100.5, 1e-6));
    // Mount Everest ~8848 m => 41616 => R=162, G=144, B=0
    expect(decodeTerrariumRgb(162, 144, 0), closeTo(8848.0, 1e-6));
  });

  test('sampleTileElevation reads elevation from encoded Terrarium PNG tile', () {
    final tile = img.Image(width: 256, height: 256);
    // Fill entire tile with 250.25 m (32768 + 250.25 = 33018.25 -> R=128, G=250, B=64)
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        tile.setPixelRgb(x, y, 128, 250, 64);
      }
    }
    final png = Uint8List.fromList(img.encodePng(tile));
    final decoded = decodeTerrariumPng(png)!;
    final (fx, fy) = latLonToTileFrac(14.55, 121.05, 13);
    final z = sampleTileElevation(decoded, fx.floor(), fy.floor(), 13, 14.55, 121.05);
    expect(z, closeTo(250.25, 0.01));
  });

  test('StudyParams.cfgJson omits v1.4 options when OFF and serializes them when ON', () {
    final pDefault = StudyParams(
      lat: 14.55,
      lon: 121.05,
      studyM: 1000,
      radii: const [400, 800],
      includePrivate: true,
      docs: '/tmp',
    );
    final m0 = jsonDecode(pDefault.cfgJson(const [])) as Map<String, dynamic>;
    expect(m0.containsKey('weight_mode'), isFalse);
    expect(m0.containsKey('slope_enabled'), isFalse);
    expect(m0.containsKey('elevations'), isFalse);

    final pV14 = StudyParams(
      lat: 14.55,
      lon: 121.05,
      studyM: 1000,
      radii: const [400, 800],
      includePrivate: true,
      docs: '/tmp',
      weightMode: 'custom_pins',
      anchorPins: const [
        {'lat': 14.55, 'lon': 121.05, 'weight': 5.0, 'name': 'Hub'},
      ],
      slopeEnabled: true,
      slopeStrength: 1.5,
      elevations: const [
        [14.55, 121.05, 42.0],
      ],
    );
    final m1 = jsonDecode(pV14.cfgJson(const [])) as Map<String, dynamic>;
    expect(m1['weight_mode'], 'custom_pins');
    expect((m1['anchor_pins'] as List).length, 1);
    expect(m1['slope_enabled'], isTrue);
    expect(m1['slope_strength'], 1.5);
    expect((m1['elevations'] as List).length, 1);
  });
}
