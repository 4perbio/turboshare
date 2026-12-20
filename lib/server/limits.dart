/// Every limit the receiver enforces, in one place.
///
/// The sender web app is never trusted: it learns these values from
/// `/api/hello` only to give a nicer experience, while the server checks
/// every one of them itself.
class Limits {
  const Limits({
    this.maxTextBytes = 64 * 1024,
    this.maxJsonBytes = 4 * 1024,
    this.maxChunkBytes = 16 * 1024 * 1024,
    this.clientChunkBytes = 8 * 1024 * 1024,
    this.maxActiveUploadsPerSession = 4,
    this.maxFileNameBytes = 180,
    this.maxRawFileNameChars = 1024,
    this.maxTextHistory = 200,
    this.diskSpaceMarginBytes = 500 * 1024 * 1024,
    this.tokenLifetime = const Duration(minutes: 10),
    this.sessionIdleTimeout = const Duration(hours: 2),
    this.uploadIdleTimeout = const Duration(minutes: 10),
    this.staleUploadAfter = const Duration(seconds: 60),
    this.finishedUploadRetention = const Duration(minutes: 10),
    this.pingInterval = const Duration(seconds: 5),
    this.presenceTimeout = const Duration(seconds: 15),
    this.rateBurst = 500,
    this.rateRefillPerSecond = 50,
  });

  /// Largest text accepted by `POST /api/text`, in UTF-8 bytes.
  final int maxTextBytes;

  /// Largest JSON control body (upload init).
  final int maxJsonBytes;

  /// Largest body of a single upload chunk.
  final int maxChunkBytes;

  /// Chunk size the web app is asked to use (must be <= [maxChunkBytes]).
  final int clientChunkBytes;

  /// Uploads of one session that may be in progress at the same time.
  final int maxActiveUploadsPerSession;

  /// Longest stored file name, in UTF-8 bytes.
  final int maxFileNameBytes;

  /// Longest file name accepted from the client before sanitizing.
  final int maxRawFileNameChars;

  /// Texts kept in the receiver's history.
  final int maxTextHistory;

  /// Free space that must remain on disk after all accepted uploads.
  final int diskSpaceMarginBytes;

  /// An unused QR token is replaced after this long.
  final Duration tokenLifetime;

  /// A session with no request for this long is closed.
  final Duration sessionIdleTimeout;

  /// An upload with no data for this long is abandoned and deleted.
  final Duration uploadIdleTimeout;

  /// An upload idle this long no longer counts against the active limit.
  final Duration staleUploadAfter;

  /// How long a finished upload's status stays queryable (for retries).
  final Duration finishedUploadRetention;

  /// How often the web app is asked to ping while open.
  final Duration pingInterval;

  /// A device not heard from for this long is shown as offline
  /// (three missed pings by default). Its session stays valid.
  final Duration presenceTimeout;

  /// Control requests (everything except chunk data) per session:
  /// token bucket capacity and refill rate.
  final int rateBurst;
  final double rateRefillPerSecond;
}
