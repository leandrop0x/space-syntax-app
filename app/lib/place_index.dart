// Search for a street or a square in the maps already on this device (P24).
//
// Owner's ruling (24 Sep 2026): local search first and always, Apple's map
// search below it. This is the local half. Nothing here touches the network:
// the names come from every downloaded region's cells and from the cached
// study map (Documents/extract.json) — the same OpenStreetMap ways the engine
// analyses, whose `name` tags already say what a street is called.
//
// Memory is the constraint that shaped this. Decoding the owner's 121 MB
// cached extract with dart:convert peaks at 1.1 GB (measured on the mini),
// which a phone will not give an app for a search box. So the files are read
// by a small scanner that walks the JSON bytes and keeps only what a search
// needs — each named way's name, kind and ONE of its nodes — never building
// the map's millions of objects. What it finds is saved beside its source
// (`names.idx.json` in each region, `extract.names.json` for the extract) so
// the scan is paid once, not per search.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'regions.dart';

/// One searchable place: a street or a square, where it is, and what it was
/// found in.
class PlaceEntry {
  final String name;

  /// 'street' or 'square'
  final String kind;
  final double lat, lon;

  /// how many mapped pieces (ways) were merged into this entry
  final int parts;

  /// the downloaded region's name, or 'last study map' for the extract
  final String source;

  const PlaceEntry(
      this.name, this.kind, this.lat, this.lon, this.parts, this.source);

  Map<String, dynamic> toJson() =>
      {'n': name, 'k': kind, 'la': lat, 'lo': lon, 'p': parts};

  static PlaceEntry fromJson(Map<String, dynamic> j, String source) =>
      PlaceEntry(j['n'] as String, j['k'] as String, (j['la'] as num).toDouble(),
          (j['lo'] as num).toDouble(), (j['p'] as num).toInt(), source);
}

/// What a scan of one map file yields: every named piece, with one point.
typedef RawPlace = ({String name, String kind, double lat, double lon});

// ---------------------------------------------------------------------------
// The scanner. A minimal JSON reader over bytes that can skip any value
// without building it. It trusts the input to be well-formed JSON (these
// files are written by this app or by Overpass) and throws FormatException
// if it is not.

class _Scan {
  final Uint8List b;
  int i = 0;
  _Scan(this.b);

  void ws() {
    while (i < b.length) {
      final c = b[i];
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
        i++;
      } else {
        break;
      }
    }
  }

  int peek() {
    ws();
    if (i >= b.length) throw const FormatException('unexpected end');
    return b[i];
  }

  void expect(int c) {
    if (peek() != c) {
      throw FormatException('expected ${String.fromCharCode(c)} at $i');
    }
    i++;
  }

  /// Consume `,` and return true, or return false at [close].
  bool more(int close) {
    final c = peek();
    if (c == 0x2C) {
      i++;
      return true;
    }
    if (c == close) return false;
    throw FormatException('expected , at $i');
  }

  String str() {
    expect(0x22);
    final start = i;
    var plain = true;
    while (true) {
      final c = b[i];
      if (c == 0x22) break;
      if (c == 0x5C) {
        plain = false;
        i += 2;
        continue;
      }
      i++;
    }
    final end = i;
    i++; // closing quote
    if (plain) return utf8.decode(Uint8List.sublistView(b, start, end));
    // escapes are rare here; let the real decoder handle them
    return json.decode(utf8.decode(Uint8List.sublistView(b, start - 1, end + 1)))
        as String;
  }

  num number() {
    ws();
    final start = i;
    while (i < b.length) {
      final c = b[i];
      if ((c >= 0x30 && c <= 0x39) ||
          c == 0x2D ||
          c == 0x2B ||
          c == 0x2E ||
          c == 0x65 ||
          c == 0x45) {
        i++;
      } else {
        break;
      }
    }
    return num.parse(String.fromCharCodes(b, start, i));
  }

  void skip() {
    final c = peek();
    if (c == 0x22) {
      i++;
      while (true) {
        final d = b[i];
        if (d == 0x5C) {
          i += 2;
        } else if (d == 0x22) {
          i++;
          return;
        } else {
          i++;
        }
      }
    }
    if (c == 0x7B || c == 0x5B) {
      // walk nested brackets, stepping over strings
      var depth = 0;
      while (true) {
        final d = b[i];
        if (d == 0x22) {
          skip();
          continue;
        }
        if (d == 0x7B || d == 0x5B) depth++;
        if (d == 0x7D || d == 0x5D) {
          depth--;
          if (depth == 0) {
            i++;
            return;
          }
        }
        i++;
      }
    }
    // number, true, false, null
    while (i < b.length) {
      final d = b[i];
      if (d == 0x2C || d == 0x7D || d == 0x5D || d == 0x20 || d == 0x0A ||
          d == 0x0D || d == 0x09) {
        return;
      }
      i++;
    }
  }

  /// Visit each key of an object; [onKey] must consume the value.
  void object(void Function(String key) onKey) {
    expect(0x7B);
    if (peek() == 0x7D) {
      i++;
      return;
    }
    do {
      final k = str();
      expect(0x3A);
      onKey(k);
    } while (more(0x7D));
    i++;
  }

  /// Visit each element of an array; [onItem] must consume it.
  void array(void Function() onItem) {
    expect(0x5B);
    if (peek() == 0x5D) {
      i++;
      return;
    }
    do {
      onItem();
    } while (more(0x5D));
    i++;
  }
}

/// A square is a plaza, not a road: mapped as `place=square`, as a closed
/// pedestrian area, or (walkable squares, S3) as a multipolygon relation.
String _kindOf(Map<String, String> tags, bool closed) {
  if (tags['place'] == 'square') return 'square';
  if (tags['area'] == 'yes') return 'square';
  if (closed && tags['highway'] == 'pedestrian') return 'square';
  return 'street';
}

/// Every named way (and named square relation) in one map file — a region
/// cell or an extract, both `{nodes, ways, relations?}` — each with one of
/// its nodes' position. Three passes over the bytes, none of which builds the
/// map: named ways, then the ways that squares are made of, then only the
/// nodes those need.
List<RawPlace> scanMapBytes(Uint8List bytes) {
  final named = <({String name, String kind, int node})>[];
  final rels = <({String name, int way})>[];

  Map<String, String> readTags(_Scan s) {
    final t = <String, String>{};
    s.object((k) {
      if (k == 'name' || k == 'highway' || k == 'area' || k == 'place') {
        if (s.peek() == 0x22) {
          t[k] = s.str();
          return;
        }
      }
      s.skip();
    });
    return t;
  }

  // pass 1: named ways, and square relations with their first member way
  var s = _Scan(bytes);
  s.object((key) {
    if (key == 'ways') {
      s.array(() {
        List<int> nodes = const [];
        var tags = const <String, String>{};
        s.object((k) {
          if (k == 'nodes') {
            final ns = <int>[];
            s.array(() => ns.add(s.number().toInt()));
            nodes = ns;
          } else if (k == 'tags') {
            tags = readTags(s);
          } else {
            s.skip();
          }
        });
        final name = tags['name']?.trim() ?? '';
        if (name.isEmpty || nodes.isEmpty) return;
        final closed = nodes.length > 3 && nodes.first == nodes.last;
        named.add((
          name: name,
          kind: _kindOf(tags, closed),
          node: nodes[nodes.length ~/ 2],
        ));
      });
    } else if (key == 'relations') {
      s.array(() {
        int? firstWay;
        var tags = const <String, String>{};
        s.object((k) {
          if (k == 'members') {
            s.array(() {
              String? type;
              int? ref;
              s.object((mk) {
                if (mk == 'type' && s.peek() == 0x22) {
                  type = s.str();
                } else if (mk == 'ref') {
                  ref = s.number().toInt();
                } else {
                  s.skip();
                }
              });
              if (firstWay == null && type == 'way') firstWay = ref;
            });
          } else if (k == 'tags') {
            tags = readTags(s);
          } else {
            s.skip();
          }
        });
        final name = tags['name']?.trim() ?? '';
        if (name.isNotEmpty && firstWay != null) {
          rels.add((name: name, way: firstWay!));
        }
      });
    } else {
      s.skip();
    }
  });

  // pass 2: the one node each square relation will be placed at
  final relNode = <int, int>{}; // way id -> its middle node
  if (rels.isNotEmpty) {
    final want = {for (final r in rels) r.way};
    s = _Scan(bytes);
    s.object((key) {
      if (key != 'ways') {
        s.skip();
        return;
      }
      s.array(() {
        int? id;
        List<int> nodes = const [];
        s.object((k) {
          if (k == 'id') {
            id = s.number().toInt();
          } else if (k == 'nodes') {
            final ns = <int>[];
            s.array(() => ns.add(s.number().toInt()));
            nodes = ns;
          } else {
            s.skip();
          }
        });
        if (id != null && want.contains(id) && nodes.isNotEmpty) {
          relNode[id!] = nodes[nodes.length ~/ 2];
        }
      });
    });
  }

  // pass 3: positions, only for the nodes asked for
  final wanted = <int>{
    for (final n in named) n.node,
    ...relNode.values,
  };
  final pos = <int, (double, double)>{};
  s = _Scan(bytes);
  s.object((key) {
    if (key != 'nodes') {
      s.skip();
      return;
    }
    s.array(() {
      int? id;
      double? lat, lon;
      s.object((k) {
        if (k == 'id') {
          id = s.number().toInt();
        } else if (k == 'lat') {
          lat = s.number().toDouble();
        } else if (k == 'lon') {
          lon = s.number().toDouble();
        } else {
          s.skip();
        }
      });
      if (id != null && lat != null && lon != null && wanted.contains(id)) {
        pos[id!] = (lat!, lon!);
      }
    });
  });

  final out = <RawPlace>[];
  for (final n in named) {
    final p = pos[n.node];
    if (p != null) out.add((name: n.name, kind: n.kind, lat: p.$1, lon: p.$2));
  }
  for (final r in rels) {
    final node = relNode[r.way];
    final p = node == null ? null : pos[node];
    if (p != null) out.add((name: r.name, kind: 'square', lat: p.$1, lon: p.$2));
  }
  return out;
}

// ---------------------------------------------------------------------------
// From pieces to places.

/// Lower case, accents folded, punctuation to spaces: "Rue de l'Église" and
/// "rue de l eglise" are the same search.
String normalizePlaceName(String s) {
  final sb = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final f = _fold[c];
    if (f != null) {
      sb.write(f);
    } else if (_letterOrDigit.hasMatch(c)) {
      sb.write(c);
    } else {
      sb.write(' ');
    }
  }
  return sb.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

const _fold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'æ': 'ae', 'ç': 'c', 'č': 'c', 'ć': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e', 'ě': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i',
  'ñ': 'n', 'ń': 'n', 'ň': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
  'œ': 'oe', 'ß': 'ss', 'š': 's', 'ś': 's', 'ş': 's',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u',
  'ý': 'y', 'ÿ': 'y', 'ž': 'z', 'ź': 'z', 'ż': 'z', 'ł': 'l', 'ř': 'r',
};

/// Metres between two points (equirectangular: good to well under 1% at the
/// distances this compares).
double _metres(double lat1, double lon1, double lat2, double lon2) {
  final x = (lon2 - lon1) * 111320.0 * math.cos((lat1 + lat2) * math.pi / 360.0);
  final y = (lat2 - lat1) * 110600.0;
  return math.sqrt(x * x + y * y);
}

/// Pieces of the same name within this distance are one place. A street is
/// mapped as many ways; two "Main Street"s in two towns are two places.
const samePlaceM = 1000.0;

/// Merge a file's pieces into places: same name, within [samePlaceM] of the
/// first piece found. Each place sits on its piece nearest the group's
/// middle, so a search result lands on the street itself.
List<PlaceEntry> clusterPlaces(Iterable<RawPlace> raw, String source) {
  final groups = <String, List<List<RawPlace>>>{};
  for (final p in raw) {
    final key = normalizePlaceName(p.name);
    if (key.isEmpty) continue;
    final gs = groups.putIfAbsent(key, () => []);
    List<RawPlace>? home;
    for (final g in gs) {
      if (_metres(g.first.lat, g.first.lon, p.lat, p.lon) <= samePlaceM) {
        home = g;
        break;
      }
    }
    if (home == null) {
      gs.add([p]);
    } else {
      home.add(p);
    }
  }
  final out = <PlaceEntry>[];
  for (final gs in groups.values) {
    for (final g in gs) {
      final mLat = g.fold<double>(0, (a, p) => a + p.lat) / g.length;
      final mLon = g.fold<double>(0, (a, p) => a + p.lon) / g.length;
      var best = g.first;
      var bestD = double.infinity;
      for (final p in g) {
        final d = _metres(mLat, mLon, p.lat, p.lon);
        if (d < bestD) {
          bestD = d;
          best = p;
        }
      }
      final square = g.any((p) => p.kind == 'square');
      out.add(PlaceEntry(best.name, square ? 'square' : 'street', best.lat,
          best.lon, g.length, source));
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// The index: every source on the device, each scanned once and remembered.

const _indexVersion = 1;
const regionIndexFile = 'names.idx.json';
const extractIndexFile = 'extract.names.json';

/// What a saved index was built from: file names, sizes and times. A cell
/// added, resumed or topped up with squares changes it, and the region is
/// scanned again.
String _signature(List<File> files) {
  final parts = [
    for (final f in files)
      '${f.uri.pathSegments.last}:${f.lengthSync()}:${f.lastModifiedSync().millisecondsSinceEpoch}',
  ]..sort();
  return parts.join('|');
}

List<PlaceEntry>? _readSaved(File f, String sig, String source) {
  if (!f.existsSync()) return null;
  try {
    final v = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    if (v['v'] != _indexVersion || v['sig'] != sig) return null;
    return [
      for (final e in v['entries'] as List)
        PlaceEntry.fromJson(e as Map<String, dynamic>, source),
    ];
  } catch (_) {
    return null;
  }
}

void _save(File f, String sig, List<PlaceEntry> entries) {
  try {
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(jsonEncode({
      'v': _indexVersion,
      'sig': sig,
      'entries': [for (final e in entries) e.toJson()],
    }));
    tmp.renameSync(f.path);
  } catch (_) {
    // an unsaved index only costs a rescan next time
  }
}

class PlaceIndex {
  final List<PlaceEntry> entries;

  /// [entries]' names, normalised once rather than on every keystroke
  final List<String> _norm;
  final List<List<String>> _words;

  PlaceIndex(this.entries)
      : _norm = [for (final e in entries) normalizePlaceName(e.name)],
        _words = [
          for (final e in entries) normalizePlaceName(e.name).split(' ')
        ];

  static final empty = PlaceIndex(const []);

  /// Every downloaded region and the cached study map, each read from its
  /// saved index when that is current and scanned (then saved) when not.
  /// Synchronous and heavy on first use: call [load] from the UI.
  static PlaceIndex build(String docs) {
    final all = <PlaceEntry>[];
    for (final r in listRegions(docs)) {
      final dir = Directory('${regionsDir(docs)}/${r.id}');
      if (!dir.existsSync()) continue;
      final cells = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json.gz'))
          .toList();
      if (cells.isEmpty) continue;
      final sig = _signature(cells);
      final saved = File('${dir.path}/$regionIndexFile');
      var entries = _readSaved(saved, sig, r.name);
      if (entries == null) {
        final raw = <RawPlace>[];
        for (final c in cells) {
          try {
            raw.addAll(scanMapBytes(
                Uint8List.fromList(gzip.decode(c.readAsBytesSync()))));
          } catch (_) {
            // one unreadable cell does not cost the region its search
          }
        }
        entries = clusterPlaces(raw, r.name);
        _save(saved, sig, entries);
      }
      all.addAll(entries);
    }
    final extract = File('$docs/extract.json');
    if (extract.existsSync()) {
      const source = 'last study map';
      final sig = _signature([extract]);
      final saved = File('$docs/$extractIndexFile');
      var entries = _readSaved(saved, sig, source);
      if (entries == null) {
        try {
          entries = clusterPlaces(scanMapBytes(extract.readAsBytesSync()), source);
          _save(saved, sig, entries);
        } catch (_) {
          entries = const [];
        }
      }
      all.addAll(entries);
    }
    return PlaceIndex(_dedupe(all));
  }

  /// [build] on a background isolate, so the first scan never stalls the UI.
  static Future<PlaceIndex> load(String docs) =>
      Isolate.run(() => build(docs));

  /// The same place from two sources (a region and the study map inside it)
  /// is listed once, the first source kept.
  static List<PlaceEntry> _dedupe(List<PlaceEntry> all) {
    final seen = <String, List<PlaceEntry>>{};
    final out = <PlaceEntry>[];
    for (final e in all) {
      final key = normalizePlaceName(e.name);
      final same = seen.putIfAbsent(key, () => []);
      if (same.any((o) => _metres(o.lat, o.lon, e.lat, e.lon) <= samePlaceM)) {
        continue;
      }
      same.add(e);
      out.add(e);
    }
    return out;
  }

  /// Places matching [query], best first: the whole name exactly, then names
  /// that start with it, then names with every typed word starting a word,
  /// then names that merely contain it. Within each, nearer [nearLat],
  /// [nearLon] first when given, then shorter names. Fewer than two typed
  /// characters finds nothing.
  List<PlaceEntry> search(String query,
      {double? nearLat, double? nearLon, int limit = 12}) {
    final q = normalizePlaceName(query);
    if (q.length < 2) return const [];
    final qWords = q.split(' ');
    final hits = <(int, double, PlaceEntry)>[];
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final n = _norm[i];
      int tier;
      if (n == q) {
        tier = 0;
      } else if (n.startsWith(q)) {
        tier = 1;
      } else if (qWords.every((w) => _words[i].any((nw) => nw.startsWith(w)))) {
        tier = 2;
      } else if (n.contains(q)) {
        tier = 3;
      } else {
        continue;
      }
      final d = nearLat == null || nearLon == null
          ? 0.0
          : _metres(nearLat, nearLon, e.lat, e.lon);
      hits.add((tier, d, e));
    }
    hits.sort((a, b) {
      final t = a.$1.compareTo(b.$1);
      if (t != 0) return t;
      final d = a.$2.compareTo(b.$2);
      if (d != 0) return d;
      return a.$3.name.length.compareTo(b.$3.name.length);
    });
    return [for (final h in hits.take(limit)) h.$3];
  }
}
