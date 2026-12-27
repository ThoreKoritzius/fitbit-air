import 'dart:async';
import 'dart:convert';

import 'package:fitbit_air/fitbit_air.dart';
import 'package:fitbit_air/fitbit_air_diagnostics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'relay_settings.dart';

enum RelayTransition { starting, stopping }

class DemoAction {
  const DemoAction(
    this.run, {
    this.streaming = false,
    this.parameters,
    this.exclusive = true,
  });
  final FutureOr<void> Function() run;
  final bool streaming;
  final bool exclusive;
  final Map<String, Object?> Function()? parameters;
}

/// Shared by UI and tests. Conversation labels stay local and out of reports.
class DemoController extends ChangeNotifier {
  static const channel = MethodChannel('fitbit_air_example/calendar');
  final actions = <String, DemoAction>{};
  Future<void> Function()? cancelCurrent;
  Map<String, Object?> transportDiagnostics = {};

  /// Warm-link recoveries in the relay's process, from [transportDiagnostics].
  AirLinkHealth get linkHealth => AirLinkHealth.fromMap(transportDiagnostics);
  RelaySettings settings = const RelaySettings();
  AirWristPresenceEvent? lastWristObservation;
  AirBattery? battery;
  DateTime? batteryReadAt;
  bool batteryReading = false;
  bool signalReading = false;
  int? signalRssi;
  DateTime? signalReadAt;
  DateTime? _lastSignalAttempt;
  String? signalError;
  String? _signalErrorCode;
  bool _deviceVisible = false;
  bool get canReadSignal =>
      _deviceReadInFlight == null &&
      initialized &&
      !busy &&
      !previewing &&
      !changingRelay &&
      !batteryReading &&
      !signalReading &&
      !relayStopping &&
      (!relayRunning || relayReady) &&
      relayTransition == null &&
      bluetoothPermission &&
      bluetoothEnabled != false &&
      (_lastSignalAttempt == null ||
          DateTime.now().difference(_lastSignalAttempt!) >=
              const Duration(seconds: 15));

  void setDeviceVisible(bool visible) {
    _deviceVisible = visible;
    if (visible && _visible) unawaited(refreshSignalStrength());
  }

  Future<void> refreshSignalStrength({bool force = false}) {
    // Automatic checks must not compete with Google Health to reconnect.
    // The explicit Check signal action still works when the hint is stale.
    if (!canReadSignal ||
        (!force &&
            (airUnavailable ||
                (_connection != null && airConnected == null))) ||
        (!force &&
            _lastSignalAttempt != null &&
            DateTime.now().difference(_lastSignalAttempt!) <
                const Duration(minutes: 2))) {
      return Future<void>.value();
    }
    final task = _readSignalStrength();
    _deviceReadInFlight = task;
    return task.whenComplete(() => _deviceReadInFlight = null);
  }

  Future<void> _readSignalStrength() async {
    signalReading = true;
    _lastSignalAttempt = DateTime.now();
    signalError = null;
    _signalErrorCode = null;
    _changed();
    try {
      if (relayRunning) {
        final result = await channel
            .invokeMapMethod<String, Object?>('readRelaySignal')
            .timeout(const Duration(seconds: 30));
        signalRssi = result?['rssi'] as int?;
      } else {
        signalRssi = await FitbitAir.readSignalStrength();
      }
      if (signalRssi == null) throw StateError('No signal reading');
      signalReadAt = DateTime.now();
    } catch (error) {
      // Keep native messages and identifiers out of the copyable report.
      final code = switch (error) {
        FitbitAirException e => e.code,
        PlatformException e => e.code,
        TimeoutException _ => 'TIMEOUT',
        _ => 'UNKNOWN',
      };
      _signalErrorCode = code;
      signalError = switch (code) {
        'PERMISSION_DENIED' ||
        'BLUETOOTH_PERMISSION' ||
        'BLUETOOTH_DISABLED' ||
        'BLUETOOTH_OFF' ||
        'AIR_NOT_FOUND' ||
        'PAIRING_REQUIRED' => recoveryHint(code),
        'BUSY' => 'Air Relay is busy. Check the signal again shortly.',
        _ =>
          'Could not read the signal. Sync your Air in Google Health, then tap Check signal.',
      };
    } finally {
      signalReading = false;
      _changed();
    }
  }

  Future<void>? _deviceReadInFlight;
  Future<void>? _previewInFlight;
  bool get canQueueRelayStart =>
      (!busy || _previewInFlight != null) &&
      ((!batteryReading && !signalReading) || _deviceReadInFlight != null);
  String? get startWaitMessage =>
      _requestedRelayTransition != RelayTransition.starting
      ? null
      : _previewInFlight != null
      ? 'Finishing your test first…'
      : _deviceReadInFlight != null
      ? batteryReading
            ? 'Finishing battery check…'
            : 'Finishing device check…'
      : null;
  String? batteryError;
  String? batteryErrorCode;

  /// Android's last connection hint; null while unknown.
  bool? airConnected;

  /// Why the connection cannot be watched right now, such as `AIR_NOT_FOUND`.
  /// Kept apart from [airConnected]: Android has not reported a disconnect.
  String? connectionErrorCode;

  /// Automatic device reads wait; the user's own checks still run.
  bool get airUnavailable =>
      airConnected == false || connectionErrorCode != null;
  StreamSubscription<AirConnectionEvent>? _connection;
  Timer? _watchRetry;
  bool _visible = false;
  Timer? _automaticBatteryTimer;
  bool get batteryPending => batteryReading || _automaticBatteryTimer != null;
  DateTime? _lastBatteryAttempt;
  static const batteryFreshness = Duration(hours: 1);
  static const batteryResumeFreshness = Duration(minutes: 15);
  DateTime? _batteryResumedAt;

  String? _deniedFirmware;
  bool get _standardOnly =>
      firmware != null &&
      (FitbitAir.capabilitiesFor(firmware).battery == AirSupport.restricted ||
          firmware == _deniedFirmware);
  bool get batteryUnavailable =>
      battery == null &&
      (_standardOnly || batteryErrorCode == 'BATTERY_ACCESS_DENIED');

  Future<bool> openGoogleHealth() async {
    try {
      return await channel.invokeMethod<bool>('openGoogleHealth') ?? false;
    } on PlatformException {
      return false;
    }
  }

  bool get batteryStale =>
      battery != null &&
      (batteryError != null ||
          batteryReadAt == null ||
          DateTime.now().difference(batteryReadAt!) >= batteryFreshness);

  bool get _batteryRefreshDue =>
      batteryReadAt == null ||
      DateTime.now().difference(batteryReadAt!) >= batteryFreshness ||
      (_batteryResumedAt != null &&
          _batteryResumedAt!.difference(batteryReadAt!) >=
              batteryResumeFreshness);

  bool get _shouldUpdateBattery =>
      !_disposed &&
      _visible &&
      !airUnavailable &&
      setupCompleted &&
      canReadBattery &&
      !batteryUnavailable &&
      _batteryRefreshDue &&
      (_lastBatteryAttempt == null ||
          DateTime.now().difference(_lastBatteryAttempt!) >=
              const Duration(minutes: 15));

  void _scheduleBatteryUpdate() {
    if (!_shouldUpdateBattery) {
      _automaticBatteryTimer?.cancel();
      _automaticBatteryTimer = null;
      _scheduleFirmwareCheck();
      return;
    }
    // Let the screen settle and give a user's Start tap priority.
    _automaticBatteryTimer ??= Timer(const Duration(seconds: 3), () {
      _automaticBatteryTimer = null;
      if (!_shouldUpdateBattery) return;
      unawaited(refreshBattery());
    });
  }

  bool get canReadBattery =>
      _deviceIdle &&
      (batteryReadAt == null ||
          DateTime.now().difference(batteryReadAt!) >=
              const Duration(minutes: 1));

  bool get _deviceIdle =>
      _deviceReadInFlight == null &&
      initialized &&
      !busy &&
      !previewing &&
      !changingRelay &&
      (!relayRunning || relayReady) &&
      !relayStopping &&
      relayTransition == null &&
      !batteryReading &&
      !signalReading &&
      bluetoothPermission &&
      bluetoothEnabled != false;

  Future<void> refreshBattery() {
    if (!canReadBattery) return Future<void>.value();
    final task = _readBattery();
    _deviceReadInFlight = task;
    return task.whenComplete(() => _deviceReadInFlight = null);
  }

  /// Refresh on launch, after reconnect, and periodically while visible.
  String? firmware;
  DateTime? firmwareReadAt;
  String? dismissedFirmware;

  /// The firmware on which a battery read or vibration last succeeded here.
  /// That proves the secure session and settings still work on it.
  String? workingFirmware;
  DateTime? _lastFirmwareAttempt;
  Timer? _firmwareTimer;
  static const firmwareFreshness = Duration(hours: 1);
  bool _verifyFirmware = false;

  bool get _firmwareDue =>
      _verifyFirmware ||
      firmwareReadAt == null ||
      DateTime.now().difference(firmwareReadAt!) >= firmwareFreshness;

  bool get _shouldCheckFirmware =>
      !_disposed &&
      _visible &&
      !airUnavailable &&
      setupCompleted &&
      _deviceIdle &&
      _firmwareDue &&
      (_lastFirmwareAttempt == null ||
          DateTime.now().difference(_lastFirmwareAttempt!) >=
              const Duration(minutes: 15));

  void _scheduleFirmwareCheck() {
    if (!_shouldCheckFirmware) {
      _firmwareTimer?.cancel();
      _firmwareTimer = null;
      return;
    }
    _firmwareTimer ??= Timer(const Duration(seconds: 5), () {
      _firmwareTimer = null;
      if (!_shouldCheckFirmware) return;
      final task = _readFirmwareIfDue().then<void>((_) => _changed());
      _deviceReadInFlight = task;
      unawaited(task.whenComplete(() => _deviceReadInFlight = null));
    });
  }

  /// Null until the firmware is known.
  bool? get firmwareTested =>
      firmware == null ? null : FitbitAir.testedFirmware.contains(firmware);

  bool get firmwareWorks => firmware != null && workingFirmware == firmware;

  /// An untested firmware that has not worked here yet and was not dismissed.
  bool get showFirmwareNotice =>
      firmwareTested == false &&
      !batteryUnavailable &&
      !firmwareWorks &&
      dismissedFirmware != firmware;

  Future<void> _markFirmwareWorking() async {
    if (firmware == null || firmwareWorks) return;
    workingFirmware = firmware;
    _changed();
    try {
      await channel.invokeMethod<void>('saveDevice', {
        'workingFirmware': firmware,
      });
    } on PlatformException {
      // Re-confirmed by the next successful command.
    }
  }

  Future<void> dismissFirmwareNotice() async {
    dismissedFirmware = firmware;
    _changed();
    try {
      await channel.invokeMethod<void>('saveDevice', {
        'dismissedFirmware': firmware,
      });
    } on PlatformException {
      // The notice returns next launch; nothing else depends on it.
    }
  }

  Future<void> _invalidateBattery() async {
    battery = null;
    batteryReadAt = null;
    try {
      await channel.invokeMethod<void>('invalidateBattery', {
        'deniedFirmware': _deniedFirmware,
      });
    } on PlatformException {
      // The old reading is still removed from the current view.
    }
  }

  Future<void> recordFirmware(String? value) async {
    if (value == null || value.isEmpty || value.length > 64) return;
    final changed = value != firmware;
    firmware = value;
    firmwareReadAt = DateTime.now();
    _verifyFirmware = false;
    if (changed) {
      batteryError = null;
      batteryErrorCode = null;
      _lastBatteryAttempt = null;
      if (_deniedFirmware != value) _deniedFirmware = null;
      await _invalidateBattery();
    }
    _changed();
    try {
      await channel.invokeMethod<void>('saveDevice', {
        'firmware': value,
        'readAt': firmwareReadAt!.millisecondsSinceEpoch,
      });
    } on PlatformException {
      // A future launch will check again.
    }
  }

  Future<int?> _readFirmwareIfDue({bool force = false}) async {
    if (!force && !_firmwareDue) return null;
    _lastFirmwareAttempt = DateTime.now();
    try {
      final String? value;
      final int? level;
      if (relayRunning) {
        final info = await channel
            .invokeMapMethod<String, Object?>('readRelayDeviceInfo')
            .timeout(const Duration(seconds: 30));
        value = info?['firmware'] as String?;
        level = info?['batteryPercent'] as int?;
      } else {
        final info = await FitbitAir.readDeviceInfo();
        value = info.firmware;
        level = info.batteryPercent;
      }
      await recordFirmware(value);
      if (level != null && level >= 0 && level <= 100) return level;
    } catch (_) {
      // The firmware check is independent of secure battery support.
    }
    return null;
  }

  /// Consecutive unconfirmed alerts, newest first, ignoring skipped ones.
  List<Map<String, Object?>> get _recentFailures {
    final failures = <Map<String, Object?>>[];
    for (final entry in history) {
      final stage = entry['stage'];
      if (stage == 'verified') break;
      if (stage == 'failed' || stage == 'interrupted') failures.add(entry);
    }
    return failures;
  }

  /// Set when the last alerts did not reach the Air. One failure is normal
  /// (for example while Google Health syncs); two in a row are worth showing.
  AirFailureKind? get deliveryProblem {
    final failures = _recentFailures;
    if (failures.length < 2) return null;
    final kinds = failures
        .map((entry) => AirFailureKind.of(entry['errorCode'] as String? ?? ''))
        .toList();
    // Only a repeated compatibility failure suggests the Air has changed.
    if (kinds.take(3).length == 3 &&
        kinds.take(3).every((kind) => kind == AirFailureKind.compatibility)) {
      return AirFailureKind.compatibility;
    }
    return kinds.first == AirFailureKind.setup
        ? AirFailureKind.setup
        : AirFailureKind.temporary;
  }

  String? get lastFailureCode =>
      _recentFailures.firstOrNull?['errorCode'] as String?;

  Future<void> openReleases() =>
      channel.invokeMethod<void>('openRepository', {'page': 'releases'});
  Future<void> openIssues() =>
      channel.invokeMethod<void>('openRepository', {'page': 'issues'});
  Future<void> openPrivacyPolicy() =>
      channel.invokeMethod<void>('openRepository', {'page': 'privacy'});

  static String batteryFailureMessage(String code) => switch (code) {
    'BATTERY_ACCESS_DENIED' =>
      'This firmware doesn’t share battery level with Air Relay. Check Google Health for the latest reading.',
    'BATTERY_UNSUPPORTED' || 'BATTERY_REJECTED' =>
      'Your Air declined the battery request. Check for an Air Relay update.',
    'BATTERY_FORMAT' =>
      'Air Relay couldn’t read the battery data your Air returned. Check for an Air Relay update.',
    'HANDSHAKE_TIMEOUT' ||
    'DTLS' ||
    'AIR_NO_REPLY' ||
    'BATTERY_TIMEOUT' ||
    'TIMEOUT' =>
      'The secure battery check didn’t finish. Let Google Health finish syncing, then try again.',
    'BLUETOOTH_PERMISSION' =>
      'Allow Nearby devices access to check the battery.',
    'GATT_CONNECT' ||
    'GATT_DISCONNECTED' ||
    'AIR_NOT_FOUND' ||
    'BLUETOOTH_OFF' =>
      'Check that your Air is connected in Google Health, then try again.',
    _ => 'Could not update. Tap to try again.',
  };

  Future<void> _readBattery() async {
    _lastBatteryAttempt = DateTime.now();
    batteryReading = true;
    batteryError = null;
    batteryErrorCode = null;
    _changed();
    try {
      final standard = await _readFirmwareIfDue(force: _standardOnly);
      if (standard == null && _standardOnly) {
        await _invalidateBattery();
        return;
      }
      final value = standard != null
          ? AirBattery(percent: standard)
          : relayRunning
          ? AirBattery.fromMap(
              Map<String, Object?>.from(
                (await channel
                        .invokeMapMethod<String, Object?>('readRelayBattery')
                        .timeout(const Duration(seconds: 60))) ??
                    (throw const FitbitAirException(
                      'EMPTY_RESULT',
                      'Battery read unavailable.',
                    )),
              ),
            )
          : await FitbitAir.readBattery();
      final at = DateTime.now();
      battery = value;
      batteryReadAt = at;
      try {
        await channel.invokeMethod<void>('saveBattery', {
          'percent': value.percent,
          'onCharger': value.onCharger,
          'readAt': at.millisecondsSinceEpoch,
        });
      } catch (_) {
        batteryError =
            'Updated, but could not save this reading for next time.';
      }
      if (standard == null) await _markFirmwareWorking();
    } on PlatformException catch (error) {
      batteryErrorCode = error.code;
      if (error.code == 'BUSY') {
        _lastBatteryAttempt = DateTime.now().subtract(
          const Duration(minutes: 14, seconds: 30),
        );
        batteryError =
            'Waiting for notification delivery. Will try again shortly.';
      } else {
        batteryError = batteryFailureMessage(error.code);
      }
    } on FitbitAirException catch (error) {
      batteryErrorCode = error.code;
      batteryError = batteryFailureMessage(error.code);
    } catch (_) {
      batteryErrorCode = 'READ_FAILED';
      batteryError = 'Could not update. Tap to try again.';
    } finally {
      if (batteryErrorCode == 'BATTERY_ACCESS_DENIED') {
        await _readFirmwareIfDue(force: true);
        _deniedFirmware = firmware;
        await _invalidateBattery();
      }
      batteryReading = false;
      _changed();
    }
  }

  bool previewing = false;
  bool initialized = false;
  bool setupCompleted = false;
  int setupStep = 0;
  bool relayRunning = false;
  bool relayReady = false;
  bool relayStopping = false;

  /// Whether controls should show that settings are being saved. Longer relay
  /// work (start, stop, picking a contact) shows at once; a quick save shows
  /// only once it takes longer than [_slowSaveAfter], so switches don't dim
  /// and flash on every tap.
  bool get changingRelay => _changing || _slowSave;
  set changingRelay(bool value) => _changing = value;
  bool _changing = false;
  bool _slowSave = false;
  static const _slowSaveAfter = Duration(milliseconds: 400);
  Timer? _slowSaveTimer;

  /// Saves run one after another, so quick taps can't overlap.
  Future<void>? _saveTail;
  int _pendingSaves = 0;
  int _saveGeneration = 0;

  /// The phone's last rules, which optimistic changes are applied to.
  Map<String, Object?>? _rulesMap;
  RelayTransition? _requestedRelayTransition;

  /// Holds the button's intent until the native worker confirms its state.
  RelayTransition? get relayTransition =>
      _requestedRelayTransition ??
      (relayStopping
          ? RelayTransition.stopping
          : relayRunning && !relayReady
          ? RelayTransition.starting
          : null);

  bool access = false;
  bool listenerConnected = false;
  bool? bluetoothEnabled;
  bool bluetoothPermission = false;
  bool? notificationControlsAllowed;

  /// False when Android may pause Air Relay in the background to save battery.
  bool? batteryUnrestricted;

  /// The phone maker's battery management pauses optimized apps even with a
  /// foreground service (OPPO, Xiaomi and others); stock Android does not.
  bool pausesOptimizedApps = false;

  /// Phone maker, Android version and default Phone app, for the diagnostic report.
  Map<String, Object?> phoneInfo = const {};

  /// Recent call-like notifications (posting app and shape, never the caller)
  /// and what the relay did with them, for the diagnostic report.
  List<Map<String, Object?>> callSignals = const [];

  /// Worth suggesting unrestricted battery use: only where it matters.
  bool get suggestUnrestrictedBattery =>
      relayRunning && pausesOptimizedApps && batteryUnrestricted == false;
  bool? paired;
  String relayOutcome = 'Relay is off.';
  String? setupError;
  String appSearch = '';
  Set<String> selectedApps = {'com.google.android.calendar'};

  /// `double` (two pulses) or `single` (one tap); both keep the wearer's
  /// strength. Applies to the relay; persisted natively.
  String pulseStyle = 'single';
  List<Map<String, Object?>> apps = [];
  List<Map<String, Object?>> history = [];
  int captureRemainingMillis = 0;
  int unsupportedConversations = 0;
  Map<String, int> captureDiagnostics = {};

  /// Chats found in chat notifications while finding chats; saved ones are in [settings].
  List<SavedChat> conversationCandidates = [];
  int secureDurationSeconds = 30;
  Timer? _poll;
  bool _disposed = false;
  Future<void>? _refreshInFlight;
  bool _loadingApps = false;
  int _sequence = 0;
  final List<Map<String, Object?>> _trials = [];
  Map<String, Object?>? _activeTrial;
  final List<Map<String, Object?>> _observations = [];

  int get selectedInstalledAppCount =>
      apps.where((app) => selectedApps.contains(app['packageName'])).length;

  String get selectedAppsSummary {
    final count = apps.isEmpty
        ? selectedApps.length
        : selectedInstalledAppCount;
    return '$count ${count == 1 ? 'app' : 'apps'} selected';
  }

  /// What can buzz, for Home's status card, in one line: "For WhatsApp and
  /// calls", "For WhatsApp, Gmail and calls", "For 4 apps", "For calls".
  String get whatBuzzesSummary =>
      whatBuzzes(selectedApps, calls: settings.callAlertsEnabled);

  /// The same line for any set of apps, such as another mode's.
  String whatBuzzes(Set<String> selected, {required bool calls}) {
    final names = [
      for (final app in apps)
        if (selected.contains(app['packageName'])) app['label']! as String,
    ];
    final count = apps.isEmpty ? selected.length : names.length;
    final parts = [
      if (count > 0 && count <= 2 && names.length == count) ...names,
      if (count > 2 || (count > 0 && names.length != count))
        '$count ${count == 1 ? 'app' : 'apps'}',
      if (calls) 'calls',
    ];
    return switch (parts.length) {
      0 => 'Nothing chosen yet',
      1 => 'For ${parts.single}',
      _ =>
        'For ${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}',
    };
  }

  /// Whether anything can buzz: an installed app, or calls (which ring
  /// without any app chosen). Matches the phone's own check before starting.
  bool get buzzesSomething =>
      (selectedApps.isNotEmpty &&
          (apps.isEmpty || selectedInstalledAppCount > 0)) ||
      settings.callAlertsEnabled;

  bool get busy => _activeTrial != null;
  String? get operationId => _activeTrial?['operation'] as String?;
  bool get controlsBlocked =>
      busy || relayRunning || changingRelay || batteryReading || signalReading;
  List<Map<String, Object?>> get trials => List.unmodifiable(_trials);
  List<String> get actionIds => actions.keys.toList()..sort();

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    await refresh();
    await loadApps();
    try {
      final cache = await channel.invokeMapMethod<String, Object?>(
        'batteryCache',
      );
      _deniedFirmware = cache?['deniedFirmware'] as String?;
      final percent = cache?['percent'];
      final readAt = cache?['readAt'];
      if (percent is int &&
          percent >= 0 &&
          percent <= 100 &&
          readAt is int &&
          readAt > 0 &&
          readAt <= DateTime.now().millisecondsSinceEpoch) {
        battery = AirBattery(
          percent: percent,
          onCharger: cache?['onCharger'] as bool?,
        );
        batteryReadAt = DateTime.fromMillisecondsSinceEpoch(readAt);
      }
    } catch (_) {
      // A missing or invalid cache never blocks setup.
    }
    try {
      final device = await channel.invokeMapMethod<String, Object?>(
        'deviceCache',
      );
      final readAt = device?['readAt'];
      firmware = device?['firmware'] as String?;
      _verifyFirmware = firmware != null;
      if (_standardOnly && battery != null) await _invalidateBattery();
      if (firmware != null && readAt is int && readAt > 0) {
        firmwareReadAt = DateTime.fromMillisecondsSinceEpoch(readAt);
      }
      dismissedFirmware = device?['dismissedFirmware'] as String?;
      workingFirmware = device?['workingFirmware'] as String?;
    } catch (_) {
      // Unknown firmware only hides the compatibility notice.
    }
    try {
      final settings = await channel.invokeMapMethod<String, Object?>(
        'labSettings',
      );
      final duration = settings?['secureDurationSeconds'];
      if (duration is int && [30, 60, 90].contains(duration)) {
        secureDurationSeconds = duration;
      }
    } on PlatformException catch (error) {
      setupError = recoveryHint(error.code);
    } on MissingPluginException {
      // The status explains that this app needs Android.
    }
    initialized = true;
    _scheduleBatteryUpdate();
    _changed();
  }

  /// Only poll while a screen is visible. The native service owns background work.
  void setVisible(bool visible) {
    _poll?.cancel();
    _poll = null;
    if (visible && !_visible) _batteryResumedAt = DateTime.now();
    _visible = visible;
    if (!visible) {
      _stopWatchingConnection();
    }
    _scheduleBatteryUpdate();
    _watchConnectionIfAllowed();
    if (visible) {
      unawaited(refresh());
      _poll = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(refresh()),
      );
    }
  }

  void _stopWatchingConnection() {
    _watchRetry?.cancel();
    _watchRetry = null;
    unawaited(_connection?.cancel());
    _connection = null;
    airConnected = null;
    connectionErrorCode = null;
  }

  void _watchConnectionIfAllowed() {
    if (!_visible || _disposed) return;
    if (!bluetoothPermission || bluetoothEnabled == false) {
      _stopWatchingConnection();
      return;
    }
    if (_connection != null || _watchRetry != null) return;
    _connection = FitbitAir.watchConnection().listen(
      (event) {
        if (airUnavailable && event.connected == true) {
          _verifyFirmware = true;
        }
        connectionErrorCode = null;
        airConnected = event.connected;
        _scheduleBatteryUpdate();
        _changed();
      },
      onError: (Object error) {
        airConnected = null;
        connectionErrorCode = error is FitbitAirException
            ? error.code
            : 'UNKNOWN';
        _scheduleBatteryUpdate();
        _changed();
      },
      onDone: () {
        // Android can temporarily return no bonded Air during Bluetooth
        // startup. An ended subscription will never deliver a reconnect.
        _connection = null;
        if (!_visible || _disposed) return;
        airConnected = null;
        connectionErrorCode ??= 'STREAM_ENDED';
        _watchRetry = Timer(const Duration(seconds: 30), () {
          _watchRetry = null;
          _watchConnectionIfAllowed();
        });
        _scheduleBatteryUpdate();
        _changed();
      },
    );
  }

  Future<void> refresh({bool force = false}) async {
    if (_disposed) return;
    final previous = _refreshInFlight;
    if (previous != null) {
      await previous;
      if (!force || _disposed) return;
    }
    final task = _readStatus();
    _refreshInFlight = task;
    try {
      await task;
    } finally {
      if (identical(_refreshInFlight, task)) _refreshInFlight = null;
    }
  }

  Future<void> _readStatus() async {
    final generation = _saveGeneration;
    try {
      transportDiagnostics =
          await FitbitAirDiagnostics.readTransportDiagnostics();
    } on PlatformException {
      transportDiagnostics = {'available': false};
    } on MissingPluginException {
      transportDiagnostics = {'available': false};
    }
    try {
      final state = await channel.invokeMapMethod<String, Object?>('status');
      if (state == null || _disposed) return;
      setupCompleted = state['setupCompleted'] == true;
      setupStep = (state['setupStep'] as int? ?? 0).clamp(0, 4);
      relayRunning = state['running'] == true;
      relayReady = state['ready'] == true;
      relayStopping = state['stopping'] == true;
      access = state['access'] == true;
      listenerConnected = state['connected'] == true;
      bluetoothEnabled = state['bluetoothEnabled'] as bool?;
      bluetoothPermission = state['bluetoothPermission'] == true;
      notificationControlsAllowed =
          state['notificationControlsAllowed'] as bool?;
      batteryUnrestricted = state['batteryUnrestricted'] as bool?;
      pausesOptimizedApps = state['pausesOptimizedApps'] == true;
      phoneInfo = Map<String, Object?>.from(state['phone'] as Map? ?? const {});
      callSignals = [
        for (final signal in state['callSignals'] as List? ?? const [])
          Map<String, Object?>.from(signal as Map),
      ];
      relayOutcome = state['outcome'] as String? ?? 'Relay is off.';
      pulseStyle = state['pulseStyle'] == 'double' ? 'double' : 'single';
      // A save still on its way, or one made since this read began, already
      // shows its result; this older answer would flip its switch back.
      if (_pendingSaves == 0 && generation == _saveGeneration) {
        final selected = state['selectedApps'] as List?;
        if (selected != null) selectedApps = selected.cast<String>().toSet();
        final rules = state['rules'];
        _rulesMap = rules is Map ? Map<String, Object?>.from(rules) : null;
        settings = rules is Map
            ? RelaySettings.fromMap(rules)
            : RelaySettings(defaultPreset: VibrationPreset.parse(pulseStyle));
      }
      final conversations = Map<String, Object?>.from(
        state['conversations'] as Map? ?? const {},
      );
      captureRemainingMillis =
          conversations['captureRemainingMillis'] as int? ?? 0;
      unsupportedConversations = conversations['unsupported'] as int? ?? 0;
      const diagnosticKeys = {
        'seen',
        'existing',
        'ongoing',
        'summary',
        'missingId',
        'unusable',
        'nameOnly',
        'identified',
        'errors',
      };
      captureDiagnostics =
          Map<String, Object?>.from(
              conversations['diagnostics'] as Map? ?? const {},
            ).map((key, value) => MapEntry(key, value is int ? value : 0))
            ..removeWhere((key, value) => !diagnosticKeys.contains(key));
      conversationCandidates = [
        for (final item in conversations['candidates'] as List? ?? const [])
          SavedChat.fromMap(item as Map),
      ];
      history = (state['history'] as List? ?? [])
          .map((entry) => Map<String, Object?>.from(entry as Map))
          .toList();
      // A vibration confirmed after the firmware was read worked on it.
      final lastAttempt = history
          .where(
            (e) => const {
              'verified',
              'failed',
              'interrupted',
            }.contains(e['stage']),
          )
          .firstOrNull;
      final at = lastAttempt?['atMillis'];
      if (lastAttempt?['stage'] == 'verified' &&
          at is int &&
          firmwareReadAt != null &&
          at >= firmwareReadAt!.millisecondsSinceEpoch) {
        unawaited(_markFirmwareWorking());
      }
    } on PlatformException catch (error) {
      setupError = recoveryHint(error.code);
    } on MissingPluginException {
      setupError = 'This demo requires an Android phone.';
    } finally {
      _watchConnectionIfAllowed();
      _scheduleBatteryUpdate();
      if (_visible && _deviceVisible) unawaited(refreshSignalStrength());
      _changed();
    }
  }

  Future<void> loadApps() async {
    if (_loadingApps || _disposed) return;
    _loadingApps = true;
    try {
      final result = await channel.invokeListMethod<Object?>('apps');
      if (!_disposed) {
        apps = (result ?? [])
            .map((app) => Map<String, Object?>.from(app! as Map))
            .toList();
      }
    } on PlatformException catch (error) {
      setupError = recoveryHint(error.code);
    } on MissingPluginException {
      // Android support is explained by refresh().
    } finally {
      _loadingApps = false;
      _changed();
    }
  }

  List<Map<String, Object?>> get filteredApps {
    final query = appSearch.trim().toLowerCase();
    final result = apps
        .where(
          (app) => '${app['label']} ${app['packageName']}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    result.sort((a, b) {
      final selected =
          (selectedApps.contains(b['packageName']) ? 1 : 0) -
          (selectedApps.contains(a['packageName']) ? 1 : 0);
      return selected != 0
          ? selected
          : (a['label'] as String).toLowerCase().compareTo(
              (b['label'] as String).toLowerCase(),
            );
    });
    return result;
  }

  void searchApps(String query) {
    appSearch = query;
    _changed();
  }

  Future<void> selectApp(String packageName, bool selected) async {
    final packages = {...selectedApps};
    selected ? packages.add(packageName) : packages.remove(packageName);
    await _saveSelectedApps(packages);
  }

  Future<void> selectAllApps(bool selected) => setAppsSelected([
    for (final app in apps) app['packageName']! as String,
  ], selected);

  /// Turns [packages] on or off and leaves every other app as it is.
  Future<void> setAppsSelected(Iterable<String> packages, bool selected) =>
      _saveSelectedApps(
        selected
            ? {...selectedApps, ...packages}
            : selectedApps.difference(packages.toSet()),
      );

  Future<void> _saveSelectedApps(Set<String> packages) =>
      _save('selectApps', {'packages': packages.toList()}, selected: packages);

  Future<void> setPulseStyle(String style) async {
    if (style != 'double' && style != 'single') {
      throw ArgumentError.value(style, 'style');
    }
    await _relayCall('setPulseStyle', {'style': style});
  }

  Future<void> saveAppRule(
    String packageName,
    bool enabled,
    VibrationPreset? preset, {
    int? repeatSeconds,
  }) => _save(
    'saveAppRule',
    {
      'packageName': packageName,
      'enabled': enabled,
      'repeatSeconds': ?repeatSeconds,
      'preset': preset?.id,
    },
    selected: enabled
        ? {...selectedApps, packageName}
        : selectedApps.difference({packageName}),
  );

  /// Adds a found chat, or changes a saved chat's vibration. Applies while the relay runs.
  Future<void> saveChat(String id, VibrationPreset? preset) =>
      _relayCall('saveChat', {'id': id, 'preset': preset?.id});
  Future<void> removeChat(String id) => _relayCall('removeChat', {'id': id});

  /// In [packageName], only saved chats buzz when [enabled].
  Future<void> setOnlySavedChats(String packageName, bool enabled) => _save(
    'setOnlySavedChats',
    {'packageName': packageName, 'enabled': enabled},
    rules: {
      'onlySavedChats': enabled
          ? {...settings.onlySavedChats, packageName}.toList()
          : settings.onlySavedChats.difference({packageName}).toList(),
    },
  );

  /// The app's name on this phone, or a known chat app's name.
  String appLabel(String packageName) =>
      apps
          .where((app) => app['packageName'] == packageName)
          .map((app) => app['label'] as String?)
          .firstOrNull ??
      knownChatApps[packageName] ??
      'Chat app';

  /// Lists chats from current chat notifications and listens for new ones for ten minutes.
  Future<void> findChats(bool listen) =>
      _relayCall('captureConversations', {'enabled': listen});

  /// A copy of the active mode under [name], switched on.
  Future<void> createMode(String name, String icon) =>
      _relayCall('createMode', {'name': name.trim(), 'icon': icon});
  Future<void> switchMode(String id) => _relayCall('switchMode', {'id': id});
  Future<void> editMode(String id, String name, String icon) =>
      _relayCall('editMode', {'id': id, 'name': name.trim(), 'icon': icon});
  Future<void> deleteMode(String id) => _relayCall('deleteMode', {'id': id});

  Future<void> saveDefaultPreset(VibrationPreset preset) => _save(
    'saveDefaultPreset',
    {'preset': preset.id},
    rules: {'defaultPreset': preset.id},
  );
  Future<void> setPause(int minutes) =>
      _relayCall('setPause', {'minutes': minutes});
  Future<void> saveQuietHours(bool enabled, int start, int end) => _save(
    'saveQuietHours',
    {'enabled': enabled, 'startMinute': start, 'endMinute': end},
    rules: {'quietEnabled': enabled, 'startMinute': start, 'endMinute': end},
  );

  Future<void> setOnlyWhileAsleep(bool enabled) => _save(
    'setOnlyWhileAsleep',
    {'enabled': enabled},
    rules: {'onlyWhileAsleep': enabled},
  );

  Future<void> setCallAlertsEnabled(bool enabled) => _save(
    'setCallAlertsEnabled',
    {'enabled': enabled},
    rules: {'callAlertsEnabled': enabled},
  );

  /// Calls from calling apps (WhatsApp, Signal, Telegram, …), even when
  /// regular messages from those apps are muted.
  Future<void> setAppCallsEnabled(bool enabled) => _save(
    'setAppCallsEnabled',
    {'enabled': enabled},
    rules: {'callAppCalls': enabled},
  );

  /// Opens the phone's contact picker; returns the added caller's name, or
  /// null if nothing was picked.
  Future<String?> pickCaller() async {
    changingRelay = true;
    setupError = null;
    _changed();
    try {
      final added = await channel.invokeMapMethod<String, Object?>(
        'pickCaller',
      );
      await refresh(force: true);
      return added?['label'] as String?;
    } on PlatformException catch (error) {
      setupError = switch (error.code) {
        'NO_CONTACTS_APP' =>
          'No contacts app on this phone can pick a contact.',
        'PICK_CALLER' => error.message ?? 'Could not add that contact.',
        _ => recoveryHint(error.code),
      };
      rethrow;
    } finally {
      changingRelay = false;
      _changed();
    }
  }

  Future<void> removeCaller(String id) =>
      _relayCall('removeCaller', {'id': id});

  /// Which calls still ring during quiet hours and pauses: picked [callers],
  /// and anyone calling again within 15 minutes ([repeat]). Null keeps one as is.
  Future<void> setUrgentCalls({bool? callers, bool? repeat}) => _save(
    'setUrgentCalls',
    {'callers': ?callers, 'repeat': ?repeat},
    rules: {'callUrgentCallers': ?callers, 'callRepeatCallers': ?repeat},
  );

  /// Only picked callers ring when [enabled].
  Future<void> setOnlyCallers(bool enabled) => _save(
    'setOnlyCallers',
    {'enabled': enabled},
    rules: {'callOnlyCallers': enabled},
  );

  /// [ring] pulses until the call stops ringing; otherwise [preset] plays once.
  Future<void> saveCallPreset(VibrationPreset preset, {bool ring = false}) =>
      _relayCall('saveCallPreset', {'preset': preset.id, 'ring': ring});

  Future<void> saveToneRules({
    required bool enabled,
    VibrationPreset? urgent,
    VibrationPreset? negative,
    VibrationPreset? neutral,
  }) => _save(
    'saveToneRules',
    {
      'enabled': enabled,
      'urgent': urgent?.id,
      'negative': negative?.id,
      'neutral': neutral?.id,
    },
    rules: {
      'toneEnabled': enabled,
      'toneUrgent': urgent?.id,
      'toneNegative': negative?.id,
      'toneNeutral': neutral?.id,
    },
  );

  /// Replaces all keyword rules; order decides which rule wins.
  Future<void> saveKeywordRules(List<KeywordRule> rules) =>
      _relayCall('saveKeywordRules', {
        'rules': [for (final rule in rules) rule.toMap()],
      });

  Future<void> previewPreset(VibrationPreset preset) {
    if (_previewInFlight != null) {
      return Future<void>.error(StateError('Wait for the current test.'));
    }
    final task = _previewPreset(preset);
    _previewInFlight = task;
    return task.whenComplete(() => _previewInFlight = null);
  }

  Future<void> _previewPreset(VibrationPreset preset) async {
    if (preset == VibrationPreset.mute) {
      throw ArgumentError('Silent rules cannot vibrate.');
    }
    if (busy ||
        changingRelay ||
        previewing ||
        batteryReading ||
        signalReading) {
      throw StateError('Wait for the current operation.');
    }
    if (relayRunning) {
      if (!relayReady || relayStopping) {
        throw StateError('Wait until the relay is ready.');
      }
      previewing = true;
      _changed();
      try {
        await channel.invokeMethod<void>('previewPreset', {
          'preset': preset.id,
        });
      } finally {
        previewing = false;
        await refresh();
        _changed();
      }
    } else {
      final id = 'preview-${preset.id}';
      actions[id] = DemoAction(() async {
        if (preset == VibrationPreset.doublePulse) {
          final result = await FitbitAir.vibrate();
          if (!result.verified || !result.restored) {
            throw const FitbitAirException(
              'UNVERIFIED',
              'Restoration was not verified.',
            );
          }
        } else {
          final result = await FitbitAir.tap(
            intensity: preset.intensity,
            pulses: preset.pulses,
          );
          if (!result.verified) {
            throw const FitbitAirException(
              'UNVERIFIED',
              'Tap was not verified.',
            );
          }
        }
      }, parameters: () => {'preset': preset.id});
      await runAction(id);
    }
  }

  /// Find my Air is ringing the Air.
  bool findRinging = false;

  /// Find my Air: strong pulses about once a second until [stopFindRing] or
  /// 30 seconds. Through the relay when it holds the Air, otherwise directly.
  /// Only ever started by the user.
  Future<void> ringToFind() async {
    if (findRinging) return;
    if (busy || changingRelay || previewing || batteryReading) {
      throw StateError('Wait for the current operation.');
    }
    findRinging = true;
    _changed();
    try {
      if (relayRunning) {
        if (!relayReady || relayStopping) {
          throw StateError('Wait until the relay is ready.');
        }
        await channel.invokeMethod<void>('findRing');
      } else {
        actions['find-ring'] = DemoAction(() async {
          final result = await FitbitAir.ring(
            intensity: HapticIntensity.high,
            gap: const Duration(milliseconds: 800),
            maximum: findRingLength,
          );
          if (result.pulses == 0) {
            throw const FitbitAirException(
              'AIR_NO_REPLY',
              'The ring did not reach your Air.',
            );
          }
        });
        await runAction('find-ring');
      }
    } finally {
      findRinging = false;
      _changed();
    }
  }

  /// Ends a Find my Air ring; nothing happens when none runs.
  Future<void> stopFindRing() async {
    if (!findRinging) return;
    if (relayRunning) {
      await channel.invokeMethod<void>('stopFindRing');
    } else {
      await FitbitAir.stopRing().catchError((Object _) {});
    }
  }

  /// How long Find my Air rings at most; matches the relay's limit.
  static const findRingLength = Duration(seconds: 30);

  void recordWristObservation(AirWristPresenceEvent observation) {
    lastWristObservation = observation;
    _changed();
  }

  /// Saves on the phone, in order. [selected] and [rules] show the expected
  /// result straight away; the phone's answer replaces them, so a failed save
  /// is undone.
  Future<void> _relayCall(String method, [Object? arguments]) =>
      _save(method, arguments);

  Future<void> _save(
    String method,
    Object? arguments, {
    Set<String>? selected,
    Map<String, Object?>? rules,
  }) {
    _pendingSaves++;
    _saveGeneration++;
    setupError = null;
    if (selected != null) selectedApps = selected;
    final known = _rulesMap;
    if (rules != null && known != null) {
      _rulesMap = {...known, ...rules};
      settings = RelaySettings.fromMap(_rulesMap!);
    }
    _slowSaveTimer ??= Timer(_slowSaveAfter, () {
      _slowSave = true;
      _changed();
    });
    _changed();
    // Starts at once when nothing is queued; otherwise after the earlier save.
    final previous = _saveTail;
    final result = previous == null
        ? _send(method, arguments)
        : previous.then((_) => _send(method, arguments));
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _saveTail = tail;
    tail.whenComplete(() {
      if (identical(_saveTail, tail)) _saveTail = null;
    });
    return result;
  }

  Future<void> _send(String method, Object? arguments) async {
    try {
      await channel.invokeMethod<void>(method, arguments);
    } on PlatformException catch (error) {
      setupError = recoveryHint(error.code);
      rethrow;
    } finally {
      _pendingSaves--;
      if (_pendingSaves == 0) {
        _slowSaveTimer?.cancel();
        _slowSaveTimer = null;
        _slowSave = false;
      }
      // Also after a failure, so an optimistic change is undone.
      await refresh(force: true);
      _changed();
    }
  }

  bool get setupRequirementsMet =>
      bluetoothPermission &&
      bluetoothEnabled == true &&
      paired == true &&
      access &&
      listenerConnected &&
      buzzesSomething;

  Future<void> rememberSetupStep(int value) async {
    setupStep = value.clamp(0, 4);
    try {
      await channel.invokeMethod<void>('saveSetupStep', {'step': setupStep});
    } on PlatformException {
      // Setup remains usable if its resume position cannot be saved.
    } on MissingPluginException {
      // Older example hosts restart setup at the first step.
    }
  }

  Future<void> completeSetup() async {
    if (!setupRequirementsMet) {
      throw StateError(
        'Finish the connection, notification and app steps first.',
      );
    }
    await channel.invokeMethod<void>('completeSetup');
    setupCompleted = true;
    _changed();
  }

  Future<void> checkPaired() async {
    paired = await FitbitAir.isAirPaired();
    await refresh();
    _changed();
  }

  Future<void> startRelay() async {
    if (!canQueueRelayStart ||
        changingRelay ||
        _requestedRelayTransition != null) {
      throw StateError('Wait for the current operation.');
    }
    if (relayRunning) return;
    if (!buzzesSomething) throw StateError('Turn on an app or calls first.');
    _requestedRelayTransition = RelayTransition.starting;
    changingRelay = true;
    setupError = null;
    _changed();
    try {
      final waiting = [
        _previewInFlight,
        _deviceReadInFlight,
      ].whereType<Future<void>>();
      await Future.wait(
        waiting.map(
          (task) => task.then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {},
          ),
        ),
      );
      if (_disposed) return;
      await checkPaired();
      if (paired != true) {
        setupError = 'Pair the Air in Google Health, then check again.';
        return;
      }
      await channel.invokeMethod<void>('start');
      await refresh(force: true);
    } on PlatformException catch (error) {
      setupError = recoveryHint(error.code);
    } on FitbitAirException catch (error) {
      setupError = recoveryHint(error.code);
    } finally {
      _requestedRelayTransition = null;
      changingRelay = false;
      _changed();
    }
  }

  Future<void> stopRelay() async {
    if (_requestedRelayTransition == RelayTransition.stopping ||
        relayStopping) {
      return;
    }
    if (_requestedRelayTransition == RelayTransition.starting) {
      throw StateError('Wait until the start request finishes.');
    }
    _requestedRelayTransition = RelayTransition.stopping;
    _changed();
    try {
      await _relayCall('stop');
    } finally {
      _requestedRelayTransition = null;
      _changed();
    }
  }

  Future<void> stopRelayAndWait() async {
    await stopRelay();
    final deadline = DateTime.now().add(const Duration(seconds: 55));
    while (relayRunning) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          'The relay is still finishing a command. Wait for it to stop.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await refresh();
    }
  }

  Future<void> testRelay() {
    if (!relayRunning || !relayReady) {
      throw StateError('Wait until the relay is listening.');
    }
    return _relayCall('testPulse');
  }

  /// Calls are on but phone access was never answered, as after updating:
  /// worth asking once on Home. Declining hides it; the calls sheet still offers it.
  bool get suggestPhoneAccess =>
      settings.callAlertsSupported &&
      settings.callAlertsEnabled &&
      !phoneCallAccess &&
      phoneInfo['callStateDeclined'] != true;

  /// Whether phone calls come straight from Android's call state (the Phone permission).
  bool get phoneCallAccess => phoneInfo['callStateAccess'] == true;

  /// Asks for the Phone permission. Once Android stops asking, opens App info
  /// if [openSettings], else does nothing.
  Future<void> allowPhoneCalls({bool openSettings = true}) => channel
      .invokeMethod<void>('allowPhoneCalls', {'openSettings': openSettings});

  Future<void> allowNotificationControls() async {
    await channel.invokeMethod<void>('allowNotificationControls');
    await refresh(force: true);
  }

  Future<void> openAppSettings() => channel.invokeMethod<void>('appSettings');

  /// Air Relay's battery page where the phone supports it, else App info.
  Future<void> openBatterySettings() =>
      channel.invokeMethod<void>('batterySettings');

  Future<void> openNotificationControlsSettings() =>
      channel.invokeMethod<void>('notificationControlsSettings');

  Future<void> retryNotificationAccess() async {
    await channel.invokeMethod<void>('retryNotificationAccess');
    await refresh(force: true);
  }

  Future<void> openAccessSettings() => channel.invokeMethod<void>('settings');
  Future<void> openBluetoothSettings() =>
      channel.invokeMethod<void>('bluetoothSettings');
  Future<void> clearHistory() => _relayCall('clearHistory');

  Future<void> saveDuration(int seconds) async {
    if (busy) throw StateError('Finish the active trial first.');
    if (![30, 60, 90].contains(seconds)) throw ArgumentError.value(seconds);
    await channel.invokeMethod<void>('setLabSettings', {
      'secureDurationSeconds': seconds,
    });
    secureDurationSeconds = seconds;
    _changed();
  }

  /// Same named operations for buttons and device integration tests.
  Future<void> runAction(String id) async {
    final auxiliary = actions[id];
    if (auxiliary != null && !auxiliary.exclusive) {
      await auxiliary.run();
      return;
    }
    if (busy ||
        changingRelay ||
        previewing ||
        batteryReading ||
        signalReading) {
      throw StateError('An operation is already running.');
    }
    if (relayRunning) {
      throw StateError('Stop the relay before a device operation.');
    }
    final action = actions[id];
    if (action == null) {
      throw ArgumentError.value(id, 'id', 'Unknown operation');
    }
    final trial = <String, Object?>{
      'id': 'trial-${++_sequence}',
      'operation': id,
      'parameters': action.parameters?.call() ?? <String, Object?>{},
      'startedAt': DateTime.now().toUtc().toIso8601String(),
      'outcome': 'running',
      'observations': <Map<String, Object?>>[],
    };
    _activeTrial = trial;
    _trials.insert(0, trial);
    if (_trials.length > 20) _trials.removeLast();
    _changed();
    try {
      await action.run();
      if (!action.streaming && identical(_activeTrial, trial)) {
        finishOperation();
      }
    } catch (error) {
      failOperation(error);
      finishOperation();
      rethrow;
    }
  }

  void observe(String kind, [Map<String, Object?> metadata = const {}]) {
    const allowed = {
      'phase',
      'eventIds',
      'eventNames',
      'observationMillis',
      'receivedPosts',
      'payloadLength',
      'marker',
      'model',
      'firmware',
    };
    final event = <String, Object?>{
      'kind': kind,
      'receivedAt': DateTime.now().toUtc().toIso8601String(),
      ...Map.fromEntries(
        metadata.entries.where((entry) => allowed.contains(entry.key)),
      ),
    };
    final trial = _activeTrial;
    if (trial != null) {
      final observations = trial['observations']! as List<Map<String, Object?>>;
      observations.add(event);
      if (observations.length > 100) observations.removeAt(0);
    } else {
      _observations.add(event);
      if (_observations.length > 100) _observations.removeAt(0);
    }
    _changed();
  }

  void mark(String marker) {
    const markers = {
      'felt_vibration',
      'off_wrist',
      'on_wrist',
      'tap_attempt',
      'led_seen',
      'alarm_started',
      'alarm_dismiss_attempt',
      'alarm_stopped',
    };
    if (!markers.contains(marker)) throw ArgumentError.value(marker);
    observe('manual_marker', {'marker': marker});
  }

  void setOutcome(String outcome) {
    if (_activeTrial == null) return;
    _activeTrial!['outcome'] = outcome;
    _changed();
  }

  void failOperation(Object error) {
    if (_activeTrial == null) return;
    final code = error is FitbitAirException
        ? error.code
        : error is PlatformException
        ? error.code
        : 'DEMO_ERROR';
    if (code == 'CANCELLED') {
      _activeTrial!['outcome'] = 'cancelled';
    } else if (_activeTrial!['outcome'] != 'interrupted' &&
        _activeTrial!['outcome'] != 'cancelled') {
      _activeTrial!['outcome'] = 'failed';
    }
    _activeTrial!['errorCode'] = code;
    _changed();
  }

  void finishOperation([String? outcome]) {
    final trial = _activeTrial;
    if (trial == null) return;
    if (outcome != null) trial['outcome'] = outcome;
    if (trial['outcome'] == 'running') trial['outcome'] = 'completed';
    trial['durationMillis'] = DateTime.now()
        .toUtc()
        .difference(DateTime.parse(trial['startedAt']! as String))
        .inMilliseconds;
    trial['endedAt'] = DateTime.now().toUtc().toIso8601String();
    _activeTrial = null;
    _changed();
  }

  Map<String, Object?> report() => {
    'schemaVersion': 1,
    'demoVersion': appVersion,
    'firmware': firmware,
    'firmwareTested': firmwareTested,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'signal': {
      'lastAttempt': _lastSignalAttempt?.toUtc().toIso8601String(),
      'lastSuccess': signalReadAt?.toUtc().toIso8601String(),
      'errorCode': _signalErrorCode,
      'connectionHint': airConnected,
      'connectionErrorCode': connectionErrorCode,
    },
    'battery': {
      'hasReading': battery != null,
      'readAt': batteryReadAt?.toUtc().toIso8601String(),
      'refreshing': batteryReading,
      'errorCode': batteryErrorCode,
      'connectionHint': airConnected,
    },
    'relay': {
      'running': relayRunning,
      // Message tone and keyword categories stay on screen; shared reports leave them out.
      'history': [
        for (final entry in history) {...entry}..remove('tone'),
      ],
      'onlySavedChatAppCount': settings.onlySavedChats.length,
      'savedChatCount': settings.chats.length,
      'captureDiagnostics': captureDiagnostics,
    },
    'transport': transportDiagnostics,
    'phone': {
      ...phoneInfo,
      'listenerConnected': listenerConnected,
      'batteryUnrestricted': batteryUnrestricted,
      'pausesOptimizedApps': pausesOptimizedApps,
    },
    'calls': {
      'supported': settings.callAlertsSupported,
      'enabled': settings.callAlertsEnabled,
      'appCalls': settings.callAppCalls,
      'ring': settings.callRing,
      'preset': settings.callPreset.id,
      // Only the count: names and numbers of callers stay on the phone.
      'onlyCallers': settings.callOnlyCallers,
      'callerCount': settings.callers.length,
      // Which calls get through quiet hours; never who.
      'quietHoursCallers': settings.callUrgentCallers,
      'quietHoursRepeatCallers': settings.callRepeatCallers,
      'recentSignals': callSignals,
    },
    'settings': {
      // Only how many and which position: mode names can name people.
      'modeCount': settings.modes.length,
      'activeModeIndex': settings.modes.indexWhere(
        (mode) => mode.id == settings.activeModeId,
      ),
      'defaultPreset': settings.defaultPreset.id,
      'appRuleCount': settings.apps.length,
      'chatOverrideCount': settings.chats.where((c) => c.preset != null).length,
      'silenceReason': settings.silenceReason,
      'quietEnabled': settings.quietEnabled,
      'toneEnabled': settings.toneEnabled,
      // Only the count: keywords can name people or topics.
      'keywordRuleCount': settings.keywordRules.length,
    },
    'trials': _trials,
    'manualObservations': _observations,
  };
  String exportJson() => const JsonEncoder.withIndent('  ').convert(report());

  /// Must match `version` in pubspec.yaml; a test checks this.
  static const appVersion = '0.6.2';

  static String recoveryHint(String code) => switch (code) {
    'TIMEOUT' =>
      'The command timed out; delivery is uncertain. Check the Air and Google Health before testing again. No automatic retry.',
    'BUSY' =>
      'Another operation owns the device. Stop that operation and try again.',
    'NOTIFICATION_ACCESS' =>
      'Enable notification access and wait for the listener to connect.',
    'BLUETOOTH_DISABLED' ||
    'BLUETOOTH_OFF' => 'Turn on Bluetooth, then try again.',
    'AIR_NOT_FOUND' ||
    'PAIRING_REQUIRED' => 'Pair the Air in Google Health, then check again.',
    'HANDSHAKE_TIMEOUT' =>
      'The Air did not accept a secure session, probably because Google Health was using it. No vibration was sent; try again shortly.',
    'AIR_NO_REPLY' =>
      'Your Air didn’t answer, so no vibration was sent. Keep it near the phone and try again in a few seconds. If this keeps happening, turn Bluetooth off and on.',
    'HAPTIC_UNCONFIRMED' =>
      'Your Air stopped answering partway. It may have vibrated; keep it near the phone before trying again.',
    'CANNOT_CANCEL_WRITE' =>
      'This haptic must finish verification and restoration. Wait for completion.',
    'GATT_NOT_ESTABLISHED' =>
      'Bluetooth could not connect. Sync your Air in Google Health, then try again.',
    'GATT_CONNECT' || 'GATT_DISCONNECTED' =>
      'Keep the Air near the phone and check Google Health. Delivery may be uncertain; no automatic retry.',
    'HEART_RATE_UNAVAILABLE' || 'HEART_RATE_TIMEOUT' =>
      'Enable Share heart rate in Google Health before reading or streaming.',
    'SERVICE_STOPPED' =>
      'The relay stopped before reporting a result. Delivery is uncertain; no automatic retry.',
    'PERMISSION_DENIED' || 'BLUETOOTH_PERMISSION' =>
      'Open Android settings for Air Relay, tap Permissions and allow Nearby devices.',
    'NATIVE_UNAVAILABLE' =>
      'This phone’s processor isn’t supported by Air Relay yet.',
    _ when AirFailureKind.of(code) == AirFailureKind.compatibility =>
      'Your Air answered in an unexpected way ($code). If this keeps happening after a firmware update, check for an Air Relay update.',
    _ =>
      'Operation failed ($code). Check permissions, Bluetooth and the paired Air. No automatic retry.',
  };

  @override
  void dispose() {
    _disposed = true;
    _automaticBatteryTimer?.cancel();
    _firmwareTimer?.cancel();
    _poll?.cancel();
    _stopWatchingConnection();
    super.dispose();
  }
}
