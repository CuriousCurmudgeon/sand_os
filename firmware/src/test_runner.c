/*
 * AtomVM's erlang_tests on PebbleOS.
 *
 * Built in place of main.c with -DSANDOS_MAIN=test_runner. A port of
 * test_atom() in third_party/atomvm/tests/test.c: every test module runs in a fresh
 * GlobalContext, its start/0 must return the integer the upstream table
 * expects. The table itself is extracted from test.c at configure time.
 *
 * On top of upstream, every test is checked for VM heap leaks: the heap
 * must be back to where it was once the GlobalContext is destroyed.
 *
 * Parts adapted from AtomVM's tests/test.c:
 * Copyright 2017 Davide Bettio <davide@uninstall.it>
 *
 * SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
 */

#include <limits.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include <pbl/kernel/time.h>

#include <avmpack.h>
#include <context.h>
#include <globalcontext.h>
#include <module.h>
#include <term.h>
#include <utils.h>

#include "boot.h"
#include "pebbleos_sys.h"
#include "vm_heap.h"

extern const uint8_t sandos_avm_start[];
extern const uint8_t sandos_avm_end[];

struct Test
{
    const char *test_module;
    int32_t expected_value;
    bool skip_atom;
    bool skip_beam;
};

#define TEST_CASE(module) { #module, 0, false, false }
#define TEST_CASE_EXPECTED(module, expected) { #module, expected, false, false }
#define TEST_CASE_ATOMVM_ONLY(module, expected) { #module, expected, false, true }
#define TEST_CASE_COND(module, expected, skip) { #module, expected, skip, false }

#ifndef AVM_NO_SMP
#define SKIP_SMP false
#else
#define SKIP_SMP true
#endif

#ifndef AVM_CREATE_STACKTRACES
#define SKIP_STACKTRACES true
#else
#define SKIP_STACKTRACES false
#endif

static struct Test tests[] = {
#include "erlang_tests_table.inc"
};

/*
 * Tests that need what this platform does not have (yet). Each entry says
 * why; the runner reports them as skipped, not passed.
 */
static const char *const platform_skips[] = {
#include "erlang_tests_skips.inc"
    NULL
};

static bool is_platform_skip(const char *name)
{
    for (const char *const *s = platform_skips; *s; s++) {
        if (strcmp(*s, name) == 0) {
            return true;
        }
    }
    return false;
}

enum Outcome
{
    OUTCOME_PASS,
    OUTCOME_FAIL,
    OUTCOME_LEAK,
};

static enum Outcome run_test(const struct Test *test, const void *avm, uint32_t avm_size)
{
    char name[128];
    snprintf(name, sizeof(name), "%s.beam", test->test_module);

    const void *beam;
    uint32_t beam_size;
    if (!avmpack_find_section_by_name(avm, name, &beam, &beam_size)) {
        printf("  %s not in the pack\n", name);
        return OUTCOME_FAIL;
    }

    struct sandos_vm_heap_stats before;
    sandos_vm_heap_stats(&before);
    uint32_t seq = sandos_vm_heap_trace_seq();

    GlobalContext *glb = globalcontext_new();
    // The whole pack is visible, so a test can load other modules.
    struct ConstAVMPack *pack = sandos_malloc(sizeof(struct ConstAVMPack));
    avmpack_data_init(&pack->base, &const_avm_pack_info);
    pack->base.data = avm;
    pack->base.in_use = true;
    synclist_append(&glb->avmpack_data, &pack->base.avmpack_head);

    Module *mod = module_new_from_iff_binary(glb, beam, beam_size);
    if (IS_NULL_PTR(mod)) {
        printf("  cannot load %s\n", name);
        globalcontext_destroy(glb);
        return OUTCOME_FAIL;
    }
    globalcontext_insert_module(glb, mod);
    Context *ctx = context_new(glb);
    ctx->leader = 1;

    context_execute_loop(ctx, mod, "start", 0);

    enum Outcome outcome = OUTCOME_PASS;
    if (!term_is_any_integer(ctx->x[0])) {
        printf("  expected %ld but the result is not an integer\n", (long) test->expected_value);
        outcome = OUTCOME_FAIL;
    } else {
        int32_t value = (int32_t) term_maybe_unbox_int(ctx->x[0]);
        if (value != test->expected_value) {
            printf("  expected %ld, got %ld\n", (long) test->expected_value, (long) value);
            outcome = OUTCOME_FAIL;
        }
    }

    context_destroy(ctx);
    globalcontext_destroy(glb);

    struct sandos_vm_heap_stats after;
    sandos_vm_heap_stats(&after);
    if (outcome == OUTCOME_PASS && after.allocs != before.allocs) {
        printf("  leak: %ld allocations, %ld bytes\n",
            (long) after.allocs - (long) before.allocs,
            (long) after.used - (long) before.used);
        sandos_vm_heap_trace_dump(seq);
        outcome = OUTCOME_LEAK;
    }
    return outcome;
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    sandos_vm_heap_init();
    sandos_boot_clock();

    const void *avm = sandos_avm_start;
    uint32_t avm_size = (uint32_t) (sandos_avm_end - sandos_avm_start);
    if (!avmpack_is_valid(avm, avm_size)) {
        printf("erlang_tests: invalid pack\n");
        return 0;
    }

    unsigned passed = 0, failed = 0, leaked = 0, skipped = 0;
    uint64_t t0 = pbl_uptime_ms();
    printf("erlang_tests: start\n");

    for (const struct Test *test = tests; test->test_module; test++) {
        if (test->skip_atom) {
            printf("%-40s SKIPPED\n", test->test_module);
            skipped++;
            continue;
        }
        if (is_platform_skip(test->test_module)) {
            printf("%-40s SKIPPED (platform)\n", test->test_module);
            skipped++;
            continue;
        }
        printf("%s\n", test->test_module);
        uint64_t t = pbl_uptime_ms();
        enum Outcome outcome = run_test(test, avm, avm_size);
        unsigned ms = (unsigned) (pbl_uptime_ms() - t);
        switch (outcome) {
            case OUTCOME_PASS:
                printf("%-40s OK (%u ms)\n", test->test_module, ms);
                passed++;
                break;
            case OUTCOME_LEAK:
                printf("%-40s LEAK (%u ms)\n", test->test_module, ms);
                leaked++;
                break;
            default:
                printf("%-40s FAILED (%u ms)\n", test->test_module, ms);
                failed++;
                break;
        }
    }

    struct sandos_vm_heap_stats stats;
    sandos_vm_heap_stats(&stats);
    printf("erlang_tests: %u passed, %u failed, %u leaked, %u skipped in %lu ms; "
           "VM heap peak %u of %u\n",
        passed, failed, leaked, skipped, (unsigned long) (pbl_uptime_ms() - t0),
        (unsigned) stats.high_water, (unsigned) stats.size);
    printf("erlang_tests: %s\n", failed == 0 && leaked == 0 ? "PASS" : "FAIL");
    return 0;
}
