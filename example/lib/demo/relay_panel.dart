import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';
import 'quiet_hours_page.dart';
import 'relay_status.dart';
import 'relay_toggle_button.dart';
import 'air_status_strip.dart';
import 'finder_page.dart';
import 'home_activity.dart';
import 'setup_page.dart';
import 'status_style.dart';

class RelayPanel extends StatelessWidget {
  const RelayPanel({
    super.key,
    required this.controller,
    required this.perform,
    required this.exportReport,
    this.openRules,
    this.scrollController,
  });
  final DemoController controller;
  final void Function(Future<void> Function()) perform;
  final VoidCallback exportReport;
  final VoidCallback? openRules;
  final ScrollController? scrollController;

  Future<void> _setup(
    BuildContext context,
    DemoController state, {
    int initialStep = 0,
  }) async {
    final completedBefore = state.setupCompleted;
    await showRelaySetup(context, state, initialStep: initialStep);
    if (!completedBefore &&
        state.setupCompleted &&
        scrollController?.hasClients == true) {
      scrollController!.jumpTo(0);
    }
  }

  /// Quiet hours on or off with the saved times; a long press edits them.
  Widget _quietAction(BuildContext context, DemoController state) {
    final settings = state.settings;
    final on = settings.quietEnabled;
    final times =
        '${formatMinute(context, settings.startMinute)} – ${formatMinute(context, settings.endMinute)}';
    return Semantics(
      toggled: on,
      label: 'Quiet hours, $times',
      excludeSemantics: true,
      child: _QuickAction(
        key: const ValueKey('home-quiet-hours'),
        icon: on ? Icons.bedtime : Icons.bedtime_outlined,
        label: on ? 'Quiet on' : 'Quiet hours',
        selected: on,
        onPressed: state.changingRelay
            ? null
            : () {
                unawaited(HapticFeedback.selectionClick());
                perform(() async {
                  await state.saveQuietHours(
                    !on,
                    settings.startMinute,
                    settings.endMinute,
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          // An action would keep it on screen until dismissed.
                          persist: false,
                          duration: const Duration(seconds: 4),
                          content: Text(
                            on
                                ? 'Quiet hours off'
                                : 'Quiet hours on · $times every day',
                          ),
                          action: SnackBarAction(
                            label: 'Change',
                            onPressed: () =>
                                openQuietHours(context, state, perform),
                          ),
                        ),
                      );
                  }
                });
              },
        onLongPress: () => openQuietHours(context, state, perform),
      ),
    );
  }

  void _recover(BuildContext context, RelayRecovery recovery) {
    switch (recovery) {
      case RelayRecovery.bluetooth:
        perform(controller.openBluetoothSettings);
      case RelayRecovery.notifications:
        _setup(context, controller, initialStep: SetupStep.notifications);
      case RelayRecovery.rules:
        openRules?.call();
      case RelayRecovery.setup:
        _setup(context, controller);
      case RelayRecovery.update:
        perform(controller.openReleases);
      case RelayRecovery.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = controller;
    final status = RelayStatus.fromController(state);
    final colors = Theme.of(context).colorScheme;
    final transition = state.relayTransition;
    final transitioning = transition != null;
    final displayedRunning =
        transition == RelayTransition.stopping ||
        (transition == null && state.relayRunning);
    final needsSetup =
        !state.setupCompleted && !displayedRunning && !transitioning;
    final needsFix = status.recovery != RelayRecovery.none;
    final attention = needsFix || status.attention;
    final level = transitioning
        ? StatusLevel.busy
        : needsSetup
        ? StatusLevel.idle
        : status.level;
    final paused = displayedRunning && state.settings.silenceReason == 'paused';
    final title = needsSetup
        ? 'Finish setup'
        : transition == RelayTransition.starting
        ? 'Notifications off'
        : transition == RelayTransition.stopping
        ? (paused
              ? 'Paused'
              : state.settings.silenceReason == 'quiet_hours'
              ? 'Quiet hours'
              : 'Notifications on')
        : switch (status.title) {
            'Ready for notifications' => 'Notifications on',
            'Ready when you are' => 'Notifications off',
            'Taking a break' => 'Paused',
            _ => status.title,
          };
    final enabled =
        state.initialized &&
        !state.changingRelay &&
        (!state.batteryReading ||
            state.relayRunning ||
            state.canQueueRelayStart) &&
        !transitioning &&
        !state.relayStopping &&
        (state.relayRunning || !state.busy || state.canQueueRelayStart);
    final recoveryLabel = switch (status.recovery) {
      RelayRecovery.bluetooth => 'Turn on Bluetooth',
      RelayRecovery.notifications => 'Review notification access',
      RelayRecovery.rules => 'Choose apps',
      RelayRecovery.update => 'Check for updates',
      _ => 'Check setup',
    };
    final detail = needsSetup
        ? 'Pick up where you left off.'
        : state.startWaitMessage != null
        ? state.startWaitMessage!
        : attention && !transitioning
        ? status.detail
        : paused
        ? (state.settings.pauseUntil == -1
              ? 'Until you resume'
              : 'Until ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(state.settings.pauseUntil)).format(context)}')
        : state.relayRunning && state.settings.silenceReason == 'quiet_hours'
        ? 'Until ${formatMinute(context, state.settings.endMinute)}'
        : state.whatBuzzesSummary;
    final style = StatusStyle.of(context, level);
    final warn =
        (level == StatusLevel.warning || level == StatusLevel.problem) &&
        !needsSetup;
    final issues = _issues(context, state);
    return ListView(
      key: const ValueKey('relay-scroll'),
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        // Is it working? One card: state, why or until when, and the Air.
        Container(
          key: const ValueKey('relay-status-card'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              style.background.withValues(alpha: .35),
              colors.surfaceContainerLow,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusEmblem(
                    key: const ValueKey('relay-emblem'),
                    level: level,
                    paused: paused,
                    size: 56,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          key: const ValueKey('relay-status'),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.3,
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          key: const ValueKey('relay-status-detail'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: warn
                                ? style.foreground
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              AirStatusStrip(controller: state),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (needsSetup)
          FilledButton(
            key: const ValueKey('guided-setup'),
            onPressed: enabled
                ? () => _setup(context, state, initialStep: state.setupStep)
                : null,
            child: const Text('Continue setup'),
          )
        else if (needsFix && !state.relayRunning && !transitioning)
          FilledButton(
            key: ValueKey(
              status.recovery == RelayRecovery.notifications
                  ? 'notification-access-settings'
                  : 'relay-recovery',
            ),
            onPressed: enabled
                ? () => _recover(context, status.recovery)
                : null,
            child: Text(recoveryLabel),
          )
        else if (paused && !transitioning)
          FilledButton.icon(
            key: const ValueKey('resume-relay'),
            onPressed: enabled ? () => perform(() => state.setPause(0)) : null,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Resume'),
          )
        else
          RelayToggleButton(
            running: displayedRunning,
            transition: transition,
            onPressed: enabled
                ? () => perform(
                    displayedRunning ? state.stopRelay : state.startRelay,
                  )
                : null,
          ),
        if (state.setupError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              state.setupError!,
              key: const ValueKey('relay-error'),
              style: TextStyle(color: colors.error),
            ),
          ),
        if (needsFix && state.relayRunning)
          Align(
            child: TextButton(
              onPressed: () => _recover(context, status.recovery),
              child: Text(recoveryLabel),
            ),
          ),
        // What can I do right now? Three equal actions.
        if (!needsSetup) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: paused && !transitioning
                    ? _QuickAction(
                        key: const ValueKey('relay-toggle'),
                        icon: Icons.stop,
                        label: 'Stop',
                        onPressed: enabled
                            ? () {
                                unawaited(HapticFeedback.selectionClick());
                                perform(state.stopRelay);
                              }
                            : null,
                      )
                    : _pauseAction(
                        context,
                        state,
                        enabled:
                            displayedRunning &&
                            !transitioning &&
                            !state.changingRelay,
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickAction(
                  key: const ValueKey('home-find-my-air'),
                  icon: Icons.radar,
                  label: 'Find my Air',
                  onPressed: state.initialized
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => FinderPage(controller: state),
                          ),
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: _quietAction(context, state)),
            ],
          ),
        ],
        // Anything wrong? One card at a time, most important first.
        if (issues.isNotEmpty) ...[
          const SizedBox(height: 16),
          _IssueCard(issues: issues),
        ],
        const SizedBox(height: 28),
        // What happened?
        HomeActivity(
          controller: state,
          exportReport: exportReport,
          perform: perform,
        ),
      ],
    );
  }

  Widget _pauseAction(
    BuildContext context,
    DemoController state, {
    required bool enabled,
  }) => PopupMenuButton<int>(
    key: const ValueKey('pause-relay'),
    tooltip: 'Pause notifications',
    enabled: enabled,
    onSelected: (minutes) => perform(() => state.setPause(minutes)),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 15, child: Text('Pause for 15 minutes')),
      PopupMenuItem(value: 60, child: Text('Pause for 1 hour')),
      PopupMenuItem(value: -1, child: Text('Pause until I resume')),
    ],
    child: _QuickAction(icon: Icons.pause, label: 'Pause', enabled: enabled),
  );

  /// Suggestions and problems, most important first. Each keeps its own key.
  List<Widget> _issues(BuildContext context, DemoController state) => [
    if (state.notificationControlsAllowed == false && state.setupCompleted)
      _Issue(
        key: const ValueKey('missing-notification-controls'),
        icon: Icons.notifications_off_outlined,
        title: 'Relay controls are hidden',
        body:
            'Allow Air Relay’s notification to pause or stop it from the shade.',
        action: TextButton(
          onPressed: () =>
              _setup(context, state, initialStep: SetupStep.notifications),
          child: const Text('Allow'),
        ),
      ),
    if (state.suggestUnrestrictedBattery)
      _Issue(
        key: const ValueKey('battery-restricted'),
        icon: Icons.battery_alert_outlined,
        title: 'Let Air Relay run in the background',
        body:
            'This phone can pause apps to save battery, which delays buzzes. Allow Air Relay background use without restrictions.',
        action: TextButton(
          key: const ValueKey('battery-settings'),
          onPressed: () => perform(state.openBatterySettings),
          child: const Text('Open'),
        ),
      ),
    if (state.suggestPhoneAccess)
      _Issue(
        key: const ValueKey('phone-access-suggestion'),
        icon: Icons.phone_in_talk_outlined,
        title: 'Let phone calls ring reliably',
        body:
            'Allow phone access so Air Relay sees calls ringing directly. Only whether a call rings, never the number.',
        action: TextButton(
          key: const ValueKey('allow-phone-access'),
          onPressed: () => perform(state.allowPhoneCalls),
          child: const Text('Allow'),
        ),
      ),
    if (state.showFirmwareNotice)
      _Issue(
        key: const ValueKey('firmware-notice'),
        icon: Icons.system_update_outlined,
        title: 'Your Air has new firmware',
        body:
            'Air Relay hasn’t been tested with firmware ${state.firmware} yet. '
            'It usually keeps working. If alerts stop arriving, check for an update.',
        action: Wrap(
          children: [
            TextButton(
              key: const ValueKey('dismiss-firmware-notice'),
              onPressed: () => perform(state.dismissFirmwareNotice),
              child: const Text('Got it'),
            ),
            TextButton(
              onPressed: () => perform(state.openReleases),
              child: const Text('Check for updates'),
            ),
          ],
        ),
      ),
  ];
}

/// One of Home's three actions: an icon over a short label, all the same size.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.onLongPress,
    this.enabled,
    this.selected = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  /// A switch that is on: tinted like the status card.
  final bool selected;

  /// Overrides [onPressed] for display only, when a parent handles the tap.
  final bool? enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = enabled ?? onPressed != null;
    final color = selected
        ? colors.onPrimaryContainer
        : active
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: .38);
    final iconColor = selected
        ? colors.onPrimaryContainer
        : active
        ? colors.primary
        : color;
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 22,
            child: Icon(icon, size: 22, color: iconColor),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: color),
          ),
        ],
      ),
    );
    // The same surface as the Stop button above: one group of controls.
    final background = selected
        ? colors.primaryContainer
        : active
        ? colors.surfaceContainerHighest
        : colors.onSurface.withValues(alpha: .06);
    // Inside a PopupMenuButton the menu handles the tap.
    if (onPressed == null && enabled != null) {
      return Material(
        color: background,
        borderRadius: BorderRadius.circular(16),
        child: content,
      );
    }
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPress,
        child: content,
      ),
    );
  }
}

class _Issue extends StatelessWidget {
  const _Issue({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.action,
  });
  final IconData icon;
  final String title;
  final String body;
  final Widget action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(body, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
      Align(alignment: Alignment.centerRight, child: action),
    ],
  );
}

/// The first issue, and the others behind "N more".
class _IssueCard extends StatefulWidget {
  const _IssueCard({required this.issues});
  final List<Widget> issues;

  @override
  State<_IssueCard> createState() => _IssueCardState();
}

class _IssueCardState extends State<_IssueCard> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final more = widget.issues.length - 1;
    return Container(
      key: const ValueKey('home-issues'),
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, issue) in widget.issues.indexed)
            if (i == 0 || _all) ...[
              if (i > 0) const Divider(height: 16),
              issue,
            ],
          if (more > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('home-issues-more'),
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? 'Show less' : '$more more'),
              ),
            ),
        ],
      ),
    );
  }
}
