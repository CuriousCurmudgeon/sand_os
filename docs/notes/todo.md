# To do

What to do next, in order. What it is all for is in
[design.md](../design.md#goals). A finished item is ticked and moves to
Done with its commit and date; what we learned goes on that day's page.

## Now

- [ ] **Confirm the battery drain is fixed.** 16 minutes at 99.5 % deep sleep;
      wanted: a night on the desk, off the charger, and the voltage before and
      after.
      [Details](#battery-drain)
- [ ] **Check the battery percentage** on the watch: that it falls evenly over
      a day. It reached 100 % on the charger, without jumping.
      [Details](#battery-percentage)
- [ ] **An hour connected to the phone, then a night:** the Sleep log and the
      battery's voltage. [Details](#bluetooth)
- [ ] Look at the loading screen on the watch: colours, whether
      the sand runs smoothly, and how long it stays.

## Next

- [ ] Install over Bluetooth from our own firmware, without going through the
      recovery firmware first.
- [ ] Notifications from the phone, for a full day. From an iPhone
      see [Parity](#phone-and-notifications).
- [ ] Lower `CONFIG_SANDOS_IDLE_CURRENT_UA` once the drain is fixed.

## Later

- [ ] Scroll the app list by touch.
- [ ] Rehearse the bootloader's own way into recovery (Back + Up + Select while
      booting) on the watch.
- [ ] Run app packs from flash instead of loading them into RAM
      ([hardware.md](../hardware.md#flash-layout)).
- [ ] Tell Core Devices about the project, with the font question and what we
      found in PebbleOS.
- [ ] Send our AtomVM changes upstream
      ([atomvm-patches.md](../atomvm-patches.md)).
- [ ] Before giving anyone a build: replace the fonts with openly licensed
      ones, also in the resource pack, or get a clear answer about them, and ship the notices
      ([licensing.md](../licensing.md)).

## Parity with stock PebbleOS

What stock has on a Pebble Time 2 and we don't, from its source at `70b6c051b`
(its app registry, settings menus, services and `obelix.conf`) against ours on
2026-12-29. Demo and factory apps are left out. Groups are in a suggested
order: the first one is what most of the others need.

### Groundwork

- [ ] Draw bitmaps and icons; the canvas has only shapes and text.
- [ ] Animations and transitions between screens.
- [ ] The common UI parts: status bar, scrolling text, action menu, option
      list, dialogs, number and time pickers, progress. We have a list menu.
- [x] Popups that queue by priority and return to what was open.
- [ ] Wake up at a set time for alarms, reminders and apps, also after a
      reboot.
- [ ] Keep more data in flash: notifications, pins, alarms.
- [ ] The rest of BlobDB: we take notifications, pins and reminders. Also apps,
      weather, iOS notification settings, preferences, contacts,
      app glances and settings; and BlobDB2, by which the watch sends
      its own changes to the phone.
- [ ] Report the capabilities we have to the phone; we report the weather app
      only.
- [ ] Emoji and non-Latin text, languages and language packs.

### Phone and notifications

- [ ] **iPhone notifications (ANCS)** on the watch. They work in the emulator,
      see [architecture.md](../architecture.md#iphone-notifications). To see
      with a real iPhone: that it asks to share notifications, or shows the
      switch, for a watch paired before; calls; a day of use, and the battery.
- [x] Notice when iOS stops sending although connected: ask every 15 minutes
      whether the service answers, subscribe again after 6 hours of silence. To
      confirm on the watch, over a day.
- [x] With an iPhone: clear a notification on the phone too, answer and decline
      calls. To confirm on the watch.
- [ ] Actions on a notification of other phones: dismiss, reply, mute an app.
      Needs the timeline action endpoint.
- [ ] Canned, emoji and dictated replies.
- [x] Notifications: when they came, clear all, closing by themselves, kept
      across reboots. To confirm on the watch.
- [ ] Notifications as stock shows them: app icons and colours, images,
      grouping by sender.
- [ ] Phone calls of other phones: who calls, accept, decline.
- [ ] Hands-free calls over Bluetooth Classic, with sound on the watch, and the
      phone's contacts.
- [x] Tell the phone our battery level, and vibrate when the phone has been gone
      for 25 seconds. To confirm on the watch.
- [ ] Our own watchfaces and apps in the phone app: listing, ordering and
      starting them.
- [x] Screenshots for the phone app and `pebble screenshot`. To confirm on the
      watch.
- [ ] Endpoints for the phone app's tools: app and system logs,
      getting files (core dumps), data logging, remote input.

### Apps

We have a launcher, notifications, Bluetooth, four watchfaces, and three apps
that are not among stock's: stopwatch, system information, Jira.

- [ ] **Settings.** Its parts are [below](#settings).
- [x] **Music** of an iPhone (AMS): what plays, play/pause, skip, volume. To
      confirm on the watch.
- [ ] Music of other phones, by the Pebble protocol's music endpoint.
- [x] **Alarms:** once, every day, weekdays, weekends; snooze. To confirm on the
      watch.
- [x] Alarms on chosen days. To confirm on the watch.
- [ ] The smart alarm, and an alarm tone.
- [x] **Timeline,** future and past, with pins and reminders. To confirm with
      the phone app's calendar.
- [ ] Timeline: icons, colours and layouts (weather, sports), actions, and a peek
      at what is next on the watchface (Quick View).
- [x] **Weather,** from the phone: now, today and tomorrow for each place. To
      confirm that the phone app sends it.
- [ ] Weather by the hour and for a week (records of version 4).
- [x] **Watchfaces:** a chooser of its own, showing each as it looks.
- [ ] **Send Text.**
- [ ] Watchfaces like stock's TicToc and Kickstart, without the health data.
- [x] Battery on the watchface: when low, always or never. To confirm on the
      watch.
- [ ] Launcher: icons, app glances, the order chosen on the phone.
- [x] Quick launch: hold or press a button on the watchface to open an app, with
      its setup. To confirm on the watch.
- [ ] Toggles for quick launch: quiet time, airplane mode, backlight, wake on
      motion, touch.

### Settings

- [x] The Settings app: 12/24 h, backlight brightness and time, light on shake,
      vibration strength. To confirm on the watch.
- [ ] Date and time: set by hand or by the phone, time zone. We keep
      the zone's offset only, so summer time changes when the phone says so.
- [ ] Notifications: which ones to allow, text size, timeout, style.
- [ ] Sounds and vibrations: a pattern per kind, speaker volume and
      mute, hourly notice.
- [x] Quiet time: by hand and every day between two times. To confirm on the
      watch.
- [ ] Quiet time: other hours at weekends, during calendar events, a mark on the
      watchface, who may interrupt.
- [ ] Display: wake on touch, text size,
      orientation (left-handed), touch.
- [ ] Themes: accent colour, dark mode and its schedule.
- [ ] Timeline.
- [x] Restart, shut down, erase all data (the Power app). To confirm on the
      watch.
- [ ] System: information, motion sensitivity, stand-by, legal notices.

### Hardware and system

- [x] Light sensor: no backlight in daylight. To confirm on the watch.
- [ ] Backlight brightness that follows the light around.
- [ ] Speaker: alarm tones and notification sounds.
- [ ] Microphone: dictation through the phone.
- [ ] Vibration strength and stock's patterns.
- [ ] Compass, with calibration.
- [ ] Airplane mode.
- [x] Low battery: a warning at 10 and 5 %, and at 4 % the bare low-power
      watchface. To confirm on the watch.
- [ ] Doing less while the watch lies still.
- [ ] Crashes: core dumps kept and sent to the phone.
- [x] Touch in lists and notifications: scrolling, taps, a swipe to go back. To
      confirm on the watch.
- [ ] Touch elsewhere, with haptics.
- [ ] Battery life of at least 7 days.

### Out of scope

Decided on 2026-12-29, see [design.md](../design.md#out-of-scope). To look at
again later.

- Health: steps, sleep, heart rate, SpO2, workouts, and stock's Health and
  Workout apps.
- Running existing Pebble apps and watchfaces, C and JavaScript.

## Done

- [x] A service that crashes and restarts keeps its subscribers, and the app in
      front its buttons and screen (2026-12-29)
- [x] The `tools/pt2` scripts give up with a message when the phone does not
      answer (2026-12-29)
- [x] Pebble iOS app connects, sets the clock, and reconnects after the
      phone's Bluetooth was off, out of range, and after a reboot (`6ce6248`,
      2026-12-29)
- [x] Charge the battery (`062003a`, 2026-12-29)
- [x] Hourly sleep log (`0674e55`, 2026-12-29)
- [x] Deep sleep (`4bcc750`, 2026-12-28)
- [x] Shake threshold, time zone kept across reboots (`627892d`, 2026-12-28)
- [x] Torn frames and touch; hardware test app (`3b36606`, 2026-12-28)
- [x] First flash of the dev watch (2026-12-28)

## Details

### Battery drain

A night on a desk on the watchface took about 16 % in 12 hours by the
battery's model: roughly 2 mA, where stock expects 0.13 mA. The watch was in
deep sleep only about 92 % of that time.

- Ruled out: our Elixir code (the emulator's watchface is awake about 0.05 %),
  redrawing the screen, wearing the watch (it was on a desk). Touch and shake
  detection made no difference in the sleep test, which showed 99.8 % deep
  sleep: but that was 5 minutes on another page, not hours on the watchface.
- The Sleep log: a wake-up source of the SoC's always-on block is stuck on, so
  deep sleep ended as soon as it began: the Bluetooth core's wake-up request.
  We now wait for it to end ([2026-12-29](2026-12-29.md)).
- Not tried: a build without Bluetooth, whose halted Bluetooth core cannot end
  a request. It may need clearing at boot.
- To report to PebbleOS: it enters deep sleep with a wake-up source pending.
- If deep sleep stays near 99 % and the voltage still falls fast, some part
  draws power while the watch sleeps.

### Battery percentage

It no longer jumps when the charger is connected.

- The charger's readings look somewhat high: 4389 mV against a 4350 mV limit,
  and about 220 mA against 190 mA. Measurement error is a guess.

### Bluetooth

Works on the watch with the Pebble iOS app, which accepts our firmware
once it gets the case's colour, the running app, the recovery firmware's
version and our slot. Open: what it costs in power, and whether the app starts
updates by itself with automatic updates on: it should not, by its source.
