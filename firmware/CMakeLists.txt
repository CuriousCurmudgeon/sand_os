# SPDX-License-Identifier: Apache-2.0
#
# pebble_atomvm: AtomVM as the PebbleOS application.
#
#   pbl configure --board qemu_emery $PEBBLE_ATOMVM_ROOT/firmware
#
# ATOMVM_BASE (env or -D) points at the AtomVM checkout (default ../../atomvm).
# POS_AVM (-D) is the system AVM pack embedded in the image; it defaults to
# the hello example built by tools/build-avm.sh.

cmake_minimum_required(VERSION 3.20)

find_package(PebbleOS REQUIRED HINTS $ENV{PEBBLEOS_BASE})
project(pebble_atomvm C ASM)

if(NOT DEFINED ATOMVM_BASE)
  if(DEFINED ENV{ATOMVM_BASE})
    set(ATOMVM_BASE $ENV{ATOMVM_BASE})
  else()
    get_filename_component(ATOMVM_BASE ${CMAKE_CURRENT_LIST_DIR}/../../atomvm ABSOLUTE)
  endif()
endif()
message(STATUS "AtomVM: ${ATOMVM_BASE}")

include(cmake/atomvm.cmake)

# ---- The application -----------------------------------------------------

target_sources(app PRIVATE
  src/main.c
  src/avm_blob.S
)
target_include_directories(app PRIVATE platform)
target_link_libraries(app PRIVATE libAtomVM)

# ---- Embedded system pack -------------------------------------------------

if(NOT DEFINED POS_AVM)
  set(POS_AVM ${CMAKE_CURRENT_LIST_DIR}/../build/avm/hello.avm)
endif()
get_filename_component(POS_AVM ${POS_AVM} ABSOLUTE)
if(NOT EXISTS ${POS_AVM})
  message(FATAL_ERROR "POS_AVM ${POS_AVM} does not exist: run tools/build-avm.sh first")
endif()
message(STATUS "System pack: ${POS_AVM}")
set_source_files_properties(src/avm_blob.S PROPERTIES
  COMPILE_DEFINITIONS "POS_AVM_PATH=\"${POS_AVM}\""
  OBJECT_DEPENDS ${POS_AVM})
