# SPDX-License-Identifier: Apache-2.0
#
# SandOS: AtomVM as the PebbleOS application.
#
#   pbl configure --board qemu_pebble/m33 $SANDOS_ROOT/firmware
#
# ATOMVM_BASE (env or -D) points at the AtomVM checkout (default
# ../third_party/atomvm).
# SANDOS_AVM (-D) is the system AVM pack embedded in the image; it defaults to
# the hello example built by tools/build-avm.sh.

cmake_minimum_required(VERSION 3.20)

find_package(PebbleOS REQUIRED HINTS $ENV{PEBBLEOS_BASE})
# A build directory keeps the toolchain file and Python of the PebbleOS it was
# first configured with, and would go on using them after a move to another.
cmake_path(IS_PREFIX PBL_BASE "${CMAKE_TOOLCHAIN_FILE}" NORMALIZE _same_pebbleos)
if(NOT _same_pebbleos)
  message(FATAL_ERROR "${CMAKE_BINARY_DIR} was configured with another PebbleOS "
    "(${CMAKE_TOOLCHAIN_FILE}), not ${PBL_BASE}: use a new build directory")
endif()
project(sandos C ASM)

if(NOT DEFINED ATOMVM_BASE)
  if(DEFINED ENV{ATOMVM_BASE})
    set(ATOMVM_BASE $ENV{ATOMVM_BASE})
  else()
    get_filename_component(ATOMVM_BASE ${CMAKE_CURRENT_LIST_DIR}/../third_party/atomvm ABSOLUTE)
  endif()
endif()
message(STATUS "AtomVM: ${ATOMVM_BASE}")

include(cmake/atomvm.cmake)

# PBLBOOT boots an image with its header ahead of the firmware. PebbleOS
# calls this when it links (pbl_link_firmware); the same as
# pebble/subsys/boot/CMakeLists.txt, without the bootloader image.
if(CONFIG_SANDOS_PBLBOOT)
  function(pbl_app_image input output)
    add_custom_command(OUTPUT ${output}
      COMMAND ${PBL_TOOLCHAIN_ENV} ${PYTHON_EXECUTABLE} ${PBL_BASE}/pebble/tools/cmake/generate.py pblboot-header
              --input ${input} --output ${output} --offset ${CONFIG_FIRMWARE_OFFSET}
      DEPENDS ${input} ${PBL_BASE}/pebble/tools/cmake/generate.py
      WORKING_DIRECTORY ${PBL_BASE} VERBATIM)
  endfunction()
endif()

# ---- The application -----------------------------------------------------

# SANDOS_MAIN picks the program: main (the system) or test_runner (AtomVM's
# erlang_tests, see cmake/erlang_tests.cmake).
set(SANDOS_MAIN main CACHE STRING "main or test_runner")
target_sources(app PRIVATE
  src/${SANDOS_MAIN}.c
  src/boot.c
  src/boot_bits.c
  src/crash.c
  src/avm_blob.S
)
# Back+Select (+Up) held 5 s reboots (into PRF): the way out that needs
# neither the VM nor Bluetooth.
if(CONFIG_INPUT)
  target_sources(app PRIVATE src/reset_keys.c)
endif()
if(CONFIG_SANDOS_FALLBACK)
  target_sources(app PRIVATE src/fallback.c)
endif()
if(SANDOS_MAIN STREQUAL "test_runner")
  include(cmake/erlang_tests.cmake)
endif()
target_include_directories(app PRIVATE platform bindings ${CMAKE_BINARY_DIR}/sandos)
# sandos_build.h: which build this is, for crash reports.
add_custom_target(sandos_build_version
  COMMAND ${CMAKE_COMMAND} -DROOT=${CMAKE_CURRENT_LIST_DIR}/.. -DOUT=${CMAKE_BINARY_DIR}/sandos/sandos_build.h
          -P ${CMAKE_CURRENT_LIST_DIR}/cmake/build_version.cmake
  BYPRODUCTS ${CMAKE_BINARY_DIR}/sandos/sandos_build.h)
add_dependencies(app sandos_build_version)
target_link_libraries(app PRIVATE libAtomVM)

# ---- Embedded system pack -------------------------------------------------

if(NOT DEFINED SANDOS_AVM)
  set(SANDOS_AVM ${CMAKE_CURRENT_LIST_DIR}/../build/avm/hello.avm)
endif()
get_filename_component(SANDOS_AVM ${SANDOS_AVM} ABSOLUTE)
if(NOT EXISTS ${SANDOS_AVM})
  message(FATAL_ERROR "SANDOS_AVM ${SANDOS_AVM} does not exist: run tools/build-avm.sh first")
endif()
message(STATUS "System pack: ${SANDOS_AVM}")
set_source_files_properties(src/avm_blob.S PROPERTIES
  COMPILE_DEFINITIONS "SANDOS_AVM_PATH=\"${SANDOS_AVM}\""
  OBJECT_DEPENDS ${SANDOS_AVM})
