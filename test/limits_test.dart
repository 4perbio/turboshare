import 'package:flutter_test/flutter_test.dart';
import 'package:turboshare/server/limits.dart';

/// Relations between limits that other code silently depends on.
void main() {
  const l = Limits();

  test('client chunks fit the server chunk limit', () {
    expect(l.clientChunkBytes, lessThanOrEqualTo(l.maxChunkBytes));
    expect(l.clientChunkBytes, greaterThan(0));
  });

  test('presence tolerates at least two missed pings', () {
    expect(
      l.presenceTimeout.inMilliseconds,
      greaterThanOrEqualTo(l.pingInterval.inMilliseconds * 3),
    );
  });

  test('pings do not exhaust the rate limit', () {
    final pingsPerSecond = 1000 / l.pingInterval.inMilliseconds;
    expect(pingsPerSecond, lessThan(l.rateRefillPerSecond));
  });

  test('sessions outlive presence and uploads', () {
    expect(l.sessionIdleTimeout, greaterThan(l.presenceTimeout));
    expect(l.sessionIdleTimeout, greaterThan(l.uploadIdleTimeout));
    expect(l.uploadIdleTimeout, greaterThan(l.staleUploadAfter));
  });

  test('the web app gets at most as many parallel uploads as allowed', () {
    expect(l.maxActiveUploadsPerSession, greaterThanOrEqualTo(3));
  });
}
