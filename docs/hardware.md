# Pebble Time 2 (obelix): fit, flash layout, flashing and recovery

What we know from building for `obelix@pvt`, from the source of PebbleOS and
the stock bootloader, and from the dev watch. Read this before flashing a
watch.

## The watch

PebbleOS calls the board `obelix@pvt` and the platform `emery`.

| | |
|---|---|
| Chip | SiFli SF32LB52J: Cortex-M33-class core with FPU, 240 MHz. A second core runs the Bluetooth controller, reached through a mailbox. |
| Memory | 512 KiB SRAM, external RAM (off by default), 32 MiB flash that code runs from |
| Display | 200×228, 64 colours, memory-in-pixel, touch (CST816) |
| Sensors | LSM6DSO motion, MMC5603NJ magnetometer, W1160 light, GH3x2x heart rate |
| Other | 4 buttons, AW86225 vibration, microphone, speaker, nPM1300 power and charging |

## Seen on the dev watch

Installing while SandOS runs works, into slot 1 and back into slot 0. It takes
about as long as through the recovery firmware (not timed).

First flash, 2026-12-28, `main` without Bluetooth:

- It installs through the Pebble app and boots. All four buttons work, apps
  open and close.
- **Torn frames, black turning red** (stopwatch): `SandOS.Display` drew into the
  framebuffer during a flush, while the display driver holds the pixels
  converted in place. Fixed, and gone on the watch. The emulator's
  display converts nothing, so it does not show this;
  `elixir/sand_os/test/display_test.exs` checks the rule instead.
- **No touch**: nothing turned the touchscreen on (`pbl_touch_enable`). Fixed,
  and works on the watch.
- **The clock showed UTC**: the RTC keeps UTC, and without the phone nothing
  gave the time zone. The offset is now kept across reboots, and the Hardware
  test app can set it.

Second flash, the same day, with the Hardware test app
(`elixir/apps/devtools/lib/hardware_test.ex`), which tries each part:

- Backlight, vibration, touch and the battery readings work.
- **Shakes counted up without end**, each lighting the backlight: the motion
  sensor's threshold was left at 0. `firmware/boards/obelix.conf` now has
  stock's default, and shakes work on the watch.
- Battery current, as the charger measures it: 0.2 to 7 mA with the watch
  idle, up to 98 mA with the backlight on (60 %). Measuring wakes the CPU, so
  a light load reads several mA high.
- **The SoC never went into deep sleep**: `CONFIG_CPU_IDLE` was off, and the
  console's receiver would have kept it awake. Both changed, and the
  backlight lowered to stock's 45 %. On the watch since: it wakes as it
  should, and was in deep sleep 88.8 % of the time since boot, use included
  (the Hardware test app's Battery page).
- **The watch never charged under our firmware**: the charger driver starts
  with charging off, and the firmware has to turn it on
  (`pbl_charger_enable`). `sandos_power` now does at boot, and the watch
  charges.
- **The battery percentage was wrong**: it came from the voltage alone, with a
  curve that ends at 4200 mV, while this battery charges to 4350. It fell too
  fast, and jumped to 100 % when a charger was connected. It now comes from
  the fuel gauge library PebbleOS's own firmware uses (`bindings/gauge.c`),
  and no longer jumps on the watch.
- A night on a desk took about 160 mV, by the battery's model some 16 % in
  12 hours: roughly 2 mA, where stock expects 0.13. The Bluetooth core kept
  waking the chip; fixed on 2026-12-29 ([notes](notes/2026-12-29.md)), with
  the battery life still to be measured.
- The battery voltage moves with the load: 4100 mV, later 4169 mV with no
  charge in between. Compare readings taken with the backlight off.

## Building for the watch

```shell
. tools/env.sh
tools/build-avm.sh watch Watch elixir/watch
cd $PEBBLEOS_BASE
pbl configure -b $SANDOS_ROOT/build/obelix_watch --board obelix@pvt \
    $SANDOS_ROOT/firmware -DSANDOS_AVM=$SANDOS_ROOT/build/avm/watch.avm
pbl build -b $SANDOS_ROOT/build/obelix_watch
```

The output is `build/obelix_watch/pebbleos.hex`: one image for firmware slot
0, with the stock bootloader's header. `images.yaml` lists only that file, and
it has to stay that way (see [Hazards](#hazards)).

`firmware/boards/obelix.conf` and `obelix.overlay` make the build match how
PebbleOS's own firmware is built for this watch: the stock 32 MiB layout,
PBLBOOT, the watchdog, touch. PebbleOS left the bootloader to the application
(`CONFIG_BOOT_PBLBOOT` in `pebble/subsys/boot`), so ours is
`CONFIG_SANDOS_PBLBOOT`: `firmware/Kconfig` links for a slot after the 4 KiB
header the way `pebble/apps/common/Kconfig` does, and `firmware/CMakeLists.txt` adds the
header (`pbl_app_image`) to `pebbleos.raw.bin` without building the
bootloader image. The boot bits are a word of the retained memory, at byte 8
(BKP2R) as PBLBOOT keeps them.

## Does it fit?

| | Used | Available |
|---|---|---|
| Flash (slot 0) | 1,344 KB | 3,068 KB |
| of which the system pack | 595 KB | |
| of which fonts | 142 KB | |
| Static RAM (data, bss, stacks) | 92 KB | 511 KB SRAM |
| Kernel heap | | 101 KB (PebbleOS uses at most 128 KiB) |
| VM heap | | 320 KiB, at the end of SRAM |

The 511 KB excludes the last 1 KiB of SRAM, which holds the mailbox buffers
to the Bluetooth core; the VM heap ends just below them.

There is room. Two caveats:

- **Bluetooth takes RAM.** With it (2026-12-28) static RAM is 92 KB and the
  kernel heap is 101 KB, which also holds the 45.6 KB framebuffer. In the
  emulator, connected to a phone, NimBLE added next to nothing to the kernel
  heap at run time: its pools are static. The real controller's driver is
  only in the obelix build, so its use is still to be measured: opening the
  System app prints the kernel heap and every thread's stack on the console.
- **External RAM.** The SF32LB52 on obelix has HyperRAM (PSRAM), which
  PebbleOS exposes as the `EXTRAM` device (`pbl/drivers/ram.h`). The kernel
  only uses it for its scratch heap when `CONFIG_SCRATCH_HEAP_SHARED=n`; by
  default it stays off. `qemu_pebble/m33` has a 16 MiB one too. Moving the VM heap
  there would give Erlang processes megabytes instead of 320 KiB, and give
  SRAM back to the kernel and Bluetooth. The cost is power: the memory has to
  stay powered (in its retention state during deep sleep) for as long as the
  VM runs. Its size is read from the chip at boot. This can be prototyped in
  the emulator; the power cost needs hardware.

## Flash layout

The stock layout (PebbleOS's `pebble/apps/normal/boards/flash-32m.dtsi`, copied into
`firmware/boards/obelix.overlay`), with what each partition is to us:

| Offset | Size | Partition | Use |
|---|---|---|---|
| 0x0000000 | 64 KiB | `ptable` | Boot ROM flash table and **factory calibration data**. Never write. |
| 0x0010000 | 64 KiB | `bootloader` | pblboot. Never write. |
| 0x0020000 | 3 MiB | `firmware-slot-0` | **Our firmware**, from the recovery firmware or from slot 1 |
| 0x0320000 | 3 MiB | `firmware-slot-1` | **Our firmware**, installed while slot 0 ran; or stock's |
| 0x0620000 | 2 MiB | `system-resources-bank-0` | Stock system resources. Not used by us (fonts are in our image), but written with an update that brings them. |
| 0x0820000 | 2 MiB | `system-resources-bank-1` | Same |
| 0x0a20000 | 576 KiB | `safe-firmware` | Recovery firmware (PRF). Never write. |
| 0x0ab0000 | 20.6 MiB | `filesystem` | PFS: our settings and installed app packs |
| 0x1f40000 | 512 KiB | `cd` | Stock |
| 0x1fcf000 … | | `debug-db`, `mfg-results`, `mfg-battery-state`, `tzinfo`, `shared-prf-storage` | Stock. Never write. |
| 0x1ffe000 | 4 KiB | `mfg-info` | Factory data. Never write. |

Flash is memory-mapped at 0x12000000, so slot 0 runs from 0x12021000 (after a
4 KiB header).

**Running installed packs in place.** PFS can't map a file into memory, and its
files need not be contiguous, so packs on PFS have to be copied to RAM, as they
are now. To run them from flash, they need a raw region we manage ourselves.
The candidate is `system-resources-bank-1`: 2 MiB, memory-mapped and unused by
our firmware. The open point is whether stock firmware or PRF, after a return
to stock, uses or checks bank 1 and what it does with our data there. Bank 0 is
the one stock firmware reads first. A firmware reinstall from the phone
rewrites the resources, which suggests it recovers, but that's unconfirmed.
Ask Core Devices, or test it on the dev watch. Until then, packs stay on PFS
and run from RAM. External RAM (above) would make that much cheaper.

**PFS is shared with stock firmware.** Our settings and `Elixir.*.avm` files
live in the same file system that stock PebbleOS uses. After a return to stock,
our files are left behind. Stock firmware should ignore files it doesn't know,
but that's untested. A factory reset from stock firmware wipes them.

## The stock bootloader

The bootloader is [pblboot](https://github.com/coredevices/pblboot) v0.9.21
(`pt2-bootloader.hex` in PebbleOS). What it does, from its source:

- **Slot choice.** A slot is valid if its header magic is `0x96F3B83D`, the
  header is 28 bytes and the CRC32 of the image matches. There's no
  signature. If both slots are valid, it boots the one with the higher
  64-bit priority (ties go to slot 0). With one valid slot, it boots that
  one. With none, it boots PRF.
- **Priority.** PebbleOS's tooling stamps release builds in band `0x01` and
  dev builds in band `0x80` with the build time. Our build is a dev build, so
  in slot 0 it wins over any release in slot 1, and the newest dev build wins.
- **Boot bits** live in RTC backup register 2, which survives resets.
  - **Reset-loop counter (bits 11–13).** Incremented on every boot. On the 8th
    boot without the firmware clearing it, the bootloader panics and waits
    for a button. It doesn't fall back to anything.
  - **`SOFTWARE_FAILURE_OCCURRED` (bit 9).** Set by the firmware before a
    crash reset. Each one counts a strike, and the 4th starts PRF.
  - **`FW_STABLE` (bit 14).** Clears the strikes, if it is set at the next boot.
  - **`FORCE_PRF` (bit 17).** Starts PRF on the next boot.
- **PRF erases the firmware.** Not the bootloader's doing, but it follows any
  way into PRF: PRF invalidates both slots each time it starts
  (`pebble/apps/common/core/init.c`), to force a reinstall. Rebooting out of
  PRF comes back to PRF. The filesystem is left alone. Seen on the dev
  watch: stock had to be reinstalled after Back+Select+Up.
- **Buttons.** Holding **Back + Up + Select** (not Down) for **5 seconds** in
  the bootloader starts PRF. This doesn't depend on our firmware at all. In the
  bootloader's panic screen, any button reboots.
- **Watchdog.** The bootloader starts a 10 s hardware watchdog and doesn't stop
  it before jumping to the firmware. PebbleOS's watchdog driver takes it over
  (`CONFIG_WATCHDOG`, on in our obelix build).
- **Battery.** Below 3.3 V without USB power, it refuses to boot.

### What our firmware does about it

`firmware/src/boot_bits.c`, the same handshake as PebbleOS's own firmware:

- At boot, clear the reset-loop counter and log the boot bits
  (`sandos: boot bits 0x...`).
- After 15 minutes up, set `FW_STABLE` and clear the strikes. A crash clears
  `FW_STABLE`, so without the second, crashes weeks apart would add up.
- After an install, clear the strikes: they were the other firmware's.
- On any kernel panic, CPU fault, `abort()`, or the VM exiting with an error,
  set `SOFTWARE_FAILURE_OCCURRED`. So a firmware that keeps crashing ends up
  in PRF after four tries, instead of looping.
- At the boot after the 3rd crash, go back to the previous build, which an
  install leaves in the other slot (`src/fallback.c`): set the priority in our
  own image header to 0, clear the strikes, reboot. The bootloader then starts
  the other slot. Clearing bits needs no erase, and our image stays valid, so
  there is always one to start. A build with priority 0 has given up, and is not
  gone back to: if the previous one keeps crashing as well, PRF starts after its
  4th crash. The previous build shows a notification, and logs the crash. This
  doesn't help a build that crashes before `main()`, or that only the hardware
  watchdog ends. `tools/fallback-check.py` checks it in the emulator, which
  counts strikes as the bootloader does. Seen on the dev watch too, with a build
  that crashes on purpose (`tools/pt2/flash-sandos.sh --crashing`).
- `sandos_sys:reboot(:recovery)` sets `FORCE_PRF` and reboots. `SandOS.Phone`
  calls it when the phone sends Reset with the PRF command (endpoint 2003,
  `0xFF`), which is how the phone app gets a watch into PRF before installing
  a firmware. `sandos_sys:reboot(:normal)` serves the plain Reset command.
- The reset keys, as in stock firmware but below the VM (`src/reset_keys.c`,
  in the button and tick ISRs): Back+Select held 5 s reboots, with Up held
  too it sets `FORCE_PRF` first. They work however wedged Erlang is, and
  need no Bluetooth. `tools/reset-keys-check.sh` checks them in the emulator.

`tools/pp-reset.py` checks the PRF request end to end in the emulator: the
emulator has no bootloader, so the firmware boots again and reports the bit as
it found it.

```shell
CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 45 &
tools/pp-reset.py        # PASS: FORCE_PRF set across the reboot
```

## Flashing a dev watch

The procedure, the tools (`tools/pt2/`) and the rehearsal to do on stock
firmware before the first flash are in [flashing.md](flashing.md). In short:
through the Pebble app's Developer Connection, as a bundle for both slots that
PRF or the running SandOS writes, guarded by checks on the bundle and on the watch's identity.

A programmer (pblprog_sifli on the mainboard's B2B connector, PebbleOS
`docs/programmers/pblprog_sifli.md`) would be the fallback if PRF itself
ever broke. It means opening the watch, and `pbl run` with it writes every
image of the build: use `--image app` only.

## Getting back to stock

| Situation | Way back |
|---|---|
| Our firmware runs, or hangs with the buttons alive | Back+Select+Up held 5 s (our reset keys) reboots into PRF. Then `tools/pt2/restore-stock.py`. |
| Our firmware crash-loops | After 3 crashes the previous build starts, if there is one in the other slot. Otherwise the bootloader starts PRF after the 4th. |
| Our firmware hangs without crashing | The hardware watchdog resets it; hold Back+Up+Select while it boots for PRF. Or hold Back ~10 s to restart it. Seen on the dev watch with stock: it restarts by itself and does not stay off. PebbleOS's `reset_keys.c` puts this in the PMIC (~8-11 s), so it should work with the firmware hung; not tried that way. |
| Bootloader panic screen (reset-loop limit) | Any button reboots. Then Back+Up+Select for PRF. |
| PRF itself broken | Programmer only. We never write `safe-firmware`, so this shouldn't happen. |

## Hazards

- **Never flash `ftab.hex`.** On SF32LB boards, PebbleOS generates a boot ROM
  flash table that points at the first image of the build. Stock firmware
  builds include the bootloader, so their table points at it. Ours doesn't,
  so the table would point the boot ROM straight at our slot. That bypasses
  pblboot, and with it slot choice, PRF, the button combo and phone updates.
  It's also written into `ptable`, which holds factory calibration data.
  `firmware/boards/obelix.conf` sets `CONFIG_SF32LB_FTAB=n`, so the build
  doesn't produce it, and `tools/pt2/make-bundle.py` refuses a build that
  does, or whose `images.yaml` lists more than `pebbleos.hex`.
- **Never write `bootloader`, `safe-firmware`, `ptable`, `mfg-*`,
  `shared-prf-storage`.** Plain `pbl run` for stock firmware also writes the
  bootloader. For ours, use `--image app`, or the phone.
- **A build runs from its own slot only** (`-DCONFIG_FIRMWARE_SLOT=1` for
  slot 1). PRF always writes slot 0; a running firmware may only write the
  other one. `firmware/bindings/sandos_fw_flash.c` refuses an image linked for
  another address.
- **Low battery.** Below 3.3 V the bootloader won't boot. Charge before
  flashing.
- **Licensing.** Don't publish built images yet: see
  [licensing.md](licensing.md). The emulator goes without Nordic's fuel gauge
  library, whose licence allows use only with a Nordic chip.
