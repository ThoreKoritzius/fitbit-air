import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/relay_settings.dart';
import 'package:fitbit_air_example/demo/rules_panel.dart';
import 'package:fitbit_air_example/demo/tasker_setup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Rules offers BuzzKill setup only when Tasker is installed', (
    tester,
  ) async {
    final controller = DemoController();
    addTearDown(controller.dispose);
    Future<void> render() => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RulesPanel(controller: controller, perform: (_) {}),
        ),
      ),
    );
    await render();
    final row = find.byKey(const ValueKey('tasker-bridge'));
    expect(row, findsNothing);

    controller.apps = [
      {'packageName': taskerPackage, 'label': 'Tasker'},
    ];
    await render();
    await tester.scrollUntilVisible(
      row,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tasker-setup')), findsOneWidget);
    expect(find.text('%TIMEMS'), findsOneWidget);
    expect(find.text('Air Relay trigger'), findsOneWidget);
    // Opening the guide never selects Tasker by itself.
    expect(controller.selectedApps, isNot(contains(taskerPackage)));
    final toggle = find.byKey(const ValueKey('tasker-enabled'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).onChanged, isNotNull);
  });

  testWidgets('the guide warns when the screen-off rule would hold triggers', (
    tester,
  ) async {
    final controller = DemoController()
      ..apps = [
        {'packageName': taskerPackage, 'label': 'Tasker'},
      ];
    addTearDown(controller.dispose);
    controller.selectedApps = {taskerPackage};
    controller.settings = const RelaySettings(onlyWhileAsleep: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTaskerSetup(context, controller, (_) {}),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('tasker-enabled')))
          .value,
      isTrue,
    );
    expect(
      find.byKey(const ValueKey('tasker-screen-off-note')),
      findsOneWidget,
    );
  });
}
