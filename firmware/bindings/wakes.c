/*
 * The kernel calls idle hooks with interrupts masked: when the exit hook
 * runs, the interrupt that woke the CPU is still pending, and its handler
 * has not run. All the time until the deepest state is entered again counts
 * for that interrupt, whether the CPU runs or waits in a lighter state for a
 * driver that holds the deepest one off.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "wakes.h"

#include <stddef.h>

static struct wake_cause s_causes[WAKES_NUM];

const struct wake_cause *wakes_get(int i)
{
    return &s_causes[i];
}

#ifdef CONFIG_CPU_IDLE

#include <pbl/kernel/delay.h>
#include <pbl/kernel/idle.h>
#include <pbl/kernel/irq.h>
#include <pbl/kernel/mmio.h>
#include <pbl/kernel/time.h>
#ifdef CONFIG_PINCTRL_SF32LB52
#include <hardware/sf32lb52_gpio.h>
#include <hardware/sf32lb52_hpsys_aon.h>
#define GPIO1_BASE 0x500A0000U
#define HPSYS_AON_BASE 0x500C0000U
#endif

#define NVIC_ISPR 0xE000E200U

_Static_assert(CONFIG_NUM_IRQS <= WAKES_IRQS, "WAKES_IRQS is too small");

static int s_cause = -1;
static uint64_t s_woke_us;

static int find_cause(void)
{
#ifdef CONFIG_PINCTRL_SF32LB52
    for (uint32_t bank = 0; bank * 32U < WAKES_PINS; bank++) {
        uintptr_t regs = GPIO1_BASE + SF32LB52_GPIO_BANK_OFFSET(bank);
        uint32_t pins = pbl_readl(regs + SF32LB52_GPIO_ISR_OFFSET)
            & pbl_readl(regs + SF32LB52_GPIO_IER_OFFSET);
        if (pins != 0U) {
            int pin = (int) (bank * 32U) + __builtin_ctz(pins);
            if (pin < WAKES_PINS) {
                return WAKES_IRQS + pin;
            }
        }
    }
#endif
    // Line 0 last: on the SF32LB52 it is pending at every wake-up.
    int found = 0;
    for (int i = 0; i < CONFIG_NUM_IRQS; i++) {
        if ((pbl_readl(NVIC_ISPR + 4U * (uint32_t) (i / 32)) & (1U << (i % 32))) != 0U
            && pbl_irq_is_enabled((pbl_irq_t) i)) {
            found = i;
            if (i != 0) {
                break;
            }
        }
    }
#ifdef CONFIG_PINCTRL_SF32LB52
    // Nothing else pending: ask AON what woke it. Its handler, which clears
    // this, has not run yet. The highest source, as the Bluetooth core's two
    // have no line of their own that is always enabled.
    if (found == 0) {
        uint32_t sources = pbl_readl(HPSYS_AON_BASE + SF32LB52_HPSYS_AON_WSR_OFFSET)
            & pbl_readl(HPSYS_AON_BASE + SF32LB52_HPSYS_AON_WER_OFFSET)
            & ((1U << WAKES_AON) - 1U);
        if (sources != 0U) {
            return WAKES_IRQS + WAKES_PINS + 31 - __builtin_clz(sources);
        }
    }
#endif
    return found;
}

static bool deepest(pbl_idle_state_id_t state)
{
    return (size_t) state == pbl_soc_num_idle_states - 1U;
}

#ifdef CONFIG_PINCTRL_SF32LB52
// The Bluetooth core asks for this one with a request it holds until it sees
// this one active, and which only it ends. Deep sleep ends at once while it is
// up, and PebbleOS enters it again some 40 us later: too short, it seems, for
// the other core to see, on its slow clock. So let it finish first, as the
// vendor's code does by not sleeping with a wake-up source pending. Bounded,
// for a request nobody ends.
#define REQUEST_STEP_US 50U
#define REQUEST_STEPS 20

static void wait_for_bt_core(void)
{
    for (int i = 0; i < REQUEST_STEPS; i++) {
        if ((pbl_readl(HPSYS_AON_BASE + SF32LB52_HPSYS_AON_WSR_OFFSET) & HPSYS_AON_WER_LP2HP_REQ) == 0U) {
            return;
        }
        // Latched: clear it, and see whether it comes back.
        pbl_writel(HPSYS_AON_WER_LP2HP_REQ, HPSYS_AON_BASE + SF32LB52_HPSYS_AON_WCR_OFFSET);
        pbl_busy_wait_us(REQUEST_STEP_US);
    }
}
#endif

static void idle_enter(pbl_idle_state_id_t state, void *arg)
{
    (void) arg;
#ifdef CONFIG_PINCTRL_SF32LB52
    if (deepest(state)) {
        wait_for_bt_core();
    }
#endif
    if (deepest(state) && s_cause >= 0) {
        s_causes[s_cause].us += pbl_uptime_us() - s_woke_us;
        s_cause = -1;
    }
}

static void idle_exit(pbl_idle_state_id_t state, void *arg)
{
    (void) arg;
    if (deepest(state)) {
        s_woke_us = pbl_uptime_us();
        s_cause = find_cause();
        s_causes[s_cause].count++;
    }
}

PBL_IDLE_HOOK_DEFINE(sandos_wakes, idle_enter, idle_exit, NULL);

void wakes_init(void)
{
    pbl_idle_hook_set_times(PBL_IDLE_HOOK(sandos_wakes), 1, 0);
}

#else

void wakes_init(void)
{
}

#endif
