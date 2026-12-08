import 'package:fitbit_air_example/demo/demo_controller.dart';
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
  });
}
