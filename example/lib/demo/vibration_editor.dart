import 'dart:async';

import 'package:flutter/material.dart';
import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

Future<void> editVibration(
  BuildContext context,
  DemoController controller, {
  required String title,
  required VibrationPreset? initial,
  required Future<void> Function(VibrationPreset?) onSave,
  Widget? additionalSettings,
  bool allowDefault = true,
  bool allowMute = false,
  VibrationPreset? inheritedPreset,
  String inheritLabel = 'Use default vibration',
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => _VibrationEditor(
    controller: controller,
    title: title,
    initial: initial,
    onSave: onSave,
    additionalSettings: additionalSettings,
    allowDefault: allowDefault,
    allowMute: allowMute,
    inheritedPreset: inheritedPreset,
    inheritLabel: inheritLabel,
  ),
);

class _VibrationEditor extends StatefulWidget {
  const _VibrationEditor({
    required this.controller,
    required this.title,
    required this.initial,
    required this.onSave,
    required this.additionalSettings,
    required this.allowDefault,
    required this.allowMute,
    required this.inheritedPreset,
    required this.inheritLabel,
  });
  final Widget? additionalSettings;
  final DemoController controller;
  final String title;
  final VibrationPreset? initial;
  final Future<void> Function(VibrationPreset?) onSave;
  final bool allowDefault, allowMute;
  final VibrationPreset? inheritedPreset;
  final String inheritLabel;
  @override
  State<_VibrationEditor> createState() => _VibrationEditorState();
}

class _VibrationEditorState extends State<_VibrationEditor> {
  late VibrationPreset? selected = widget.initial;
  bool working = false;
  String? error;
  String? feedback;
  Timer? _sentTimer;
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sentTimer?.cancel();
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  Future<void> run(Future<void> Function() action, {bool save = false}) async {
    setState(() {
      working = true;
      error = null;
      feedback = null;
    });
    try {
      await action();
      if (!mounted) return;
      if (save) {
        Navigator.pop(context);
        return;
      }
      setState(() => feedback = 'sent');
      // Back to "Try it" after a moment, ready for the next try.
      _sentTimer?.cancel();
      _sentTimer = Timer(const Duration(seconds: 2), () {
        if (mounted && feedback == 'sent') setState(() => feedback = null);
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Could not complete this action. Check your Air and relay status, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inherited =
        widget.inheritedPreset ?? widget.controller.settings.defaultPreset;
    final effective = selected ?? inherited;
    final sent = feedback == 'sent';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final controller = widget.controller;
    final quiet =
        controller.relayRunning && controller.settings.silenceReason != null;
    final canTry =
        !working &&
        !controller.busy &&
        !controller.previewing &&
        !controller.changingRelay &&
        !quiet &&
        effective != VibrationPreset.mute;
    final presets = VibrationPreset.values.where(
      (p) => widget.allowMute || p != VibrationPreset.mute,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .9,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.title, style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: working ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Pick how it feels. Trying it doesn’t save.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                SettingsSection(
                  title: 'Vibration',
                  children: [
                    RadioGroup<VibrationPreset?>(
                      groupValue: selected,
                      onChanged: (value) {
                        if (!working) {
                          setState(() {
                            selected = value;
                            feedback = null;
                          });
                        }
                      },
                      child: Column(
                        children: [
                          if (widget.allowDefault)
                            RadioListTile<VibrationPreset?>(
                              key: const ValueKey('preset-default'),
                              value: null,
                              title: Text(widget.inheritLabel),
                              subtitle: RowSummary(inherited.label),
                            ),
                          for (final preset in presets)
                            RadioListTile<VibrationPreset?>(
                              key: ValueKey('preset-${preset.id}'),
                              value: preset,
                              title: Text(preset.label),
                              subtitle: RowSummary(preset.description),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (widget.additionalSettings case final settings?)
                  SettingsSection(
                    title: 'Repeat',
                    children: [
                      AbsorbPointer(absorbing: working, child: settings),
                    ],
                  ),
              ],
            ),
          ),
          // Try and Save stay in reach however long the list is.
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                12 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (quiet || error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error ??
                              'Resume notifications or leave quiet hours to try a vibration.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: error != null
                                ? colors.error
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('preview-rule'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: canTry
                              ? () => run(
                                  () => controller.previewPreset(effective),
                                )
                              : null,
                          icon: working
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(sent ? Icons.check : Icons.vibration),
                          // The result shows on the button itself.
                          label: Text(
                            working
                                ? 'Trying…'
                                : sent
                                ? 'Sent'
                                : 'Try it',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('save-rule'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: working
                              ? null
                              : () => run(
                                  () => widget.onSave(selected),
                                  save: true,
                                ),
                          child: const Text('Save'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
