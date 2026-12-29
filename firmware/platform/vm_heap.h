/*
 * The AtomVM heap: a TLSF pool over the RAM reserved by linker/vm_ram.ld.
 *
 * libAtomVM and the platform are compiled with malloc/calloc/realloc/free
 * defined to these functions, so every VM allocation comes from this pool
 * and the kernel heap stays for drivers and subsystems.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_VM_HEAP_H_
#define _SANDOS_VM_HEAP_H_

#include <stddef.h>
#include <stdint.h>

void sandos_vm_heap_init(void);

void *sandos_malloc(size_t size);
void *sandos_calloc(size_t count, size_t size);
void *sandos_realloc(void *ptr, size_t size);
void sandos_free(void *ptr);
char *sandos_strdup(const char *s);
char *sandos_strndup(const char *s, size_t n);

struct sandos_vm_heap_stats
{
    size_t size;        /* usable bytes in the pool */
    size_t used;        /* bytes in allocated blocks, headers included */
    size_t high_water;  /* peak of used */
    size_t free;        /* bytes in free blocks */
    size_t largest_free;
    uint32_t allocs;    /* live allocations */
    uint32_t failures;  /* allocations that returned NULL */
};

void sandos_vm_heap_stats(struct sandos_vm_heap_stats *stats);

/* With CONFIG_SANDOS_VM_HEAP_TRACE: a sequence number that grows with every
 * allocation, and a dump of the live blocks allocated after one, with the
 * address of their caller. No-ops otherwise. */
uint32_t sandos_vm_heap_trace_seq(void);
void sandos_vm_heap_trace_dump(uint32_t since);

#endif
