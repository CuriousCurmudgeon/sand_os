/*
 * The AtomVM heap: a TLSF pool over the RAM reserved by linker/vm_ram.ld.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "vm_heap.h"

#include <stdio.h>
#include <string.h>

#include <pbl/kernel/mutex.h>

#include "tlsf.h"

extern uint8_t __SANDOS_VM_RAM__[];
extern uint8_t __SANDOS_VM_RAM_end__[];

static tlsf_t s_tlsf;

#ifdef CONFIG_SANDOS_VM_HEAP_TRACE
// Who allocated each live block, to find leaks: a fixed table, scanned
// linearly. Debug builds only.
#define TRACE_SLOTS 2048
struct trace_slot
{
    void *ptr;
    uintptr_t caller;
    uint32_t seq;
    uint32_t size;
};
static struct trace_slot s_trace[TRACE_SLOTS];
static uint32_t s_seq;

static void trace_add(void *ptr, uintptr_t caller, size_t size)
{
    for (int i = 0; i < TRACE_SLOTS; i++) {
        if (!s_trace[i].ptr) {
            s_trace[i] = (struct trace_slot) { ptr, caller, ++s_seq, (uint32_t) size };
            return;
        }
    }
}

static void trace_remove(void *ptr)
{
    for (int i = 0; i < TRACE_SLOTS; i++) {
        if (s_trace[i].ptr == ptr) {
            s_trace[i].ptr = NULL;
            return;
        }
    }
}

uint32_t sandos_vm_heap_trace_seq(void)
{
    return s_seq;
}

void sandos_vm_heap_trace_dump(uint32_t since)
{
    for (int i = 0; i < TRACE_SLOTS; i++) {
        if (s_trace[i].ptr && s_trace[i].seq > since) {
            printf("  live #%lu %p %lu bytes from %p\n", (unsigned long) s_trace[i].seq,
                s_trace[i].ptr, (unsigned long) s_trace[i].size, (void *) s_trace[i].caller);
        }
    }
}
#define TRACE_ADD(p, s) trace_add((p), caller, (s))
#define TRACE_REMOVE(p) trace_remove(p)
#else
uint32_t sandos_vm_heap_trace_seq(void)
{
    return 0;
}

void sandos_vm_heap_trace_dump(uint32_t since)
{
    (void) since;
}
#define TRACE_ADD(p, s)
#define TRACE_REMOVE(p)
#endif
static PBL_MUTEX_DEFINE(s_lock);
static struct sandos_vm_heap_stats s_stats;

// Other threads allocate too: the task driver builds messages for
// processes on the thread that sends them.
static inline void lock(void)
{
    pbl_mutex_lock(&s_lock, PBL_FOREVER);
}

static inline void unlock(void)
{
    pbl_mutex_unlock(&s_lock);
}

void sandos_vm_heap_init(void)
{
    size_t size = (size_t) (__SANDOS_VM_RAM_end__ - __SANDOS_VM_RAM__);
    s_tlsf = tlsf_create_with_pool(__SANDOS_VM_RAM__, size);
    if (!s_tlsf) {
        printf("sandos: cannot create the VM heap at %p (%u bytes)\n", __SANDOS_VM_RAM__, (unsigned) size);
        return;
    }
    s_stats.size = size - tlsf_size() - tlsf_pool_overhead();
}

static void account_alloc(void *ptr)
{
    if (ptr) {
        s_stats.used += tlsf_block_size(ptr) + tlsf_alloc_overhead();
        s_stats.allocs++;
        if (s_stats.used > s_stats.high_water) {
            s_stats.high_water = s_stats.used;
        }
    } else {
        s_stats.failures++;
    }
}

static void account_free(void *ptr)
{
    if (ptr) {
        s_stats.used -= tlsf_block_size(ptr) + tlsf_alloc_overhead();
        s_stats.allocs--;
    }
}

static void *malloc_from(size_t size, uintptr_t caller)
{
    (void) caller;
    lock();
    void *ptr = tlsf_malloc(s_tlsf, size ? size : 1);
    account_alloc(ptr);
    if (ptr) {
        TRACE_ADD(ptr, size);
    }
    unlock();
    return ptr;
}

void *sandos_malloc(size_t size)
{
    return malloc_from(size, (uintptr_t) __builtin_return_address(0));
}

void *sandos_calloc(size_t count, size_t size)
{
    size_t total;
    if (__builtin_mul_overflow(count, size, &total)) {
        return NULL;
    }
    void *ptr = malloc_from(total, (uintptr_t) __builtin_return_address(0));
    if (ptr) {
        memset(ptr, 0, total);
    }
    return ptr;
}

void *sandos_realloc(void *ptr, size_t size)
{
    uintptr_t caller = (uintptr_t) __builtin_return_address(0);
    (void) caller;
    if (!ptr) {
        return malloc_from(size, caller);
    }
    if (size == 0) {
        sandos_free(ptr);
        return NULL;
    }
    lock();
    size_t old = tlsf_block_size(ptr) + tlsf_alloc_overhead();
    void *new_ptr = tlsf_realloc(s_tlsf, ptr, size);
    if (new_ptr) {
        s_stats.used -= old;
        s_stats.allocs--;
        account_alloc(new_ptr);
        TRACE_REMOVE(ptr);
        TRACE_ADD(new_ptr, size);
    } else {
        s_stats.failures++;
    }
    unlock();
    return new_ptr;
}

void sandos_free(void *ptr)
{
    if (!ptr) {
        return;
    }
    lock();
    TRACE_REMOVE(ptr);
    account_free(ptr);
    tlsf_free(s_tlsf, ptr);
    unlock();
}

static void walker(void *ptr, size_t size, int used, void *user)
{
    (void) ptr;
    struct sandos_vm_heap_stats *stats = user;
    if (!used) {
        stats->free += size;
        if (size > stats->largest_free) {
            stats->largest_free = size;
        }
    }
}

void sandos_vm_heap_stats(struct sandos_vm_heap_stats *stats)
{
    lock();
    *stats = s_stats;
    stats->free = 0;
    stats->largest_free = 0;
    tlsf_walk_pool(tlsf_get_pool(s_tlsf), walker, stats);
    unlock();
}

char *sandos_strdup(const char *s)
{
    size_t len = strlen(s) + 1;
    char *dup = malloc_from(len, (uintptr_t) __builtin_return_address(0));
    if (dup) {
        memcpy(dup, s, len);
    }
    return dup;
}

char *sandos_strndup(const char *s, size_t n)
{
    size_t len = strnlen(s, n);
    char *dup = malloc_from(len + 1, (uintptr_t) __builtin_return_address(0));
    if (dup) {
        memcpy(dup, s, len);
        dup[len] = '\0';
    }
    return dup;
}
