#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the Jira app gets its sprint when the phone connects after the
# app opened: the watch boots headless, Jira opens at 20 s, the phone
# stand-in connects at 25 s. Screenshot in build/qemu_emery_watch/qemu-out.
#
#   tools/jira-check.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
build="${here}/../build/qemu_emery_watch"
port=23458

CONSOLE_PORT="${port}" SHOTS="35" KEYS="20:select 22:select" \
  "${here}/qemu-headless.sh" "${build}" 38 >/dev/null 2>&1 &
sleep 25
log="$(python3 -u "${here}/jira-phone.py" "localhost:${port}" 10 2>&1)"
echo "${log}"
wait || true
if grep -q "sending the sprint" <<<"${log}"; then
  echo "jira-check: PASS"
else
  echo "jira-check: FAIL"
  exit 1
fi
