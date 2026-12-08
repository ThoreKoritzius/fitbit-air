# Diagnostics and research APIs

Everything here comes from `package:fitbit_air/fitbit_air_diagnostics.dart`.
These are opt-in research tools, not stable or production APIs. For the
underlying observations see [research notes](research.md).

## Experimental device events

Import `package:fitbit_air/fitbit_air_diagnostics.dart` to use
`FitbitAirDiagnostics.watchDeviceEvents()`. This monitors a limited set of
link-status and unclassified BLE characteristics, not the encrypted tracker
channel. It enables notification subscriptions but sends no haptic/control
commands. The demo keeps a bounded event log in memory only. Payloads may
contain sensitive device data; do not upload them without user consent.

These events are **not wrist-tap detection**. The first physical tap test was
inconclusive: subscriptions succeeded, but the connection ended before any
tap-related payload could be established. Cancel the stream before using
other SDK operations. Health Connect and historical stats are deferred.

`FitbitAirDiagnostics.watchSecureEvents()` observes incoming CoAP `events`
POSTs for 30 seconds by default after its `ready` event. Research trials may
set `durationSeconds` from 30 to 90; the total deadline is that duration plus
15 seconds, so slow negotiation can shorten observation. Unlike the passive BLE monitor, it opens a separate
Golden Gate session and acknowledges valid event POSTs. Startup/sync events
were decoded on hardware; a user-reported double-tap sequence produced no
identified tap event in the recorded window. This is **not a tap or on-wrist
API**. Unknown IDs remain unknown; no settings, sync or haptic commands are
sent. Cancel before another operation; Google Health coexistence is not
guaranteed. The demo keeps only a bounded in-memory log.

The monitor decodes both `events` and `eventsSecure`, acknowledging valid
EventSet POSTs with `2.04` and rejecting malformed bodies with `4.00`.
Five other source-traced incoming routes retain a `4.04` rejection response.
The two event routes use the same bounded event-ID decoder; other probes expose only route,
method and byte count. Both `WRS_OFF` and `WRS_ON` were received through
`eventsSecure` during a user-confirmed removal/replacement trial in a bootstrap
session. Tap correlation still needs confirmation. An `interrupted` event reports actual observation
time before a transport error; an incomplete trial cannot establish that a
gesture produces no event. The demo includes a separate wrist-presence trial
with manual removal/replacement markers. Start it on the phone when ready.

For typed, experimental presence events, use
`FitbitAirDiagnostics.watchWristPresence()` from the diagnostics import. Each
event has `state` (`AirWristPresence.onWrist` or `offWrist`), `receivedAt`, and
`sourcePath`. It shares the monitor's 30-second window and transport ownership;
it retains repeated reports and supplies no synthetic initial state. Phone
receipt times do not establish the time the tracker detected a transition.

`FitbitAirDiagnostics.probeReadOnlyResources()` checks a fixed GET allowlist
and returns status/body length, never raw response bodies. On the tested Air,
device info succeeded; alarms, live activity and sync status returned `4.01`.
See [research notes](research.md) for scope and limitations.

`FitbitAirDiagnostics.probeBatteryAccess()` opens a separate Golden Gate
session and performs a read-only GET of the device-info resource. Access was
verified on the tested Air. It returns CoAP status and selected raw battery
fields, not a verified percentage or voltage unit. This is an explicit research
operation with the same Google Health coexistence caveat as other secure
sessions; it is never run automatically by standard GATT reads.
