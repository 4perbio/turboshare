import 'package:flutter_test/flutter_test.dart';
import 'package:turboshare/net/interfaces.dart';

void main() {
  test('home LAN beats virtual adapters', () {
    expect(
      scoreAddress('Wi-Fi', '192.168.1.20'),
      greaterThan(scoreAddress('vEthernet (WSL)', '172.20.0.1')),
    );
    expect(
      scoreAddress('wlan0', '10.0.0.5'),
      greaterThan(scoreAddress('docker0', '172.17.0.1')),
    );
  });

  test('wireless and wired names are preferred', () {
    expect(
      scoreAddress('wlan0', '192.168.0.2'),
      greaterThan(scoreAddress('foo0', '192.168.0.2')),
    );
    expect(
      scoreAddress('Ethernet', '192.168.0.2'),
      greaterThan(scoreAddress('foo0', '192.168.0.2')),
    );
  });

  test('link-local, CGNAT and loopback rank low', () {
    final lan = scoreAddress('Ethernet', '192.168.1.2');
    expect(scoreAddress('Ethernet', '169.254.3.4'), lessThan(lan));
    expect(scoreAddress('Ethernet', '100.64.1.1'), lessThan(lan));
    expect(scoreAddress('lo', '127.0.0.1'), -1000);
  });

  test('garbage addresses are rejected', () {
    expect(scoreAddress('x', 'not-an-ip'), -1000);
    expect(scoreAddress('x', '1.2.3'), -1000);
  });

  test('LanAddress equality', () {
    expect(
      const LanAddress('a', '1.2.3.4', 1),
      const LanAddress('a', '1.2.3.4', 9),
    );
    expect(
      const LanAddress('a', '1.2.3.4', 1),
      isNot(const LanAddress('b', '1.2.3.4', 1)),
    );
  });
}
