import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/relay_warm_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const device = MethodChannel('fitbit_air');
  const stream = EventChannel('fitbit_air/connection');

  testWidgets(
    'empty bond list at boot retries warm registration only until success',
    (tester) async {
      final requests = <bool>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'keepLinkWarm') throw MissingPluginException();
        requests.add(call.arguments['enabled'] as bool);
        if (requests.length == 1) {
          throw PlatformException(code: 'AIR_NOT_FOUND');
        }
        return null;
      });
      final link = RelayWarmLink();
      await link.start();
      await tester.pump(const Duration(seconds: 29));
      expect(requests, [true]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(minutes: 2));
      link.close();
      await tester.pump();
      expect(requests, [true, true, false]);
    },
  );

  for (final code in ['BLUETOOTH_OFF', 'BLUETOOTH_PERMISSION']) {
    testWidgets(
      'no warm registration after stop or permission failure ($code)',
      (tester) async {
        final requests = <bool>[];
        messenger.setMockMethodCallHandler(device, (call) async {
          final enabled = call.arguments['enabled'] as bool;
          requests.add(enabled);
          if (enabled) throw PlatformException(code: code);
          return null;
        });
        final link = RelayWarmLink();
        await link.start();
        if (code == 'BLUETOOTH_PERMISSION') {
          await tester.pump(const Duration(minutes: 1));
        }
        link.close();
        await tester.pump(const Duration(minutes: 1));
        expect(requests, [true, false]);
      },
    );
  }

  testWidgets(
    'Bluetooth off, delayed bond and closed stream recover without an active probe',
    (tester) async {
      final controller = DemoController()
        ..initialized = true
        ..bluetoothPermission = true
        ..bluetoothEnabled = false;
      addTearDown(controller.dispose);
      var subscriptions = 0;
      var activeReads = 0;
      messenger.setMockMethodCallHandler(
        DemoController.channel,
        (call) async => null,
      );
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'readSignalStrength') {
          activeReads++;
          return {'rssi': -68};
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('fitbit_air/connection'),
        (call) async {
          if (call.method == 'listen') subscriptions++;
          return null;
        },
      );
      controller.setVisible(true);
      controller.setDeviceVisible(true);
      await tester.pump();
      expect(subscriptions, 0);
      controller.bluetoothEnabled = true;
      await controller.refresh();
      await tester.pump();
      expect(activeReads, 0);
      await messenger.handlePlatformMessage(
        stream.name,
        stream.codec.encodeErrorEnvelope(code: 'AIR_NOT_FOUND'),
        null,
      );
      await messenger.handlePlatformMessage(stream.name, null, null);
      await tester.pump();
      // Android reported no disconnect; the cause stays visible.
      expect(controller.airConnected, isNull);
      expect(controller.connectionErrorCode, 'AIR_NOT_FOUND');
      expect(
        controller.report()['signal'],
        containsPair('connectionErrorCode', 'AIR_NOT_FOUND'),
      );
      await controller.refresh();
      await tester.pump();
      expect(activeReads, 0);
      await tester.pump(const Duration(seconds: 29));
      expect(subscriptions, 1);
      expect(activeReads, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(subscriptions, 2);
      await messenger.handlePlatformMessage(
        stream.name,
        stream.codec.encodeSuccessEnvelope({
          'connected': true,
          'receivedAtMillis': 1000,
        }),
        null,
      );
      await tester.pump();
      expect(controller.airConnected, true);
      expect(controller.connectionErrorCode, isNull);
      await controller.refresh();
      await tester.pump();
      expect(controller.signalRssi, -68);
      expect(activeReads, 1);
      controller.setVisible(false);
      await tester.pump();
    },
  );

  testWidgets('background cancels a closed stream retry', (tester) async {
    final controller = DemoController()
      ..initialized = true
      ..bluetoothPermission = true;
    addTearDown(controller.dispose);
    var subscriptions = 0;
    messenger.setMockMethodCallHandler(
      DemoController.channel,
      (call) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('fitbit_air/connection'),
      (call) async {
        if (call.method == 'listen') subscriptions++;
        return null;
      },
    );
    controller.setVisible(true);
    await tester.pump();
    await messenger.handlePlatformMessage(stream.name, null, null);
    await tester.pump();
    controller.setVisible(false);
    await tester.pump(const Duration(minutes: 2));
    expect(subscriptions, 1);
    expect(controller.airConnected, isNull);
  });

  for (final relay in [true, false]) {
    test(
      'manual check bypasses a stale hint and only reports a safe error code (relay=$relay)',
      () async {
        final controller = DemoController()
          ..initialized = true
          ..bluetoothPermission = true
          ..airConnected = false
          ..relayRunning = relay
          ..relayReady = relay;
        addTearDown(controller.dispose);
        var reads = 0;
        messenger.setMockMethodCallHandler(
          relay ? DemoController.channel : device,
          (call) async {
            expect(
              call.method,
              relay ? 'readRelaySignal' : 'readSignalStrength',
            );
            reads++;
            throw PlatformException(
              code: 'BLUETOOTH_PERMISSION',
              message: 'sensitive',
            );
          },
        );
        await controller.refreshSignalStrength();
        expect(reads, 0);
        await controller.refreshSignalStrength(force: true);
        expect(reads, 1);
        expect(controller.signalError, contains('Nearby devices'));
        expect(
          controller.report()['signal'],
          containsPair('errorCode', 'BLUETOOTH_PERMISSION'),
        );
        expect(controller.report().toString(), isNot(contains('sensitive')));
      },
    );
  }
}
