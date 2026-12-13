// OpenStreetMap place search (L1.1, build 52) for the platforms that have no
// Apple Maps: Android, Linux and Windows, and an Apple build whose search
// channel is missing. Two public services, both built on OpenStreetMap data:
//
//   Photon (photon.komoot.io)   suggestions as the analyst types, after a
//                               pause, biased to where the map is.
//   Nominatim (openstreetmap)   a fuller search, ONLY when the analyst presses
//                               Enter: Nominatim's usage policy forbids
//                               search-as-you-type, and allows at most one
//                               request a second, from an identified app.
//
// What leaves the device: the typed text and the map's centre, nothing else,
// and only once something is typed. The search field labels the section so
// the analyst knows. Any failure (offline, timeout, a bad answer) returns an
// empty list: this half never breaks search, the way Apple's half never does.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// How the app introduces itself to both services, as Nominatim requires.
const osmUserAgent =
    'SpaceSyntaxApp/1.1 (open-source space syntax research tool; '
    'https://github.com/leandrop0x/ss-extracts)';

/// One place found by OpenStreetMap search.
class OsmPlace {
  final String title, subtitle;
  final double lat, lon;

  /// 'photon' or 'nominatim': which service answered.
  final String source;
  const OsmPlace(this.title, this.subtitle, this.lat, this.lon, this.source);

  @override
  String toString() => 'OsmPlace($title, $subtitle, $lat, $lon, $source)';
}

/// Fetches [uri] and returns the body, or null on any failure.
typedef OsmFetch = Future<String?> Function(Uri uri);

class OsmSearch {
  static const photonHost = 'photon.komoot.io';
  static const nominatimHost = 'nominatim.openstreetmap.org';

  /// Tests pass their own fetcher, so no test ever reaches the network.
  @visibleForTesting
  static OsmFetch? debugFetch;

  /// When Nominatim was last asked: one request a second at most.
  static DateTime? _lastNominatim;

  @visibleForTesting
  static void debugReset() => _lastNominatim = null;

  /// The Photon request: the text, the map's centre, a handful of results.
  static Uri photonUri(String query, {required double lat, required double lon, int limit = 6}) =>
      Uri.https(photonHost, '/api/', {
        'q': query,
        'lat': lat.toStringAsFixed(4),
        'lon': lon.toStringAsFixed(4),
        'limit': '$limit',
      });

  /// The Nominatim request, preferring (not limited to) about 1 degree around
  /// the map's centre.
  static Uri nominatimUri(String query, {required double lat, required double lon, int limit = 6}) {
    String f(double v) => v.toStringAsFixed(4);
    return Uri.https(nominatimHost, '/search', {
      'q': query,
      'format': 'jsonv2',
      'limit': '$limit',
      'viewbox': '${f(lon - 0.5)},${f(lat + 0.5)},${f(lon + 0.5)},${f(lat - 0.5)}',
      'bounded': '0',
    });
  }

  /// Suggestions as the analyst types (Photon). Empty on any failure.
  static Future<List<OsmPlace>> suggest(String query,
      {required double lat, required double lon}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final body = await _fetch(photonUri(q, lat: lat, lon: lon));
    return body == null ? const [] : parsePhoton(body);
  }

  /// The fuller search for Enter (Nominatim). Waits out the one-a-second
  /// limit if asked again too soon. Empty on any failure.
  static Future<List<OsmPlace>> search(String query,
      {required double lat, required double lon}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final last = _lastNominatim;
    if (last != null) {
      final wait = const Duration(milliseconds: 1100) - DateTime.now().difference(last);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _lastNominatim = DateTime.now();
    final body = await _fetch(nominatimUri(q, lat: lat, lon: lon));
    return body == null ? const [] : parseNominatim(body);
  }

  static Future<String?> _fetch(Uri uri) async {
    final f = debugFetch;
    if (f != null) {
      try {
        return await f(uri);
      } catch (_) {
        return null;
      }
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set('User-Agent', osmUserAgent);
      req.headers.set('Accept', 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      return await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Photon answers GeoJSON: features with [lon, lat] points and OSM tags.
  static List<OsmPlace> parsePhoton(String body) {
    try {
      final v = jsonDecode(body);
      if (v is! Map) return const [];
      final out = <OsmPlace>[];
      final seen = <String>{};
      for (final f in (v['features'] as List?) ?? const []) {
        if (f is! Map) continue;
        final c = (f['geometry'] as Map?)?['coordinates'];
        if (c is! List || c.length < 2 || c[0] is! num || c[1] is! num) continue;
        final p = (f['properties'] as Map?) ?? const {};
        final street = _s(p['street']);
        final house = _s(p['housenumber']);
        final name = _s(p['name']);
        final title = name.isNotEmpty
            ? name
            : [street, house].where((e) => e.isNotEmpty).join(' ');
        if (title.isEmpty) continue;
        final place = [
          if (name.isNotEmpty && street.isNotEmpty && street != name) street,
          _s(p['district']),
          _s(p['city']).isNotEmpty ? _s(p['city']) : _s(p['county']),
          _s(p['state']),
          _s(p['country']),
        ].where((e) => e.isNotEmpty && e != title).toSet().join(', ');
        final lat = (c[1] as num).toDouble(), lon = (c[0] as num).toDouble();
        if (!_valid(lat, lon)) continue;
        // the same name in the same place, twice, is listed once
        if (!seen.add('$title|$place')) continue;
        out.add(OsmPlace(title, place, lat, lon, 'photon'));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Nominatim answers a list with string coordinates and a display name.
  static List<OsmPlace> parseNominatim(String body) {
    try {
      final v = jsonDecode(body);
      if (v is! List) return const [];
      final out = <OsmPlace>[];
      for (final e in v) {
        if (e is! Map) continue;
        final lat = double.tryParse('${e['lat']}');
        final lon = double.tryParse('${e['lon']}');
        if (lat == null || lon == null || !_valid(lat, lon)) continue;
        final display = _s(e['display_name']);
        var name = _s(e['name']);
        if (name.isEmpty) name = display.split(',').first.trim();
        if (name.isEmpty) continue;
        var rest = display;
        if (rest.startsWith(name)) {
          rest = rest.substring(name.length).replaceFirst(RegExp(r'^\s*,\s*'), '');
        }
        out.add(OsmPlace(name, rest, lat, lon, 'nominatim'));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static String _s(Object? v) => v == null ? '' : '$v'.trim();
  static bool _valid(double lat, double lon) =>
      lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;
}
