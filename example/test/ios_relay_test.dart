import 'dart:async';

import 'package:fitbit_air_example/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('fitbit_air');
  final calls = <MethodCall>[];
  bool fail = false;
  late Completer<Map<String, Object>> ring;
  setUp(() {
    fail = false;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'ring') return await ring.future;
          if (call.method == 'stopRing') {
            ring.complete({'pulses': 6, 'restored': true});
            return null;
          }
          return switch (call.method) {
            'iosNotificationAutomation' || 'openIosShortcuts' => true,
            'tap' => {
              'verified': true,
              'intensity': 2,
              'pulses': call.arguments['pulses'],
              'resetObserved': true,
            },
            'readSignalStrength' when fail => throw PlatformException(
              code: 'AIR_NOT_FOUND',
              message: 'Sync first',
            ),
            'readSignalStrength' => {'rssi': -55},
            'readDeviceInfo' => {
              'name': 'Fitbit Air',
              'firmware': '67.20001.254.14',
              'services': [],
            },
            'getHapticIntensity' => {'intensity': 2},
            'setHapticIntensity' => {
              'previousIntensity': 2,
              'currentIntensity': 3,
              'changed': true,
              'verified': true,
            },
            _ => throw StateError(call.method),
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('iPhone sends one bounded pattern and opens Shortcuts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const DemoApp());
    await tester.pumpAndSettle();
    expect(calls.single.method, 'iosNotificationAutomation');
    await tester.tap(find.text('4'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Test vibration'));
    await tester.tap(find.text('Test vibration'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['pulses'], 4);
    expect(calls.last.arguments['expiresAtMillis'], isA<int>());
    expect(find.textContaining('confirmed the command'), findsOneWidget);
    await tester.tap(find.text('Rules'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open Shortcuts'));
    await tester.tap(find.text('Open Shortcuts'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'openIosShortcuts');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('device check recovers without buzzing and strength is opt-in', (
    tester,
  ) async {
    await tester.pumpWidget(const DemoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    fail = true;
    await tester.tap(find.text('Check device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AIR_NOT_FOUND'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Check device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('-55 dBm'), findsOneWidget);
    expect(find.textContaining('254.14'), findsOneWidget);
    expect(find.textContaining('Check battery'), findsOneWidget);
    expect(calls.map((c) => c.method), [
      'iosNotificationAutomation',
      'readSignalStrength',
      'readSignalStrength',
      'readDeviceInfo',
    ]);
    await tester.tap(find.text('Read strength'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('High'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['intensity'], 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('long ring uses one bounded session and can be stopped', (
    tester,
  ) async {
    await tester.pumpWidget(const DemoApp());
    await tester.pumpAndSettle();
    ring = Completer<Map<String, Object>>();
    await tester.tap(find.text('Ring for 15 seconds'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls.last.method, 'ring');
    expect(calls.last.arguments['maxMillis'], 15000);
    await tester.tap(find.text('Stop ringing'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'stopRing');
    expect(find.text('6 pulses confirmed.'), findsOneWidget);
    expect(find.text('Ring for 15 seconds'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
