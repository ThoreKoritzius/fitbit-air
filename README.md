# fitbit_air

Experimental access to a Fitbit Air over its direct Android Bluetooth
transport: haptic controls, live heart rate, device information, and connection
diagnostics. Use it as a Flutter plugin, or without Flutter from a
[native Android app](#native-android-kotlin) in Kotlin. Haptics are one use case, using this communication path:

```text
Flutter → Android BLE → Gattlink → DTLS bootstrap session → CoAP /settings → Air
```

This is not a Fitbit Web API wrapper. It does not require OAuth, root, unpairing,
or access to Google Health's private data. The Air must already be paired to the
same Android phone in the installed Google Health app.

> [!WARNING]
> This is independent reverse-engineering research, not an official Google or
> Fitbit SDK. It relies on private, version-sensitive device protocols and on a
> compatible, authentic Google Health installation. Android arm64 is the only
> configuration tested so far (Pixel 7 Pro, Galaxy S24 Ultra and Galaxy A54
> in a user report). Taps on the Air are not reported to the phone.

## Air Relay

<a href="https://play.google.com/store/apps/details?id=dev.airpulse.airrelay">
  <img src="doc/images/air-relay-play-feature-graphic.png" alt="Air Relay: relay chosen phone notifications and calls to your Fitbit Air as vibrations" width="1024">
</a>

The [example](example/) is **Air Relay**, a complete Android app built on this
package: it turns the phone notifications and calls you choose into vibrations
on your Fitbit Air.

- **Choose what buzzes:** pick apps, people and groups in any chat app
  (WhatsApp, Signal, Telegram and others), or keywords and emoji, and give each
  its own vibration (one pulse, two pulses, a strength, or silent). Important
  apps can *repeat until dismissed*.
- **Calls:** the Air rings until you answer, decline or miss the call. Let
  everyone ring or only the people you choose, and let them (and repeat
  callers) through quiet hours.
- **Stays out of the way:** daily quiet hours, a timed pause and *only when the
  screen is off*; bursts of messages merge into one follow-up buzz, and Google
  Health keeps syncing.
- **Find my Air:** a live Bluetooth signal gauge, and *Ring my Air* when you
  are close.
- **Everything at a glance:** Home shows whether notifications are on, the
  connection, battery, today's buzzes and what happened lately.
- **Private by design:** no internet permission, no account, no backup;
  notifications are matched on the phone and never stored. See the
  [privacy policy](PRIVACY.md).

Download **[Fitbit Air Notifier on Google Play](https://play.google.com/store/apps/details?id=dev.airpulse.airrelay)**.
You can also get the signed APK from [GitHub releases](https://github.com/ThoreKoritzius/fitbit-air/releases)
(verify it with the `.sha256` file), or build it yourself: connect an Android
phone with the Air already paired in Google Health, then:

```bash
cd example
flutter run
```

## Install

```bash
flutter pub add fitbit_air
```

Or add it to `pubspec.yaml`:

```yaml
dependencies:
  fitbit_air: ^0.5.0
```

To try unreleased changes, depend on the Git repository instead:

```yaml
dependencies:
  fitbit_air:
    git:
      url: https://github.com/ThoreKoritzius/fitbit-air.git
```

**Requirements:** Flutter 3.44 or later, Dart 3.12 or later and Java 17.
Use Flutter 3.47 or later for AGP 9 built-in Kotlin. The plugin also builds
in an AGP 8.11.1 host with Kotlin 2.2.20. Use an Android phone (API 24+)
with the Fitbit Air paired in
the Google Health app. The plugin declares the Bluetooth permissions; on
Android 12+ the user is asked for Nearby devices access on first use.

### Native Android (Kotlin)

The Air logic lives in [`android/core`](android/core/), a plain Android library
without Flutter, with the same operations, results and error codes as the Dart
package; the Flutter plugin is a thin adapter over it. The [Maven Central candidate](tool/kotlin/)
is staged locally for testing only. Until publication, include the source module:

```kotlin
// settings.gradle.kts
include(":fitbit_air_core")
project(":fitbit_air_core").projectDir = file("path/to/fitbit-air/android/core")

// app/build.gradle.kts
dependencies { implementation(project(":fitbit_air_core")) }
```

```kotlin
val air = FitbitAir(context)  // request FitbitAir.requiredPermissions() first

air.tap { result ->
    result.onSuccess { tap -> /* tap.verified */ }
          .onFailure { error -> (error as FitbitAirException).code }
}
```

See the [core library guide](android/core/README.md) for the notification
dispatcher, the warm link and what is not available yet.

## iOS prototype

Try the [iPhone demo and Flutter plugin](doc/ios-prototype.md) from this
checkout. It supports 1–4 taps, strength controls, signal and device checks,
and a Shortcuts action. Physical iPhone testing is still needed. The published
0.5.0 package is Android-only.

## Architecture

The Dart API keeps Bluetooth and Fitbit's private transport details behind the
Android plugin boundary:

```text
Flutter app / Air Relay
        │ typed Dart API and bounded haptic queue
        ▼ MethodChannel / EventChannels
Android plugin
  ├─ secure Golden Gate / CoAP / DTLS path for haptic commands
  ├─ standard GATT streams and reads for device status and heart rate
  └─ separate read-only GATT RSSI stream for Find my Air
        ▼
   Fitbit Air
```

In the example app, Android's notification listener hands events to a
service-owned Flutter worker. Local app, conversation, message, tone and quiet
hour rules decide what is relayed; accepted alerts pass through the bounded
dispatcher before reaching the SDK. Notification contents stay on the phone.
The finder opens its own read-only connection while its screen is active and
does not scan, write to the Air or use the secure channel. See the detailed
[architecture notes](doc/architecture.md).

## Use

```dart
import 'package:fitbit_air/fitbit_air.dart';
```

### Check for a paired Air

```dart
if (!await FitbitAir.isAirPaired()) {
  // Ask the user to pair the Air in Google Health first.
}
```

### Send a single tap

```dart
final result = await FitbitAir.tap();
print('Tapped at ${result.intensity.name} strength');
```

`tap()` produces exactly one pulse at the vibration strength chosen in Google
Health, and leaves that setting unchanged. To use a specific strength:

```dart
final result = await FitbitAir.tap(intensity: HapticIntensity.low);
if (result.changed) {
  // The Air now keeps the low strength: it only vibrates when its strength
  // changes, so it cannot pulse at one strength and return to another silently.
}
```

### Haptic operations at a glance

| Method | Pulses | Vibration strength afterward |
|---|---|---|
| `tap()` | 1 | Unchanged |
| `tap(intensity: …)` | 1 | The requested strength |
| `vibrate()` | 2 | Unchanged (changed, then restored) |
| `pulse()` | 1 | Switched between low and high on every call |
| `setHapticIntensity(…)` | 1 if the value changes, else 0 | The requested strength |
| `getHapticIntensity()` | 0 | Unchanged (read only) |
| `ring()` | Repeated, about one per `gap`, until `stopRing()` or `maximum` | Unchanged (restored afterward) |

Every write is read back from the Air and verified. Each command takes a few
seconds, and only one runs at a time.

### Read device information and heart rate

```dart
final info = await FitbitAir.readDeviceInfo();
print('${info.model} running firmware ${info.firmware}');

// Requires "Share heart rate" to be active in Google Health.
FitbitAir.watchHeartRate().listen((sample) {
  print('${sample.beatsPerMinute} bpm');
});
```

### Battery, connection and proximity

```dart
// Once after pairing, a target change or a firmware update.
final info = await FitbitAir.readDeviceInfo();
final profile = FitbitAir.capabilitiesFor(info.firmware); // offline lookup
final current = await FitbitAir.currentCapabilities(); // includes recent results
if (current.battery == AirSupport.supported ||
    current.battery == AirSupport.unknown) {
  try {
    final battery = await FitbitAir.readBattery();
    print('${battery.percent} %');
  } on FitbitAirException catch (error) {
    if (!error.batteryAccessDenied && error.code != 'BATTERY_UNSUPPORTED') {
      rethrow; // Handle temporary or setup failures separately.
    }
    // Hide the percentage and suggest Google Health.
  }
}
print('Haptics: ${profile.haptics.name}');

// Passive: no connection of our own, safe to keep running.
FitbitAir.watchConnection().listen((event) {
  if (!event.connected) {
    // Out of range, Bluetooth off, or the Air powered down.
  }
});

final rssi = await FitbitAir.readSignalStrength(); // e.g. -67 dBm
```

On firmware `67.20001.254.14` the Air returned CoAP 4.01 Unauthorized for
the battery request. The app directs you to Google Health. The SDK reports
`BATTERY_ACCESS_DENIED` on 4.01 or 4.03. Vibration alerts are independent.
A missing resource or unsupported read (4.04 or 4.05) returns
`BATTERY_UNSUPPORTED`. Other failures, including timeouts, do not disable reads.

| Firmware | Direct battery | Haptics, signal and device info |
|---|---|---|
| 67.20001.253.2 | Supported | Supported |
| 67.20001.254.14 | Restricted on the tested device | Supported |
| Other or unknown | Try on demand | Try on demand |

The SDK learns firmware from `readDeviceInfo()`. It does not open a second
connection just to discover firmware. Each client remembers firmware for one
hour and explicit battery outcomes for 15 minutes in memory. A target change
clears both. A different firmware reading clears the previous battery outcome.
Re-read the firmware after an update. A known restriction saves a secure
session. Use `readBattery(force: true)` only to deliberately recheck access.
This still respects the tracker's policy. No cloud API or sign-in is involved.

`readBattery()` opens a short secure session (a few seconds) that waits while
Google Health is syncing, so read it on demand rather than polling frequently.
Connection events and signal strength do not touch the secure channel.

### Find a nearby Air

`FitbitAir.watchProximity()` emits fresh raw and smoothed Bluetooth signal
readings for the already paired Air. Cancel the subscription when the finder
screen closes or the app goes into the background:

```dart
final finder = FitbitAir.watchProximity().listen((reading) {
  if (reading.hasSignal) {
    print('${reading.rssi} dBm; UI strength ${reading.strength}');
  } else {
    // Searching: discard any previously displayed signal.
  }
});
await finder.cancel();
```

The Android implementation uses a separate read-only GATT connection and polls
RSSI about once a second. It does not scan, discover services or use the secure
channel, so it can run alongside the notification relay. Nearby devices
permission is required; no location permission is requested. Signal strength
is affected by walls, bodies and phone orientation; it does not show calibrated
distance or direction. See [finder behavior and limitations](doc/finder.md).

### Handle errors

Every method throws a `FitbitAirException` with a stable `code`:

```dart
try {
  await FitbitAir.tap();
} on FitbitAirException catch (error) {
  switch (error.code) {
    case 'AIR_NOT_FOUND': // No Air paired in Google Health.
    case 'BLUETOOTH_PERMISSION': // Nearby devices permission denied.
    case 'BUSY': // Another command is still running.
    case 'HANDSHAKE_TIMEOUT': // Google Health held the Air; try again shortly.
    case 'AIR_NO_REPLY': // The Air didn't answer (not even to start a session); nothing was sent.
    case 'HAPTIC_UNCONFIRMED': // No reply after sending; it may have pulsed.
    default:
      print(error.message);
  }
}
```

`error.kind` groups codes by what the user can do: `temporary` (retry
later), `setup` (fix Bluetooth, a permission or pairing), `compatibility`
(the Air answered unexpectedly, for example after a firmware update) or
`unknown`. An Air that does not answer at all is `temporary`, never
`compatibility`. A single compatibility error can still be a glitch; when it
repeats, suggest checking for an app update.

### Prepare for firmware updates

The Air's interface is undocumented, so a firmware update can change it.
`FitbitAir.testedFirmware` lists the versions this package release was
verified with; compare it with `readDeviceInfo().firmware` to tell users when
their Air runs an untested version:

```dart
final firmware = (await FitbitAir.readDeviceInfo()).firmware;
if (firmware != null && !FitbitAir.testedFirmware.contains(firmware)) {
  // Show a gentle "not yet tested" notice, not an error.
}
```

A tested firmware can have restricted features. Check `capabilitiesFor` for
each feature and keep other operations available when a battery read fails.
Google Health pairs and syncs the Air. The plugin ships its own transport.

### Vibrate on notifications

For alerts from push messages or other apps, queue commands through
`AirHapticDispatcher` from `package:fitbit_air/fitbit_air_commands.dart`. It
serializes commands and drops duplicates and expired ones. It retries only a
failure that guarantees nothing reached the Air, once, after 3 s:
`HANDSHAKE_TIMEOUT` (the secure session never started) or `AIR_NO_REPLY` (the
Air sent nothing back, either to start a session or to the read before any
change). The development version also retries `GATT_NOT_ESTABLISHED` when
the first direct connection for an alert fails before connecting.
A lost or ambiguous result, such as
`HAPTIC_UNCONFIRMED`, is never retried. Use `AirHapticCommand.fromEventKey` to derive a stable ID from
your source and message ID, even when the message ID exceeds 128 characters.

```dart
final haptics = AirHapticDispatcher();

await haptics.submit(AirHapticCommand.fromEventKey(
  source: 'my-app.messages',
  eventKey: messageId,
  expiresAt: DateTime.now().add(const Duration(seconds: 30)),
  kind: AirHapticKind.tap,
));
```

Receiving notifications and keeping your app alive in the background are up
to your app; see [background integration](doc/background.md). The example app
implements a complete notification relay.

While your app expects to send commands, keep a listen-only link open so each
command can reuse the connection when available:

```dart
await FitbitAir.keepLinkWarm(true);  // e.g. when your relay starts
// ... taps now reuse the open link ...
await FitbitAir.keepLinkWarm(false); // when it stops
```

The idle relay waits for Android to report a connection before joining it.
This gives Google Health a chance to reconnect first after Bluetooth restarts
or the tracker returns to range. If no link is available, a command can still
open a fresh connection. After a fresh connection closes, idle joins wait up
to ten seconds for the Bluetooth link to settle. Alerts skip this idle wait.
`FitbitAirDiagnostics.readLinkHealth()` reports how often that happened.

### Diagnose latency

Import `package:fitbit_air/fitbit_air_diagnostics.dart`. The process holds the
last 100 cleanup records across clients (16 in SDK 0.5.0). These contain no device identifiers
or payloads. Queue time before a native operation starts is excluded.

```dart
for (final m in await FitbitAirDiagnostics.readCommandMetrics()) {
  print('${m.operation} took ${m.transportMs} ms '
      '(handshake ${m.handshakeMs} ms, retries ${m.handshakeRetries}, '
      'first write ${m.firstWriteMs} ms, first acknowledgement ${m.firstAckMs} ms, '
      'handoff ${m.handoffOutcome} in ${m.handoffMs} ms)');
}
```

Missing stages are null. Handshake time includes retries. Dispatcher attempts
are separate. Acknowledgement confirms an accepted write. A handoff reset
is a transport event. Check Google Health itself for the sync result.

## Current scope

| Capability | Status |
|---|---|
| Tested phones | Pixel 7 Pro (Android 17). Galaxy S24 Ultra (Android 17, 67.20001.254.14) with the standalone Flutter SDK. Samsung Galaxy A54 (Exynos, Android 17, Air firmware 67.20001.253.2): `tap()` and a headless notification relay, user report ([#27](https://github.com/ThoreKoritzius/fitbit-air/issues/27)) |
| Detect an Android-bonded Fitbit Air | Implemented |
| Trigger a short Air haptic | Physically verified from this package on Pixel 7 Pro (2026-10-14) |
| Exactly one pulse | `tap()` keeps the wearer's strength; felt as one pulse in every trial on Pixel 7 Pro / firmware 67.20001.253.2. `pulse()` (alternating strength) remains |
| Read/set low or high vibration strength | Implemented and verified |
| Device model, firmware, manufacturer | GATT read verified on Pixel 7 Pro / Air firmware 67.20001.253.2 |
| BLE services and connection status | Read-only discovery and link status decoder implemented |
| Connection state and proximity | `isAirConnected()`, `watchConnection()` (system events, no connection) and `readSignalStrength()` (dBm) verified on Pixel 7 Pro |
| Google Health activity | `FitbitAirDiagnostics.watchChannelActivity()` reports idle / polling / syncing passively; verified against opening Google Health and a manual sync |
| Scan advertised heart-rate sensors | Experimental; requires Nearby devices scan permission |
| Restore/verify prior vibration intensity | Physically verified |
| Root/OAuth/private PSK required | No, for the bootstrap haptic path |
| Detect taps on the Air | Not possible with the tested firmware: taps, including a recognized alarm dismissal, send nothing to the phone ([research](doc/research.md#passive-tap-observation-2026-10-17)) |
| Headless haptics | Release-mode background and controlled screen-off commands verified; a user-reported overnight relay run worked. Deep-idle/reboot reliability not systematically measured |
| Raw diagnostic events | Opt-in research stream; no confirmed tap decoder |
| Battery | `readBattery()`: level matched Google Health's percentage exactly; voltage in mV; charger flag verified on and off the charger |
| Heart rate | Standard BLE readings and continuous updates verified; requires an active Google Health sharing session |
| Google Health coexistence | Commands wait while Google Health is transferring and end with a channel handoff, so it resynchronizes immediately instead of after a ~60 s watchdog reconnect. In 8 vibrations sent during Google Health syncs, all 8 syncs completed |
| iOS | [Experimental subset and testing guide](doc/ios-prototype.md) |
| Non-arm64 Android | Bundled for armeabi-v7a and x86_64; untested on hardware |

The Google Health implementation contains a `GET liveactivity` resource with
steps, activity, and heart-rate fields, but the Air rejects it with CoAP `4.01`
in the bootstrap session available to this plugin. It is therefore documented
as research rather than exposed as a misleading public API. See
[`doc/research.md`](doc/research.md).

`readDeviceInfo()` returns available standard fields, the actual GATT service
inventory, and the read-only connection configuration/status. Battery is
nullable: the tested Air does not expose the standard Battery Service.

Heart rate uses the separate standard Bluetooth Heart Rate Service. Start the
sharing flow in Google Health (Connections → Air → Share heart rate). Keep that
page open during initial discovery. `scanHeartRateDevices()` finds advertised
sensors, and `readHeartRate(deviceId: ...)` reads one measurement. With sharing
already active for this phone, `readHeartRate()` uses the paired Air directly.

`watchHeartRate()` keeps one Bluetooth client open and streams measurements;
cancel its subscription to release that client before sending a haptic:

```dart
final subscription = FitbitAir.watchHeartRate().listen((sample) {
  print('${sample.beatsPerMinute} bpm');
});
// Later:
await subscription.cancel();
```

An accepted subscription alone does not guarantee data: the Air accepted it
but sent nothing before sharing was active. `cancelOperation()` cancels reads
and scans; haptic writes finish their verification before returning.

### Diagnostics and research

`package:fitbit_air/fitbit_air_diagnostics.dart` adds opt-in research streams
and probes: device events, secure events, wrist presence, read-only resource
and battery-access probes. They are **not** tap detection or stable APIs; see
[diagnostics](doc/diagnostics.md) for what each one does and what has been
verified.

## Background and notification integration

For notification-triggered commands and the headless Android test, see
[`doc/background.md`](doc/background.md). A release-mode headless haptic was
physically verified with the demo backgrounded. A controlled screen-off command
also completed with duplicate suppression. An earlier trial timed out during
session establishment; long-term and deep-idle reliability remain unproven.
The host app must provide message reception and lifecycle management;
a phone notification alone does not trigger the Air. The example includes an
optional [notification relay with an app selector](example/README.md#notifications--air-google-calendar-whatsapp-and-other-apps)
with guided notification-access setup and an on/off switch on Home. The app
has Home, Rules and Device tabs and a metadata-only activity history; GitHub
builds add Developer tools and Lab trials with structured exports. See the
[demo and agent guide](doc/demo.md).

## Standalone SDK test

[Run the standalone Flutter check](tool/standalone/README.md) against this checkout
or an exact pub.dev release. CI builds a fresh consumer and exercises the Android
plugin on an emulator. A separate paired-phone run checks Bluetooth, battery
access and handoff, with an optional vibration.

## Native compatibility and provenance

The plugin bundles its own Golden Gate transport (`libgg.so` and `libxp.so`),
built from the public Apache-2.0 source at commit
`b8a6f2552e12aaf92c1549dc88a41c9b7e73f1aa` with Mbed TLS 2.28.10 and lwIP. It
loads no code from Google Health or any other app. The build is reproducible:
[`tool/native/build.py`](tool/native/build.py) rebuilds the libraries with a
pinned NDK, and CI checks that the output is byte-identical to the committed
files. The JNI-facing Kotlin bindings follow the same upstream revision. See
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for licenses.

Google Health updates no longer affect the transport; only changes in the
Air's firmware can.

## Safety and compatibility

- The operation is serialized; concurrent calls return `BUSY`.
- Starting with 0.1.1, that transport guard also covers separate Flutter engines
  in the same Android process. It cannot lock Google Health's separate process.
- Operations normally have a 45-second deadline. Secure-event research capture
  allows 30–90 seconds of observation plus 15 seconds for connection setup.
- Google Health remains the pairing owner. This plugin opens a short-lived
  connection and does not unregister, factory-reset, or alter pairing keys.
- The Air has one secure channel shared with Google Health. Each command first
  waits while Google Health is transferring (`channelHold`, at most 10 s), then
  hands the channel back afterward (`channelHandoff`). During 30–90 s research
  captures Google Health cannot sync.
- Debug logs show `TLS_STATE_ERROR error=-10601` (Golden Gate's
  `UNKNOWN_IDENTITY`) at the start of some sessions and at the end of every
  command. This is expected. When the Air offers the identity it shares with
  Google Health, whose account-bound key this plugin deliberately does not
  have, the refusal makes it reset and switch to the `BOOTSTRAP` identity
  (about 0.5 s). The handoff refuses on purpose so the Air switches back for
  Google Health (`reset_observed`).
- The plugin ships its own native transport and loads no code from Google
  Health.
- Firmware or Google Health updates may change the private protocol.
- Do not use this package for medical or safety-critical behavior.

## Trademarks

Fitbit and Google are trademarks of their respective owners. This project is
independent and not affiliated with, endorsed by or provided by Google or
Fitbit.

## License

Plugin code is MIT licensed. Adapted upstream source and the bundled Golden Gate
libraries retain their Apache-2.0 license; the libraries also contain mbedTLS
(Apache-2.0) and lwIP (BSD-3-Clause). See
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

Apps that ship the plugin must include those license texts. Call
`FitbitAir.registerLicenses()` once at startup to add them to Flutter's
license page (`showLicensePage` or the About dialog).
