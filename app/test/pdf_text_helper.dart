// Pure-Dart text extractor for uncompressed PDFs produced by `package:pdf`.
// Supports both Type1 ASCII literal strings `(text)` and TrueType CID hex
// strings `<001F0023...>` mapped through each embedded font's own `/ToUnicode`
// CMap (`beginbfchar` / `beginbfrange`).
import 'dart:convert';
import 'dart:io';

/// Returns every decoded text token drawn inside `BT ... ET` blocks of an
/// uncompressed PDF at [path].
List<String> extractPdfTokens(String path) {
  final raw = latin1.decode(File(path).readAsBytesSync());

  // 1. Parse every indirect object `N 0 obj ... endobj`.
  final objs = <int, String>{};
  final objRe = RegExp(r'(\d+)\s+0\s+obj\b(.*?)\bendobj\b', dotAll: true);
  for (final m in objRe.allMatches(raw)) {
    objs[int.parse(m.group(1)!)] = m.group(2)!;
  }

  // 2. Map font resource name (e.g. "/F1") -> ToUnicode map (cid -> unicode).
  final fontMaps = <String, Map<int, String>>{};
  final fontRefRe = RegExp(r'(/F\d+)\s+(\d+)\s+0\s+R');
  final toUnicodeRe = RegExp(r'/ToUnicode\s+(\d+)\s+0\s+R');
  for (final m in fontRefRe.allMatches(raw)) {
    final name = m.group(1)!;
    if (fontMaps.containsKey(name)) continue;
    final fontObj = objs[int.parse(m.group(2)!)];
    if (fontObj == null) continue;
    final tuMatch = toUnicodeRe.firstMatch(fontObj);
    if (tuMatch == null) continue;
    final cmapObj = objs[int.parse(tuMatch.group(1)!)];
    if (cmapObj == null) continue;
    fontMaps[name] = _parseCMap(cmapObj);
  }

  // Fallback merged map if a Tf font name isn't matched directly.
  final fallbackMap = <int, String>{
    for (final map in fontMaps.values) ...map,
  };

  // 3. Walk every BT ... ET block, tracking active `/F<n> <size> Tf`.
  final tokens = <String>[];
  final btEt = RegExp(r'\bBT\b(.*?)\bET\b', dotAll: true);
  final tokRe = RegExp(
    r'(/F\d+)\s+[0-9.]+\s+Tf|<([0-9A-Fa-f]{4,})>|\(((?:\\.|[^()\\])*)\)',
  );

  for (final block in btEt.allMatches(raw)) {
    Map<int, String> active = fallbackMap;
    for (final tok in tokRe.allMatches(block.group(1)!)) {
      final fontName = tok.group(1);
      if (fontName != null) {
        active = fontMaps[fontName] ?? fallbackMap;
        continue;
      }
      final hex = tok.group(2);
      if (hex != null) {
        final sb = StringBuffer();
        if (active.isNotEmpty) {
          for (var i = 0; i + 4 <= hex.length; i += 4) {
            final cid = int.parse(hex.substring(i, i + 4), radix: 16);
            sb.write(active[cid] ?? '');
          }
        } else {
          sb.write(_decodeUtf16BeHex(hex));
        }
        final s = sb.toString();
        if (s.isNotEmpty) tokens.add(s);
        continue;
      }
      final lit = tok.group(3);
      if (lit != null) {
        final s = lit
            .replaceAll(r'\(', '(')
            .replaceAll(r'\)', ')')
            .replaceAll(r'\\', r'\');
        if (s.isNotEmpty) tokens.add(s);
      }
    }
  }
  return tokens;
}

/// Decodes all visible text from an uncompressed PDF at [path] joined by spaces.
String extractPdfText(String path) => extractPdfTokens(path).join(' ');

Map<int, String> _parseCMap(String cmap) {
  final map = <int, String>{};
  final bfCharBlock = RegExp(r'beginbfchar(.*?)endbfchar', dotAll: true);
  final bfCharEntry = RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>');
  for (final m in bfCharBlock.allMatches(cmap)) {
    for (final e in bfCharEntry.allMatches(m.group(1)!)) {
      final cid = int.parse(e.group(1)!, radix: 16);
      map[cid] = _decodeUtf16BeHex(e.group(2)!);
    }
  }
  final bfRangeBlock = RegExp(r'beginbfrange(.*?)endbfrange', dotAll: true);
  final bfRangeEntry =
      RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>');
  for (final m in bfRangeBlock.allMatches(cmap)) {
    for (final e in bfRangeEntry.allMatches(m.group(1)!)) {
      final start = int.parse(e.group(1)!, radix: 16);
      final end = int.parse(e.group(2)!, radix: 16);
      var uni = int.parse(e.group(3)!, radix: 16);
      for (var cid = start; cid <= end; cid++, uni++) {
        map[cid] = String.fromCharCode(uni);
      }
    }
  }
  return map;
}

String _decodeUtf16BeHex(String hex) {
  final units = <int>[];
  for (var i = 0; i + 4 <= hex.length; i += 4) {
    units.add(int.parse(hex.substring(i, i + 4), radix: 16));
  }
  return String.fromCharCodes(units);
}
