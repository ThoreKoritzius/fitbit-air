# Test the SDK in a fresh Android app

Run from the repository root with Python 3.10+, Flutter, JDK 17, the Android SDK and
`adb` on PATH. The runner generates a new Flutter app and uses an empty pub cache
on every run. It never imports Air Relay. The Android package name is
`dev.airpulse.fitbit_air_smoke`.

## Without a tracker

```sh
python3 tool/standalone/check.py --build /tmp/consumer.apk
# With one Android emulator running
python3 tool/standalone/check.py --emulator /tmp/consumer.apk
```

The default source is the checkout. Add `--source latest` to the build command
to test the latest stable pub.dev release, or pin a version with
`--source 0.5.0`. These APIs require 0.5.0 or later. Hosted builds verify the
resolved package directory and pub.dev archive checksum.

The runner analyzes and builds a release APK, checks both native libraries for
each supported ABI and verifies the license assets are packaged. The emulator
runs the compiled app and exercises firmware profiles, native diagnostics and
error handling through the Android plugin. It needs no Bluetooth permission.
Exceptions, a missing success marker, a timeout or a missing library fail the run.

[Standalone Flutter SDK](../../.github/workflows/standalone.yml) checks the
checkout on PRs and pushes to main. Monday runs check the latest published
version. After publishing, use **Actions → Standalone Flutter SDK → Run workflow**
and enter the exact version to verify the release once pub.dev serves it.

## With a paired Air

Use an unlocked Android phone with USB debugging authorized. Keep the paired Air
nearby and connected in Google Health. Get the serial from `adb devices`.

```sh
# Read-only. Replace SERIAL with the phone's adb serial.
python3 tool/standalone/check.py --source 0.5.0 --phone SERIAL

# Also request one physical tap at the current strength.
python3 tool/standalone/check.py --source 0.5.0 --phone SERIAL --tap
```

The phone run installs a temporary app, grants Bluetooth connect permission on
Android 12+, and removes the app in a finally block. It refuses to overwrite an
existing installation. The app checks pairing, firmware, signal before and after
the operation, battery behavior and a confirmed channel handoff. On restricted
firmware it expects zero new sessions for ordinary battery checks and one for
an explicit recheck. On other firmware it expects a valid percentage. Investigate
any changed device behavior before updating the profile.

The optional tap waits 12 seconds after the read and checks acknowledgement
and strength preservation. Confirm the pulse by feel and check the last sync
in Google Health. A transport reset alone cannot confirm either result.
Hosted CI has no paired wearable and never sends haptics.
