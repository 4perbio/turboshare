import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../storage/storage.dart';
import 'events.dart';
import 'limits.dart';
import 'sanitize.dart';
import 'sessions.dart';
import 'uploads.dart';

/// Loads a bundled web asset by file name, or returns null if missing.
typedef AssetLoader = Future<List<int>?> Function(String name);

/// Lists the IPv4 addresses this machine answers on.
typedef AddressLister = Future<Set<String>> Function();

const _cookieName = 'ts_sid';
const _csrfHeader = 'x-turboshare';

/// Bytes of an oversized body read and discarded before answering 413.
const _drainAllowance = 1024 * 1024;
final _tokenRoute = RegExp(r'^/p/([0-9a-f]{32})$');
final _uploadRoute = RegExp(r'^/api/uploads/([0-9a-f]{32})$');

const _assets = <String, (String, String)>{
  '/': ('index.html', 'text/html; charset=utf-8'),
  '/app.js': ('app.js', 'text/javascript; charset=utf-8'),
  '/styles.css': ('styles.css', 'text/css; charset=utf-8'),
  '/icon.svg': ('icon.svg', 'image/svg+xml'),
};

/// Status-carrying failure that becomes a JSON error response.
class _HttpError implements Exception {
  _HttpError(this.status, this.code, [this.extra = const {}]);
  final int status;
  final String code;
  final Map<String, Object?> extra;
}

/// The embedded HTTP server: serves the sender web app, pairs devices by
/// one-time token, and receives text and files.
///
/// Every request is treated as hostile: identity, size, rate, names and
/// offsets are checked here regardless of what the web app does.
class TurboServer {
  TurboServer({
    required this.storage,
    required AssetLoader assets,
    this.limits = const Limits(),
    this.preferredPort = 53530,
    this.receiverName = 'TurboShare',
    AddressLister? addressLister,
    Clock? clock,
  }) : _loadAsset = assets,
       _listAddresses = addressLister ?? localIPv4Addresses,
       _clock = clock ?? DateTime.now {
    sessions = SessionManager(limits: limits, clock: _clock);
    sessions.onTokenChanged = (t) => _emit(TokenChanged(t));
  }

  final ReceiveStorage storage;
  final Limits limits;
  final int preferredPort;
  final String receiverName;
  final AssetLoader _loadAsset;
  final AddressLister _listAddresses;
  final Clock _clock;

  late final SessionManager sessions;
  final Map<String, Upload> _uploads = {};
  final Map<String, List<int>> _assetCache = {};
  final _events = StreamController<ServerEvent>.broadcast();

  HttpServer? _server;
  Timer? _sweepTimer;
  Timer? _presenceTimer;
  Set<String> _knownAddresses = {};
  DateTime _addressesAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Serializes finalization so name-collision checks cannot race.
  Future<void> _finalizeQueue = Future.value();

  Stream<ServerEvent> get events => _events.stream;
  int get port => _server?.port ?? 0;
  String get currentToken => sessions.currentToken;
  bool get isRunning => _server != null;

  String pairingUrl(String host) => 'http://$host:$port/p/$currentToken';

  /// Binds on all IPv4 interfaces. Falls back to an OS-chosen port when
  /// [preferredPort] is taken.
  Future<void> start({InternetAddress? address}) async {
    if (_server != null) return;
    final bindTo = address ?? InternetAddress.anyIPv4;
    HttpServer server;
    try {
      server = await HttpServer.bind(bindTo, preferredPort);
    } on SocketException {
      server = await HttpServer.bind(bindTo, 0);
    }
    server.defaultResponseHeaders.clear();
    server.serverHeader = null;
    server.autoCompress = false;
    server.idleTimeout = const Duration(seconds: 60);
    _server = server;
    await storage.purgePartials();
    await _refreshAddresses(force: true);
    server.listen(_handle, onError: (_) {});
    _sweepTimer = Timer.periodic(const Duration(seconds: 30), (_) => sweep());
    _presenceTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => checkPresence(),
    );
  }

  Future<void> stop() async {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    _presenceTimer?.cancel();
    _presenceTimer = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
    for (final u in _uploads.values.toList()) {
      if (u.state == UploadState.active) await _fail(u, 'Receiver stopped');
    }
    _uploads.clear();
    for (final s in sessions.sessions.toList()) {
      sessions.remove(s.id);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _events.close();
  }

  /// Replaces the QR code (receiver asked for a new one).
  void newPairingCode() => sessions.rotateToken();

  /// Disconnects a device by its public session id.
  Future<void> disconnect(String sessionPublicId) async {
    final s = sessions.byPublicId(sessionPublicId);
    if (s == null) return;
    await _closeSession(s, 'Disconnected by receiver');
  }

  /// Cancels an upload from the receiver side.
  Future<void> cancelUpload(String uploadId) async {
    final u = _uploads[uploadId];
    if (u != null && u.state == UploadState.active) {
      await _fail(u, 'Cancelled by receiver');
    }
  }

  /// Expires idle tokens, sessions and uploads. Runs periodically.
  /// Marks devices that missed their pings as offline. Runs every second.
  void checkPresence() {
    final now = _clock();
    for (final s in sessions.sessions) {
      if (s.online && now.difference(s.lastSeen) >= limits.presenceTimeout) {
        _setOnline(s, false);
      }
    }
  }

  /// Records contact from [s] (any request, or upload data arriving).
  void _seen(Session s) {
    s.lastSeen = _clock();
    if (!s.online) _setOnline(s, true);
  }

  void _setOnline(Session s, bool online) {
    if (s.online == online) return;
    s.online = online;
    _emit(DevicePresence(s.publicId, online: online, lastSeen: s.lastSeen));
  }

  Future<void> sweep() async {
    for (final s in sessions.sweep()) {
      await _closeSession(s, 'Timed out', alreadyRemoved: true);
    }
    final now = _clock();
    for (final u in _uploads.values.toList()) {
      if (u.state == UploadState.active) {
        if (!u.busy &&
            now.difference(u.lastActivity) >= limits.uploadIdleTimeout) {
          await _fail(u, 'Timed out');
        }
      } else if (u.finishedAt != null &&
          now.difference(u.finishedAt!) >= limits.finishedUploadRetention) {
        _uploads.remove(u.id);
      }
    }
  }

  Future<void> _closeSession(
    Session s,
    String reason, {
    bool alreadyRemoved = false,
  }) async {
    if (!alreadyRemoved) sessions.remove(s.id);
    for (final u in _uploads.values.toList()) {
      if (identical(u.session, s) && u.state == UploadState.active) {
        await _fail(u, reason);
      }
    }
    _emit(DeviceDisconnected(s.publicId, reason));
  }

  void _emit(ServerEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  // ---------------------------------------------------------------------
  // Request handling

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      _securityHeaders(res);
      if (!await _hostAllowed(req)) {
        throw _HttpError(HttpStatus.forbidden, 'bad_host');
      }
      final path = req.uri.path;
      if (path.startsWith('/api/')) {
        await _handleApi(req, path);
        return;
      }
      if (req.method != 'GET' && req.method != 'HEAD') {
        throw _HttpError(HttpStatus.methodNotAllowed, 'method');
      }
      final pairMatch = _tokenRoute.firstMatch(path);
      if (pairMatch != null) {
        await _handlePair(req, pairMatch.group(1)!);
        return;
      }
      if (path.startsWith('/p/')) {
        await _sendAsset(
          res,
          'used.html',
          'text/html; charset=utf-8',
          status: HttpStatus.gone,
        );
        return;
      }
      final asset = _assets[path];
      if (asset == null) throw _HttpError(HttpStatus.notFound, 'not_found');
      await _sendAsset(res, asset.$1, asset.$2);
    } on _HttpError catch (e) {
      await _sendJson(res, e.status, {
        'error': e.code,
        ...e.extra,
      }, closeConnection: true);
    } catch (_) {
      await _sendJson(res, HttpStatus.internalServerError, {
        'error': 'server',
      }, closeConnection: true);
    }
  }

  void _securityHeaders(HttpResponse res) {
    final h = res.headers;
    h.set(
      'Content-Security-Policy',
      "default-src 'self'; img-src 'self' data:; style-src 'self'; "
          "script-src 'self'; connect-src 'self'; frame-ancestors 'none'; "
          "base-uri 'none'; form-action 'none'",
    );
    h.set('X-Content-Type-Options', 'nosniff');
    h.set('X-Frame-Options', 'DENY');
    h.set('Referrer-Policy', 'no-referrer');
    h.set('Cache-Control', 'no-store');
    h.set('Cross-Origin-Resource-Policy', 'same-origin');
  }

  /// Only IP-literal Host headers of this machine on our port are served,
  /// which defeats DNS rebinding.
  Future<bool> _hostAllowed(HttpRequest req) async {
    final raw = req.headers.value(HttpHeaders.hostHeader);
    if (raw == null) return false;
    final idx = raw.lastIndexOf(':');
    if (idx <= 0) return false;
    final host = raw.substring(0, idx).toLowerCase();
    if (raw.substring(idx + 1) != '$port') return false;
    if (host == 'localhost' || host == '127.0.0.1') return true;
    if (_knownAddresses.contains(host)) return true;
    await _refreshAddresses();
    return _knownAddresses.contains(host);
  }

  Future<void> _refreshAddresses({bool force = false}) async {
    final now = _clock();
    if (!force && now.difference(_addressesAt) < const Duration(seconds: 2)) {
      return;
    }
    _addressesAt = now;
    try {
      _knownAddresses = await _listAddresses();
    } catch (_) {
      // Keep the previous set.
    }
  }

  Future<void> _handlePair(HttpRequest req, String token) async {
    final res = req.response;
    final existing = sessions.lookup(_sessionCookie(req));
    if (existing != null) {
      _redirect(res, '/');
      await res.close();
      return;
    }
    final session = sessions.pair(
      token,
      deviceName: describeUserAgent(req.headers.value('user-agent')),
      remoteAddress: req.connectionInfo?.remoteAddress.address,
    );
    if (session == null) {
      await _sendAsset(
        res,
        'used.html',
        'text/html; charset=utf-8',
        status: HttpStatus.gone,
      );
      return;
    }
    res.headers.add(
      'Set-Cookie',
      '$_cookieName=${session.id}; Path=/; HttpOnly; SameSite=Strict',
    );
    _redirect(res, '/');
    await res.close();
    _emit(
      DeviceConnected(
        sessionId: session.publicId,
        deviceName: session.deviceName,
        remoteAddress: session.remoteAddress,
        at: session.connectedAt,
      ),
    );
  }

  void _redirect(HttpResponse res, String location) {
    res.statusCode = HttpStatus.seeOther;
    res.headers.set(HttpHeaders.locationHeader, location);
    res.contentLength = 0;
  }

  Future<void> _handleApi(HttpRequest req, String path) async {
    // Custom header: forces a CORS preflight we never answer, so other
    // origins cannot send requests (CSRF).
    if (req.headers.value(_csrfHeader) != '1') {
      throw _HttpError(HttpStatus.forbidden, 'csrf');
    }
    final session = sessions.lookup(_sessionCookie(req));
    if (session == null) {
      throw _HttpError(HttpStatus.unauthorized, 'not_paired');
    }
    // "away" must not briefly mark an offline device online first.
    if (path != '/api/away') _seen(session);
    final uploadMatch = _uploadRoute.firstMatch(path);
    final isChunk = uploadMatch != null && req.method == 'PUT';
    // Chunk data is bounded by bytes, not by request count.
    if (!isChunk && !session.tryConsume(_clock(), limits)) {
      throw _HttpError(HttpStatus.tooManyRequests, 'rate_limited');
    }

    switch ((req.method, path)) {
      case ('GET', '/api/hello'):
        await _sendJson(req.response, HttpStatus.ok, {
          'receiver': receiverName,
          'device': session.deviceName,
          'limits': {
            'maxTextBytes': limits.maxTextBytes,
            'chunkBytes': limits.clientChunkBytes,
            'maxParallel': limits.maxActiveUploadsPerSession.clamp(1, 3),
            'pingMs': limits.pingInterval.inMilliseconds,
          },
        });
        return;
      case ('POST', '/api/ping'):
        // Presence was already recorded above; this is just the heartbeat.
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      case ('POST', '/api/away'):
        // Page closed or hidden: offline now, but still paired.
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        _setOnline(session, false);
        return;
      case ('POST', '/api/text'):
        await _handleText(req, session);
        return;
      case ('POST', '/api/uploads'):
        await _handleUploadInit(req, session);
        return;
      case ('POST', '/api/bye'):
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        await _closeSession(session, 'Device left');
        return;
    }
    if (uploadMatch != null) {
      final u = _uploads[uploadMatch.group(1)!];
      // Another session's upload is indistinguishable from a missing one.
      if (u == null || !identical(u.session, session)) {
        throw _HttpError(HttpStatus.notFound, 'unknown_upload');
      }
      switch (req.method) {
        case 'GET':
          await _sendJson(req.response, HttpStatus.ok, u.toJson());
          return;
        case 'PUT':
          await _handleChunk(req, u);
          return;
        case 'DELETE':
          if (u.state == UploadState.active) {
            await _fail(u, 'Cancelled by sender');
          }
          await _sendJson(req.response, HttpStatus.ok, u.toJson());
          return;
      }
    }
    throw _HttpError(HttpStatus.notFound, 'not_found');
  }

  String? _sessionCookie(HttpRequest req) {
    // Parsed by hand: malformed cookies from other apps must not throw.
    for (final header in req.headers[HttpHeaders.cookieHeader] ?? const []) {
      for (final part in header.split(';')) {
        final kv = part.trim();
        if (kv.startsWith('$_cookieName=')) {
          return kv.substring(_cookieName.length + 1);
        }
      }
    }
    return null;
  }

  /// Reads a body of at most [max] bytes, or throws 413 without reading
  /// further.
  Future<Uint8List> _readLimited(HttpRequest req, int max) async {
    if (req.contentLength > max) {
      throw _HttpError(HttpStatus.requestEntityTooLarge, 'too_large', {
        'max': max,
      });
    }
    final builder = BytesBuilder(copy: false);
    var overflow = false;
    var discarded = 0;
    await for (final chunk in req) {
      if (overflow) {
        // Drain a little so a well-behaved client receives the 413
        // instead of a connection reset; give up on abusive bodies.
        discarded += chunk.length;
        if (discarded > _drainAllowance) break;
        continue;
      }
      if (builder.length + chunk.length > max) {
        overflow = true;
        continue;
      }
      builder.add(chunk);
    }
    if (overflow) {
      throw _HttpError(HttpStatus.requestEntityTooLarge, 'too_large', {
        'max': max,
      });
    }
    return builder.takeBytes();
  }

  Future<void> _handleText(HttpRequest req, Session session) async {
    final bytes = await _readLimited(req, limits.maxTextBytes);
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw _HttpError(HttpStatus.badRequest, 'invalid_utf8');
    }
    if (text.startsWith('﻿')) text = text.substring(1);
    if (text.trim().isEmpty) throw _HttpError(HttpStatus.badRequest, 'empty');
    await _sendJson(req.response, HttpStatus.ok, {'ok': true});
    _emit(
      TextReceived(
        sessionId: session.publicId,
        deviceName: session.deviceName,
        text: text,
        at: _clock(),
      ),
    );
  }

  Future<void> _handleUploadInit(HttpRequest req, Session session) async {
    final body = await _readLimited(req, limits.maxJsonBytes);
    Object? json;
    try {
      json = jsonDecode(utf8.decode(body));
    } on FormatException {
      throw _HttpError(HttpStatus.badRequest, 'invalid_json');
    }
    if (json is! Map) throw _HttpError(HttpStatus.badRequest, 'invalid_json');
    final rawName = json['name'];
    final size = json['size'];
    if (rawName is! String ||
        rawName.isEmpty ||
        rawName.length > limits.maxRawFileNameChars) {
      throw _HttpError(HttpStatus.badRequest, 'invalid_name');
    }
    // 2^53: the largest size a browser can describe exactly.
    if (size is! int || size < 0 || size > 9007199254740992) {
      throw _HttpError(HttpStatus.badRequest, 'invalid_size');
    }
    final name = sanitizeFileName(rawName, maxBytes: limits.maxFileNameBytes);

    final now = _clock();
    final mine = _uploads.values
        .where(
          (u) => identical(u.session, session) && u.state == UploadState.active,
        )
        .toList();
    if (mine.length >= limits.maxActiveUploadsPerSession) {
      // Abandoned uploads (e.g. after a page reload) make room.
      for (final u in mine) {
        if (!u.busy &&
            now.difference(u.lastActivity) >= limits.staleUploadAfter) {
          await _fail(u, 'Abandoned by sender');
        }
      }
      final still = _uploads.values.where(
        (u) => identical(u.session, session) && u.state == UploadState.active,
      );
      if (still.length >= limits.maxActiveUploadsPerSession) {
        throw _HttpError(HttpStatus.tooManyRequests, 'too_many_uploads');
      }
    }

    final free = await storage.freeBytes();
    if (free != null) {
      var reserved = 0;
      for (final u in _uploads.values) {
        if (u.state == UploadState.active) reserved += u.remaining;
      }
      final needed =
          size * storage.finalizeCopies +
          reserved +
          limits.diskSpaceMarginBytes;
      if (needed > free) {
        throw _HttpError(HttpStatus.insufficientStorage, 'disk_full');
      }
    }

    final id = randomHex(16);
    final dir = await storage.partialDir();
    final part = File('${dir.path}${Platform.pathSeparator}$id.part');
    await part.create(exclusive: true);
    final upload = Upload(
      id: id,
      session: session,
      fileName: name,
      size: size,
      part: part,
      now: now,
    );
    _uploads[id] = upload;
    _emit(
      UploadStarted(
        uploadId: id,
        sessionId: session.publicId,
        deviceName: session.deviceName,
        fileName: name,
        size: size,
        at: now,
      ),
    );
    if (size == 0) await _finalize(upload);
    await _sendJson(req.response, HttpStatus.created, upload.toJson());
  }

  Future<void> _handleChunk(HttpRequest req, Upload u) async {
    final res = req.response;
    if (u.state == UploadState.done) {
      await _sendJson(res, HttpStatus.ok, u.toJson(), closeConnection: true);
      return;
    }
    if (u.state == UploadState.failed) {
      throw _HttpError(HttpStatus.gone, 'upload_failed', {
        'message': u.failure,
      });
    }
    final offset = int.tryParse(req.uri.queryParameters['offset'] ?? '');
    if (offset == null) throw _HttpError(HttpStatus.badRequest, 'offset');
    if (u.busy) {
      throw _HttpError(HttpStatus.conflict, 'busy', {'offset': u.received});
    }
    if (offset != u.received) {
      throw _HttpError(HttpStatus.conflict, 'offset', {'offset': u.received});
    }
    final declared = req.contentLength;
    if (declared > limits.maxChunkBytes) {
      throw _HttpError(HttpStatus.requestEntityTooLarge, 'chunk_too_large', {
        'max': limits.maxChunkBytes,
      });
    }
    if (declared >= 0 && offset + declared > u.size) {
      await _fail(u, 'Sent more data than declared');
      throw _HttpError(HttpStatus.requestEntityTooLarge, 'beyond_size');
    }

    u.busy = true;
    RandomAccessFile? raf;
    var written = 0;
    _HttpError? error;
    var clientGone = false;
    try {
      raf = await u.part.open(mode: FileMode.append);
      await raf.truncate(offset);
      await raf.setPosition(offset);
      await for (final data in req) {
        if (u.cancelRequested) break;
        if (written + data.length > limits.maxChunkBytes) {
          error = _HttpError(
            HttpStatus.requestEntityTooLarge,
            'chunk_too_large',
            {'max': limits.maxChunkBytes},
          );
          break;
        }
        if (offset + written + data.length > u.size) {
          error = _HttpError(HttpStatus.requestEntityTooLarge, 'beyond_size');
          break;
        }
        await raf.writeFrom(data);
        written += data.length;
        u.received = offset + written;
        final now = _clock();
        u.lastActivity = now;
        // A long chunk must not make a busy device look offline.
        _seen(u.session);
        if (now.difference(u.lastProgressEvent).inMilliseconds >= 200) {
          u.lastProgressEvent = now;
          _emit(UploadProgress(u.id, u.received));
        }
      }
    } on FileSystemException {
      error = _HttpError(HttpStatus.insufficientStorage, 'write_failed');
    } on HttpException {
      // Connection dropped mid-chunk; the bytes written so far are a
      // valid prefix, so the client can resume from u.received.
      clientGone = true;
    } on SocketException {
      clientGone = true;
    } finally {
      try {
        await raf?.close();
      } on FileSystemException {
        // Ignore: the file is deleted below if it is broken.
      }
      u.busy = false;
    }

    if (u.cancelRequested) {
      await _deletePart(u);
      throw _HttpError(HttpStatus.gone, 'upload_failed', {
        'message': u.failure,
      });
    }
    if (error != null) {
      await _fail(
        u,
        error.code == 'write_failed'
            ? 'Could not write to disk'
            : 'Sent more data than allowed',
      );
      throw error;
    }
    if (clientGone) {
      unawaited(res.close().then((_) {}, onError: (_) {}));
      return;
    }

    _emit(UploadProgress(u.id, u.received));
    if (u.received == u.size) await _finalize(u);
    await _sendJson(res, HttpStatus.ok, u.toJson());
  }

  Future<void> _finalize(Upload u) {
    final done = _finalizeQueue.then((_) async {
      try {
        final saved = await storage.finalize(u.part, u.fileName);
        u.state = UploadState.done;
        u.savedName = saved.name;
        u.finishedAt = _clock();
        _emit(UploadFinished(u.id, saved));
      } catch (_) {
        await _fail(u, 'Could not save the file');
        throw _HttpError(HttpStatus.internalServerError, 'save_failed');
      }
    });
    _finalizeQueue = done.catchError((_) {});
    return done;
  }

  Future<void> _fail(Upload u, String reason) async {
    if (u.state != UploadState.active) return;
    u.state = UploadState.failed;
    u.failure = reason;
    u.finishedAt = _clock();
    if (u.busy) {
      // The writing request deletes the file when it notices.
      u.cancelRequested = true;
    } else {
      await _deletePart(u);
    }
    _emit(UploadFailed(u.id, reason));
  }

  Future<void> _deletePart(Upload u) async {
    try {
      if (await u.part.exists()) await u.part.delete();
    } on FileSystemException {
      // Purged on next start.
    }
  }

  Future<void> _sendAsset(
    HttpResponse res,
    String name,
    String contentType, {
    int status = HttpStatus.ok,
  }) async {
    var bytes = _assetCache[name];
    if (bytes == null) {
      bytes = await _loadAsset(name);
      if (bytes == null) throw _HttpError(HttpStatus.notFound, 'not_found');
      _assetCache[name] = bytes;
    }
    res.statusCode = status;
    res.headers.set(HttpHeaders.contentTypeHeader, contentType);
    res.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }

  Future<void> _sendJson(
    HttpResponse res,
    int status,
    Map<String, Object?> body, {
    bool closeConnection = false,
  }) async {
    try {
      final bytes = utf8.encode(jsonEncode(body));
      res.statusCode = status;
      if (closeConnection) res.persistentConnection = false;
      res.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      res.contentLength = bytes.length;
      res.add(bytes);
      await res.close();
    } catch (_) {
      // Headers already sent or client gone.
    }
  }
}

/// Non-loopback IPv4 addresses of this machine.
Future<Set<String>> localIPv4Addresses() async {
  final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return {
    for (final i in list)
      for (final a in i.addresses) a.address,
  };
}
