/* SPDX-License-Identifier: Apache-2.0 */
ASSERT(_heap_end - _heap_start >= CONFIG_SANDOS_KERNEL_HEAP_MIN,
       "CONFIG_SANDOS_VM_HEAP_SIZE leaves the kernel heap smaller than CONFIG_SANDOS_KERNEL_HEAP_MIN")
