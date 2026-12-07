import 'package:flutter/material.dart';

import 'demo_controller.dart';

/// Try it: one buzz in the default vibration, to check the Air answers. It
/// goes through the same secure session as every alert, so it can take a few
/// seconds, or longer while Google Health syncs.
class TestVibrationButton extends StatelessWidget {
  const TestVibrationButton({
    super.key,
    required this.controller,
    required this.feedback,
    required this.onPressed,
  });
  final DemoController controller;

  /// null (idle), 'sending' or 'sent'.
  final String? feedback;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final state = controller;
    final sending = feedback == 'sending';
    final sent = feedback == 'sent';
    final enabled =
        feedback == null &&
        state.bluetoothPermission &&
        state.bluetoothEnabled == true &&
        state.paired != false &&
        !state.busy &&
        !state.previewing &&
        !state.changingRelay &&
        !state.batteryReading &&
        state.relayTransition == null &&
        !state.relayStopping &&
        (!state.relayRunning || state.settings.silenceReason == null) &&
        (!state.relayRunning || state.relayReady);
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Test vibration',
      liveRegion: true,
      child: FilledButton.tonalIcon(
        key: const ValueKey('test-vibration'),
        onPressed: enabled ? onPressed : null,
        // Keep progress and confirmation readable, not greyed out.
        style: sending || sent
            ? FilledButton.styleFrom(
                disabledForegroundColor: colors.onSecondaryContainer,
                disabledBackgroundColor: colors.secondaryContainer,
              )
            : null,
        icon: sending
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.onSecondaryContainer,
                ),
              )
            : Icon(sent ? Icons.check : Icons.vibration, size: 18),
        label: Text(
          sending
              ? 'Sending…'
              : sent
              ? 'Sent'
              : 'Try it',
        ),
      ),
    );
  }
}
