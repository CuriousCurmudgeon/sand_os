/*
 * The handshake with the stock bootloader (pblboot) on PBLBOOT boards.
 *
 * pblboot keeps boot bits in an RTC backup register (BKP2R on the SF32LB52).
 * On every boot it counts up a reset-loop counter (bits 11-13) and panics on
 * the 8th boot unless the firmware clears it. It counts a "strike" when the
 * firmware set SOFTWARE_FAILURE_OCCURRED before resetting, and starts the
 * recovery firmware (PRF) after three; FW_STABLE resets the strikes, but only
 * if it is still set at the next boot, which it is not after a crash. So we
 * clear them ourselves once stable: only crashes in a row are to add up.
 * FORCE_PRF starts PRF on the next boot. Holding Back+Up+Select for 5 s at
 * boot also starts PRF, whatever the firmware does. See docs/hardware.md.
 *
 * In QEMU there is no bootloader: bootloader() below counts strikes as it does.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "boot_bits.h"
#include "crash.h"

#include <stdio.h>

#include <pbl/kernel/fatal.h>
#include <pbl/kernel/reboot.h>
#include <pbl/kernel/time.h>
#include <pbl/kernel/work.h>
#include <pbl/logging/backend.h>

#if defined(CONFIG_SANDOS_BOOT_BITS)
// One word in the board's retained memory (RTC backup registers on the
// SF32LB52 and in QEMU), where the bootloader keeps it.
#include <pbl/drivers/nvmem.h>
#define HAVE_BOOT_BITS 1
static uint32_t rd(void)
{
    uint32_t v = 0;
    (void) pbl_nvmem_device_read(RETAINED, CONFIG_SANDOS_BOOT_BITS_OFFSET, sizeof(v), &v);
    return v;
}
static void wr(uint32_t v)
{
    (void) pbl_nvmem_device_write(RETAINED, CONFIG_SANDOS_BOOT_BITS_OFFSET, sizeof(v), &v);
}
#else
#define HAVE_BOOT_BITS 0
static uint32_t rd(void) { return 0; }
static void wr(uint32_t v) { (void) v; }
#endif

#define STABLE_AFTER_MS (CONFIG_SANDOS_STABLE_AFTER_S * 1000u)

static uint32_t s_at_boot;

bool sandos_boot_bits_supported(void)
{
    return HAVE_BOOT_BITS;
}

uint32_t sandos_boot_bits_at_boot(void)
{
    return s_at_boot;
}

uint32_t sandos_boot_bits(void)
{
    return rd();
}

static void stable(struct pbl_work *work)
{
    (void) work;
    wr((rd() & ~SANDOS_BOOT_BIT_STRIKES_MASK) | SANDOS_BOOT_BIT_FW_STABLE);
    printf("sandos: up %u s, firmware marked stable\n", STABLE_AFTER_MS / 1000u);
}

static PBL_DELAYED_WORK_DEFINE(s_stable_work, stable);

#ifdef CONFIG_SOC_QEMU_PEBBLE
static uint32_t bootloader(uint32_t bits)
{
    uint32_t strikes = (bits & SANDOS_BOOT_BIT_STRIKES_MASK) >> SANDOS_BOOT_BIT_STRIKES_SHIFT;
    if (bits & SANDOS_BOOT_BIT_FW_STABLE) {
        bits &= ~SANDOS_BOOT_BIT_FW_STABLE;
        strikes = 0;
    } else if (bits & SANDOS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED) {
        bits &= ~SANDOS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED;
        if (strikes++ == 3) {
            printf("sandos: the bootloader would start the recovery firmware\n");
            strikes = 0;
        }
    }
    return (bits & ~SANDOS_BOOT_BIT_STRIKES_MASK) | (strikes << SANDOS_BOOT_BIT_STRIKES_SHIFT);
}
#endif

void sandos_boot_bits_boot(void)
{
    if (!HAVE_BOOT_BITS) {
        return;
    }
    uint32_t bits = rd();
#ifdef CONFIG_SOC_QEMU_PEBBLE
    bits = bootloader(bits);
#endif
    s_at_boot = bits;
    if (!(bits & SANDOS_BOOT_BIT_INITIALIZED)) {
        bits = SANDOS_BOOT_BIT_INITIALIZED;
    }
    wr(bits & ~SANDOS_BOOT_BIT_RESET_LOOP_MASK);
    printf("sandos: boot bits 0x%08lx\n", (unsigned long) s_at_boot);
    pbl_delayed_work_reschedule(&pbl_sys_workq, &s_stable_work, PBL_MSEC(STABLE_AFTER_MS));
}

void sandos_boot_bits_failure(void)
{
    wr((rd() | SANDOS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED) & ~SANDOS_BOOT_BIT_FW_STABLE);
}

void sandos_boot_bits_clear_strikes(void)
{
    wr(rd() & ~(SANDOS_BOOT_BIT_STRIKES_MASK | SANDOS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED));
}

void sandos_boot_bits_reboot(bool recovery)
{
    if (recovery) {
        wr(rd() | SANDOS_BOOT_BIT_FORCE_PRF);
    }
    printf("sandos: rebooting%s\n", recovery ? " into the recovery firmware" : "");
    pbl_reboot();
}

[[noreturn]] void sandos_boot_bits_reboot_emergency(bool recovery)
{
    if (recovery) {
        wr(rd() | SANDOS_BOOT_BIT_FORCE_PRF);
    }
    pbl_reboot_emergency();
}

// Every fatal error and CPU fault counts as a firmware failure.
[[noreturn]] void pbl_fatal_error_handler(uintptr_t lr)
{
    sandos_crash_panic(lr);
    sandos_boot_bits_failure();
    pbl_log_panic();
    pbl_reboot_emergency();
}

[[noreturn]] void pbl_fault_fatal_handler(const struct pbl_fault_info *info)
{
    (void) info;
    sandos_boot_bits_failure();
    pbl_log_panic();
    pbl_reboot_emergency();
}
