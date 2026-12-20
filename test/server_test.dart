import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:turboshare/server/events.dart';
import 'package:turboshare/server/limits.dart';
import 'package:turboshare/server/server.dart';
import 'package:turboshare/storage/desktop_storage.dart';

class Resp {
  Resp(this.status, this.headers, this.bytes);
  final int status;
  final HttpHeaders headers;
  final List<int> bytes;
  String get text => utf8.decode(bytes, allowMalformed: true);
  Map<String, Object?> get json => jsonDecode(text) as Map<String, Object?>;
}

class Harness {
  Harness._(this.server, this.dir, this.events);

  final TurboServer server;
  final Directory dir;
  final List<ServerEvent> events;
  final client = HttpClient();

  static Future<Harness> start({
    Limits limits = const Limits(),
    DateTime Function()? clock,
  }) async {
    final dir = await Directory.systemTemp.createTemp('turboshare_test_');
    final server = TurboServer(
      storage: DesktopStorage(Directory('${dir.path}/out')),
      assets: (name) async {
        final f = File('assets/web/$name');
        return await f.exists() ? f.readAsBytes() : null;
      },
      limits: limits,
      preferredPort: 0,
      clock: clock,
      addressLister: () async => <String>{},
    );
    final events = <ServerEvent>[];
    server.events.listen(events.add);
    await server.start(address: InternetAddress.loopbackIPv4);
    return Harness._(server, dir, events);
  }

  Future<void> close() async {
    client.close(force: true);
    await server.dispose();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows may hold handles briefly.
    }
  }

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  Future<Resp> send(
    String method,
    String path, {
    String? cookie,
    bool csrf = true,
    Object? body,
    String? host,
    Map<String, String> headers = const {},
  }) async {
    final req = await client.openUrl(method, url(path));
    req.followRedirects = false;
    if (host != null) req.headers.set(HttpHeaders.hostHeader, host);
    if (csrf) req.headers.set('X-TurboShare', '1');
    if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie);
    headers.forEach(req.headers.set);
    if (body is String) {
      final b = utf8.encode(body);
      req.contentLength = b.length;
      req.add(b);
    } else if (body is List<int>) {
      req.contentLength = body.length;
      req.add(body);
    } else if (body is Map) {
      final b = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.contentLength = b.length;
      req.add(b);
    }
    final res = await req.close();
    final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    return Resp(res.statusCode, res.headers, bytes);
  }

  /// Pairs a new device and returns its cookie header value.
  Future<String> pair() async {
    final r = await send('GET', '/p/${server.currentToken}', csrf: false);
    expect(r.status, HttpStatus.seeOther);
    final setCookie = r.headers[HttpHeaders.setCookieHeader]!.single;
    expect(setCookie, contains('HttpOnly'));
    expect(setCookie, contains('SameSite=Strict'));
    await pumpEventQueue();
    return setCookie.split(';').first;
  }

  Future<Map<String, Object?>> init(
    String cookie,
    String name,
    int size,
  ) async {
    final r = await send(
      'POST',
      '/api/uploads',
      cookie: cookie,
      body: {'name': name, 'size': size},
    );
    expect(r.status, HttpStatus.created, reason: r.text);
    return r.json;
  }

  Future<Resp> chunk(String cookie, String id, int offset, List<int> data) =>
      send(
        'PUT',
        '/api/uploads/$id?offset=$offset',
        cookie: cookie,
        body: data,
      );

  File outFile(String name) => File('${dir.path}/out/$name');
}

List<int> bytesOf(int n, [int seed = 0]) =>
    List<int>.generate(n, (i) => (i * 31 + seed) & 0xFF);

void main() {
  late Harness h;

  setUp(() async => h = await Harness.start());
  tearDown(() async => h.close());

  group('static and headers', () {
    test('serves the web app with security headers', () async {
      final r = await h.send('GET', '/', csrf: false);
      expect(r.status, 200);
      expect(r.text, contains('TurboShare'));
      expect(
        r.headers.value('content-security-policy'),
        contains("default-src 'self'"),
      );
      expect(r.headers.value('x-content-type-options'), 'nosniff');
      expect(r.headers.value('cache-control'), 'no-store');
      for (final p in ['/app.js', '/styles.css', '/icon.svg']) {
        expect((await h.send('GET', p, csrf: false)).status, 200, reason: p);
      }
    });

    test('unknown paths are 404', () async {
      expect(
        (await h.send('GET', '/../../etc/passwd', csrf: false)).status,
        404,
      );
      expect((await h.send('GET', '/used.html', csrf: false)).status, 404);
    });

    test('rejects foreign Host headers (DNS rebinding)', () async {
      final r = await h.send(
        'GET',
        '/',
        csrf: false,
        host: 'evil.example:${h.server.port}',
      );
      expect(r.status, 403);
      final r2 = await h.send('GET', '/', csrf: false, host: '127.0.0.1:1');
      expect(r2.status, 403);
    });
  });

  group('pairing', () {
    test('one-time token', () async {
      final token = h.server.currentToken;
      final cookie = await h.pair();
      expect(h.server.currentToken, isNot(token));
      expect(h.events.whereType<DeviceConnected>(), hasLength(1));

      // Reusing the code from another device fails.
      final reuse = await h.send('GET', '/p/$token', csrf: false);
      expect(reuse.status, HttpStatus.gone);
      expect(reuse.text, contains('already used'));

      // The paired device re-opening any code is just redirected.
      final again = await h.send(
        'GET',
        '/p/$token',
        csrf: false,
        cookie: cookie,
      );
      expect(again.status, HttpStatus.seeOther);
      expect(h.events.whereType<DeviceConnected>(), hasLength(1));

      final hello = await h.send('GET', '/api/hello', cookie: cookie);
      expect(hello.status, 200);
      expect((hello.json['limits'] as Map)['maxTextBytes'], 64 * 1024);
    });

    test('malformed token paths', () async {
      expect(
        (await h.send('GET', '/p/abc', csrf: false)).status,
        HttpStatus.gone,
      );
      expect(
        (await h.send('GET', '/p/${'0' * 32}', csrf: false)).status,
        HttpStatus.gone,
      );
    });

    test('api requires session and CSRF header', () async {
      expect((await h.send('GET', '/api/hello')).status, 401);
      final cookie = await h.pair();
      expect(
        (await h.send('GET', '/api/hello', cookie: cookie, csrf: false)).status,
        403,
      );
      expect(
        (await h.send(
          'GET',
          '/api/hello',
          cookie: 'ts_sid=${'a' * 64}',
        )).status,
        401,
      );
      expect(
        (await h.send('GET', '/api/hello', cookie: 'junk; =;;; ts_sid')).status,
        401,
      );
    });

    test('receiver disconnect ends the session', () async {
      final cookie = await h.pair();
      final id = h.events.whereType<DeviceConnected>().single.sessionId;
      await h.server.disconnect(id);
      expect((await h.send('GET', '/api/hello', cookie: cookie)).status, 401);
      expect(h.events.whereType<DeviceDisconnected>(), hasLength(1));
    });
  });

  group('text', () {
    late String cookie;
    setUp(() async => cookie = await h.pair());

    test('accepts up to the limit', () async {
      final text = 'é' * (32 * 1024); // exactly 64 KiB of UTF-8
      final r = await h.send('POST', '/api/text', cookie: cookie, body: text);
      expect(r.status, 200);
      await pumpEventQueue();
      expect(h.events.whereType<TextReceived>().single.text, text);
    });

    test('rejects one byte over the limit', () async {
      final r = await h.send(
        'POST',
        '/api/text',
        cookie: cookie,
        body: 'a' * (64 * 1024 + 1),
      );
      expect(r.status, 413);
      expect(h.events.whereType<TextReceived>(), isEmpty);
    });

    test('rejects oversized chunked bodies without Content-Length', () async {
      final req = await h.client.postUrl(h.url('/api/text'));
      req.headers.set('X-TurboShare', '1');
      req.headers.set(HttpHeaders.cookieHeader, cookie);
      req.headers.chunkedTransferEncoding = true;
      for (var i = 0; i < 20; i++) {
        req.add(List<int>.filled(4096, 0x61));
      }
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 413);
    });

    test('rejects invalid UTF-8 and empty text', () async {
      expect(
        (await h.send(
          'POST',
          '/api/text',
          cookie: cookie,
          body: [0xC3, 0x28],
        )).status,
        400,
      );
      expect(
        (await h.send(
          'POST',
          '/api/text',
          cookie: cookie,
          body: '  \n ',
        )).status,
        400,
      );
      expect(
        (await h.send('POST', '/api/text', cookie: cookie, body: '')).status,
        400,
      );
    });
  });

  group('uploads', () {
    late String cookie;
    setUp(() async => cookie = await h.pair());

    test('chunked upload saves the exact bytes', () async {
      final data = bytesOf(300000);
      final u = await h.init(cookie, 'photo.jpg', data.length);
      final id = u['id'] as String;
      var r = await h.chunk(cookie, id, 0, data.sublist(0, 100000));
      expect(r.json['offset'], 100000);
      expect(r.json['done'], false);
      r = await h.chunk(cookie, id, 100000, data.sublist(100000));
      expect(r.json['done'], true);
      expect(r.json['name'], 'photo.jpg');
      expect(await h.outFile('photo.jpg').readAsBytes(), data);
      await pumpEventQueue();
      expect(h.events.whereType<UploadFinished>(), hasLength(1));
      // No partial files left.
      final partial = Directory(
        '${h.dir.path}/out/${DesktopStorage.partialFolderName}',
      );
      expect(partial.listSync(), isEmpty);
      // Status stays queryable for retries.
      final s = await h.send('GET', '/api/uploads/$id', cookie: cookie);
      expect(s.json['done'], true);
      // A repeated final chunk is answered, not re-applied.
      r = await h.chunk(cookie, id, 100000, data.sublist(100000));
      expect(r.status, 200);
      expect(r.json['done'], true);
    });

    test('names are sanitized and never overwrite', () async {
      for (var i = 0; i < 2; i++) {
        final u = await h.init(cookie, '../../evil.txt', 3);
        final r = await h.chunk(cookie, u['id'] as String, 0, [1, 2, 3]);
        expect(r.json['done'], true);
      }
      expect(await h.outFile('evil.txt').exists(), isTrue);
      expect(await h.outFile('evil (1).txt').exists(), isTrue);
      expect(await File('${h.dir.path}/evil.txt').exists(), isFalse);
    });

    test('zero-byte file completes at init', () async {
      final u = await h.init(cookie, 'empty.bin', 0);
      expect(u['done'], true);
      expect(await h.outFile('empty.bin').length(), 0);
    });

    test('wrong offset returns the server offset', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      final id = u['id'] as String;
      await h.chunk(cookie, id, 0, bytesOf(4));
      final r = await h.chunk(cookie, id, 0, bytesOf(4));
      expect(r.status, 409);
      expect(r.json['offset'], 4);
      final r2 = await h.chunk(cookie, id, 7, bytesOf(3));
      expect(r2.status, 409);
      expect((await h.chunk(cookie, id, 4, bytesOf(6, 4))).json['done'], true);
    });

    test('more data than declared fails the upload', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      final id = u['id'] as String;
      final r = await h.chunk(cookie, id, 0, bytesOf(11));
      expect(r.status, 413);
      final s = await h.send('GET', '/api/uploads/$id', cookie: cookie);
      expect(s.json['state'], 'failed');
      expect(await h.outFile('a.bin').exists(), isFalse);
    });

    test('chunk above the chunk limit is rejected', () async {
      await h.close();
      h = await Harness.start(limits: const Limits(maxChunkBytes: 1000));
      cookie = await h.pair();
      final u = await h.init(cookie, 'a.bin', 5000);
      final r = await h.chunk(cookie, u['id'] as String, 0, bytesOf(1001));
      expect(r.status, 413);
    });

    test('invalid init bodies', () async {
      Future<int> init(Object body) async => (await h.send(
        'POST',
        '/api/uploads',
        cookie: cookie,
        body: body,
      )).status;
      expect(await init({'name': 'a', 'size': -1}), 400);
      expect(await init({'name': 'a', 'size': 1.5}), 400);
      expect(await init({'name': 'a', 'size': '5'}), 400);
      expect(await init({'name': '', 'size': 5}), 400);
      expect(await init({'name': 5, 'size': 5}), 400);
      expect(await init({'name': 'a' * 2000, 'size': 5}), 400);
      expect(await init('not json'), 400);
      expect(await init('[1,2]'), 400);
      expect(await init({'name': 'a', 'size': 1, 'pad': 'x' * 5000}), 413);
    });

    test('refuses uploads that do not fit on disk', () async {
      final r = await h.send(
        'POST',
        '/api/uploads',
        cookie: cookie,
        body: {'name': 'huge.bin', 'size': 9007199254740992},
      );
      expect(r.status, HttpStatus.insufficientStorage);
    });

    test('uploads are private to their session', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      final other = await h.pair();
      final r = await h.send('GET', '/api/uploads/${u['id']}', cookie: other);
      expect(r.status, 404);
      expect(
        (await h.chunk(other, u['id'] as String, 0, bytesOf(10))).status,
        404,
      );
    });

    test('sender cancel deletes partial data', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      final id = u['id'] as String;
      await h.chunk(cookie, id, 0, bytesOf(5));
      final r = await h.send('DELETE', '/api/uploads/$id', cookie: cookie);
      expect(r.json['state'], 'failed');
      expect(
        (await h.chunk(cookie, id, 5, bytesOf(5))).status,
        HttpStatus.gone,
      );
      final partial = Directory(
        '${h.dir.path}/out/${DesktopStorage.partialFolderName}',
      );
      expect(partial.listSync(), isEmpty);
    });

    test('receiver cancel', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      await h.server.cancelUpload(u['id'] as String);
      expect(
        (await h.chunk(cookie, u['id'] as String, 0, bytesOf(10))).status,
        HttpStatus.gone,
      );
    });

    test('limits active uploads per session', () async {
      await h.close();
      h = await Harness.start(
        limits: const Limits(maxActiveUploadsPerSession: 2),
      );
      cookie = await h.pair();
      await h.init(cookie, 'a', 5);
      await h.init(cookie, 'b', 5);
      final r = await h.send(
        'POST',
        '/api/uploads',
        cookie: cookie,
        body: {'name': 'c', 'size': 5},
      );
      expect(r.status, 429);
    });

    test('disconnect fails active uploads', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      final id = h.events.whereType<DeviceConnected>().single.sessionId;
      await h.server.disconnect(id);
      await pumpEventQueue();
      expect(h.events.whereType<UploadFailed>().single.uploadId, u['id']);
    });
  });

  test('rate limit on control requests', () async {
    await h.close();
    h = await Harness.start(
      limits: const Limits(rateBurst: 3, rateRefillPerSecond: 0.001),
    );
    final cookie = await h.pair();
    for (var i = 0; i < 3; i++) {
      expect((await h.send('GET', '/api/hello', cookie: cookie)).status, 200);
    }
    expect((await h.send('GET', '/api/hello', cookie: cookie)).status, 429);
  });

  group('presence', () {
    late DateTime now;
    late String cookie;

    setUp(() async {
      await h.close();
      now = DateTime(2026, 1, 1, 12);
      h = await Harness.start(clock: () => now);
      cookie = await h.pair();
    });

    List<DevicePresence> presence() =>
        h.events.whereType<DevicePresence>().toList();

    test('hello tells the client how often to ping', () async {
      final r = await h.send('GET', '/api/hello', cookie: cookie);
      expect((r.json['limits'] as Map)['pingMs'], 5000);
    });

    test('offline after missed pings, online again on ping', () async {
      now = now.add(const Duration(seconds: 14));
      h.server.checkPresence();
      expect(presence(), isEmpty);

      now = now.add(const Duration(seconds: 1)); // 15 s silent
      h.server.checkPresence();
      await pumpEventQueue();
      expect(presence().single.online, isFalse);

      final r = await h.send('POST', '/api/ping', cookie: cookie);
      expect(r.status, 200);
      await pumpEventQueue();
      expect(presence().map((e) => e.online), [false, true]);
    });

    test('pings keep the device online', () async {
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(seconds: 5));
        await h.send('POST', '/api/ping', cookie: cookie);
        h.server.checkPresence();
      }
      await pumpEventQueue();
      expect(presence(), isEmpty);
    });

    test('away marks offline at once, without a flicker', () async {
      await h.send('POST', '/api/away', cookie: cookie);
      await pumpEventQueue();
      expect(presence().map((e) => e.online), [false]);
      // Already offline: a second away reports nothing.
      await h.send('POST', '/api/away', cookie: cookie);
      await pumpEventQueue();
      expect(presence(), hasLength(1));
      // Still paired: any request brings it back.
      expect((await h.send('GET', '/api/hello', cookie: cookie)).status, 200);
      await pumpEventQueue();
      expect(presence().map((e) => e.online), [false, true]);
    });

    test('upload data counts as contact', () async {
      final u = await h.init(cookie, 'a.bin', 10);
      now = now.add(const Duration(seconds: 14));
      await h.chunk(cookie, u['id'] as String, 0, bytesOf(5));
      now = now.add(const Duration(seconds: 14));
      h.server.checkPresence();
      await pumpEventQueue();
      expect(presence(), isEmpty);
    });
  });
}
