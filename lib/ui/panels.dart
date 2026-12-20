import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import 'format.dart';
import 'receiver_screen.dart' show OnlineDot;

/// Transfers, texts and devices, as tabs.
class Panels extends StatelessWidget {
  const Panels({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(text: _label('Files', c.activeTransfers)),
              Tab(text: _label('Texts', c.texts.length)),
              Tab(text: _label('Devices', c.devices.length)),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _TransfersView(controller: c),
                _TextsView(controller: c),
                _DevicesView(controller: c),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _label(String name, int n) => n > 0 ? '$name ($n)' : name;
}

class _Empty extends StatelessWidget {
  const _Empty(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: color),
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

// --------------------------------------------------------------------------

class _TransfersView extends StatelessWidget {
  const _TransfersView({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.transfers.isEmpty) {
      return const _Empty(
        Icons.download_outlined,
        'Received files appear here',
      );
    }
    final done = c.transfers.where((t) => t.state == TransferState.done).length;
    return Column(
      children: [
        _Header(
          text: '$done received',
          action: c.transfers.any((t) => t.state != TransferState.receiving)
              ? TextButton(
                  onPressed: c.clearFinishedTransfers,
                  child: const Text('Clear finished'),
                )
              : null,
        ),
        Expanded(
          child: ListView.builder(
            itemCount: c.transfers.length,
            itemBuilder: (context, i) =>
                _TransferTile(controller: c, transfer: c.transfers[i]),
          ),
        ),
      ],
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.controller, required this.transfer});
  final AppController controller;
  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = transfer;
    final c = controller;
    final IconData icon;
    final String subtitle;
    Color? subtitleColor;
    switch (t.state) {
      case TransferState.receiving:
        icon = Icons.downloading;
        final speed = t.speed > 0 ? ' · ${formatBytes(t.speed)}/s' : '';
        subtitle =
            '${formatBytes(t.received)} of ${formatBytes(t.size)}$speed · ${t.deviceName}';
      case TransferState.done:
        icon = Icons.check_circle_outline;
        subtitle =
            '${formatBytes(t.size)} · ${t.deviceName} · ${formatTime(t.startedAt)}';
      case TransferState.failed:
        icon = Icons.error_outline;
        subtitle = t.error ?? 'Failed';
        subtitleColor = theme.colorScheme.error;
    }
    final progress = t.size > 0 ? t.received / t.size : 0.0;
    return ListTile(
      leading: Icon(
        icon,
        color: t.state == TransferState.failed
            ? theme.colorScheme.error
            : theme.colorScheme.primary,
      ),
      title: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: subtitleColor != null
                ? TextStyle(color: subtitleColor)
                : null,
          ),
          if (t.state == TransferState.receiving) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
          ],
        ],
      ),
      onTap: t.state == TransferState.done ? () => c.openTransfer(t) : null,
      trailing: switch (t.state) {
        TransferState.receiving => IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: () => c.cancelTransfer(t.id),
        ),
        TransferState.done =>
          c.isAndroid
              ? IconButton(
                  tooltip: 'Open',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: () => c.openTransfer(t),
                )
              : IconButton(
                  tooltip: 'Show in folder',
                  icon: const Icon(Icons.folder_open_outlined),
                  onPressed: () => c.revealTransfer(t),
                ),
        TransferState.failed => null,
      },
    );
  }
}

// --------------------------------------------------------------------------

class _TextsView extends StatelessWidget {
  const _TextsView({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.texts.isEmpty) {
      return const _Empty(Icons.notes, 'Received texts appear here');
    }
    return Column(
      children: [
        _Header(
          text: '${c.texts.length} texts',
          action: TextButton(
            onPressed: c.clearTexts,
            child: const Text('Clear all'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            itemCount: c.texts.length,
            itemBuilder: (context, i) => _TextCard(
              key: ValueKey(c.texts[i].id),
              controller: c,
              text: c.texts[i],
            ),
          ),
        ),
      ],
    );
  }
}

class _TextCard extends StatefulWidget {
  const _TextCard({super.key, required this.controller, required this.text});
  final AppController controller;
  final ReceivedText text;

  @override
  State<_TextCard> createState() => _TextCardState();
}

class _TextCardState extends State<_TextCard> {
  static const _collapsedChars = 600;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = widget.text;
    final long = t.text.length > _collapsedChars;
    var cut = _collapsedChars;
    // Do not split a surrogate pair.
    if (long && (t.text.codeUnitAt(cut - 1) & 0xFC00) == 0xD800) cut--;
    final shown = long && !_expanded ? '${t.text.substring(0, cut)}…' : t.text;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(shown, style: theme.textTheme.bodyMedium),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${t.deviceName} · ${formatTime(t.at)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (long)
                  TextButton(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(_expanded ? 'Less' : 'More'),
                  ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => widget.controller.removeText(t),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => widget.controller.copyText(t),
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------------

class _DevicesView extends StatelessWidget {
  const _DevicesView({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.devices.isEmpty) {
      return const _Empty(
        Icons.smartphone,
        'Scan the code with a phone or computer to connect it',
      );
    }
    return ListView(
      children: [
        for (final d in c.devices)
          ListTile(
            leading: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.devices),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: OnlineDot(online: d.online),
                ),
              ],
            ),
            title: Text(d.name),
            subtitle: Text(
              d.online
                  ? 'Online · ${d.address}'
                  : 'Offline · last seen ${formatTime(d.lastSeen)} · ${d.address}',
            ),
            trailing: TextButton(
              onPressed: () => c.disconnect(d.id),
              child: const Text('Disconnect'),
            ),
          ),
      ],
    );
  }
}
