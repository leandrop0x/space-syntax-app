// Names for studies and regions, suggested from the map itself (P11, §5).
//
// Never from a geocoding service: a name is suggested without the analyst
// asking for anything, so it must send nothing anywhere, and the street
// network already knows what a place is called. (The one thing that does
// reach Apple is the search field, and only what the analyst types into it —
// P24, and the privacy policy says so.) A study is named after the most
// important roads near its pin — "Ayala Avenue · Paseo de Roxas" — prefixed
// with the downloaded region it sits in, when there is one. The suggestion is
// only ever a starting point: every name field stays editable.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Road classes that name a place, most important first. Links (ramps) and
/// service roads name nothing.
const _rank = <String, int>{
  'motorway': 0,
  'trunk': 1,
  'primary': 2,
  'secondary': 3,
};

/// Used only when no road of the classes above is near: a quiet suburb is
/// still better named after its own streets than after its coordinates.
const _fallbackRank = <String, int>{
  'tertiary': 4,
  'unclassified': 5,
  'residential': 5,
  'living_street': 6,
  'pedestrian': 6,
};

/// Local metres around the pin: x east, y north.
typedef NamedLine = ({String name, String highway, Float64List xy});

double _segDist2(double ax, double ay, double bx, double by) {
  // squared distance from the origin to segment a-b
  final dx = bx - ax, dy = by - ay;
  final l2 = dx * dx + dy * dy;
  var t = l2 == 0 ? 0.0 : -(ax * dx + ay * dy) / l2;
  t = t.clamp(0.0, 1.0);
  final px = ax + t * dx, py = ay + t * dy;
  return px * px + py * py;
}

/// The two most important named roads within [radiusM] of the origin, by
/// class and then by how many of their pieces are near: "A · B". Null when
/// nothing near has a name.
String? suggestStudyName(Iterable<NamedLine> lines, {double radiusM = 600}) {
  final r2 = radiusM * radiusM;
  final best = <String, int>{}; // name -> best rank
  final hits = <String, int>{}; // name -> pieces within the radius
  var anyMajor = false;
  for (final l in lines) {
    final name = l.name.trim();
    if (name.isEmpty) continue;
    final rank = _rank[l.highway] ?? _fallbackRank[l.highway];
    if (rank == null) continue;
    final xy = l.xy;
    var near = false;
    if (xy.length == 2) {
      near = xy[0] * xy[0] + xy[1] * xy[1] <= r2;
    }
    for (var i = 0; !near && i + 3 < xy.length; i += 2) {
      near = _segDist2(xy[i], xy[i + 1], xy[i + 2], xy[i + 3]) <= r2;
    }
    if (!near) continue;
    if (rank <= 3) anyMajor = true;
    final b = best[name];
    if (b == null || rank < b) best[name] = rank;
    hits[name] = (hits[name] ?? 0) + 1;
  }
  final names = best.keys
      .where((n) => !anyMajor || best[n]! <= 3)
      .toList()
    ..sort((a, b) {
      final c = best[a]!.compareTo(best[b]!);
      if (c != 0) return c;
      final h = hits[b]!.compareTo(hits[a]!);
      return h != 0 ? h : a.compareTo(b);
    });
  if (names.isEmpty) return null;
  return names.take(2).join(' · ');
}

/// "London — Oxford Street · Regent Street", or either part alone.
String? composeStudyName(String? region, String? roads) {
  final r = region?.trim() ?? '';
  final s = roads?.trim() ?? '';
  if (r.isEmpty && s.isEmpty) return null;
  if (r.isEmpty) return s;
  if (s.isEmpty) return r;
  return '$r — $s';
}

/// Named lines near a pin from a downloaded region's cells (gzipped extract
/// JSON, the same format the pre-built cells use). Reads only the cells the
/// radius touches — one to four — so it is cheap enough to run as the pin
/// settles. Call it off the UI thread.
List<NamedLine> namedLinesFromCells(
    List<String> cellPaths, double lat, double lon) {
  final kx = 111320.0 * math.cos(lat * math.pi / 180.0), ky = 110600.0;
  final out = <NamedLine>[];
  for (final p in cellPaths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    try {
      final v = jsonDecode(utf8.decode(gzip.decode(f.readAsBytesSync())))
          as Map<String, dynamic>;
      final nodes = <int, (double, double)>{};
      for (final n in (v['nodes'] as List)) {
        final m = n as Map<String, dynamic>;
        nodes[(m['id'] as num).toInt()] =
            ((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble());
      }
      for (final w in (v['ways'] as List)) {
        final m = w as Map<String, dynamic>;
        final tags = (m['tags'] as Map?) ?? const {};
        final name = tags['name'];
        final hw = tags['highway'];
        if (name is! String || hw is! String) continue;
        if (!_rank.containsKey(hw) && !_fallbackRank.containsKey(hw)) continue;
        final ids = (m['nodes'] as List?) ?? const [];
        final xy = Float64List(ids.length * 2);
        var k = 0;
        for (final id in ids) {
          final ll = nodes[(id as num).toInt()];
          if (ll == null) continue;
          xy[k++] = (ll.$2 - lon) * kx;
          xy[k++] = (ll.$1 - lat) * ky;
        }
        if (k >= 2) {
          out.add((name: name, highway: hw, xy: Float64List.sublistView(xy, 0, k)));
        }
      }
    } catch (_) {
      // an unreadable cell just contributes no names
    }
  }
  return out;
}

/// A name for a freshly downloaded region: the name that occurs most often on
/// its trunk and primary roads (secondary if it has none), as "`road` area".
/// A starting point for the analyst to replace, never a place-name lookup.
String? suggestRegionName(Iterable<Map<String, dynamic>> ways) {
  final counts = <String, int>{};
  final second = <String, int>{};
  for (final w in ways) {
    final tags = (w['tags'] as Map?) ?? const {};
    final name = tags['name'];
    final hw = tags['highway'];
    if (name is! String || name.trim().isEmpty) continue;
    if (hw == 'trunk' || hw == 'primary') {
      counts[name.trim()] = (counts[name.trim()] ?? 0) + 1;
    } else if (hw == 'secondary') {
      second[name.trim()] = (second[name.trim()] ?? 0) + 1;
    }
  }
  final pool = counts.isNotEmpty ? counts : second;
  if (pool.isEmpty) return null;
  final top = pool.entries.reduce((a, b) =>
      a.value > b.value || (a.value == b.value && a.key.compareTo(b.key) < 0) ? a : b);
  return '${top.key} area';
}
