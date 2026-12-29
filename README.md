# <img src="art/icon.png" width="48" alt=""> SandOS

An Elixir watch OS for the Pebble Time 2: [AtomVM](https://github.com/atomvm/AtomVM)
running as the application on [PebbleOS](https://github.com/coredevices/PebbleOS)'s
kernel and drivers. Sand is what lies between a pebble and an atom. It replaces the stock watch firmware, with the UI,
apps and services written in Elixir.

Unofficial: not made or endorsed by Core Devices, the makers of the watch.
Flashing it is at your own risk.

Status: working in the emulator (`qemu_pebble/m33`); first boots on a watch
([what works there](docs/hardware.md#seen-on-the-dev-watch)). See
[SPEC.md](SPEC.md) and [docs/building.md](docs/building.md).

| Milestone | State |
|---|---|
| M0 baseline | done |
| M1 AtomVM boots on PebbleOS | done |
| M2 platform completeness | done: AtomVM's erlang_tests pass (458, 0 leaks), cross-thread events, 10k-process check |
| M3 real hardware | builds for `obelix@pvt` and fits; bootloader handshake and reset-to-recovery done. Boots on a dev watch: read [docs/hardware.md](docs/hardware.md) first. |
| M4 display, input, time | in the emulator: canvas with PebbleOS fonts, Elixir system tree, digital watchface, second screen |
| M5 system services | in the emulator: backlight, vibration, battery, settings across reboots, shake |
| M6 phone link | in the emulator, over Bluetooth with virtual phones (`tools/bt-check.py`: pairing, bonds, PPoGATT) and over console frames: ping, versions, time |
| M7 app model | in the emulator: launcher, 2 watchfaces, 3 apps, crash isolation, per-app heap limit |
| M8 notifications | in the emulator: BlobDB notifications, popup, list, dismiss |
| M9 installable apps | in the emulator: `tools/sandos-app.sh` builds a pack, `tools/sandos-install.py` sends it over Put Bytes, it shows up in the launcher and survives reboots. Packs are loaded into RAM for now (PFS cannot map files; see docs/hardware.md). |
| M10 daily driver | needs hardware |

![Loading screen](docs/images/loading.gif) ![Digital watchface](docs/images/watchface_digital.png) ![System app](docs/images/app_sysinfo.png) ![Notification](docs/images/notification.png)

![Launcher, analog watchface, crash test](docs/images/m7_flow.png)

How it fits together: [docs/architecture.md](docs/architecture.md).
Work log and to-do list: [docs/notes](docs/notes/README.md).
`../atomvm` must be on branch `pebble_atomvm`: see
[docs/atomvm-patches.md](docs/atomvm-patches.md).

Quick start (after [docs/building.md](docs/building.md)):

```shell
. tools/env.sh
tools/run-elixir.sh Watch elixir/watch 10        # the watch, headless
SHOTS=5 KEYS=3:select tools/run-elixir.sh Watch elixir/watch 6   # with a screenshot
tools/run-erlang-tests.sh                        # AtomVM's test suite on the emulator
(cd elixir/sand_os && mix test)                      # host tests

# Play the phone: ping, versions, time, a notification; then install an app
CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 30 &
tools/pp-check.py localhost:23456
tools/sandos-app.sh elixir/examples/big_seconds BigSeconds
tools/sandos-install.py build/apps/Elixir.BigSeconds.avm localhost:23456
```

## Layout

This repo expects its sibling checkouts:

```
dev/
├── sand_os/         this repo (spec, firmware, Elixir system and apps, tools)
├── pebbleos/        coredevices/PebbleOS
└── atomvm/          atomvm/AtomVM
```

## License

Apache-2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE). Built firmware contains
parts under other licences, and should not be published yet: see
[docs/licensing.md](docs/licensing.md).
