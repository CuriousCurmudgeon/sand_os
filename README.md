# pebble_atomvm

An Elixir watch OS for the Pebble Time 2: [AtomVM](https://github.com/atomvm/AtomVM)
running as the application on [PebbleOS](https://github.com/coredevices/PebbleOS)'s
kernel and drivers. It replaces the stock watch firmware, with the UI,
apps and services written in Elixir.

Status: working in the emulator (`qemu_emery`), not yet on a watch. See
[SPEC.md](SPEC.md) and [docs/building.md](docs/building.md).

| Milestone | State |
|---|---|
| M0 baseline | done |
| M1 AtomVM boots on PebbleOS | done |
| M2 platform completeness | done: AtomVM's erlang_tests pass (458, 0 leaks), cross-thread events, 10k-process check |
| M3 real hardware | waiting for a dedicated dev watch |
| M4 display, input, time | in the emulator: canvas with PebbleOS fonts, Elixir system tree, digital watchface, second screen |
| M5 system services | in the emulator: backlight, vibration, battery, settings across reboots, shake |
| M6 phone link | next |

![Digital watchface](docs/images/watchface_digital.png) ![System app](docs/images/app_sysinfo.png)

Quick start (after [docs/building.md](docs/building.md)):

```shell
. tools/env.sh
tools/run-elixir.sh Watch elixir/watch 10        # the watch, headless
SHOTS=5 KEYS=3:select tools/run-elixir.sh Watch elixir/watch 6   # with a screenshot
tools/run-erlang-tests.sh                        # AtomVM's test suite on the emulator
(cd elixir/pos && mix test)                      # host tests
```

## Layout

This repo expects its sibling checkouts:

```
dev/
├── pebble_atomvm/   this repo (spec, firmware, Elixir system and apps, tools)
├── pebbleos/        coredevices/PebbleOS
└── atomvm/          atomvm/AtomVM
```
