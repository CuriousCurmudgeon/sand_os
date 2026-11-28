# pebble_atomvm

An Elixir watch OS for the Pebble Time 2: [AtomVM](https://github.com/atomvm/AtomVM)
running as the application on [PebbleOS](https://github.com/coredevices/PebbleOS)'s
kernel and drivers. It replaces the stock watch firmware, with the UI,
apps and services written in Elixir.

Status: M1 (AtomVM boots on PebbleOS in the emulator). See [SPEC.md](SPEC.md)
and [docs/building.md](docs/building.md).

## Layout

This repo expects its sibling checkouts:

```
dev/
├── pebble_atomvm/   this repo (spec, platform port, Elixir libs, tools, examples)
├── pebbleos/        coredevices/PebbleOS
└── atomvm/          atomvm/AtomVM
```
