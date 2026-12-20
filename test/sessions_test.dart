import 'package:flutter_test/flutter_test.dart';
import 'package:turboshare/server/limits.dart';
import 'package:turboshare/server/sessions.dart';

void main() {
  late DateTime now;
  late SessionManager m;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    m = SessionManager(limits: const Limits(), clock: () => now);
  });

  test('token is 128-bit hex', () {
    expect(m.currentToken, matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  test('a token works exactly once and is replaced', () {
    final t = m.currentToken;
    final s = m.pair(t);
    expect(s, isNotNull);
    expect(s!.id, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(m.currentToken, isNot(t));
    expect(m.pair(t), isNull);
    expect(m.lookup(s.id), same(s));
  });

  test('wrong token is rejected and does not rotate', () {
    final t = m.currentToken;
    expect(m.pair('0' * 32), isNull);
    expect(m.currentToken, t);
  });

  test('token expires', () {
    final t = m.currentToken;
    now = now.add(const Duration(minutes: 10));
    expect(m.pair(t), isNull);
    expect(m.currentToken, isNot(t));
  });

  test('sweep rotates an old token', () {
    final t = m.currentToken;
    now = now.add(const Duration(minutes: 11));
    m.sweep();
    expect(m.currentToken, isNot(t));
  });

  test('token change is reported', () {
    final seen = <String>[];
    m.onTokenChanged = seen.add;
    m.rotateToken();
    expect(seen, [m.currentToken]);
  });

  test('idle sessions expire through sweep', () {
    final s = m.pair(m.currentToken)!;
    now = now.add(const Duration(hours: 1));
    expect(m.lookup(s.id), isNotNull); // refreshes lastSeen
    now = now.add(const Duration(hours: 2));
    expect(m.lookup(s.id), isNull);
    expect(m.sweep().map((e) => e.id), [s.id]);
    expect(m.sessions, isEmpty);
  });

  test('several sessions can coexist', () {
    final a = m.pair(m.currentToken)!;
    final b = m.pair(m.currentToken)!;
    expect(m.sessions.length, 2);
    expect(m.byPublicId(a.publicId), same(a));
    expect(m.byPublicId(b.publicId), same(b));
  });

  test('rate limit bucket', () {
    final s = m.pair(m.currentToken)!;
    const limits = Limits(rateBurst: 3, rateRefillPerSecond: 1);
    expect(s.tryConsume(now, limits), isTrue);
    expect(s.tryConsume(now, limits), isTrue);
    expect(s.tryConsume(now, limits), isTrue);
    expect(s.tryConsume(now, limits), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(s.tryConsume(now, limits), isTrue);
    expect(s.tryConsume(now, limits), isFalse);
  });
}
