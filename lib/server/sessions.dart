import 'dart:math';

import 'limits.dart';

typedef Clock = DateTime Function();

final Random _secure = Random.secure();

/// Random hex string with [bytes] bytes of entropy.
String randomHex(int bytes) {
  final sb = StringBuffer();
  for (var i = 0; i < bytes; i++) {
    sb.write(_secure.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// A paired sender device.
class Session {
  Session({
    required this.id,
    required this.deviceName,
    required this.remoteAddress,
    required this.connectedAt,
    required double rateBurst,
  }) : lastSeen = connectedAt,
       _tokens = rateBurst,
       _tokensAt = connectedAt;

  /// Secret cookie value. Never shown in the UI or logs.
  final String id;

  /// Public id used by the UI to refer to this session.
  final String publicId = randomHex(8);
  final String deviceName;
  final String remoteAddress;
  final DateTime connectedAt;
  DateTime lastSeen;

  /// Whether the device has been heard from within the presence timeout.
  /// Maintained by the server, which reports changes.
  bool online = true;

  double _tokens;
  DateTime _tokensAt;

  /// Token-bucket rate limit for control requests.
  bool tryConsume(DateTime now, Limits limits) {
    final elapsed = now.difference(_tokensAt).inMicroseconds / 1e6;
    _tokensAt = now;
    _tokens = min(
      limits.rateBurst.toDouble(),
      _tokens + elapsed * limits.rateRefillPerSecond,
    );
    if (_tokens < 1) return false;
    _tokens -= 1;
    return true;
  }
}

/// One-time pairing tokens and the sessions they create.
///
/// Exactly one pairing token is valid at any time. It is consumed by the
/// first device that opens it, and replaced on consumption or expiry.
/// Several sessions may exist at once, which keeps a future collaborative
/// mode additive.
class SessionManager {
  SessionManager({required this.limits, Clock? clock})
    : _clock = clock ?? DateTime.now {
    _rotate();
  }

  final Limits limits;
  final Clock _clock;
  final Map<String, Session> _sessions = {};

  late String _token;
  late DateTime _tokenCreated;

  /// Called whenever the pairing token changes.
  void Function(String token)? onTokenChanged;

  String get currentToken => _token;
  Iterable<Session> get sessions => _sessions.values;

  void _rotate() {
    _token = randomHex(16);
    _tokenCreated = _clock();
    onTokenChanged?.call(_token);
  }

  /// Replaces the pairing token (e.g. receiver pressed "new code").
  void rotateToken() => _rotate();

  /// Consumes [token] and creates a session, or returns null when the
  /// token is not the current one or has expired.
  Session? pair(String token, {String? deviceName, String? remoteAddress}) {
    final now = _clock();
    if (now.difference(_tokenCreated) >= limits.tokenLifetime) {
      _rotate();
      return null;
    }
    if (!_constantTimeEquals(token, _token)) return null;
    final session = Session(
      id: randomHex(32),
      deviceName: deviceName ?? 'Unknown device',
      remoteAddress: remoteAddress ?? '',
      connectedAt: now,
      rateBurst: limits.rateBurst.toDouble(),
    );
    _sessions[session.id] = session;
    _rotate();
    return session;
  }

  /// Finds the session for a cookie value and marks it as seen.
  Session? lookup(String? id) {
    if (id == null) return null;
    final s = _sessions[id];
    if (s == null) return null;
    final now = _clock();
    // Expired sessions are removed (and reported) by [sweep].
    if (now.difference(s.lastSeen) >= limits.sessionIdleTimeout) return null;
    s.lastSeen = now;
    return s;
  }

  Session? byPublicId(String publicId) {
    for (final s in _sessions.values) {
      if (s.publicId == publicId) return s;
    }
    return null;
  }

  Session? remove(String id) => _sessions.remove(id);

  /// Rotates an expired token and returns sessions that timed out
  /// (already removed).
  List<Session> sweep() {
    final now = _clock();
    if (now.difference(_tokenCreated) >= limits.tokenLifetime) _rotate();
    final expired = _sessions.values
        .where((s) => now.difference(s.lastSeen) >= limits.sessionIdleTimeout)
        .toList();
    for (final s in expired) {
      _sessions.remove(s.id);
    }
    return expired;
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
