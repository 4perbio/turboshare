import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'storage.dart';

const _channel = MethodChannel('app.turboshare/storage');

/// Saves into the public `Download/TurboShare` folder through MediaStore
/// (Android 10+, no storage permission). Data is first streamed into the
/// app's private storage, then copied by the platform side.
class AndroidStorage extends ReceiveStorage {
  Directory? _partial;

  @override
  String get destinationLabel => 'Download/TurboShare';

  @override
  int get finalizeCopies => 2;

  @override
  Future<Directory> partialDir() async {
    if (_partial != null) return _partial!;
    // Private files dir (not cache): the OS may wipe cache mid-transfer.
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/partial');
    await dir.create(recursive: true);
    return _partial = dir;
  }

  @override
  Future<int?> freeBytes() async {
    final dir = await partialDir();
    final v = await _channel.invokeMethod<int>('freeBytes', {'path': dir.path});
    return v;
  }

  @override
  Future<SavedFile> finalize(File part, String fileName) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      'saveToDownloads',
      {'path': part.path, 'name': fileName},
    );
    try {
      await part.delete();
    } on FileSystemException {
      // Purged on next start.
    }
    if (result == null) throw const FileSystemException('save failed');
    return SavedFile(
      name: result['name'] as String? ?? fileName,
      location: result['uri'] as String,
      isContentUri: true,
    );
  }

  /// Opens a saved file with the system's default app.
  static Future<bool> open(String uri) async =>
      await _channel.invokeMethod<bool>('open', {'uri': uri}) ?? false;
}
