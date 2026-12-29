/*
 * NIFs and ports onto PebbleOS drivers and subsystems.
 *
 * Each binding is an Erlang module name (sandos_time, ...) whose functions are
 * NIFs, resolved through platform_nifs_get_nif(). Elixir wraps them
 * (SandOS.Time.Native, ...).
 *
 * Bindings never touch VM state from another thread: driver callbacks and
 * work items post a struct sandos_event (pebbleos_sys.h), and an EventListener
 * turns it into a message on the scheduler thread.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_BINDINGS_H_
#define _SANDOS_BINDINGS_H_

#include <nifs.h>

/** The NIF `name` ("module:function/arity") of a binding, or NULL. */
const struct Nif *sandos_bindings_get_nif(const char *name);

/** Called once before the VM starts, with the global context. */
void sandos_bindings_init(GlobalContext *glb);

#endif
