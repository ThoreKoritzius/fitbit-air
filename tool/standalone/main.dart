// Copied into a newly generated Flutter app by check.py. Public APIs only.
import 'package:fitbit_air/fitbit_air.dart';
import 'package:fitbit_air/fitbit_air_diagnostics.dart';
import 'package:flutter/material.dart';

const _phone = bool.fromEnvironment('AIR_DEVICE_TESTS');
const _tap = bool.fromEnvironment('AIR_HAPTIC_TESTS');

void check(bool condition, String reason) {
  // Dart assertions are disabled in release builds.
  if (!condition) throw StateError(reason);
}

void report(String message) => debugPrint('AirSdkCheck $message');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FitbitAir.registerLicenses();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Testing Fitbit Air SDK…'))),
    ),
  );
  try {
    await checkPlugin();
    if (_phone) await checkDevice();
    report('PASS');
  } on FitbitAirException catch (error) {
    report('FAIL ${error.code}');
  } on StateError catch (error) {
    report('FAIL ${error.message}');
  } catch (error) {
    report('FAIL ${error.runtimeType}');
  }
}

Future<void> checkPlugin() async {
  final restricted = FitbitAir.capabilitiesFor('67.20001.254.14');
  check(
    restricted.battery == AirSupport.restricted &&
        restricted.haptics == AirSupport.supported,
    'battery blocked haptics',
  );
  check(
    FitbitAir.capabilitiesFor('67.20001.253.2').battery == AirSupport.supported,
    'older firmware lost battery support',
  );
  check(
    FitbitAir.capabilitiesFor(null).battery == AirSupport.unknown,
    'unknown firmware was classified',
  );

  // Round-trip through the real Android plugin without requesting Bluetooth.
  final diagnostics = await FitbitAirDiagnostics.readTransportDiagnostics();
  check(
    diagnostics['cleanupHistory'] is List &&
        diagnostics['appLeaseHeld'] == false,
    'unexpected native diagnostics',
  );
  try {
    await FitbitAir.setTargetDevice('invalid');
    throw StateError('invalid Bluetooth address accepted');
  } on FitbitAirException catch (error) {
    check(error.code == 'INVALID_DEVICE', 'wrong native error code');
  }
  await FitbitAir.setTargetDevice(null);
  check(
    (await FitbitAirDiagnostics.readCommandMetrics()).isEmpty,
    'initialization opened a transport session',
  );
  report('release plugin and native channel OK');
}

Future<void> checkDevice() async {
  check(await FitbitAir.isAirPaired(), 'Air is not paired');
  check(await FitbitAir.isAirConnected(), 'Air is not connected');
  final info = await FitbitAir.readDeviceInfo();
  final caps = await FitbitAir.currentCapabilities();
  check(
    info.firmware != null && caps.firmware == info.firmware,
    'firmware mismatch',
  );
  report(
    'firmware=${caps.firmware} battery=${caps.battery.name} signal=${await FitbitAir.readSignalStrength()}',
  );

  final restricted = caps.battery == AirSupport.restricted;
  if (restricted) {
    await checkDenied(force: false);
    await checkDenied(force: true);
    await checkDenied(force: false);
  } else {
    final battery = await FitbitAir.readBattery();
    check(
      battery.percent >= 0 && battery.percent <= 100,
      'invalid battery percentage',
    );
    await checkHandoff('ReadBattery');
  }

  if (_tap) {
    await Future<void>.delayed(const Duration(seconds: 12));
    final result = await FitbitAir.tap();
    check(
      result.verified && result.intensity == result.previousIntensity,
      'tap verification or strength restoration failed',
    );
    final metrics = await checkHandoff('Tap');
    check(metrics.firstAckMs != null, 'no tap acknowledgement');
  }
  check(await FitbitAir.isAirConnected(), 'Air disconnected after handoff');
  report('post-check signal=${await FitbitAir.readSignalStrength()}');
}

Future<void> checkDenied({required bool force}) async {
  final before = (await FitbitAirDiagnostics.readCommandMetrics()).length;
  try {
    await FitbitAir.readBattery(force: force);
    throw StateError('battery now readable, review firmware profile');
  } on FitbitAirException catch (error) {
    if (!error.batteryAccessDenied) rethrow;
  }
  final after = (await FitbitAirDiagnostics.readCommandMetrics()).length;
  check(
    after - before == (force ? 1 : 0),
    'wrong session count for force=$force',
  );
  if (force) await checkHandoff('ReadBattery');
  report('battery denied force=$force sessions=${after - before}');
}

Future<AirCommandMetrics> checkHandoff(String operation) async {
  final last = (await FitbitAirDiagnostics.readCommandMetrics()).last;
  report(
    '${last.operation} ms=${last.transportMs} handshake=${last.handshakeMs} '
    'retries=${last.handshakeRetries} ack=${last.firstAckMs} '
    'handoff=${last.handoffOutcome}/${last.handoffMs}',
  );
  check(
    last.operation == operation && last.handoffOutcome == 'reset_observed',
    'handoff not confirmed for $operation',
  );
  return last;
}
