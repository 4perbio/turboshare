import 'dart:io';

import '../net/win_native.dart';
import '../server/sanitize.dart';
import 'disk_space.dart';
import 'storage.dart';

/// Saves into a plain folder (Windows, Linux). In-progress files live in
/// a hidden subfolder of the destination, so finalizing is a rename on the
/// same volume.
class DesktopStorage extends ReceiveStorage {
  DesktopStorage(this.destination);

  /// Destination folder; may be changed while running.
  Directory destination;

  static const partialFolderName = '.turboshare-partial';

  @override
  String get destinationLabel => destination.path;

  @override
  int get finalizeCopies => 1;

  @override
  Future<Directory> partialDir() async {
    final dir = Directory(
      '${destination.path}${Platform.pathSeparator}$partialFolderName',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      if (Platform.isWindows) windowsHide(dir.path);
    }
    return dir;
  }

  @override
  Future<int?> freeBytes() async {
    if (!await destination.exists()) await destination.create(recursive: true);
    return freeBytesOf(destination.path);
  }

  @override
  Future<SavedFile> finalize(File part, String fileName) async {
    if (!await destination.exists()) await destination.create(recursive: true);
    final sep = Platform.pathSeparator;
    var candidate = fileName;
    var n = 1;
    while (await FileSystemEntity.type(
          '${destination.path}$sep$candidate',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      candidate = numberedFileName(fileName, n++);
    }
    final target = '${destination.path}$sep$candidate';
    try {
      await part.rename(target);
    } on FileSystemException {
      // Different volume (destination changed mid-upload): copy instead.
      await part.copy(target);
      await part.delete();
    }
    return SavedFile(name: candidate, location: target);
  }
}
