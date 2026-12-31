# Flashing the dev Pebble Time 2

How to put our firmware on the dev watch and take it off again, without a
programmer, through the Pebble app on the iPhone. Background (flash layout,
bootloader, hazards) is in [hardware.md](hardware.md). With a new watch, start
with the rehearsal in [Before the first flash](#before-the-first-flash).

**Never on the primary watch.** It is paired with the same iPhone. Turn its
Bluetooth off (Airplane Mode on the watch) for every session below, and the
tools refuse any watch but the recorded dev watch anyway.

## How it works

A firmware goes on the watch the way the Pebble app installs any update.
The tools send it a bundle (`.pbz`, firmware and system resources) over the
app's Developer Connection, a websocket on the phone's port 9000 that also
reaches the watch. From there it goes one of two ways:

- **While SandOS runs.** The bundle has our firmware twice, linked for each
  slot, and the app sends the one for the slot that is not running. The watch
  shows how far it is, checks what is in flash, and only at the end writes the
  image header that lets the bootloader start it, one step above the priority of
  the running one. If anything goes wrong before that, the watch goes on as
  it was. The old firmware stays in its slot, but the bootloader takes it only
  if the new one is damaged, not if it crashes.
- **Through the recovery firmware (PRF)**, from any other firmware: the app
  reboots the watch into PRF, which writes slot 0. PRF erases both slots as it
  starts, so from then on the watch has no other firmware until an install
  finishes: a reboot just comes back to PRF.

`install.py` asks the watch whether it takes updates. A SandOS from before
2026-12-31 does not, and would leave the app waiting forever, so it gets a
bundle for slot 0 only, for which the app uses PRF. `--recovery` does the same
for any. `pbl run` is not used: it refuses a
firmware without its own resource pack, and with a programmer it would also
write the bootloader.

| Tool | Writes the watch? | Does |
|---|---|---|
| `tools/pt2/identify.py` | no | Shows the watch the app is connected to; `--save` records it as the dev watch (`~/.config/sandos/dev-watch.json`) |
| `tools/pt2/check-bundle.py` | no | Checks a `.pbz` the way the bootloader and PRF will see it |
| `tools/pt2/flash-sandos.sh` | yes, at the end | Builds our firmware, bundles it, checks it, installs it |
| `tools/pt2/restore-stock.py` | through the app | Takes the watch back to stock firmware from PRF |
| `tools/pt2/install.py` | yes | The guarded install the two above use |
| `tools/pt2/fake-phone.py` | no | Stands in for the app in front of the emulator, to test the tools |

Before anything is sent, `install.py` checks that:

- the bundle is a normal firmware for slot 0 and `obelix_pvt`, with system
  resources (PRF completes an update only with both), and in ours another for
  slot 1;
- each image has a valid PBLBOOT header and CRC (magic `0x96F3B83D`, image at
  4096) and its reset vector is Thumb code in its slot (from `0x12021000` or
  `0x12321000`), so it is not linked for the other slot or another board;
- the watch the app is connected to has the recorded serial and Bluetooth
  address;
- its running and recovery firmware are for the bundle's hardware revision
  (`hardware_platform` and `recovery_platform`: 18 is `obelix@pvt`, 22 is
  `obelix@pvt2`, which has another display panel). The watch reports what its
  firmware was built for, not what the hardware is: a pvt2 watch running a
  pvt build would pass;
- you type the last 4 characters of that serial.

`make-bundle.py`, run by `flash-sandos.sh`, also refuses a firmware build
that isn't configured for its slot (`CONFIG_SANDOS_PBLBOOT`, the slot, header at
4096), has the boot ROM flash table on, lists more than our image in
`images.yaml`, keeps the boot bits anywhere but BKP2R, or lacks the
watchdog, reboot on VM exit or the reset keys.

## Ways out of our firmware

Our firmware has Bluetooth, but it has only run against the emulator's
virtual phones. Don't count on it for the way out. Every way out below starts
on the watch:

| Situation | Way out |
|---|---|
| Runs, or hangs with the buttons alive | **Back + Select + Up held 5 s**: reboot into PRF (our reset keys, `firmware/src/reset_keys.c`, below the VM). Back + Select alone: plain reboot. |
| Crashes at boot | After 3 crashes the previous build starts, if it is in the other slot (`firmware/src/fallback.c`). Otherwise the bootloader starts PRF after the 4th |
| Hangs | The hardware watchdog resets it; then hold **Back + Up + Select** while it boots, 5 s, for PRF (the bootloader's, firmware-independent) |
| Anything else | **Hold Back ~10 s**: the watch restarts, with no help from the firmware as far as we know. Let go, then at once use the bootloader combination |
| PRF on screen (a QR code) | `tools/pt2/restore-stock.py`: the app installs official firmware |

The reset keys are checked in the emulator by `tools/reset-keys-check.sh`.
QEMU cannot hold buttons, so the check holds them from inside with
`sandos_debug:button/2`.

## Before the first flash

Do these once, on stock firmware, before our firmware goes near the watch.
They prove the way back, and they test the tools on a firmware that the
app can still talk to.

1. **Charge** the dev watch fully. The bootloader won't boot below 3.3 V.
2. **Primary watch**: turn on Airplane Mode on it.
3. **Pair the dev watch** with the Pebble app and let the app update it to
   the latest official firmware. Update the app itself too.
4. **Developer Connection**: turn it on in the app. It shows the phone's
   address, `PHONE_IP` below. Keep the app in the foreground while tools
   run, with the laptop on the same Wi-Fi.
5. **Record the dev watch**:

   ```shell
   . tools/env.sh
   tools/pt2/identify.py --address PHONE_IP --save
   ```

   Note what it shows: the stock version, the recovery firmware's version,
   which slot it runs from.
6. **Rehearse the escapes on stock** (stock has the same reset keys).
   **Every start of PRF erases the installed firmware**, both slots, so the
   ones that end in PRF come last, and each needs a reinstall (step 7):
   - Back + Select (no Up) held 5 s: a plain reboot. Stock comes back to the
     app list, not the watchface: it always starts there.
   - Back held ~10 s: it restarts by itself, like Back + Select.
   - **With the watch on, Back + Select + Up held 5 s: it reboots into PRF**,
     which shows a QR code and the watch's name. Let go when the screen goes
     blank. This is the main way out, and our firmware has the same keys.
     Do step 7 now.
   - The bootloader's own way into PRF, the backup for a firmware that hangs:
     reboot with Back + Select, let go when the screen goes blank, then at
     once hold Back + Up + Select 5 s. If stock starts instead, you were too
     late: try again. Letting go in between matters, since Back held ~10 s in
     all restarts the watch again. Then step 7 again.

   In PRF, don't hold Down: for 5 s it is a factory reset, which also erases
   settings, apps and pairings. Select for 5 s only switches between the
   watch's name and PRF's version.
7. **Rehearse the way back**, from PRF:

   ```shell
   tools/pt2/restore-stock.py --address PHONE_IP
   ```

   When it asks for Back + Select + Up, skip that if the QR code is already
   showing. It waits for the dev watch in PRF, then for the app's update to
   finish. This is exactly how you will leave our firmware. If the app does
   not offer an update to a watch in PRF, stop here: we need another way back
   first.
8. **Rehearse the install path** with a firmware that has Bluetooth: stock
   PebbleOS built from source, the same build our bundle takes its
   resources from (`flash-sandos.sh --build-only` makes it):

   ```shell
   tools/pt2/install.py --address PHONE_IP build/obelix_stock/normal_obelix_pvt_*_slot0.pbz
   ```

   This proves the app installs bundles from the Developer Connection on
   iOS, and goes through PRF to slot 0. That build has a dev boot priority,
   so afterwards **do step 7 again** to put an official release back:
   otherwise later official updates would not boot.

## Flashing our firmware

```shell
. tools/env.sh
tools/pt2/flash-sandos.sh --address PHONE_IP --dry-run   # everything but sending
tools/pt2/flash-sandos.sh --address PHONE_IP
```

It builds the system pack and the firmware for `obelix@pvt`, for each slot, builds stock
PebbleOS of the same commit for the resources, bundles and checks, asks the
watch who it is, and has you confirm. The app then installs, as described in
[How it works](#how-it-works). It may not report a result. Look at the watch: it
should show the watchface. Log output goes nowhere without a programmer.

### Bluetooth, the first time

- **Pairing.** Stock's pairing with the phone is on the filesystem we share,
  so the phone may connect by itself. The launcher's Bluetooth app shows
  whether it did.
- If it doesn't connect: forget the watch in the iPhone's Bluetooth settings,
  open the Bluetooth app on the watch (it lets a phone pair while open), and
  pair from the Pebble app. Compare the codes, then press Up.
- After pairing again, the recovery firmware and stock may still hold the old
  pairing. Forget the watch on the phone once more when going back.
- **Updates.** We report PebbleOS's version with `-sandos` at the end, and
  which slot we run from. By its source (2026-12-29), the app may still offer
  an update to official firmware, but leaves starting it to you, even with
  automatic updates on: a release over a build like ours has to go through
  PRF. Decline it unless you want stock back. Builds before that date did not
  report the slot: the app could start an update by itself, which failed with
  "Failed to parse manifest" and left the watch as it was.
  After an install the app compares the version in the bundle with the one the
  watch reports, and uses PRF from then on when they differ: `make-bundle.py`
  puts in what our firmware will report.
- If Bluetooth keeps the watch from staying up, it is a crash loop: see the
  table above.

`flash-sandos.sh --build-only` stops after the checked bundle, with no
phone needed.

## Going back to stock

```shell
tools/pt2/restore-stock.py --address PHONE_IP
```

Hold Back + Select + Up for 5 s when it asks. With an official bundle file
instead of the app's update: `--bundle FILE`. It refuses dev builds, which
get a boot priority above every release (see step 8).

Our settings and installed packs stay on the watch's filesystem (PFS),
which stock shares. A factory reset from stock settings clears them.

## Testing the tools without a watch

`fake-phone.py` plays the app's Developer Connection in front of the
emulator. It relays the Pebble protocol and acknowledges installs without
doing anything:

```shell
export PT2_IDENTITY=/tmp/dev-watch.json        # keep the real record out of it
CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 120 &
tools/pt2/fake-phone.py localhost:23456 &
tools/pt2/identify.py --address localhost --save
tools/pt2/install.py --address localhost --dry-run build/obelix_watch/normal_obelix_pvt_sandos-*.pbz
```

It passes the emulator off as an `obelix@pvt`. With `FAKE_HW_PLATFORM=22` it
is an `obelix@pvt2`, and `install.py` must refuse.
