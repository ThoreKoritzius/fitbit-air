import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tasker's package; its "Air Relay trigger" notifications buzz the Air.
const taskerPackage = 'net.dinglisch.android.taskerm';

/// How to let a BuzzKill rule buzz the Air through a Tasker task.
Future<void> showTaskerSetup(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    key: const ValueKey('tasker-setup'),
    title: const Text('BuzzKill via Tasker'),
    scrollable: true,
    content: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '1. In Tasker, create a task with a Notify action. Leave Permanent '
          'off and allow Tasker to post notifications.',
        ),
        _TaskerValue(label: 'Title', value: 'Air Relay trigger'),
        _TaskerValue(label: 'Text', value: '%TIMEMS'),
        SizedBox(height: 12),
        Text(
          '2. Turn on Tasker under Rules › Apps and start notifications. Run '
          'the task, then check Latest on Home for Buzzed. If it says Phone '
          'in use, turn off “Only when the screen is off” for the test.',
        ),
        SizedBox(height: 12),
        Text(
          '3. Enable Allow External Access in Tasker. In your BuzzKill rule, '
          'choose Trigger Tasker and select the task. Turn off Air Relay’s own '
          'rules for those apps to avoid two buzzes.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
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
