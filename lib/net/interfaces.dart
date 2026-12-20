import 'dart:io';

import 'win_native.dart';

/// A local IPv4 address a sender could reach.
class LanAddress {
  const LanAddress(this.interfaceName, this.address, this.score);
  final String interfaceName;
  final String address;

  /// Higher is more likely the right network.
  final int score;

  @override
  bool operator ==(Object other) =>
      other is LanAddress &&
      other.address == address &&
      other.interfaceName == interfaceName;

  @override
  int get hashCode => Object.hash(address, interfaceName);
}

final _virtual = RegExp(
  r'vethernet|virtualbox|vmware|vmnet|docker|wsl|hyper-v|vbox|loopback|'
  r'tailscale|zerotier|wireguard|^wg|^tun|^tap|^utun|^br-|^veth|^virbr|'
  r'^rmnet|^ccmni|^dummy|bluetooth',
  caseSensitive: false,
);
final _wireless = RegExp(
  r'wi-?fi|wlan|wireless|^wl|^ap\d|^swlan',
  caseSensitive: false,
);
final _wired = RegExp(r'ethernet|^eth|^en', caseSensitive: false);

/// Scores an address for "is this the LAN a phone is on?".
int scoreAddress(String interfaceName, String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((e) => e == null)) return -1000;
  final a = p[0]!, b = p[1]!;
  var score = 0;
  if (a == 127) return -1000;
  if (a == 192 && b == 168) {
    score += 100;
  } else if (a == 10) {
    score += 90;
  } else if (a == 172 && b >= 16 && b <= 31) {
    score += 80;
  } else if (a == 169 && b == 254) {
    score -= 50; // link-local: no DHCP
  } else if (a == 100 && b >= 64 && b <= 127) {
    score -= 20; // CGNAT / VPN overlays
  } else {
    score += 10; // public address on a LAN is unusual but possible
  }
  if (_virtual.hasMatch(interfaceName)) score -= 200;
  if (_wireless.hasMatch(interfaceName)) score += 30;
  if (_wired.hasMatch(interfaceName)) score += 20;
  return score;
}

String? _routeCache;
DateTime _routeCacheAt = DateTime.fromMillisecondsSinceEpoch(0);

/// Local IPv4 of the default route (the adapter actually connected to the
/// router), or null. Adapter names alone cannot tell e.g. a VirtualBox
/// host-only adapter ("Ethernet 4") from the real one. Sends no packets.
Future<String?> defaultRouteAddress() async {
  final now = DateTime.now();
  if (now.difference(_routeCacheAt) < const Duration(seconds: 30)) {
    return _routeCache;
  }
  _routeCacheAt = now;
  String? found;
  try {
    if (Platform.isWindows) {
      final index = windowsDefaultInterfaceIndex();
      if (index != null) {
        final ifaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        );
        for (final i in ifaces) {
          if (i.index == index && i.addresses.isNotEmpty) {
            found = i.addresses.first.address;
          }
        }
      }
    } else if (Platform.isLinux) {
      // Route lookup only; nothing is sent to this address.
      final r = await Process.run('ip', [
        '-4',
        'route',
        'get',
        '1.1.1.1',
      ]).timeout(const Duration(seconds: 5));
      found = RegExp(r'\bsrc (\d+\.\d+\.\d+\.\d+)')
          .firstMatch(r.stdout.toString())
          ?.group(1);
    }
  } catch (_) {
    found = null;
  }
  return _routeCache = found;
}

/// Candidate addresses, best first. Virtual adapters are kept (last), so
/// the user can still choose them.
Future<List<LanAddress>> lanAddresses() async {
  final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  final routed = await defaultRouteAddress();
  final out = <LanAddress>[
    for (final i in ifaces)
      for (final a in i.addresses)
        if (!a.isLoopback)
          LanAddress(
            i.name,
            a.address,
            scoreAddress(i.name, a.address) + (a.address == routed ? 150 : 0),
          ),
  ];
  out.sort((x, y) => y.score.compareTo(x.score));
  return out;
}
