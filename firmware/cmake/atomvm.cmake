# SPDX-License-Identifier: Apache-2.0
#
# Builds libAtomVM from ${ATOMVM_BASE} plus our "pebbleos" platform library,
# with the PebbleOS compile flags, and adds both to the firmware link.

set(AVM_PLATFORM_DIR ${CMAKE_CURRENT_LIST_DIR}/../platform)

# One scheduler thread on a single-core SoC; the task driver lets other
# threads (BT host, work queues) post messages to processes.
set(AVM_DISABLE_SMP ON CACHE BOOL "" FORCE)
set(AVM_DISABLE_TASK_DRIVER OFF CACHE BOOL "" FORCE)
set(AVM_DISABLE_JIT ON CACHE BOOL "" FORCE)
# Elixir code expects doubles. The watch FPU is single precision only, so
# doubles are software either way.
set(AVM_USE_32BIT_FLOAT OFF CACHE BOOL "" FORCE)
set(AVM_CREATE_STACKTRACES ON CACHE BOOL "" FORCE)
# Print a process's state when it dies of an exception.
set(AVM_PRINT_PROCESS_CRASH_DUMPS ON CACHE BOOL "")
set(AVM_PEDANTIC_WARNINGS OFF CACHE BOOL "" FORCE)
set(AVM_SYSTEM_ARCHITECTURE_STRING "arm-pebble-pebbleos" CACHE STRING "" FORCE)

# The feature probes compile but do not link (static-library try_compile),
# so every POSIX call looks available. There is no POSIX file layer on
# PebbleOS: files go through our own bindings onto PFS instead.
foreach(sym OPEN OPENDIR CLOSE CLOSEDIR MKFIFO MKDIR READDIR LSEEK PREAD PWRITE
            FSYNC FTRUNCATE RENAME STAT FSTAT UNLINK RMDIR EXECVE KILL TCGETATTR
            CLOSEFROM GETCWD SCHED_YIELD POSIX_SPAWN_CLOEXEC_DEFAULT CLOCK_SETTIME
            SETTIMEOFDAY SOCKET SELECT)
  set(HAVE_${sym} "" CACHE INTERNAL "" FORCE)
endforeach()

# libAtomVM probes for lock-free pointer atomics with try_compile, which
# does not see the -mcpu flags PebbleOS adds per directory. Cortex-M33
# (ARMv8-M mainline) and host builds have them.
if(CONFIG_ARMV8_M_MAINLINE OR CONFIG_CPU_CORTEX_M4 OR CONFIG_CPU_CORTEX_M7 OR CONFIG_ARCH_POSIX)
  set(ATOMIC_POINTER_LOCK_FREE_IS_TWO 1 CACHE INTERNAL "" FORCE)
endif()

# libAtomVM's CMakeLists tests CMAKE_C_FLAGS with an unquoted MATCHES.
if(NOT CMAKE_C_FLAGS)
  set(CMAKE_C_FLAGS " ")
endif()

list(APPEND CMAKE_MODULE_PATH ${ATOMVM_BASE}/CMakeModules)
add_subdirectory(${ATOMVM_BASE}/src/libAtomVM ${CMAKE_BINARY_DIR}/libAtomVM)

# AtomVM is C11 code; PebbleOS builds everything as c23.
target_compile_options(libAtomVM PRIVATE
  $<$<COMPILE_LANGUAGE:C>:-std=gnu11>
  -Wno-error -Wno-unused-parameter -Wno-sign-compare -Wno-pointer-arith)
target_compile_definitions(libAtomVM PUBLIC AVM_NO_JIT)
target_include_directories(libAtomVM PUBLIC ${AVM_PLATFORM_DIR})
target_compile_definitions(libAtomVM PUBLIC SANDOS_EVENT_QUEUE_LEN=${CONFIG_SANDOS_EVENT_QUEUE_LEN})

# The platform: sys.c and friends. It sees PebbleOS's headers.
add_library(libAtomVMpebbleos STATIC
  ${AVM_PLATFORM_DIR}/sys.c
  ${AVM_PLATFORM_DIR}/platform_nifs.c
  ${AVM_PLATFORM_DIR}/board_info.c
  ${AVM_PLATFORM_DIR}/crash_hook.c
  ${CMAKE_CURRENT_LIST_DIR}/../bindings/bindings.c
  ${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_time.c
  $<$<BOOL:${CONFIG_DISPLAY}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_display.c>
  $<$<BOOL:${CONFIG_DISPLAY}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/pbf_font.c>
  $<$<BOOL:${CONFIG_DISPLAY}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/text.c>
  $<$<BOOL:${CONFIG_INPUT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_input.c>
  ${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_power.c
  ${CMAKE_CURRENT_LIST_DIR}/../bindings/wakes.c
  $<$<BOOL:${CONFIG_SANDOS_FUEL_GAUGE}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/gauge.c>
  $<$<BOOL:${CONFIG_SETTINGS}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_storage.c>
  $<$<BOOL:${CONFIG_SETTINGS}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_storage_flash.c>
  $<$<BOOL:${CONFIG_SENSOR_ACCEL}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_accel.c>
  $<$<BOOL:${CONFIG_PP}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_pp.c>
  $<$<BOOL:${CONFIG_PP}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_pp_link.c>
  $<$<BOOL:${CONFIG_PP}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_fw.c>
  $<$<BOOL:${CONFIG_PP}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_fw_flash.c>
  $<$<BOOL:${CONFIG_BT_ANCS_CLIENT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_ancs.c>
  $<$<BOOL:${CONFIG_BT_ANCS_CLIENT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_ancs_link.c>
  $<$<BOOL:${CONFIG_BT_AMS_CLIENT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_ams.c>
  $<$<BOOL:${CONFIG_BT_AMS_CLIENT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_ams_link.c>
  $<$<BOOL:${CONFIG_BT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_bt.c>
  $<$<BOOL:${CONFIG_BT}>:${CMAKE_CURRENT_LIST_DIR}/../bindings/sandos_bt_link.c>
)
target_include_directories(libAtomVMpebbleos PUBLIC ${CMAKE_CURRENT_LIST_DIR}/../bindings)
# boot_bits.h, for sandos_sys:reboot/1 and sandos_sys:boot_bits/0
target_include_directories(libAtomVMpebbleos PRIVATE ${CMAKE_CURRENT_LIST_DIR}/../src)
# TLSF asserts on heap misuse; keep them on.
set_source_files_properties(${CMAKE_CURRENT_LIST_DIR}/../third_party/tlsf/tlsf.c PROPERTIES
  COMPILE_OPTIONS "-Wno-unused-function;-Wno-sign-compare")
target_link_libraries(libAtomVMpebbleos PRIVATE pbl_interface)
target_link_libraries(libAtomVMpebbleos PUBLIC libAtomVM)
target_compile_options(libAtomVMpebbleos PRIVATE -Wno-error -Wno-unused-parameter)
add_dependencies(libAtomVMpebbleos pbl_generated_headers)

# The VM heap: TLSF over RAM reserved at the end of SRAM.
add_library(sandos_vm_heap STATIC
  ${AVM_PLATFORM_DIR}/vm_heap.c
  ${CMAKE_CURRENT_LIST_DIR}/../third_party/tlsf/tlsf.c
)
target_include_directories(sandos_vm_heap PRIVATE ${CMAKE_CURRENT_LIST_DIR}/../third_party/tlsf)
target_link_libraries(sandos_vm_heap PRIVATE pbl_interface)
target_compile_options(sandos_vm_heap PRIVATE -Wno-error -Wno-unused-parameter -Wno-sign-compare)
add_dependencies(sandos_vm_heap pbl_generated_headers)

# Every allocation libAtomVM and the platform make goes to the VM heap, not
# the kernel heap: rename their malloc family references in the archives.
# (A -Dmalloc= define would also rename __attribute__((malloc)).)
set(SANDOS_VM_HEAP_SYMS ${CMAKE_CURRENT_BINARY_DIR}/vm_heap.syms)
file(WRITE ${SANDOS_VM_HEAP_SYMS}
  "malloc sandos_malloc\ncalloc sandos_calloc\nrealloc sandos_realloc\nfree sandos_free\nstrdup sandos_strdup\nstrndup sandos_strndup\n")
# libAtomVM's target lives in another directory, so the renamed copies are
# produced next to it and imported.
set(SANDOS_VM_LIBS "")
foreach(lib libAtomVM libAtomVMpebbleos)
  set(out ${CMAKE_CURRENT_BINARY_DIR}/${lib}_vmheap.a)
  add_custom_command(OUTPUT ${out}
    COMMAND ${CMAKE_OBJCOPY} --redefine-syms=${SANDOS_VM_HEAP_SYMS} $<TARGET_FILE:${lib}> ${out}
    DEPENDS ${lib} ${SANDOS_VM_HEAP_SYMS}
    COMMENT "Pointing ${lib} at the VM heap"
    VERBATIM)
  add_custom_target(${lib}_vmheap_gen DEPENDS ${out})
  add_library(${lib}_vmheap STATIC IMPORTED GLOBAL)
  set_target_properties(${lib}_vmheap PROPERTIES IMPORTED_LOCATION ${out})
  add_dependencies(${lib}_vmheap ${lib}_vmheap_gen)
  list(APPEND SANDOS_VM_LIBS ${lib}_vmheap)
endforeach()

# PebbleOS links its static libraries in one group at the end.
set_property(GLOBAL APPEND PROPERTY PBL_STATIC_LIBS ${SANDOS_VM_LIBS} sandos_vm_heap)

# The VM heap: RAM at the end of SRAM, taken from the kernel's heap.
pbl_linker_sources(memory ${CMAKE_CURRENT_LIST_DIR}/../linker/vm_ram.ld)
pbl_linker_sources(footer ${CMAKE_CURRENT_LIST_DIR}/../linker/vm_ram_check.ld)

# A process that dies of an error: platform/crash_hook.c first.
pbl_link_options(-Wl,--wrap=mailbox_crashdump)

# picolibc's default printf has no floating point; AtomVM formats floats
# with snprintf (float_to_binary/list, io_lib).
pbl_link_options(-DPICOLIBC_DOUBLE_PRINTF_SCANF)

# Fonts: PebbleOS's own PBF system fonts, linked into flash and read in
# place. Each is an atom named after its file, lower case (gothic_24_bold).
set(SANDOS_FONTS
  GOTHIC_14.pbf
  GOTHIC_14_BOLD.pbf
  GOTHIC_18.pbf
  GOTHIC_18_BOLD.pbf
  GOTHIC_24.pbf
  GOTHIC_24_BOLD.pbf
  GOTHIC_28.pbf
  GOTHIC_28_BOLD.pbf
  GOTHIC_36_BOLD.pbf
  BITHAM_42_BOLD.pbf
  BITHAM_42_LIGHT.pbf
  LECO_42_NUMBERS.pbf
  LECO_60_NUMBERS_AM_PM.pbf
)
set(fonts_gen ${CMAKE_CURRENT_BINARY_DIR}/fonts)
set(fonts_inc "")
set(fonts_asm "    .section .rodata.sandos_fonts, \"a\"\n")
set(fonts_deps "")
function(sandos_font sym path)
  string(APPEND fonts_asm "    .balign 4\n    .global font_${sym}_start\nfont_${sym}_start:\n    .incbin \"${path}\"\n    .global font_${sym}_end\nfont_${sym}_end:\n")
  set(fonts_asm "${fonts_asm}" PARENT_SCOPE)
  set(fonts_deps ${fonts_deps} ${path} PARENT_SCOPE)
endfunction()
foreach(f ${SANDOS_FONTS})
  get_filename_component(stem ${f} NAME_WE)
  string(TOLOWER ${stem} sym)
  string(LENGTH ${sym} len)
  math(EXPR len_hex "${len}" OUTPUT_FORMAT HEXADECIMAL)
  string(REPLACE "0x" "\\x" len_esc ${len_hex})
  string(APPEND fonts_inc "FONT(${sym}, \"${len_esc}\" \"${sym}\")\n")
  sandos_font(${sym} ${PBL_BASE}/pebble/apps/normal/resources/base/pbf/${f})
endforeach()
# What those lack: PebbleOS's emoji, and letters of other scripts, made here.
foreach(size 14 18 24 28)
  string(APPEND fonts_inc "EMOJI(${size})\n")
  sandos_font(emoji_${size} ${PBL_BASE}/pebble/apps/normal/resources/base/pbf/EMOJI_${size}~color.pbf)
endforeach()
set(text_fonts "")
foreach(f 14 18 18_bold 24 24_bold 28 28_bold)
  string(TOUPPER ${f} upper)
  string(APPEND fonts_inc "MORE(${f})\n")
  sandos_font(text_${f} ${fonts_gen}/TEXT_${upper}.pbf)
  list(APPEND text_fonts ${fonts_gen}/TEXT_${upper}.pbf)
endforeach()
set(make_text_fonts ${CMAKE_CURRENT_LIST_DIR}/../../tools/make-text-fonts.py)
add_custom_command(OUTPUT ${text_fonts}
  COMMAND ${PYTHON_EXECUTABLE} ${make_text_fonts} ${PBL_BASE} ${fonts_gen}
  DEPENDS ${make_text_fonts} VERBATIM)
file(WRITE ${fonts_gen}/fonts.inc "${fonts_inc}")
# The loading screen's picture, from tools/make-splash.py.
set(splash_bin ${CMAKE_CURRENT_LIST_DIR}/../assets/splash.bin)
string(APPEND fonts_asm "    .global splash_start\nsplash_start:\n    .incbin \"${splash_bin}\"\n    .global splash_end\nsplash_end:\n")
list(APPEND fonts_deps ${splash_bin})
file(WRITE ${fonts_gen}/fonts.S "${fonts_asm}")
target_include_directories(libAtomVMpebbleos PRIVATE ${fonts_gen})
if(CONFIG_DISPLAY)
  target_sources(libAtomVMpebbleos PRIVATE ${fonts_gen}/fonts.S)
  set_source_files_properties(${fonts_gen}/fonts.S PROPERTIES OBJECT_DEPENDS "${fonts_deps}")
endif()
