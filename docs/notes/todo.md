# To do

What to do next, in order. What it is all for is in
[design.md](../design.md#goals). A finished item is ticked and moves to
Done with its commit and date; what we learned goes on that day's page.

## Now

To see on the watch, as they come up. All of it is on `main`.

- [ ] Low battery: warnings at 10 % and 5 %; at 4 % only the time, with touch
      and shake off, until it is on the charger. An alarm still rings then.
- [ ] An alarm on chosen days rings on those only.
- [ ] The phone's calendar is at the right times, all-day events too.
- [ ] A reminder pops up on time, and Up brings it back in 10 minutes.
- [ ] iPhone notifications still come after a full day. After a night they do.
- [ ] With Share System Notifications turned off on the iPhone (Settings >
      Bluetooth > (i)), the watch says so once.
- [ ] Touch: nothing happens by accident, under a sleeve or with a wet hand. On
      the watchface it does nothing.
- [ ] The battery percentage falls evenly over a day.
      [Details](#battery-percentage)
- [ ] The loading screen: colours, whether the sand runs smoothly, and how long
      it stays.
- [ ] Restarts: an alarm set for the next minute, and Restart (Power app) so that
      the watch is down when it is due: it rings once the watch is back. A
      message sent while the watch is off is in Notifications after it is on
      and connected again.
- [ ] Last of all, Erase all data: the settings are back to what they were at
      first, the phone must pair again, and SandOS stays. Then pair from the
      Bluetooth screen, which closes once the phone is paired.

## Later

- [ ] Count a hang that the hardware watchdog ends as a crash too, for going back
      to the previous build. First see on the watch that it is told apart from
      other restarts.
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

- [x] Icons, in one colour.
- [ ] Bitmaps in many colours.
- [ ] Animations and transitions between screens.
- [ ] The common UI parts: scrolling text, action menu, option list, dialogs,
      number picker, progress. We have a list menu, a time picker, and a header
      with a status bar.
- [x] Popups that queue by priority and return to what was open.
- [ ] Wake up at a set time for alarms, reminders and apps, also after a
      reboot.
- [x] Notifications, pins, reminders and alarms outlast a restart. After a crash
      of the firmware, what came in the last 2 seconds (notifications: 5) is
      lost; the phone does not send a pin again.
- [ ] The rest of BlobDB: we take notifications, pins, reminders, weather
      and the settings of an iPhone's apps. Also apps, preferences, contacts,
      app glances and settings; and all of BlobDB2, by which the watch sends
      its own changes to the phone: we only tell of new apps.
- [ ] After Erase all data, does the phone send everything again (pins, weather,
      apps' settings)? Stock says in its versions that it lost its data; we don't.
- [ ] Report the capabilities we have to the phone; we report the weather app
      only.
- [x] Emoji, and text in Cyrillic, Greek and all Latin letters
      ([architecture.md](../architecture.md#text)).
- [ ] Not planned, for the room or the work they take: Chinese, Japanese and
      Korean, Arabic and Hebrew, language packs, other languages for the watch
      itself.

### Phone and notifications

- [x] **iPhone notifications (ANCS)**, see
      [architecture.md](../architecture.md#iphone-notifications).
- [x] Notice when iOS stops sending although connected: ask every 15 minutes
      whether the service answers, subscribe again after 6 hours of silence.
- [x] With an iPhone: clear a notification on the phone too, answer and decline
      calls.
- [ ] Actions on a notification of other phones: dismiss, reply, mute an app.
      Needs the timeline action endpoint.
- [ ] Canned, emoji and dictated replies.
- [x] Notifications: when they came, clear all, closing by themselves, kept
      across reboots.
- [x] Notifications have the icon and colour of their app, for the apps
      PebbleOS knows.
- [x] An iPhone's apps as chosen in the Pebble app: muted, filtered, their icon,
      colour and vibration.
- [ ] Draw the rest of PebbleOS's icons the Pebble app offers for an app: sports,
      travel, events. Until then the app keeps its own.
- [ ] Mute an app from the watch.
- [ ] Notifications as stock shows them: images, grouping by sender.
- [ ] Phone calls of other phones: who calls, accept, decline.
- [ ] Hands-free calls over Bluetooth Classic, with sound on the watch, and the
      phone's contacts.
- [x] Tell the phone our battery level, and vibrate when the phone has been gone
      for 25 seconds.
- [ ] Our own watchfaces and apps in the phone app: listing, ordering and
      starting them.
- [x] Screenshots for the phone app and `pebble screenshot`.
- [ ] Endpoints for the phone app's tools: app logs, remote input. Not system
      logs, core dumps or data logging: the app passes those on to Core Devices
      ([architecture.md](../architecture.md#crashes)).

### Apps

We have a launcher, notifications, Bluetooth, four watchfaces, and three apps
that are not among stock's: stopwatch, system information, Jira.

- [ ] **Settings.** Its parts are [below](#settings).
- [x] **Music** of an iPhone (AMS): what plays, play/pause, skip, volume.
- [ ] Music of other phones, by the Pebble protocol's music endpoint.
- [x] **Alarms:** once, every day, weekdays, weekends; snooze.
- [x] Alarms on chosen days.
- [ ] The smart alarm, and an alarm tone.
- [x] **Timeline,** future and past, with pins and reminders.
- [ ] Timeline: icons, colours and layouts (weather, sports), actions, and a peek
      at what is next on the watchface (Quick View).
- [x] **Weather,** from the phone: now, today and tomorrow for each place.
- [ ] Weather by the hour and for a week (records of version 4).
- [x] **Watchfaces:** a chooser of its own, showing each as it looks.
- [ ] **Send Text.**
- [ ] Watchfaces like stock's TicToc and Kickstart, without the health data.
- [x] Battery on the watchface: when low, always or never.
- [ ] Launcher: app glances, the order chosen on the phone.
- [x] Quick launch: hold or press a button on the watchface to open an app, with
      its setup.
- [ ] Toggles for quick launch: quiet time, airplane mode, backlight, wake on
      motion, touch.

### Settings

- [x] The Settings app: 12/24 h, backlight brightness and time, light on shake,
      vibration strength.
- [ ] Date and time: set by hand or by the phone, time zone. We keep
      the zone's offset only, so summer time changes when the phone says so.
- [ ] Notifications: which ones to allow, text size, timeout, style.
- [ ] Sounds and vibrations: a pattern per kind, speaker volume and
      mute, hourly notice.
- [x] Quiet time: by hand and every day between two times.
- [ ] Quiet time: other hours at weekends, during calendar events, a mark on the
      watchface, who may interrupt.
- [ ] Display: wake on touch, text size,
      orientation (left-handed), touch.
- [ ] Themes: accent colour, dark mode and its schedule.
- [ ] Timeline.
- [x] Restart, shut down, erase all data (the Power app).
- [ ] System: information, motion sensitivity, stand-by, legal notices.

### Hardware and system

- [x] Light sensor: no backlight in daylight.
- [ ] Backlight brightness that follows the light around.
- [ ] Speaker: alarm tones and notification sounds.
- [ ] Microphone: dictation through the phone.
- [ ] Stock's vibration patterns.
- [ ] Compass, with calibration.
- [ ] Airplane mode.
- [x] Low battery: a warning at 10 and 5 %, and at 4 % the bare low-power
      watchface.
- [ ] Doing less while the watch lies still.
- [x] Crashes kept on the watch. Not sent to the phone, unlike stock
      ([architecture.md](../architecture.md#crashes)).
- [x] Touch in lists and notifications: scrolling, taps, a swipe to go back.
- [ ] Touch elsewhere, with haptics.
- [ ] Battery life of at least 7 days.

### Out of scope

Decided on 2026-12-29, see [design.md](../design.md#out-of-scope). To look at
again later.

- Health: steps, sleep, heart rate, SpO2, workouts, and stock's Health and
  Workout apps.
- Running existing Pebble apps and watchfaces, C and JavaScript.

## Done

- [x] Battery drain: two nights at 3 % each (2026-12-31).
      [Details](#battery-drain)
- [x] An hour connected to the phone, then a night (2026-12-31)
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

Fixed: with the sleep fix a night took 12 mV and 3 % on a desk
([2026-12-29](2026-12-29.md)), and 10 mV and 3 % connected and worn
([2026-12-30](2026-12-30.md)). Before it:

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

- The gauge assumes 200 µA for the idle watch (`CONFIG_SANDOS_IDLE_CURRENT_UA`).
  It was 2000, from before the drain was fixed. Two nights took 12 mV in 10 h
  42 min and 10 mV in 10 h 10 min: at some 0.1 % per mV (162 mV were 16 % with
  the fault) and 188 mAh, 0.21 and 0.18 mA. The voltage is read in steps of 4 or
  5 mV, so this is good to about 0.1 mA. The 3 % the gauge showed each time was
  with the old value.

- The charger's readings look somewhat high: 4389 mV against a 4350 mV limit,
  and about 220 mA against 190 mA. Measurement error is a guess.

### Bluetooth

Works on the watch with the Pebble iOS app, which accepts our firmware
once it gets the case's colour, the running app, the recovery firmware's
version and our slot. A night connected took 3 %. Open: whether the app starts
updates by itself with automatic updates on: it should not, by its source.
