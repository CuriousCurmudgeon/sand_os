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

## 7. Baseline checks (M0)

### PebbleOS samples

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

## 8. pebble_atomvm firmware (M1)

Build the system pack from Elixir, then the firmware, then run it:

```shell
. tools/env.sh
tools/build-avm.sh hello Hello elixir/examples/hello      # -> build/avm/hello.avm
cd $PEBBLEOS_BASE
pbl configure -b $PEBBLE_ATOMVM_ROOT/build/qemu --board qemu_pebble/m33 $PEBBLE_ATOMVM_ROOT/firmware
pbl build -b $PEBBLE_ATOMVM_ROOT/build/qemu
cd $PEBBLE_ATOMVM_ROOT
tools/qemu-headless.sh build/qemu 5                 # or: pbl run -b build/qemu
```

`-DPOS_AVM=<path>` on `pbl configure` embeds another pack. For the Pebble Time 2, configure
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

Results at M1 (`qemu_emery`):

```
pos: AtomVM 0.8.0-dev on PebbleOS qemu_emery
pos: system pack 424456 bytes, starting Elixir.Hello.beam
hello from Elixir on pebbleos
sum of squares 1..10 = 385
slept 251 ms
odd squares: [1, 9, 25]
hello done
```

| | |
|---|---|
| Flash | 740 KB total: ~305 KB PebbleOS + libAtomVM, 424 KB pack (exavmlib 191 KB, estdlib 214 KB) |
| Static RAM | 22 KB |
| Kernel heap | 128 KiB (its maximum), 24 B used |
| VM heap | 317 KiB (`CONFIG_POS_VM_HEAP_SIZE` = 320 KiB minus TLSF overhead); hello peaks at 44 KB |
