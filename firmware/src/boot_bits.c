/*
 * The handshake with the stock bootloader (pblboot) on PBLBOOT boards.
 *
 * pblboot keeps boot bits in an RTC backup register (BKP2R on the SF32LB52).
 * On every boot it counts up a reset-loop counter (bits 11-13) and panics on
 * the 8th boot unless the firmware clears it. It counts a "strike" when the
 * firmware set SOFTWARE_FAILURE_OCCURRED before resetting, and starts the
 * recovery firmware (PRF) after three; FW_STABLE resets the strikes.
 * FORCE_PRF starts PRF on the next boot. Holding Back+Up+Select for 5 s at
 * boot also starts PRF, whatever the firmware does. See docs/hardware.md.
 *
 * In QEMU there is no bootloader: the bits are kept, and nothing reads them.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "boot_bits.h"

#include <stdio.h>

#include <pbl/kernel/fatal.h>
#include <pbl/kernel/reboot.h>
#include <pbl/kernel/time.h>
#include <pbl/kernel/work.h>
#include <pbl/logging/backend.h>

#if defined(CONFIG_SOC_SF32LB52)
#include <pbl/system/rtc_registers.h>
#define HAVE_BOOT_BITS 1
static uint32_t rd(void) { return retained_read(RTC_BKP_BOOTBIT_DR); }
static void wr(uint32_t v) { retained_write(RTC_BKP_BOOTBIT_DR, v); }
#elif defined(CONFIG_QEMU)
#define HAVE_BOOT_BITS 1
// The QEMU RTC driver's backup registers; register 0 holds the boot bits.
extern void RTC_WriteBackupRegister(uint32_t reg_id, uint32_t value);
extern uint32_t RTC_ReadBackupRegister(uint32_t reg_id);
static uint32_t rd(void) { return RTC_ReadBackupRegister(0); }
static void wr(uint32_t v) { RTC_WriteBackupRegister(0, v); }
#else
#define HAVE_BOOT_BITS 0
static uint32_t rd(void) { return 0; }
static void wr(uint32_t v) { (void) v; }
#endif

#define STABLE_AFTER_MS (15u * 60u * 1000u)

static uint32_t s_at_boot;

bool pos_boot_bits_supported(void)
{
    return HAVE_BOOT_BITS;
}

uint32_t pos_boot_bits_at_boot(void)
{
    return s_at_boot;
}

uint32_t pos_boot_bits(void)
{
    return rd();
}

static void stable(struct pbl_work *work)
{
    (void) work;
    wr(rd() | POS_BOOT_BIT_FW_STABLE);
    printf("pos: up %u minutes, firmware marked stable\n", STABLE_AFTER_MS / 60000u);
}

static PBL_DELAYED_WORK_DEFINE(s_stable_work, stable);

void pos_boot_bits_boot(void)
{
    if (!HAVE_BOOT_BITS) {
        return;
    }
    uint32_t bits = rd();
    s_at_boot = bits;
    if (!(bits & POS_BOOT_BIT_INITIALIZED)) {
        bits = POS_BOOT_BIT_INITIALIZED;
    }
    wr(bits & ~POS_BOOT_BIT_RESET_LOOP_MASK);
    printf("pos: boot bits 0x%08lx\n", (unsigned long) s_at_boot);
    pbl_delayed_work_reschedule(&pbl_sys_workq, &s_stable_work, PBL_MSEC(STABLE_AFTER_MS));
}

void pos_boot_bits_failure(void)
{
    wr((rd() | POS_BOOT_BIT_SOFTWARE_FAILURE_OCCURRED) & ~POS_BOOT_BIT_FW_STABLE);
}

void pos_boot_bits_reboot(bool recovery)
{
    if (recovery) {
        wr(rd() | POS_BOOT_BIT_FORCE_PRF);
    }
    printf("pos: rebooting%s\n", recovery ? " into the recovery firmware" : "");
    pbl_reboot();
}

// Every fatal error and CPU fault counts as a firmware failure.
[[noreturn]] void pbl_fatal_error_handler(uintptr_t lr)
{
    (void) lr;
    pos_boot_bits_failure();
    pbl_log_panic();
    pbl_reboot_emergency();
}

[[noreturn]] void pbl_fault_fatal_handler(const struct pbl_fault_info *info)
{
    (void) info;
    pos_boot_bits_failure();
    pbl_log_panic();
    pbl_reboot_emergency();
}
