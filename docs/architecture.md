# Architecture

What exists, how the pieces connect, and where to look. The goals, and the
reasons for the design, are in [design.md](design.md).

```
┌─────────────────────────── Elixir (elixir/) ─────────────────────────────────┐
│ watch/          the image: Watch.start/0 → SandOS.run(watchface:, apps: ...) │
│ apps/           watchfaces (Clock.*), Stopwatch, SysInfo, CrashTest,         │
│                 HardwareTest, Jira (AppMessage, a port of jira_pebble's app) │
│ sand_os/        the system library                                           │
│   SandOS.Supervisor ─┬─ SandOS.Settings what the user can set                │
│                      ├─ SandOS.Time     wall clock, ticks, offset            │
│                      ├─ SandOS.Power    backlight, vibration, battery        │
│                      ├─ SandOS.Display  owns the canvas, paces flushes       │
│                      ├─ SandOS.Input    buttons/touch → focus; shake → light │
│                      ├─ SandOS.Notify   notifications, popup                 │
│                      ├─ SandOS.Ancs     an iPhone's own notifications        │
│                      ├─ SandOS.Alarm    alarms, snooze                       │
│                      ├─ SandOS.Timeline pins, reminders                      │
│                      ├─ SandOS.Phone    Pebble protocol endpoints (+ Codec)  │
│                      ├─ SandOS.Bluetooth  who may pair, pairing, its app     │
│                      ├─ SandOS.Status   what the status bar shows            │
│                      ├─ SandOS.Music    what plays on an iPhone              │
│                      └─ SandOS.Apps     watchface, one app in front, launcher│
├──────────────────── NIFs: Erlang modules implemented in C ───────────────────┤
│ firmware/bindings/  sandos_time  sandos_display  sandos_input  sandos_power  │
│                     sandos_storage  sandos_accel  sandos_pp  sandos_bt       │
│                     sandos_ancs  sandos_ams                                  │
│                     (+ sandos_sys, sandos_debug in platform/platform_nifs.c) │
├──────────────────── AtomVM "pebbleos" platform (firmware/platform/) ─────────┤
│ sys.c        sys_poll_events on a kernel msgq; sys_signal; time; NIF lookup  │
│ vm_heap.c    TLSF over RAM reserved at the end of SRAM (linker/vm_ram.ld)    │
│ main.c       boot: VM heap, RTC → wall clock, console input, bindings, run   │
│ boot_bits.c  handshake with the stock bootloader (docs/hardware.md)          │
├──────────────────── PebbleOS (third_party/pebbleos, unmodified) ─────────────┤
│ kernel, drivers (display, input, rtc, rng, backlight, vibe, charger, accel), │
│ subsys (bluetooth/NimBLE, pp + GATT and console transports, fs/PFS,          │
│ settings, console)                                                           │
└──────────────────────────────────────────────────────────────────────────────┘
```

## The loading screen

An hourglass with running sand, and the name. `sandos_display_init()` shows
it before the VM starts; the high priority work queue draws the frames while
the main thread loads; the first `sandos_display:render/1` stops it. If
nothing draws, it holds still after 10 s, so that the watch can sleep.

`tools/make-splash.py` draws the hourglass and makes from it the icon
(`art/`) and `firmware/assets/splash.bin`: the empty glass and the sand's
level in each frame. Change the drawing there and run it. The colours are the
display's 64.

## The event path

Everything that happens outside the VM's thread (interrupts, the system
work queue, the PP threads) reaches Elixir the same way:

1. The callback fills a `struct sandos_event` (`platform/pebbleos_sys.h`):
   a listener key, two words and a pointer. It posts it with
   `sys_post_event()`, which never blocks and works from interrupts.
2. The scheduler thread sleeps in `sys_poll_events()` on that queue, for at
   most the time to AtomVM's next timer. That's the idle path, so the SoC
   sleeps (`CONFIG_CPU_IDLE`). A UART that receives keeps the watch's SoC out
   of deep sleep, so only the emulator listens on the console.
3. It wakes, finds the `EventListener` registered for the key, and the
   listener's handler builds the Erlang message on the scheduler thread.

No binding touches VM state from another thread. Payloads that must outlive
the callback (PP messages) are copied to the kernel heap and freed by the
handler. `sys_signal()` (libAtomVM's wake-up) is collapsed to one pending
wakeup and skipped on the scheduler's own thread.

## Memory

| | |
|---|---|
| Kernel heap | PebbleOS's, at most 128 KiB (15-bit block sizes). Drivers, the framebuffer (45.6 KB), PP buffers. |
| VM heap | `CONFIG_SANDOS_VM_HEAP_SIZE` (320 KiB) at the end of SRAM, TLSF. All of libAtomVM's allocations: their `malloc` family and `strdup` are renamed to `sandos_*` in the archives with objcopy (`cmake/atomvm.cmake`). |
| Code | Firmware, libAtomVM and the system AVM pack in flash; the pack is used in place (`src/avm_blob.S`). |

`erlang:system_info(sandos_vm_heap | sandos_kernel_heap | sandos_events)` reports
usage. `CONFIG_SANDOS_VM_HEAP_TRACE=y` records each allocation's caller, and
`sandos_debug:heap_trace_dump/1` lists the live ones. That found the libAtomVM
leaks fixed in our [AtomVM branch](atomvm-patches.md).

Each app process gets a heap limit (`use SandOS.App, heap_kib: 64`). An app
that exceeds it dies of `out_of_memory`; the watch goes back to the
watchface.

## Bindings

Each binding is an Erlang module whose functions are NIFs, listed once in
`bindings/bindings.c`. Their docs are at the top of each file.

| Module | What |
|---|---|
| `sandos_time` | `start_ticks/1`, `stop_ticks/1` (wall-clock boundaries from `pbl_wallclock_work`), `utc_ms/0`, `set_utc/1` (also the RTC) |
| `sandos_display` | `render/1` (command list), `flush/0` (async, dirty rows), `info/0`, `text_width/2`, `text_fit/3`, `font_height/1`. PebbleOS's PBF fonts, read in place; see [Text](#text). Icons: shapes in one colour, with soft edges. |
| `sandos_input` | buttons, touch, gestures → `{sandos_input, ...}` |
| `sandos_power` | `backlight/1`, `vibe/1` (0..100), `battery/0`, `charge/0` (percent, from Nordic's fuel gauge library on the watch), `asleep/0` (deep sleep since boot), `idle_times/0` (each idle state since boot), `wakes/0` (what ended deep sleep, how often and for how long), charger plug events |
| `sandos_storage` | key-value settings on PFS, kept across reboots; whole files (`write_file/2`, `read_file/1`, `delete_file/1`) for app packs |
| `sandos_accel` | shake and double-tap detection |
| `sandos_fw` | A firmware from the phone, into the slot that is not running: `begin/2`, `write/1`, `commit/1`, `finish/0`, `abort/0`. The image header is written last. `SandOS.Phone.Update` drives it. |
| `sandos_pp` | Pebble protocol: forwarded endpoints → `{sandos_pp, Endpoint, Payload}`, `send/2`, `send_bulk/2` for one message of many, session open/close. Holds a backlog until `SandOS.Phone` subscribes. |
| `sandos_bt` | Bluetooth state, pairing requests and answers, forgetting the phone (see [Bluetooth](#bluetooth)) |
| `sandos_ancs` | An iPhone's own notifications: events, and requests for what they say (see [iPhone notifications](#iphone-notifications)) |
| `sandos_ams` | What plays on an iPhone (Apple Media Service), and commands for it. `SandOS.Music` listens only while the Music app is open |
| `sandos_sys` | `board/0`, `hw_platform/0`, `serial/0`, `os_version/0`, `crc32_legacy/1`, `reboot/1` (`normal` or `recovery`), `power_off/0`, `boot_bits/0`, `build/0`, `last_crash/0` (see [Crashes](#crashes)) |

PebbleOS's `settings`, `pp` and Bluetooth headers clash with AtomVM's `list.h`, so
those bindings are split. The `*_flash.c` / `*_link.c` file sees only
PebbleOS, the NIF file only AtomVM, and a small C interface sits between.

## Bluetooth

`bindings/sandos_bt_link.c` does what PebbleOS's own Bluetooth service does,
which an out-of-tree application cannot use. It starts NimBLE on the
protocol's main thread, advertises as "Pebble XXXX" with the pairing service
phone apps look for, and opens the Pebble protocol (PPoGATT) once the link is
encrypted with the paired phone. From there messages reach `SandOS.Phone` as
they do from the console. If Bluetooth doesn't start, the watch runs without.

`SandOS.Bluetooth` decides who may pair. The watch keeps one phone. With none,
any phone can find it. With one, others are turned away unless the Bluetooth
app is open, and then the new phone replaces the old one. The user compares a
six-digit code and accepts with Up (`SandOS.Bluetooth.Pairing`). LE Secure
Connections with that comparison is the only kind of pairing accepted.

![Pairing and the Bluetooth app](images/bluetooth.png)

### iPhone notifications

iOS gives its notifications to a paired watch itself, through the Apple
Notification Center Service (ANCS): the Pebble app has no part in it but for
what the user chooses there for each app.
PebbleOS's ANCS client talks to it, `bindings/sandos_ancs_link.c` only carries,
and `SandOS.Ancs` decides. The phone announces a notification by number; the
watch then asks what it says, and once per app what the app is called, one
request at a time. The result goes to `SandOS.Notify`, like any other.

- A silent notification is listed without popping up. One changed on the phone
  changes in place, one cleared there goes, and its popup closes.
- Every 15 minutes the watch checks that iOS still answers. If not, or after 6
  hours without news, it subscribes again.
- On connecting, iOS announces everything it has again. The watch takes only
  what came while it was away.
- iOS sends the notifications of all apps. What the user chose in the Pebble app
  (muted always, on some days or until a time, text filters, icon, colour,
  vibration) comes over BlobDB, is kept by `SandOS.Notify.Prefs`, and those
  muted or filtered are left out.
- That list has the apps the watch told the phone of. It tells of an app when it
  sends its first notification, dated 1970, as the phone lets the newer one win:
  what the user chose must never lose to it.
- Select on a notification clears it on the phone too. A call has a screen of
  its own (`SandOS.Notify.Call`): Up answers and Down declines, on the phone.
- If the user does not share notifications with the watch, it says once how to
  turn that on.

### Testing it

The emulator has no radio. By default a fake controller lets the stack start
and nothing connect. A build with `-DCONFIG_NIMBLE_HCI_DRIVER=y` talks to a
controller on QEMU's fourth serial port instead, which `tools/bt-check.py`
provides, along with the phones:

```shell
. tools/env.sh && cd $PEBBLEOS_BASE
pbl configure -b $SANDOS_ROOT/build/qemu_bt --board qemu_pebble/m33 $SANDOS_ROOT/firmware \
  -DSANDOS_AVM=$SANDOS_ROOT/build/avm/watch.avm -DCONFIG_NIMBLE_HCI_DRIVER=y
pbl build -b $SANDOS_ROOT/build/qemu_bt
$SANDOS_ROOT/tools/bt-check.py
```

## Apps

`SandOS.App` is a behaviour: `init/1`, `render/1` (pure: state → canvas
commands), `handle_input/2`, `handle_info/2`. `SandOS.App.Server` runs one
per process and redraws after every state change. `SandOS.Display` only
accepts frames from the owner, which `SandOS.Apps` sets.

A popup is an app with `popup: priority`: it comes up over what is open, which
runs on unseen and is there again when the popup closes. A popup waits under
more important ones.

`SandOS.UI.Header` draws the top of a screen: the status bar (time, battery,
quiet time, phone away) and a title; menus have it by themselves.
`SandOS.Status` keeps what the bar shows where `render/1` can read it without
asking another process, and has the open app draw again when it changes.

Icons are drawn in `art/icons` (SVG). `tools/make-icons.py` makes from them the
shapes in `elixir/sand_os/icons`, which `SandOS.UI.Icon` takes in when it is
compiled: they stay in flash. `icon: name` gives an app its own in the launcher.
`SandOS.Notify.Look` has the icon and colour of a notification's app: by its id
from an iPhone, by the number of PebbleOS's icon from the Pebble app.

## Installed apps

An app pack holds one mix project's own modules, entry module first and
flagged as the start module, and is named after it (`Elixir.MyFace.avm`).
It arrives over Put Bytes as a file object (`SandOS.Phone.PutBytes`, with
Pebble's legacy CRC). `SandOS.Installer` saves it on PFS, loads it with
`atomvm:add_avm_pack_binary` and gets the entry module from
`atomvm:get_start_beam`. `SandOS.Apps` adds it to the launcher, and installed
packs load again at boot. A loaded pack currently lives in the VM heap.

## Text

`firmware/bindings/text.c` turns UTF-8 into glyphs. A character comes from the
font an app asks for; if that lacks it, from a second one, then from the emoji.

- **PebbleOS's Gothic** has Latin letters for western and part of central
  Europe.
- **Our second fonts** go with Gothic in each size: Cyrillic, Greek, the other
  Latin letters (Vietnamese too), arrows, mathematics, shapes. The build makes
  them (`tools/make-text-fonts.py`) from Fira Sans Condensed and Noto Sans SC.
  About 200 KB.
- **PebbleOS's emoji**, 1394 in colour, in four sizes. About 360 KB. Of one joined
  from several (a family) the first is shown, without skin colours; a flag is
  its country's letters.

Anything else is a box. Left out on purpose:

- **Chinese, Japanese, Korean:** the 6763 characters of simplified Chinese alone
  take 240 to 650 KB in each size.
- **Arabic and Hebrew:** they run from right to left, and Arabic letters join.
- **Language packs and other languages for the watch itself:** stock's phone app
  sends packs with fonts and translations. We would have to translate our own
  texts, and to keep the packs in flash.

## Why a notification did not pop up

Hardware test > Notify log shows the last steps an iPhone's notifications took
(`SandOS.Notify.Log`): what was decided (`alert`, or `quiet`: only listed), how
old it was, whether the iPhone told of it as an `earlier` or a `silent` one, and
what opened and closed the popup.

## Crashes

`SandOS.CrashLog` keeps the last eight in flash. Hardware test > Crashes shows
them: what crashed, the kind of error, where, in which build, and when.

- **Apps and services.** AtomVM prints a process that dies of an error to the
  console. `platform/crash_hook.c` is linked into that and tells the log, with
  the stack trace. Killing a process (`:kill`) isn't an error and isn't logged.
- **The firmware.** `src/crash.c` keeps the kind of crash and two code addresses
  in the RTC's backup registers 3 and 4, which survive the reset (RAM doesn't).
  The next boot takes them and clears them. It covers CPU faults, panics,
  `abort()`, the VM stopping with an error, and threads the task watchdog finds
  stuck. After a reset by the hardware watchdog only that much is known. A crash
  before the log runs, or of another build, is lost, except the last one of a
  build that gave up: the one that takes over logs it
  ([hardware.md](hardware.md#what-our-firmware-does-about-it)).
  `tools/crash-where.sh BUILD ADDRESS...` finds the code.

**They never reach Pebble.** Stock hands its crashes to the Pebble app, which
uploads them to Core Devices, and a bug report filed in the app asks the watch
for its logs and core dump. SandOS answers none of that, on purpose: don't add
the log dump (2002), data logging (6778) or get bytes (9000) endpoints for it.
Nor does it write where stock keeps its reboot reason (backup registers 5 to 8)
or core dumps, which a stock firmware installed later would report. Fetching the log over the
Developer Connection doesn't work either: the app drops messages of a type it
doesn't know.

The log has no values, only the kind of error: they may be what a notification
says.

## Tests and tools

| Command | Checks |
|---|---|
| `(cd elixir/sand_os && mix test)` | Pure modules on the host BEAM: codecs (against libpebble2 vectors), menu, battery curve, time; `SandOS.Display` never draws during a flush. `elixir/apps/devtools` has tests too |
| `tools/run-erlang-tests.sh` | AtomVM's own erlang_tests on `qemu_pebble/m33`, with a VM heap leak check per test |
| `tools/run-elixir.sh PlatformCheck elixir/examples/platform_check 60` | Timers, cross-thread ticks, 10,000 processes back to the heap baseline, event queue |
| `tools/run-elixir.sh Watch elixir/watch 10` | The watch, headless. `SHOTS="3 5"` screenshots, `KEYS="4:select 5:touch=20,30"` presses buttons and touches, `KEEP_FLASH=1` keeps settings. |
| `CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 30 &` then `tools/pp-check.py` | Plays the phone with libpebble2 over the console: ping, versions, time, a notification, a screenshot, the timeline, the weather |
| `tools/fw-check.py [build/qemu_watch [BUNDLE]]` | Updates the firmware as the phone app does: bad images refused, a good one whole in the other slot, and to be started only once complete |
| `tools/bt-check.py` (build above) | Bluetooth with virtual phones (Bumble): pairing accepted and refused, the bond across a reboot, strangers turned away, forgetting, PPoGATT hosted by either side, dropped links, an iPhone's notifications, and the stack left in every thread |
| pp-check's emulator, then `tools/jira-phone.py` | Plays the Jira app's phone side over AppMessage with a made-up sprint (`elixir/apps/jira`, a port of jira_pebble's watch app) |
| Same, then `tools/pp-reset.py` | The phone's "reset into recovery" sets the bootloader's FORCE_PRF bit across a reboot |
| `tools/alarm-check.py` | Sets an alarm with the buttons: it rings, stays in front of a notification, snoozes, and rings again after a reboot |
| `tools/pt2/check-timeouts.py` | The flashing tools give up, saying why, when the phone or the watch does not answer |
| `tools/fallback-check.py` | A build that keeps crashing makes way for the one in the other slot, but only for one that can start and has not given up itself; crashes far apart don't add up |
| `tools/text-check.sh` | Which characters there are, that what cannot be seen takes no room, and that cutting and wrapping leave emoji whole; leaves pictures (`elixir/examples/text_check`) |
| `tools/keep-check.sh` | Pins, notifications, reminders and an alarm outlast restarts, and damaged data in flash does not keep the watch from starting (`elixir/examples/keep_check`) |
| `tools/crash-check.sh` | Crashes an app, also by its memory limit, and then the firmware in three ways: each must be in the crash log after the reboot, without values, and its addresses lead to the code (`elixir/examples/crash_check`) |
| `tools/restart-check.sh` | Kills each service in turn with an app open: the app, buttons, ticks and drawing must go on (`elixir/examples/restart_check`) |
| `tools/reset-keys-check.sh` | The reset keys: Back+Select held 3 s does nothing, 6 s reboots, with Up into recovery (held from inside with `sandos_debug:button/2`) |
| `tools/screenshots.py` | Not a check: takes the README's screenshots again, after the UI changes |
| `tools/pt2/flash-sandos.sh --build-only` | Builds the Pebble Time 2 firmware and bundle, and runs every check `tools/pt2` does before a flash (docs/flashing.md) |
| `tools/pt2/fake-phone.py` | Plays the Pebble app's Developer Connection in front of the emulator, to test the `tools/pt2` scripts |
| `tools/sandos-app.sh DIR Module` then `tools/sandos-install.py build/apps/Elixir.Module.avm` | Builds and installs an app over Put Bytes |
