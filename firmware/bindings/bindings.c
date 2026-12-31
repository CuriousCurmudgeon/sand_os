/*
 * The table of bindings: each resolves the NIFs of its Erlang module and
 * may need the global context before the VM starts.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "bindings.h"

#define BINDING(name)                                  \
    const struct Nif *name##_get_nif(const char *nif); \
    void name##_init(GlobalContext *glb);

BINDING(sandos_time)
#ifdef CONFIG_DISPLAY
BINDING(sandos_display)
#endif
#ifdef CONFIG_INPUT
BINDING(sandos_input)
#endif
BINDING(sandos_power)
#ifdef CONFIG_SETTINGS
BINDING(sandos_storage)
#endif
#ifdef CONFIG_SENSOR_ACCEL
BINDING(sandos_accel)
#endif
#ifdef CONFIG_PP
BINDING(sandos_pp)
BINDING(sandos_fw)
#endif
#ifdef CONFIG_BT_ANCS_CLIENT
BINDING(sandos_ancs)
#endif
#ifdef CONFIG_BT_AMS_CLIENT
BINDING(sandos_ams)
#endif
#ifdef CONFIG_BT
BINDING(sandos_bt)
#endif
#undef BINDING

struct binding
{
    const struct Nif *(*get_nif)(const char *nif);
    void (*init)(GlobalContext *glb);
};

#define BINDING(name) { name##_get_nif, name##_init },
static const struct binding s_bindings[] = {
    BINDING(sandos_time)
#ifdef CONFIG_DISPLAY
    BINDING(sandos_display)
#endif
#ifdef CONFIG_INPUT
    BINDING(sandos_input)
#endif
    BINDING(sandos_power)
#ifdef CONFIG_SETTINGS
    BINDING(sandos_storage)
#endif
#ifdef CONFIG_SENSOR_ACCEL
    BINDING(sandos_accel)
#endif
#ifdef CONFIG_PP
    BINDING(sandos_pp)
    BINDING(sandos_fw)
#endif
#ifdef CONFIG_BT_ANCS_CLIENT
    // Before sandos_bt, which tells it of the phone.
    BINDING(sandos_ancs)
#endif
#ifdef CONFIG_BT_AMS_CLIENT
    // Before sandos_bt, which tells it of the phone.
    BINDING(sandos_ams)
#endif
#ifdef CONFIG_BT
    // Needs the filesystem (sandos_storage) and the protocol's thread (sandos_pp).
    BINDING(sandos_bt)
#endif
};
#undef BINDING

#define NUM_BINDINGS (sizeof(s_bindings) / sizeof(s_bindings[0]))

void sandos_bindings_init(GlobalContext *glb)
{
    for (size_t i = 0; i < NUM_BINDINGS; i++) {
        s_bindings[i].init(glb);
    }
}

const struct Nif *sandos_bindings_get_nif(const char *name)
{
    for (size_t i = 0; i < NUM_BINDINGS; i++) {
        const struct Nif *nif = s_bindings[i].get_nif(name);
        if (nif) {
            return nif;
        }
    }
    return NULL;
}
