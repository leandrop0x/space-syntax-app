// L1.1 (build 52): OpenStreetMap place search for Android, Linux and Windows.
// The answers below are real Photon and Nominatim responses, trimmed. No test
// reaches the network: OsmSearch.debugFetch answers instead.
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/osm_search.dart';

const _photon = '''
{"type":"FeatureCollection","features":[
 {"type":"Feature","geometry":{"type":"Point","coordinates":[-0.1281,51.508]},
  "properties":{"osm_type":"W","osm_id":4082584,"name":"Trafalgar Square",
   "city":"London","state":"England","country":"United Kingdom","osm_key":"place","osm_value":"square"}},
 {"type":"Feature","geometry":{"type":"Point","coordinates":[-0.1281,51.508]},
  "properties":{"name":"Trafalgar Square","city":"London","state":"England","country":"United Kingdom"}},
 {"type":"Feature","geometry":{"type":"Point","coordinates":[121.0244,14.5547]},
  "properties":{"street":"Ayala Avenue","housenumber":"6750","city":"Makati","country":"Philippines"}},
 {"type":"Feature","geometry":{"type":"Point","coordinates":[2.1734,41.3851]},
  "properties":{"name":"Pla\u00e7a de Catalunya","street":"Pla\u00e7a de Catalunya","city":"Barcelona","country":"Espa\u00f1a"}},
 {"type":"Feature","geometry":{"type":"Point","coordinates":[999,0]},"properties":{"name":"Broken"}},
 {"type":"Feature","geometry":{"type":"Point","coordinates":[0,0]},"properties":{}}
]}''';

const _nominatim = '''
[{"place_id":1,"lat":"48.8530","lon":"2.3499","name":"Notre-Dame",
  "display_name":"Notre-Dame, Parvis Notre-Dame, \u00cele de la Cit\u00e9, Paris, France"},
 {"place_id":2,"lat":"52.5163","lon":"13.3777","name":"",
  "display_name":"Pariser Platz, Mitte, Berlin, Deutschland"},
 {"place_id":3,"lat":"x","lon":"13.3"}]''';

void main() {
  tearDown(() {
    OsmSearch.debugFetch = null;
    OsmSearch.debugReset();
  });

  group('reading the answers', () {
    test('Photon: names, places, coordinates; duplicates and junk dropped', () {
      final p = OsmSearch.parsePhoton(_photon);
      expect(p.map((e) => e.title).toList(),
          ['Trafalgar Square', 'Ayala Avenue 6750', 'Pla\u00e7a de Catalunya']);
      expect(p[0].subtitle, 'London, England, United Kingdom');
      expect(p[0].lat, 51.508);
      expect(p[0].lon, -0.1281); // GeoJSON is [lon, lat]
      expect(p[1].subtitle, 'Makati, Philippines');
      // a street the same as the name is not repeated
      expect(p[2].subtitle, 'Barcelona, Espa\u00f1a');
      expect(p.every((e) => e.source == 'photon'), isTrue);
    });

    test('Nominatim: string coordinates, a name from the display name', () {
      final n = OsmSearch.parseNominatim(_nominatim);
      expect(n, hasLength(2));
      expect(n[0].title, 'Notre-Dame');
      expect(n[0].subtitle, 'Parvis Notre-Dame, \u00cele de la Cit\u00e9, Paris, France');
      expect(n[0].lat, 48.853);
      expect(n[1].title, 'Pariser Platz');
      expect(n[1].subtitle, 'Mitte, Berlin, Deutschland');
      expect(n.every((e) => e.source == 'nominatim'), isTrue);
    });

    test('a bad answer is an empty list, never an error', () {
      for (final bad in ['', 'nope', '{}', '[]', '{"features":7}', '[1,2]']) {
        expect(OsmSearch.parsePhoton(bad), isEmpty);
        expect(OsmSearch.parseNominatim(bad), isEmpty);
      }
    });
  });

  group('what is sent', () {
    test('Photon gets the text and the map centre, nothing else', () {
      final u = OsmSearch.photonUri('plaza roma', lat: 14.59123456, lon: 120.97);
      expect(u.host, 'photon.komoot.io');
      expect(u.queryParameters.keys.toSet(), {'q', 'lat', 'lon', 'limit'});
      expect(u.queryParameters['q'], 'plaza roma');
      expect(u.queryParameters['lat'], '14.5912'); // ~10 m, not more
    });

    test('Nominatim prefers, but is not limited to, the area around the map', () {
      final u = OsmSearch.nominatimUri('rizal park', lat: 14.58, lon: 120.98);
      expect(u.host, 'nominatim.openstreetmap.org');
      expect(u.queryParameters['format'], 'jsonv2');
      expect(u.queryParameters['bounded'], '0');
      expect(u.queryParameters['viewbox'], '120.4800,15.0800,121.4800,14.0800');
    });

    test('the app names itself, as Nominatim requires', () {
      expect(osmUserAgent, startsWith('SpaceSyntaxApp/'));
      expect(osmUserAgent, contains('https://'));
    });

    test('one letter sends nothing', () async {
      var asked = 0;
      OsmSearch.debugFetch = (u) async {
        asked++;
        return _photon;
      };
      expect(await OsmSearch.suggest('t', lat: 0, lon: 0), isEmpty);
      expect(await OsmSearch.search(' t ', lat: 0, lon: 0), isEmpty);
      expect(asked, 0);
    });

    test('suggest asks Photon; search asks Nominatim', () async {
      final hosts = <String>[];
      OsmSearch.debugFetch = (u) async {
        hosts.add(u.host);
        return u.host == OsmSearch.photonHost ? _photon : _nominatim;
      };
      expect(await OsmSearch.suggest('trafalgar', lat: 51.5, lon: -0.1), hasLength(3));
      expect(await OsmSearch.search('notre dame', lat: 48.8, lon: 2.3), hasLength(2));
      expect(hosts, [OsmSearch.photonHost, OsmSearch.nominatimHost]);
    });

    test('offline or failing: empty, quietly', () async {
      OsmSearch.debugFetch = (u) async => throw const SocketExceptionLike();
      expect(await OsmSearch.suggest('trafalgar', lat: 0, lon: 0), isEmpty);
      OsmSearch.debugFetch = (u) async => null;
      expect(await OsmSearch.search('trafalgar', lat: 0, lon: 0), isEmpty);
    });

    test('Nominatim is asked at most once a second', () async {
      final at = <DateTime>[];
      OsmSearch.debugFetch = (u) async {
        at.add(DateTime.now());
        return _nominatim;
      };
      await OsmSearch.search('one', lat: 0, lon: 0);
      await OsmSearch.search('two', lat: 0, lon: 0);
      expect(at, hasLength(2));
      expect(at[1].difference(at[0]).inMilliseconds, greaterThanOrEqualTo(1000));
    });
  });
}

class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}
