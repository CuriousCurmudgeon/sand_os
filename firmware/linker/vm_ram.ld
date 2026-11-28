/*
 * SPDX-License-Identifier: Apache-2.0
 *
 * The AtomVM heap, at the end of RAM after the kernel's. Nothing is linked
 * into it; vm_heap.c hands it to TLSF at boot.
 */

__POS_VM_RAM_size__ = CONFIG_POS_VM_HEAP_SIZE;
__POS_VM_RAM_end__ = ORIGIN(RAM) + LENGTH(RAM);
__POS_VM_RAM__ = __POS_VM_RAM_end__ - __POS_VM_RAM_size__;

__kernel_ram_end__ = __POS_VM_RAM__;

ASSERT(CONFIG_POS_VM_HEAP_SIZE % 8 == 0, "CONFIG_POS_VM_HEAP_SIZE must be a multiple of 8")
