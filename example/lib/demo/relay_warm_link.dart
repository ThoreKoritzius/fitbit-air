import 'dart:async';

import 'package:fitbit_air/fitbit_air.dart';

/// The native watchdog takes over only after it finds a bonded Air.
/// During Bluetooth startup the bonded device list may still be empty.
/// Retrying registration never asks Android to originate a connection.
class RelayWarmLink {
  Timer? _retry;
  bool _closed = false;
  bool get closed => _closed;

  Future<void> start() async {
    if (_closed) return;
    try {
      await FitbitAir.keepLinkWarm(true);
    } on FitbitAirException catch (error) {
      // Commands can still connect directly. Do not retry permission errors.
      if (!_closed &&
          const {'AIR_NOT_FOUND', 'BLUETOOTH_OFF'}.contains(error.code)) {
        _retry = Timer(const Duration(seconds: 30), start);
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    unawaited(FitbitAir.keepLinkWarm(false).catchError((Object _) {}));
  }
}
