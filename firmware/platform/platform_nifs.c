/*
 * AtomVM platform for PebbleOS: platform NIFs.
 *
 * SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef CONFIG_RNG
#include <pbl/drivers/rng.h>
#endif
#include <pbl/input/input.h>
#include <pbl/kernel/debug.h>
#include <pbl/kernel/fatal.h>
#include <pbl/kernel/heap.h>
#include <pbl/kernel/malloc.h>
#include <pbl/kernel/reboot.h>
#include <pbl/kernel/time.h>
#include <pbl/crc/crc.h>
#include <pbl/version.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <nifs.h>
#include <platform_nifs.h>
#include <memory.h>
#include <term.h>

#define VALIDATE_VALUE(value, verify_function) \
    if (UNLIKELY(!verify_function((value)))) { \
        RAISE_ERROR(BADARG_ATOM);              \
    }

#include "bindings.h"
#include "board_info.h"
#include "boot_bits.h"
#include "crash.h"
#ifdef CONFIG_SANDOS_FALLBACK
#include "fallback.h"
#endif
#include "pebbleos_sys.h"
#include "vm_heap.h"

static term nif_atomvm_platform(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    return globalcontext_make_atom(ctx->global, ATOM_STR("\x8", "pebbleos"));
}

static const struct Nif atomvm_platform_nif = {
    .base.type = NIFFunctionType,
    .nif_ptr = nif_atomvm_platform
};

// Random words: the hardware generator, or a xorshift seeded from the
// cycle counter where there is none (it is not for cryptography then).
static uint32_t random_word(void)
{
#ifdef CONFIG_RNG
    uint32_t r;
    if (pbl_rng_read(RNG, &r, sizeof(r)) == 0) {
        return r;
    }
#endif
    static uint32_t state;
    if (state == 0) {
        state = pbl_cycle_get_32() ^ (uint32_t) pbl_uptime_ms() ^ 0x9e3779b9u;
        if (state == 0) {
            state = 1;
        }
    }
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
}

static term nif_atomvm_random(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (UNLIKELY(memory_ensure_free(ctx, BOXED_INT64_SIZE) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_make_maybe_boxed_int64((avm_int64_t) random_word(), &ctx->heap);
}

static term nif_atomvm_rand_bytes(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    VALIDATE_VALUE(argv[0], term_is_integer);
    avm_int_t len = term_to_int(argv[0]);
    if (UNLIKELY(len < 0)) {
        RAISE_ERROR(BADARG_ATOM);
    }
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(len)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term bin = term_create_uninitialized_binary(len, &ctx->heap, ctx->global);
    uint8_t *data = (uint8_t *) term_binary_data(bin);
    for (avm_int_t i = 0; i < len; i += 4) {
        uint32_t r = random_word();
        size_t n = (size_t) (len - i) < 4 ? (size_t) (len - i) : 4;
        memcpy(data + i, &r, n);
    }
    return bin;
}

static const struct Nif atomvm_random_nif = {
    .base.type = NIFFunctionType,
    .nif_ptr = nif_atomvm_random
};

static const struct Nif atomvm_rand_bytes_nif = {
    .base.type = NIFFunctionType,
    .nif_ptr = nif_atomvm_rand_bytes
};

// sandos_debug:heap_trace_seq() -> integer(), sandos_debug:heap_trace_dump(Seq) -> ok:
// with CONFIG_SANDOS_VM_HEAP_TRACE, print the live VM heap blocks allocated
// after Seq with their callers (resolve with addr2line).
static term nif_heap_trace_seq(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (UNLIKELY(memory_ensure_free(ctx, BOXED_INT64_SIZE) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_make_maybe_boxed_int64(sandos_vm_heap_trace_seq(), &ctx->heap);
}

static term nif_heap_trace_dump(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    VALIDATE_VALUE(argv[0], term_is_any_integer);
    sandos_vm_heap_trace_dump((uint32_t) term_maybe_unbox_int64(argv[0]));
    return OK_ATOM;
}

// sandos_debug:print_threads() -> ok: print every thread's stack that was never
// used, and the kernel heap (the VM's is in erlang:system_info/1).
static term nif_print_threads(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    static struct pbl_thread_stats threads[24];
    size_t n = pbl_thread_stats_snapshot(threads, sizeof(threads) / sizeof(threads[0]), NULL);
    for (size_t i = 0; i < n; i++) {
        struct pbl_thread_stack_info stack;
        pbl_thread_stack_info(threads[i].thread, &stack);
        printf("sandos: thread %s: %u of %u B of stack never used\n", threads[i].name, (unsigned) stack.high_water,
            (unsigned) stack.size);
    }
    unsigned int used, free, max_free;
    pbl_heap_stats(pbl_malloc_heap(), &used, &free, &max_free);
    printf("sandos: kernel heap: %u B used, %u B free, %u B in one block\n", used, free, max_free);
    return OK_ATOM;
}

// sandos_sys:board() -> binary(): the PebbleOS board this firmware was built
// for, with its revision and core: e.g. <<"qemu_pebble/m33">> or
// <<"obelix@pvt">>.
static term nif_board(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    size_t len = strlen(CONFIG_BOARD_TARGET);
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(len)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_from_literal_binary(CONFIG_BOARD_TARGET, len, &ctx->heap, ctx->global);
}

// sandos_sys:hw_platform() -> integer(): PebbleOS's number for the hardware
// revision, by which phone apps know the watch.
static term nif_hw_platform(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    return term_from_int(sandos_hw_platform());
}

// sandos_sys:serial() -> binary(): the serial number from the factory, or a
// placeholder in the emulator.
static term nif_serial(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(SANDOS_SERIAL_LEN)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_from_literal_binary(sandos_serial_number(), SANDOS_SERIAL_LEN, &ctx->heap, ctx->global);
}

// sandos_sys:os_version() -> {{Major, Minor, Patch}, Commit, Timestamp}: the
// PebbleOS this firmware is built on.
static term nif_os_version(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    size_t len = strlen(PBL_VERSION_GIT_SHA);
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(3) * 2 + term_binary_heap_size(len) + BOXED_INT64_SIZE)
            != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term v = term_alloc_tuple(3, &ctx->heap);
    term_put_tuple_element(v, 0, term_from_int(PBL_VERSION_MAJOR));
    term_put_tuple_element(v, 1, term_from_int(PBL_VERSION_MINOR));
    term_put_tuple_element(v, 2, term_from_int(PBL_VERSION_PATCH));
    term t = term_alloc_tuple(3, &ctx->heap);
    term_put_tuple_element(t, 0, v);
    term_put_tuple_element(t, 1, term_from_literal_binary(PBL_VERSION_GIT_SHA, len, &ctx->heap, ctx->global));
    term_put_tuple_element(t, 2, term_make_maybe_boxed_int64(PBL_VERSION_TIMESTAMP, &ctx->heap));
    return t;
}

// sandos_sys:firmware_slot() -> 0 | 1 | undefined: the bootloader's slot this
// firmware is linked for, undefined without the bootloader.
static term nif_firmware_slot(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
#ifdef CONFIG_SANDOS_PBLBOOT
    return term_from_int(CONFIG_FIRMWARE_SLOT);
#else
    return UNDEFINED_ATOM;
#endif
}

// sandos_sys:color() -> integer(): the case's colour, 0 if unknown.
static term nif_color(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    return term_from_int(sandos_watch_color());
}

// sandos_sys:recovery_version() -> {Tag, Commit, Timestamp} | undefined
static term nif_recovery_version(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    struct sandos_fw_version v;
    if (!sandos_recovery_version(&v)) {
        return UNDEFINED_ATOM;
    }
    size_t tag_len = strlen(v.tag);
    size_t commit_len = strlen(v.commit);
    if (UNLIKELY(memory_ensure_free(ctx,
            TUPLE_SIZE(3) + term_binary_heap_size(tag_len) + term_binary_heap_size(commit_len) + BOXED_INT64_SIZE)
            != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(3, &ctx->heap);
    term_put_tuple_element(t, 0, term_from_literal_binary(v.tag, tag_len, &ctx->heap, ctx->global));
    term_put_tuple_element(t, 1, term_from_literal_binary(v.commit, commit_len, &ctx->heap, ctx->global));
    term_put_tuple_element(t, 2, term_make_maybe_boxed_int64(v.timestamp, &ctx->heap));
    return t;
}

// sandos_sys:crc32_legacy(Binary) -> integer(): Pebble's legacy CRC32 (the
// STM32 one), as Put Bytes uses.
static term nif_crc32_legacy(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    VALIDATE_VALUE(argv[0], term_is_binary);
    uint32_t crc = pbl_crc32_legacy(term_binary_data(argv[0]), term_binary_size(argv[0]));
    if (UNLIKELY(memory_ensure_free(ctx, BOXED_INT64_SIZE) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_make_maybe_boxed_int64(crc, &ctx->heap);
}

// sandos_sys:boot_bits() -> {AtBoot, Now}: the bootloader's boot bits register
// when the firmware started and now, or undefined where there is none.
static term nif_boot_bits(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (!sandos_boot_bits_supported()) {
        return UNDEFINED_ATOM;
    }
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2) + 2 * BOXED_INT64_SIZE) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(t, 0, term_make_maybe_boxed_int64(sandos_boot_bits_at_boot(), &ctx->heap));
    term_put_tuple_element(t, 1, term_make_maybe_boxed_int64(sandos_boot_bits(), &ctx->heap));
    return t;
}

// sandos_sys:build() -> binary(): the commit this firmware was built from.
static term nif_build(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    const char *build = sandos_build();
    size_t len = strlen(build);
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(len)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    return term_from_literal_binary(build, len, &ctx->heap, ctx->global);
}

// sandos_sys:last_crash() -> undefined | {Kind, Reason, A, B} | {.., Build}: what
// ended the last run, as in src/crash.h; with Build if it was the other slot's
// build, which gave up. The same until the next boot.
static term nif_last_crash(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    struct sandos_crash crash;
    if (!sandos_crash_last(&crash)) {
        return UNDEFINED_ATOM;
    }
    const char *build = NULL;
#ifdef CONFIG_SANDOS_FALLBACK
    if (crash.handed_over) {
        build = sandos_fallback_from();
    }
#endif
    if (crash.handed_over && !build) {
        build = "unknown";
    }
    size_t len = build ? strlen(build) : 0;
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(5) + term_binary_heap_size(len)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(build ? 5 : 4, &ctx->heap);
    if (build) {
        term_put_tuple_element(t, 4, term_from_literal_binary(build, len, &ctx->heap, ctx->global));
    }
    term_put_tuple_element(t, 0, term_from_int(crash.kind));
    term_put_tuple_element(t, 1, term_from_int(crash.reason));
    term_put_tuple_element(t, 2, term_from_int((avm_int_t) crash.a));
    term_put_tuple_element(t, 3, term_from_int((avm_int_t) crash.b));
    return t;
}

// sandos_sys:reboot(normal | recovery): reboot the watch. recovery has the
// stock bootloader start the recovery firmware (PRF), from which the phone
// app installs a firmware, as PebbleOS does for "reset into recovery".
static term nif_reboot(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x6", "normal"))) {
        sandos_boot_bits_reboot(false);
    }
    if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x8", "recovery"))) {
        sandos_boot_bits_reboot(true);
    }
    RAISE_ERROR(BADARG_ATOM);
}

// sandos_sys:power_off(): turn the watch off, as stock's Shut Down does. The
// back button turns it on again. Where the chip cannot (QEMU), it reboots.
static term nif_power_off(Context *ctx, int argc, term argv[])
{
    UNUSED(ctx);
    UNUSED(argc);
    UNUSED(argv);
    printf("sandos: turning off\n");
    pbl_power_off();
}

#ifdef CONFIG_SOC_QEMU_PEBBLE
// sandos_debug:crash(fault | panic | abort): crash the firmware, for
// tools/crash-check.sh. Emulator builds only.
static __attribute__((noinline)) void sandos_debug_fault(void)
{
    __asm__ volatile("udf #0");
}

static __attribute__((noinline)) void sandos_debug_panic(void)
{
    pbl_panic("on purpose");
}

static __attribute__((noinline)) void sandos_debug_abort(void)
{
    abort();
}

static term nif_debug_crash(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x5", "fault"))) {
        sandos_debug_fault();
    } else if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x5", "panic"))) {
        sandos_debug_panic();
    } else if (argv[0] == globalcontext_make_atom(ctx->global, ATOM_STR("\x5", "abort"))) {
        sandos_debug_abort();
    }
    RAISE_ERROR(BADARG_ATOM);
}
static const struct Nif debug_crash_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_debug_crash };

// sandos_debug:button(back | select | up | down, Pressed :: boolean()) -> ok:
// report a button press or release as the button driver does, to every input
// listener (sandos_input, the reset keys). Emulator builds only: QEMU reports a
// key as a press and release at once, so a button cannot be held from outside
// (tools/reset-keys-check.sh needs holds).
static term nif_debug_button(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    static const struct {
        const char *atom;
        uint16_t code;
    } buttons[] = {
        { ATOM_STR("\x4", "back"), PBL_INPUT_KEY_BACK },
        { ATOM_STR("\x6", "select"), PBL_INPUT_KEY_SELECT },
        { ATOM_STR("\x2", "up"), PBL_INPUT_KEY_UP },
        { ATOM_STR("\x4", "down"), PBL_INPUT_KEY_DOWN },
    };
    if (argv[1] != TRUE_ATOM && argv[1] != FALSE_ATOM) {
        RAISE_ERROR(BADARG_ATOM);
    }
    for (size_t i = 0; i < sizeof(buttons) / sizeof(buttons[0]); i++) {
        if (argv[0] == globalcontext_make_atom(ctx->global, buttons[i].atom)) {
            pbl_input_report(PBL_INPUT_EV_KEY, buttons[i].code, argv[1] == TRUE_ATOM, true);
            return OK_ATOM;
        }
    }
    RAISE_ERROR(BADARG_ATOM);
}

static const struct Nif debug_button_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_debug_button };
#endif

static const struct Nif boot_bits_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_boot_bits };
static const struct Nif power_off_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_power_off };
static const struct Nif build_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_build };
static const struct Nif last_crash_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_last_crash };
static const struct Nif reboot_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_reboot };
static const struct Nif crc32_legacy_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_crc32_legacy };
static const struct Nif os_version_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_os_version };
static const struct Nif print_threads_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_print_threads };
static const struct Nif hw_platform_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_hw_platform };
static const struct Nif serial_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_serial };
static const struct Nif firmware_slot_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_firmware_slot };
static const struct Nif color_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_color };
static const struct Nif recovery_version_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_recovery_version };
static const struct Nif board_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_board };
static const struct Nif heap_trace_seq_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_heap_trace_seq };
static const struct Nif heap_trace_dump_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_heap_trace_dump };

const struct Nif *platform_nifs_get_nif(const char *nifname)
{
    if (strcmp("sandos_sys:boot_bits/0", nifname) == 0) {
        return &boot_bits_nif;
    }
    if (strcmp("sandos_sys:power_off/0", nifname) == 0) {
        return &power_off_nif;
    }
    if (strcmp("sandos_sys:build/0", nifname) == 0) {
        return &build_nif;
    }
    if (strcmp("sandos_sys:last_crash/0", nifname) == 0) {
        return &last_crash_nif;
    }
    if (strcmp("sandos_sys:reboot/1", nifname) == 0) {
        return &reboot_nif;
    }
    if (strcmp("sandos_sys:crc32_legacy/1", nifname) == 0) {
        return &crc32_legacy_nif;
    }
    if (strcmp("sandos_sys:os_version/0", nifname) == 0) {
        return &os_version_nif;
    }
    if (strcmp("sandos_sys:board/0", nifname) == 0) {
        return &board_nif;
    }
    if (strcmp("sandos_debug:print_threads/0", nifname) == 0) {
        return &print_threads_nif;
    }
    if (strcmp("sandos_sys:hw_platform/0", nifname) == 0) {
        return &hw_platform_nif;
    }
    if (strcmp("sandos_sys:firmware_slot/0", nifname) == 0) {
        return &firmware_slot_nif;
    }
    if (strcmp("sandos_sys:color/0", nifname) == 0) {
        return &color_nif;
    }
    if (strcmp("sandos_sys:recovery_version/0", nifname) == 0) {
        return &recovery_version_nif;
    }
    if (strcmp("sandos_sys:serial/0", nifname) == 0) {
        return &serial_nif;
    }
    if (strcmp("sandos_debug:heap_trace_seq/0", nifname) == 0) {
        return &heap_trace_seq_nif;
    }
    if (strcmp("sandos_debug:heap_trace_dump/1", nifname) == 0) {
        return &heap_trace_dump_nif;
    }
#ifdef CONFIG_SOC_QEMU_PEBBLE
    if (strcmp("sandos_debug:crash/1", nifname) == 0) {
        return &debug_crash_nif;
    }
    if (strcmp("sandos_debug:button/2", nifname) == 0) {
        return &debug_button_nif;
    }
#endif
    if (strcmp("atomvm:platform/0", nifname) == 0) {
        return &atomvm_platform_nif;
    }
    if (strcmp("atomvm:random/0", nifname) == 0) {
        return &atomvm_random_nif;
    }
    if (strcmp("atomvm:rand_bytes/1", nifname) == 0) {
        return &atomvm_rand_bytes_nif;
    }
    const struct Nif *nif = sandos_bindings_get_nif(nifname);
    if (nif) {
        return nif;
    }
    return nif_collection_resolve_nif(nifname);
}
