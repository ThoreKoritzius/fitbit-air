import 'dart:async';
import 'package:fitbit_air/fitbit_air.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'demo_controller.dart';
import 'proximity_gauge.dart';

class FinderPage extends StatefulWidget {
  const FinderPage({super.key, required this.controller});
  final DemoController controller;
  @override
  State<FinderPage> createState() => _FinderPageState();
}

class _FinderPageState extends State<FinderPage> with WidgetsBindingObserver {
  StreamSubscription<AirFinderReading>? _subscription;
  AirFinderReading? _reading;
  Timer? _clock;
  String? _error;
  bool _paused = false;
  bool _waitingForBluetooth = false;
  bool _waitingForBond = false;

  /// When the current Find my Air ring started; null while none runs.
  DateTime? _ringStarted;
  int _samples = 0;
  int? _minimum, _maximum;
  final _history = <double>[];
  final _report = <String>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _paused) return;
      if (widget.controller.bluetoothEnabled == false) {
        _waitingForBluetooth = true;
        if (_subscription != null) unawaited(_stop());
      } else if (_waitingForBluetooth ||
          (_waitingForBond && widget.controller.airConnected == true)) {
        _start();
      }
      setState(() {});
    });
  }

  void _start() {
    if (_subscription != null || !mounted || _paused) return;
    if (widget.controller.bluetoothEnabled == false) {
      _waitingForBluetooth = true;
      return;
    }
    _waitingForBluetooth = false;
    _waitingForBond = false;
    _error = null;
    _subscription = FitbitAir.watchProximity().listen(
      (reading) {
        if (!mounted) return;
        setState(() {
          _reading = reading;
          _error = null;
          if (reading.hasSignal) {
            _samples++;
            final rssi = reading.rssi!;
            _minimum = _minimum == null || rssi < _minimum! ? rssi : _minimum;
            _maximum = _maximum == null || rssi > _maximum! ? rssi : _maximum;
            _history.add(reading.smoothedRssi!);
            if (_history.length > 20) _history.removeAt(0);
          } else {
            _history.clear();
          }
          _report.add(
            '${reading.receivedAt.toIso8601String()},${reading.rssi ?? ''},${reading.smoothedRssi?.toStringAsFixed(1) ?? ''}',
          );
          if (_report.length > 300) _report.removeAt(0);
        });
      },
      onError: (Object error) {
        if (mounted) {
          setState(() {
            // During startup Android may not list the bond yet. Wait for a
            // positive connection event instead of repeatedly opening GATT.
            _waitingForBond =
                error is FitbitAirException &&
                error.code == 'AIR_NOT_FOUND' &&
                widget.controller.airConnected != true;
            _error = error is FitbitAirException
                ? DemoController.recoveryHint(error.code)
                : 'Could not check the signal. Try again shortly.';
            _reading = null;
          });
        }
      },
      onDone: () {
        _subscription = null;
      },
    );
  }

  Future<void> _stop() async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    if (mounted && _subscription == null) {
      setState(() {
        _reading = null;
        _history.clear();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _paused = false;
      _start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      unawaited(_stop());
      // Nobody is looking for it with the app in the background.
      unawaited(widget.controller.stopFindRing());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    unawaited(widget.controller.stopFindRing());
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  /// Rings the Air until it is found, stopped, or 30 seconds pass.
  Future<void> _ring() async {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _ringStarted = DateTime.now();
      _error = null;
    });
    var stopped = false;
    try {
      await widget.controller.ringToFind();
    } catch (error) {
      stopped = _ringStarted == null;
      // Stopping before the first pulse is not a failure.
      if (mounted && !stopped) {
        setState(
          () => _error = error is PlatformException
              ? DemoController.recoveryHint(error.code)
              : 'The ring did not reach your Air. Move closer and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _ringStarted = null);
    }
  }

  Future<void> _stopRing() async {
    setState(() => _ringStarted = null);
    await widget.controller.stopFindRing();
  }

  Future<void> _found() async {
    if (_ringStarted != null) await _stopRing();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final reading = _reading;
    final fresh =
        reading != null &&
        reading.hasSignal &&
        DateTime.now().difference(reading.receivedAt) <
            const Duration(seconds: 5);
    final signal = fresh ? reading.smoothedRssi! : null;
    final strength = fresh ? reading.strength! : null;
    final word = signal == null
        ? 'Searching…'
        : signal >= -60
        ? 'Hot'
        : signal >= -80
        ? 'Warm'
        : 'Cold';
    final change = _history.length < 6
        ? null
        : _history.last - _history[_history.length - 6];
    final (trendIcon, trend) = !fresh
        ? (Icons.explore_outlined, 'Looking for your Air')
        : change == null
        ? (Icons.directions_walk, 'Walk slowly')
        : change > 3
        ? (Icons.trending_up, 'Getting closer')
        : change < -3
        ? (Icons.trending_down, 'Getting farther')
        : (Icons.trending_flat, 'About the same');
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Find my Air'),
        actions: [
          IconButton(
            key: const ValueKey('finder-help'),
            tooltip: 'How to find your Air',
            icon: const Icon(Icons.help_outline),
            onPressed: () => _help(context, fresh ? reading : null, signal),
          ),
        ],
      ),
      // Centred in the space above the actions; scrolls only on very small screens.
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight - 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: ProximityGauge(
                      strength: strength,
                      rssi: fresh ? reading.rssi : null,
                      label: word,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    key: const ValueKey('finder-trend'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(trendIcon, size: 20, color: colors.primary),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          trend,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  _waitingForBluetooth
                      ? 'Turn on Bluetooth to find your Air.'
                      : fresh
                      ? 'Move a few steps, then pause. Follow the stronger signal.'
                      : 'Keep your Air nearby. If it’s already connected, let '
                            'Google Health finish syncing and try again.',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
                if (!_waitingForBluetooth && _error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.error),
                  ),
                  Center(
                    child: TextButton(
                      onPressed: () async {
                        await _stop();
                        _start();
                      },
                      child: const Text('Try again'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      // The actions stay in reach while the gauge scrolls on small screens.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _RingButton(
                started: _ringStarted,
                enabled: fresh && !widget.controller.findRinging,
                onRing: _ring,
                onStop: _stopRing,
              ),
              const SizedBox(height: 8),
              Text(
                'Strong vibrations for up to 30 seconds. The Air has no '
                'speaker: listen near hard surfaces.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                key: const ValueKey('finder-found'),
                onPressed: _found,
                icon: const Icon(Icons.check),
                label: const Text('I found it'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// How to search, and the raw numbers behind the gauge.
  Future<void> _help(
    BuildContext context,
    AirFinderReading? reading,
    double? signal,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Follow the signal',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            const Text(
              '1. Walk slowly and keep your phone facing the same way.',
            ),
            const SizedBox(height: 12),
            const Text(
              '2. Pause after each move. If the signal weakens, return to where '
              'it was stronger and try another direction.',
            ),
            const SizedBox(height: 12),
            const Text('3. When it says Hot, ring your Air and listen nearby.'),
            const SizedBox(height: 16),
            const Text(
              'Walls, furniture and your body affect Bluetooth. The gauge shows '
              'signal strength, not a direction or exact distance.',
            ),
            const SizedBox(height: 8),
            ExpansionTile(
              key: const ValueKey('finder-diagnostics'),
              tilePadding: EdgeInsets.zero,
              title: const Text('Signal diagnostics'),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_history.length >= 2) ...[
                  Text(
                    'Last readings',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 4),
                  SignalHistory(values: List.of(_history)),
                  const SizedBox(height: 12),
                ],
                Text(
                  'Samples: $_samples · range: ${_minimum ?? '—'} to '
                  '${_maximum ?? '—'} dBm\n'
                  'Raw: ${reading?.rssi ?? '—'} · smoothed: '
                  '${signal?.toStringAsFixed(1) ?? '—'} dBm\n'
                  'Updates about once a second. Readings expire after 5 seconds.',
                ),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text:
                            'time,rawRssi,smoothedRssi\n${_report.join('\n')}',
                      ),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Signal report copied')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy signal report'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Ring my Air, or while ringing: Stop ringing with the time left.
class _RingButton extends StatelessWidget {
  const _RingButton({
    required this.started,
    required this.enabled,
    required this.onRing,
    required this.onStop,
  });
  final DateTime? started;
  final bool enabled;
  final VoidCallback onRing;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final started = this.started;
    if (started == null) {
      return FilledButton.icon(
        key: const ValueKey('finder-ring'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        onPressed: enabled ? onRing : null,
        icon: const Icon(Icons.vibration),
        label: const Text('Ring my Air'),
      );
    }
    const total = DemoController.findRingLength;
    final left = total - DateTime.now().difference(started);
    final seconds = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonalIcon(
            key: const ValueKey('finder-stop-ring'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed: onStop,
            icon: const Icon(Icons.stop),
            label: Text(
              'Stop ringing · 0:${seconds.toString().padLeft(2, '0')}',
            ),
          ),
          const SizedBox(height: 6),
          // Time left, not a loading spinner.
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              key: const ValueKey('finder-ring-left'),
              value: (seconds / total.inSeconds).clamp(0.0, 1.0),
              minHeight: 4,
            ),
          ),
        ],
      ),
    );
  }
}
