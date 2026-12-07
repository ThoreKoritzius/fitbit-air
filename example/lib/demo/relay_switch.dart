import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';

/// Home's on/off switch for the relay. It holds its position until the change
/// is confirmed, and shows progress only for operations slower than 120 ms, so
/// fast ones never flash.
class RelaySwitch extends StatefulWidget {
  const RelaySwitch({
    super.key,
    required this.running,
    required this.transition,
    required this.onPressed,
  });
  final bool running;
  final RelayTransition? transition;
  final VoidCallback? onPressed;

  @override
  State<RelaySwitch> createState() => _RelaySwitchState();
}

class _RelaySwitchState extends State<RelaySwitch> {
  Timer? _progressTimer;
  bool _showProgress = false;

  @override
  void initState() {
    super.initState();
    _scheduleProgress();
  }

  @override
  void didUpdateWidget(covariant RelaySwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transition != widget.transition) _scheduleProgress();
  }

  void _scheduleProgress() {
    _progressTimer?.cancel();
    _showProgress = false;
    if (widget.transition != null) {
      _progressTimer = Timer(const Duration(milliseconds: 120), () {
        if (mounted) setState(() => _showProgress = true);
      });
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.transition == null && widget.onPressed != null;
    final progressLabel = switch (widget.transition) {
      RelayTransition.starting => 'Starting…',
      RelayTransition.stopping => 'Stopping…',
      null => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: widget.running ? 'Stop notifications' : 'Start notifications',
          liveRegion: true,
          child: Switch(
            key: const ValueKey('relay-toggle'),
            value: widget.running,
            onChanged: enabled
                ? (_) {
                    unawaited(HapticFeedback.selectionClick());
                    widget.onPressed!();
                  }
                : null,
          ),
        ),
        // Fixed size, so progress never moves the card.
        SizedBox(
          width: 76,
          height: 18,
          child: _showProgress && progressLabel != null
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 10,
                        child: reducedMotion
                            ? Icon(
                                Icons.hourglass_top,
                                key: const ValueKey('relay-toggle-progress'),
                                size: 10,
                                color: colors.onSurfaceVariant,
                              )
                            : CircularProgressIndicator(
                                key: const ValueKey('relay-toggle-progress'),
                                strokeWidth: 1.5,
                                color: colors.onSurfaceVariant,
                              ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        progressLabel,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
