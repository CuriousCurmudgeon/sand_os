/*
 * AtomVM platform for PebbleOS: platform NIFs.
 *
 * SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
 */

#include <string.h>

#include <pbl/kernel/malloc.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <nifs.h>
#include <platform_nifs.h>
#include <term.h>

#include "pebbleos_sys.h"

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

const struct Nif *platform_nifs_get_nif(const char *nifname)
{
    if (strcmp("atomvm:platform/0", nifname) == 0) {
        return &atomvm_platform_nif;
    }
    return nif_collection_resolve_nif(nifname);
}
