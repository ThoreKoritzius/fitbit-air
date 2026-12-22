import 'dart:ui' show SemanticsAction;

import 'package:fitbit_air_example/demo/app_theme.dart';
import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/quiet_hours_page.dart';
import 'package:fitbit_air_example/demo/relay_panel.dart';
import 'package:fitbit_air_example/demo/rules_panel.dart';
import 'package:fitbit_air_example/demo/relay_settings.dart';
import 'package:fitbit_air_example/demo/setup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('quiet hours day labels stay apart with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = DemoController()
      ..initialized = true
      ..settings = const RelaySettings(
        quietEnabled: true,
        startMinute: 22 * 60 + 30,
        endMinute: 7 * 60,
      );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: airRelayTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: QuietHoursPage(controller: controller, perform: (_) {}),
      ),
    );
    expect(tester.takeException(), isNull);
    final day = tester.getRect(find.byKey(const ValueKey('quiet-day')));
    Rect? previous;
    for (final hour in const [0, 6, 12, 18, 24]) {
      final label = tester.getRect(
        find.byKey(ValueKey('quiet-day-label-$hour')),
      );
      expect(label.left, greaterThanOrEqualTo(day.left));
      expect(label.right, lessThanOrEqualTo(day.right));
      if (previous != null) {
        expect(label.left - previous.right, greaterThanOrEqualTo(4));
      }
      previous = label;
    }
  });

  for (final restricted in [true, false]) {
    testWidgets(
      'battery details support accessibility taps (restricted: $restricted)',
      (tester) async {
        final controller = DemoController()
          ..initialized = true
          ..setupCompleted = true
          ..firmware = restricted ? '67.20001.254.14' : '67.20001.253.2';
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RelayPanel(
                controller: controller,
                perform: (_) {},
                exportReport: () {},
              ),
            ),
          ),
        );
        final tile = find.bySemanticsLabel(RegExp('^Air battery,'));
        final node = tester.getSemantics(tile);
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(find.text('Fitbit Air battery'), findsOneWidget);
        expect(
          find.text('Open Google Health'),
          restricted ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('relay controls fit a phone in ${brightness.name} mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = DemoController()
        ..initialized = true
        ..setupCompleted = true
        ..notificationControlsAllowed = true
        ..access = true
        ..listenerConnected = true
        ..bluetoothEnabled = true
        ..bluetoothPermission = true
        ..apps = [
          {'packageName': 'com.google.android.calendar', 'label': 'Calendar'},
        ];
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: airRelayTheme(brightness),
          home: Scaffold(
            appBar: AppBar(title: const Text('Air Relay')),
            body: RelayPanel(
              controller: controller,
              perform: (_) {},
              exportReport: () {},
            ),
          ),
        ),
      );
      final start = find.byKey(const ValueKey('relay-toggle'));
      expect(start.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home-quiet-hours')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'guided steps fit a narrow phone with large text in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = DemoController()
          ..initialized = true
          ..notificationControlsAllowed = true
          ..access = true
          ..listenerConnected = true
          ..bluetoothPermission = true
          ..bluetoothEnabled = true
          ..paired = true
          ..apps = [
            {'packageName': 'com.google.android.calendar', 'label': 'Calendar'},
          ];
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: airRelayTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: RelaySetupPage(controller: controller),
          ),
        );
        // Every step keeps its main button and close in reach.
        for (final key in [
          'setup-get-started',
          'setup-next',
          'setup-next',
          'setup-next',
          'setup-start-relay',
        ]) {
          expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
          expect(
            find.byKey(const ValueKey('close-setup')).hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          if (key != 'setup-start-relay') {
            await tester.tap(find.byKey(ValueKey(key)));
            await tester.pumpAndSettle();
          }
        }
        expect(
          find.byKey(const ValueKey('setup-finish-later')).hitTestable(),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'separate notification permission stays reachable with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = DemoController()
        ..access = true
        ..listenerConnected = true
        ..notificationControlsAllowed = false;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: airRelayTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: RelaySetupPage(
            controller: controller,
            initialStep: SetupStep.notifications,
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('setup-notification-controls')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('setup-skip-controls')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('setup-next')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'narrow phone with large text keeps setup and filters reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = DemoController()
        ..apps = [
          {'packageName': 'com.whatsapp', 'label': 'WhatsApp'},
          ...List.generate(
            100,
            (index) => {'packageName': 'app.$index', 'label': 'App $index'},
          ),
        ];
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: airRelayTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: RulesPanel(controller: controller, perform: (_) {}),
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('conversation-picker')),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('conversation-picker')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('conversation-picker')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('conversation-picker')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('add-chat')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('app-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('app-picker')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-search')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('refresh-apps')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('refresh-apps')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
