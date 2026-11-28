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

extern uint8_t __POS_VM_RAM__[];
extern uint8_t __POS_VM_RAM_end__[];

static tlsf_t s_tlsf;
static PBL_MUTEX_DEFINE(s_lock);
static struct pos_vm_heap_stats s_stats;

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

void pos_vm_heap_init(void)
{
    size_t size = (size_t) (__POS_VM_RAM_end__ - __POS_VM_RAM__);
    s_tlsf = tlsf_create_with_pool(__POS_VM_RAM__, size);
    if (!s_tlsf) {
        printf("pos: cannot create the VM heap at %p (%u bytes)\n", __POS_VM_RAM__, (unsigned) size);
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

void *pos_malloc(size_t size)
{
    lock();
    void *ptr = tlsf_malloc(s_tlsf, size ? size : 1);
    account_alloc(ptr);
    unlock();
    return ptr;
}

void *pos_calloc(size_t count, size_t size)
{
    size_t total;
    if (__builtin_mul_overflow(count, size, &total)) {
        return NULL;
    }
    void *ptr = pos_malloc(total);
    if (ptr) {
        memset(ptr, 0, total);
    }
    return ptr;
}

void *pos_realloc(void *ptr, size_t size)
{
    if (!ptr) {
        return pos_malloc(size);
    }
    if (size == 0) {
        pos_free(ptr);
        return NULL;
    }
    lock();
    size_t old = tlsf_block_size(ptr) + tlsf_alloc_overhead();
    void *new_ptr = tlsf_realloc(s_tlsf, ptr, size);
    if (new_ptr) {
        s_stats.used -= old;
        s_stats.allocs--;
        account_alloc(new_ptr);
    } else {
        s_stats.failures++;
    }
    unlock();
    return new_ptr;
}

void pos_free(void *ptr)
{
    if (!ptr) {
        return;
    }
    lock();
    account_free(ptr);
    tlsf_free(s_tlsf, ptr);
    unlock();
}

static void walker(void *ptr, size_t size, int used, void *user)
{
    (void) ptr;
    struct pos_vm_heap_stats *stats = user;
    if (!used) {
        stats->free += size;
        if (size > stats->largest_free) {
            stats->largest_free = size;
        }
    }
}

void pos_vm_heap_stats(struct pos_vm_heap_stats *stats)
{
    lock();
    *stats = s_stats;
    stats->free = 0;
    stats->largest_free = 0;
    tlsf_walk_pool(tlsf_get_pool(s_tlsf), walker, stats);
    unlock();
}

char *pos_strdup(const char *s)
{
    size_t len = strlen(s) + 1;
    char *dup = pos_malloc(len);
    if (dup) {
        memcpy(dup, s, len);
    }
    return dup;
}

char *pos_strndup(const char *s, size_t n)
{
    size_t len = strnlen(s, n);
    char *dup = pos_malloc(len + 1);
    if (dup) {
        memcpy(dup, s, len);
        dup[len] = '\0';
    }
    return dup;
}
