import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app/controller.dart';
import '../net/interfaces.dart';
import 'panels.dart';

class ReceiverScreen extends StatefulWidget {
  const ReceiverScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<ReceiverScreen> createState() => _ReceiverScreenState();
}

class _ReceiverScreenState extends State<ReceiverScreen> {
  StreamSubscription<String>? _notices;
  final _panelsKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _notices = widget.controller.notices.listen((msg) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
        );
    });
  }

  @override
  void dispose() {
    _notices?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final c = widget.controller;
              // Keyed so the selected tab survives layout switches.
              final panels = Panels(key: _panelsKey, controller: c);
              if (!c.qrVisible) {
                // A device is online: no QR, the lists get the room.
                return Column(
                  children: [
                    OnlineBar(controller: c),
                    const Divider(height: 1),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 960),
                          child: panels,
                        ),
                      ),
                    ),
                  ],
                );
              }
              if (box.maxWidth >= 860) {
                return Row(
                  children: [
                    Expanded(child: QrPane(controller: c, maxQr: 380)),
                    const VerticalDivider(width: 1),
                    SizedBox(width: 420, child: panels),
                  ],
                );
              }
              final qr = math
                  .min(box.maxWidth - 72, box.maxHeight * 0.36)
                  .clamp(120.0, 520.0);
              return Column(
                children: [
                  QrPane(controller: c, maxQr: qr, compact: true),
                  const Divider(height: 1),
                  Expanded(child: panels),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The QR code and everything needed to make it scannable.
class QrPane extends StatelessWidget {
  const QrPane({
    super.key,
    required this.controller,
    required this.maxQr,
    this.compact = false,
  });

  final AppController controller;
  final double maxQr;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    Widget body;
    if (c.starting) {
      body = const Padding(
        padding: EdgeInsets.all(48),
        child: CircularProgressIndicator(),
      );
    } else if (c.startError != null) {
      body = _Message(
        icon: Icons.error_outline,
        title: 'Receiver not running',
        text: c.startError!,
        action: FilledButton(
          onPressed: c.retryStart,
          child: const Text('Try again'),
        ),
      );
    } else if (c.pairingUrl == null) {
      body = const _Message(
        icon: Icons.wifi_off,
        title: 'No network',
        text:
            'Connect this device to Wi-Fi or Ethernet (or turn on its '
            'hotspot). The code appears automatically.',
      );
    } else {
      final url = c.pairingUrl!;
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Scan to send files or text',
            style: compact
                ? theme.textTheme.titleMedium
                : theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: compact ? 12 : 20),
          Container(
            padding: EdgeInsets.all(compact ? 12 : 18),
            decoration: BoxDecoration(
              // Always dark-on-white: scanners struggle with inverted codes.
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [
                BoxShadow(blurRadius: 24, color: Color(0x22000000)),
              ],
            ),
            child: Semantics(
              label: 'QR code to connect a device',
              child: QrImageView(
                key: ValueKey(url),
                data: url,
                size: maxQr,
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Colors.black,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Colors.black,
                ),
              ),
            ),
          ),
          SizedBox(height: compact ? 8 : 16),
          Text(
            c.onlineDevices.isEmpty
                ? 'Same Wi-Fi needed · one device per code'
                : '${c.onlineDevices.length} online · this code is for the next device',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          if (!compact) ...[
            const SizedBox(height: 6),
            SelectableText(
              url.substring(0, url.indexOf('/p/')),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (c.addresses.length > 1) _NetworkPicker(controller: c),
              TextButton.icon(
                onPressed: c.newCode,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('New code'),
              ),
              if (c.onlineDevices.isNotEmpty)
                TextButton.icon(
                  onPressed: c.hideQr,
                  icon: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: const Text('Hide code'),
                ),
            ],
          ),
        ],
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: 24,
        vertical: compact ? 12 : 32,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            body,
            if (!c.starting && c.startError == null) ...[
              SizedBox(height: compact ? 4 : 20),
              _Destination(controller: c, compact: compact),
            ],
          ],
        ),
      ),
    );
  }
}

class _NetworkPicker extends StatelessWidget {
  const _NetworkPicker({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return DropdownButton<LanAddress>(
      value: c.selected,
      underline: const SizedBox.shrink(),
      borderRadius: BorderRadius.circular(12),
      icon: const Icon(Icons.expand_more),
      items: [
        for (final a in c.addresses)
          DropdownMenuItem(
            value: a,
            child: Text(
              '${a.interfaceName} · ${a.address}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (a) {
        if (a != null) c.selectAddress(a);
      },
    );
  }
}

class _Destination extends StatelessWidget {
  const _Destination({required this.controller, required this.compact});
  final AppController controller;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (c.isAndroid) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.folder_outlined, size: 16, color: style?.color),
          const SizedBox(width: 6),
          Text('Saving to ${c.destinationLabel}', style: style),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        Icon(Icons.folder_outlined, size: 16, color: style?.color),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Text(
            c.destinationLabel,
            style: style,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(onPressed: c.openDestination, child: const Text('Open')),
        TextButton(onPressed: c.changeDestination, child: const Text('Change')),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

/// Shown instead of the QR code while a device is online.
class OnlineBar extends StatelessWidget {
  const OnlineBar({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    final online = c.onlineDevices;
    final title = online.length == 1
        ? online.first.name
        : '${online.length} devices';
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            const OnlineDot(online: true, size: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    online.length == 1 ? 'Online · ready to receive' : 'Online',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (!c.isAndroid)
              IconButton(
                tooltip: 'Open ${c.destinationLabel}',
                onPressed: c.openDestination,
                icon: const Icon(Icons.folder_open_outlined),
              ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              onPressed: c.showQr,
              icon: const Icon(Icons.qr_code_2, size: 20),
              label: Text(
                MediaQuery.sizeOf(context).width < 420
                    ? 'Add device'
                    : 'Connect another device',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Green when online, grey when offline.
class OnlineDot extends StatelessWidget {
  const OnlineDot({super.key, required this.online, this.size = 10});
  final bool online;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = online
        ? const Color(0xFF2E9E4F)
        : Theme.of(context).colorScheme.outline;
    return Semantics(
      label: online ? 'Online' : 'Offline',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: online
              ? [BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 6)]
              : null,
        ),
      ),
    );
  }
}
