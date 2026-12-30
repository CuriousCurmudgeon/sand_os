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

This is PebbleOS's list (`../pebbleos/docs/getting_started/index.md`) minus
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

## 3. Checkouts

```
dev/
├── sand_os/         this repo
├── pebbleos/        https://github.com/coredevices/PebbleOS
└── atomvm/          https://github.com/CuriousCurmudgeon/AtomVM (our fork)
```

```shell
git clone --recurse-submodules --shallow-submodules https://github.com/coredevices/PebbleOS pebbleos
git clone -b pebble_atomvm https://github.com/CuriousCurmudgeon/AtomVM atomvm
```

AtomVM has to be our fork's branch `pebble_atomvm`, until
[our changes](atomvm-patches.md) are upstream. PebbleOS moves fast: if its
`main` doesn't build, `70b6c051b` (2026-12-26) is the commit we last used.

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

## 5. Python venv with `pbl`

```shell
cd ../pebbleos
uv venv --python 3.13 .venv
VIRTUAL_ENV=.venv uv pip install -r requirements.txt
```

## 6. Environment

Every shell:

```shell
. tools/env.sh
```

It sources the newest SDK's `env.sh`, activates `../pebbleos/.venv` and
exports `PEBBLEOS_BASE` and `ATOMVM_BASE`.

## 7. Check the toolchain

### PebbleOS samples (optional)

From `../pebbleos`, each with its own build directory:

```shell
pbl configure -b build-hello  --board qemu_pebble/m33 samples/hello_world && pbl build -b build-hello
pbl configure -b build-lvgl   --board qemu_pebble/m33 samples/third_party/lvgl/hello_world && pbl build -b build-lvgl
pbl configure -b build-ppgatt --board qemu_pebble/m33 samples/subsys/pp/gatt && pbl build -b build-ppgatt
pbl configure -b build-native --board native_emery samples/hello_world && pbl build -b build-native
```

`pbl run -b <dir>` opens the SDL emulator window. For scripted, headless
runs use `tools/qemu-headless.sh <build-dir> [seconds]`, which captures the
UARTs to `<build-dir>/qemu-out/` and prints them. The console is UART3.

`native_emery` runs as a host process: `SDL_VIDEODRIVER=dummy
build-native/pebbleos > out.txt` works headless. Its stdout is
block-buffered when not a terminal.

### AtomVM

Needed: the firmware takes its libraries and `packbeam` from this build.

```shell
cd ../atomvm && mkdir -p build && cd build
cmake .. -G Ninja && ninja
./src/AtomVM examples/erlang/hello_world.avm
```

This also produces `libs/atomvmlib.avm` (estdlib, eavmlib, …) and the
`packbeam` escript used to build our packs.

## 8. SandOS firmware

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
../atomvm/build/src/AtomVM build/avm/hello.avm
```

Elixir projects are compiled with the host Elixir (`MIX_ENV=prod mix
compile`). Their beams go into the pack ahead of AtomVM's `exavmlib`
(the Elixir stdlib on AtomVM), `estdlib` and `eavmlib`. Protocols are not
consolidated (`consolidate_protocols: false`).

`hello` prints a few lines, among them:

```
sandos: system pack 424456 bytes, starting Elixir.Hello.beam
hello from Elixir on pebbleos
hello done
```

`tools/run-elixir.sh` does all of this in one go, see
[architecture.md](architecture.md#tests-and-tools). To play the phone over
Bluetooth, see [Bluetooth](architecture.md#bluetooth).
