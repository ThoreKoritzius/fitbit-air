import 'dart:async';
import 'package:fitbit_air/fitbit_air.dart';
import 'package:fitbit_air_example/build_flavor.dart';
import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/relay_settings.dart';
import 'package:fitbit_air_example/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Bluetooth recovery works without the GitHub-only device controls', () {
    for (final code in ['PERMISSION_DENIED', 'BLUETOOTH_PERMISSION']) {
      final hint = DemoController.recoveryHint(code);
      expect(hint, contains('Nearby devices'));
      expect(hint, contains('Permissions'));
      expect(hint, isNot(contains('Check paired Air')));
    }
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = DemoController.channel;
  const device = MethodChannel('fitbit_air');
  var access = false;
  bool? listenerConnected;
  var missingSettings = false;
  var running = false;
  var bluetoothOn = true;
  bool? readyOverride;
  var stopping = false;
  var failStart = false;
  Completer<void>? startAcknowledgement;
  Completer<void>? tapAcknowledgement;
  Completer<void>? ringAcknowledgement;
  Object? lastRingArguments;
  var setupCompleted = true;
  var setupStep = 0;
  var controlsAllowed = true;
  var denyControls = false;
  var calendarInstalled = true;
  var paired = true;
  var deferStop = false;
  var nameCandidate = false;
  var pulseStyle = 'single';
  bool? batteryUnrestricted;
  var pausesOptimizedApps = false;
  var phoneCallAccess = false;
  Map<Object?, Object?>? lastSelection;
  Object? lastTapArguments;
  late List<Map<String, Object?>> history;
  late List<String> calls;
  late List<String> selected;
  late DemoController controller;
  late Map<String, Object?> conversations;
  late Map<String, Object?> rules;

  /// What the contact picker returns next; null stands for backing out.
  Map<String, Object?>? nextPick;

  setUp(() {
    bluetoothOn = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('fitbit_air/connection'),
          (call) async => null,
        );

    access = false;
    listenerConnected = null;
    missingSettings = false;
    running = false;
    readyOverride = null;
    stopping = false;
    failStart = false;
    startAcknowledgement = null;
    tapAcknowledgement = null;
    setupCompleted = true;
    setupStep = 0;
    controlsAllowed = true;
    denyControls = false;
    calendarInstalled = true;
    paired = true;
    deferStop = false;
    nameCandidate = false;
    pulseStyle = 'single';
    batteryUnrestricted = null;
    pausesOptimizedApps = false;
    phoneCallAccess = false;
    rules = {
      'defaultPreset': 'single',
      'apps': <String, Object?>{},
      'chats': <Map<String, Object?>>[],
      'onlySavedChats': <String>[],
      'pauseUntil': 0,
      'quietEnabled': false,
      'startMinute': 1320,
      'endMinute': 420,
    };
    lastSelection = null;
    nextPick = null;
    lastTapArguments = null;
    conversations = {
      'captureRemainingMillis': 0,
      'unsupported': 0,
      'candidates': <Map<String, Object?>>[],
    };
    history = [];
    calls = [];
    selected = ['com.google.android.calendar'];
    controller = DemoController();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'status':
              return {
                'setupCompleted': setupCompleted,
                'setupStep': setupStep,
                'notificationControlsAllowed': controlsAllowed,
                'access': access,
                'connected': listenerConnected ?? access,
                'running': running,
                'ready': readyOverride ?? running,
                'stopping': stopping && running,
                'selectedApps': selected,
                'pulseStyle': pulseStyle,
                'rules': {...rules, 'defaultPreset': pulseStyle},
                'bluetoothEnabled': bluetoothOn,
                'bluetoothPermission': true,
                'history': history,
                'conversations': conversations,
                'batteryUnrestricted': batteryUnrestricted,
                'pausesOptimizedApps': pausesOptimizedApps,
                'phone': {'callStateAccess': phoneCallAccess},
              };
            case 'allowPhoneCalls':
              phoneCallAccess = true;
              return null;
            case 'saveSetupStep':
              setupStep = (call.arguments as Map)['step'] as int;
              return null;
            case 'allowNotificationControls':
              if (!denyControls) controlsAllowed = true;
              return null;
            case 'notificationControlsSettings':
              return null;
            case 'completeSetup':
              setupCompleted = true;
              return null;
            case 'setOnlySavedChats':
              final args = call.arguments as Map;
              final apps = {
                ...(rules['onlySavedChats'] as List).cast<String>(),
              };
              if (args['enabled'] == true) {
                apps.add(args['packageName'] as String);
              } else {
                apps.remove(args['packageName']);
              }
              rules['onlySavedChats'] = apps.toList();
              return null;
            case 'captureConversations':
              conversations['captureRemainingMillis'] =
                  (call.arguments as Map)['enabled'] == true ? 600000 : 0;
              conversations['candidates'] = [
                {
                  'id': 'abcdef012345',
                  'label': 'Private Alice',
                  'packageName': 'com.whatsapp',
                  'kind': nameCandidate ? 'name' : 'shortcut',
                },
              ];
              return null;
            case 'saveChat':
              final args = call.arguments as Map;
              lastSelection = Map<Object?, Object?>.from(args);
              final chats = rules['chats'] as List;
              final index = chats.indexWhere(
                (chat) => (chat as Map)['id'] == args['id'],
              );
              if (index >= 0) {
                (chats[index] as Map)['preset'] = args['preset'];
              } else {
                final found = (conversations['candidates'] as List)
                    .cast<Map>()
                    .firstWhere((chat) => chat['id'] == args['id']);
                chats.add(
                  Map<String, Object?>.from(found)..['preset'] = args['preset'],
                );
              }
              return null;
            case 'removeChat':
              (rules['chats'] as List).removeWhere(
                (chat) => (chat as Map)['id'] == (call.arguments as Map)['id'],
              );
              return null;
            case 'apps':
              return [
                if (calendarInstalled)
                  {
                    'packageName': 'com.google.android.calendar',
                    'label': 'Google Calendar',
                  },
                {'packageName': 'com.whatsapp', 'label': 'WhatsApp'},
                {
                  'packageName': 'org.thoughtcrime.securesms',
                  'label': 'Signal',
                },
                {'packageName': 'com.example.notes', 'label': 'Notes'},
              ];
            case 'saveAppRule':
              final args = call.arguments as Map;
              final pkg = args['packageName'] as String;
              (rules['apps'] as Map)[pkg] = {
                'enabled': args['enabled'],
                'preset': args['preset'],
                'repeatSeconds':
                    args['repeatSeconds'] ??
                    (rules['apps'] as Map)[pkg]?['repeatSeconds'],
              };
              if (args['enabled'] == true) {
                selected = {...selected, pkg}.toList();
              } else {
                selected.remove(pkg);
              }
              return null;
            case 'saveDefaultPreset':
              pulseStyle = (call.arguments as Map)['preset'] as String;
              return null;
            case 'setPause':
              final minutes = (call.arguments as Map)['minutes'] as int;
              rules['pauseUntil'] = minutes == -1
                  ? -1
                  : minutes == 0
                  ? 0
                  : DateTime.now().millisecondsSinceEpoch + minutes * 60000;
              rules['silenceReason'] = minutes == 0 ? null : 'paused';
              return null;
            case 'saveToneRules':
              final args = call.arguments as Map;
              rules.addAll({
                'toneEnabled': args['enabled'],
                'toneUrgent': args['urgent'],
                'toneNegative': args['negative'],
                'toneNeutral': args['neutral'],
              });
              return null;
            case 'saveKeywordRules':
              rules['keywordRules'] = (call.arguments as Map)['rules'];
              return null;
            case 'setCallAlertsEnabled':
              rules['callAlertsEnabled'] = (call.arguments as Map)['enabled'];
              return null;
            case 'setAppCallsEnabled':
              rules['callAppCalls'] = (call.arguments as Map)['enabled'];
              return null;
            case 'pickCaller':
              final pick = nextPick;
              if (pick == null) return null;
              rules['callers'] = [
                ...rules['callers'] as List? ?? const [],
                pick,
              ];
              return {'id': pick['id'], 'label': pick['label']};
            case 'removeCaller':
              final id = (call.arguments as Map)['id'];
              rules['callers'] = [
                for (final caller in rules['callers'] as List? ?? const [])
                  if ((caller as Map)['id'] != id) caller,
              ];
              return null;
            case 'setOnlyCallers':
              rules['callOnlyCallers'] = (call.arguments as Map)['enabled'];
              return null;
            case 'setUrgentCalls':
              final args = call.arguments as Map;
              if (args.containsKey('callers')) {
                rules['callUrgentCallers'] = args['callers'];
              }
              if (args.containsKey('repeat')) {
                rules['callRepeatCallers'] = args['repeat'];
              }
              return null;
            case 'saveCallPreset':
              final args = call.arguments as Map;
              rules['callPreset'] = args['preset'];
              rules['callRing'] = args['ring'];
              return null;
            case 'saveQuietHours':
              final args = call.arguments as Map;
              rules.addAll({
                'quietEnabled': args['enabled'],
                'startMinute': args['startMinute'],
                'endMinute': args['endMinute'],
              });
              return null;
            case 'previewPreset':
              return null;
            case 'findRing':
              await ringAcknowledgement?.future;
              return null;
            case 'stopFindRing':
              ringAcknowledgement?.complete();
              return null;
            case 'setPulseStyle':
              pulseStyle = (call.arguments as Map)['style'] as String;
              return null;
            case 'selectApps':
              selected = List<String>.from(
                (call.arguments as Map)['packages'] as List,
              );
              return null;
            case 'labSettings':
              return {'secureDurationSeconds': 60};
            case 'setLabSettings':
              return null;
            case 'start':
              if (failStart) {
                throw PlatformException(code: 'BLUETOOTH_PERMISSION');
              }
              running = true;
              await startAcknowledgement?.future;
              return null;
            case 'stop':
              stopping = deferStop;
              if (!deferStop) running = false;
              return null;
            case 'settings':
              if (missingSettings) {
                throw PlatformException(code: 'CALENDAR_RELAY');
              }
              return null;
            case 'appSettings':
            case 'batterySettings':
            case 'openRepository':
            case 'bluetoothSettings':
            case 'clearHistory':
            case 'testPulse':
              return null;
          }
          throw MissingPluginException();
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
          calls.add(call.method);
          if (call.method == 'isAirPaired') return paired;
          if (call.method == 'pulse') {
            return {
              'previousIntensity': 2,
              'currentIntensity': 3,
              'changed': true,
              'verified': true,
            };
          }
          if (call.method == 'vibrate') {
            return {'originalIntensity': 2, 'restored': true, 'verified': true};
          }
          if (call.method == 'ring') {
            lastRingArguments = call.arguments;
            await ringAcknowledgement?.future;
            return {'pulses': 4, 'restored': true};
          }
          if (call.method == 'stopRing') {
            ringAcknowledgement?.complete();
            return null;
          }
          if (call.method == 'tap') {
            await tapAcknowledgement?.future;
            lastTapArguments = call.arguments;
            return {'intensity': 3, 'verified': true};
          }
          throw MissingPluginException();
        });
  });

  tearDown(() {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, null);
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(DemoApp(controller: controller));
    await tester.pumpAndSettle();
  }

  /// Scrolls the Incoming calls page until [key] is built.
  Future<void> revealOnCallsPage(WidgetTester tester, String key) async {
    await tester.scrollUntilVisible(
      find.byKey(ValueKey(key)),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('calls-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester tester,
    String key, {
    bool settle = true,
  }) async {
    if (key == 'nav-lab') {
      await tester.tap(find.byKey(const ValueKey('nav-device')));
      await tester.pumpAndSettle();
    }
    // Rows on the Rules tab, and the chat list page behind one of them.
    if (key == 'app-picker' ||
        key == 'conversation-picker' ||
        key == 'keyword-rules' ||
        key == 'message-tone-row' ||
        (key == 'add-chat' &&
            find.byKey(const ValueKey('chats-scroll')).evaluate().isEmpty)) {
      await tester.tap(find.byKey(const ValueKey('nav-rules')));
      await tester.pumpAndSettle();
      if (key == 'add-chat') {
        await tester.tap(find.byKey(const ValueKey('conversation-picker')));
        await tester.pumpAndSettle();
      }
    }
    final target = find.byKey(ValueKey(key));
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(BottomSheet).evaluate().isNotEmpty
            ? find
                  .descendant(
                    of: find.byType(BottomSheet),
                    matching: find.byType(Scrollable),
                  )
                  .first
            : find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    // A spinner never settles: while a test buzz waits, just pump once.
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }

  /// Scrolls [finder] into view on the top page; long pages build lazily.
  Future<Finder> reveal(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.pumpAndSettle();
    return finder;
  }

  testWidgets('app header fits narrow screens with large system text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester);
    expect(
      find.byKey(const ValueKey('about-air-relay')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tap(tester, 'about-air-relay');
    expect(find.textContaining('An independent project'), findsOneWidget);
    expect(find.byKey(const ValueKey('about-version')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('about-firmware')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('about-firmware')),
        matching: find.textContaining('Tested with'),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('about-repository')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('about-repository')));
    await tester.pumpAndSettle();
    expect(find.text('github.com/ThoreKoritzius/fitbit-air'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('about-repository')));
    await tester.pump();
    expect(calls, contains('openRepository'));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('about-licenses')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('about-licenses')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('about-licenses')));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('about-credit')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.bySemanticsLabel('Made with love by Thore (The Centaurus)'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'missing Android settings screen gives manual steps on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 620);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      missingSettings = true;
      await mount(tester);
      await tap(tester, 'notification-access-settings');
      await tap(tester, 'notification-access-settings');
      expect(find.textContaining('Search Android Settings'), findsOneWidget);
      expect(
        find.text('Allow notification access').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('requires notification access and keeps setup actionable', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byKey(const ValueKey('relay-toggle')), findsNothing);
    await tap(tester, 'notification-access-settings');
    await tester.pumpAndSettle();
    expect(
      await reveal(tester, find.text('Read notifications')),
      findsOneWidget,
    );
    expect(calls, isNot(contains('settings')));
    expect(find.textContaining('select Air Relay'), findsOneWidget);
    expect(find.textContaining('Show Air Relay controls'), findsNothing);
    await tap(tester, 'notification-access-settings');
    expect(calls, contains('settings'));
    expect(find.textContaining('Already on?'), findsOneWidget);
    expect(find.textContaining('contacts you pick'), findsOneWidget);
    expect(find.text('Check again'), findsNothing);
    expect(find.byKey(const ValueKey('setup-next')), findsNothing);
    expect(calls, isNot(contains('retryNotificationAccess')));
    expect(calls, isNot(contains('start')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'guided setup welcomes, finds the Air, explains access and starts on request',
    (tester) async {
      setupCompleted = false;
      await mount(tester);
      expect(find.text('Your notifications, on your wrist'), findsOneWidget);
      await tap(tester, 'setup-get-started');
      // Bluetooth access is already allowed, so the Air is looked for right away.
      expect(calls, contains('isAirPaired'));
      expect(find.text('Found and paired'), findsOneWidget);
      await tap(tester, 'setup-next');
      expect(
        find.byKey(const ValueKey('notification-disclosure')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('setup-next')), findsNothing);
      expect(calls, isNot(contains('settings')));
      await tap(tester, 'notification-access-settings');
      expect(calls, contains('settings'));
      access = true;
      listenerConnected = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(controller.access, isTrue);
      expect(find.text('Waiting for Android'), findsOneWidget);
      expect(find.text('Retry connection'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(
        find.textContaining('Turn access off and back on'),
        findsOneWidget,
      );
      expect(find.text('Open Android Settings'), findsOneWidget);
      await tap(tester, 'notification-access-settings');
      expect(calls.where((m) => m == 'settings'), hasLength(2));
      expect(calls, isNot(contains('retryNotificationAccess')));
      expect(find.byKey(const ValueKey('setup-next')), findsNothing);
      expect(calls, isNot(contains('start')));
      listenerConnected = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tap(tester, 'setup-next');
      // Suggested apps come first; every other app is one tap away.
      expect(
        find.byKey(const ValueKey('setup-app-com.whatsapp')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('setup-app-com.example.notes')),
        findsNothing,
      );
      await tap(tester, 'setup-show-all');
      expect(find.byKey(const ValueKey('setup-app-search')), findsOneWidget);
      expect(
        await reveal(
          tester,
          find.byKey(const ValueKey('setup-app-com.example.notes')),
        ),
        findsOneWidget,
      );
      await tap(tester, 'setup-app-com.whatsapp');
      expect(selected, contains('com.whatsapp'));
      expect(find.text('2 apps will buzz your Air'), findsOneWidget);
      await tap(tester, 'setup-next');
      expect(find.text('You’re all set'), findsOneWidget);
      expect(calls, isNot(contains('completeSetup')));
      await tap(tester, 'setup-test');
      expect(calls.where((call) => call == 'tap'), hasLength(1));
      await tap(tester, 'setup-felt');
      expect(find.text('It works.'), findsOneWidget);
      expect(calls, isNot(contains('start')));
      await tap(tester, 'setup-start-relay');
      expect(setupCompleted, isTrue);
      expect(find.byKey(const ValueKey('guided-setup')), findsNothing);
      expect(calls.where((call) => call == 'start'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'setup turns on calls and all suggested apps, then points to Rules',
    (tester) async {
      access = true;
      setupCompleted = false;
      selected = [];
      rules['callAlertsSupported'] = true;
      await mount(tester);
      await tap(tester, 'setup-get-started');
      await tap(tester, 'setup-next');
      await tap(tester, 'setup-next');
      expect(find.text('What should buzz your Air?'), findsOneWidget);
      expect(find.text('Turn on calls or an app'), findsOneWidget);

      await tap(tester, 'setup-all-suggested');
      // Suggested apps only; other apps stay off.
      expect(selected.toSet(), {
        'com.google.android.calendar',
        'com.whatsapp',
        'org.thoughtcrime.securesms',
      });
      expect(find.text('All 3 on'), findsOneWidget);

      await tap(tester, 'setup-calls');
      expect(rules['callAlertsEnabled'], isTrue);
      // Turning calls on also asks for the Phone permission.
      expect(calls, contains('allowPhoneCalls'));
      expect(find.text('3 apps and calls will buzz your Air'), findsOneWidget);

      await tap(tester, 'setup-all-suggested');
      expect(selected, isEmpty);
      await tap(tester, 'setup-all-suggested');

      await tap(tester, 'setup-next');
      expect(find.textContaining('and ring for calls'), findsOneWidget);
      expect(
        await reveal(tester, find.byKey(const ValueKey('setup-more-in-rules'))),
        findsOneWidget,
      );
      expect(find.text('Only certain people'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('select all and deselect all change only the apps found', (
    tester,
  ) async {
    selected = ['com.example.notes'];
    await mount(tester);
    await tap(tester, 'app-picker');
    await tester.enterText(find.byKey(const ValueKey('app-search')), 'whats');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-all-apps')));
    await tester.pumpAndSettle();
    expect(selected.toSet(), {'com.example.notes', 'com.whatsapp'});
    await tester.tap(find.byKey(const ValueKey('deselect-all-apps')));
    await tester.pumpAndSettle();
    expect(selected, ['com.example.notes']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('setup can finish without a test or starting notifications', (
    tester,
  ) async {
    access = true;
    setupCompleted = false;
    await mount(tester);
    await tap(tester, 'setup-get-started');
    await tap(tester, 'setup-next');
    await tap(tester, 'setup-next');
    await tap(tester, 'setup-next');
    expect(find.byKey(const ValueKey('setup-felt')), findsNothing);
    await tap(tester, 'setup-finish-later');
    expect(setupCompleted, isTrue);
    expect(find.byKey(const ValueKey('guided-setup')), findsNothing);
    expect(calls, isNot(contains('tap')));
    expect(calls, isNot(contains('start')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing setup never marks it complete or starts notifications', (
    tester,
  ) async {
    setupCompleted = false;
    await mount(tester);
    await tap(tester, 'close-setup');
    expect(setupCompleted, isFalse);
    expect(calls, isNot(contains('completeSetup')));
    expect(calls, isNot(contains('start')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'first launch requests the separate app notification permission before continuing',
    (tester) async {
      setupCompleted = false;
      controlsAllowed = false;
      access = true;
      await mount(tester);
      expect(find.byKey(const ValueKey('nav-relay')), findsNothing);
      await tap(tester, 'setup-get-started');
      await tap(tester, 'setup-next');
      expect(find.byKey(const ValueKey('setup-next')), findsNothing);
      expect(
        await reveal(tester, find.text('Show Air Relay controls (optional)')),
        findsOneWidget,
      );
      await tap(tester, 'setup-notification-controls');
      expect(calls, contains('allowNotificationControls'));
      expect(controller.notificationControlsAllowed, isTrue);
      await tap(tester, 'setup-next');
      expect(
        await reveal(tester, find.byKey(const ValueKey('setup-show-all'))),
        findsOneWidget,
      );
      expect(calls, isNot(contains('start')));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('denied app notifications offer settings or an explicit skip', (
    tester,
  ) async {
    setupCompleted = false;
    controlsAllowed = false;
    denyControls = true;
    access = true;
    await mount(tester);
    await tap(tester, 'setup-get-started');
    await tap(tester, 'setup-next');
    await tap(tester, 'setup-notification-controls');
    expect(find.text('Open notification settings'), findsOneWidget);
    await tap(tester, 'setup-notification-controls');
    expect(calls, contains('notificationControlsSettings'));
    expect(
      calls.where((call) => call == 'allowNotificationControls'),
      hasLength(1),
    );
    await tap(tester, 'setup-skip-controls');
    expect(controller.notificationControlsAllowed, isFalse);
    expect(
      await reveal(tester, find.byKey(const ValueKey('setup-show-all'))),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'unfinished setup resumes on relaunch and does not reopen on polls',
    (tester) async {
      setupCompleted = false;
      await mount(tester);
      await tap(tester, 'setup-get-started');
      await tap(tester, 'setup-next');
      expect(setupStep, 2);
      await tap(tester, 'close-setup');
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guided-setup')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await mount(tester);
      expect(
        await reveal(tester, find.text('Read notifications')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('nav-relay')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('setup can finish with calls alone and start the relay', (
    tester,
  ) async {
    setupCompleted = false;
    access = true;
    selected = [];
    rules['callAlertsSupported'] = true;
    await mount(tester);
    await tap(tester, 'setup-get-started');
    await tap(tester, 'setup-next');
    await tap(tester, 'setup-next');
    FilledButton next() =>
        tester.widget<FilledButton>(find.byKey(const ValueKey('setup-next')));
    expect(next().onPressed, isNull);
    await tap(tester, 'setup-calls');
    expect(selected, isEmpty);
    expect(find.text('Calls will ring your Air'), findsOneWidget);
    expect(next().onPressed, isNotNull);
    await tap(tester, 'setup-next');
    expect(find.text('Your Air will ring for calls.'), findsOneWidget);
    await tap(tester, 'setup-start-relay');
    expect(setupCompleted, isTrue);
    expect(calls.where((call) => call == 'start'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('setup requires a selected app that is actually installed', (
    tester,
  ) async {
    setupCompleted = false;
    access = true;
    calendarInstalled = false;
    await mount(tester);
    await tap(tester, 'setup-get-started');
    await tap(tester, 'setup-next');
    await tap(tester, 'setup-next');
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('setup-next')))
          .onPressed,
      isNull,
    );
    await tap(tester, 'setup-app-com.whatsapp');
    expect(controller.selectedAppsSummary, '1 app selected');
    expect(controller.whatBuzzesSummary, 'For WhatsApp');
    await tap(tester, 'setup-next');
    expect(find.text('You’re all set'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'start and stop hold their heading, dimensions and colors until confirmed',
    (tester) async {
      access = true;
      readyOverride = false;
      startAcknowledgement = Completer<void>();
      await mount(tester);
      final toggle = find.byKey(const ValueKey('relay-toggle'));
      bool value() => tester.widget<Switch>(toggle).value;
      bool tappable() => tester.widget<Switch>(toggle).onChanged != null;
      final initialRect = tester.getRect(toggle);
      expect(value(), isFalse);
      expect(find.text('Relay off'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pump();
      expect(find.byKey(const ValueKey('relay-toggle-progress')), findsNothing);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Relay off'), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);
      expect(tappable(), isFalse);
      expect(value(), isFalse);
      expect(tester.getRect(toggle), initialRect);
      startAcknowledgement!.complete();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('relay-toggle-progress')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.changingRelay, isFalse);
      expect(controller.relayTransition, RelayTransition.starting);
      expect(find.text('Relay off'), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);
      expect(calls.where((call) => call == 'start'), hasLength(1));
      readyOverride = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Relay on'), findsOneWidget);
      expect(find.byKey(const ValueKey('relay-toggle-progress')), findsNothing);
      expect(tester.getRect(toggle), initialRect);
      expect(value(), isTrue);
      deferStop = true;
      await tester.tap(toggle);
      await tester.pump();
      expect(find.byKey(const ValueKey('relay-toggle-progress')), findsNothing);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Relay on'), findsOneWidget);
      expect(find.text('Stopping…'), findsOneWidget);
      expect(value(), isTrue);
      expect(tester.getRect(toggle), initialRect);
      expect(tappable(), isFalse);
      running = false;
      stopping = false;
      readyOverride = false;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Relay off'), findsOneWidget);
      expect(tester.getRect(toggle), initialRect);
      expect(value(), isFalse);
      expect(calls.where((call) => call == 'stop'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Start accepts a tap during Try it and waits for its cleanup before starting once',
    (tester) async {
      access = true;
      tapAcknowledgement = Completer<void>();
      await mount(tester);
      // Try it lives on the Device tab; Start is on Home.
      await tap(tester, 'nav-device');
      await tap(tester, 'test-vibration', settle: false);
      expect(find.text('Sending…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav-relay')));
      await tester.pump();
      final toggle = find.byKey(const ValueKey('relay-toggle'));
      expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Starting…'), findsOneWidget);
      expect(find.text('Finishing your test first…'), findsOneWidget);
      expect(calls.where((c) => c == 'start'), isEmpty);
      await tester.tap(toggle);
      tapAcknowledgement!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Relay on'), findsOneWidget);
      expect(calls.where((c) => c == 'start'), hasLength(1));
      expect(find.text('Finishing your test first…'), findsNothing);
      expect(find.byKey(const ValueKey('error-bar')), findsNothing);
    },
  );

  testWidgets('failed start returns to a usable off state without retrying', (
    tester,
  ) async {
    access = true;
    failStart = true;
    await mount(tester);
    await tap(tester, 'relay-toggle');
    expect(find.text('Relay off'), findsOneWidget);
    expect(controller.relayTransition, isNull);
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('relay-toggle')))
          .onChanged,
      isNotNull,
    );
    expect(find.byKey(const ValueKey('relay-error')), findsOneWidget);
    expect(calls.where((call) => call == 'start'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  for (final preset in [VibrationPreset.triple, VibrationPreset.quadruple]) {
    testWidgets('${preset.label} saves without stopping the running relay', (
      tester,
    ) async {
      access = true;
      running = true;
      await mount(tester);
      await tap(tester, 'nav-rules');
      await tap(tester, 'default-vibration');
      await tap(tester, 'preset-${preset.id}');
      await tap(tester, 'save-rule');
      expect(controller.settings.defaultPreset, preset);
      expect(calls, isNot(contains('stop')));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('default preset can change while relay is running', (
    tester,
  ) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-rules');
    await tap(tester, 'default-vibration');
    await tap(tester, 'preset-double');
    await tap(tester, 'save-rule');
    expect(controller.settings.defaultPreset, VibrationPreset.doublePulse);
    expect(running, isTrue);
    expect(calls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('does not start without a paired Air', (tester) async {
    access = true;
    paired = false;
    await mount(tester);
    await tap(tester, 'relay-toggle');
    expect(calls, isNot(contains('start')));
    expect(controller.setupError, contains('Pair the Air'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('refreshes access after returning from settings', (tester) async {
    access = true;
    running = true;
    await mount(tester);
    expect(controller.relayRunning, isTrue);
    access = false;
    running = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(controller.relayRunning, isFalse);
    await tester.scrollUntilVisible(
      find.text('Allow notification access'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Allow notification access'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('store build has no Developer tools', (tester) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-device');
    expect(find.byKey(const ValueKey('nav-lab')), findsNothing);
    expect(find.text('Developer tools'), findsNothing);
    // A tall screen builds the whole lazy list, so absence means not there.
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();
    // Raw controls would stop the relay or change the Air's strength for good.
    for (final id in const [
      'checkPaired',
      'preview',
      'tap',
      'pulse',
      'setLow',
      'setHigh',
      'readDeviceInfo',
      'scanHeartRate',
      'watchHeartRate',
    ]) {
      expect(find.byKey(ValueKey('action-$id')), findsNothing, reason: id);
    }
    expect(find.byKey(const ValueKey('device-status')), findsNothing);
    expect(find.byKey(const ValueKey('test-vibration')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-setup')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: !kStoreBuild);

  testWidgets('the GitHub build keeps the device controls', (tester) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-device');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('action-checkPaired')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('action-checkPaired')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: kStoreBuild);

  testWidgets('switching to Lab never silently stops the relay', (
    tester,
  ) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-lab');
    expect(controller.secureDurationSeconds, 60);
    expect(find.byKey(const ValueKey('secure-duration')), findsOneWidget);
    expect(calls, isNot(contains('stop')));
    expect(controller.relayRunning, isTrue);
    await tester.pumpWidget(const SizedBox());
  }, skip: kStoreBuild);

  testWidgets('exclusive actions require an explicit relay stop', (
    tester,
  ) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-device');
    await tap(tester, 'action-pulse');
    expect(find.byKey(const ValueKey('keep-relay')), findsOneWidget);
    expect(calls, isNot(contains('pulse')));
    await tap(tester, 'keep-relay');
    expect(running, isTrue);
    await tap(tester, 'action-pulse');
    await tap(tester, 'stop-relay-for-operation');
    expect(calls.indexOf('stop'), lessThan(calls.indexOf('pulse')));
    expect(controller.trials.first['outcome'], 'completed');
    expect(running, isFalse);
    await tester.pumpWidget(const SizedBox());
  }, skip: kStoreBuild); // Uses Device tools, which the Play build leaves out.

  testWidgets(
    'app editor saves and disables repeating with a five minute default',
    (tester) async {
      const pkg = 'com.google.android.calendar';
      await mount(tester);
      await tap(tester, 'app-picker');
      await tap(tester, 'app-$pkg');
      await tap(tester, 'repeat-until-dismissed');
      await tap(tester, 'save-rule');
      expect(controller.settings.apps[pkg]?.repeatSeconds, 300);
      await tap(tester, 'app-$pkg');
      await tap(tester, 'repeat-until-dismissed');
      await tap(tester, 'save-rule');
      expect(controller.settings.apps[pkg]?.repeatSeconds, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('app picker supports search and saved selections', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, 'app-picker');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('app-search')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('app-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('app-search')), 'whats');
    await tester.pumpAndSettle();
    expect(controller.filteredApps.single['packageName'], 'com.whatsapp');
    await tap(tester, 'app-enabled-com.whatsapp');
    expect(
      selected,
      containsAll(['com.google.android.calendar', 'com.whatsapp']),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'app toggles keep rows stable until regrouping or reopening Apps',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester);
      await tap(tester, 'app-picker');
      final whatsapp = find.byKey(const ValueKey('app-com.whatsapp'));
      final signal = find.byKey(
        const ValueKey('app-org.thoughtcrime.securesms'),
      );
      double y(Finder row) => tester.getTopLeft(row).dy;
      expect(y(whatsapp), greaterThan(y(signal)));
      final before = y(whatsapp);
      await tap(tester, 'app-enabled-com.whatsapp');
      expect(selected, contains('com.whatsapp'));
      expect(y(whatsapp), before);
      await tap(tester, 'app-enabled-com.whatsapp');
      expect(selected, isNot(contains('com.whatsapp')));
      expect(y(whatsapp), before);
      await tap(tester, 'app-enabled-com.whatsapp');
      await tap(tester, 'sort-selected-apps');
      expect(y(whatsapp), lessThan(y(signal)));
      await tap(tester, 'app-enabled-com.whatsapp');
      expect(y(whatsapp), lessThan(y(signal)));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'app-picker');
      expect(y(whatsapp), greaterThan(y(signal)));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('requires a nonempty allowlist before starting', (tester) async {
    access = true;
    selected = [];
    await mount(tester);
    expect(find.byKey(const ValueKey('relay-recovery')), findsOneWidget);
    expect(calls, isNot(contains('start')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'relay test uses the running worker rather than another connection',
    (tester) async {
      access = true;
      running = true;
      await mount(tester);
      await tap(tester, 'nav-device');
      await tap(tester, 'test-vibration');
      expect(calls, contains('previewPreset'));
      expect(calls, isNot(contains('vibrate')));
      expect(running, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('test vibration follows the selected style when relay is off', (
    tester,
  ) async {
    access = true;
    await mount(tester);
    await tap(tester, 'nav-device');
    await tap(tester, 'test-vibration');
    expect(calls, contains('tap'));
    expect(calls, isNot(contains('vibrate')));
    expect(find.text('Sent'), findsOneWidget);
    expect(find.byKey(const ValueKey('operation-owner')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Try it'), findsOneWidget);
    await controller.setPulseStyle('double');
    await tester.pumpAndSettle();
    calls.clear();
    await tap(tester, 'test-vibration');
    expect(calls, contains('vibrate'));
    expect(calls, isNot(contains('tap')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'device controls use the same named actions as the test harness',
    (tester) async {
      await mount(tester);
      await controller.runAction('preview');
      expect(calls.where((value) => value == 'vibrate'), hasLength(1));
      expect(controller.trials.single['operation'], 'preview');
      expect(controller.trials.single['outcome'], 'completed');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('exclusive operation waits for in-flight relay cleanup', (
    tester,
  ) async {
    access = true;
    running = true;
    deferStop = true;
    await mount(tester);
    await tap(tester, 'nav-device');
    await tap(tester, 'action-pulse');
    await tap(tester, 'stop-relay-for-operation');
    expect(calls, contains('stop'));
    expect(calls, isNot(contains('pulse')));
    running = false;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(calls, contains('pulse'));
    await tester.pumpWidget(const SizedBox());
  }, skip: kStoreBuild); // Uses Device tools, which the Play build leaves out.

  testWidgets(
    'Home shows the status, three actions, issues and today\'s activity',
    (tester) async {
      access = true;
      running = true;
      pausesOptimizedApps = true;
      batteryUnrestricted = false;
      rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
      final now = DateTime.now().millisecondsSinceEpoch;
      history = [
        {
          'commandId': 'sent',
          'sourcePackage': 'com.whatsapp',
          'stage': 'verified',
          'atMillis': now - 1000,
          'preset': 'double',
          'tone': 'keyword',
        },
        {
          'commandId': 'ringing',
          'sourcePackage': 'com.google.android.dialer',
          'stage': 'verified',
          'atMillis': now - 2000,
          'call': true,
        },
        {
          'commandId': 'night',
          'sourcePackage': 'com.whatsapp',
          'stage': 'quiet_hours',
          'atMillis': now - 3000,
        },
        {
          'commandId': 'lost',
          'sourcePackage': 'com.whatsapp',
          'stage': 'failed',
          'atMillis': now - 4000,
          'errorCode': 'TIMEOUT',
        },
        {
          'commandId': 'step',
          'sourcePackage': 'com.whatsapp',
          'stage': 'queued',
          'atMillis': now - 5000,
        },
      ];
      await mount(tester);
      expect(find.byKey(const ValueKey('relay-status-card')), findsOneWidget);
      // What can buzz, calls included, in one line.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('relay-status-card')),
          matching: find.textContaining(' and calls'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('relay-toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('pause-relay')), findsNothing);
      for (final key in ['home-find-my-air', 'home-quiet-hours']) {
        await tester.scrollUntilVisible(
          find.byKey(ValueKey(key)),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
      await tester.pumpAndSettle();
      // Battery and phone access both apply: the first shows, the other waits.
      expect(find.byKey(const ValueKey('battery-restricted')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone-access-suggestion')),
        findsNothing,
      );
      await tap(tester, 'home-issues-more');
      expect(
        find.byKey(const ValueKey('phone-access-suggestion')),
        findsOneWidget,
      );
      // Plain words; steps on the way never show; a call says it rang.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('activity-tally')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('2 buzzed'), findsOneWidget);
      expect(find.text('1 quiet'), findsOneWidget);
      expect(find.text('1 not sent'), findsOneWidget);
      expect(find.text('Buzzed · Two pulses · Keyword'), findsOneWidget);
      expect(find.text('Rang'), findsOneWidget);
      expect(find.text('Kept quiet · Quiet hours'), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-step-queued')), findsNothing);
      // Everything else, with filters and the diagnostics.
      await tap(tester, 'activity-details');
      expect(find.text('Activity'), findsOneWidget);
      await tap(tester, 'activity-filter-problem');
      expect(
        find.byKey(const ValueKey('activity-lost-failed')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('activity-sent-verified')),
        findsNothing,
      );
      await tap(tester, 'activity-menu');
      expect(find.text('Copy diagnostic report'), findsOneWidget);
      expect(find.text('Clear history'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Home toggles quiet hours with the saved times', (tester) async {
    access = true;
    running = true;
    rules.addAll({'startMinute': 1380, 'endMinute': 360});
    await mount(tester);
    await tap(tester, 'home-quiet-hours');
    expect(rules['quietEnabled'], isTrue);
    expect(rules['startMinute'], 1380);
    expect(rules['endMinute'], 360);
    expect(find.textContaining('Quiet hours on'), findsOneWidget);
    expect(find.textContaining('On · '), findsOneWidget);
    // It has an action, yet goes away on its own.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quiet hours on'), findsNothing);
    await tap(tester, 'home-quiet-hours');
    expect(rules['quietEnabled'], isFalse);
    // A long press opens the Quiet hours page.
    await tester.longPress(find.byKey(const ValueKey('home-quiet-hours')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quiet-hours-page')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'Find my Air rings strongly for 30 seconds and stops on request',
    () async {
      await controller.refresh(force: true);
      ringAcknowledgement = Completer<void>();
      final ring = controller.ringToFind();
      await Future<void>.delayed(Duration.zero);
      expect(controller.findRinging, isTrue);
      final args = Map<Object?, Object?>.from(lastRingArguments! as Map);
      expect(args['intensity'], HapticIntensity.high.wireValue);
      expect(args['maxMillis'], 30000);
      expect(args['gapMillis'], 800);
      await controller.stopFindRing();
      await ring;
      expect(calls, contains('stopRing'));
      expect(controller.findRinging, isFalse);
      ringAcknowledgement = null;
    },
  );

  test('Find my Air rings through the relay while it holds the Air', () async {
    access = true;
    running = true;
    await controller.refresh(force: true);
    ringAcknowledgement = Completer<void>();
    final ring = controller.ringToFind();
    await Future<void>.delayed(Duration.zero);
    expect(calls, contains('findRing'));
    expect(calls, isNot(contains('ring')));
    await controller.stopFindRing();
    await ring;
    expect(calls, contains('stopFindRing'));
    ringAcknowledgement = null;
  });

  testWidgets('history distinguishes verification and uncertain failure', (
    tester,
  ) async {
    history = [
      {
        'commandId': 'one',
        'sourcePackage': 'com.whatsapp',
        'stage': 'verified',
        'atMillis': 1000,
        'latencyMillis': 125,
        'preset': 'double',
        'tone': 'urgent',
      },
      {
        'commandId': 'two',
        'sourcePackage': 'com.whatsapp',
        'stage': 'failed',
        'atMillis': 2000,
        'errorCode': 'TIMEOUT',
      },
    ];
    await mount(tester);
    final target = find.byKey(const ValueKey('activity-one-verified'));
    await tester.scrollUntilVisible(
      target,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: target, matching: find.text('WhatsApp')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: target,
        matching: find.textContaining('Buzzed · Two pulses · Urgent tone'),
      ),
      findsOneWidget,
    );
    expect(controller.history, hasLength(2));
    expect(controller.exportJson(), contains('TIMEOUT'));
    expect(controller.exportJson(), contains('"preset": "double"'));
    expect(controller.exportJson(), isNot(contains('urgent')));
    expect(controller.history.first['tone'], 'urgent');
    await tap(tester, 'activity-two-failed');
    expect(find.textContaining('delivery is uncertain'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'find and add chats while the relay runs without leaking report identities',
    (tester) async {
      access = true;
      running = true;
      selected.add('com.whatsapp');
      await mount(tester);
      await tap(tester, 'add-chat');
      expect(controller.captureRemainingMillis, 600000);
      expect(find.text('Waiting for new messages… 10:00'), findsOneWidget);
      await tap(tester, 'add-abcdef012345');
      expect(controller.settings.chats.single.label, 'Private Alice');
      expect(
        find.textContaining('Added · WhatsApp · Same as app'),
        findsOneWidget,
      );
      expect(controller.exportJson(), isNot(contains('Private Alice')));
      expect(controller.exportJson(), isNot(contains('abcdef012345')));
      expect(controller.report()['relay'], containsPair('savedChatCount', 1));
      await tap(tester, 'close-add-chat');
      expect(controller.captureRemainingMillis, 0);
      expect(find.byKey(const ValueKey('chat-abcdef012345')), findsOneWidget);
      // Edits apply live: the relay was never stopped.
      expect(running, isTrue);
      expect(calls, isNot(contains('stop')));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('only saved chats can buzz per app without stopping the relay', (
    tester,
  ) async {
    access = true;
    running = true;
    selected.addAll(['com.whatsapp', 'org.thoughtcrime.securesms']);
    await mount(tester);
    await tap(tester, 'conversation-picker');
    // Every turned-on chat app gets its own switch; the calendar does not.
    expect(
      find.byKey(const ValueKey('only-saved-org.thoughtcrime.securesms')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('only-saved-com.google.android.calendar')),
      findsNothing,
    );
    await tap(tester, 'only-saved-com.whatsapp');
    expect(controller.settings.onlySavedChats, {'com.whatsapp'});
    expect(find.text('Nobody saved yet, so nothing buzzes'), findsOneWidget);
    expect(
      controller.report()['relay'],
      containsPair('onlySavedChatAppCount', 1),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Only saved chats in WhatsApp'), findsOneWidget);
    expect(running, isTrue);
    expect(calls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('name-matched chats are added without a dialog and explained', (
    tester,
  ) async {
    access = true;
    nameCandidate = true;
    await mount(tester);
    await tap(tester, 'add-chat');
    expect(find.text('WhatsApp · Matched by name'), findsOneWidget);
    await tap(tester, 'add-abcdef012345');
    expect(lastSelection, {'id': 'abcdef012345', 'preset': null});
    expect(controller.settings.chats.single.nameMatch, isTrue);
    await tap(tester, 'close-add-chat');
    expect(
      find.textContaining('“Matched by name”: the app gave no chat ID'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing a saved chat asks first', (tester) async {
    access = true;
    rules['chats'] = [
      {
        'id': 'private-chat',
        'label': 'Alice',
        'packageName': 'com.whatsapp',
        'kind': 'shortcut',
        'preset': 'high',
      },
    ];
    await mount(tester);
    await tap(tester, 'conversation-picker');
    expect(find.textContaining('One pulse · High'), findsOneWidget);
    await tap(tester, 'remove-chat-private-chat');
    await tap(tester, 'confirm-remove-chat');
    expect(controller.settings.chats, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home pause and resume preserve the running relay', (
    tester,
  ) async {
    access = true;
    running = true;
    await mount(tester);
    // Pausing happens from the relay's notification; Home offers Resume.
    await controller.setPause(15);
    await tester.pumpAndSettle();
    expect(controller.settings.silenceReason, 'paused');
    expect(running, isTrue);
    await tap(tester, 'resume-relay');
    expect(controller.settings.silenceReason, isNull);
    expect(calls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'preset preview does not save and explicit strength is disclosed',
    (tester) async {
      access = true;
      running = true;
      await mount(tester);
      await tap(tester, 'nav-rules');
      await tap(tester, 'default-vibration');
      await tap(tester, 'preset-low');
      // The option itself says the strength stays.
      expect(find.text('Your Air stays on low afterwards'), findsOneWidget);
      await tap(tester, 'preview-rule');
      expect(calls, contains('previewPreset'));
      expect(calls, isNot(contains('saveDefaultPreset')));
      expect(controller.settings.defaultPreset, VibrationPreset.single);
      expect(find.text('Sent'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Try it'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a chat inherits its app preset when previewed without saving', (
    tester,
  ) async {
    access = true;
    selected.add('com.whatsapp');
    (rules['apps'] as Map)['com.whatsapp'] = {'enabled': true, 'preset': 'low'};
    rules['chats'] = [
      {'id': 'private-chat', 'label': 'Alice', 'packageName': 'com.whatsapp'},
    ];
    await mount(tester);
    await tap(tester, 'conversation-picker');
    await tap(tester, 'chat-private-chat');
    await tap(tester, 'preview-rule');
    expect(lastTapArguments, {'intensity': 2});
    expect(calls, isNot(contains('saveChat')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quiet hours save without stopping the relay', (tester) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'nav-rules');
    await tap(tester, 'quiet-hours');
    // Its own page: the switch saves at once, like the other pages.
    expect(find.byKey(const ValueKey('quiet-hours-page')), findsOneWidget);
    await tap(tester, 'quiet-enabled');
    expect(controller.settings.quietEnabled, isTrue);
    expect(find.byKey(const ValueKey('quiet-day')), findsOneWidget);
    expect(find.byKey(const ValueKey('quiet-start')), findsOneWidget);
    expect(find.byKey(const ValueKey('quiet-end')), findsOneWidget);
    expect(running, isTrue);
    expect(calls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('zero-event diagnostics remain visible after capture ends', (
    tester,
  ) async {
    access = true;
    conversations['diagnostics'] = {'seen': 0, 'privateLabel': 'SECRET'};
    await mount(tester);
    await tap(tester, 'add-chat');
    conversations['candidates'] = <Map<String, Object?>>[];
    conversations['captureRemainingMillis'] = 0;
    await controller.refresh();
    await tester.pumpAndSettle();
    await tap(tester, 'capture-details');
    expect(
      find.textContaining('No chat notifications arrived'),
      findsOneWidget,
    );
    expect(controller.captureDiagnostics, {'seen': 0});
    expect(controller.exportJson(), isNot(contains('SECRET')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('message tone asks before reading message text', (tester) async {
    access = true;
    await mount(tester);
    await tap(tester, 'message-tone-row');
    expect(
      find.byKey(const ValueKey('message-tone-experimental')),
      findsOneWidget,
    );
    await tap(tester, 'message-tone');
    expect(find.byKey(const ValueKey('message-tone-consent')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('saveToneRules')));
    expect(controller.settings.toneEnabled, isFalse);
    await tap(tester, 'message-tone');
    await tap(tester, 'message-tone-confirm');
    expect(calls, contains('saveToneRules'));
    expect(controller.settings.toneEnabled, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keyword rules ask once, keep their order and can be deleted', (
    tester,
  ) async {
    access = true;
    running = true;
    await mount(tester);
    await tap(tester, 'keyword-rules');
    expect(find.byKey(const ValueKey('keyword-rules-empty')), findsOneWidget);
    await tap(tester, 'add-keyword-rule');
    await tester.enterText(
      find.byKey(const ValueKey('keyword-input')),
      'urgent, sofort, 🔥',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('keyword-chip-urgent')), findsOneWidget);
    expect(find.byKey(const ValueKey('keyword-chip-🔥')), findsOneWidget);
    await tap(tester, 'save-keyword-rule');
    expect(find.byKey(const ValueKey('keyword-consent')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('saveKeywordRules')));
    await tap(tester, 'save-keyword-rule');
    await tap(tester, 'keyword-consent-confirm');
    final first = controller.settings.keywordRules.single;
    expect(first.words, containsAll(['urgent', 'sofort', '🔥']));
    expect(first.preset, VibrationPreset.doublePulse);

    // Text is already being checked, so the second rule does not ask again.
    await tap(tester, 'add-keyword-rule');
    await tester.enterText(
      find.byKey(const ValueKey('keyword-input')),
      'unsubscribe',
    );
    await tap(tester, 'keyword-preset-mute');
    await tap(tester, 'save-keyword-rule');
    expect(find.byKey(const ValueKey('keyword-consent')), findsNothing);
    expect(controller.settings.keywordRules.map((rule) => rule.preset), [
      VibrationPreset.doublePulse,
      VibrationPreset.mute,
    ]);
    // Reports carry the count only, never the keywords.
    expect(controller.exportJson(), isNot(contains('unsubscribe')));
    expect(
      controller.report()['settings'],
      containsPair('keywordRuleCount', 2),
    );

    await tap(tester, 'keyword-rule-1');
    await tap(tester, 'delete-keyword-rule');
    expect(controller.settings.keywordRules, hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('1 rule'), findsOneWidget);
    expect(running, isTrue);
    expect(calls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'only phones that pause optimized apps get the battery suggestion',
    (tester) async {
      access = true;
      running = true;
      batteryUnrestricted = false;
      await mount(tester);
      // Stock Android keeps the relay running while optimized: no nagging.
      expect(find.byKey(const ValueKey('battery-restricted')), findsNothing);
      pausesOptimizedApps = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      await tap(tester, 'battery-settings');
      expect(calls, contains('batterySettings'));
      batteryUnrestricted = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('battery-restricted')), findsNothing);
      // Not while notifications are off.
      batteryUnrestricted = false;
      running = false;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('battery-restricted')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('calls ring by default and can buzz once instead', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    expect(find.text('Everyone'), findsOneWidget);
    await tap(tester, 'call-vibration');
    // Older settings without a mode ring.
    expect(find.text('Rings until you answer'), findsOneWidget);
    await tap(tester, 'call-mode');
    await tap(tester, 'call-mode-double');
    expect(rules['callPreset'], 'double');
    expect(rules['callRing'], isFalse);
    expect(find.text('Two pulses · Once per call'), findsOneWidget);
    await tap(tester, 'call-mode');
    await tap(tester, 'call-mode-ring');
    expect(rules['callRing'], isTrue);
    expect(find.text('Rings until you answer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('turning calls on asks for phone access, the sheet asks again', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    // Like the other Rules rows, calls open their own page; the switch is there.
    expect(find.byKey(const ValueKey('incoming-calls')), findsNothing);
    await tap(tester, 'call-vibration');
    await tap(tester, 'calls-enabled');
    expect(calls, isNot(contains('allowPhoneCalls')));
    await tap(tester, 'calls-enabled');
    expect(calls.where((c) => c == 'allowPhoneCalls'), hasLength(1));
    // Granted now: the sheet no longer offers it.
    await controller.refresh(force: true);
    await tester.pumpAndSettle();
    await tap(tester, 'call-mode');
    expect(find.byKey(const ValueKey('allow-phone-calls')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home asks once for phone access when calls are already on', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    expect(
      find.byKey(const ValueKey('phone-access-suggestion')),
      findsOneWidget,
    );
    await tap(tester, 'allow-phone-access');
    expect(calls, contains('allowPhoneCalls'));
    await controller.refresh(force: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone-access-suggestion')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the calls sheet offers phone access until it is allowed', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    await tap(tester, 'call-vibration');
    await tap(tester, 'call-mode');
    await tap(tester, 'allow-phone-calls');
    expect(calls, contains('allowPhoneCalls'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home tab carries a dot only when something needs attention', (
    tester,
  ) async {
    access = true;
    await mount(tester);
    expect(find.byKey(const ValueKey('nav-relay-badge')), findsNothing);
    bluetoothOn = false;
    await controller.refresh(force: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-relay-badge')), findsWidgets);
    expect(find.byKey(const ValueKey('status-badge-problem')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only chosen callers: picking opens contacts, the row says who', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    expect(find.text('Everyone'), findsOneWidget);
    await tap(tester, 'call-vibration');
    expect(find.byKey(const ValueKey('add-caller')), findsNothing);
    // Nobody chosen yet: choosing "only" goes straight to the contacts.
    nextPick = {'id': 'a', 'label': 'Mum', 'numberCount': 1, 'hint': '678'};
    await tap(tester, 'callers-only');
    expect(rules['callOnlyCallers'], isTrue);
    expect(calls, contains('pickCaller'));
    expect(find.text('Added Mum'), findsOneWidget);
    expect(find.byKey(const ValueKey('caller-a')), findsOneWidget);
    expect(find.text('1 number · ends in 678'), findsOneWidget);
    nextPick = {'id': 'b', 'label': 'Alex', 'numberCount': 2};
    await tap(tester, 'add-caller');
    expect(find.byKey(const ValueKey('caller-b')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Only 2 people'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chosen people and repeat callers can ring through quiet hours', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    await tap(tester, 'call-vibration');
    // Everyone rings and nobody gets through quiet hours: no people list yet.
    expect(find.byKey(const ValueKey('add-caller')), findsNothing);
    // Nobody chosen yet: letting your people through goes straight to the contacts.
    nextPick = {'id': 'a', 'label': 'Mum', 'numberCount': 1, 'hint': '678'};
    await tap(tester, 'quiet-callers');
    expect(rules['callUrgentCallers'], isTrue);
    expect(rules['callOnlyCallers'], isNot(isTrue));
    expect(calls, contains('pickCaller'));
    await revealOnCallsPage(tester, 'caller-a');
    expect(find.byKey(const ValueKey('caller-a')), findsOneWidget);
    await tap(tester, 'quiet-repeat');
    expect(rules['callRepeatCallers'], isTrue);
    expect(rules['callUrgentCallers'], isTrue);
    // The report says which calls get through, never who.
    final report = controller.exportJson();
    expect(report, contains('"quietHoursCallers": true'));
    expect(report, contains('"quietHoursRepeatCallers": true'));
    expect(report, isNot(contains('Mum')));
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Quiet hours point to where calls are let through.
    await tap(tester, 'quiet-hours');
    expect(find.byKey(const ValueKey('quiet-calls-note')), findsOneWidget);
    expect(find.text('Your people and repeat callers'), findsOneWidget);
    await tap(tester, 'quiet-calls-note');
    expect(find.byKey(const ValueKey('calls-scroll')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('calls turned off let nothing through quiet hours', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callUrgentCallers': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    await tap(tester, 'call-vibration');
    await revealOnCallsPage(tester, 'quiet-repeat');
    final repeat = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('quiet-repeat')),
    );
    expect(repeat.onChanged, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, 'quiet-hours');
    expect(find.byKey(const ValueKey('quiet-calls-note')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('backing out of the contacts adds nobody', (tester) async {
    access = true;
    rules.addAll({
      'callAlertsSupported': true,
      'callAlertsEnabled': true,
      'callOnlyCallers': true,
    });
    await mount(tester);
    await tap(tester, 'nav-rules');
    expect(find.text('Nobody chosen yet'), findsOneWidget);
    await tap(tester, 'call-vibration');
    await revealOnCallsPage(tester, 'callers-empty');
    expect(find.byKey(const ValueKey('callers-empty')), findsOneWidget);
    await tap(tester, 'add-caller');
    expect(calls, contains('pickCaller'));
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(const ValueKey('callers-empty')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing the last caller warns that no calls will buzz', (
    tester,
  ) async {
    access = true;
    rules.addAll({
      'callAlertsSupported': true,
      'callAlertsEnabled': true,
      'callOnlyCallers': true,
      'callers': [
        {'id': 'a', 'label': 'Mum', 'numberCount': 1},
      ],
    });
    await mount(tester);
    await tap(tester, 'nav-rules');
    expect(find.text('Only Mum'), findsOneWidget);
    await tap(tester, 'call-vibration');
    await tap(tester, 'remove-caller-a');
    expect(find.textContaining('no calls will buzz'), findsOneWidget);
    await tap(tester, 'confirm-remove-caller');
    expect(calls, contains('removeCaller'));
    expect(find.byKey(const ValueKey('callers-empty')), findsOneWidget);
    // Back to everyone: the list hides, the chosen callers are kept.
    await tap(tester, 'callers-everyone');
    expect(rules['callOnlyCallers'], isFalse);
    expect(find.byKey(const ValueKey('add-caller')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the report keeps only how many callers were chosen', (
    tester,
  ) async {
    access = true;
    rules.addAll({
      'callAlertsSupported': true,
      'callAlertsEnabled': true,
      'callOnlyCallers': true,
      'callers': [
        {'id': 'a', 'label': 'Mum', 'numberCount': 1, 'hint': '678'},
      ],
    });
    await mount(tester);
    final report = controller.exportJson();
    expect(report, isNot(contains('Mum')));
    final calls = (controller.report()['calls'] as Map);
    expect(calls['callerCount'], 1);
    expect(calls['onlyCallers'], isTrue);
    expect(calls['appCalls'], isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('app calls can be toggled independently of selected apps', (
    tester,
  ) async {
    access = true;
    rules.addAll({'callAlertsSupported': true, 'callAlertsEnabled': true});
    await mount(tester);
    await tap(tester, 'nav-rules');
    expect(find.text('Everyone'), findsOneWidget);
    await tap(tester, 'call-vibration');
    await tap(tester, 'calls-app-calls');
    expect(calls, contains('setAppCallsEnabled'));
    expect(rules['callAppCalls'], isFalse);
    expect((controller.report()['calls'] as Map)['appCalls'], isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Everyone · Phone only'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
