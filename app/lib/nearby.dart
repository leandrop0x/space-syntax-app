// P35: send a finished study to a nearby device over the local Wi-Fi.
//
// The sender serves ONE file, once, on a private address; the receiver
// downloads it and hands it to `importFile`. No internet, no server, no
// account. Plain HTTP is accepted here on purpose (one-time token, private
// addresses only, integrity checked by SHA-256) - see docs/round45-brief.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

// ---------------------------------------------------------------- addresses

/// True for an IPv4 literal in 10/8, 172.16/12, 192.168/16 or 169.254/16.
/// Loopback, public addresses, IPv6 and host names are all false.
bool isPrivateIPv4(String host) {
  final a = InternetAddress.tryParse(host);
  if (a == null || a.type != InternetAddressType.IPv4) return false;
  // tryParse accepts only dotted quads here; guard the shape anyway
  if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return false;
  final b = a.rawAddress;
  if (b[0] == 10) return true;
  if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
  if (b[0] == 192 && b[1] == 168) return true;
  if (b[0] == 169 && b[1] == 254) return true;
  return false;
}

/// This device's own private IPv4 address on a Wi-Fi/hotspot interface, or
/// null when it has none (then: "Join a Wi-Fi network or hotspot first").
Future<String?> localPrivateAddress() async {
  final ifaces =
      await NetworkInterface.list(type: InternetAddressType.IPv4);
  String? best;
  var bestRank = 99;
  for (final i in ifaces) {
    for (final a in i.addresses) {
      if (!isPrivateIPv4(a.address)) continue;
      // Wi-Fi first (en0 on Apple, wlan0 on Android), then a hotspot we are
      // hosting (ap0, swlan0, bridge100), then anything else private.
      final n = i.name.toLowerCase();
      final rank = n == 'en0' || n.startsWith('wlan')
          ? 0
          : (n.startsWith('ap') ||
                  n.startsWith('swlan') ||
                  n.startsWith('bridge') ||
                  n.startsWith('en'))
              ? 1
              : 2;
      if (rank < bestRank) {
        best = a.address;
        bestRank = rank;
      }
    }
  }
  return best;
}

// -------------------------------------------------------------------- token

// Crockford base32: no I, L, O, U, so a typed code cannot be misread.
const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/// 128 bits from [Random.secure], as 26 base32 characters (130 bits of
/// room; the top two are zero). URL-safe and typeable.
String newToken([Random? rng]) {
  final r = rng ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  var bits = 0, acc = 0;
  final out = StringBuffer();
  for (final b in bytes) {
    acc = (acc << 8) | b;
    bits += 8;
    while (bits >= 5) {
      out.write(_alphabet[(acc >> (bits - 5)) & 31]);
      bits -= 5;
    }
    acc &= (1 << bits) - 1;
  }
  if (bits > 0) out.write(_alphabet[(acc << (5 - bits)) & 31]);
  return out.toString();
}

/// Upper-case, spaces and dashes removed, look-alikes folded (O->0, I/L->1).
/// Returns null when anything left is not in the alphabet.
String? normaliseToken(String s) {
  final t = s
      .toUpperCase()
      .replaceAll(RegExp(r'[\s-]'), '')
      .replaceAll('O', '0')
      .replaceAll('I', '1')
      .replaceAll('L', '1');
  if (t.length != 26) return null;
  for (final c in t.split('')) {
    if (!_alphabet.contains(c)) return null;
  }
  return t;
}

// -------------------------------------------------------------------- offer

/// What the sender shows (QR) or reads out (typed code).
class NearbyOffer {
  static const version = 1;
  final String host;
  final int port;
  final String token;

  /// Bytes; null in a typed code.
  final int? size;

  /// Lower-case hex SHA-256 of the bundle; null in a typed code.
  final String? sha256;
  final String? name;

  const NearbyOffer({
    required this.host,
    required this.port,
    required this.token,
    this.size,
    this.sha256,
    this.name,
  });

  /// The QR payload: compact JSON, one line.
  String toQr() => jsonEncode({
        'v': version,
        'h': host,
        'p': port,
        't': token,
        's': size,
        'x': sha256,
        'n': name == null || name!.length <= 48 ? name : name!.substring(0, 48),
      }..removeWhere((_, v) => v == null));

  /// Null when the text is not one of ours, or a field is malformed. Does NOT
  /// check that the host is private - the receiver refuses that, separately,
  /// before any connection.
  static NearbyOffer? tryParseQr(String text) {
    try {
      final m = jsonDecode(text);
      if (m is! Map || m['v'] != version) return null;
      final host = m['h'], port = m['p'], tok = m['t'];
      if (host is! String || port is! int || tok is! String) return null;
      if (port < 1 || port > 65535) return null;
      final t = normaliseToken(tok);
      if (t == null) return null;
      final size = m['s'], x = m['x'], n = m['n'];
      if (size != null && (size is! int || size < 0)) return null;
      if (x != null && (x is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(x))) {
        return null;
      }
      return NearbyOffer(
        host: host,
        port: port,
        token: t,
        size: size as int?,
        sha256: x as String?,
        name: n is String ? n : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// The typed code: `192.168.1.23:51234 ABCD-EFGH-JKMN-PQRS-TVWX-YZ`.
  String toTyped() {
    final g = <String>[];
    for (var i = 0; i < token.length; i += 4) {
      g.add(token.substring(i, min(i + 4, token.length)));
    }
    return '$host:$port ${g.join('-')}';
  }

  /// Accepts what [toTyped] prints, any case, any spacing.
  static NearbyOffer? tryParseTyped(String text) {
    final m = RegExp(r'^\s*(\d{1,3}(?:\.\d{1,3}){3})\s*:\s*(\d{1,5})\s+(.+?)\s*$')
        .firstMatch(text);
    if (m == null) return null;
    final port = int.parse(m.group(2)!);
    if (port < 1 || port > 65535) return null;
    final t = normaliseToken(m.group(3)!);
    if (t == null) return null;
    return NearbyOffer(host: m.group(1)!, port: port, token: t);
  }
}

/// Either kind of input, as the receive screen gets it.
NearbyOffer? parseOffer(String text) =>
    NearbyOffer.tryParseQr(text) ?? NearbyOffer.tryParseTyped(text);

// ------------------------------------------------------------------- sender

enum NearbyState { waiting, sending, done, stopped, timedOut }

/// Serves one file, once.
class NearbySender {
  final HttpServer _server;
  final File file;
  final String token;
  final int size;
  final String sha256;
  final String host;
  final bool _allowLoopback;
  final bool _deleteOnClose;
  Timer? _timer;
  bool _active = false;
  bool _closed = false;

  /// Bytes sent so far in the current download.
  final progress = ValueNotifier<int>(0);
  final state = ValueNotifier<NearbyState>(NearbyState.waiting);

  /// Source addresses and paths refused (for the log and the tests).
  final refused = <String>[];

  int get port => _server.port;

  NearbySender._(this._server, this.file, this.token, this.size, this.sha256,
      this.host, this._allowLoopback, this._deleteOnClose, Duration timeout) {
    _timer = Timer(timeout, () => _close(NearbyState.timedOut));
    _server.listen(_handle, onError: (_) {});
  }

  NearbyOffer offer({String? name}) => NearbyOffer(
      host: host, port: port, token: token, size: size, sha256: sha256, name: name);

  /// Starts on this device's own private address. Throws [NearbyException]
  /// ("Join a Wi-Fi network or hotspot first") when there is none. The file
  /// is deleted when the server closes, however it closes.
  static Future<NearbySender> start(File bundle,
      {Duration timeout = const Duration(minutes: 10)}) async {
    final host = await localPrivateAddress();
    if (host == null) {
      throw const NearbyException('Join a Wi-Fi network or hotspot first.');
    }
    return _start(bundle, host, timeout, false, true);
  }

  /// Loopback, test only. Not reachable from the UI: the screens call [start].
  @visibleForTesting
  static Future<NearbySender> startForTest(File bundle,
          {Duration timeout = const Duration(minutes: 10),
          bool deleteOnClose = true}) =>
      _start(bundle, '127.0.0.1', timeout, true, deleteOnClose);

  static Future<NearbySender> _start(File bundle, String host, Duration timeout,
      bool allowLoopback, bool deleteOnClose) async {
    final size = bundle.lengthSync();
    // streamed in chunks: a bundle of hundreds of MB never sits in memory
    final digest = await sha256Of(bundle);
    final server = await HttpServer.bind(InternetAddress(host), 0);
    return NearbySender._(
        server, bundle, newToken(), size, digest, host, allowLoopback,
        deleteOnClose, timeout);
  }

  bool _sourceOk(InternetAddress a) =>
      a.type == InternetAddressType.IPv4 &&
      (isPrivateIPv4(a.address) || (_allowLoopback && a.isLoopback));

  Future<void> _handle(HttpRequest req) async {
    final from = req.connectionInfo?.remoteAddress;
    final ok = from != null && _sourceOk(from);
    if (!ok || req.method != 'GET' || req.uri.path != '/$token' || _active) {
      if (refused.length < 64) {
        refused.add('${from?.address} ${req.method} ${req.uri.path}');
      }
      debugPrint('nearby: refused ${from?.address} ${req.method} ${req.uri.path}');
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    _active = true;
    progress.value = 0;
    state.value = NearbyState.sending;
    try {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('application', 'zip');
      req.response.headers.set('x-ss-sha256', sha256);
      req.response.contentLength = size;
      var sent = 0;
      await req.response.addStream(file.openRead().map((c) {
        sent += c.length;
        progress.value = sent;
        return c;
      }));
      await req.response.close();
      if (sent == size) {
        _close(NearbyState.done);
        return;
      }
    } catch (_) {
      // the receiver went away part-way: allow a fresh attempt
    }
    _active = false;
    if (!_closed) state.value = NearbyState.waiting;
  }

  /// Stop sending now (the Stop button, or leaving the screen).
  Future<void> stop() => _close(NearbyState.stopped);

  Future<void> _close(NearbyState why) async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    state.value = why;
    await _server.close(force: true);
    if (_deleteOnClose && file.existsSync()) file.deleteSync();
  }
}

/// SHA-256 of a file as lower-case hex, streamed.
Future<String> sha256Of(File f) async =>
    (await sha256.bind(f.openRead()).first).toString();

class NearbyException implements Exception {
  final String message;
  const NearbyException(this.message);
  @override
  String toString() => message;
}

// ----------------------------------------------------------------- receiver

/// Lets the Cancel button reach into a download.
class NearbyCancel {
  bool cancelled = false;
  void Function()? _onCancel;
  void cancel() {
    cancelled = true;
    _onCancel?.call();
  }
}

/// Downloads [offer] into [destPath] and checks it. On ANY failure the file
/// is deleted and a [NearbyException] with a plain message is thrown.
/// [onProgress] gets (bytes so far, total or null).
Future<File> receiveNearby(
  NearbyOffer offer,
  String destPath, {
  void Function(int got, int? total)? onProgress,
  NearbyCancel? cancel,
  Duration connectTimeout = const Duration(seconds: 10),
  Duration idleTimeout = const Duration(seconds: 60),
  @visibleForTesting bool allowLoopbackForTest = false,
}) async {
  final okHost = isPrivateIPv4(offer.host) ||
      (allowLoopbackForTest && offer.host == '127.0.0.1');
  if (!okHost) {
    throw const NearbyException(
        'That code points outside your Wi-Fi network, so it was not used.');
  }
  final out = File(destPath);
  if (out.existsSync()) out.deleteSync();
  // No proxy, and no redirects: a device answering at a private address must
  // not be able to send us anywhere else (e.g. to an internet address).
  final client = HttpClient()
    ..connectionTimeout = connectTimeout
    ..findProxy = ((_) => 'DIRECT');
  IOSink? sink;
  Timer? idleTimer;
  void wipe() {
    try {
      if (out.existsSync()) out.deleteSync();
    } catch (_) {}
  }

  try {
    final req = await client
        .getUrl(Uri(scheme: 'http', host: offer.host, port: offer.port, path: '/${offer.token}'));
    req.followRedirects = false;
    req.maxRedirects = 0;
    final res = await req.close();
    if (res.isRedirect || res.statusCode >= 300 && res.statusCode < 400) {
      await res.drain<void>();
      throw const NearbyException(
          'The other device tried to send this somewhere else, so it was refused.');
    }
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      throw const NearbyException(
          'The other device did not accept that code. It may have stopped, '
          'finished, or timed out - start the send again.');
    }
    const maxNearbyBytes = 2 * 1024 * 1024 * 1024;
    final total = res.contentLength >= 0 ? res.contentLength : offer.size;
    if (offer.size != null && total != offer.size) {
      await res.drain<void>();
      throw const NearbyException(
          'The size did not match what the code promised, so nothing was kept.');
    }
    if (total != null && total > maxNearbyBytes) {
      await res.drain<void>();
      throw const NearbyException(
          'That file exceeds the 2 GB transfer safety limit.');
    }
    final headerSha = res.headers.value('x-ss-sha256');
    final expectedSha = offer.sha256 ??
        (headerSha != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(headerSha)
            ? headerSha
            : null);
    sink = out.openWrite();
    var got = 0;
    // listen by hand so Cancel can end a stalled transfer, not just a moving one
    final finished = Completer<void>();
    var idled = false;
    var overLimit = false;
    StreamSubscription<List<int>>? sub;
    // No bytes for [idleTimeout] (counted from the headers, reset on every
    // chunk) means the sender has gone silent: stop waiting.
    void armIdle() {
      idleTimer?.cancel();
      idleTimer = Timer(idleTimeout, () {
        idled = true;
        sub?.cancel();
        if (!finished.isCompleted) finished.complete();
      });
    }

    sub = res.listen((chunk) {
      armIdle();
      got += chunk.length;
      if (got > maxNearbyBytes || (total != null && got > total)) {
        overLimit = true;
        sub?.cancel();
        if (!finished.isCompleted) finished.complete();
        return;
      }
      sink!.add(chunk);
      onProgress?.call(got, total);
    }, onDone: () {
      if (!finished.isCompleted) finished.complete();
    }, onError: (Object e) {
      if (!finished.isCompleted) finished.completeError(e);
    }, cancelOnError: true);
    armIdle();
    cancel?._onCancel = () {
      sub?.cancel();
      if (!finished.isCompleted) finished.complete();
    };
    if (cancel?.cancelled ?? false) cancel!._onCancel!();
    await finished.future;
    idleTimer?.cancel();
    await sink.close();
    sink = null;
    if (cancel?.cancelled ?? false) {
      wipe();
      throw const NearbyException('Cancelled.');
    }
    if (overLimit) {
      wipe();
      throw const NearbyException(
          'The other device sent more bytes than promised, so nothing was kept.');
    }
    if (idled) {
      wipe();
      throw const NearbyException(
          'The other device stopped sending, so nothing was kept. Try again.');
    }
    if (total != null && got != total) {
      wipe();
      throw const NearbyException(
          'The transfer was cut short, so nothing was kept. Try again.');
    }
    if (expectedSha != null && await sha256Of(out) != expectedSha) {
      wipe();
      throw const NearbyException(
          'The file arrived damaged (its fingerprint did not match), so it was '
          'deleted. Try again.');
    }
    return out;
  } on NearbyException {
    wipe();
    rethrow;
  } catch (e) {
    try {
      await sink?.close();
    } catch (_) {}
    wipe();
    if (cancel?.cancelled ?? false) throw const NearbyException('Cancelled.');
    throw NearbyException(
        'Could not reach the other device. Both must be on the same Wi-Fi or '
        'hotspot, and the send screen must still be open. ($e)');
  } finally {
    idleTimer?.cancel();
    client.close(force: true);
  }
}
