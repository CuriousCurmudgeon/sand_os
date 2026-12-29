# To do

What to do next, in order. The milestones and their goals are in
[SPEC.md](../../SPEC.md#5-milestones). A finished item is ticked and moves to
Done with its commit and date; what we learned goes on that day's page.

## Now

- [ ] **Confirm the battery drain is fixed.** 16 minutes at 99.5 % deep sleep;
      wanted: a night on the desk, off the charger, and the voltage before and
      after.
      [Details](#battery-drain)
- [ ] **Check the battery percentage** on the watch: that it falls evenly over
      a day. It reached 100 % on the charger, without jumping.
      [Details](#battery-percentage)
- [ ] **Bluetooth on the watch's radio.** Branch `bluetooth` is rebased and
      built: flash it, pair with the phone app. [Details](#bluetooth)
- [ ] Look at the loading screen on the watch: colours, whether
      the sand runs smoothly, and how long it stays.

## Next

- [ ] Install over Bluetooth from our own firmware, without going through the
      recovery firmware first.
- [ ] Measure what Bluetooth costs in power.
- [ ] Notifications from the phone, for a full day (M8).
- [ ] Lower `CONFIG_SANDOS_IDLE_CURRENT_UA` once the drain is fixed.
- [ ] Make the `tools/pt2` scripts give up with a message when the phone does
      not answer, instead of hanging.
- [ ] Show the battery on the watchface (M5).
- [ ] **Buttons go dead if `SandOS.Input` restarts**, and the screen freezes if
      `SandOS.Display` does. Found by reading, not reproduced yet.
      [Details](#focus-lost-on-restart)

## Later

- [ ] Scroll the app list by touch.
- [ ] Rehearse the bootloader's own way into recovery (Back + Up + Select while
      booting) on the watch.
- [ ] Run app packs from flash instead of loading them into RAM (SPEC Q1).
- [ ] Light sensor: backlight only when it is dark (M5).
- [ ] Alarms, music control, quiet time (M10).
- [ ] Battery life of at least 7 days (M10).
- [ ] Send our AtomVM changes upstream
      ([atomvm-patches.md](../atomvm-patches.md)).
- [ ] Before giving anyone a build: the licences of the fonts and of the
      nonfree parts ([hardware.md](../hardware.md#hazards)).

## Done

- [x] Charge the battery (`5dbc5dd`, 2026-12-29)
- [x] Hourly sleep log (`a8c8fbd`, 2026-12-29)
- [x] Deep sleep (`72e9c93`, 2026-12-28)
- [x] Shake threshold, time zone kept across reboots (`e986423`, 2026-12-28)
- [x] Torn frames and touch; hardware test app (`45f78f7`, 2026-12-28)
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

Works in the emulator; never tried on the watch's radio. Open: whether the
official app accepts our firmware (SPEC Q3).

### Focus lost on restart

`SandOS.Supervisor` is `one_for_one`, so a crashed `SandOS.Input` restarts
alone, with `focus: nil`. Only `to_front/2` in `SandOS.Apps` sets the focus,
and nothing calls it then: buttons light the watch up and do nothing else.
`SandOS.Display` restarts with `owner: nil` in the same way, and ignores the
frames of the app in front.

- It lasts until something else calls `to_front/2`, such as the app in front
  crashing. Holding Back + Select still reboots (`firmware/src/reset_keys.c`).
- To reproduce: kill `SandOS.Input` in the emulator with an app open, then
  press Select. The same for `SandOS.Display`.
