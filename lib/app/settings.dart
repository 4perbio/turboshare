import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Small persisted preferences, stored as JSON in the app support folder.
class Settings {
  Settings._(this._file, this._data);

  final File _file;
  final Map<String, Object?> _data;

  static Future<Settings> load() async {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}settings.json');
    Map<String, Object?> data = {};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, Object?>) data = decoded;
      }
    } catch (_) {
      // Corrupt settings: start fresh.
    }
    return Settings._(file, data);
  }

  String? get downloadDir => _data['downloadDir'] as String?;
  set downloadDir(String? v) => _data['downloadDir'] = v;

  String? get preferredAddress => _data['preferredAddress'] as String?;
  set preferredAddress(String? v) => _data['preferredAddress'] = v;

  Future<void> save() async {
    try {
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode(_data), flush: true);
      await tmp.rename(_file.path);
    } catch (_) {
      // Preferences are best effort.
    }
  }
}

/// Default destination on desktop: `<Downloads>/TurboShare`.
Future<Directory> defaultDesktopDestination() async {
  Directory? downloads;
  try {
    downloads = await getDownloadsDirectory();
  } catch (_) {
    downloads = null;
  }
  if (downloads == null) {
    final home =
        Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        (await getApplicationDocumentsDirectory()).path;
    downloads = Directory('$home${Platform.pathSeparator}Downloads');
  }
  return Directory('${downloads.path}${Platform.pathSeparator}TurboShare');
}
