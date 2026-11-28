# Building

How to go from a fresh Ubuntu 26.04 machine to PebbleOS samples and
pebble_atomvm running in the emulator. Recorded during M0 (2026-11-27).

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

`~/.tool-versions` (versions used for M0):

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
├── pebble_atomvm/   this repo
├── pebbleos/        https://github.com/coredevices/PebbleOS
└── atomvm/          https://github.com/atomvm/AtomVM
```

```shell
git -C ../pebbleos fetch --unshallow
git -C ../pebbleos submodule update --init --recursive --depth 1
git -C ../atomvm fetch --unshallow
```

## 4. PebbleOS SDK (ARM toolchain, QEMU, sftool)

Installs into `~/pebbleos-sdk-<version>` (0.1.17 at M0), no sudo:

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

## 7. Baseline checks (M0)

### PebbleOS samples

From `../pebbleos`, each with its own build directory:

```shell
pbl configure -b build-hello  --board qemu_emery   samples/hello_world && pbl build -b build-hello
pbl configure -b build-lvgl   --board qemu_emery   samples/third_party/lvgl/hello_world && pbl build -b build-lvgl
pbl configure -b build-ppgatt --board qemu_emery   samples/subsys/pp/gatt && pbl build -b build-ppgatt
pbl configure -b build-native --board native_emery samples/hello_world && pbl build -b build-native
```

`pbl run -b <dir>` opens the SDL emulator window. For scripted, headless
runs use `tools/qemu-headless.sh <build-dir> [seconds]`, which captures the
UARTs to `<build-dir>/qemu-out/` and prints them. The console is UART3.

Results at M0 (PebbleOS `94e3d98`):

| Sample | Board | Result |
|---|---|---|
| `hello_world` | `qemu_emery` | `Hello World! qemu_emery` |
| `third_party/lvgl/hello_world` | `qemu_emery` | `lvgl: 9.6.0, showing for 5 s` / `Sample done` |
| `subsys/pp/gatt` | `qemu_emery` | `pp_gatt: advertising as PebbleOS` |
| `hello_world` | `native_emery` | `Hello World! native_emery` |
| `third_party/lvgl/hello_world` | `native_emery` | builds |

`native_emery` runs as a host process: `SDL_VIDEODRIVER=dummy
build-native/pebbleos > out.txt` works headless. Its stdout is
block-buffered when not a terminal.

### AtomVM generic_unix

```shell
cd ../atomvm && mkdir -p build && cd build
cmake .. -G Ninja && ninja
./src/AtomVM examples/erlang/hello_world.avm
```

This also produces `libs/atomvmlib.avm` (estdlib, eavmlib, …) and the
`packbeam` escript used to build our packs.
