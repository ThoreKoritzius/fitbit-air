## 0.6.2 (Air Relay, unreleased)

- Shorten the first notification follow-up from 12 to 8 seconds after a verified standalone tap and confirmed tracker reset.
- Keep the last 100 transport records in memory for troubleshooting, with no change to stored alert history.
- Keep late or repeated handshake errors from delaying an already scheduled retry.
- Explain required notification access and optional controls separately. Show
  how to restore access in Android Settings if the listener stays disconnected.
- Check notification access directly with Android on 8.1 and later so setup
  can recognize a grant even when the settings list is out of date.
- Recheck Android’s connection status when a reconnect event is missed or
  Bluetooth starts before the paired Air is available. The status check opens
  no Bluetooth connection.
- Recover the relay’s warm link after starting with Bluetooth off. Find my Air
  waits for Bluetooth to return before resuming the search.
- Retry a notification once within its deadline when the first Bluetooth
  connection fails before anything was sent. Never replay an uncertain write.
- Keep the connection error in Activity and the diagnostic report when there
  is no time left to retry, instead of recording the alert only as expired.
- Point to pairing when Android no longer lists the Air, instead of saying it
  is not connected.
- Explain how to check the signal manually and report signal check errors
  in the optional diagnostic report.

## 0.5.0 (fitbit_air SDK)

This entry covers the Flutter plugin and Android core since SDK 0.4.0.
Air Relay has a separate version history below and remains at 0.6.1.

- Check per-feature firmware support with `FitbitAir.capabilitiesFor` and
  `currentCapabilities`. Battery reads distinguish restricted access, missing
  resources and temporary failures. Unknown firmware can still be tried.
- Share the connection recovery, serialized teardown, Google Health handoff
  and late CoAP callback fixes used by Air Relay. Skip expired haptic writes.
- Select a paired device, send one to four taps at the current strength,
  and inspect handshake retries, write acknowledgements and handoff timing.
- Use the shared Android core from Kotlin with callbacks, coroutines or Flow.
- Requires Flutter 3.44+, Dart 3.12+ and Java 17. Built-in Kotlin on AGP 9
  requires Flutter 3.47+. Android minimum remains API 24.

## 0.6.1

Air Relay only; the `fitbit_air` package is not republished.

### Air Relay

- Fix a crash when the Air reports a connection error after a request has
  timed out or the session has closed. Active requests still report failures.

- Shorten the wait between ordinary notification sessions from 15 to 12
  seconds. Nearby messages still share one follow-up vibration.
- Incoming calls skip the notification cooldown. A call arriving during a
  vibration waits for handover and is checked again before ringing.
- Skip unnecessary waits when an alert expires before dispatch or cannot
  meet its retry deadline. Skipped batches no longer extend the cooldown.
- Recover when Android reconnects notification access while the relay is
  still shutting down. Turning off the relay or revoking access still wins.

- Choose three or four pulses alongside the existing one and two. Try it starts
  immediately when the relay is idle, even just after another preview.
- Firmware 67.20001.254.14 still supports vibration alerts on the tested Air,
  but denies the battery read. Air Relay now points to Google Health and clears
  outdated readings when the firmware changes. No account or network access added.
  Home and Device now say the battery is *Not shared* and that a tap leads to
  Google Health, instead of a question-mark icon or *Unavailable*.
- The Google Play build's Device tab keeps Find my Air, Try it and Permissions
  & setup, and leaves out the raw device controls (strength, heart rate,
  Bluetooth services). Using them stopped the relay until it was turned back on,
  and *Set low* or *Set high* changed the Air's strength for good. The GitHub
  APK keeps them.
- **Fixed: Quiet hours with large text.** The hour labels under the day
  overview ran together and overflowed on narrow phones.
- Two pulses is described like three and four pulses: at your Air's current
  strength.

- **Reconnecting after Bluetooth restarts.** The idle relay waits for an
  established link so Google Health can reconnect first. Alerts can still
  connect directly. Automatic device checks pause while the Air is offline.

- **Fixed: silent Bluetooth link recovery on Samsung and other phones.** When
  the Air stopped replying on a stale Bluetooth link after a disconnect, Air
  Relay let go of the link for a fixed 2.5 seconds before reconnecting —
  shorter than Samsung's 4-second Bluetooth idle timeout, which cancelled the
  teardown and kept alerts failing as *Not confirmed*. Air Relay now waits for
  Android's actual ACL disconnect broadcast (with a 2.5-second minimum hold, a
  brief settle window, and a 10-second cap). The background relay can retry
  even if Android refuses the first connection or receiver registration.
- **Fixed: Google Health sync failing after an Air Relay command.** Native
  Golden Gate teardown ran asynchronously while the channel handoff (and
  handshake retries) immediately created a new `Stack`, causing the handoff to
  fail before resetting the Air's DTLS session and leaving Google Health on
  mismatched session keys (error 3000 / invalid MAC). Air Relay now waits for
  the serialized native teardown to finish before opening the handoff or next
  session `Stack`. Closing the client lets an active handoff finish.
- **Late alerts.** An alert that expires during reconnect or setup is skipped
  before the first vibration request. A write already in progress still
  finishes verification and any required restoration.

## 0.6.0

Air Relay only; the `fitbit_air` package is not republished.

### Air Relay

- **Modes.** Keep different sets of rules, like "Only family" or "Work", and
  switch between them with one tap from Home or the top of Rules. Each mode
  keeps its own apps, chats, keywords, calls, default vibration and message
  tone; quiet hours and pauses apply to every mode. *Create & customize*
  starts from a copy of the mode that's on and opens Rules for it, and Rules
  always shows the mode that's on. The switcher says what each mode lets
  through ("3 saved chats · 2 callers", "Calls only"). With one mode the app
  looks as before; your settings become a mode called "Everyday". Mode names
  stay in the app: reports carry only how many there are, and the relay's
  notification never shows them.
- **A quicker setup.** The apps step asks "What should buzz your Air?": a
  switch for incoming calls comes first, and one switch turns on all
  suggested apps. The last step shows a few things Rules can do.
- **WhatsApp and other app calls ring.** Calls from WhatsApp, Signal,
  Telegram and other calling apps now ring your Air, even when those apps are
  muted for messages. Turn off *Include app calls* under Incoming calls to
  ring only for phone (SIM) calls. On Android 12 and later the ringing stops
  as soon as an app call is answered or ends.
- **Fixed: Select all after a search** turned on every app on the phone. It
  now changes only the apps the search shows, in setup and on Rules → Apps.
- **Fixed: calls alone.** With every app off and calls on, setup couldn't
  finish, Air Relay refused to start, and it didn't come back after a
  restart. Calls on their own now count.
- **Fixed: controls flashed on every change.** Switches now flip at once
  instead of the whole screen dimming for a moment while a setting saves;
  a failed save sets the switch back.

### Build

- **Android Gradle plugin 9.1 and Gradle 9.3.1**, with the Kotlin Gradle
  plugin 2.4.0, following Flutter's app template (`android.builtInKotlin=false`,
  `android.newDsl=false`). Kotlin options use `kotlin { compilerOptions }`.
- **Optimised resource shrinking**: Air Relay's release build runs R8 with
  `android.r8.optimizedResourceShrinking`, so code and resources are shrunk
  together, as Google Play recommends.
- **Kotlin library on AGP 9:** `android/core/README.md` lists the two
  `gradle.properties` flags a host app on AGP 9 needs to include the module.

## 0.5.0

Air Relay only; the `fitbit_air` package is not republished. Its native
changes below ship inside Air Relay and go into the next package release.

### Air Relay

- **A calmer Find my Air.** One gauge with a single word (Hot, Warm, Cold,
  Searching…), the reading and whether you are getting closer, and one hint.
  *Ring my Air* and *I found it* stay at the bottom; while ringing, a bar shows
  the time left. Help, signal diagnostics and the signal history moved behind
  the *?* button. It fits on a normal phone without scrolling.
- **A clearer vibration picker.** The options sit in one card with short,
  accurate descriptions: *One pulse · Low* and *· High* say the Air stays on
  that strength afterwards (it only pulses when its strength changes), and
  *Two pulses* sets your own strength back. *Try it* and *Save* stay at the
  bottom, and *Try it* shows its result on itself; *Repeat until dismissed*
  has its own section.
- **Quiet hours has its own page.** Rules → Quiet hours (or a long press on
  Home's *Quiet hours*) shows whether it is quiet now and until when, a 24-hour
  bar of the quiet window with the current time, the schedule (on/off, start,
  end; changes save at once), and which calls still ring, linking to Incoming
  calls.
- **A new Home.** A status card with the Air in a halo says whether
  notifications are on, for which apps and calls, and whether the Air is
  connected; a switch turns them on and off. Below it, tiles show the Air's
  battery, today's buzzes by hour, Quiet hours (tap to turn on or off, long
  press to change) and Find my Air. Problems and suggestions share one card.
  While paused, a *Resume* row says until when; pausing itself stays in the
  relay's notification. *Latest* says what happened in plain words (Buzzed,
  Rang, Kept quiet · Quiet hours, Not confirmed) with the app's icon; *See all
  activity* opens every event by day, with filters and the diagnostic report.
  On first run, a three-step checklist (connect your Air, allow
  notifications, pick your apps) replaces the setup prompt. *Try it* moved to
  the Device tab.
- **Repeat until dismissed.** Rules → Apps → an app → *Repeat until
  dismissed* buzzes again every 30 seconds, 1 minute or 5 minutes while that
  app's notification stays on the phone, and stops once it is dismissed.
  Quiet hours, pause and the screen-off rule apply to every repeat; messages
  in one group repeat together. Off by default.
- **Find my Air rings.** *Ring my Air* pulses strongly about once a second for
  up to 30 seconds, or until *Stop ringing* or *I found it*.
- **Calls that get through quiet hours.** Rules → Incoming calls has a new
  *During quiet hours* section: *Your people still ring* lets the people you
  picked ring during quiet hours and pauses, and *Repeat callers* lets anyone
  who calls again within 15 minutes ring, as Android's Do Not Disturb does.
  Both are off by default. Recent callers are remembered in memory for 15
  minutes only, and the diagnostic report says which option is on, never who.
- **Only people you choose can ring.** Rules → Incoming calls is now its own
  page. Under *Who can ring*, pick *Only people you choose* and add people with
  Android's contact picker (no Contacts permission). Phone calls match by
  number or contact, and calls in apps such as WhatsApp match by the contact's
  name. Everyone else's calls stay quiet. With the Phone permission, a phone
  call's ring waits until its notification names the caller. Names and numbers
  stay on the phone; the diagnostic report only counts them.

### Package

- **No crash when Android's Bluetooth service dies.** When the Bluetooth
  stack crashes or restarts mid-command, every `BluetoothGatt` call throws a
  `RuntimeException` wrapping `DeadObjectException`; from the tracker-channel
  write it crashed Air Relay (seen in Play crash reports from 0.4.2, both in a
  session and in the Google Health handoff). The write, every GATT callback of
  a command, the warm link, the finder and the diagnostic monitors now catch
  it: a command fails with `GATT_DISCONNECTED` (delivery uncertain, never
  retried), the finder searches again, and a monitor ends its stream.

- **Recover from an Air that stops answering.** After a run of Bluetooth
  connection timeouts, Android can keep the Air "connected" while nothing
  gets through, for every app, until Bluetooth is switched off and on. A
  secure session that gets no reply from the Air at all now fails with
  `AIR_NO_REPLY` (nothing was sent, so `AirHapticDispatcher` retries it once)
  instead of `HANDSHAKE_TIMEOUT`, skips the pointless Google Health handoff,
  and lets go of the link for 2.5 s so Android drops it; the next command
  connects afresh. A stall where the Air does answer is still
  `HANDSHAKE_TIMEOUT`. When the warm link was already abandoned for silence
  and the fresh connection hears nothing in the same 2 s window, the command
  gives up at once instead of waiting out two more 6 s handshake attempts, so
  a failure takes about 4.5 s instead of 14 s.
  The release covers the whole app process: every `FitbitAirClient` (one per
  Flutter engine), its warm link (watchdog and `keepLinkWarm` included) and
  the finder wait until it ends, and an operation started meanwhile waits too
  and counts as busy, so a scan or another command cannot overtake it.
  `stopRing()` answers a ring that is still waiting with zero pulses, like a
  ring stopped before its first pulse, so it never rings; cancelling or
  closing fails a waiting operation with `CANCELLED`, and unsubscribing a
  stream drops its own waiting start. The opt-in channel-activity and device-event streams end
  with the new `LINK_RESET` error (temporary; listen again) when a release
  begins.

- **Kotlin API for Android apps without Flutter** (`android/core`, see its
  README): `FitbitAir` with the same operations, typed results and error codes
  as the Dart package (`FitbitAirException.kind` included), plus a Kotlin
  `AirHapticDispatcher` with the Dart dispatcher's rules; its command ids
  match the Dart ones. Not yet published as an artifact.
- The Android implementation is now a Flutter-free library that the plugin
  wraps; nothing changes for Dart users. "Another Flutter engine owns the
  Bluetooth transport" now reads "Another Fitbit Air client owns…" (still
  `BUSY`).
- The Android Golden Gate loop now uses `poll()` so it can start and run
  in a process with high-numbered socket descriptors.
- **A warm link that hears nothing is repaired while idle.** After 20 minutes
  without traffic (Google Health normally syncs within that time) it writes
  its subscription to the Air again; still silent 20 minutes later, it is
  replaced by a new connection. Before, a deaf warm link was only noticed by
  the next command, which then paid for a fresh connection.

## 0.4.2

Air Relay only; the `fitbit_air` package is not republished. Its native
changes below ship inside Air Relay and go into the next package release.

### Package

- **A rejected tap is no longer reported as verified.** A tap at the wearer's
  own strength leaves that strength unchanged, so reading it back after the
  Air rejected the tap still matched and the tap counted as verified. A
  rejection now fails with `HAPTIC_TAP_FAILED`, and a tap whose reply is lost
  fails with `HAPTIC_UNCONFIRMED` (never resent) instead of counting as played.
- **A fresh connection after a silent warm link can always send.** If the
  warm link's last write never reported completion, the replacement
  connection inherited the "write in progress" state and its first handshake
  packet never left, so the command timed out as if the Air did not answer.
  The outstanding write now belongs to its connection; a handshake retry on
  the same connection still waits for the write Android is finishing.
- **A packet Android declines as busy is retried** every 25 ms for up to half
  a second, instead of waiting for the next packet to move the queue on. Any
  other refusal (Android 13 and newer report why) fails at once with `TX`
  instead of ending in a timeout; nothing reached the Air, so nothing is
  resent.
- **Setup steps Android declines fail fast and are logged:** a service
  discovery Android does not start now fails with `GATT_DISCOVERY` instead of
  waiting for the operation timeout, and the warm link logs which setup step
  (discovery or subscription) did not start.

### Example app

- **Phone calls straight from Android** (#43): turning on Rules → Incoming
  calls also asks for the Phone permission. With calls already on, Home
  asks once (**Let phone calls ring reliably**); after declining, the
  Incoming calls sheet still offers it. With it, Air Relay follows Android's
  call state for phone calls, on every SIM, instead of relying on how the phone
  maker's call app shows the call. The Air rings while the call rings and
  stops as soon as it is answered or ends, whether the call state or the call
  notification started the ring. A call waiting during another call stays
  quiet, and SIMs added while the relay runs are covered. Only the state is
  read, never the number. The call notification stays as a fallback, and app calls such as
  WhatsApp still come from notifications.
- **Turning on Incoming calls works on Android 13 and older:** the switch
  showed since 0.4.1 but saving it still required Android 14.
- **Apps that alert through their notification group summary now buzz**
  (Gmail does this): Android posts each message quietly and alerts for the
  group summary, and the relay kept the messages quiet but also dropped the
  summary, so the Air never buzzed. The summary now buzzes once for the new
  messages behind it, still honoring muted chats, keyword mutes and "only saved chats".

## 0.4.1

Air Relay only; the `fitbit_air` package is unchanged at 0.4.0.

### Example app

- **Add a chat waits ten minutes** for new messages instead of one, so there
  is time to ask someone to send a message. The sheet shows the time left as
  minutes and seconds.
- **Incoming calls on Android 13 and older:** calls were only recognized on
  Android 14 and newer, so they never buzzed on older phones. They are now
  recognized on every supported version.
- **Phones that show calls from a separate in-call app** (Samsung, Xiaomi,
  OPPO and others): Air Relay can now see that app, so its calls count as phone
  calls without selecting anything under Apps.
- **Calls stopped ringing on the Air after a second:** Google's Phone app
  (seen with the phone on silent) swaps a ringing call's notification for one
  without the call category while the call keeps ringing, and the relay took
  that for the end of the call. The Air now keeps ringing until the call is
  answered, declined or missed.
- **Silent notifications no longer buzz** (#39). When Android keeps a
  notification quiet on the phone, the Air stays quiet too: low-importance or
  minimized channels (such as WhatsApp's background sync), notifications
  posted with `setSilent(true)`, and updates that apps mark to alert only once.
  Skipped ones appear in Recent activity as "Skipped · Silent".
- **Incoming calls shows on Android 13 and older too:** the Rules row was
  still hidden below Android 14.
- **Call details in the diagnostic report:** Incoming calls settings, phone
  maker, Android version, default Phone app, and the last few call-like
  notifications with what the relay did with each (never the caller), so a
  call that doesn't buzz can be diagnosed from a pasted report.

## 0.4.0

### Package

- Add `FitbitAir.ring({intensity, gap, maximum, pulses})` and
  `FitbitAir.stopRing()`, contributed by @srineere. A ring opens the secure
  session once and pulses inside it, so pulses can be a few hundred
  milliseconds apart instead of a new session each time. It ends on
  `stopRing()`, `cancelOperation()`, after `maximum`, after `pulses`, or after
  three unanswered pulses in a row (`HAPTIC_UNCONFIRMED`), and restores the
  wearer's strength wherever a link remains. Returns `AirRingResult`.
- `RING_FAILED` means the Air answered a ring unexpectedly
  (`AirFailureKind.compatibility`).

### Example app

- **Incoming calls ring:** the Air pulses about once a second until the call
  is answered, declined or missed (at most 45 s). The one-time vibrations
  remain as options under Rules → Incoming calls.
- **Phone calls now buzz at all:** they were only accepted when the Phone app
  was selected under Apps, were not recognized on phones whose Phone app
  omits the call type (Pixel), and were always suppressed by "Only when the
  screen is off", because a ringing call turns the screen on. Calls now
  ignore that setting; quiet hours and pause still apply.
- A ring no longer stops early when the Phone app re-posts its notification
  while still ringing.
- Ignored calls appear in Recent activity.

## 0.3.0

### Package

- An Air that does not answer is no longer reported as a compatibility
  failure. Haptic commands now distinguish `AIR_NO_REPLY` (the read before any
  change went unanswered, so nothing was sent) and `HAPTIC_UNCONFIRMED` (a
  change was sent but not confirmed, so it may have pulsed) from the existing
  codes, which now mean the Air answered unexpectedly. Both new codes are
  `AirFailureKind.temporary`.
- `AirHapticDispatcher` also retries `AIR_NO_REPLY` once after 3 s, like
  `HANDSHAKE_TIMEOUT`. `HAPTIC_UNCONFIRMED` is never retried.
- A warm link that stays connected but stops carrying replies is replaced
  after the first command on it fails, instead of being reused for every
  following command. `readLinkHealth()` counts this as `dropped_no_reply`.

### Example app

- **Rules, redesigned:** one overview grouped into *What buzzes*, *How it
  buzzes* and *When it stays quiet*, with Apps, Chats, Keywords and Message
  tone on their own pages and a short "Which rule wins?" explainer.
- **Chats in any chat app:** save people and groups from WhatsApp, Signal,
  Telegram, Messenger, Google Messages and other chat apps, and give each its
  own vibration or mute it. "Only saved chats buzz" is now a per-app switch;
  the earlier WhatsApp "Everyone else: silent" setting carries over.
- **Keywords:** messages containing chosen words, phrases or emoji get their
  own vibration, or stay silent. Checked on the phone only; asks for consent
  first.
- **Incoming calls** from your apps can buzz the Air (Android 14 and later).
- **Only when the screen is off:** optionally stay quiet while you use the
  phone.
- **Find my Air:** a live signal-strength view under Device to find a nearby
  Air.
- Notifications stay on until you stop them, also after a reboot, an app
  update or Android ending the app.
- Select or deselect all apps at once, and sort selected apps first.
- Fix relaying stopping after 256 different notification keys.
- **Simpler setup:** a short welcome, then three steps (connect your Air,
  allow notifications, choose apps) with suggested apps first, an optional
  test buzz, and a button that starts notifications right away.
- New About page with compatibility, help links and open-source licenses.
- Clearer errors when the Air doesn't answer ("didn't answer in time"
  instead of "answered in an unexpected way"), with one automatic retry when
  nothing was sent.
- On phones whose battery management pauses optimized apps (OPPO, Xiaomi,
  vivo, Huawei and others), Home suggests allowing Air Relay background use
  without restrictions and opens its battery settings. Stock Android phones,
  where the relay keeps running, see no suggestion.
- The Google Play build leaves out Developer tools.

## 0.2.2

### Package

- Add `AirHapticCommand.fromEventKey` to derive a stable command ID from a
  source namespace and event key, including notification keys longer than 128
  UTF-16 code units. Use the same inputs for retries to preserve deduplication.

## 0.2.1

### Package

- `AirHapticDispatcher` retries a `HANDSHAKE_TIMEOUT` once after 3 s
  (`retryUnsent`, `retryDelay`). That error is raised before the secure
  session exists, so nothing can have reached the Air; ambiguous failures are
  still never retried. `AirHapticDispatchResult.attempts` is 2 when retried.
- Add `FitbitAirDiagnostics.readLinkHealth()`: warm-link fallbacks and
  rebuilds by reason since the process started.
- Fix commands failing after ~22 s with `HANDSHAKE_TIMEOUT` while the warm
  link stayed connected but no longer received the Air's notifications. The
  warm link re-registers before each command; if a command on it still hears
  nothing within 2 s, it continues on a fresh connection (the vibration then
  arrives ~2.5 s later instead of failing), reported as
  `warmLinkFallback: silent`. The warm link is rebuilt after such a fallback,
  when Bluetooth is switched back on, on a service change, and when it stays
  disconnected for 2 minutes, so the relay no longer needs a restart.

### Example app

- The Device tab notes when the connection recovered automatically, with
  the count and time; the diagnostic report includes the counts.
- One status language on every screen: the Air emblem with a badge and color
  per state (teal ready, neutral off, moon/pause for quiet, amber triangle
  for alerts that may not arrive, red for something to fix, a ring while
  starting). Home's tab carries a dot when something needs attention, the
  connection chip turns amber when the Air isn't connected, and the Device
  header follows the connection. Reduced motion replaces the spinner.

## 0.2.0

### Package

- Bundle the Golden Gate transport, built reproducibly from its public
  Apache-2.0 source for arm64-v8a, armeabi-v7a and x86_64. The plugin no
  longer copies or loads `libxp.so` from the installed Google Health app, so
  Google Health updates cannot break it. Mbed TLS is the final 2.28 LTS
  release (2.28.10) instead of Golden Gate's 2.28.0. Verified on a Pixel 7 Pro: battery
  read, single tap, two-pulse restore and handoff; Google Health synced
  normally right after commands.
- Add `FitbitAir.keepLinkWarm(bool)`: a listen-only link that commands reuse,
  skipping connection setup and the channel observation. With it, commands
  also request the fast link as soon as they start. On the Air's idle link a
  tap is felt 2.4–2.8 s after the command starts (10 of 10 trials), down from
  3.5–5.8 s with a warm link alone and 5.5–8.2 s with a fresh connection.
  The fast link is held about 3.5–4 s per command, then released to low power.
- Start immediately once the shared channel has been silent for 0.3 s instead
  of always observing 0.75 s.
- Add `AirFailureKind` and `FitbitAirException.kind`, grouping error codes
  into temporary, setup, compatibility and unknown, and
  `FitbitAir.testedFirmware`, the Air firmware versions this release was
  verified with.
- Report `NATIVE_UNAVAILABLE` when the transport cannot load on a device
  instead of the generic `GOLDENGATE` error.
- Add `FitbitAir.registerLicenses()`, which adds the Golden Gate, Mbed TLS
  and lwIP licenses to Flutter's license page; apps shipping the plugin must
  include them. Modified upstream binding files now say what changed.

### Example app

- Simpler WhatsApp people: one list of saved chats with their vibration, and an
  **Everyone else** switch in place of the All chats/Selected mode. **Add person
  or group** lists chats from current notifications right away. Changes apply
  while the relay runs instead of stopping it, and chats matched by name are
  explained inline instead of behind a dialog. Saved chats now live with the
  relay rules; earlier setups are merged once on upgrade.
- **Message tone** is labelled Experimental and asks before it starts reading
  message text: a dialog explains that text is checked in memory on the phone
  and never saved or sent.
- The relay keeps the link warm while it runs, so alerts arrive sooner.
- Home shows when the Air is out of range while notifications run, and when
  two alerts in a row were not confirmed. Only repeated compatibility errors
  suggest an update, with a **Check for updates** action.
- A notice appears once when the Air runs firmware this release was not
  tested with, unless a battery read or vibration has already succeeded on
  it here ("works on your Air"). The firmware is read at most daily and shown
  on the Device tab as tested, works on your Air, or not yet tested.
- Issue templates for problems and for reports on new Air firmware.
- **View licenses** in About lists the bundled native code and VADER.
- Final app ID `dev.airpulse.airrelay` for Google Play and GitHub releases
  (installs next to earlier example builds). Release builds use your own key
  from `key.properties` or CI secrets; a tag builds a signed APK for GitHub
  releases and an App Bundle for Play ([release guide](doc/release.md)).
- Privacy: the notification-access step shows a prominent disclosure with a
  link to the new [privacy policy](PRIVACY.md); app data is excluded from
  cloud backup and device transfer. [Play submission notes](doc/play-store.md)
  cover data safety and the foreground-service declaration.
- About explains typical delay, range and the firmware risk, shows the tested
  and current firmware, and links to releases and issue reports. Setup sets
  the same expectations.

- Add an opt-in **Message tone** rule: an on-device English/German keyword
  heuristic marks relayed messages as urgent, negative or neutral, and each
  category can pick its own vibration (or keep the app/chat rule, or mute).
  Message text is classified in memory only and never stored or exported.
  English messages are also scored with the VADER sentiment lexicon (MIT) and
  German ones with a project-written lexicon that handles word endings,
  compounds and negation after the verb; mixed messages use both, and
  message bursts, priority conversations, call/alarm/reminder notifications and
  silent channels feed the result. Relay history shows the vibration sent and
  the message's category.

## 0.1.4

### Package

- Add `FitbitAir.readBattery()`: the battery percentage Google Health shows
  (verified equal), voltage in millivolts, and whether the Air is on its
  charger (verified on and off the charger).
- Add `FitbitAir.isAirConnected()` and `watchConnection()` from Android's
  system connection and Bluetooth on/off events (no connection of their own),
  and `readSignalStrength()` for a rough proximity hint in dBm.
- Add `FitbitAirDiagnostics.watchChannelActivity()`: passively reports whether
  Google Health is idle, polling or syncing on the Air's shared channel.
- Sync-aware hold: before each secure command, passively observe the shared
  tracker channel and wait (up to 10 s) while Google Health is transferring
  data. Polling never blocks a command. Reported as `channelHold`. In 8
  vibrations sent during Google Health syncs, all 8 syncs completed.
- Request the connection-priority boost only after the session exists; a fast
  link during the handshake let Google Health win the Air's handshake race.
- Retry a lost handshake race (`DTLS` error `-1`) after 1.5 s instead of waiting
  for the 6 s stall deadline.
- Add optional explicit tap intensity to `AirHapticCommand`; other command kinds
  reject it. Existing commands and defaults remain compatible.
- Research: taps, including a recognized alarm dismissal, send nothing to the
  phone; real-time tap detection is not possible with the tested firmware.

### Example app (Air Relay)

- Home/Rules/Device navigation with accessible Lab tools; per-app and
  WhatsApp-chat vibration presets, quiet hours and a timed pause.
- A four-step guided setup that opens full screen on first launch: permission
  explanations, app selection and optional vibration confirmation, with saved
  progress. Reading notifications and showing relay controls are separate,
  explicit grants; starting the relay no longer prompts unexpectedly.
- Home shows the Air's battery (timestamped, refreshed hourly while visible and
  on resume, never by stopping the relay) and its passive connection state. A
  Device overview adds signal strength and model/firmware.
- Battery reads and notification commands share the relay's worker, so they
  never overlap; Start queues behind a finishing test or battery check.
- Actionable relay readiness that separates past delivery failures from current
  permission, Bluetooth, pause and startup states.
- WhatsApp people get a dedicated screen with chat search and vibration editing.
- Merged alerts use a deterministic preset while keeping the transport
  cooldown; alerts during quiet hours are suppressed and stale ones expire.
- Calmer UI: stable Start/Stop headings and button geometry during transitions,
  stable app rows and icons while toggling rules, subtle haptic feedback on
  Start/Stop, flat settings rows, reduced-motion support.
- Lab shows timestamped wrist observations from manual trials only.

## 0.1.3

- Add `FitbitAir.tap()`: exactly one pulse at the strength set in Google Health,
  which is kept. It sends the other strength and the original in one settings
  message; the Air supersedes the first pulse. `tap(intensity: …)` pulses at an
  explicit strength (a different strength is kept and reported as `changed`).
  `AirHapticKind.tap` dispatches it. Verified in 14 felt trials on one Air.
- Relay demo: **One pulse** (`tap()`, now the default) or **Two pulses**
  (`vibrate()`). Test vibration follows the selected style whether or not the
  relay is running. The relay screen is simplified: Start is the single primary
  action; a "Vibration" section holds the style selector and a compact
  **Try it** button that shows progress and "Sent" in place, without the
  layout-shifting "In progress" banner. Failures appear in a floating bar with
  Retry. The "I felt vibration" marker moved to the Lab only. Device tab adds
  **Single tap (keeps strength)**.
- Research: the Air pulses only when its strength becomes different from the
  last non-off strength; native notification and heart-rate sharing resources
  return `4.01` on the accessible session.

- Speed up commands by about 40%: request high connection priority for the
  command's session only and return the link to low power afterwards. The idle
  link (~150 ms interval with peripheral latency) made every round trip wait
  several radio events. Measured end to end: 8.7 s before, 4.0–4.8 s after.
- Retry a stalled handshake once. After the Air resets its link, Google Health
  and the SDK can both answer its handshake and neither wins; previously the
  command then hung until the 45 s timeout while Google Health was also stuck.
  A handshake missing after 6 s now gets one fresh attempt (no device command
  has been sent at that point), then fails with `HANDSHAKE_TIMEOUT`.
- Relay demo: cooldown reduced from 20 s to 15 s, based on measured Google
  Health sync times after a handoff.

- Relay demo: merge notification bursts. The first alert still vibrates
  immediately; alerts during a command or its 20 s cooldown join one follow-up
  vibration sent when the cooldown ends. A burst costs at most two tracker
  sessions instead of one per message, leaving Google Health quiet windows.
  History shows merged alerts as `merged`.

- Fix Google Health sync stalling for about a minute after every DTLS command.
  The Air has one Gattlink/DTLS channel shared by all clients on the link; our
  session left Google Health's channel out of sync until its ~60 s watchdog
  reconnected. Commands now end with a handoff: a short session that refuses
  the Air's key, which makes the Air reset the link for every client, after
  which the SDK goes silent so Google Health re-handshakes alone. Results are
  returned after the handoff (typically 1–3 s). Verified in five vibrations on
  a Pixel 7 Pro, including the relay worker and Google Health in foreground.

- Serialize command Bluetooth callbacks with teardown, discard stale native
  callbacks/completions, and track partially initialized resources for cleanup.
  These fix lifecycle races; Health sync coexistence still needs phone validation.

- Expose bounded, process-wide command cleanup diagnostics in demo reports,
  including teardown failures and app-local transport ownership. This aids
  Health sync investigation; it does not establish or fix the underlying cause.

- Fix empty WhatsApp capture by inspecting unread notifications immediately,
  retaining results after listening stops, and exposing safe diagnostic counts.
- Add explicitly confirmed exact-chat-name rules when message notifications lack
  a conversation ID; show duplicate-name/rename limitations before saving.
- Simplify relay setup with a visible Choose people card, collapsed completed
  device setup, clearer capture states and a nearby sanitized debug report.

- Add example-only WhatsApp/WhatsApp Business conversation allowlists with
  explicit 60-second local capture, app-scoped conversation matching,
  fail-closed handling of missing IDs and controls locked while relaying.
- Keep conversation labels/IDs out of diagnostic reports and Android backups;
  direct-chat selection supports people, while selected groups allow all senders.

## 0.1.2

- Organize the example into Relay, Device and Lab screens with a shared named
  action controller, explicit transport ownership, and safe relay-stop handoff.
- Add app search/icons, setup checks, a relay-aware vibration test, and bounded
  persistent metadata history with terminal outcomes, latency and recovery hints.
- Add saved research durations, structured bounded trial results, sanitized JSON
  export, manual physical-observation markers, stable control keys and opt-in
  physical-device integration scenarios. Existing research tools remain available.

- Generalize the example relay to a saved app allowlist with an installed-app
  picker, including WhatsApp. Accept newer MessagingStyle timestamps on reused
  chat notification keys while suppressing duplicate updates and old history.

- Add an example-only Google Calendar notification relay with notification-access
  setup, foreground Start/Stop controls, duplicate filtering and bounded haptic
  dispatch. WhatsApp relay smoke success was user-reported on 2026-10-16;
  long-term reliability and the revised UI still need physical validation.

- Allow bounded 30–90 second secure-event research trials; use 90 seconds for
  alarm dismissal so delayed events can be observed after the gesture.

- Acknowledge valid POSTs on both event routes with CoAP `2.04`, matching
  Google Health's event handler; reject malformed event payloads with `4.00`.
- Add a manual tap-attempt marker independent of LED confirmation in the demo.
- Add an alarm-dismissal observation trial with separate manual onset, attempt,
  and stopped-vibration markers; the demo does not create alarms.
- Observe additional incoming routes, decode bounded `eventsSecure` event IDs,
  and report partial observation duration on interruption. `WRS_ON` receipt
  verified in a bootstrap session, including both presence states during a
  user-confirmed removal/replacement trial.
- Add a dedicated wrist-presence trial with manual action markers in the demo.
- Add experimental, bounded `watchWristPresence()` with typed device-reported
  states and phone receipt times.
- Guide physical tap research with timed quiet/tap intervals and explicitly
  manual LED-observation markers in the demo; no tap-detection API is claimed.
- Fix the incoming CoAP request-filter JNI signatures to match the installed
  transport; add ABI regression tests for active native constructors.
- Add bounded, opt-in secure protocol-event observation. Startup/sync and
  wrist-presence events verified on hardware; wrist-tap detection remains open.
- Add a fixed read-only resource-access probe without exposing response bodies.
  Device-info access succeeds; alarms, live activity and sync status are denied
  in the tested bootstrap session.

## 0.1.1

- Add bounded haptic command dispatch with expiry, duplicate suppression,
  rate limiting, and no automatic retry of ambiguous device failures.
- Guard transport ownership across Flutter engines in the same process.
- Add bounded CPU wake-lock handling to the example headless service.
- Verify one controlled screen-off haptic with physical user confirmation and
  simulated duplicate suppression; deep-idle/restart reliability remains open.
- Add research-only battery-resource access and selected raw-field decoding;
  bootstrap GET access verified, units/percentage scale not yet claimed.
- Update installation instructions for the published 0.1.0 package and describe
  the broader Bluetooth API beyond haptics.
- Add user-started, headless read/haptic tests to the Android example and
  document background integration limitations. Headless reads and release-mode
  haptics verified on Pixel 7 Pro; user physically confirmed the pulses.
- Include the full Apache-2.0 license for the adapted JNI bindings.
- Add Dart dispatcher regression tests and native lease/protobuf tests to CI.

## 0.1.0

- Add opt-in, local-only diagnostic BLE event monitoring (not tap detection).
- Preserve JNI binding names in minified Android builds and allow bounded
  haptic recovery requests to finish before reporting an operation failure.
- Add read-only device information, BLE service inventory, and link diagnostics.
- Add standard heart-rate discovery, verified readings, continuous streaming,
  and read cancellation. Google Health heart-rate sharing must be active.
- Add direct Android BLE discovery for an already-paired Fitbit Air.
- Add bounded haptic command with best-effort restoration and verification.
- Add typed read/set intensity controls and a verified single-pulse toggle.
- Load the compatible native transport from a certificate-pinned, installed
  Google Health APK without redistributing its binary or reading private data.
- Include adapted Apache-2.0 Golden Gate JNI-facing Kotlin bindings.
- Add a demo app covering every supported operation and a typed Dart API.
