import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:turboshare/app/controller.dart';
import 'package:turboshare/server/events.dart';
import 'package:turboshare/ui/receiver_screen.dart';

DeviceConnected connected(String id, [String name = 'Chrome on Android']) =>
    DeviceConnected(
      sessionId: id,
      deviceName: name,
      remoteAddress: '192.168.1.50',
      at: DateTime(2026, 1, 1, 12),
    );

DevicePresence presence(String id, bool online) =>
    DevicePresence(id, online: online, lastSeen: DateTime(2026, 1, 1, 12, 5));

void main() {
  group('AppController QR visibility', () {
    late AppController c;
    setUp(() => c = AppController()..starting = false);

    test('visible with no devices', () {
      expect(c.qrVisible, isTrue);
    });

    test('hidden while a device is online, back when it goes offline', () {
      c.handleEvent(connected('a'));
      expect(c.qrVisible, isFalse);
      c.handleEvent(presence('a', false));
      expect(c.qrVisible, isTrue);
      expect(c.devices.single.online, isFalse);
      c.handleEvent(presence('a', true));
      expect(c.qrVisible, isFalse);
    });

    test('"connect another device" shows it until the next pairing', () {
      c.handleEvent(connected('a'));
      c.showQr();
      expect(c.qrVisible, isTrue);
      c.handleEvent(connected('b'));
      expect(c.qrVisible, isFalse);
      expect(c.onlineDevices, hasLength(2));
    });

    test('hidden while any of several devices is online', () {
      c.handleEvent(connected('a'));
      c.handleEvent(connected('b'));
      c.handleEvent(presence('a', false));
      expect(c.qrVisible, isFalse);
      c.handleEvent(const DeviceDisconnected('b', 'Disconnected by receiver'));
      expect(c.qrVisible, isTrue);
    });

    test('texts are capped', () {
      for (var i = 0; i < c.limits.maxTextHistory + 5; i++) {
        c.handleEvent(
          TextReceived(
            sessionId: 'a',
            deviceName: 'd',
            text: 't$i',
            at: DateTime(2026),
          ),
        );
      }
      expect(c.texts, hasLength(c.limits.maxTextHistory));
      expect(c.texts.first.text, 't${c.limits.maxTextHistory + 4}');
    });
  });

  group('ReceiverScreen', () {
    Future<AppController> pump(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = AppController()..starting = false;
      await tester.pumpWidget(MaterialApp(home: ReceiverScreen(controller: c)));
      return c;
    }

    for (final (name, size) in [
      ('desktop', const Size(1280, 800)),
      ('phone', const Size(400, 860)),
    ]) {
      testWidgets('$name: no network message, then online bar', (tester) async {
        final c = await pump(tester, size);
        expect(find.text('No network'), findsOneWidget);
        expect(find.byType(OnlineBar), findsNothing);

        c.handleEvent(connected('a'));
        await tester.pump();
        expect(find.byType(OnlineBar), findsOneWidget);
        expect(find.text('No network'), findsNothing);
        expect(find.text('Online · ready to receive'), findsOneWidget);

        c.handleEvent(presence('a', false));
        await tester.pump();
        expect(find.byType(OnlineBar), findsNothing);
        expect(find.text('No network'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3)); // let snackbars finish
      });
    }

    testWidgets('devices tab shows online and offline', (tester) async {
      final c = await pump(tester, const Size(1280, 800));
      c.handleEvent(connected('a', 'Firefox on Windows'));
      await tester.pump();
      await tester.tap(find.textContaining('Devices'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Online · 192.168.1.50'), findsOneWidget);

      c.handleEvent(presence('a', false));
      await tester.pumpAndSettle();
      expect(find.textContaining('Offline · last seen 12:05'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3)); // let snackbars finish
    });
  });
}
