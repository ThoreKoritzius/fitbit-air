# fitbit_air core: the Fitbit Air for Android apps, without Flutter

The Fitbit Air logic of the `fitbit_air` plugin as a plain Android library,
with the same operations, results and error codes as the Dart package:
haptics with read-back verification, rings, device reads, the warm link, and
the notification command queue. The Flutter plugin is a thin adapter over the
same code (`../src/main/kotlin/.../FitbitAirPlugin.kt`), so both get every fix.

Requirements: Android 7 (API 24) or newer, and a Fitbit Air paired in Google
Health on the same phone, with Bluetooth Low Energy available. The bundled
transport supports arm64-v8a, armeabi-v7a and x86_64. The 64-bit libraries
support 16 KB pages. No internet permission is needed.

## Add it

The [standalone build](../../tool/kotlin/) stages
`io.github.thorekoritzius:fitbit-air:0.5.0` for local verification. This
version is pending publication on Maven Central. Use only one copy of the
SDK in an app. The Flutter plugin already includes it.

To build from source, include this directory as a Gradle module:

```kotlin
// settings.gradle.kts
include(":fitbit_air_core")
project(":fitbit_air_core").projectDir = file("path/to/fitbit-air/android/core")

// app/build.gradle.kts
dependencies { implementation(project(":fitbit_air_core")) }
```

The example uses AGP 9.1 with built-in Kotlin. For AGP 8 or when opting out
of built-in Kotlin, supply the Android Kotlin plugin from your root build
(`id("org.jetbrains.kotlin.android") version "2.2.20" apply false` on AGP 8.11.1).
Use JDK 17.

## Use

```kotlin
val air = FitbitAir(context)

// The library never asks for permissions; request these first.
// Continue from the permission result after the user grants access.
// requestPermissions(FitbitAir.requiredPermissions(), REQUEST_CODE)

air.keepLinkWarm(true)                       // faster commands; off by default

air.tap { result ->                          // the wearer's own strength
    result.onSuccess { tap -> /* tap.verified */ }
          .onFailure { error -> (error as FitbitAirException).kind }
}

val connection = air.watchConnection { event -> /* event.connected */ }
connection.cancel()

// At owner teardown, after finishing with the client:
air.close()
```

### Coroutines (`suspend` / `Flow`)

For Kotlin Coroutines callers, every command and stream has an `await*` / `*Flow`
extension in `FitbitAirCoroutines.kt` (safe to call from any dispatcher):

```kotlin
val air = FitbitAir(context, deviceAddress = null) // or a specific bonded MAC address
air.awaitKeepLinkWarm(true)
val tap = air.awaitTap()
air.connectionFlow().collect { event -> /* event.connected */ }
```

- Safe to call from any thread; callbacks and stream events run on the main
  thread, once per call.
- One operation at a time; others fail with `BUSY`. Errors are
  `FitbitAirException` with a stable `code` and a `kind` (temporary, setup,
  compatibility, unknown), identical to the Dart package.
- Every secure operation waits while Google Health syncs and hands the
  channel back afterwards.
- A verified result means the Air accepted and the strength read back as
  expected. It is not proof that the wearer felt it.

## Feature support and diagnostics

```kotlin
val info = air.awaitReadDeviceInfo()
val profile = FitbitAir.capabilitiesFor(info.firmware)
val current = air.awaitCurrentCapabilities()
if (current.battery == AirSupport.SUPPORTED || current.battery == AirSupport.UNKNOWN) {
    try {
        val battery = air.awaitReadBattery()
        println(battery.percent)
    } catch (error: FitbitAirException) {
        if (!error.batteryAccessDenied && error.code != "BATTERY_UNSUPPORTED") throw error
    }
}
val recent = air.commandMetrics()
```

The callback forms are `currentCapabilities` and `readBattery`. The latter
accepts an optional leading `force` parameter for an explicit recheck.
See the [firmware table and cache rules](../../README.md#battery-connection-and-proximity)
and [transport timings](../../README.md#diagnose-latency). Battery access is
independent of haptics. Unknown versions can still be tried.

## Notifications: the dispatcher

For haptics triggered by notifications or pushes, submit through one
`AirHapticDispatcher` instead of calling `tap` directly. It runs commands one
at a time and at least 2 s apart, drops expired ones, dedupes ids for five
minutes, and retries once only when nothing can have reached the Air.

```kotlin
val dispatcher = AirHapticDispatcher(air)

dispatcher.submit(AirHapticCommand.fromEventKey(
    source = "com.whatsapp",
    eventKey = "${sbn.key}|${sbn.postTime}",
    expiresAtMillis = System.currentTimeMillis() + 30_000,
    kind = AirHapticKind.TAP,
)) { result -> /* result.status */ }
```

`fromEventKey` makes the same id as the Dart package for the same pair.

## Not here yet

The research streams of the Dart `fitbit_air_diagnostics.dart` (secure and
device events, channel activity, wrist presence) are not part of the Kotlin
API.
