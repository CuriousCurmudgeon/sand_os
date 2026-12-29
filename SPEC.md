# SandOS: an Elixir watch OS for the Pebble Time 2

Status: draft · Started 2026-11-27 · M0–M2 done; M4–M8 working in the
emulator (see README.md and docs/architecture.md); M3 waits for a dev watch

Language: **Elixir** is the system language (decided 2026-11-27). Erlang
appears only where AtomVM itself is written in it (`estdlib`, `eavmlib`).

## 1. Goal

Build a watch firmware for the Pebble Time 2 whose whole user-facing system
is written in Elixir, running on
[AtomVM](https://github.com/atomvm/AtomVM):

- the UI;
- the launcher;
- watchfaces and apps;
- services such as time, notifications, settings and the phone link.

Underneath, it uses PebbleOS's kernel, drivers and subsystems, which already
support this hardware.

In PebbleOS terms, this project is a new **application** that replaces
`pebble/`, the stock watch firmware. It does not fork the OS. PebbleOS
describes itself this way:

> PebbleOS is a general purpose RTOS … what runs on top of it is an
> application … The Pebble watch firmware under `pebble/` is one such
> application. (`../pebbleos/docs/architecture/index.md`)

### Success looks like

1. The watch boots straight into AtomVM. An Elixir supervision tree owns
   display, input, power, time and Bluetooth.
2. Watchfaces and apps are Elixir OTP-style applications, each a `mix`
   project. They install without reflashing, and they crash and restart without taking the
   watch down.
3. The official Pebble phone app connects: time sync, then notifications.
4. Idle battery life is in the same range as stock firmware: days to weeks,
   not hours.
5. A developer can go from a `mix` project to a running watchface in one
   command.

### Non-goals

- Running existing Pebble C, Alloy or JavaScript apps and watchfaces.
- Reimplementing the stock UI pixel for pixel, or health tracking (at
  least until after the milestones below).
- Changing PebbleOS's kernel or drivers, except for small changes we can
  send upstream.
- Other watches. Gabbro (Pebble Round 2, same SoC family) is a natural
  second target once Emery works.

## 2. Why this approach

| Option | Verdict |
|---|---|
| AtomVM as an app inside the stock firmware | Works, but capped at a 132 KiB app RAM slice, inside PebbleOS's app model. This was the previous plan. |
| **AtomVM as the application on PebbleOS's kernel and drivers** | **Chosen.** Maintained drivers for every part of this watch, the Bluetooth stack and the phone protocol come for free. The BEAM gets most of the 512 KiB. |
| AtomVM on Zephyr (`pt2` board) | Zephyr's board has SoC-level drivers only: no display, touch, sensors or PMIC. It is marked "not actively maintained". |
| Bare metal | Rewrites everything PebbleOS already provides. No benefit. |

## 3. Facts this design rests on

Source checkouts sit next to this repo:

- `../pebbleos`: coredevices/PebbleOS @ `94e3d98`
- `../atomvm`: atomvm/AtomVM `main` @ `3a9ea46`, plus branch `pr2389` (the Zephyr port, a useful reference for porting to an RTOS)

Both are shallow clones. Before real work, run `git fetch --unshallow`.

### 3.1 Hardware (board `obelix@pvt`, platform `emery`)

| | |
|---|---|
| SoC | SiFli SF32LB52J. Armv8-M (Cortex-M33-class) core with FPU, 240 MHz. BLE controller on a separate LCPU, reached over HCI through a mailbox. |
| SRAM | 512 KiB |
| PSRAM | On-package HyperRAM (`extram` role). Powered on demand by the RAM driver. |
| Flash | GD25Q256E, 32 MiB QSPI NOR, run in place (XIP) |
| Display | 200×228, 64-colour JDI memory-in-pixel (static image draws ~no power), touch (CST816) |
| Other | 4 buttons, LSM6DSO IMU, MMC5603NJ magnetometer, W1160 light sensor, AW86225 haptics, PDM mic, speaker, GH3x2x heart-rate sensor, nPM1300 PMIC |
| Flashing | `sftool`/`probe-rs` over the debug UART, or `pbl run -r phone` over Bluetooth through the recovery firmware (PRF) |

### 3.2 What PebbleOS gives an application

Applications are built **out of tree**. A directory with a `CMakeLists.txt`
that calls `find_package(PebbleOS REQUIRED HINTS $ENV{PEBBLEOS_BASE})` and
provides `main()` is enough, built with
`pbl configure --board <board> <app-dir>`
(`../pebbleos/docs/development/build_system/applications.md`).

What we reuse, and the sample that shows each piece working:

| Layer | Path | What we use | Proof |
|---|---|---|---|
| Kernel | `kernel/` | threads, msgq, sem, poll, timers, work queues, MPU, power-managed idle | `samples/kernel` |
| Drivers | `drivers/` | display, touch, input, backlight, vibe, imu, mag, als, charger, battery, rtc, flash, ram, mic, speaker | `samples/drivers/*` |
| Bluetooth | `subsys/bluetooth`, `third_party/nimble` | NimBLE host + SiFli LCPU controller | `samples/third_party/nimble` |
| Pebble protocol | `subsys/pp` | sessions, transports (PPoGATT), endpoint dispatch | `samples/subsys/pp/gatt` (`obelix@pvt`) |
| Storage | `subsys/fs` (PFS), `subsys/settings` | files, key-value settings | `samples/subsys/fs`, `settings` |
| Input | `subsys/input` | buttons/touch event routing | `samples/subsys/input` |
| UI toolkit (optional) | `third_party/lvgl` (+ port) | widgets, text, layout on the display | `samples/third_party/lvgl/*` (`qemu_emery`) |
| Shell, logging, coredump | `subsys/shell`, `logging`, `coredump` | dev tooling | — |
| Simulation | boards `native_emery`, `qemu_pebble/m33` | host-native and QEMU builds of the watch | CI |

The Pebble protocol *endpoints* (version, time, BlobDB notifications, Put
Bytes, app install) live in `pebble/apps/common/services/` and `pebble/apps/common/core/`. Those
are what we reimplement in Elixir. The transport and session layers below
them we reuse.

### 3.3 AtomVM

- Documented minimum: about 128 KB RAM and 512 KB flash. It already runs on
  ARMv8-M (RP2350), STM32, ESP32 and others.
- Platform contract: `src/libAtomVM/sys.h`. The main functions are
  `sys_poll_events`, `sys_signal`, `sys_monotonic_time`, `sys_time`,
  `sys_open_avm_from_file`, `sys_load_module_from_file`, `sys_create_port`,
  `sys_get_info`, `sys_init_platform` and `sys_free_platform`. Plus
  platform NIFs and ports (`platform_nifs.c`, drivers) for anything
  hardware-specific.
- The scheduler blocks in `sys_poll_events(glb, timeout)` when every
  process is idle (`scheduler.c` ~L258). `sys_signal` wakes it from other
  threads.
- AVM packs are used in place, so code can run straight from memory-mapped
  flash with no RAM cost. The ESP32 port does exactly this with flash
  partitions.
- Elixir: code is compiled with the host `elixirc` (Elixir 1.19 / OTP 28 at
  M0) and runs on AtomVM as ordinary BEAM modules. The Elixir standard
  library on the device is AtomVM's `exavmlib`, a partial reimplementation
  (Kernel, Enum, List, Map, Keyword, GenServer, Supervisor, Process, IO,
  protocols…), not Elixir's own `elixir` app. Gaps at M1 include `String`,
  `Agent`, `Registry` and `Task`. Protocols must not be consolidated
  against the host's implementations.

## 4. Architecture

```
┌──────────────────── Elixir (AtomVM) ─────────────────────┐
│ SandOS.Supervisor (one_for_one)                          │
│  ├─ SandOS.Display   canvas owner, render pacing         │
│  ├─ SandOS.Input     buttons, touch → focused app        │
│  ├─ SandOS.Time      RTC, tick subscriptions, timezone   │
│  ├─ SandOS.Power     battery, charger, backlight, vibe   │
│  ├─ SandOS.Storage   settings + files                    │
│  ├─ SandOS.Phone     Pebble protocol endpoints (sup)     │
│  │    ├─ Endpoint.Version, .Time, .Ping, .BlobDB, …      │
│  ├─ SandOS.Notify    notification store + UI             │
│  └─ SandOS.Apps      app manager (sup): launcher,        │
│       watchface, one foreground app, background apps     │
├──────────────────── C: SandOS application ───────────────┤
│ main.c        boot AtomVM, mount code, start sandos      │
│ platform/     AtomVM "pebbleos" platform: sys.c on the   │
│               pbl kernel; atomics; NIF/port registry     │
│ bindings/     NIFs and ports onto drivers + subsystems   │
│               (display/gfx, input, rtc, pp, fs, …)       │
├──────────────────── PebbleOS (unmodified) ───────────────┤
│ subsys/ (bluetooth, pp, fs, settings, input, shell)      │
│ drivers/  ·  kernel/  ·  soc/sf32lb52x  ·  boards/obelix │
└──────────────────────────────────────────────────────────┘
```

### 4.1 Repo layout

```
sand_os/
├── SPEC.md
├── firmware/              PebbleOS application (out of tree)
│   ├── CMakeLists.txt     find_package(PebbleOS); builds libAtomVM from ../atomvm
│   ├── prj.conf           Kconfig: drivers, BT, PP, FS, stack sizes
│   ├── boards/            per-board conf/overlays (obelix, qemu_pebble_m33, native_emery)
│   ├── src/main.c
│   ├── platform/          AtomVM platform "pebbleos" (upstreamable to AtomVM)
│   └── bindings/          NIFs/ports
├── elixir/                mix projects
│   ├── sand_os/           the system: supervisors and services (SandOS.*)
│   ├── sand_os_ui/        drawing API, widgets, fonts (SandOS.UI.*)
│   ├── apps/              built-in launcher, watchfaces, settings app
│   └── examples/          small programs used as tests (hello, …)
├── tools/                 env, emulator runner, AVM pack builder, app installer
└── docs/
```

AtomVM is built from `../atomvm` by `firmware/CMakeLists.txt`, at first
with `add_subdirectory` on `src/libAtomVM`. If we need patches, we track
them as a branch in `../atomvm` and keep them upstreamable.

### 4.2 Boot

1. PebbleOS boots the kernel, drivers and logging, then calls our `main()`
   on the main thread.
2. `main()` sets up the AtomVM `GlobalContext`. It registers the system
   pack (`sand_os.avm`: AtomVM's `estdlib`, `eavmlib` and `exavmlib`, then
   `sand_os`, `sand_os_ui` and the built-in apps), memory-mapped from a flash
   partition, so code costs no RAM. It then spawns `SandOS.start/0`.
3. The main thread then runs the AtomVM scheduler for the rest of the
   watch's life.
4. If the VM dies, `main()` logs a coredump and reboots. The supervision
   tree should make that rare.

### 4.3 Event loop and threading

- **One scheduler thread** (the main thread). Single-core SoC, so
  `AVM_DISABLE_SMP`.
- **`sys_poll_events(timeout)`** waits on one kernel message queue
  (`pbl_msgq`), with the timeout from AtomVM's timer wheel. When it waits,
  the kernel's idle path runs, so the CPU sleeps. That is the power model.
- **Driver and subsystem callbacks** come from ISRs, work queues and the BT
  host thread. They never touch VM state directly: each posts a small
  event record (`{kind, target pid/port, payload}`) to the queue. The
  scheduler thread turns records into process messages. `sys_signal`
  posts a wakeup record.
- **Blocking work** (flash writes, BT setup) runs on kernel work queues and
  completes by message.
- **Timers.** The kernel can only wake for AtomVM's single nearest
  deadline, which `sys_poll_events` passes as its wait timeout. Tick
  services (second/minute) use the RTC or kernel timers and post events.
  They never poll.

### 4.4 Memory

| Region | Use |
|---|---|
| Flash `code` partition (XIP) | PebbleOS + drivers + libAtomVM + bindings (C) |
| Flash `sandos` partition (XIP, memory-mapped) | system AVM pack: AtomVM stdlibs + sandos + built-in apps |
| Flash `apps` partition (XIP, memory-mapped) | installed user app AVM packs, one slot each, used in place |
| Flash rest | PFS filesystem: settings, notifications, app data |
| SRAM 512 KiB | kernel + driver state, BT host buffers, framebuffer, **AtomVM heap (the rest)** |
| PSRAM | off by default. Optional: large transient buffers (images, LVGL draw buffers) through the scratch heap. Never the VM heap: keeping it powered costs battery. |

AtomVM allocates from a dedicated heap region, so VM growth can never
starve drivers (done at M1). `firmware/linker/vm_ram.ld` reserves
`CONFIG_SANDOS_VM_HEAP_SIZE` bytes at the end of SRAM and `platform/vm_heap.c`
runs TLSF over it. libAtomVM's `malloc` family is renamed to it in the
archive. The kernel heap could not have held the VM anyway: PebbleOS's heap
tops out at 128 KiB (15-bit block sizes).

**Target budget (to measure at M1/M3):**

| Item | Estimate |
|---|---|
| Kernel, drivers, stacks, logging | ~80 KiB |
| BT host (NimBLE) + PP buffers | ~60 KiB |
| Framebuffer (200×228, 8 bpp) | ~45 KiB |
| AtomVM VM state (atoms, modules, scheduler) | ~40 KiB |
| **Process heaps** | **~280 KiB** |

That is about twice the plan-1 budget for the VM alone, and Elixir owns
everything above the drivers.

### 4.5 Graphics

Two layers, both driven from Elixir by messages. Elixir code never runs
inside a render callback.

1. **Canvas (M4, required):** NIFs that draw on a framebuffer: fill/rect,
   line, circle/arc, blit bitmap, text. Text uses bitmap fonts packed in
   the system AVM pack or a resource region. `sandos_display` batches draw
   commands per frame and flushes the dirty regions to the memory-in-pixel
   display through `drivers/display`. Watchfaces use this.
2. **Widgets (M7, optional):** LVGL is already ported
   (`third_party/lvgl/port`). Elixir owns an LVGL object tree through a
   port: create, set, delete, events back as messages. Used for menus,
   lists and settings. If LVGL's RAM use or look doesn't suit the
   64-colour display, build small widgets in Elixir on the canvas instead.

Decision point at M4: prototype both for a list menu, compare RAM, code
size and redraw cost, then pick.

*Status (2026-11-28):* the canvas alone covers everything so far (menus,
text wrapping, two watchfaces), with `SandOS.UI.Menu` as an Elixir widget on
it. LVGL has not been needed. The recommendation is to stay with the canvas
and revisit only if an app needs real widgets.

### 4.6 Apps

- An app is a `mix` project, built into an AVM pack plus a manifest
  (`uuid`, name, `watchface | app`, entry module, icon, permissions).
- `SandOS.Apps` starts each app as its own supervised process tree, with a
  heap limit per process (`max_heap_size`). A crashing app is restarted or
  closed. It cannot crash the system.
- The foreground app gets input focus and the display. Watchfaces get no
  buttons, matching Pebble's rule.
- Install path, phase 1: build the app into the `apps` partition at flash
  time. Phase 2: install over the phone link (Put Bytes) into a free
  `apps` slot, with no reflash.

### 4.7 Phone link

- Reuse `subsys/bluetooth` and `subsys/pp`. Register PP endpoints from C
  that forward raw payloads to `SandOS.Phone`, which runs one GenServer per
  endpoint and encodes and decodes with Elixir binary pattern matching.
  The codecs are pure modules, so they also run under `mix test` on the
  host BEAM.
- Order, smallest useful first:
  1. Get the official phone app to stay connected: version, ping, phone
     app versions, time.
  2. Notifications (BlobDB): store, show, dismiss.
  3. Put Bytes + app install.
  4. Music control, AppMessage for app↔phone traffic.
- The exact set the phone app needs before it treats the watch as
  connected is open question Q3. Read
  `../pebbleos/pebble/apps/common/services/*` and the open-source phone app to find it.

### 4.8 Power

- Idle = AtomVM blocked in `sys_poll_events` → kernel idle → SoC deep sleep.
  The display holds its image at almost no cost.
- No busy loops anywhere. Every service is event-driven. Ticks come from
  the RTC.
- PSRAM stays off unless a transient buffer is in use.
- Measure with `pbl power measure` (lab supply) on every milestone from M3
  on. Compare against stock firmware showing a static watchface.

## 5. Milestones

Each milestone has an exit check that can be shown or demonstrated.

**M0: Baseline**
- Unshallow checkouts and install the toolchain.
- Build and run stock samples: `hello_world`,
  `third_party/lvgl/hello_world`, `subsys/pp/gatt` on `qemu_emery` (and
  `native_emery` where supported). Build AtomVM `generic_unix`.
- *Exit:* steps recorded in `docs/building.md`, and all of it runs.

**M1: AtomVM boots as a PebbleOS application**
- Write `firmware/` with `main.c`, libAtomVM built from `../atomvm`, and a
  minimal `pebbleos` platform: console output, monotonic time, malloc, and
  a blocking `sys_poll_events`. AVM pack embedded in the image.
- *Exit:* `Hello.start/0` prints on `qemu_emery`. Flash and RAM use
  recorded.

**M2: Platform completeness**
- Event queue design (§4.3), timers, `sys_signal` from other threads,
  memory-mapped AVM partitions, `erlang:system_info` keys, crash/coredump
  handling.
- Run AtomVM's test modules that fit (`tests/erlang_tests`, `libs/*`
  tests) on `qemu_emery`.
- *Exit:* test subset passes. 10,000-process spawn/GC stress test runs
  without leaks.

**M3: Real hardware**
- `obelix@pvt` flashed over the debug UART. Recovery firmware (PRF) and
  stock restore verified and documented first.
- *Exit:* M2 tests pass on the watch. Idle current with the VM idle is
  measured and within noise of a C `hello_world` that idles.

**M4: Display, input, time: first watchface**
- Canvas NIFs, `sandos_display`, `sandos_input` (buttons, then touch),
  `sandos_time` (RTC, ticks), bitmap fonts.
- Make the graphics decision (§4.5).
- *Exit:* an Elixir digital clock watchface runs on the watch for 24 h,
  updating every minute. Buttons show a second screen. Idle current is
  recorded.

**M5: System services**
- `sandos_power` (battery %, charging, backlight, vibe), `sandos_storage`
  (settings + PFS), IMU (wrist-flick backlight), light sensor.
- *Exit:* battery indicator, backlight on button/flick, settings kept
  across reboot.

**M6: Phone link, part 1**
- BLE pairing, PP over GATT, version/ping/time endpoints in Elixir.
- *Exit:* the official Pebble app pairs, stays connected, and sets the
  watch's time.

**M7: App model + launcher**
- `sandos_apps`, manifests, the `apps` partition, launcher UI, watchface
  switching, crash isolation (a deliberately crashing app recovers).
- *Exit:* three built-in apps plus two watchfaces, switchable on the
  watch. A crashing app never resets the watch.

**M8: Phone link, part 2: notifications**
- BlobDB notifications: list, detail and dismiss UI, vibration patterns.
- *Exit:* phone notifications show up on the watch for a full day of
  normal use.

**M9: Installable apps + developer tooling**
- Put Bytes install into `apps` slots.
- `mix sand_os.install`: a mix project → installable app → pushed through the
  phone or the debug link.
- *Exit:* someone new follows `README.md` and installs their own
  watchface.

**M10: Daily driver**
- Power tuning to a target of at least 7 days typical use.
- Alarms, music control, quiet time.
- *Exit:* worn for a week, stopping only for planned charging.

## 6. Testing

- **Host BEAM:** `mix test` (ExUnit) for pure modules: protocol
  encode/decode against captured PP traffic, layout, state machines. Fast,
  but it runs Elixir's real stdlib, not `exavmlib`.
- **Host AtomVM:** `generic_unix` for `SandOS` services with fake bindings,
  which also catches code that uses Elixir features `exavmlib` lacks.
- **`native_emery`:** PebbleOS's host build, with an SDL display and
  keyboard/mouse input. The fastest loop for UI work, if the
  application-level boards support everything we need (check at M0).
- **`qemu_pebble/m33`:** ARM build. Catches alignment, stack and MPU issues. Our
  CI target.
- **Hardware:** per-milestone checklist, `pbl power measure`, coredumps.
- **Integration:** use PebbleOS's pytest integration harness
  (`../pebbleos/docs/development/tests/integration.md`) to script button
  presses and check console output and screenshots.

## 7. Open questions

1. **Flash layout.** Can we add memory-mapped `sandos` and `apps` partitions
   in our application's devicetree overlay without touching the board
   files? How does the PRF slot sit in flash, so we never overwrite it?
   *Found (2026-11-28):* yes, the overlay can lay out flash, and ours
   keeps the stock layout: our firmware in `firmware-slot-0`, PRF in
   `safe-firmware` untouched, settings and packs on the stock PFS. PFS
   can't map files, so packs run from RAM. The likely in-place region
   is the unused `system-resources-bank-1`, pending how stock firmware
   treats it. Details, the bootloader's rules and the recovery procedure:
   [docs/hardware.md](docs/hardware.md).
2. **Real RAM numbers.** BT host, PP buffers and the kernel at idle on
   `obelix`. Fills in the §4.4 budget.
   *Found so far (2026-11-28):* the obelix build uses 45 KB static RAM
   and leaves the kernel a 151 KB heap. With Bluetooth (2026-12-28), 92 KB
   and 101 KB; not yet measured running on the watch. The
   SoC's PSRAM could hold the VM heap instead. See
   [docs/hardware.md](docs/hardware.md).
3. **Phone-app handshake.** Which endpoints and capability flags must
   answer before the official app treats us as a Pebble? Will it accept a
   firmware it doesn't recognise (version strings, hardware platform)?
   *Found so far (2026-11-28):* phone software chooses protocols by the
   firmware's major version (libpebble2 sends legacy pre-3.0 notifications
   below 3), so we report the PebbleOS version we are built on, as
   `v4.47.0-sandos`. With libpebble2 over the console transport, ping,
   versions, time and BlobDB notifications work. Still to check with the
   official app over BLE.
4. **Getting back to stock.** Confirm the path from our firmware to PRF to
   stock: a button combo into PRF, or a PP reset endpoint we must
   implement.
5. **Fonts and assets.** Reuse PebbleOS's system fonts (licensing, format)
   or bundle open fonts converted to our bitmap format?
   *Partly answered:* the canvas draws PebbleOS's PBF fonts (Gothic,
   Bitham, Leco) in place from flash. They sit in the Apache-2.0 main repo,
   not the nonfree submodule, with no license file of their own: confirm
   with Core Devices before shipping. See
   [docs/licensing.md](docs/licensing.md).
6. **Code-size tuning.** Which AtomVM features (bigints, floats, maps
   size, `ets`, crypto) can we turn off to save flash and RAM?
   *At M8:* firmware ~1 MB of flash, of which the system pack is ~500 KB
   (exavmlib 190 KB, estdlib 215 KB). The system uses ~70 KiB of the
   320 KiB VM heap. Floats are doubles (Elixir code expects them); there is
   no zlib or mbedtls.
7. **Heart rate, health.** Out of scope until M10, but which driver support
   exists (`drivers/hrm`) and what's nonfree?
8. **Elixir on AtomVM.** Which `exavmlib` gaps (`String`, `Task`,
   `Registry`, …) do we hit first, and do we fill them in `exavmlib` or in
   `sand_os`? Does `mix` with ExAtomVM fit our build, or do we keep our own
   pack script?
9. **Upstream relationship.** Tell Core Devices early. Small fixes we need
   in PebbleOS (driver APIs, out-of-tree board overlays) should go upstream
   so we never carry a fork.

## 8. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Rebuilding the phone protocol endpoints is large | Schedule | Strict order (§4.7). Reuse wire formats from `pebble/apps/common/services` as reference. Binary pattern matching keeps codecs compact. |
| Phone app refuses a non-stock firmware | No phone features | Find out at M6 (Q3). Fallback: our own small companion app over PPoGATT or plain GATT. |
| Interpreted UI too slow or power-hungry | UX/battery | Drawing primitives in C NIFs. Elixir only decides what changes. Memory-in-pixel display redraws only dirty rows. Measure from M4. |
| PebbleOS API churn (very active repo) | Rebase cost | Out-of-tree app. Pin a PebbleOS commit, bump on purpose. Small surface (public `include/pbl/` APIs only). |
| Bricking during flash | High | PRF + `sftool` restore documented and tested at M3 before any risky change. Never write the PRF slot. |
| AtomVM gaps (OTP behaviours, stdlib coverage) | Dev cost | AtomVM ships `gen_server`, `supervisor`, `gen_statem`. Contribute missing pieces upstream. |
| `exavmlib` is a partial Elixir stdlib | Dev cost, surprises at runtime | Run everything on host AtomVM before the emulator. Keep needed shims in `sand_os` and send them upstream to `exavmlib`. |

## 9. References

- PebbleOS docs, `../pebbleos/docs/`:
  - `architecture/index.md`, `development/build_system/applications.md`
  - `kernel/*`, `subsystems/pp/*`, `subsystems/bluetooth.md`
  - `pbl/run.md` (phone flashing via PRF), `boards/obelix/index.md`
- AtomVM docs: `../atomvm/doc/src/`. Porting reference: the ESP32, RP2 and
  Zephyr (`git -C ../atomvm show pr2389:README.ZEPHYR.md`) platforms.
- https://github.com/coredevices/PebbleOS
- https://github.com/atomvm/AtomVM
- https://moddable.com/blog/pebble/ (prior art for a non-C runtime on PebbleOS)
