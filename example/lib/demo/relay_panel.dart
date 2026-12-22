import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';
import 'quiet_hours_page.dart';
import 'relay_status.dart';
import 'relay_switch.dart';
import 'air_status_strip.dart';
import 'finder_page.dart';
import 'home_activity.dart';
import 'modes.dart';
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
  Widget _quietTile(BuildContext context, DemoController state) {
    final settings = state.settings;
    final on = settings.quietEnabled;
    final times =
        '${formatMinute(context, settings.startMinute)} – ${formatMinute(context, settings.endMinute)}';
    return Semantics(
      toggled: on,
      label: 'Quiet hours, $times',
      excludeSemantics: true,
      child: _ActionTile(
        key: const ValueKey('home-quiet-hours'),
        icon: on ? Icons.bedtime : Icons.bedtime_outlined,
        label: 'Quiet hours',
        detail: '${on ? 'On' : 'Off'} · $times',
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
    // Setup progress from what is really in place, not only the saved step.
    final setupDone = [
      state.setupStep > SetupStep.air ||
          (state.paired == true && state.bluetoothPermission),
      state.setupStep > SetupStep.notifications ||
          (state.access && state.listenerConnected),
      state.setupStep > SetupStep.apps,
    ];
    final started =
        state.setupStep > SetupStep.welcome || setupDone.any((d) => d);
    final title = needsSetup
        ? (started ? 'Finish setup' : 'Set up Air Relay')
        : transition == RelayTransition.starting
        ? 'Relay off'
        : transition == RelayTransition.stopping
        ? (paused
              ? 'Paused'
              : state.settings.silenceReason == 'quiet_hours'
              ? 'Quiet hours'
              : 'Relay on')
        : switch (status.title) {
            'Ready for notifications' => 'Relay on',
            'Ready when you are' => 'Relay off',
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
        ? (started
              ? '${setupDone.where((d) => !d).length} of 3 steps left'
              : 'Three steps, about a minute.')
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
    final warn =
        (level == StatusLevel.warning || level == StatusLevel.problem) &&
        !needsSetup;
    final issues = _issues(context, state);
    // The switch belongs to a relay that can run; setup and fixes get a button.
    final primaryButton = needsSetup
        ? FilledButton(
            key: const ValueKey('guided-setup'),
            onPressed: enabled
                ? () => _setup(context, state, initialStep: state.setupStep)
                : null,
            child: Text(started ? 'Continue setup' : 'Get started'),
          )
        : needsFix && !state.relayRunning && !transitioning
        ? FilledButton(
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
        : null;
    return ListView(
      key: const ValueKey('relay-scroll'),
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        // Is it working? The Air in its halo, what it does, and the switch.
        _StatusHero(
          level: level,
          paused: paused,
          title: title,
          detail: detail,
          warn: warn,
          connected: state.airConnected,
          trailing: primaryButton == null
              ? RelaySwitch(
                  running: displayedRunning,
                  transition: transition,
                  onPressed: enabled
                      ? () => perform(
                          displayedRunning ? state.stopRelay : state.startRelay,
                        )
                      : null,
                )
              : null,
        ),
        if (needsSetup) ...[
          const SizedBox(height: 12),
          _SetupChecklist(
            done: setupDone,
            onTap: enabled
                ? (step) => _setup(context, state, initialStep: step)
                : null,
          ),
        ],
        if (primaryButton != null) ...[
          const SizedBox(height: 12),
          primaryButton,
        ],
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
        // Anything wrong? One card at a time, most important first.
        if (issues.isNotEmpty) ...[
          const SizedBox(height: 10),
          _IssueCard(issues: issues),
        ],
        if (!needsSetup && hasModes(state.settings)) ...[
          const SizedBox(height: 10),
          _RowButton(
            key: const ValueKey('home-mode'),
            icon: modeIcon(state.settings.activeMode?.icon ?? 'home'),
            label: state.settings.activeMode?.name ?? 'Mode',
            hint: 'Switch mode',
            onPressed: () =>
                showModeSheet(context, state, perform, openRules: openRules),
          ),
        ],
        if (!needsSetup) ...[
          const SizedBox(height: 10),
          // At a glance: the Air's battery and today's buzzes.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _BatteryTile(controller: state)),
                const SizedBox(width: 10),
                Expanded(
                  child: _TodayTile(
                    controller: state,
                    onTap: () => openActivityPage(
                      context,
                      controller: state,
                      exportReport: exportReport,
                      perform: perform,
                      filter: ActivityKind.buzzed,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // What can I do right now?
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _quietTile(context, state)),
                const SizedBox(width: 10),
                Expanded(
                  child: _ActionTile(
                    key: const ValueKey('home-find-my-air'),
                    icon: Icons.radar,
                    label: 'Find my Air',
                    detail: 'Ring it or follow the signal',
                    onPressed: state.initialized
                        ? () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => FinderPage(controller: state),
                            ),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
          if (paused && !transitioning) ...[
            const SizedBox(height: 10),
            _RowButton(
              key: const ValueKey('resume-relay'),
              icon: Icons.play_arrow,
              label: 'Resume',
              hint: detail,
              filled: true,
              onPressed: enabled
                  ? () => perform(() => state.setPause(0))
                  : null,
            ),
          ],
        ],
        // What happened? Nothing yet before setup, so no empty list.
        if (!needsSetup || state.history.isNotEmpty) ...[
          const SizedBox(height: 24),
          HomeActivity(
            controller: state,
            exportReport: exportReport,
            perform: perform,
          ),
        ],
      ],
    );
  }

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
        title: 'Check compatibility',
        body:
            'Firmware ${state.firmware} hasn’t been verified yet. '
            'Try a vibration on Device to check the connection.',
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

/// Home's hero: the Air in its halo, the state in words, and the switch.
class _StatusHero extends StatelessWidget {
  const _StatusHero({
    required this.level,
    required this.paused,
    required this.title,
    required this.detail,
    required this.warn,
    required this.connected,
    this.trailing,
  });
  final StatusLevel level;
  final bool paused;
  final String title;
  final String detail;
  final bool warn;
  final bool? connected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = StatusStyle.of(context, level);
    final connectionColor = connected == true
        ? colors.primary
        : StatusStyle.warningForeground(theme.brightness);
    return Container(
      key: const ValueKey('relay-status-card'),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          style.background.withValues(alpha: .4),
          colors.surfaceContainerLow,
        ),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: style.foreground.withValues(alpha: .22)),
      ),
      child: Row(
        children: [
          _Halo(level: level, paused: paused),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: const ValueKey('relay-status'),
                  style: theme.textTheme.titleLarge?.copyWith(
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
                    color: warn ? style.foreground : colors.onSurfaceVariant,
                  ),
                ),
                if (connected != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    key: const ValueKey('air-connection'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: connectionColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        connected! ? 'Connected' : 'Not connected',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: connectionColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 4), trailing!],
        ],
      ),
    );
  }
}

/// The status emblem inside two faint rings.
class _Halo extends StatelessWidget {
  const _Halo({required this.level, required this.paused});
  final StatusLevel level;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final ring = StatusStyle.of(context, level).foreground;
    BoxDecoration circle(double alpha) => BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: ring.withValues(alpha: alpha)),
    );
    return SizedBox.square(
      dimension: 88,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(child: DecoratedBox(decoration: circle(.12))),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: DecoratedBox(decoration: circle(.24)),
            ),
          ),
          StatusEmblem(
            key: const ValueKey('relay-emblem'),
            level: level,
            paused: paused,
            size: 56,
          ),
        ],
      ),
    );
  }
}

/// A rounded Home tile; tappable when [onTap] or [onLongPress] is set.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.child,
    this.color,
    this.onTap,
    this.onLongPress,
  });
  final Widget child;
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Material(
    color: color ?? Theme.of(context).colorScheme.surfaceContainerHigh,
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 104),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );
}

/// The Air's last battery reading, with a bar; opens the battery details.
class _BatteryTile extends StatelessWidget {
  const _BatteryTile({required this.controller});
  final DemoController controller;

  @override
  Widget build(BuildContext context) {
    final state = controller;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final battery = state.battery;
    final low = battery != null && battery.percent <= 20;
    final accent = low ? colors.error : colors.primary;
    void showDetails() => AirStatusStrip.showDetails(context, state);

    if (state.batteryUnavailable) {
      // The firmware keeps the level from Air Relay; the sheet links to
      // Google Health, which still shows it.
      return Semantics(
        button: true,
        onTap: showDetails,
        label: 'Air battery, not shared with Air Relay. View battery details.',
        excludeSemantics: true,
        child: _Tile(
          key: const ValueKey('home-battery'),
          onTap: showDetails,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Air battery',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Not shared',
                key: const ValueKey('home-battery-not-shared'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Tap for Google Health',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final caption = state.batteryReading
        ? 'Checking…'
        : state.batteryStale
        ? AirStatusStrip.readingAge(state.batteryReadAt)
        : battery?.onCharger == true
        ? 'On charger'
        : state.batteryError != null && battery == null
        ? 'Tap to retry'
        : null;
    return Semantics(
      button: true,
      onTap: showDetails,
      label: battery == null
          ? 'Air battery, no reading'
          : 'Air battery ${battery.percent}%',
      excludeSemantics: true,
      child: _Tile(
        key: const ValueKey('home-battery'),
        onTap: showDetails,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Air battery',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              battery == null ? '–' : '${battery.percent}%',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: low ? colors.error : null,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: battery == null ? 0 : battery.percent / 100,
                minHeight: 6,
                color: accent,
                backgroundColor: colors.surfaceContainerHighest,
              ),
            ),
            if (caption != null) ...[
              const SizedBox(height: 6),
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Today's buzzes, with one bar per hour over the last twelve.
class _TodayTile extends StatelessWidget {
  const _TodayTile({required this.controller, required this.onTap});
  final DemoController controller;
  final VoidCallback onTap;

  static const _hours = 12;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final now = DateTime.now();
    final buzzes = [
      for (final item in ActivityItem.fromHistory(controller))
        if (item.kind == ActivityKind.buzzed &&
            item.stage == 'verified' &&
            item.at != null)
          item.at!,
    ];
    final today = buzzes
        .where(
          (at) =>
              at.year == now.year && at.month == now.month && at.day == now.day,
        )
        .length;
    final perHour = List.filled(_hours, 0);
    for (final at in buzzes) {
      final ago = now.difference(at).inHours;
      if (ago >= 0 && ago < _hours) perHour[_hours - 1 - ago]++;
    }
    final peak = perHour.fold(1, (a, b) => a > b ? a : b);
    return Semantics(
      button: true,
      label: '$today buzzes today',
      excludeSemantics: true,
      child: _Tile(
        key: const ValueKey('home-today'),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    'Today',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  '$today',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              today == 1 ? 'buzz' : 'buzzes',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 30,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (i, count) in perHour.indexed) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(
                      child: FractionallySizedBox(
                        heightFactor: count == 0 ? .12 : .2 + .8 * count / peak,
                        alignment: Alignment.bottomCenter,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: i == _hours - 1 && count > 0
                                ? colors.primary
                                : count > 0
                                ? colors.primary.withValues(alpha: .45)
                                : colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An icon over a label and a short detail; tinted when [selected].
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.detail,
    this.onPressed,
    this.onLongPress,
    this.selected = false,
  });
  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = onPressed != null;
    final foreground = selected
        ? colors.onPrimaryContainer
        : active
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: .38);
    return _Tile(
      color: selected ? colors.primaryContainer : null,
      onTap: onPressed,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(
            icon,
            size: 22,
            color: selected || !active ? foreground : colors.primary,
          ),
          const SizedBox(height: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected
                      ? foreground.withValues(alpha: .85)
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Resume, full width, while notifications are paused.
class _RowButton extends StatelessWidget {
  const _RowButton({
    super.key,
    required this.icon,
    required this.label,
    required this.hint,
    this.onPressed,
    this.filled = false,
  });
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = onPressed != null;
    final foreground = !active
        ? colors.onSurface.withValues(alpha: .38)
        : filled
        ? colors.onPrimary
        : colors.onSurface;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: foreground),
            const SizedBox(width: 12),
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(color: foreground),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                hint,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: filled && active
                      ? foreground.withValues(alpha: .85)
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: filled ? BorderSide.none : BorderSide(color: colors.outlineVariant),
    );
    final color = filled && active ? colors.primary : Colors.transparent;
    return Material(
      color: color,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onPressed, child: content),
    );
  }
}

/// What setup still needs, in order; each open step jumps straight there.
class _SetupChecklist extends StatelessWidget {
  const _SetupChecklist({required this.done, required this.onTap});
  final List<bool> done;
  final void Function(int step)? onTap;

  static const _steps = [
    (
      SetupStep.air,
      Icons.watch_outlined,
      'Connect your Air',
      'Checks it is paired in Google Health',
    ),
    (
      SetupStep.notifications,
      Icons.notifications_outlined,
      'Allow notifications',
      'So alerts can become a buzz',
    ),
    (
      SetupStep.apps,
      Icons.apps,
      'Pick your apps',
      'Only these can buzz your wrist',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final next = done.indexWhere((d) => !d);
    return Material(
      key: const ValueKey('setup-checklist'),
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, (step, icon, title, detail)) in _steps.indexed)
            ListTile(
              key: ValueKey('setup-checklist-$step'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: CircleAvatar(
                radius: 18,
                backgroundColor: done[i]
                    ? colors.primaryContainer
                    : i == next
                    ? colors.primary
                    : colors.surfaceContainerHighest,
                foregroundColor: done[i]
                    ? colors.onPrimaryContainer
                    : i == next
                    ? colors.onPrimary
                    : colors.onSurfaceVariant,
                child: Icon(done[i] ? Icons.check : icon, size: 18),
              ),
              title: Text(
                title,
                style: TextStyle(
                  fontWeight: i == next ? FontWeight.w600 : null,
                  color: done[i] ? colors.onSurfaceVariant : null,
                ),
              ),
              subtitle: done[i] ? const Text('Done') : Text(detail),
              trailing: done[i] ? null : const Icon(Icons.chevron_right),
              onTap: done[i] || onTap == null ? null : () => onTap!(step),
            ),
        ],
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
