/* SPDX-License-Identifier: Apache-2.0 */

#include "bindings.h"

void pos_time_init(GlobalContext *glb);
void pos_display_init(GlobalContext *glb);
void pos_input_init(GlobalContext *glb);

void pos_bindings_init(GlobalContext *glb)
{
    pos_time_init(glb);
#ifdef CONFIG_DISPLAY
    pos_display_init(glb);
#endif
#ifdef CONFIG_INPUT
    pos_input_init(glb);
#endif
}
