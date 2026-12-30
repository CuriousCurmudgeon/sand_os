# Source from bash: . tools/env.sh
# Sets up the PebbleOS SDK, the pbl venv and PEBBLEOS_BASE / ATOMVM_BASE: the
# submodules in third_party/, or other checkouts if these are set already.
_pa_root="$(cd "$(dirname -- "${BASH_SOURCE:-$0}")/.." && pwd)"
export SANDOS_ROOT="${_pa_root}"
export PEBBLEOS_BASE="${PEBBLEOS_BASE:-${_pa_root}/third_party/pebbleos}"
export ATOMVM_BASE="${ATOMVM_BASE:-${_pa_root}/third_party/atomvm}"
if [ -z "${PEBBLEOS_SDK_ROOT:-}" ]; then
  _pa_sdk="$(ls -d "${HOME}"/pebbleos-sdk-*/ 2>/dev/null | sort -V | tail -1)"
  [ -n "${_pa_sdk}" ] && . "${_pa_sdk%/}/env.sh"
fi
[ -f "${PEBBLEOS_BASE}/.venv/bin/activate" ] && . "${PEBBLEOS_BASE}/.venv/bin/activate"
# Lines with + or - are not at the commit this repository records.
if git -C "${_pa_root}" submodule status 2>/dev/null | grep -q '^[-+]'; then
  echo "env.sh: third_party/ is not at the recorded commits: run tools/deps.sh, unless you moved it" >&2
fi
unset _pa_root _pa_sdk
