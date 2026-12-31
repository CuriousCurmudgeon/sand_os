#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks in the emulator how text is measured and cut: other scripts, emoji,
# and what cannot be seen (elixir/examples/text_check). Leaves two pictures in
# build/qemu_text_check/qemu-out.
#
#   tools/text-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(SHOTS="4 9" "${here}/run-elixir.sh" TextCheck "${here}/../elixir/examples/text_check" 12)"
grep -aoE "text_check: .*|sandos_display: .*" <<<"${out}" | sed 's/\^M$//' || true
if grep -aq "text_check: PASS" <<<"${out}"; then echo "text-check: PASS"; else echo "text-check: FAIL"; exit 1; fi
