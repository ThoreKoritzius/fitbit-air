import 'package:fitbit_air/fitbit_air.dart';
import 'package:fitbit_air/fitbit_air_diagnostics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fitbit_air');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'profiles describe features independently and leave future versions open',
    () {
      final restricted = FitbitAir.capabilitiesFor('67.20001.254.14');
      expect(restricted.battery, AirSupport.restricted);
      expect(restricted.haptics, AirSupport.supported);
      expect(restricted.signal, AirSupport.supported);
      expect(restricted.deviceInfo, AirSupport.supported);
      expect(
        FitbitAir.capabilitiesFor('67.20001.253.2').battery,
        AirSupport.supported,
      );
      for (final version in [null, '', '67.20001.254.15']) {
        expect(FitbitAir.capabilitiesFor(version).battery, AirSupport.unknown);
      }
    },
  );

  test(
    'selected profile tolerates unknown fields and feature-specific denials',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'currentCapabilities');
        return {
          'firmware': 'future',
          'battery': 'unsupported',
          'signal': 'supported',
          'haptics': 'future',
        };
      });
      final caps = await FitbitAir.currentCapabilities();
      expect(caps.battery, AirSupport.unsupported);
      expect(caps.signal, AirSupport.supported);
      expect(caps.haptics, AirSupport.unknown);
      expect(caps.deviceInfo, AirSupport.unknown);
    },
  );

  test(
    'explicit battery check is opt-in and reports denials separately',
    () async {
      final args = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readBattery');
        args.add(call.arguments);
        throw PlatformException(code: 'BATTERY_ACCESS_DENIED');
      });
      for (final force in [false, true]) {
        await expectLater(
          FitbitAir.readBattery(force: force),
          throwsA(
            isA<FitbitAirException>().having(
              (e) => e.batteryAccessDenied,
              'restricted',
              true,
            ),
          ),
        );
      }
      expect(args, [
        null,
        {'force': true},
      ]);
      expect(AirFailureKind.of('BATTERY_TIMEOUT'), AirFailureKind.temporary);
      expect(
        const FitbitAirException('BATTERY_TIMEOUT', '').batteryAccessDenied,
        isFalse,
      );
    },
  );

  test(
    'metrics preserve absent stages, retry count and handoff outcome',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'transportDiagnostics');
        return {
          'cleanupHistory': [
            {
              'operation': 'ReadDeviceInfo',
              'steps': {'transportEndMs': '84'},
            },
            {
              'operation': 'Tap',
              'steps': {
                'handshakeStartMs': '100',
                'sessionReadyMs': '300',
                'handshakeRetries': '1',
                'firstWriteMs': '400',
                'firstAckMs': '500',
                'handoffStartMs': '700',
                'transportEndMs': '800',
                'channelHandoff': 'reset_observed',
              },
            },
          ],
        };
      });
      final history = await FitbitAirDiagnostics.readCommandMetrics();
      expect(history.first.firstAckMs, isNull);
      expect(history.first.handshakeMs, isNull);
      expect(history.last.handshakeMs, 200);
      expect(history.last.handshakeRetries, 1);
      expect(history.last.firstAckMs, 500);
      expect(history.last.handoffMs, 100);
      expect(history.last.handoffOutcome, 'reset_observed');
    },
  );
}
