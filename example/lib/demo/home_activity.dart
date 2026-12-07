import 'package:flutter/material.dart';

import 'app_icon.dart';
import 'demo_controller.dart';
import 'relay_settings.dart';

/// What happened to an alert, as the person sees it.
enum ActivityKind { buzzed, quiet, skipped, problem, system }

/// One history entry in plain words: who it came from, what happened and why.
/// Never who sent it: history holds the app and the kind of alert only.
class ActivityItem {
  const ActivityItem({
    required this.entry,
    required this.source,
    required this.icon,
    required this.kind,
    required this.outcome,
    required this.detail,
    required this.at,
    this.call = false,
  });

  /// Stages that are steps on the way, not what finally happened.
  static const _steps = {'detected', 'queued', 'merged'};

  /// Only entries that end an alert, newest first.
  static List<ActivityItem> fromHistory(DemoController state) => [
    for (final entry in state.history)
      if (!_steps.contains(entry['stage'])) ActivityItem.from(entry, state),
  ];

  factory ActivityItem.from(Map<String, Object?> entry, DemoController state) {
    final stage = entry['stage'] as String? ?? 'unknown';
    final call = entry['call'] == true;
    final packageName = entry['sourcePackage'] as String?;
    final app = packageName == null
        ? null
        : state.apps
              .where((app) => app['packageName'] == packageName)
              .firstOrNull;
    final source = stage == 'resumed'
        ? 'Air Relay'
        : packageName == null
        ? 'Test buzz'
        : app?['label'] as String? ?? (call ? 'Call' : 'Notification');
    final presetId = entry['preset'] as String?;
    final vibration = presetId == null
        ? null
        : VibrationPreset.parse(presetId).label;
    final why = switch (entry['tone']) {
      'keyword' => 'Keyword',
      'urgent' => 'Urgent tone',
      'negative' => 'Negative tone',
      'neutral' => 'Neutral tone',
      _ => null,
    };
    final (kind, outcome, reason) = switch (stage) {
      'verified' => (
        ActivityKind.buzzed,
        call ? 'Rang' : 'Buzzed',
        [?vibration, ?why].join(' · '),
      ),
      'combined' => (
        ActivityKind.buzzed,
        'Combined',
        'Shared one buzz with alerts around it',
      ),
      'paused' => (ActivityKind.quiet, 'Kept quiet', 'Paused'),
      'quiet_hours' => (ActivityKind.quiet, 'Kept quiet', 'Quiet hours'),
      'phone_awake' => (ActivityKind.quiet, 'Kept quiet', 'Phone in use'),
      'filtered' => (ActivityKind.skipped, 'Skipped', 'Your rules'),
      'silent' => (ActivityKind.skipped, 'Skipped', 'Silent notification'),
      'call_ended' => (ActivityKind.skipped, 'Skipped', 'Call ended first'),
      'duplicate' => (ActivityKind.skipped, 'Skipped', 'Already sent'),
      'cancelled' => (ActivityKind.skipped, 'Cancelled', ''),
      'resumed' => (ActivityKind.system, 'Turned back on', ''),
      'expired' => (ActivityKind.problem, 'Too late to send', ''),
      'queue_full' => (ActivityKind.problem, 'Dropped', 'Too many at once'),
      _ => (ActivityKind.problem, 'Not confirmed', 'Tap for why'),
    };
    final millis = entry['atMillis'] as int?;
    return ActivityItem(
      entry: entry,
      source: source,
      icon: app?['icon'] as String?,
      kind: kind,
      outcome: outcome,
      detail: reason,
      at: millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis),
      call: call,
    );
  }

  final Map<String, Object?> entry;
  final String source;

  /// The app's icon as the relay encodes it, when the app is known.
  final String? icon;
  final ActivityKind kind;
  final String outcome;
  final String detail;
  final DateTime? at;
  final bool call;

  String get stage => entry['stage'] as String? ?? 'unknown';
  String get subtitle => detail.isEmpty ? outcome : '$outcome · $detail';
}

/// "Today", "Yesterday", or the date.
String activityDay(BuildContext context, DateTime at) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final days = today.difference(day).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return MaterialLocalizations.of(context).formatMediumDate(at);
}

String activityTime(BuildContext context, DateTime? at) =>
    at == null ? '' : TimeOfDay.fromDateTime(at).format(context);

/// Opens everything the relay did, optionally filtered to one kind.
Future<void> openActivityPage(
  BuildContext context, {
  required DemoController controller,
  required VoidCallback exportReport,
  required void Function(Future<void> Function()) perform,
  ActivityKind? filter,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => ActivityPage(
      controller: controller,
      exportReport: exportReport,
      perform: perform,
      initialFilter: filter,
    ),
  ),
);

/// Recent activity on Home: today's tally, the last few alerts, and the way to
/// everything else.
class HomeActivity extends StatelessWidget {
  const HomeActivity({
    super.key,
    required this.controller,
    required this.exportReport,
    required this.perform,
  });
  final DemoController controller;
  final VoidCallback exportReport;
  final void Function(Future<void> Function()) perform;

  static const _shown = 5;

  void _openAll(BuildContext context, [ActivityKind? filter]) =>
      openActivityPage(
        context,
        controller: controller,
        exportReport: exportReport,
        perform: perform,
        filter: filter,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = ActivityItem.fromHistory(controller);
    // On Home, a run of system markers shows only its newest.
    final shown = <ActivityItem>[
      for (final (i, item) in items.indexed)
        if (item.kind != ActivityKind.system ||
            i == 0 ||
            items[i - 1].kind != ActivityKind.system)
          item,
    ];
    final now = DateTime.now();
    final today = items.where(
      (item) =>
          item.at != null &&
          item.at!.year == now.year &&
          item.at!.month == now.month &&
          item.at!.day == now.day,
    );
    int count(ActivityKind kind) =>
        today.where((item) => item.kind == kind).length;
    final buzzed = today
        .where(
          (item) =>
              item.kind == ActivityKind.buzzed && item.stage == 'verified',
        )
        .length;
    final quiet = count(ActivityKind.quiet);
    final problems = count(ActivityKind.problem);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: [
              Expanded(
                child: Text('Latest', style: theme.textTheme.titleMedium),
              ),
              if (items.isNotEmpty)
                // The chips' own padding would pull the last one off the edge.
                Transform.translate(
                  offset: const Offset(6, 0),
                  child: Wrap(
                    key: const ValueKey('activity-tally'),
                    spacing: 4,
                    children: [
                      _TallyChip(
                        label: '$buzzed buzzed',
                        onTap: () => _openAll(context, ActivityKind.buzzed),
                      ),
                      if (quiet > 0)
                        _TallyChip(
                          label: '$quiet quiet',
                          onTap: () => _openAll(context, ActivityKind.quiet),
                        ),
                      if (problems > 0)
                        _TallyChip(
                          label: '$problems not sent',
                          problem: true,
                          onTap: () => _openAll(context, ActivityKind.problem),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Your alerts will appear here.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        for (final item in shown.take(_shown))
          ActivityRow(item: item, controller: controller, showDay: true),
        if (items.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('activity-details'),
              // Text on the content edge, like the rows above it.
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _openAll(context),
              child: const Text('See all activity'),
            ),
          ),
      ],
    );
  }
}

class _TallyChip extends StatelessWidget {
  const _TallyChip({
    required this.label,
    required this.onTap,
    this.problem = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool problem;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: problem ? colors.error : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// One alert: app icon, app, what happened and why, and when. Only problems
/// get a colour; everything else stays calm.
class ActivityRow extends StatelessWidget {
  const ActivityRow({
    super.key,
    required this.item,
    required this.controller,
    this.showDay = false,
  });
  final ActivityItem item;
  final DemoController controller;

  /// Prefix the time with the day when it is not today.
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final at = item.at;
    final day = at == null ? null : activityDay(context, at);
    final time = activityTime(context, at);
    final when = showDay && day != null && day != 'Today' ? '$day $time' : time;
    final key = ValueKey('activity-${item.entry['commandId']}-${item.stage}');
    if (item.kind == ActivityKind.system) {
      // Not an alert: a thin marker in the timeline.
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '${item.outcome} · $when',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
      );
    }
    final problem = item.kind == ActivityKind.problem;
    final muted =
        item.kind == ActivityKind.quiet || item.kind == ActivityKind.skipped;
    return ListTile(
      key: key,
      contentPadding: EdgeInsets.zero,
      leading: _ActivityIcon(item: item),
      title: Text(item.source, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        item.subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: problem
              ? colors.error
              : muted
              ? colors.onSurfaceVariant
              : null,
        ),
      ),
      trailing: Text(
        when,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      onTap: () => showActivityDetails(context, item),
    );
  }
}

class _ActivityIcon extends StatelessWidget {
  const _ActivityIcon({required this.item});
  final ActivityItem item;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = item.entry['sourcePackage'] == null
        ? Icons.vibration
        : item.call
        ? Icons.call_outlined
        : Icons.notifications_none;
    final icon = item.icon == null
        ? CircleAvatar(
            radius: 20,
            backgroundColor: colors.surfaceContainerHighest,
            foregroundColor: colors.onSurfaceVariant,
            child: Icon(fallback, size: 20),
          )
        : SizedBox.square(dimension: 40, child: AppIcon(encoded: item.icon));
    final badge = switch (item.kind) {
      ActivityKind.problem => (Icons.error, colors.error),
      ActivityKind.quiet => (Icons.bedtime, colors.onSurfaceVariant),
      _ when item.call => (Icons.call, colors.primary),
      _ => null,
    };
    if (badge == null) return icon;
    return SizedBox.square(
      dimension: 40,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: icon),
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                shape: BoxShape.circle,
              ),
              padding: const EdgeInsets.all(1.5),
              child: Icon(badge.$1, size: 15, color: badge.$2),
            ),
          ),
        ],
      ),
    );
  }
}

/// What happened, in a sentence, and what to do about a problem.
Future<void> showActivityDetails(BuildContext context, ActivityItem item) {
  final code = item.entry['errorCode'] as String?;
  final latency = item.entry['latencyMillis'] as int?;
  final explanation = switch (item.stage) {
    'resumed' => resumedExplanation(item.entry['commandId'] as String?),
    'verified' when item.call =>
      'Your Air rang while the call rang and acknowledged the commands.',
    'verified' => 'Your Air acknowledged the vibration.',
    'combined' =>
      'Alerts that arrive close together share one buzz, so Google Health has time to sync.',
    'paused' => 'Notifications were paused, so this alert stayed quiet.',
    'quiet_hours' => 'It arrived during quiet hours, so it stayed quiet.',
    'phone_awake' =>
      'You were using your phone, and “Only when the screen is off” is on.',
    'filtered' =>
      item.call
          ? 'Your call rules kept this call quiet.'
          : 'Your rules for this app, chat or keyword kept it quiet.',
    'silent' => 'The app posted it silently, so the Air stayed quiet too.',
    'call_ended' => 'The call stopped ringing before the Air could ring.',
    'duplicate' => 'This alert had already been sent.',
    'cancelled' => 'It was cancelled before it was sent.',
    'expired' =>
      'Your Air could not be reached in time, so the alert was dropped.',
    'queue_full' => 'Too many alerts arrived at once; this one was dropped.',
    _ =>
      code == null
          ? 'Your Air did not confirm this vibration.'
          : DemoController.recoveryHint(code),
  };
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.source, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            [
              item.subtitle,
              if (item.at != null)
                '${activityDay(context, item.at!)} ${activityTime(context, item.at)}',
            ].join(' · '),
          ),
          const SizedBox(height: 16),
          Text(explanation),
          if (latency != null) ...[
            const SizedBox(height: 8),
            Text(
              '${(latency / 1000).toStringAsFixed(1)} s from the notification to the end.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    ),
  );
}

/// Why the relay came back on its own, from the history entry's fixed label.
String resumedExplanation(String? commandId) {
  final reason = commandId?.split('-').elementAtOrNull(1);
  final cause = switch (reason) {
    'restart' => 'after your phone restarted',
    'update' => 'after Air Relay was updated',
    'listener' => 'after Android reconnected notification access',
    'process' => 'after Android closed Air Relay in the background',
    'watchdog' => 'after a stuck command',
    _ => 'after an interruption',
  };
  return 'You left notifications on, so Air Relay turned them back on $cause. Tap Stop if you want them off.';
}

/// Everything the relay did, by day, with filters; diagnostics live here.
class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.controller,
    required this.exportReport,
    required this.perform,
    this.initialFilter,
  });
  final DemoController controller;
  final VoidCallback exportReport;
  final void Function(Future<void> Function()) perform;
  final ActivityKind? initialFilter;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  late ActivityKind? _filter = widget.initialFilter;

  bool _matches(ActivityItem item) => switch (_filter) {
    null => true,
    // Quiet and skipped both mean "did not buzz, on purpose".
    ActivityKind.quiet =>
      item.kind == ActivityKind.quiet || item.kind == ActivityKind.skipped,
    final kind => item.kind == kind,
  };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final state = widget.controller;
      final items = ActivityItem.fromHistory(state).where(_matches).toList();
      final colors = Theme.of(context).colorScheme;
      final rows = <Widget>[];
      String? day;
      for (final item in items) {
        final itemDay = item.at == null ? '' : activityDay(context, item.at!);
        if (itemDay != day) {
          day = itemDay;
          rows.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
              child: Text(
                itemDay,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }
        rows.add(ActivityRow(item: item, controller: state));
      }
      return Scaffold(
        appBar: AppBar(
          title: const Text('Activity'),
          actions: [
            PopupMenuButton<String>(
              key: const ValueKey('activity-menu'),
              onSelected: (value) {
                if (value == 'export') widget.exportReport();
                if (value == 'clear') widget.perform(state.clearHistory);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  key: ValueKey('export-report'),
                  value: 'export',
                  child: Text('Copy diagnostic report'),
                ),
                PopupMenuItem(
                  key: const ValueKey('clear-history'),
                  value: 'clear',
                  enabled: !state.changingRelay && state.history.isNotEmpty,
                  child: const Text('Clear history'),
                ),
              ],
            ),
          ],
        ),
        body: ListView(
          key: const ValueKey('activity-scroll'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final (filter, label) in const [
                  (null, 'All'),
                  (ActivityKind.buzzed, 'Buzzed'),
                  (ActivityKind.quiet, 'Quiet'),
                  (ActivityKind.problem, 'Not sent'),
                ])
                  ChoiceChip(
                    key: ValueKey('activity-filter-${filter?.name ?? 'all'}'),
                    label: Text(label),
                    selected: _filter == filter,
                    onSelected: (_) => setState(() => _filter = filter),
                  ),
              ],
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  _filter == null
                      ? 'No activity yet.'
                      : 'Nothing here in the last ${state.history.length} alerts.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            ...rows,
            const SizedBox(height: 16),
            Text(
              'Air Relay keeps the last 100 events on this phone: the app and '
              'what happened, never who sent it or what it said.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      );
    },
  );
}
