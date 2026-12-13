import 'package:flutter/material.dart';

import 'demo_controller.dart';

class AppSelectionButtons extends StatelessWidget {
  const AppSelectionButtons({
    super.key,
    required this.controller,
    required this.blocked,
    required this.perform,
    required this.visible,
    this.onSelectedFirst,
  });

  /// The apps the list shows now, after any search: the buttons change only these.
  final List<String> visible;

  final DemoController controller;
  final bool blocked;
  final void Function(Future<void> Function()) perform;
  final VoidCallback? onSelectedFirst;

  @override
  Widget build(BuildContext context) {
    final buttonStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 48),
    );
    final selected = visible.where(controller.selectedApps.contains).length;
    return Wrap(
      children: [
        TextButton(
          style: buttonStyle,
          key: const ValueKey('select-all-apps'),
          onPressed: blocked || visible.isEmpty || selected == visible.length
              ? null
              : () => perform(() => controller.setAppsSelected(visible, true)),
          child: const Text('Select all'),
        ),
        TextButton(
          style: buttonStyle,
          key: const ValueKey('deselect-all-apps'),
          onPressed: blocked || selected == 0
              ? null
              : () => perform(() => controller.setAppsSelected(visible, false)),
          child: const Text('Deselect all'),
        ),
        if (onSelectedFirst != null)
          TextButton(
            key: const ValueKey('sort-selected-apps'),
            style: buttonStyle,
            onPressed: onSelectedFirst,
            child: const Text('Selected first'),
          ),
      ],
    );
  }
}
