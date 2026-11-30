// A minimal JSON reader over bytes that can skip any value without building
// it (P24, P26). It trusts the input to be well-formed JSON — these files are
// written by this app or by Overpass — and throws FormatException if it is
// not. Two users: the search index reads only the names it needs from a map
// (place_index.dart), and a region study's map is assembled by copying each
// node, way and relation through once, by id, without decoding it
// (regions.dart) — both on maps far too large to decode whole on a phone.

import 'dart:convert';
import 'dart:typed_data';

class JsonScan {
  final Uint8List b;
  int i = 0;
  JsonScan(this.b);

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
      if (i >= b.length) throw const FormatException('unterminated string');
      final c = b[i];
      if (c == 0x22) break;
      if (c == 0x5C) {
        plain = false;
        if (i + 1 >= b.length) throw const FormatException('unterminated escape');
        i += 2;
        continue;
      }
      i++;
    }
    final end = i;
    i++; // closing quote
    if (plain) return utf8.decode(Uint8List.sublistView(b, start, end));
    // escapes are rare here; let the real decoder handle them
    return json.decode(
      utf8.decode(Uint8List.sublistView(b, start - 1, end + 1)),
    ) as String;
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
        if (i >= b.length) throw const FormatException('unterminated string');
        final d = b[i];
        if (d == 0x5C) {
          if (i + 1 >= b.length) throw const FormatException('unterminated escape');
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
        if (i >= b.length) throw const FormatException('unterminated container');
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
      if (d == 0x2C ||
          d == 0x7D ||
          d == 0x5D ||
          d == 0x20 ||
          d == 0x0A ||
          d == 0x0D ||
          d == 0x09) {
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

  /// Skip the value at the cursor and return the byte range it occupied —
  /// how a caller copies a whole object through without decoding it.
  (int, int) span() {
    ws();
    final start = i;
    skip();
    return (start, i);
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
