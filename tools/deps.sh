#!/usr/bin/env bash
# Fetch and build what SandOS is built from, at the commits this repository
# records: PebbleOS and AtomVM, in third_party/.
#
#   tools/deps.sh
#
# Run it after cloning, and again whenever those commits change (after a pull,
# or after moving one yourself, see docs/building.md). A change you made in
# them and did not commit stops it.
set -euo pipefail
cd "$(dirname "$0")/.."

# PebbleOS and AtomVM with their history: the version we report comes from
# PebbleOS's tags. PebbleOS's own submodules are large, and need none.
git submodule update --init
git -C third_party/pebbleos submodule update --init --recursive --depth 1 --jobs 8

cd third_party/pebbleos
[ -d .venv ] || uv venv --python 3.13 .venv
VIRTUAL_ENV="$PWD/.venv" uv pip install -q -r requirements.txt

# The host build: AtomVM's libraries, and packbeam, which makes the packs.
cd ../atomvm
cmake -S . -B build -G Ninja >/dev/null
ninja -C build --quiet
echo "deps: PebbleOS $(git -C ../pebbleos describe), AtomVM $(git describe --always)"
