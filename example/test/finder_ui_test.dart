import 'package:fitbit_air_example/demo/finder_page.dart';
import 'package:fitbit_air_example/demo/app_theme.dart';
import 'package:fitbit_air_example/demo/demo_controller.dart';
import 'package:fitbit_air_example/demo/proximity_gauge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'finder waits for Bluetooth and reopens exactly once when it returns',
    (tester) async {
      final controller = DemoController()
        ..initialized = true
        ..bluetoothEnabled = false;
      addTearDown(controller.dispose);
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('fitbit_air/finder'), (
            call,
          ) async {
            calls.add(call.method);
            return null;
          });
      await tester.pumpWidget(
        MaterialApp(home: FinderPage(controller: controller)),
      );
      expect(find.text('Turn on Bluetooth to find your Air.'), findsOneWidget);
      expect(calls, isEmpty);
      controller.bluetoothEnabled = true;
      await tester.pump(const Duration(seconds: 3));
      expect(calls, ['listen']);
      controller.bluetoothEnabled = false;
      await tester.pump(const Duration(seconds: 2));
      expect(calls, ['listen', 'cancel']);
      controller.bluetoothEnabled = true;
      await tester.pump(const Duration(seconds: 2));
      expect(calls, ['listen', 'cancel', 'listen']);
      await tester.pumpWidget(const SizedBox());
      expect(calls.last, 'cancel');
    },
  );

  testWidgets('the finder shows the live gauge, ring and help', (tester) async {
    final controller = DemoController()..initialized = true;
    addTearDown(controller.dispose);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('fitbit_air/finder'),
          (_) async => null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('fitbit_air/finder'),
            null,
          ),
    );
    await tester.pumpWidget(
      MaterialApp(home: FinderPage(controller: controller)),
    );
    await tester.pump();
    expect(find.byType(ProximityGauge), findsOneWidget);
    expect(find.text('Searching…'), findsOneWidget);
    // Ringing needs a live signal.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('finder-ring')))
          .onPressed,
      isNull,
    );
    // Help and diagnostics sit behind the app bar's help button.
    await tester.tap(find.byTooltip('How to find your Air'));
    await tester.pumpAndSettle();
    expect(find.text('Follow the signal'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  for (final (name, size) in const [
    ('a Pixel 7 Pro', Size(412, 892)),
    ('a small phone', Size(360, 780)),
  ]) {
    testWidgets('the finder fits on $name without scrolling', (tester) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = DemoController()..initialized = true;
      addTearDown(controller.dispose);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('fitbit_air/finder'),
            (_) async => null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('fitbit_air/finder'),
              null,
            ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: airRelayTheme(Brightness.dark),
          // Status and navigation bars of a gesture-navigation phone.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
            child: child!,
          ),
          home: FinderPage(controller: controller),
        ),
      );
      await tester.pump();
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.maxScrollExtent, 0, reason: 'content scrolls');
      for (final key in ['finder-ring', 'finder-found']) {
        expect(
          find.byKey(ValueKey(key)).hitTestable(),
          findsOneWidget,
          reason: key,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final brightness in Brightness.values) {
    testWidgets(
      'gauge fits narrow screen with large text in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: airRelayTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(24),
                child: ProximityGauge(strength: .7, rssi: -58),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel('Bluetooth signal -58 dBm'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
