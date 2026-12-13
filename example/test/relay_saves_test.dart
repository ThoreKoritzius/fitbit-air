import 'dart:async';

import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone whose saves finish only when the test says so.
class _SlowPhone {
  var selected = <String>['com.calendar'];
  var rules = <String, Object?>{
    'defaultPreset': 'single',
    'onlyWhileAsleep': false,
  };
  final saves = <MethodCall>[];
  final pending = <Completer<void>>[];
  Completer<Map<String, Object?>>? heldStatus;
  bool fail = false;

  Map<String, Object?> get status => {
    'selectedApps': [...selected],
    'rules': {...rules},
  };

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'status') {
      final held = heldStatus;
      if (held != null) return held.future;
      return status;
    }
    saves.add(call);
    final done = Completer<void>();
    pending.add(done);
    await done.future;
    if (fail) throw PlatformException(code: 'CALENDAR_RELAY');
    final args = call.arguments as Map;
    switch (call.method) {
      case 'saveAppRule':
        final pkg = args['packageName'] as String;
        selected = args['enabled'] == true
            ? {...selected, pkg}.toList()
            : (selected..remove(pkg));
      case 'setOnlyWhileAsleep':
        rules = {...rules, 'onlyWhileAsleep': args['enabled']};
    }
    return null;
  }

  /// Lets the oldest save finish.
  void finishNext() => pending.removeAt(0).complete();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const device = MethodChannel('fitbit_air');
  late _SlowPhone phone;
  late DemoController controller;

  setUp(() async {
    phone = _SlowPhone();
    messenger.setMockMethodCallHandler(DemoController.channel, phone.handle);
    messenger.setMockMethodCallHandler(
      device,
      (_) async => <String, Object?>{},
    );
    controller = DemoController();
    await controller.refresh();
  });
  tearDown(() {
    controller.dispose();
    messenger.setMockMethodCallHandler(DemoController.channel, null);
    messenger.setMockMethodCallHandler(device, null);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test(
    'a switch flips at once and a quick save never dims the controls',
    () async {
      final save = controller.saveAppRule('com.whatsapp', true, null);
      expect(controller.selectedApps, contains('com.whatsapp'));
      expect(controller.changingRelay, isFalse);
      await settle();
      phone.finishNext();
      await save;
      expect(controller.changingRelay, isFalse);
      expect(controller.selectedApps, {'com.calendar', 'com.whatsapp'});
    },
  );

  test('a slow save shows as busy after a moment, then clears', () async {
    final save = controller.setOnlyWhileAsleep(true);
    expect(controller.settings.onlyWhileAsleep, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(controller.changingRelay, isTrue);
    phone.finishNext();
    await save;
    expect(controller.changingRelay, isFalse);
    expect(controller.settings.onlyWhileAsleep, isTrue);
  });

  test('a failed save puts the switch back the way the phone has it', () async {
    phone.fail = true;
    final save = controller.saveAppRule('com.whatsapp', true, null);
    expect(controller.selectedApps, contains('com.whatsapp'));
    await settle();
    phone.finishNext();
    await expectLater(save, throwsA(isA<PlatformException>()));
    expect(controller.selectedApps, {'com.calendar'});
    expect(controller.setupError, isNotNull);
  });

  test('quick taps save in order and the last one wins', () async {
    final on = controller.saveAppRule('com.whatsapp', true, null);
    final off = controller.saveAppRule('com.whatsapp', false, null);
    expect(controller.selectedApps, {'com.calendar'});
    await settle();
    // The second save waits for the first.
    expect(phone.saves, hasLength(1));
    phone.finishNext();
    await on;
    await settle();
    expect(phone.saves, hasLength(2));
    // The first save's answer is older than the second tap: the switch stays off.
    expect(controller.selectedApps, {'com.calendar'});
    phone.finishNext();
    await off;
    expect(phone.selected, ['com.calendar']);
    expect(controller.selectedApps, {'com.calendar'});
  });

  test(
    'a status read from before a save does not flip its switch back',
    () async {
      phone.heldStatus = Completer();
      final poll = controller.refresh();
      await settle();
      final save = controller.saveAppRule('com.whatsapp', true, null);
      // The poll answers with the phone's state from before the tap.
      phone.heldStatus!.complete(phone.status);
      phone.heldStatus = null;
      await poll;
      expect(controller.selectedApps, contains('com.whatsapp'));
      phone.finishNext();
      await save;
      expect(controller.selectedApps, {'com.calendar', 'com.whatsapp'});
    },
  );
}
