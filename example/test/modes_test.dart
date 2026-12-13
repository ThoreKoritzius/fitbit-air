import 'package:fitbit_air_example/demo/app_theme.dart';
import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/modes.dart';
import 'package:fitbit_air_example/demo/relay_settings.dart';
import 'package:fitbit_air_example/demo/rules_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stand-in for the phone's mode store, answering like `RelayRuleStore.status`.
class _FakePhone {
  _FakePhone(this.modes, this.active);
  List<Map<String, Object?>> modes;
  String active;
  final calls = <MethodCall>[];

  Map<String, Object?> get status => {
    'selectedApps': [
      ...modes.firstWhere((m) => m['id'] == active)['selectedApps']! as List,
    ],
    'rules': {'activeMode': active, 'modes': modes, 'defaultPreset': 'single'},
  };

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    final args = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'switchMode':
        active = args['id'] as String;
      case 'createMode':
        final current = modes.firstWhere((m) => m['id'] == active);
        final id = 'm${modes.length}';
        modes = [
          ...modes,
          {...current, 'id': id, 'name': args['name'], 'icon': args['icon']},
        ];
        active = id;
      case 'deleteMode':
        final index = modes.indexWhere((m) => m['id'] == args['id']);
        if (active == args['id']) {
          active = modes[index > 0 ? index - 1 : 1]['id']! as String;
        }
        modes = [...modes]..removeAt(index);
    }
    return call.method == 'status' ? status : null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const device = MethodChannel('fitbit_air');
  tearDown(() {
    messenger.setMockMethodCallHandler(DemoController.channel, null);
    messenger.setMockMethodCallHandler(device, null);
  });

  Map<String, Object?> mode(
    String id,
    String name,
    List<String> apps, {
    String icon = 'home',
    bool calls = false,
  }) => {
    'id': id,
    'name': name,
    'icon': icon,
    'selectedApps': apps,
    'calls': calls,
  };

  Future<(DemoController, _FakePhone)> setUp(
    WidgetTester tester,
    List<Map<String, Object?>> modes, {
    bool modesPage = false,
  }) async {
    final phone = _FakePhone(modes, modes.first['id']! as String);
    messenger.setMockMethodCallHandler(DemoController.channel, phone.handle);
    messenger.setMockMethodCallHandler(
      device,
      (_) async => <String, Object?>{},
    );
    final controller = DemoController()
      ..apps = [
        {'packageName': 'com.whatsapp', 'label': 'WhatsApp'},
        {'packageName': 'com.mail', 'label': 'Mail'},
      ];
    addTearDown(controller.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.runAsync(() => controller.refresh(force: true));
    await tester.pumpWidget(
      MaterialApp(
        theme: airRelayTheme(Brightness.light),
        home: modesPage
            ? ModesPage(controller: controller, perform: (action) => action())
            : Scaffold(
                body: AnimatedBuilder(
                  animation: controller,
                  builder: (_, _) => RulesPanel(
                    controller: controller,
                    perform: (action) => action(),
                    scrollController: scroll,
                  ),
                ),
              ),
      ),
    );
    return (controller, phone);
  }

  testWidgets('a single mode looks like no modes but can grow into some', (
    tester,
  ) async {
    await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
    ]);
    expect(find.byKey(const ValueKey('rules-mode')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('modes-row')),
      200,
    );
    expect(find.textContaining('Keep other rules'), findsOneWidget);
    expect(find.text('When it stays quiet'), findsOneWidget);
  });

  testWidgets('with modes, one card at the top manages them', (tester) async {
    await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ]);
    expect(find.text('Editing this mode'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Shared across all modes'), 200);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rules-order')),
      200,
    );
    expect(find.byKey(const ValueKey('modes-row')), findsNothing);
  });

  testWidgets('Rules names the mode it edits and switches with undo', (
    tester,
  ) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp', 'com.mail'], calls: true),
      mode('family', 'Only family', ['com.whatsapp'], icon: 'people'),
    ]);
    expect(find.text('Everyday'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rules-mode')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mode-sheet')), findsOneWidget);
    expect(find.text('Switch mode'), findsOneWidget);
    expect(find.text('2 apps · all calls'), findsOneWidget);
    expect(find.text('WhatsApp · calls off'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mode-family')));
    await tester.pumpAndSettle();
    expect(
      phone.calls.where((c) => c.method == 'switchMode').single.arguments,
      {'id': 'family'},
    );
    expect(controller.settings.activeMode?.name, 'Only family');
    expect(find.text('Only family is on'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(controller.settings.activeModeId, 'everyday');
  });

  testWidgets('a new mode needs a unique name and copies the one that is on', (
    tester,
  ) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('new-mode')));
    await tester.pumpAndSettle();
    expect(
      find.text('Copies Everyday’s rules and switches to your new mode.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('save-mode')));
    await tester.pump();
    expect(find.text('Give the mode a name.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('mode-name')),
      ' everyday ',
    );
    await tester.tap(find.byKey(const ValueKey('save-mode')));
    await tester.pump();
    expect(find.textContaining('already have a mode'), findsOneWidget);
    expect(phone.calls.where((c) => c.method == 'createMode'), isEmpty);

    await tester.enterText(find.byKey(const ValueKey('mode-name')), ' Work ');
    await tester.tap(find.byKey(const ValueKey('mode-icon-work')));
    await tester.tap(find.byKey(const ValueKey('save-mode')));
    await tester.pumpAndSettle();
    expect(phone.calls.singleWhere((c) => c.method == 'createMode').arguments, {
      'name': 'Work',
      'icon': 'work',
    });
    expect(controller.settings.activeMode?.name, 'Work');
    expect(find.byKey(const ValueKey('mode-editor')), findsNothing);
  });

  testWidgets('creating from Rules lands at the top, on the new mode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (controller, _) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
    ]);
    // The Modes row is at the bottom of Rules.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('modes-row')),
      200,
    );
    await tester.tap(find.byKey(const ValueKey('modes-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-mode')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('mode-name')),
      'Only family',
    );
    await tester.tap(find.text('Create & customize'));
    await tester.pumpAndSettle();
    expect(find.byType(ModesPage), findsNothing);
    expect(controller.settings.activeMode?.name, 'Only family');
    // No scrolling back: the new mode's card and Apps are in view at once.
    bool inView(Finder finder) {
      final rect = tester.getRect(finder);
      return rect.top >= 0 && rect.bottom <= 620;
    }

    final card = find.byKey(const ValueKey('rules-mode'));
    expect(inView(card), isTrue);
    expect(
      find.descendant(of: card, matching: find.text('Only family')),
      findsOneWidget,
    );
    expect(inView(find.byKey(const ValueKey('app-picker'))), isTrue);
  });

  testWidgets('creating a mode retires an earlier Undo', (tester) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('mode-work')));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('new-mode')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('mode-name')), 'Family');
    await tester.tap(find.byKey(const ValueKey('save-mode')));
    await tester.pumpAndSettle();
    expect(controller.settings.activeMode?.name, 'Family');
    expect(find.text('Undo'), findsNothing);
    expect(phone.calls.where((c) => c.method == 'switchMode'), hasLength(1));
  });

  testWidgets('undo does nothing once another mode is on', (tester) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('mode-work')));
    await tester.pumpAndSettle();
    // A mode created elsewhere is on while the snackbar still shows.
    await tester.runAsync(() => controller.createMode('Family', 'people'));
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(phone.calls.where((c) => c.method == 'switchMode'), hasLength(1));
    expect(controller.settings.activeMode?.name, 'Family');
  });

  testWidgets('undo never switches to a mode that was deleted', (tester) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('mode-work')));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);
    // Deleted elsewhere while the snackbar still shows.
    await tester.runAsync(() => controller.deleteMode('everyday'));
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(phone.calls.where((c) => c.method == 'switchMode'), hasLength(1));
    expect(controller.settings.activeModeId, 'work');
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting a mode dismisses an Undo that could point to it', (
    tester,
  ) async {
    await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('mode-work')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mode-menu-everyday')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-mode')));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('the new-mode sheet fits a narrow phone with the keyboard open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
    ], modesPage: true);
    await tester.tap(find.byKey(const ValueKey('new-mode')));
    await tester.pumpAndSettle();
    const keyboardTop = 740.0 - 300;
    for (final icon in RelayModeLimits.icons) {
      final rect = tester.getRect(find.byKey(ValueKey('mode-icon-$icon')));
      expect(rect.bottom, lessThanOrEqualTo(keyboardTop), reason: icon);
      expect(rect.right, lessThanOrEqualTo(360), reason: icon);
    }
    final save = tester.getRect(find.byKey(const ValueKey('save-mode')));
    expect(save.bottom, lessThanOrEqualTo(keyboardTop));
    expect(tester.takeException(), isNull);
  });

  test('summaries say what each mode lets through', () {
    final controller = DemoController()
      ..apps = [
        {'packageName': 'com.whatsapp', 'label': 'WhatsApp'},
        {'packageName': 'com.mail', 'label': 'Mail'},
        {'packageName': 'com.cal', 'label': 'Calendar'},
      ];
    addTearDown(controller.dispose);
    String of(RelayMode m) => modeSummary(controller, m);
    expect(
      of(
        const RelayMode(
          id: 'a',
          name: 'Everyday',
          selectedApps: {'com.whatsapp', 'com.mail', 'com.cal'},
          calls: true,
        ),
      ),
      '3 apps · all calls',
    );
    expect(
      of(
        const RelayMode(
          id: 'b',
          name: 'Only family',
          selectedApps: {'com.whatsapp'},
          onlySavedApps: {'com.whatsapp'},
          savedChats: 3,
          calls: true,
          onlyCallers: true,
          callers: 2,
        ),
      ),
      '3 saved chats · 2 callers',
    );
    expect(
      of(
        const RelayMode(
          id: 'c',
          name: 'Work',
          selectedApps: {'com.mail', 'gone.app'},
        ),
      ),
      'Mail · calls off',
    );
    expect(
      of(const RelayMode(id: 'd', name: 'Sleep', calls: true)),
      'Calls only',
    );
    expect(
      of(
        const RelayMode(
          id: 'd2',
          name: 'Phone only',
          calls: true,
          appCalls: false,
        ),
      ),
      'Phone calls only',
    );
    expect(
      of(
        const RelayMode(
          id: 'd3',
          name: 'Apps + phone',
          selectedApps: {'com.whatsapp', 'com.mail', 'com.cal'},
          calls: true,
          appCalls: false,
        ),
      ),
      '3 apps · phone calls',
    );
    expect(
      of(
        const RelayMode(
          id: 'b2',
          name: 'Family phone only',
          selectedApps: {'com.whatsapp'},
          onlySavedApps: {'com.whatsapp'},
          savedChats: 3,
          calls: true,
          appCalls: false,
          onlyCallers: true,
          callers: 2,
        ),
      ),
      '3 saved chats · 2 callers · phone only',
    );
    expect(of(const RelayMode(id: 'e', name: 'Off')), 'Nothing buzzes');
  });

  testWidgets('deleting the mode that is on says which one takes over', (
    tester,
  ) async {
    final (controller, phone) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('work', 'Work', ['com.mail']),
    ], modesPage: true);
    await controller.switchMode('work');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('mode-menu-work')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Everyday turns on'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-mode')));
    await tester.pumpAndSettle();
    expect(phone.calls.last.method, 'status');
    expect(controller.settings.modes.single.name, 'Everyday');

    // The last mode cannot be deleted.
    await tester.tap(find.byKey(const ValueKey('mode-menu-everyday')));
    await tester.pumpAndSettle();
    final delete = tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, 'Delete'),
    );
    expect(delete.enabled, isFalse);
  });

  testWidgets('the report counts modes but never names them', (tester) async {
    final (controller, _) = await setUp(tester, [
      mode('everyday', 'Everyday', ['com.whatsapp']),
      mode('peter', 'Only Peter', ['com.whatsapp']),
    ]);
    await controller.switchMode('peter');
    final report = controller.exportJson();
    expect(report, isNot(contains('Only Peter')));
    expect(report, contains('"modeCount": 2'));
    expect(report, contains('"activeModeIndex": 1'));
  });
}
