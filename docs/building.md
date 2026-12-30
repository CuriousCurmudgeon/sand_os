# Building

How to go from a fresh Ubuntu 26.04 machine to PebbleOS samples and
SandOS running in the emulator.

## 1. System packages (sudo)

```shell
sudo apt update && sudo apt install -y \
    bison clang cmake device-tree-compiler flex gcc gcc-multilib gettext git gperf \
    libfreetype6-dev libglib2.0-dev libgtk-3-dev libncurses-dev librsvg2-bin \
    libsdl2-dev libusb-1.0-0 make openocd pkg-config python3-dev \
    zlib1g-dev libmbedtls-dev ninja-build
```

This is PebbleOS's list (`third_party/pebbleos/docs/getting_started/index.md`) minus
`python3-venv` (we use `uv`) and `nodejs` (asdf), plus `zlib1g-dev`,
`libmbedtls-dev` and `ninja-build` for AtomVM.

## 2. Languages via asdf

`~/.tool-versions` (the versions we use):

```
erlang 28.4.1
elixir 1.19.5-otp-28
uv 0.13.10
rebar 3.28.0
```

`rebar` comes from `asdf plugin add rebar`. AtomVM needs `rebar3` to build
`packbeam`.

## 3. This repository, PebbleOS and AtomVM

```shell
git clone https://github.com/CuriousCurmudgeon/sand_os
cd sand_os
tools/deps.sh
```

PebbleOS and AtomVM (our fork, with [our changes](atomvm-patches.md)) are git
submodules in `third_party/`, so every commit of SandOS records which commits
of them it was built with. `tools/deps.sh` fetches those, sets up PebbleOS's
Python environment with `pbl`, and builds AtomVM for the computer: the
firmware takes its libraries and `packbeam` from that build. Run it again when
the recorded commits change; `tools/env.sh` says so when they don't match.

Don't clone with `--shallow-submodules`: the version SandOS reports to the
phone comes from PebbleOS's tags, which a shallow clone doesn't have.

## 4. PebbleOS SDK (ARM toolchain, QEMU, sftool)

Installs into `~/pebbleos-sdk-<version>`, no sudo. PebbleOS refuses an SDK
older than its `SDK_VERSION` file says (0.1.21 at `70b6c051b`).
`tools/env.sh` uses the newest SDK installed. A build directory remembers the
SDK it was configured with: after installing a new one, open a new shell and
start from new build directories.

```shell
curl -LsSf -o /tmp/pebbleos-sdk-installer.sh \
  https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh
sh /tmp/pebbleos-sdk-installer.sh --defaults
```

## 5. Environment

Every shell:

```shell
. tools/env.sh
```

It sources the newest SDK's `env.sh`, activates PebbleOS's Python
environment and exports `PEBBLEOS_BASE` and `ATOMVM_BASE`. Set those two
beforehand to build with checkouts elsewhere, in new build directories: one
remembers the PebbleOS it was configured with.

## 6. Check the toolchain (optional)

From `third_party/pebbleos`, each with its own build directory:

```shell
pbl configure -b build-hello  --board qemu_pebble/m33 samples/hello_world && pbl build -b build-hello
pbl configure -b build-lvgl   --board qemu_pebble/m33 samples/third_party/lvgl/hello_world && pbl build -b build-lvgl
pbl configure -b build-ppgatt --board qemu_pebble/m33 samples/subsys/pp/gatt && pbl build -b build-ppgatt
pbl configure -b build-native --board native samples/hello_world && pbl build -b build-native
```

`pbl run -b <dir>` opens the SDL emulator window. For scripted, headless
runs use `tools/qemu-headless.sh <build-dir> [seconds]`, which captures the
UARTs to `<build-dir>/qemu-out/` and prints them. The console is UART3.

The `native` board runs as a host process: `SDL_VIDEODRIVER=dummy
build-native/pebbleos > out.txt` works headless. Its stdout is
block-buffered when not a terminal.

## 7. SandOS firmware

Build the system pack from Elixir, then the firmware, then run it:

```shell
. tools/env.sh
tools/build-avm.sh hello Hello elixir/examples/hello      # -> build/avm/hello.avm
cd $PEBBLEOS_BASE
pbl configure -b $SANDOS_ROOT/build/qemu --board qemu_pebble/m33 $SANDOS_ROOT/firmware
pbl build -b $SANDOS_ROOT/build/qemu
cd $SANDOS_ROOT
tools/qemu-headless.sh build/qemu 5                 # or: pbl run -b build/qemu
```

`-DSANDOS_AVM=<path>` on `pbl configure` embeds another pack. For the Pebble Time 2, configure
with `--board obelix@pvt` instead: see [hardware.md](hardware.md) before
flashing anything. The pack is
linked into flash (`firmware/src/avm_blob.S`) and used in place.

The same pack runs on host AtomVM, which is the quickest check:

```shell
third_party/atomvm/build/src/AtomVM build/avm/hello.avm
```

Elixir projects are compiled with the host Elixir (`MIX_ENV=prod mix
compile`). Their beams go into the pack ahead of AtomVM's `exavmlib`
(the Elixir stdlib on AtomVM), `estdlib` and `eavmlib`. Protocols are not
consolidated (`consolidate_protocols: false`).

`hello` prints a few lines, among them:

```
hello from Elixir on pebbleos
hello done
```

`tools/run-elixir.sh` does all of this in one go, see
[architecture.md](architecture.md#tests-and-tools). To play the phone over
Bluetooth, see [Bluetooth](architecture.md#bluetooth).

## 8. Moving to another PebbleOS or AtomVM

Check out the commit you want in the submodule, build, run the
[tests](architecture.md#tests-and-tools), then commit the move here:

```shell
git -C third_party/pebbleos fetch
git -C third_party/pebbleos checkout COMMIT
git add third_party/pebbleos      # recorded; deps.sh would put the old one back
tools/deps.sh
```

To change AtomVM itself, first switch to its branch, since a submodule starts
on no branch: `git -C third_party/atomvm switch pebble_atomvm`. Push the
commit to the fork before recording it here: one that only you have breaks
everyone else's clone. Changes to PebbleOS go upstream, not in the submodule.
