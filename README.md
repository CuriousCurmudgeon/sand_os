# <img src="art/icon.png" width="48" alt=""> SandOS

PebbleOS + AtomVM = SandOS, a watch OS for the Pebble Time 2, written in Elixir.

SandOS replaces the watch's stock firmware. The watchfaces, the launcher, the
apps and the services behind them are Elixir processes under a supervisor,
running on [AtomVM](https://github.com/atomvm/AtomVM). Below that are the
kernel, drivers and Bluetooth stack of
[PebbleOS](https://github.com/coredevices/PebbleOS), unmodified.

<p align="center">
  <img src="docs/images/loading.png" width="200" alt="Loading screen, sand running through an hourglass">
  <img src="docs/images/digital.png" width="200" alt="Digital watchface">
  <img src="docs/images/analog.png" width="200" alt="Analog watchface">
  <br>
  <img src="docs/images/launcher.png" width="200" alt="Launcher">
  <img src="docs/images/stopwatch.png" width="200" alt="Stopwatch">
  <img src="docs/images/pairing.png" width="200" alt="Pairing with a phone">
</p>

> **Unofficial and experimental.** Not made or endorsed by Core Devices, the
> makers of the watch. It replaces your firmware, at your own risk: read
> [docs/flashing.md](docs/flashing.md) first. There are no builds to download;
> [docs/licensing.md](docs/licensing.md) says why.

## What works

On a Pebble Time 2:

- Buttons, touch, backlight, vibration, waking the backlight with a shake,
  charging and the battery percentage.
- Two watchfaces, a launcher and a few apps. An app that crashes, or uses too
  much memory, closes; the watch carries on.
- Pairing with the Pebble app on an iPhone, which sets the clock, and
  reconnecting to it.
- Deep sleep. Battery life is still being measured.

In the emulator, not yet confirmed on a watch:

- Notifications sent over the Pebble protocol. An iPhone sends its own another
  way, which SandOS doesn't support yet.
- Installing apps over the phone link, without flashing the firmware again.

Alarms, music, a settings app and much else are missing: the
[to-do list](docs/notes/todo.md) compares SandOS with stock. It doesn't run
existing Pebble apps, and has no health tracking.

## An app

A module with a state and a function that draws it. This watchface is
[`big_seconds`](elixir/examples/big_seconds), shortened:

```elixir
defmodule BigSeconds do
  use SandOS.App, type: :watchface, name: "Big Seconds"

  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Time.subscribe(:second)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :second, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render({_date, {_h, _m, s}}) do
    {w, _} = SandOS.Display.size()

    [
      {:fill, Color.islamic_green()},
      {:text, 0, 70, w, Integer.to_string(s), :leco_60_numbers_am_pm, Color.yellow(), :center}
    ]
  end
end
```

<p align="center">
  <img src="docs/images/big_seconds.png" width="200" alt="The Big Seconds watchface">
</p>

## Try it in the emulator

No watch needed. Set up the toolchain first ([docs/building.md](docs/building.md)), then:

```shell
. tools/env.sh
tools/run-elixir.sh Watch elixir/watch 10       # build it, run it for 10 s
SHOTS=5 KEYS=3:select tools/run-elixir.sh Watch elixir/watch 6
                                                # press Select, take a screenshot
```

Play the phone: send a notification, then install the watchface above.

```shell
CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 30 &
tools/pp-check.py localhost:23456
tools/sandos-app.sh elixir/examples/big_seconds BigSeconds
tools/sandos-install.py build/apps/Elixir.BigSeconds.avm localhost:23456
```

The unit tests run on the computer: `(cd elixir/sand_os && mix test)`.

## Finding your way

| | |
|---|---|
| `elixir/sand_os` | The system: services, app model, phone protocol |
| `elixir/apps` | Built-in watchfaces and apps |
| `elixir/watch` | What goes into the firmware |
| `elixir/examples` | Small programs, and an app to install |
| `firmware` | The C below: AtomVM's port to PebbleOS, and the bindings to its drivers |
| `third_party` | PebbleOS and our fork of AtomVM, as submodules |
| `tools` | Building, running, testing, flashing |

| | |
|---|---|
| [design.md](docs/design.md) | What SandOS is for, and why it is built this way |
| [architecture.md](docs/architecture.md) | How the code fits together, and the tests |
| [building.md](docs/building.md) | From a fresh machine to the emulator |
| [hardware.md](docs/hardware.md) | The Pebble Time 2: memory, flash, bootloader, hazards |
| [flashing.md](docs/flashing.md) | Putting it on a watch, and going back to stock |
| [atomvm-patches.md](docs/atomvm-patches.md) | Our changes to AtomVM |
| [notes](docs/notes/README.md) | Work log and to-do list |

## License

Apache-2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE). Built firmware contains
parts under other licences: see [docs/licensing.md](docs/licensing.md).
