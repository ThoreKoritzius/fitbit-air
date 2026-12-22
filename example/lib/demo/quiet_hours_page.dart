import 'package:flutter/material.dart';

import 'calls_page.dart';
import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

/// Opens the Quiet hours page.
Future<void> openQuietHours(
  BuildContext context,
  DemoController controller,
  void Function(Future<void> Function()) perform,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => QuietHoursPage(controller: controller, perform: perform),
  ),
);

/// "22:00" or "10:00 PM", in the phone's own time format.
String formatMinute(BuildContext context, int minute) =>
    TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);

/// Whether [minute] (0–1439) falls in the daily window from [start] to [end];
/// a window past midnight wraps. Matches the relay's own check.
bool inQuietWindow(int minute, int start, int end) => start < end
    ? minute >= start && minute < end
    : minute >= start || minute < end;

/// Quiet hours: the daily schedule, what it looks like over a day, and which
/// calls still ring during it.
class QuietHoursPage extends StatelessWidget {
  const QuietHoursPage({
    super.key,
    required this.controller,
    required this.perform,
  });
  final DemoController controller;
  final void Function(Future<void> Function()) perform;

  Future<void> _save(
    BuildContext context, {
    bool? enabled,
    int? start,
    int? end,
  }) async {
    final settings = controller.settings;
    final nextStart = start ?? settings.startMinute;
    final nextEnd = end ?? settings.endMinute;
    if (nextStart == nextEnd) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Choose different start and end times.'),
          ),
        );
      return;
    }
    await attemptSave(
      context,
      () => controller.saveQuietHours(
        enabled ?? settings.quietEnabled,
        nextStart,
        nextEnd,
      ),
      failure: controller.setupError,
    );
  }

  Future<void> _pick(BuildContext context, {required bool start}) async {
    final settings = controller.settings;
    final value = start ? settings.startMinute : settings.endMinute;
    final time = await showTimePicker(
      context: context,
      helpText: start ? 'Quiet hours start' : 'Quiet hours end',
      initialTime: TimeOfDay(hour: value ~/ 60, minute: value % 60),
    );
    if (time == null || !context.mounted) return;
    final minute = time.hour * 60 + time.minute;
    await _save(
      context,
      start: start ? minute : null,
      end: start ? null : minute,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final settings = controller.settings;
      final busy = controller.changingRelay;
      final on = settings.quietEnabled;
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      );
      final overnight = settings.endMinute <= settings.startMinute;
      return Scaffold(
        appBar: AppBar(title: const Text('Quiet hours')),
        body: ListView(
          key: const ValueKey('quiet-hours-page'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(
              'Your Air stays quiet every day between these times. Alerts '
              'that arrive meanwhile are not replayed later.',
              style: muted,
            ),
            const SizedBox(height: 24),
            _QuietDay(settings: settings),
            const SizedBox(height: 24),
            SettingsSection(
              title: 'Schedule',
              children: [
                SwitchListTile(
                  key: const ValueKey('quiet-enabled'),
                  // Same text edge as Starts and Ends below.
                  secondary: const Icon(Icons.notifications_paused_outlined),
                  title: const Text('Quiet hours'),
                  subtitle: const RowSummary('Every day'),
                  value: on,
                  onChanged: busy
                      ? null
                      : (enabled) => _save(context, enabled: enabled),
                ),
                ListTile(
                  key: const ValueKey('quiet-start'),
                  enabled: !busy,
                  leading: const Icon(Icons.bedtime_outlined),
                  title: const Text('Starts'),
                  trailing: Text(
                    formatMinute(context, settings.startMinute),
                    style: theme.textTheme.titleMedium,
                  ),
                  onTap: () => _pick(context, start: true),
                ),
                ListTile(
                  key: const ValueKey('quiet-end'),
                  enabled: !busy,
                  leading: const Icon(Icons.wb_sunny_outlined),
                  title: const Text('Ends'),
                  subtitle: overnight ? const RowSummary('Next day') : null,
                  trailing: Text(
                    formatMinute(context, settings.endMinute),
                    style: theme.textTheme.titleMedium,
                  ),
                  onTap: () => _pick(context, start: false),
                ),
              ],
            ),
            if (settings.callAlertsSupported && settings.callAlertsEnabled)
              SettingsSection(
                title: 'During quiet hours',
                footer:
                    'Pause on Home to go quiet right now, whatever the time.',
                children: [
                  ListTile(
                    key: const ValueKey('quiet-calls-note'),
                    leading: const Icon(Icons.phone_in_talk_outlined),
                    title: const Text('Calls that still ring'),
                    subtitle: RowSummary(_callsThrough(settings)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            CallsPage(controller: controller, perform: perform),
                      ),
                    ),
                  ),
                ],
              )
            else
              Text(
                'Pause on Home to go quiet right now, whatever the time.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// "Your people and repeat callers", "Repeat callers", or "None".
String _callsThrough(RelaySettings settings) =>
    switch ((settings.callUrgentCallers, settings.callRepeatCallers)) {
      (true, true) => 'Your people and repeat callers',
      (true, false) => 'Your people',
      (false, true) => 'Repeat callers',
      _ => 'None',
    };

/// Today at a glance: where the quiet window falls over 24 hours, and now.
class _QuietDay extends StatelessWidget {
  const _QuietDay({required this.settings});
  final RelaySettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final on = settings.quietEnabled;
    final start = settings.startMinute;
    final end = settings.endMinute;
    final now = TimeOfDay.now();
    final minute = now.hour * 60 + now.minute;
    final quietNow = on && inQuietWindow(minute, start, end);
    final status = !on
        ? 'Off'
        : quietNow
        ? 'Quiet now · until ${formatMinute(context, end)}'
        : 'Starts at ${formatMinute(context, start)}';
    // The window as fractions of the day; past midnight it is two pieces.
    final spans = start < end
        ? [(start / 1440, end / 1440)]
        : [(start / 1440, 1.0), (0.0, end / 1440)];
    return Semantics(
      container: true,
      label: 'Quiet hours: $status',
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('quiet-day'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        decoration: BoxDecoration(
          color: on
              ? colors.primaryContainer.withValues(alpha: .45)
              : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  quietNow ? Icons.bedtime : Icons.bedtime_outlined,
                  color: on ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    status,
                    key: const ValueKey('quiet-status'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 14,
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 3,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.onSurface.withValues(alpha: .08),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      for (final (from, to) in spans)
                        Positioned(
                          left: width * from,
                          width: width * (to - from),
                          top: 3,
                          height: 8,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: on
                                  ? colors.primary
                                  : colors.onSurface.withValues(alpha: .25),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      // Now.
                      Positioned(
                        left: (width * minute / 1440 - 1).clamp(0, width - 2),
                        top: 0,
                        width: 2,
                        height: 14,
                        child: ColoredBox(color: colors.onSurface),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            // Each label sits under its hour and gets a fifth of the width
            // less a gap, shrinking to fit, so large text can't run labels
            // together.
            LayoutBuilder(
              builder: (context, constraints) => Stack(
                children: [
                  for (final hour in const [0, 6, 12, 18, 24])
                    Align(
                      alignment: Alignment(hour / 12 - 1, 0),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth / 5 - 6,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatMinute(context, (hour % 24) * 60),
                            key: ValueKey('quiet-day-label-$hour'),
                            maxLines: 1,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
