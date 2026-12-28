import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:fitbit_air/fitbit_air_commands.dart';
import 'package:fitbit_air/fitbit_air.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fitbit_air');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var calls = <String>[];
  const success = {'originalIntensity': 2, 'restored': true, 'verified': true};
  AirHapticCommand command(String id, {int lifetime = 60}) => AirHapticCommand(
    id: id,
    expiresAt: clock.now().add(Duration(seconds: lifetime)),
  );

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return success;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  for (final code in [
    'GATT_NOT_ESTABLISHED',
    'GATT_CONNECT',
    'GATT_DISCONNECTED',
  ]) {
    test('only an initial unsent connection failure can retry ($code)', () {
      fakeAsync((time) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          throw PlatformException(code: code);
        });
        final dispatcher = AirHapticDispatcher();
        AirHapticDispatchResult? result;
        dispatcher.submit(command('connection')).then((r) => result = r);
        time.elapse(const Duration(seconds: 2));
        expect(calls.length, 1);
        time.elapse(const Duration(seconds: 10));
        expect(result?.status, AirHapticDispatchStatus.failed);
        expect(calls.length, code == 'GATT_NOT_ESTABLISHED' ? 2 : 1);
        expect(result?.attempts, calls.length);
        dispatcher.close();
      });
    });
  }

  test('only an explicit reset confirms the handoff for that tap', () async {
    final dispatcher = AirHapticDispatcher(minimumInterval: Duration.zero);
    var index = 0;
    for (final reset in [true, null, false, 'true']) {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'intensity': 2,
          'verified': true,
          'resetObserved': ?reset,
        },
      );
      final result = await dispatcher.submit(
        AirHapticCommand(
          id: 'reset-${index++}',
          expiresAt: clock.now().add(const Duration(minutes: 1)),
          kind: AirHapticKind.tap,
        ),
      );
      expect(result.status, AirHapticDispatchStatus.completed);
      expect(result.resetObserved, reset == true);
    }
    dispatcher.close();
  });

  for (final count in [3, 4]) {
    test(
      'a $count-pulse pattern uses one tap operation with its original deadline',
      () async {
        final deadline = clock.now().add(const Duration(minutes: 1));
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          expect(call.arguments, {
            'pulses': count,
            'expiresAtMillis': deadline.millisecondsSinceEpoch,
          });
          return {'intensity': 2, 'verified': true, 'pulses': count};
        });
        final dispatcher = AirHapticDispatcher();
        final result = await dispatcher.submit(
          AirHapticCommand(
            id: 'pattern',
            expiresAt: deadline,
            kind: AirHapticKind.tap,
            tapCount: count,
          ),
        );
        expect(result.status, AirHapticDispatchStatus.completed);
        expect(calls, ['tap']);
        dispatcher.close();
      },
    );
  }

  test('partial pattern cannot be reported as verified or replayed', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return {'intensity': 2, 'verified': true, 'pulses': 1};
    });
    final dispatcher = AirHapticDispatcher();
    final result = await dispatcher.submit(
      AirHapticCommand(
        id: 'partial',
        expiresAt: clock.now().add(const Duration(minutes: 1)),
        kind: AirHapticKind.tap,
        tapCount: 4,
      ),
    );
    expect(result.error?.code, 'UNVERIFIED');
    expect(calls, ['tap']);
    dispatcher.close();
  });

  test(
    'explicit strength reaches a tap and cannot be attached to other kinds',
    () async {
      expect(
        () => AirHapticCommand(
          id: 'bad',
          expiresAt: clock.now().add(const Duration(minutes: 1)),
          intensity: HapticIntensity.low,
        ),
        throwsArgumentError,
      );
      final deadline = clock.now().add(const Duration(minutes: 1));
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'tap');
        expect(call.arguments, {
          'intensity': 2,
          'expiresAtMillis': deadline.millisecondsSinceEpoch,
        });
        return {
          'intensity': 2,
          'previousIntensity': 3,
          'changed': true,
          'verified': true,
        };
      });
      final dispatcher = AirHapticDispatcher();
      final result = await dispatcher.submit(
        AirHapticCommand(
          id: 'low',
          expiresAt: deadline,
          kind: AirHapticKind.tap,
          intensity: HapticIntensity.low,
        ),
      );
      expect(result.status, AirHapticDispatchStatus.completed);
      dispatcher.close();
    },
  );

  test('expiry while Android waits for a link is terminal', () async {
    final request = command('waiting');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      expect(call.arguments, {
        'expiresAtMillis': request.expiresAt.millisecondsSinceEpoch,
      });
      throw PlatformException(code: 'COMMAND_EXPIRED');
    });
    final dispatcher = AirHapticDispatcher(retryUnsent: true);
    final result = await dispatcher.submit(request);
    expect(result.status, AirHapticDispatchStatus.expired);
    expect(calls, ['vibrate']);
    dispatcher.close();
  });

  test('defaults to restoration preview and reports completion', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      dispatcher.submit(command('one')).then((value) => result = value);
      time.flushMicrotasks();
      expect(calls, ['vibrate']);
      expect(result?.status, AirHapticDispatchStatus.completed);
      expect(dispatcher.pendingCount, 0);
      dispatcher.close();
    });
  });

  test(
    'duplicate IDs do not trigger a second command, including in flight',
    () {
      fakeAsync((time) {
        final response = Completer<Object?>();
        messenger.setMockMethodCallHandler(channel, (call) {
          calls.add(call.method);
          return response.future;
        });
        final dispatcher = AirHapticDispatcher();
        final item = command('same');
        final statuses = <AirHapticDispatchStatus>[];
        dispatcher.submit(item).then((r) => statuses.add(r.status));
        dispatcher.submit(item).then((r) => statuses.add(r.status));
        time.flushMicrotasks();
        expect(statuses, [AirHapticDispatchStatus.duplicate]);
        response.complete(success);
        time.flushMicrotasks();
        dispatcher.submit(item).then((r) => statuses.add(r.status));
        time.flushMicrotasks();
        expect(calls.length, 1);
        expect(statuses.last, AirHapticDispatchStatus.duplicate);
        dispatcher.close();
      });
    },
  );

  test('event keys have deterministic, unambiguous command IDs', () {
    final expiresAt = clock.now().add(const Duration(minutes: 1));
    String id(String source, String eventKey) => AirHapticCommand.fromEventKey(
      source: source,
      eventKey: eventKey,
      expiresAt: expiresAt,
    ).id;

    expect(
      id('app:chat', '123'),
      '6ce79edf856bceb077a1d1962db28627cff64278b408ccffae0de850bf1be37f',
    );
    expect(id('app:chat', '123'), isNot(id('app', 'chat:123')));
    expect(id('app:chat', '123'), isNot(id('another-app', '123')));
    expect(() => id(' ', '123'), throwsArgumentError);
    expect(() => id('app:chat', ' '), throwsArgumentError);
  });

  test('long event keys deduplicate retries but allow new messages', () async {
    final notificationKey = 'outlook-notification-' * 12;
    expect(() => command(notificationKey), throwsArgumentError);
    expect(command('app-id').id, 'app-id');

    AirHapticCommand message(int timestamp) => AirHapticCommand.fromEventKey(
      source: 'com.microsoft.office.outlook',
      eventKey: '$notificationKey:$timestamp',
      expiresAt: clock.now().add(const Duration(minutes: 1)),
    );

    final dispatcher = AirHapticDispatcher(minimumInterval: Duration.zero);
    addTearDown(dispatcher.close);

    final first = message(1);
    expect(first.id, matches(r'^[0-9a-f]{64}$'));
    final results = await Future.wait([
      dispatcher.submit(first),
      dispatcher.submit(message(1)),
      dispatcher.submit(message(2)),
    ]);
    expect(results.map((result) => result.status), [
      AirHapticDispatchStatus.completed,
      AirHapticDispatchStatus.duplicate,
      AirHapticDispatchStatus.completed,
    ]);
    expect(calls, ['vibrate', 'vibrate']);
  });

  test('expired messages never invoke the device', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchStatus? status;
      dispatcher
          .submit(command('old', lifetime: 0))
          .then((r) => status = r.status);
      time.flushMicrotasks();
      expect(status, AirHapticDispatchStatus.expired);
      expect(calls, isEmpty);
      dispatcher.close();
    });
  });

  test(
    'an impossible deadline frees the queue without shortening the rate limit',
    () {
      fakeAsync((time) {
        final dispatcher = AirHapticDispatcher();
        dispatcher.submit(command('first'));
        time.flushMicrotasks();
        AirHapticDispatchResult? dropped;
        dispatcher
            .submit(command('no-time', lifetime: 2))
            .then((r) => dropped = r);
        dispatcher.submit(command('next'));
        time.flushMicrotasks();
        expect(dropped?.status, AirHapticDispatchStatus.expired);
        expect(dropped?.attempts, 0);
        time.elapse(const Duration(milliseconds: 1999));
        expect(calls.length, 1);
        time.elapse(const Duration(milliseconds: 1));
        expect(calls.length, 2);
        dispatcher.close();
      });
    },
  );

  test(
    'an impossible retry frees the next command and retains the original attempt',
    () {
      fakeAsync((time) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (calls.length == 1) throw PlatformException(code: 'AIR_NO_REPLY');
          return success;
        });
        final dispatcher = AirHapticDispatcher();
        AirHapticDispatchResult? dropped;
        dispatcher
            .submit(command('no-retry', lifetime: 3))
            .then((r) => dropped = r);
        dispatcher.submit(command('fresh'));
        time.flushMicrotasks();
        expect(dropped?.status, AirHapticDispatchStatus.failed);
        expect(dropped?.error?.code, 'AIR_NO_REPLY');
        expect(dropped?.attempts, 1);
        expect(calls.length, 1);
        time.elapse(const Duration(seconds: 2));
        expect(calls.length, 2);
        dispatcher.close();
      });
    },
  );

  test('rechecks expiry after waiting for the rate limit', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher();
      dispatcher.submit(command('first'));
      time.flushMicrotasks();
      AirHapticDispatchStatus? status;
      dispatcher
          .submit(command('expires-queued', lifetime: 1))
          .then((r) => status = r.status);
      time.elapse(const Duration(seconds: 2));
      time.flushMicrotasks();
      expect(status, AirHapticDispatchStatus.expired);
      expect(calls.length, 1);
      dispatcher.close();
    });
  });

  test('rate limit separates completed device operations', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher();
      dispatcher.submit(command('first'));
      time.flushMicrotasks();
      dispatcher.submit(command('second'));
      time.flushMicrotasks();
      expect(calls.length, 1);
      time.elapse(const Duration(milliseconds: 1999));
      expect(calls.length, 1);
      time.elapse(const Duration(milliseconds: 1));
      time.flushMicrotasks();
      expect(calls.length, 2);
      dispatcher.close();
    });
  });

  test('bounds outstanding work and close leaves an active write alone', () {
    fakeAsync((time) {
      final response = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call.method);
        return response.future;
      });
      final dispatcher = AirHapticDispatcher(maxPending: 2);
      final statuses = <AirHapticDispatchStatus>[];
      dispatcher.submit(command('active')).then((r) => statuses.add(r.status));
      dispatcher.submit(command('queued')).then((r) => statuses.add(r.status));
      dispatcher
          .submit(command('overflow'))
          .then((r) => statuses.add(r.status));
      time.flushMicrotasks();
      expect(dispatcher.pendingCount, 2);
      expect(statuses, [AirHapticDispatchStatus.queueFull]);
      dispatcher.close();
      time.flushMicrotasks();
      expect(statuses.last, AirHapticDispatchStatus.closed);
      expect(dispatcher.pendingCount, 1);
      response.complete(success);
      time.flushMicrotasks();
      expect(statuses.last, AirHapticDispatchStatus.completed);
      expect(calls, ['vibrate']);
      expect(dispatcher.pendingCount, 0);
    });
  });

  test('ambiguous native failures are not retried or replayed', () {
    fakeAsync((time) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw PlatformException(code: 'TIMEOUT', message: 'Timed out.');
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      final item = command('unknown-outcome');
      dispatcher.submit(item).then((r) => result = r);
      time.flushMicrotasks();
      expect(result?.status, AirHapticDispatchStatus.failed);
      expect(result?.error?.code, 'TIMEOUT');
      dispatcher.submit(item).then((r) => result = r);
      time.flushMicrotasks();
      expect(result?.status, AirHapticDispatchStatus.duplicate);
      expect(calls.length, 1);
      dispatcher.close();
    });
  });

  test('single pulse is explicit and verification is required', () {
    fakeAsync((time) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return {
          'previousIntensity': 2,
          'currentIntensity': 3,
          'changed': true,
          'verified': false,
        };
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      dispatcher
          .submit(
            AirHapticCommand(
              id: 'pulse',
              expiresAt: clock.now().add(const Duration(minutes: 1)),
              kind: AirHapticKind.singlePulse,
            ),
          )
          .then((r) => result = r);
      time.flushMicrotasks();
      expect(calls, ['pulse']);
      expect(result?.status, AirHapticDispatchStatus.failed);
      expect(result?.error?.code, 'UNVERIFIED');
      dispatcher.close();
    });
  });

  test('tap commands use tap and require verification', () {
    fakeAsync((time) {
      var verified = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return {'intensity': 2, 'verified': verified};
      });
      final dispatcher = AirHapticDispatcher(minimumInterval: Duration.zero);
      final results = <AirHapticDispatchResult>[];
      AirHapticCommand tap(String id) => AirHapticCommand(
        id: id,
        expiresAt: clock.now().add(const Duration(minutes: 1)),
        kind: AirHapticKind.tap,
      );
      dispatcher.submit(tap('a')).then(results.add);
      time.flushMicrotasks();
      verified = false;
      dispatcher.submit(tap('b')).then(results.add);
      time.flushMicrotasks();
      expect(calls, ['tap', 'tap']);
      expect(results.map((r) => r.status), [
        AirHapticDispatchStatus.completed,
        AirHapticDispatchStatus.failed,
      ]);
      expect(results.last.error?.code, 'UNVERIFIED');
      dispatcher.close();
    });
  });

  test('deduplication is time bounded and rejects work after close', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher(
        deduplicationWindow: const Duration(seconds: 3),
      );
      dispatcher.submit(command('reusable'));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 4));
      dispatcher.submit(command('reusable'));
      time.flushMicrotasks();
      expect(calls.length, 2);
      dispatcher.close();
      AirHapticDispatchStatus? status;
      dispatcher.submit(command('new')).then((r) => status = r.status);
      time.flushMicrotasks();
      expect(status, AirHapticDispatchStatus.closed);
      expect(calls.length, 2);
    });
  });

  test('validates IDs and capacity configuration', () {
    expect(() => command(' '), throwsArgumentError);
    expect(() => command('a' * 129), throwsArgumentError);
    expect(() => AirHapticDispatcher(maxPending: 0), throwsArgumentError);
    expect(
      () => AirHapticDispatcher(maxPending: 5, maxRemembered: 4),
      throwsArgumentError,
    );
    expect(
      () => AirHapticDispatcher(deduplicationWindow: Duration.zero),
      throwsArgumentError,
    );
  });

  test('closing during rate-limit wait cancels the timer without writing', () {
    fakeAsync((time) {
      final dispatcher = AirHapticDispatcher(
        minimumInterval: const Duration(hours: 1),
      );
      dispatcher.submit(command('first'));
      time.flushMicrotasks();
      AirHapticDispatchStatus? status;
      dispatcher
          .submit(command('waiting', lifetime: 7200))
          .then((r) => status = r.status);
      time.flushMicrotasks();
      dispatcher.close();
      time.flushMicrotasks();
      expect(status, AirHapticDispatchStatus.closed);
      expect(dispatcher.pendingCount, 0);
      expect(time.pendingTimers, isEmpty);
      expect(calls.length, 1);
    });
  });

  test('a failure that reached nothing is retried once after a pause', () {
    fakeAsync((time) {
      var attempt = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (attempt++ == 0) {
          throw PlatformException(code: 'HANDSHAKE_TIMEOUT', message: 'Raced.');
        }
        return success;
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      dispatcher.submit(command('raced')).then((r) => result = r);
      time.flushMicrotasks();
      expect(result, isNull);
      expect(calls.length, 1);
      time.elapse(const Duration(seconds: 3));
      expect(result?.status, AirHapticDispatchStatus.completed);
      expect(result?.attempts, 2);
      expect(calls.length, 2);
      dispatcher.close();
    });
  });

  test(
    'an unanswered read before any change is retried like a raced session',
    () {
      fakeAsync((time) {
        var attempt = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (attempt++ == 0) {
            throw PlatformException(code: 'AIR_NO_REPLY', message: 'No reply.');
          }
          return success;
        });
        final dispatcher = AirHapticDispatcher();
        AirHapticDispatchResult? result;
        dispatcher.submit(command('quiet-air')).then((r) => result = r);
        time.elapse(const Duration(seconds: 3));
        expect(result?.status, AirHapticDispatchStatus.completed);
        expect(result?.attempts, 2);
        dispatcher.close();
      });
    },
  );

  test(
    'an unconfirmed change is never retried: the pulse may have happened',
    () {
      fakeAsync((time) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          throw PlatformException(code: 'HAPTIC_UNCONFIRMED', message: 'Lost.');
        });
        final dispatcher = AirHapticDispatcher();
        AirHapticDispatchResult? result;
        dispatcher.submit(command('maybe-buzzed')).then((r) => result = r);
        time.elapse(const Duration(seconds: 10));
        expect(result?.status, AirHapticDispatchStatus.failed);
        expect(result?.error?.code, 'HAPTIC_UNCONFIRMED');
        expect(result?.attempts, 1);
        expect(calls.length, 1);
        dispatcher.close();
      });
    },
  );

  test('a retry that expires before its write keeps the first failure', () {
    fakeAsync((time) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw PlatformException(
          code: calls.length == 1 ? 'GATT_NOT_ESTABLISHED' : 'COMMAND_EXPIRED',
        );
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      dispatcher.submit(command('late-retry')).then((r) => result = r);
      time.elapse(const Duration(seconds: 10));
      expect(result?.status, AirHapticDispatchStatus.failed);
      expect(result?.error?.code, 'GATT_NOT_ESTABLISHED');
      expect(result?.attempts, 1);
      expect(calls.length, 2);
      dispatcher.close();
    });
  });

  test('a second unsent failure is reported, not retried again', () {
    fakeAsync((time) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw PlatformException(code: 'HANDSHAKE_TIMEOUT', message: 'Raced.');
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? result;
      dispatcher.submit(command('raced-twice')).then((r) => result = r);
      time.elapse(const Duration(seconds: 10));
      expect(result?.status, AirHapticDispatchStatus.failed);
      expect(result?.error?.code, 'HANDSHAKE_TIMEOUT');
      expect(result?.attempts, 2);
      expect(calls.length, 2);
      dispatcher.close();
    });
  });

  test('no retry once expired, when disabled, or after close', () {
    fakeAsync((time) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw PlatformException(code: 'HANDSHAKE_TIMEOUT', message: 'Raced.');
      });
      final dispatcher = AirHapticDispatcher();
      AirHapticDispatchResult? late;
      dispatcher.submit(command('short', lifetime: 2)).then((r) => late = r);
      time.elapse(const Duration(seconds: 3));
      expect(late?.status, AirHapticDispatchStatus.failed);
      expect(late?.error?.code, 'HANDSHAKE_TIMEOUT');
      expect(late?.attempts, 1);
      expect(calls.length, 1);
      dispatcher.close();

      calls.clear();
      final noRetry = AirHapticDispatcher(retryUnsent: false);
      AirHapticDispatchResult? failed;
      noRetry.submit(command('off')).then((r) => failed = r);
      time.elapse(const Duration(seconds: 5));
      expect(failed?.status, AirHapticDispatchStatus.failed);
      expect(calls.length, 1);
      noRetry.close();

      calls.clear();
      final closing = AirHapticDispatcher();
      AirHapticDispatchResult? closed;
      closing.submit(command('closing')).then((r) => closed = r);
      time.flushMicrotasks();
      closing.close();
      time.elapse(const Duration(seconds: 5));
      expect(closed?.status, AirHapticDispatchStatus.failed);
      expect(calls.length, 1);
    });
  });
}
