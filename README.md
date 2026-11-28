# pebble_atomvm

An Erlang watch OS for the Pebble Time 2: [AtomVM](https://github.com/atomvm/AtomVM)
running as the application on [PebbleOS](https://github.com/coredevices/PebbleOS)'s
kernel and drivers. It replaces the stock watch firmware, with the UI,
apps and services written in Erlang/Elixir.

Status: planning. See [SPEC.md](SPEC.md).

## Layout

This repo expects its sibling checkouts:

```
dev/
├── pebble_atomvm/   this repo (spec, platform port, Erlang libs, tools, examples)
├── pebbleos/        coredevices/PebbleOS
└── atomvm/          atomvm/AtomVM
```
