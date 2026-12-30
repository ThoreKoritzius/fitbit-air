# Air Relay for iPhone

**Experimental.** We need a physical iPhone and Fitbit Air to verify discovery,
vibration, handoff to Google Health and locked-screen automation. This code is
in [PR #23](https://github.com/ThoreKoritzius/fitbit-air/pull/23). Use a local
checkout for iOS. The published Flutter package 0.5.0 is Android-only.

## Try the prebuilt demo

Open [iPhone demo runs](https://github.com/ThoreKoritzius/fitbit-air/actions/workflows/iphone.yml)
while signed in to GitHub. Choose a successful run for PR #23 from this
repository. Under **Artifacts**, download **air-relay-iphone-unsigned** and
unzip it. The IPA and SHA-256 checksum are inside. Builds expire after 30 days.

This is an unsigned device build. You can use your existing personal signing
setup, such as [AltStore Classic](https://faq.altstore.io/altstore-classic/your-altstore),
to sign and install the IPA without compiling Flutter or using Xcode. You may
need a computer and periodic refreshes. An IPA cannot be installed by tapping
it in Safari. We have no public TestFlight invitation yet. Never send anyone
your Apple credentials or signing key.

## Build from source

Use a Mac with Xcode 27, Flutter (tested with the CocoaPods integration), CocoaPods,
CMake, Git and Python 3. Connect an iPhone running iOS 16 or newer.

```sh
git clone --branch codex/ios-haptics-prototype https://github.com/ThoreKoritzius/fitbit-air.git
cd fitbit-air
python3 tool/ios/build.py
python3 tool/ios/probe.py build/air-relay-ios
cd build/air-relay-ios
flutter build ios --debug --no-codesign
open ios/Runner.xcworkspace
```

In Xcode select **Runner → Signing & Capabilities**, choose your team and
use a unique bundle identifier. Select your iPhone and press Run. The host
copies the example at generation time. Use a fresh destination after updates.

Home offers 1–4 pulses or **Ring for 15 seconds**. Tap **Stop ringing** to end
early. Leaving Home or hiding the demo also requests a stop. A pulse already
in progress can finish. Google Health may need to wait until the ring ends.
Shortcuts also offers **Ring Fitbit Air** for 1–15 seconds and **Stop Ringing
Fitbit Air**. These actions require testing on an iPhone. They do not detect
incoming calls by themselves. Device checks signal, reports available firmware and
battery data and offers a separate strength control. Changing strength persists
on the tracker. Rules explains how to add **Tap Fitbit Air** in Shortcuts.
On iOS 27 try a [notification automation](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios).
Shortcuts chooses the trigger and passes a pulse count or duration. Air Relay has no
notification inbox or always-running Android relay service on iOS.

## Help verify with hardware

1. Pair in Google Health, finish a sync, allow Bluetooth in Air Relay and use
   **Check device**. If discovery fails, retry immediately after a sync.
2. Read the strength. Try 1, 2, 3 and 4 pulses separately. Count what you feel.
   Check the strength again. A verified command cannot confirm a physical buzz.
3. Try a long ring, stop it after a few pulses and check that it stays stopped.
   Try again without stopping. Confirm that it ends and strength is unchanged.
4. Return to Google Health and confirm a new sync completes. Test again after
   leaving the phone idle, during a sync and once the Air reconnects. A busy
   response during a sync is expected. Stop if Health cannot recover.
5. Run the action in Shortcuts, then try a notification trigger with the
   phone locked. Check pulse count and sync again.

Please [comment on #23](https://github.com/ThoreKoritzius/fitbit-air/pull/23)
with the following details. Omit health data, notification text, device IDs
and personal information.

```text
Commit / iPhone model / iOS version / Air firmware
Device check and error code, if any
Expected and felt pulses / strength before and after
Google Health sync before and after / recovery after idle
Manual Shortcut / locked automation / any delay or duplicate
```

## Flutter SDK

Build the XCFramework with the first Python command above. It compiles the
pinned Golden Gate source for device arm64 and simulator arm64/x86_64.
See [third-party notices](../THIRD_PARTY_NOTICES.md). Use a local path
dependency on the checkout, an iOS 16+ deployment target and CocoaPods.
Add `NSBluetoothAlwaysUsageDescription` to the host Info.plist. The demo
generator also configures bluetooth-central and the Shortcuts action.

```dart
final signal = await FitbitAir.readSignalStrength();
final result = await FitbitAir.tap(
  pulses: 2,
  expiresAt: DateTime.now().add(const Duration(seconds: 30)),
);
```

| Operation | iOS behavior |
| --- | --- |
| isAirConnected, watchConnection | Observe one named Air already connected via CoreBluetooth. No pairing list. |
| readSignalStrength, readDeviceInfo | RSSI and available standard device fields. No settings session. |
| readBattery | Standard BLE battery level if exposed. Otherwise check Google Health. |
| tap, vibrate, pulse, get/setHapticIntensity | A bounded settings session. Tap supports 1–4 pulses. Pulse toggles strength persistently. |
| cancelOperation | Stops pending work before another pulse. Verification and handoff may still finish. |
| currentCapabilities | Unknown until iOS hardware evidence is available. Static firmware evidence comes from Android. |
| ring, stopRing | One session, gaps of 250–5000 ms, 1–300 seconds, optional 1–100 pulses. A lost link can prevent restoration if you specify a different strength. |
| Finder, heart rate, warm link, pairing query and explicit target selection | Unsupported on this branch. |

Keep just one connected Air. The plugin waits for a quiet channel before
starting a secure session. A reset observation is separate from the command
result and does not prove a successful Google Health sync. Avoid retrying an
uncertain write or an incomplete pattern.

## Simulator checks

From the generated host directory, use an available iPhone simulator ID from
`xcrun simctl list devices available`.

```sh
flutter build ios --simulator --debug
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID'
flutter build ios --release --no-codesign
```

These check the build, native transport lifecycle, unavailable-device handling,
pattern sequencing, expiry and ring cancellation. The simulator cannot verify Fitbit radio traffic.
