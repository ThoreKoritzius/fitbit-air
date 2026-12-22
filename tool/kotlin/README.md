# Native Android SDK release checks

The candidate coordinate is `io.github.thorekoritzius:fitbit-air:0.5.0`.
It is **unpublished**. Both builds run without Flutter. The producer uses
[the existing core](../../android/core/) and puts the release AAR, sources,
Dokka API docs and metadata in a file repository under this directory.
The consumer resolves this group exclusively from that repository.
It declares only the SDK dependency and uses R8 in a debug-signed release APK.

## From the repository root

Use JDK 17, Gradle 9.3.1, Android SDK 36 and platform-tools on PATH.
Set ANDROID_HOME to the SDK. Use Python 3.9 or newer.

```sh
gradle -p tool/kotlin :core:testDebugUnitTest :core:publishSdkPublicationToStagingRepository
python3 tool/kotlin/bundle.py
gradle -p tool/kotlin/consumer -PpomOnly assembleRelease
gradle -p tool/kotlin/consumer clean assembleRelease
python3 tool/kotlin/device.py --emulator
```

The first consumer build ignores Gradle metadata to catch POM scope errors.
The second uses Gradle metadata. With one running x86_64 emulator the check
loads both native libraries, checks firmware profiles, exercises the suspend
API and verifies error mapping and cleanup. CI uses API 35 with 16 KB pages.
A real tracker is required to exercise the radio and haptics.

## Optional paired phone

Start with the Air connected in Google Health. Use the serial from
`adb devices`. The test grants Bluetooth connect permission on Android 12+
and removes its own app afterward. It refuses to overwrite an existing install.

```sh
gradle -p tool/kotlin/consumer -Pphone assembleRelease
python3 tool/kotlin/device.py --phone SERIAL
```

This checks the connection flow, firmware, signal, battery behavior and
handover. On restricted firmware it deliberately retries battery once and
checks that normal reads avoid opening another session. To add one vibration
and verify the restored intensity, append `-Ptap` to the phone build and
`--tap` to the phone run. Check Google Health sync afterward.

## Preparing a future Central upload

Confirm ownership of [the namespace](https://central.sonatype.org/register/namespace/)
and follow [Central's requirements](https://central.sonatype.org/publish/requirements/)
for the release key and public key distribution. From a clean checkout,
run the checks above. Use GnuPG with the release key available locally.

```sh
python3 tool/kotlin/bundle.py --sign "$RELEASE_KEY_FINGERPRINT"
```

This verifies the artifacts, signs each with the specified key, checks
the signatures and writes `build/fitbit-air-0.5.0-central.zip` with checksums.
Review the ZIP before any separate [manual upload](https://central.sonatype.org/publish/publish-portal-upload/).
CI uses a disposable key and never uploads its ZIP. No Central credentials
are required for these checks.

The AAR includes licenses and notices under `assets/fitbit-air/`. Keep
them in the distributed application and make them accessible to users.
