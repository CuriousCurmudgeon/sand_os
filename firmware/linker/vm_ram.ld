/*
 * SPDX-License-Identifier: Apache-2.0
 *
 * The AtomVM heap, at the end of RAM after the kernel's. Nothing is linked
 * into it; vm_heap.c hands it to TLSF at boot.
 */

__SANDOS_VM_RAM_size__ = CONFIG_SANDOS_VM_HEAP_SIZE;
__SANDOS_VM_RAM_end__ = ORIGIN(RAM) + LENGTH(RAM);
__SANDOS_VM_RAM__ = __SANDOS_VM_RAM_end__ - __SANDOS_VM_RAM_size__;

__kernel_ram_end__ = __SANDOS_VM_RAM__;

ASSERT(CONFIG_SANDOS_VM_HEAP_SIZE % 8 == 0, "CONFIG_SANDOS_VM_HEAP_SIZE must be a multiple of 8")
