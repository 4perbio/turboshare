import 'dart:io';

/// A received file in its final place.
class SavedFile {
  const SavedFile({
    required this.name,
    required this.location,
    this.isContentUri = false,
  });

  /// Final file name (may differ from the requested one on collisions).
  final String name;

  /// Absolute path on desktop, `content://` URI on Android.
  final String location;
  final bool isContentUri;
}

/// Where received files go. Implementations must not trust [fileName]
/// beyond it being already sanitized to a single path segment.
abstract class ReceiveStorage {
  /// Directory for in-progress `.part` files. Created if missing.
  Future<Directory> partialDir();

  /// Moves a complete [part] file to its final place as [fileName],
  /// choosing a free name on collision. [part] no longer exists afterwards.
  Future<SavedFile> finalize(File part, String fileName);

  /// Free bytes where uploads are written, or null when unknown.
  Future<int?> freeBytes();

  /// Copies of a file that exist on disk at once while finalizing:
  /// 1 when finalizing is a rename, 2 when it is a copy.
  int get finalizeCopies;

  /// Human readable destination, e.g. a folder path.
  String get destinationLabel;

  /// Deletes leftover `.part` files from earlier runs.
  Future<void> purgePartials() async {
    try {
      final dir = await partialDir();
      await for (final e in dir.list(followLinks: false)) {
        if (e is File && e.path.endsWith('.part')) {
          try {
            await e.delete();
          } on FileSystemException {
            // In use or already gone: ignore.
          }
        }
      }
    } on FileSystemException {
      // Nothing to purge.
    }
  }
}
