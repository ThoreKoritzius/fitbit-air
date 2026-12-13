import 'package:flutter/material.dart';

import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

/// The Rules row for incoming calls: a switch, and the Calls page behind it.
/// The Rules row for calls: opens [CallsPage] like the other rows, which is
/// where calls are turned on and off.
class CallsRow extends StatelessWidget {
  const CallsRow({super.key, required this.controller, required this.perform});
  final DemoController controller;
  final void Function(Future<void> Function()) perform;

  @override
  Widget build(BuildContext context) {
    final state = controller;
    return ListTile(
      key: const ValueKey('call-vibration'),
      leading: const Icon(Icons.phone_in_talk_outlined),
      title: const Text('Incoming calls'),
      subtitle: RowSummary(callsSummary(state.settings)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CallsPage(controller: state, perform: perform),
        ),
      ),
    );
  }
}

/// Who may ring: "Everyone", "Only Mum", "Only 2 people", or "Off"
/// (with " · Phone only" when app calls are turned off).
/// How a call buzzes is on the Incoming calls page.
String callsSummary(RelaySettings settings) {
  if (!settings.callAlertsEnabled) return 'Off';
  final who = !settings.callOnlyCallers
      ? 'Everyone'
      : switch (settings.callers.length) {
          0 => 'Nobody chosen yet',
          1 => 'Only ${settings.callers.single.label}',
          final n => 'Only $n people',
        };
  return settings.callAppCalls ? who : '$who · Phone only';
}

/// How an incoming call buzzes: a ring by default, or one of the vibrations once.
String callModeLabel(RelaySettings settings) => settings.callRing
    ? 'Rings until you answer'
    : '${settings.callPreset.label} · Once per call';

/// Turning calls on also asks for the Phone permission, so phone calls come
/// straight from Android. Declining keeps calls working from notifications.
Future<void> setCallsEnabled(DemoController state, bool enabled) async {
  await state.setCallAlertsEnabled(enabled);
  if (enabled && !state.phoneCallAccess) {
    await state.allowPhoneCalls(openSettings: false);
  }
}

/// "Mum", "Mum and Alex", "Mum and 2 more", or a nudge to add someone.
String _peopleSummary(RelaySettings settings) {
  final names = [for (final caller in settings.callers) caller.label];
  return switch (names.length) {
    0 => 'Add the people below',
    1 => names.single,
    2 => '${names[0]} and ${names[1]}',
    _ => '${names[0]} and ${names.length - 1} more',
  };
}

/// "2 numbers · ends in 678": enough to tell two people of the same name apart.
String _callerDetails(PickedCaller caller) => [
  switch (caller.numberCount) {
    0 => 'Matched by name',
    1 => '1 number',
    final n => '$n numbers',
  },
  if (caller.hint != null) 'ends in ${caller.hint}',
].join(' · ');

/// Incoming calls: whether they buzz, how, and who may ring.
class CallsPage extends StatelessWidget {
  const CallsPage({super.key, required this.controller, required this.perform});
  final DemoController controller;
  final void Function(Future<void> Function()) perform;

  Future<void> _add(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final label = await controller.pickCaller();
      if (label != null) {
        messenger.showSnackBar(SnackBar(content: Text('Added $label')));
      }
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            controller.setupError ?? 'Could not add that contact. Try again.',
          ),
        ),
      );
    }
  }

  Future<void> _remove(BuildContext context, PickedCaller caller) async {
    final only = controller.settings.callers.length == 1;
    final remove =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Remove ${caller.label}?'),
            content: Text(
              only
                  ? 'Nobody else is chosen, so no calls will buzz until you add someone or choose Everyone.'
                  : 'Their calls will no longer buzz your Air.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm-remove-caller'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove'),
              ),
            ],
          ),
        ) ??
        false;
    if (remove && context.mounted) {
      await attemptSave(
        context,
        () => controller.removeCaller(caller.id),
        failure: controller.setupError,
      );
    }
  }

  Future<void> _setUrgentCallers(BuildContext context, bool enabled) async {
    final saved = await attemptSave(
      context,
      () => controller.setUrgentCalls(callers: enabled),
      failure: controller.setupError,
    );
    // Nobody to let through yet: go straight to picking someone.
    if (saved &&
        enabled &&
        controller.settings.callers.isEmpty &&
        context.mounted) {
      await _add(context);
    }
  }

  Future<void> _setOnly(BuildContext context, bool only) async {
    final saved = await attemptSave(
      context,
      () => controller.setOnlyCallers(only),
      failure: controller.setupError,
    );
    // Nobody to ring yet: go straight to picking someone.
    if (saved &&
        only &&
        controller.settings.callers.isEmpty &&
        context.mounted) {
      await _add(context);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final state = controller;
      final settings = state.settings;
      final busy = state.changingRelay;
      final on = settings.callAlertsEnabled;
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      );
      return Scaffold(
        appBar: AppBar(title: const Text('Incoming calls')),
        body: ListView(
          key: const ValueKey('calls-scroll'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(
              'Feel phone calls and app calls (such as WhatsApp or Signal) on '
              'your wrist, even if those apps are muted for messages.',
              style: muted,
            ),
            const SizedBox(height: 24),
            SettingsSection(
              title: 'Calls',
              children: [
                SwitchListTile(
                  key: const ValueKey('calls-enabled'),
                  title: const Text('Buzz for incoming calls'),
                  value: on,
                  onChanged: busy
                      ? null
                      : (enabled) =>
                            perform(() => setCallsEnabled(state, enabled)),
                ),
                SwitchListTile(
                  key: const ValueKey('calls-app-calls'),
                  secondary: const Icon(Icons.chat_outlined),
                  title: const Text('Include app calls'),
                  subtitle: const Text(
                    'WhatsApp, Signal, Telegram and other calling apps, even '
                    'when their messages are muted',
                  ),
                  value: settings.callAppCalls,
                  onChanged: on && !busy
                      ? (enabled) => attemptSave(
                          context,
                          () => controller.setAppCallsEnabled(enabled),
                          failure: controller.setupError,
                        )
                      : null,
                ),
                ListTile(
                  key: const ValueKey('call-mode'),
                  enabled: on && !busy,
                  leading: const Icon(Icons.vibration),
                  title: const Text('Vibration'),
                  subtitle: Text(callModeLabel(settings)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => editCallMode(context, state),
                ),
              ],
            ),
            SettingsSection(
              title: 'Who can ring',
              children: [
                RadioGroup<bool>(
                  groupValue: settings.callOnlyCallers,
                  onChanged: (value) {
                    if (on && !busy && value != null) _setOnly(context, value);
                  },
                  child: Column(
                    children: [
                      RadioListTile<bool>(
                        key: const ValueKey('callers-everyone'),
                        value: false,
                        enabled: on && !busy,
                        title: const Text('Everyone'),
                      ),
                      RadioListTile<bool>(
                        key: const ValueKey('callers-only'),
                        value: true,
                        enabled: on && !busy,
                        title: const Text('Only your people'),
                        subtitle: const Text(
                          'Everyone else’s calls stay quiet',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SettingsSection(
              title: 'During quiet hours',
              footer:
                  'Also while paused. Other calls stay quiet until quiet '
                  'hours or the pause end.',
              children: [
                SwitchListTile(
                  key: const ValueKey('quiet-callers'),
                  secondary: const Icon(Icons.star_outline),
                  title: const Text('Your people still ring'),
                  subtitle: RowSummary(_peopleSummary(settings)),
                  value: settings.callUrgentCallers,
                  onChanged: on && !busy
                      ? (enabled) => _setUrgentCallers(context, enabled)
                      : null,
                ),
                SwitchListTile(
                  key: const ValueKey('quiet-repeat'),
                  secondary: const Icon(Icons.phone_callback_outlined),
                  title: const Text('Repeat callers'),
                  subtitle: const Text(
                    'Anyone who calls again within 15 minutes',
                  ),
                  value: settings.callRepeatCallers,
                  onChanged: on && !busy
                      ? (enabled) => attemptSave(
                          context,
                          () => controller.setUrgentCalls(repeat: enabled),
                          failure: controller.setupError,
                        )
                      : null,
                ),
              ],
            ),
            if (settings.callOnlyCallers || settings.callUrgentCallers)
              SettingsSection(
                title: 'Your people',
                footer:
                    'Phone calls match the number. Calls in apps such as '
                    'WhatsApp match the contact’s name, so keep it the same '
                    'there. Names and numbers stay on this phone.',
                children: [
                  if (settings.callers.isEmpty)
                    Padding(
                      key: const ValueKey('callers-empty'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        settings.callOnlyCallers
                            ? 'Nobody chosen yet, so no calls buzz.'
                            : 'Nobody chosen yet.',
                        style: muted,
                      ),
                    ),
                  for (final caller in settings.callers)
                    ListTile(
                      key: ValueKey('caller-${caller.id}'),
                      leading: _CallerAvatar(caller.label),
                      title: Text(caller.label),
                      subtitle: Text(_callerDetails(caller)),
                      trailing: IconButton(
                        key: ValueKey('remove-caller-${caller.id}'),
                        tooltip: 'Remove ${caller.label}',
                        icon: const Icon(Icons.close),
                        onPressed: busy ? null : () => _remove(context, caller),
                      ),
                    ),
                  ListTile(
                    key: const ValueKey('add-caller'),
                    enabled: on && !busy,
                    leading: const Icon(Icons.person_add_alt_outlined),
                    title: const Text('Add from contacts'),
                    subtitle: const Text('Pick someone again to add a number'),
                    onTap: () => _add(context),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}

class _CallerAvatar extends StatelessWidget {
  const _CallerAvatar(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initial = label.trim().characters.firstOrNull?.toUpperCase();
    final letter =
        initial != null && RegExp(r'\p{L}', unicode: true).hasMatch(initial);
    return CircleAvatar(
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      child: letter ? Text(initial) : const Icon(Icons.person_outline),
    );
  }
}

/// How an incoming call buzzes: ring until answered, or one vibration once.
Future<void> editCallMode(BuildContext context, DemoController state) async {
  final settings = state.settings;
  // null stands for ringing.
  final current = settings.callRing ? null : settings.callPreset;
  final chosen = await showModalBottomSheet<({VibrationPreset? preset})>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Call vibration',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            RadioGroup<VibrationPreset?>(
              groupValue: current,
              onChanged: (value) => Navigator.pop(context, (preset: value)),
              child: Column(
                children: [
                  const RadioListTile<VibrationPreset?>(
                    key: ValueKey('call-mode-ring'),
                    value: null,
                    title: Text('Ring until you answer'),
                    subtitle: Text(
                      'About one pulse a second while the call rings',
                    ),
                  ),
                  for (final preset in VibrationPreset.values.where(
                    (p) => p != VibrationPreset.mute,
                  ))
                    RadioListTile<VibrationPreset?>(
                      key: ValueKey('call-mode-${preset.id}'),
                      value: preset,
                      title: Text(preset.label),
                      subtitle: const Text('Once per call'),
                    ),
                ],
              ),
            ),
            if (!state.phoneCallAccess) ...[
              const Divider(),
              ListTile(
                key: const ValueKey('allow-phone-calls'),
                leading: const Icon(Icons.dialer_sip_outlined),
                title: const Text('Allow phone access'),
                subtitle: const Text(
                  'Phone calls ring more reliably on some phones. Only '
                  'whether a call rings, never the number.',
                ),
                onTap: () {
                  Navigator.pop(context);
                  state.allowPhoneCalls();
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
  if (chosen == null || chosen.preset == current || !context.mounted) return;
  final preset = chosen.preset;
  await attemptSave(
    context,
    () => preset == null
        ? state.saveCallPreset(settings.callPreset, ring: true)
        : state.saveCallPreset(preset),
  );
}
