/*
 * NIFs and ports onto PebbleOS drivers and subsystems.
 *
 * Each binding is an Erlang module name (pos_time, ...) whose functions are
 * NIFs, resolved through platform_nifs_get_nif(). Elixir wraps them
 * (Pos.Time.Native, ...).
 *
 * Bindings never touch VM state from another thread: driver callbacks and
 * work items post a struct pos_event (pebbleos_sys.h), and an EventListener
 * turns it into a message on the scheduler thread.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _POS_BINDINGS_H_
#define _POS_BINDINGS_H_

#include <nifs.h>

const struct Nif *pos_time_get_nif(const char *name);
const struct Nif *pos_display_get_nif(const char *name);
const struct Nif *pos_input_get_nif(const char *name);

/** Called once before the VM starts, with the global context. */
void pos_bindings_init(GlobalContext *glb);

#endif
