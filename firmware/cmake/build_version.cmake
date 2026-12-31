# SPDX-License-Identifier: Apache-2.0
#
# Writes OUT, a header with this build's commit, when that has changed. Run at
# every build:  cmake -DROOT=... -DOUT=... -P build_version.cmake
execute_process(COMMAND git -C ${ROOT} rev-parse --short=7 HEAD
  OUTPUT_VARIABLE commit OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
execute_process(COMMAND git -C ${ROOT} status --porcelain
  OUTPUT_VARIABLE changes ERROR_QUIET)
if(NOT commit)
  set(commit unknown)
elseif(changes)
  string(APPEND commit -dirty)
endif()
set(text "#define SANDOS_BUILD \"${commit}\"\n")
set(old "")
if(EXISTS ${OUT})
  file(READ ${OUT} old)
endif()
if(NOT old STREQUAL text)
  file(WRITE ${OUT} "${text}")
endif()
