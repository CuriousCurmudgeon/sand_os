# Source from bash: . tools/env.sh
# Sets up the PebbleOS SDK, the pbl venv and PEBBLEOS_BASE / ATOMVM_BASE.
_pa_root="$(cd "$(dirname -- "${BASH_SOURCE:-$0}")/.." && pwd)"
export PEBBLE_ATOMVM_ROOT="${_pa_root}"
export PEBBLEOS_BASE="${PEBBLEOS_BASE:-$(cd "${_pa_root}/../pebbleos" && pwd)}"
export ATOMVM_BASE="${ATOMVM_BASE:-$(cd "${_pa_root}/../atomvm" && pwd)}"
if [ -z "${PEBBLEOS_SDK_ROOT:-}" ]; then
  _pa_sdk="$(ls -d "${HOME}"/pebbleos-sdk-* 2>/dev/null | sort -V | tail -1)"
  [ -n "${_pa_sdk}" ] && . "${_pa_sdk}/env.sh"
fi
[ -f "${PEBBLEOS_BASE}/.venv/bin/activate" ] && . "${PEBBLEOS_BASE}/.venv/bin/activate"
unset _pa_root _pa_sdk
