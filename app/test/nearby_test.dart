// P35: nearby Wi-Fi transfer. Loopback only; nothing touches a real network.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/nearby.dart';
import 'package:foreground/transfer.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nearby_'));

  /// Waits for [ok] (up to 20 s): the machine may be busy at background
  /// priority, so a fixed sleep is a guess; the assertion after it is not.
  Future<void> until(bool Function() ok) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!ok() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A real study folder -> the real bundle writer.
  Future<File> makeBundle(String docs) async {
    final dir = Directory('$docs/studies/14.5547_121.0244')
      ..createSync(recursive: true);
    File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
      'lat': 14.5547,
      'lon': 121.0244,
      'radii': [400.0],
      'graph_variant': 'vehicular',
      'name': 'Nearby test',
    }));
    // a few MB of non-trivial bytes so the transfer is not one chunk
    final rng = Random(7);
    File('${dir.path}/engine_out.json').writeAsStringSync(jsonEncode({
      'marker': 'nearby',
      'pad': List.generate(200000, (_) => rng.nextInt(1 << 30)),
    }));
    File('${dir.path}/results.bin')
        .writeAsBytesSync(List.generate(3 << 20, (i) => (i * 31 + rng.nextInt(256)) & 255));
    File('${dir.path}/edits.json').writeAsStringSync('[{"a":1}]');
    final out = '$docs/study_nearby_x.zip';
    await writeStudyTransfer(
        docs: docs, studyId: '14.5547_121.0244', outPath: out);
    return File(out);
  }

  group('the full transfer', () {
    test('study bundle -> importFile -> the same study, byte-identical', () async {
      final src = '${tmp.path}/src', dst = '${tmp.path}/dst';
      Directory(src).createSync();
      Directory(dst).createSync();
      final bundle = await makeBundle(src);
      final sender = await NearbySender.startForTest(bundle);
      final seen = <int>[];
      final got = await receiveNearby(sender.offer(), '$dst/in.zip',
          allowLoopbackForTest: true, onProgress: (g, t) => seen.add(g));
      expect(seen.isNotEmpty && seen.last == got.lengthSync(), isTrue);
      await until(() => sender.state.value == NearbyState.done && !bundle.existsSync());
      expect(sender.state.value, NearbyState.done);
      expect(bundle.existsSync(), isFalse, reason: 'bundle deleted after one download');
      final res = await importFile(dst, got.path);
      expect(res.kind, ImportKind.study);
      for (final n in ['meta.json', 'engine_out.json', 'results.bin', 'edits.json']) {
        expect(File('$dst/studies/${res.studyId}/$n').readAsBytesSync(),
            File('$src/studies/14.5547_121.0244/$n').readAsBytesSync(),
            reason: n);
      }
    });

    test('a typed code (no hash, no size) works the same', () async {
      final src = '${tmp.path}/src', dst = '${tmp.path}/dst';
      Directory(src).createSync();
      Directory(dst).createSync();
      final sender = await NearbySender.startForTest(await makeBundle(src));
      final typed = NearbyOffer.tryParseTyped(sender.offer().toTyped())!;
      final got = await receiveNearby(typed, '$dst/in.zip', allowLoopbackForTest: true);
      expect((await importFile(dst, got.path)).kind, ImportKind.study);
    });
  });

  group('refusals', () {
    test('wrong token -> 404, nothing served, logged', () async {
      final sender = await NearbySender.startForTest(await makeBundle(tmp.path));
      final bad = NearbyOffer(
          host: '127.0.0.1', port: sender.port, token: newToken(), size: sender.size);
      await expectLater(
          receiveNearby(bad, '${tmp.path}/x.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()));
      expect(sender.refused, isNotEmpty);
      expect(File('${tmp.path}/x.zip').existsSync(), isFalse);
      await sender.stop();
    });

    test('second download after a completed one is refused', () async {
      final sender = await NearbySender.startForTest(await makeBundle(tmp.path));
      final offer = sender.offer();
      await receiveNearby(offer, '${tmp.path}/a.zip', allowLoopbackForTest: true);
      await until(() => sender.state.value == NearbyState.done);
      await expectLater(
          receiveNearby(offer, '${tmp.path}/b.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()));
      expect(File('${tmp.path}/b.zip').existsSync(), isFalse);
    });

    test('timeout closes the server and deletes the bundle', () async {
      final bundle = await makeBundle(tmp.path);
      final sender = await NearbySender.startForTest(bundle,
          timeout: const Duration(milliseconds: 200));
      final offer = sender.offer();
      await until(() => sender.state.value == NearbyState.timedOut && !bundle.existsSync());
      expect(sender.state.value, NearbyState.timedOut);
      expect(bundle.existsSync(), isFalse);
      await expectLater(
          receiveNearby(offer, '${tmp.path}/c.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()));
    });

    test('Stop closes it and deletes the bundle', () async {
      final bundle = await makeBundle(tmp.path);
      final sender = await NearbySender.startForTest(bundle);
      await sender.stop();
      expect(sender.state.value, NearbyState.stopped);
      expect(bundle.existsSync(), isFalse);
    });

    test('hash mismatch -> file deleted, clear message', () async {
      final sender = await NearbySender.startForTest(await makeBundle(tmp.path));
      final o = sender.offer();
      final wrong = NearbyOffer(
          host: o.host, port: o.port, token: o.token, size: o.size, sha256: '0' * 64);
      await expectLater(
          receiveNearby(wrong, '${tmp.path}/d.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()
              .having((e) => e.message, 'message', contains('damaged'))));
      expect(File('${tmp.path}/d.zip').existsSync(), isFalse);
      await sender.stop();
    });

    test('size that disagrees with the code -> refused, nothing kept', () async {
      final sender = await NearbySender.startForTest(await makeBundle(tmp.path));
      final o = sender.offer();
      final wrong = NearbyOffer(
          host: o.host, port: o.port, token: o.token, size: o.size! + 1);
      await expectLater(
          receiveNearby(wrong, '${tmp.path}/e.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()));
      expect(File('${tmp.path}/e.zip').existsSync(), isFalse);
      await sender.stop();
    });

    test('a truncated transfer -> partial file deleted', () async {
      // a stand-in server that promises 1000 bytes, sends 300, hangs up
      final server = await ServerSocket.bind('127.0.0.1', 0);
      server.listen((sock) async {
        sock.add(utf8.encode(
            'HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n${'x' * 300}'));
        await sock.flush();
        sock.destroy();
      });
      final offer = NearbyOffer(
          host: '127.0.0.1', port: server.port, token: newToken());
      await expectLater(
          receiveNearby(offer, '${tmp.path}/f.zip', allowLoopbackForTest: true),
          throwsA(isA<NearbyException>()));
      expect(File('${tmp.path}/f.zip').existsSync(), isFalse);
      await server.close();
    });

    test('a sender that goes silent -> idle timeout, partial file deleted', () async {
      final server = await ServerSocket.bind('127.0.0.1', 0);
      final socks = <Socket>[];
      server.listen((sock) async {
        socks.add(sock);
        sock.add(utf8.encode(
            'HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n${'x' * 300}'));
        await sock.flush(); // ...and then says nothing, connection left open
      });
      final offer = NearbyOffer(
          host: '127.0.0.1', port: server.port, token: newToken());
      await expectLater(
          receiveNearby(offer, '${tmp.path}/i.zip',
              allowLoopbackForTest: true,
              idleTimeout: const Duration(milliseconds: 300)),
          throwsA(isA<NearbyException>().having((e) => e.message, 'message',
              contains('stopped sending'))));
      expect(File('${tmp.path}/i.zip').existsSync(), isFalse);
      for (final s in socks) {
        s.destroy();
      }
      await server.close();
    });

    test('a slow but steady sender still completes, byte-identical', () async {
      final server = await ServerSocket.bind('127.0.0.1', 0);
      server.listen((sock) async {
        sock.add(utf8.encode('HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n'));
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          sock.add(List.filled(100, i));
          await sock.flush();
        }
        await sock.close();
      });
      final offer = NearbyOffer(
          host: '127.0.0.1', port: server.port, token: newToken());
      // total run (~1 s) is well over the idle timeout; each gap is well under
      final got = await receiveNearby(offer, '${tmp.path}/j.zip',
          allowLoopbackForTest: true,
          idleTimeout: const Duration(milliseconds: 800));
      final want = [for (var i = 0; i < 10; i++) ...List.filled(100, i)];
      expect(got.readAsBytesSync(), want);
      await server.close();
    });

    test('Cancel mid-download deletes the partial file', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) async {
        req.response.contentLength = 1 << 20;
        // enough to pass the server's own write buffer, then stall
        req.response.add(List.filled(256 * 1024, 1));
        await req.response.flush();
      });
      final cancel = NearbyCancel();
      final offer = NearbyOffer(
          host: '127.0.0.1', port: server.port, token: newToken());
      final f = receiveNearby(offer, '${tmp.path}/g.zip',
          allowLoopbackForTest: true,
          cancel: cancel,
          onProgress: (g, t) => cancel.cancel());
      await expectLater(f, throwsA(isA<NearbyException>()));
      expect(File('${tmp.path}/g.zip').existsSync(), isFalse);
      await server.close(force: true);
    });

    test('a redirect is refused and never followed', () async {
      var hitsB = 0;
      final b = await HttpServer.bind('127.0.0.1', 0);
      b.listen((req) {
        hitsB++;
        req.response.close();
      });
      for (final code in [HttpStatus.found, HttpStatus.movedPermanently, HttpStatus.temporaryRedirect]) {
        final a = await HttpServer.bind('127.0.0.1', 0);
        a.listen((req) {
          req.response.statusCode = code;
          req.response.headers.set('location', 'http://127.0.0.1:${b.port}/elsewhere');
          req.response.close();
        });
        final offer = NearbyOffer(host: '127.0.0.1', port: a.port, token: newToken());
        await expectLater(
            receiveNearby(offer, '${tmp.path}/r.zip', allowLoopbackForTest: true),
            throwsA(isA<NearbyException>().having(
                (e) => e.message, 'message', contains('somewhere else'))),
            reason: '$code');
        await a.close(force: true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(hitsB, 0, reason: 'the redirect target saw no connection');
      expect(File('${tmp.path}/r.zip').existsSync(), isFalse);
      await b.close(force: true);
    });

    test('a non-private host in a code is refused before any connection', () async {
      // a listener that would record any connection attempt
      var connected = false;
      final spy = await ServerSocket.bind('127.0.0.1', 0);
      spy.listen((_) => connected = true);
      for (final h in ['8.8.8.8', '127.0.0.1', 'example.com', '::1', '100.64.0.1']) {
        final offer = NearbyOffer(host: h, port: spy.port, token: newToken());
        await expectLater(receiveNearby(offer, '${tmp.path}/h.zip'),
            throwsA(isA<NearbyException>()),
            reason: h);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(connected, isFalse);
      await spy.close();
    });
  });

  group('codes', () {
    test('QR payload round-trips', () {
      final o = NearbyOffer(
          host: '192.168.1.23',
          port: 51234,
          token: newToken(),
          size: 123456789,
          sha256: 'ab' * 32,
          name: 'BGC - gates open');
      final back = NearbyOffer.tryParseQr(o.toQr())!;
      expect(back.host, o.host);
      expect(back.port, o.port);
      expect(back.token, o.token);
      expect(back.size, o.size);
      expect(back.sha256, o.sha256);
      expect(back.name, o.name);
      expect(o.toQr().length, lessThan(220), reason: 'short enough for a readable QR');
    });

    test('typed code round-trips, any case/spacing, look-alikes folded', () {
      final o = NearbyOffer(host: '10.0.0.5', port: 8080, token: newToken());
      final typed = o.toTyped();
      expect(typed, matches(RegExp(r'^10\.0\.0\.5:8080 [0-9A-Z]{4}(-[0-9A-Z]{4}){5}-[0-9A-Z]{2}$')));
      for (final variant in [
        typed,
        typed.toLowerCase(),
        '  ${typed.replaceAll('-', ' ')}  ',
        '10.0.0.5:8080 ${typed.split(' ').last.replaceAll('0', 'O').replaceAll('1', 'l')}',
      ]) {
        final back = NearbyOffer.tryParseTyped(variant)!;
        expect(back.token, o.token, reason: variant);
        expect(back.host, '10.0.0.5');
        expect(back.port, 8080);
        expect(back.size, isNull);
      }
      expect(parseOffer(typed)!.token, o.token);
      expect(parseOffer(o.toQr())!.token, o.token);
    });

    test('garbage is rejected', () {
      for (final bad in [
        '',
        'hello',
        '{"v":2,"h":"10.0.0.1","p":1,"t":"x"}',
        '{"v":1,"h":"10.0.0.1","p":70000,"t":"${newToken()}"}',
        '{"v":1,"h":"10.0.0.1","p":80,"t":"short"}',
        '10.0.0.1:80 TOOSHORT',
        '10.0.0.1:99999 ${newToken()}',
      ]) {
        expect(parseOffer(bad), isNull, reason: bad);
      }
    });

    test('tokens are 128 bits of distinct randomness', () {
      final t = {for (var i = 0; i < 500; i++) newToken()};
      expect(t.length, 500);
      expect(t.every((x) => normaliseToken(x) == x), isTrue);
    });
  });

  group('address filter', () {
    test('private / link-local / public / loopback / IPv6', () {
      const table = <String, bool>{
        '10.0.0.1': true,
        '10.255.255.255': true,
        '172.16.0.1': true,
        '172.31.255.255': true,
        '172.15.255.255': false,
        '172.32.0.1': false,
        '192.168.0.1': true,
        '192.168.255.255': true,
        '192.169.0.1': false,
        '169.254.10.20': true,
        '169.253.0.1': false,
        '8.8.8.8': false,
        '100.64.0.1': false,
        '0.0.0.0': false,
        '127.0.0.1': false,
        '224.0.0.1': false,
        '::1': false,
        'fe80::1': false,
        'fd00::1': false,
        '::ffff:192.168.1.1': false,
        'localhost': false,
        'example.com': false,
        '': false,
      };
      table.forEach((a, want) => expect(isPrivateIPv4(a), want, reason: a));
    });
  });
}
