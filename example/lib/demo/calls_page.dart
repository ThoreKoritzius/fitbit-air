import 'package:flutter/material.dart';

import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

/// The Rules row for incoming calls: a switch, and the Calls page behind it.
class CallsRow extends StatelessWidget {
  const CallsRow({super.key, required this.controller, required this.perform});
  final DemoController controller;
  final void Function(Future<void> Function()) perform;

  @override
  Widget build(BuildContext context) {
    final state = controller;
    final settings = state.settings;
    final busy = state.changingRelay;
    return ListTile(
      key: const ValueKey('call-vibration'),
      leading: const Icon(Icons.phone_in_talk_outlined),
      title: const Text('Incoming calls'),
      subtitle: Text(callsSummary(settings)),
      trailing: Switch(
        key: const ValueKey('incoming-calls'),
        value: settings.callAlertsEnabled,
        onChanged: busy
            ? null
            : (enabled) => perform(() => setCallsEnabled(state, enabled)),
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CallsPage(controller: state, perform: perform),
        ),
      ),
    );
  }
}

/// "Rings until you answer · Only 2 callers", or "Off".
String callsSummary(RelaySettings settings) {
  if (!settings.callAlertsEnabled) return 'Off';
  return [callModeLabel(settings), ?callersLabel(settings)].join(' · ');
}

/// Who may ring, when only chosen callers may; null when everyone may.
String? callersLabel(RelaySettings settings) {
  if (!settings.callOnlyCallers) return null;
  return switch (settings.callers.length) {
    0 => 'Nobody chosen yet',
    1 => 'Only ${settings.callers.single.label}',
    final n => 'Only $n callers',
  };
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
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            Text(
              'Feel calls on your wrist: phone calls, and calls in apps you '
              'turned on under Apps, such as WhatsApp.',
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
              footer: settings.callOnlyCallers
                  ? 'Phone calls match the number. Calls in apps such as '
                        'WhatsApp match the contact’s name, so keep it the same '
                        'there. Names and numbers stay on this phone.'
                  : null,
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
                        title: const Text('Only people you choose'),
                        subtitle: const Text(
                          'Everyone else’s calls stay quiet',
                        ),
                      ),
                    ],
                  ),
                ),
                if (settings.callOnlyCallers) ...[
                  if (settings.callers.isEmpty)
                    Padding(
                      key: const ValueKey('callers-empty'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        'Nobody chosen yet, so no calls buzz.',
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
                    subtitle: const Text(
                      'Add a contact again to include another number',
                    ),
                    onTap: () => _add(context),
                  ),
                ],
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
