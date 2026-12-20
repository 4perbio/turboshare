import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../net/interfaces.dart';
import '../server/events.dart';
import '../server/limits.dart';
import '../server/server.dart';
import '../storage/android_storage.dart';
import '../storage/desktop_storage.dart';
import '../storage/storage.dart';
import 'settings.dart';

class ConnectedDevice {
  ConnectedDevice(this.id, this.name, this.address, this.since)
    : lastSeen = since;
  final String id;
  final String name;
  final String address;
  final DateTime since;

  /// Heard from within the last few pings.
  bool online = true;
  DateTime lastSeen;
}

enum TransferState { receiving, done, failed }

class Transfer {
  Transfer({
    required this.id,
    required this.name,
    required this.size,
    required this.deviceName,
    required this.startedAt,
  }) : _sampleAt = startedAt;

  final String id;
  String name;
  final int size;
  final String deviceName;
  final DateTime startedAt;
  int received = 0;
  TransferState state = TransferState.receiving;
  SavedFile? saved;
  String? error;

  /// Smoothed bytes per second.
  double speed = 0;
  int _sampleBytes = 0;
  DateTime _sampleAt;

  void progress(int bytes, DateTime now) {
    received = bytes;
    final dt = now.difference(_sampleAt).inMilliseconds;
    if (dt >= 400) {
      final inst = (bytes - _sampleBytes) * 1000 / dt;
      speed = speed == 0 ? inst : speed * 0.6 + inst * 0.4;
      _sampleBytes = bytes;
      _sampleAt = now;
    }
  }
}

class ReceivedText {
  ReceivedText(this.id, this.text, this.deviceName, this.at);
  final int id;
  final String text;
  final String deviceName;
  final DateTime at;
}

/// App state: owns the server and turns its events into UI state.
class AppController extends ChangeNotifier {
  AppController();

  static const _maxTransfers = 1000;
  final Limits limits = const Limits();

  TurboServer? _server;
  ReceiveStorage? _storage;
  Settings? _settings;
  StreamSubscription<ServerEvent>? _sub;
  Timer? _netTimer;

  bool starting = true;
  String? startError;
  List<LanAddress> addresses = const [];
  LanAddress? selected;

  final List<ConnectedDevice> devices = [];
  final List<Transfer> transfers = [];
  final Map<String, Transfer> _transferById = {};
  final List<ReceivedText> texts = [];
  int _textSeq = 0;
  bool _wakelockOn = false;

  /// Short messages for the UI to show (snackbars).
  final _notices = StreamController<String>.broadcast();
  Stream<String> get notices => _notices.stream;

  bool get isAndroid => Platform.isAndroid;
  String get destinationLabel => _storage?.destinationLabel ?? '';
  String? get pairingUrl {
    final s = _server;
    final a = selected;
    if (s == null || !s.isRunning || a == null) return null;
    return s.pairingUrl(a.address);
  }

  List<ConnectedDevice> get onlineDevices =>
      devices.where((d) => d.online).toList();

  /// The receiver asked to see the code although a device is online.
  bool _showQrAnyway = false;

  /// The QR panel is shown only while no device is online, unless the
  /// user asks for it to connect another device.
  bool get qrVisible => _showQrAnyway || !devices.any((d) => d.online);

  void showQr() {
    _showQrAnyway = true;
    notifyListeners();
  }

  void hideQr() {
    _showQrAnyway = false;
    notifyListeners();
  }

  int get activeTransfers =>
      transfers.where((t) => t.state == TransferState.receiving).length;

  Future<void> init() async {
    starting = true;
    startError = null;
    notifyListeners();
    try {
      _settings ??= await Settings.load();
      _storage ??= await _createStorage();
      final server = TurboServer(
        storage: _storage!,
        assets: _loadAsset,
        limits: limits,
        receiverName: _receiverName(),
      );
      _sub = server.events.listen(_onEvent);
      await server.start();
      _server = server;
      await refreshAddresses();
      _netTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => refreshAddresses(),
      );
      if (isAndroid) _setWakelock(true);
    } catch (e) {
      startError = 'Could not start the receiver: $e';
      await _sub?.cancel();
      _sub = null;
    } finally {
      starting = false;
      notifyListeners();
    }
  }

  Future<void> retryStart() async {
    await _shutdown();
    await init();
  }

  Future<ReceiveStorage> _createStorage() async {
    if (Platform.isAndroid) return AndroidStorage();
    final saved = _settings?.downloadDir;
    final dir = saved != null
        ? Directory(saved)
        : await defaultDesktopDestination();
    return DesktopStorage(dir);
  }

  static String _receiverName() {
    try {
      final h = Platform.localHostname;
      if (h.isNotEmpty && h != 'localhost') return h;
    } catch (_) {
      // Fall through.
    }
    return Platform.isAndroid ? 'Android device' : 'TurboShare';
  }

  static Future<List<int>?> _loadAsset(String name) async {
    try {
      final data = await rootBundle.load('assets/web/$name');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> refreshAddresses() async {
    List<LanAddress> list;
    try {
      list = await lanAddresses();
    } catch (_) {
      list = const [];
    }
    final previous = selected;
    final preferred = _settings?.preferredAddress;
    LanAddress? next;
    for (final a in list) {
      if (previous != null && a == previous) next = a;
    }
    if (next == null && preferred != null) {
      for (final a in list) {
        if (a.address == preferred) next = a;
      }
    }
    next ??= list.isNotEmpty ? list.first : null;
    final changed = !listEquals(list, addresses) || next != selected;
    addresses = list;
    selected = next;
    if (changed) notifyListeners();
  }

  void selectAddress(LanAddress a) {
    selected = a;
    _settings?.preferredAddress = a.address;
    _settings?.save();
    notifyListeners();
  }

  void newCode() => _server?.newPairingCode();

  Future<void> disconnect(String deviceId) async =>
      _server?.disconnect(deviceId);

  Future<void> cancelTransfer(String id) async => _server?.cancelUpload(id);

  void clearFinishedTransfers() {
    transfers.removeWhere((t) {
      final remove = t.state != TransferState.receiving;
      if (remove) _transferById.remove(t.id);
      return remove;
    });
    notifyListeners();
  }

  void clearTexts() {
    texts.clear();
    notifyListeners();
  }

  void removeText(ReceivedText t) {
    texts.remove(t);
    notifyListeners();
  }

  Future<void> copyText(ReceivedText t) async {
    await Clipboard.setData(ClipboardData(text: t.text));
    _notices.add('Copied to clipboard');
  }

  /// Desktop only: pick a new destination folder.
  Future<void> changeDestination() async {
    final storage = _storage;
    if (storage is! DesktopStorage) return;
    final path = await getDirectoryPath(
      initialDirectory: storage.destination.path,
      confirmButtonText: 'Save here',
    );
    if (path == null) return;
    storage.destination = Directory(path);
    _settings?.downloadDir = path;
    await _settings?.save();
    notifyListeners();
  }

  Future<void> openDestination() async {
    final storage = _storage;
    if (storage is! DesktopStorage) return;
    final dir = storage.destination;
    if (!await dir.exists()) await dir.create(recursive: true);
    await _launch(Uri.directory(dir.path));
  }

  Future<void> openTransfer(Transfer t) async {
    final saved = t.saved;
    if (saved == null) return;
    if (saved.isContentUri) {
      final ok = await AndroidStorage.open(saved.location);
      if (!ok) _notices.add('No app can open this file');
      return;
    }
    if (!await File(saved.location).exists()) {
      _notices.add('The file was moved or deleted');
      return;
    }
    await _launch(Uri.file(saved.location));
  }

  Future<void> revealTransfer(Transfer t) async {
    final saved = t.saved;
    if (saved == null || saved.isContentUri) return;
    if (Platform.isWindows) {
      try {
        await Process.start('explorer.exe', ['/select,', saved.location]);
        return;
      } catch (_) {
        // Fall back to opening the folder.
      }
    }
    await _launch(Uri.directory(File(saved.location).parent.path));
  }

  Future<void> _launch(Uri uri) async {
    try {
      if (!await launchUrl(uri)) _notices.add('Could not open it');
    } catch (_) {
      _notices.add('Could not open it');
    }
  }

  /// Feeds a server event in directly (tests).
  @visibleForTesting
  void handleEvent(ServerEvent e) => _onEvent(e);

  void _onEvent(ServerEvent e) {
    final now = DateTime.now();
    switch (e) {
      case TokenChanged():
        break;
      case DeviceConnected():
        devices.add(
          ConnectedDevice(e.sessionId, e.deviceName, e.remoteAddress, e.at),
        );
        // The code was just used; hide it again until it is needed.
        _showQrAnyway = false;
        _notices.add('${e.deviceName} connected');
      case DeviceDisconnected():
        devices.removeWhere((d) => d.id == e.sessionId);
      case DevicePresence():
        for (final d in devices) {
          if (d.id == e.sessionId) {
            d.online = e.online;
            d.lastSeen = e.lastSeen;
          }
        }
      case TextReceived():
        texts.insert(0, ReceivedText(_textSeq++, e.text, e.deviceName, e.at));
        if (texts.length > limits.maxTextHistory) texts.removeLast();
        _notices.add('Text received from ${e.deviceName}');
      case UploadStarted():
        final t = Transfer(
          id: e.uploadId,
          name: e.fileName,
          size: e.size,
          deviceName: e.deviceName,
          startedAt: e.at,
        );
        transfers.insert(0, t);
        _transferById[t.id] = t;
        _trimTransfers();
      case UploadProgress():
        _transferById[e.uploadId]?.progress(e.received, now);
      case UploadFinished():
        final t = _transferById[e.uploadId];
        if (t != null) {
          t.state = TransferState.done;
          t.received = t.size;
          t.saved = e.file;
          t.name = e.file.name;
        }
      case UploadFailed():
        final t = _transferById[e.uploadId];
        if (t != null) {
          t.state = TransferState.failed;
          t.error = e.reason;
        }
    }
    if (!isAndroid) _setWakelock(activeTransfers > 0);
    notifyListeners();
  }

  void _trimTransfers() {
    if (transfers.length <= _maxTransfers) return;
    for (
      var i = transfers.length - 1;
      i >= 0 && transfers.length > _maxTransfers;
      i--
    ) {
      final t = transfers[i];
      if (t.state != TransferState.receiving) {
        transfers.removeAt(i);
        _transferById.remove(t.id);
      }
    }
  }

  void _setWakelock(bool on) {
    if (on == _wakelockOn) return;
    _wakelockOn = on;
    try {
      WakelockPlus.toggle(enable: on).catchError((_) {});
    } catch (_) {
      // No plugin (tests) or unsupported platform.
    }
  }

  Future<void> _shutdown() async {
    _netTimer?.cancel();
    _netTimer = null;
    await _sub?.cancel();
    _sub = null;
    final s = _server;
    _server = null;
    await s?.dispose();
    devices.clear();
  }

  @override
  void dispose() {
    _shutdown();
    _setWakelock(false);
    _notices.close();
    super.dispose();
  }
}
