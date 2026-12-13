# SPDX-License-Identifier: Apache-2.0
#
# pebble_atomvm: AtomVM as the PebbleOS application.
#
#   pbl configure --board qemu_pebble/m33 $PEBBLE_ATOMVM_ROOT/firmware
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

# PBLBOOT boots an image with its header ahead of the firmware. PebbleOS
# calls this when it links (pbl_link_firmware); the same as
# pebble/subsys/boot/CMakeLists.txt, without the bootloader image.
if(CONFIG_POS_PBLBOOT)
  function(pbl_app_image input output)
    add_custom_command(OUTPUT ${output}
      COMMAND ${PBL_TOOLCHAIN_ENV} ${PYTHON_EXECUTABLE} ${PBL_BASE}/pebble/tools/cmake/generate.py pblboot-header
              --input ${input} --output ${output} --offset ${CONFIG_FIRMWARE_OFFSET}
      DEPENDS ${input} ${PBL_BASE}/pebble/tools/cmake/generate.py
      WORKING_DIRECTORY ${PBL_BASE} VERBATIM)
  endfunction()
endif()

# ---- The application -----------------------------------------------------

# POS_MAIN picks the program: main (the system) or test_runner (AtomVM's
# erlang_tests, see cmake/erlang_tests.cmake).
set(POS_MAIN main CACHE STRING "main or test_runner")
target_sources(app PRIVATE
  src/${POS_MAIN}.c
  src/boot.c
  src/boot_bits.c
  src/avm_blob.S
)
# Back+Select (+Up) held 5 s reboots (into PRF): the way out that needs
# neither the VM nor Bluetooth.
if(CONFIG_INPUT)
  target_sources(app PRIVATE src/reset_keys.c)
endif()
if(POS_MAIN STREQUAL "test_runner")
  include(cmake/erlang_tests.cmake)
endif()
target_include_directories(app PRIVATE platform bindings)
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
