import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';

import 'fitbit_air.dart';

/// The known setting-based haptic operations, not arbitrary waveforms.
enum AirHapticKind {
  /// Two setting changes; attempts to restore and verify the prior intensity.
  preview,

  /// One setting change; intentionally retains the alternate intensity.
  singlePulse,

  /// One pulse at the wearer's strength, which is retained; see [FitbitAir.tap].
  tap,
}

/// A host-authenticated command with an application-assigned unique ID.
///
/// A caller-assigned [id] must be nonblank and at most 128 UTF-16 code units.
/// Use [AirHapticCommand.fromEventKey] for long keys such as Android
/// `StatusBarNotification.key` values.
///
/// Authenticate/authorize the sender before constructing this. The SDK does
/// not authenticate push payloads, request notification access, or wake an app.
class AirHapticCommand {
  AirHapticCommand({
    required this.id,
    required this.expiresAt,
    this.kind = AirHapticKind.preview,
    this.intensity,
    this.tapCount = 1,
  }) {
    if (tapCount < 1 ||
        tapCount > 4 ||
        (tapCount != 1 && (kind != AirHapticKind.tap || intensity != null))) {
      throw ArgumentError(
        'Use 1–4 taps at the current strength for a pattern.',
      );
    }
    if (intensity != null && kind != AirHapticKind.tap) {
      throw ArgumentError('An explicit intensity requires AirHapticKind.tap.');
    }
    if (id.trim().isEmpty || id.length > 128) {
      throw ArgumentError.value(id, 'id', 'Must contain 1–128 characters.');
    }
  }

  /// Creates a command ID from a stable [source] namespace and [eventKey].
  ///
  /// The ID is the lowercase SHA-256 hex digest of the UTF-8 encoded JSON
  /// array `[source, eventKey]`. Both inputs must be nonblank. Use the same
  /// pair for retries and a distinct event key for each new message. For
  /// example, if Android reuses a notification key for a whole conversation,
  /// include a stable message ID or original message timestamp in [eventKey].
  factory AirHapticCommand.fromEventKey({
    required String source,
    required String eventKey,
    required DateTime expiresAt,
    AirHapticKind kind = AirHapticKind.preview,
    int tapCount = 1,
    HapticIntensity? intensity,
  }) {
    if (source.trim().isEmpty) {
      throw ArgumentError('source must not be blank.');
    }
    if (eventKey.trim().isEmpty) {
      throw ArgumentError('eventKey must not be blank.');
    }
    final encoded = utf8.encode(jsonEncode([source, eventKey]));
    return AirHapticCommand(
      id: sha256.convert(encoded).toString(),
      expiresAt: expiresAt,
      kind: kind,
      tapCount: tapCount,
      intensity: intensity,
    );
  }

  /// A nonblank ID of at most 128 UTF-16 code units.
  final String id;
  final DateTime expiresAt;
  final AirHapticKind kind;

  /// Number of verified taps in one session. Only applies to [AirHapticKind.tap].
  final int tapCount;

  /// Optional persistent strength for a single tap; null keeps current strength.
  final HapticIntensity? intensity;
}

enum AirHapticDispatchStatus {
  /// The SDK completed verification. Not a physical-delivery receipt.
  completed,
  duplicate,
  expired,
  queueFull,
  closed,

  /// Includes BUSY, timeout, disconnect, and restore/verification failures.
  failed,
}

class AirHapticDispatchResult {
  const AirHapticDispatchResult(
    this.status, {
    this.error,
    this.attempts = 1,
    this.resetObserved = false,
  });

  /// True only for a tap with a confirmed tracker reset during handoff.
  final bool resetObserved;
  final AirHapticDispatchStatus status;
  final FitbitAirException? error;

  /// 0 for expiry before dispatch, 2 when the command was retried after a failure that reached nothing on
  /// the Air; see [AirHapticDispatcher.retryUnsent].
  final int attempts;
}

/// Bounded, in-memory notification-command dispatch in one Dart isolate.
///
/// Reuse one dispatcher. Accepted IDs are remembered even after failure: a lost
/// response can mean a command physically ran, so such failures are never
/// retried. The one exception is [retryUnsent]: a failure raised before any
/// command can reach the Air (`GATT_NOT_ESTABLISHED`, `HANDSHAKE_TIMEOUT`, `AIR_NO_REPLY`) is retried
/// once. `HAPTIC_UNCONFIRMED` is never retried: the pulse may have happened.
/// Host apps must persist deduplication across restarts and coordinate separate
/// isolates/processes. The Android transport additionally rejects simultaneous
/// operations across Flutter engines in the same process with BUSY.
class AirHapticDispatcher {
  AirHapticDispatcher({
    this.minimumInterval = const Duration(seconds: 2),
    this.deduplicationWindow = const Duration(minutes: 5),
    this.maxPending = 4,
    this.maxRemembered = 256,
    this.retryUnsent = true,
    this.retryDelay = const Duration(seconds: 3),
  }) {
    if (minimumInterval.isNegative ||
        deduplicationWindow <= Duration.zero ||
        maxPending < 1 ||
        maxRemembered < maxPending) {
      throw ArgumentError('Invalid dispatcher limits.');
    }
  }

  final Duration minimumInterval;
  final Duration deduplicationWindow;
  final int maxPending;
  final int maxRemembered;

  /// Retry once, after [retryDelay], when the failure guarantees nothing
  /// reached the Air: the secure session needed for any command never
  /// started, usually because Google Health was handshaking at the same time,
  /// or the Air did not answer the read that comes before any change.
  final bool retryUnsent;
  final Duration retryDelay;

  /// Errors raised before any device command can have been sent.
  static const unsentErrorCodes = {
    'GATT_NOT_ESTABLISHED',
    'HANDSHAKE_TIMEOUT',
    'AIR_NO_REPLY',
  };
  final _queue = Queue<_PendingCommand>();
  final _seen = <String, DateTime>{};
  final _pendingIds = <String>{};
  DateTime? _lastFinished;
  bool _running = false;
  bool _closed = false;
  Timer? _delayTimer;
  Completer<void>? _delayWait;

  /// Includes the currently executing command.
  int get pendingCount => _pendingIds.length;

  Future<AirHapticDispatchResult> submit(AirHapticCommand command) {
    if (_closed) return _result(AirHapticDispatchStatus.closed);
    final now = clock.now();
    if (!now.isBefore(command.expiresAt)) {
      return _result(AirHapticDispatchStatus.expired);
    }
    _seen.removeWhere((_, until) => !now.isBefore(until));
    if (_pendingIds.contains(command.id) || _seen.containsKey(command.id)) {
      return _result(AirHapticDispatchStatus.duplicate);
    }
    if (_pendingIds.length >= maxPending) {
      return _result(AirHapticDispatchStatus.queueFull);
    }
    if (_seen.length >= maxRemembered) _seen.remove(_seen.keys.first);
    _seen[command.id] = now.add(deduplicationWindow);
    _pendingIds.add(command.id);
    final pending = _PendingCommand(command);
    _queue.add(pending);
    if (!_running) {
      _running = true;
      unawaited(_drain());
    }
    return pending.completer.future;
  }

  /// Rejects new work and drops queued work. An in-flight haptic is allowed to
  /// finish, including best-effort restoration; this does not cancel a write.
  void close() {
    _closed = true;
    _delayTimer?.cancel();
    final waiting = _delayWait;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
    while (_queue.isNotEmpty) {
      final pending = _queue.removeFirst();
      _pendingIds.remove(pending.command.id);
      pending.completer.complete(
        const AirHapticDispatchResult(AirHapticDispatchStatus.closed),
      );
    }
  }

  Future<void> _drain() async {
    try {
      while (_queue.isNotEmpty) {
        final pending = _queue.removeFirst();
        final lastFinished = _lastFinished;
        if (lastFinished != null) {
          final earliest = lastFinished.add(minimumInterval);
          final wait = earliest.difference(clock.now());
          if (wait > Duration.zero &&
              !earliest.isBefore(pending.command.expiresAt)) {
            _pendingIds.remove(pending.command.id);
            pending.completer.complete(
              const AirHapticDispatchResult(
                AirHapticDispatchStatus.expired,
                attempts: 0,
              ),
            );
            continue;
          }
          await _pause(wait);
        }
        var result = const AirHapticDispatchResult(
          AirHapticDispatchStatus.closed,
        );
        if (!_closed) {
          result = await _attempt(pending.command);
          final code = result.error?.code;
          if (retryUnsent &&
              result.status == AirHapticDispatchStatus.failed &&
              unsentErrorCodes.contains(code)) {
            // Do not block fresh work behind a retry that cannot start in time.
            // The result keeps the failure, so callers still learn the cause.
            if (clock
                .now()
                .add(retryDelay)
                .isBefore(pending.command.expiresAt)) {
              await _pause(retryDelay);
              if (!_closed) {
                final retried = await _attempt(pending.command);
                // Expiring before the retry's write says nothing new.
                final outcome =
                    retried.status == AirHapticDispatchStatus.expired
                    ? result
                    : retried;
                result = AirHapticDispatchResult(
                  outcome.status,
                  error: outcome.error,
                  resetObserved: outcome.resetObserved,
                  attempts: 1 + retried.attempts,
                );
              }
            }
          }
        }
        _pendingIds.remove(pending.command.id);
        pending.completer.complete(result);
      }
    } finally {
      _running = false;
    }
  }

  /// Waits [duration]; [close] ends the wait early.
  Future<void> _pause(Duration duration) async {
    if (duration <= Duration.zero) return;
    final waiting = Completer<void>();
    _delayWait = waiting;
    _delayTimer = Timer(duration, waiting.complete);
    await waiting.future;
    _delayTimer = null;
    _delayWait = null;
  }

  Future<AirHapticDispatchResult> _attempt(AirHapticCommand command) async {
    if (!clock.now().isBefore(command.expiresAt)) {
      return const AirHapticDispatchResult(
        AirHapticDispatchStatus.expired,
        attempts: 0,
      );
    }
    try {
      if (command.kind == AirHapticKind.tap) {
        final tap = await FitbitAir.tap(
          intensity: command.intensity,
          pulses: command.tapCount,
          expiresAt: command.expiresAt,
        );
        if (!tap.verified) {
          throw const FitbitAirException('UNVERIFIED', 'Tap was not verified.');
        }
        return AirHapticDispatchResult(
          AirHapticDispatchStatus.completed,
          resetObserved: tap.resetObserved,
        );
      } else if (command.kind == AirHapticKind.singlePulse) {
        final change = await FitbitAir.pulse(expiresAt: command.expiresAt);
        if (!change.verified) {
          throw const FitbitAirException(
            'UNVERIFIED',
            'Pulse was not verified.',
          );
        }
      } else {
        final preview = await FitbitAir.vibrate(expiresAt: command.expiresAt);
        if (!preview.verified || !preview.restored) {
          throw const FitbitAirException(
            'UNVERIFIED',
            'Restoration was not verified.',
          );
        }
      }
      return const AirHapticDispatchResult(AirHapticDispatchStatus.completed);
    } on FitbitAirException catch (error) {
      if (error.code == 'COMMAND_EXPIRED') {
        return const AirHapticDispatchResult(
          AirHapticDispatchStatus.expired,
          attempts: 0,
        );
      }
      return AirHapticDispatchResult(
        AirHapticDispatchStatus.failed,
        error: error,
      );
    } catch (_) {
      return const AirHapticDispatchResult(
        AirHapticDispatchStatus.failed,
        error: FitbitAirException('DISPATCH_FAILED', 'Haptic dispatch failed.'),
      );
    } finally {
      _lastFinished = clock.now();
    }
  }

  static Future<AirHapticDispatchResult> _result(
    AirHapticDispatchStatus status,
  ) => Future.value(AirHapticDispatchResult(status, attempts: 0));
}

class _PendingCommand {
  _PendingCommand(this.command);
  final AirHapticCommand command;
  final completer = Completer<AirHapticDispatchResult>();
}
