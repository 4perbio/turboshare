import 'dart:io';

import 'sessions.dart';

enum UploadState { active, done, failed }

/// One file being received, chunk by chunk.
class Upload {
  Upload({
    required this.id,
    required this.session,
    required this.fileName,
    required this.size,
    required this.part,
    required DateTime now,
  }) : lastActivity = now;

  final String id;
  final Session session;

  /// Sanitized name requested for the final file.
  final String fileName;

  /// Size declared by the client; never exceeded.
  final int size;

  /// In-progress data; its length always equals [received] between chunks.
  final File part;

  int received = 0;
  UploadState state = UploadState.active;
  DateTime lastActivity;
  DateTime? finishedAt;
  DateTime lastProgressEvent = DateTime.fromMillisecondsSinceEpoch(0);

  /// A chunk request is currently writing to [part].
  bool busy = false;

  /// Set when cancelled while [busy]; the writer cleans up.
  bool cancelRequested = false;

  /// Final name once done.
  String? savedName;

  /// Reason once failed.
  String? failure;

  int get remaining => size - received;

  Map<String, Object?> toJson() => {
    'id': id,
    'offset': received,
    'size': size,
    'done': state == UploadState.done,
    'state': state.name,
    if (savedName != null) 'name': savedName,
    if (failure != null) 'error': failure,
  };
}
