/* SPDX-License-Identifier: Apache-2.0 */

#include "bindings.h"

void pos_time_init(GlobalContext *glb);

void pos_bindings_init(GlobalContext *glb)
{
    pos_time_init(glb);
}
