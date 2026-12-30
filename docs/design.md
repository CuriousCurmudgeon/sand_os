# Design

What SandOS is for, and why it is built the way it is. How the code works is
in [architecture.md](architecture.md).

## Goals

- Everything the user sees or that decides something is written in Elixir: the
  UI, watchfaces, apps, notifications, settings, the phone link.
- The watch boots straight into it, and a crashing app never takes the watch
  down.
- An app is a `mix` project, installed without flashing the firmware.
- The official Pebble app works with it.
- Battery life like stock's: days, not hours. At least 7 of typical use.

### Out of scope

- Running existing Pebble apps and watchfaces, C or JavaScript.
- Health tracking, for now.
- Copying the stock UI pixel for pixel.
- Changing PebbleOS's kernel or drivers, except for small changes that can go
  upstream.
- Other watches. The Pebble Round 2 has a chip of the same family, and would
  be the natural second one.

## Why AtomVM on PebbleOS

PebbleOS is a general purpose RTOS, and the stock firmware (`pebble/` in its
tree) is one application on it. SandOS is another, built out of tree.

| Option | Verdict |
|---|---|
| AtomVM as an app inside the stock firmware | Works, but an app gets at most 132 KiB of RAM and lives inside stock's app model. |
| **AtomVM as the application on PebbleOS** | **Chosen.** Drivers for every part of this watch, the Bluetooth stack and the lower layers of the phone protocol are there and maintained, and the VM gets most of the RAM. |
| AtomVM on Zephyr | Its board for this watch had no display, touch, sensors or power management. |
| Bare metal | Writes again what PebbleOS has. |

The cost: stock's own services (notifications, alarms, the app model, the phone
protocol's endpoints) belong to the stock application, not to the OS. We write
those again in Elixir. PebbleOS's source is the reference for the formats.

## Choices

**Elixir, not Erlang.** Erlang appears only where AtomVM is written in it. The
standard library on the watch is AtomVM's partial `exavmlib`, not Elixir's own,
so some functions are missing, and code that passes its tests on the computer
can still fail on the watch. We add what we need
[to AtomVM](atomvm-patches.md) rather than here.

**One thread runs the VM.** The chip has one core for us. Interrupts and other
threads never touch VM state: they post small events to a queue
([the event path](architecture.md#the-event-path)).

**The VM sleeps when nothing happens.** With no process to run, AtomVM waits on
that queue, and the kernel puts the chip into deep sleep. So nothing may poll:
services subscribe to events, and clock ticks come from the kernel only while
someone wants them. The display keeps its image with next to no power.

**The VM has its own heap.** PebbleOS's kernel heap ends at 128 KiB, too small
for it, and a growing VM must not starve the drivers. So 320 KiB are set aside
([memory](architecture.md#memory)).

**Code runs from flash.** The Elixir code in the firmware is used in place and
costs little RAM. Installed apps can't be yet, and are loaded into RAM
([why](hardware.md#flash-layout)).

**Drawing is C, deciding is Elixir.** An app returns a list of drawing commands
and a C binding draws them. PebbleOS also has LVGL, a widget toolkit. We
haven't needed it: menus are Elixir on top of the canvas. It is there if an app
ever needs real widgets.

**Codecs are pure modules.** The phone protocol is encoded and decoded with
binary pattern matching, without side effects, so `mix test` checks it on the
computer against another implementation's bytes.

**Stock's flash layout stays.** The bootloader and recovery firmware are never
written, so there is a way back to stock ([hardware.md](hardware.md)).
