import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';

/// Tasker's package; its "Air Relay trigger" notifications buzz the Air.
const taskerPackage = 'net.dinglisch.android.taskerm';

/// How to let a BuzzKill rule buzz the Air through a Tasker task, with the
/// switch that lets Tasker buzz at all: an unselected Tasker is ignored.
Future<void> showTaskerSetup(
  BuildContext context,
  DemoController controller,
  void Function(Future<void> Function()) perform,
) => showDialog<void>(
  context: context,
  builder: (context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final state = controller;
      final on = state.selectedApps.contains(taskerPackage);
      final theme = Theme.of(context);
      return AlertDialog(
        key: const ValueKey('tasker-setup'),
        title: const Text('BuzzKill via Tasker'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              key: const ValueKey('tasker-enabled'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Tasker can buzz your Air'),
              subtitle: Text(
                on ? 'On' : 'Off: Air Relay ignores Tasker’s triggers',
              ),
              value: on,
              onChanged: state.changingRelay
                  ? null
                  : (value) => perform(
                      () => state.saveAppRule(
                        taskerPackage,
                        value,
                        state.settings.apps[taskerPackage]?.preset,
                      ),
                    ),
            ),
            if (state.settings.onlyWhileAsleep)
              Padding(
                key: const ValueKey('tasker-screen-off-note'),
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '“Only when the screen is off” is on, so a BuzzKill rule '
                  'that fires while you use the phone stays quiet.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const Text(
              '1. In Tasker, create a task with a Notify action. Leave '
              'Permanent off and allow Tasker to post notifications.',
            ),
            const _TaskerValue(label: 'Title', value: 'Air Relay trigger'),
            const _TaskerValue(label: 'Text', value: '%TIMEMS'),
            const SizedBox(height: 12),
            const Text(
              '2. Start notifications, run the task, and check Latest on Home '
              'for Buzzed.',
            ),
            const SizedBox(height: 12),
            const Text(
              '3. Enable Allow External Access in Tasker. In your BuzzKill '
              'rule, choose Trigger Tasker and select the task. Turn off Air '
              'Relay’s own rules for those apps to avoid two buzzes.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      );
    },
  ),
);

class _TaskerValue extends StatelessWidget {
  const _TaskerValue({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            SelectableText(value),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Copy ${label.toLowerCase()}',
        onPressed: () => Clipboard.setData(ClipboardData(text: value)),
        icon: const Icon(Icons.content_copy),
      ),
    ],
  );
}
