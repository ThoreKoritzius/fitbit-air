import 'package:fitbit_air/fitbit_air.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_chrome.dart';
import 'app_theme.dart';
import 'relay_status.dart' show StatusLevel;
import 'status_style.dart';

class IosRelayPage extends StatefulWidget {
  const IosRelayPage({super.key});

  @override
  State<IosRelayPage> createState() => _IosRelayPageState();
}

class _IosRelayPageState extends State<IosRelayPage> {
  static const _platform = MethodChannel('fitbit_air');
  int _tab = 0;
  bool _sending = false;
  int _pulses = 1;
  bool _ringing = false;
  bool _stopping = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void dispose() {
    _lifecycle.dispose();
    if (_ringing) FitbitAir.stopRing().catchError((Object _) {});
    super.dispose();
  }

  Future<void> _stopRing() async {
    if (!_ringing || _stopping) return;
    setState(() => _stopping = true);
    try {
      await FitbitAir.stopRing();
    } on FitbitAirException catch (error) {
      if (mounted && _ringing) {
        setState(() {
          _stopping = false;
          _result = error.message;
        });
      }
    }
  }

  Future<void> _ring() async {
    setState(() {
      _sending = _ringing = true;
      _verified = false;
      _result = null;
    });
    String feedback;
    bool verified = false;
    try {
      final result = await FitbitAir.ring(maximum: const Duration(seconds: 15));
      verified = result.restored && result.pulses > 0;
      feedback = !result.restored
          ? 'Check your Air’s vibration strength in Device.'
          : '${result.pulses} pulses confirmed.';
    } on FitbitAirException catch (error) {
      feedback = error.code == 'CANCELLED'
          ? 'Ringing stopped.'
          : '${error.message} (${error.code})';
    } on MissingPluginException {
      feedback = 'The Fitbit connection is unavailable in this build.';
    }
    if (mounted) {
      setState(() {
        _sending = _ringing = _stopping = false;
        _verified = verified;
        _result = feedback;
      });
    }
  }

  bool _checking = false;
  String? _deviceError;
  int? _signal;
  AirDeviceInfo? _info;
  HapticIntensity? _strength;

  Future<void> _check(Future<void> Function() action) async {
    if (_checking || _sending) return;
    setState(() {
      _checking = true;
      _deviceError = null;
    });
    try {
      await action();
    } on FitbitAirException catch (error) {
      _deviceError = '${error.message} (${error.code})';
    } on MissingPluginException {
      _deviceError = 'This build is missing the iOS plugin.';
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _refresh() => _check(() async {
    _signal = null;
    _info = null;
    _strength = null;
    _signal = await FitbitAir.readSignalStrength();
    if (mounted) _info = await FitbitAir.readDeviceInfo();
  });
  bool? _shortcutsAvailable;
  String? _result;
  bool _verified = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _stopRing);
    _checkShortcuts();
  }

  Future<void> _checkShortcuts() async {
    bool available;
    try {
      available =
          await _platform.invokeMethod<bool>('iosNotificationAutomation') ??
          false;
    } on PlatformException {
      available = false;
    } on MissingPluginException {
      available = false;
    }
    if (mounted) setState(() => _shortcutsAvailable = available);
  }

  Future<void> _tap() async {
    setState(() {
      _sending = true;
      _verified = false;
      _result = null;
    });
    String feedback;
    bool verified = false;
    try {
      final result = await FitbitAir.tap(
        pulses: _pulses,
        expiresAt: DateTime.now().add(const Duration(seconds: 30)),
      );
      verified = result.verified;
      feedback = verified
          ? result.resetObserved
                ? 'Air confirmed the command and reset.'
                : 'Command confirmed. Check sync in Google Health.'
          : 'The Air did not confirm the vibration.';
    } on FitbitAirException catch (error) {
      feedback = '${error.message} (${error.code})';
    } on MissingPluginException {
      feedback = 'The Fitbit connection is unavailable in this build.';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _verified = verified;
      _result = feedback;
    });
  }

  Future<void> _openShortcuts() async {
    bool opened;
    try {
      opened = await _platform.invokeMethod<bool>('openIosShortcuts') ?? false;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Open Shortcuts from your Home Screen.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const AirRelayTitle(),
      actions: [
        IconButton(
          tooltip: 'About Air Relay',
          icon: const Icon(Icons.info_outline),
          onPressed: () => showAboutDialog(
            context: context,
            applicationName: 'Air Relay',
            applicationIcon: const AirRelayMark(size: 48),
            children: const [
              Text('An independent notification companion for Fitbit Air.'),
            ],
          ),
        ),
      ],
    ),
    body: SafeArea(
      bottom: false,
      child: ListView(
        key: PageStorageKey('ios-relay-tab-$_tab'),
        padding: const EdgeInsets.all(20),
        children: switch (_tab) {
          1 => _rules(context),
          2 => _device(context),
          _ => _home(context),
        },
      ),
    ),
    bottomNavigationBar: AirRelayNavigation(
      selectedIndex: _tab,
      onDestinationSelected: (tab) {
        if (_ringing) _stopRing();
        setState(() => _tab = tab);
      },
    ),
  );

  List<Widget> _home(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              StatusEmblem(
                level: _sending
                    ? StatusLevel.busy
                    : _verified
                    ? StatusLevel.active
                    : StatusLevel.idle,
              ),
              const SizedBox(height: 16),
              Text('Fitbit Air', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Text('Test your Air', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                'Sync in Google Health first. Then choose a pulse count to try.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (var count = 1; count <= 4; count++)
                    ChoiceChip(
                      label: Text('$count'),
                      showCheckmark: false,
                      selected: _pulses == count,
                      onSelected: _sending || _checking
                          ? null
                          : (_) => setState(() => _pulses = count),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _sending || _checking ? null : _tap,
                  icon: const Icon(Icons.vibration),
                  label: Text(
                    _sending && !_ringing ? 'Sending…' : 'Test vibration',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _ringing
                      ? (_stopping ? null : _stopRing)
                      : (_sending || _checking ? null : _ring),
                  icon: Icon(
                    _ringing ? Icons.stop : Icons.notifications_active_outlined,
                  ),
                  label: Text(
                    _stopping
                        ? 'Stopping…'
                        : _ringing
                        ? 'Stop ringing'
                        : 'Ring for 15 seconds',
                  ),
                ),
              ),
              if (_result case final result?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(result, textAlign: TextAlign.center),
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      Card(
        child: ListTile(
          leading: const Icon(Icons.tune),
          title: const Text('Shortcuts'),
          subtitle: Text(
            _shortcutsAvailable == true
                ? 'Set up notification rules'
                : 'Automate a vibration',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _ringing ? null : () => setState(() => _tab = 1),
        ),
      ),
    ];
  }

  List<Widget> _rules(BuildContext context) => [
    Text('Rules', style: Theme.of(context).textTheme.headlineMedium),
    const SizedBox(height: 16),
    Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Notification automation',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (_shortcutsAvailable == false)
              const Text(
                'Search for Tap Fitbit Air in Shortcuts. Notification triggers require iOS 27.',
              )
            else ...[
              const Text(
                '1. In Shortcuts, go to Automation and add a Notification trigger.\n\n'
                '2. Pick the app and any words you want to match. Choose Run Immediately.\n\n'
                '3. Choose Tap Fitbit Air for 1–4 pulses or Ring Fitbit Air for 1–15 seconds.',
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _openShortcuts,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open Shortcuts'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Shortcuts manages your rules. Air Relay receives only the pulse count or duration.',
            ),
          ],
        ),
      ),
    ),
  ];

  List<Widget> _device(BuildContext context) {
    final busy = _checking || _sending;
    return [
      Text('Device', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Fitbit Air', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                _signal == null
                    ? 'Sync in Google Health, then check your Air.'
                    : 'Last signal   $_signal dBm',
              ),
              if (_info?.firmware case final firmware?)
                Text('Firmware   $firmware'),
              if (_info != null)
                Text(
                  _info!.batteryPercent == null
                      ? 'Check battery in Google Health.'
                      : 'Battery   ${_info!.batteryPercent}%',
                ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: busy ? null : _refresh,
                icon: const Icon(Icons.bluetooth_searching),
                label: const Text('Check device'),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Vibration strength',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (_strength == null)
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => _check(() async {
                          _strength = await FitbitAir.getHapticIntensity();
                        }),
                  child: const Text('Read strength'),
                )
              else ...[
                const Text(
                  'Changes are saved on your Air and may cause a buzz.',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final level in HapticIntensity.values)
                      ChoiceChip(
                        label: Text(
                          level == HapticIntensity.low ? 'Low' : 'High',
                        ),
                        selected: _strength == level,
                        onSelected: busy || level == _strength
                            ? null
                            : (_) => _check(() async {
                                _strength = null;
                                final change =
                                    await FitbitAir.setHapticIntensity(level);
                                if (change.verified) {
                                  _strength = change.currentIntensity;
                                }
                              }),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      if (_checking) const LinearProgressIndicator(),
      if (_deviceError case final error?)
        Semantics(liveRegion: true, child: Text(error)),
    ];
  }
}
