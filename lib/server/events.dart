import '../storage/storage.dart';

/// Everything the receiver UI needs to know about, emitted by the server.
sealed class ServerEvent {
  const ServerEvent();
}

class TokenChanged extends ServerEvent {
  const TokenChanged(this.token);
  final String token;
}

class DeviceConnected extends ServerEvent {
  const DeviceConnected({
    required this.sessionId,
    required this.deviceName,
    required this.remoteAddress,
    required this.at,
  });
  final String sessionId;
  final String deviceName;
  final String remoteAddress;
  final DateTime at;
}

class DeviceDisconnected extends ServerEvent {
  const DeviceDisconnected(this.sessionId, this.reason);
  final String sessionId;
  final String reason;
}

/// A paired device came online or went offline (missed pings or left the
/// page). Offline devices stay paired and come back online on contact.
class DevicePresence extends ServerEvent {
  const DevicePresence(
    this.sessionId, {
    required this.online,
    required this.lastSeen,
  });
  final String sessionId;
  final bool online;
  final DateTime lastSeen;
}

class TextReceived extends ServerEvent {
  const TextReceived({
    required this.sessionId,
    required this.deviceName,
    required this.text,
    required this.at,
  });
  final String sessionId;
  final String deviceName;
  final String text;
  final DateTime at;
}

class UploadStarted extends ServerEvent {
  const UploadStarted({
    required this.uploadId,
    required this.sessionId,
    required this.deviceName,
    required this.fileName,
    required this.size,
    required this.at,
  });
  final String uploadId;
  final String sessionId;
  final String deviceName;
  final String fileName;
  final int size;
  final DateTime at;
}

class UploadProgress extends ServerEvent {
  const UploadProgress(this.uploadId, this.received);
  final String uploadId;
  final int received;
}

class UploadFinished extends ServerEvent {
  const UploadFinished(this.uploadId, this.file);
  final String uploadId;
  final SavedFile file;
}

class UploadFailed extends ServerEvent {
  const UploadFailed(this.uploadId, this.reason);
  final String uploadId;
  final String reason;
}
