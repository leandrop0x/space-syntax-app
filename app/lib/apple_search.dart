// Apple's map search (P24), through the `dev.leandrop0x.foreground/search`
// channel in the two Runner files: MKLocalSearchCompleter for suggestions as
// the analyst types, MKLocalSearch to turn one into a coordinate.
//
// On Apple platforms this is the only part of search that leaves the device, and only when
// something is typed into the search field: the text, and the area the map is
// showing so suggestions are nearby ones. The privacy policy says so. Where
// the channel does not exist — Android, Linux, Windows, tests, a build without
// it — this section is absent and the search field offers OpenStreetMap search
// instead (osm_search.dart, build 52); never both at once.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One suggestion from Apple, as the completer words it.
class AppleSuggestion {
  final int index;
  final String title, subtitle;
  const AppleSuggestion(this.index, this.title, this.subtitle);
}

class AppleSearch {
  static const channel = MethodChannel('dev.leandrop0x.foreground/search');

  /// Tests set this to exercise the Apple section on any host; null means
  /// "iOS or macOS only".
  @visibleForTesting
  static bool? debugPlatformOverride;

  static bool get _platform =>
      debugPlatformOverride ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));

  /// Whether the Apple section is shown at all: an Apple platform AND a
  /// channel that answers. A missing channel is "absent", never an error.
  static Future<bool> available() async {
    if (!_platform) return false;
    try {
      return await channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Suggestions for [query], biased to the [spanM]-wide area around
  /// [lat], [lon]. Empty on any failure: Apple's half never breaks search.
  static Future<List<AppleSuggestion>> complete(String query,
      {double? lat, double? lon, double spanM = 50000}) async {
    try {
      final r = await channel.invokeMethod<List<Object?>>('complete', {
        'query': query,
        'lat': ?lat,
        'lon': ?lon,
        'spanM': spanM,
      });
      return [
        for (final e in r ?? const [])
          if (e is Map)
            AppleSuggestion((e['i'] as num).toInt(), '${e['title'] ?? ''}',
                '${e['subtitle'] ?? ''}'),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// Where suggestion [index] of the latest answer is; null if Apple cannot
  /// place it.
  static Future<({String name, double lat, double lon})?> resolve(
      int index) async {
    try {
      final r =
          await channel.invokeMethod<Map<Object?, Object?>>('resolve', {'i': index});
      if (r == null) return null;
      return (
        name: '${r['name'] ?? ''}',
        lat: (r['lat'] as num).toDouble(),
        lon: (r['lon'] as num).toDouble(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
