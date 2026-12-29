/*
 * AtomVM platform for PebbleOS.
 *
 * SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
 */

#ifndef _PEBBLEOS_SYS_H_
#define _PEBBLEOS_SYS_H_

#include <stdbool.h>
#include <stdint.h>

#include "portnifloader.h"
#include "sys.h"

/*
 * Events.
 *
 * The scheduler thread blocks in sys_poll_events() on one kernel message
 * queue. Anything running on another thread or in an ISR (driver callbacks,
 * work queues, the BT host) never touches VM state: it posts a
 * struct sandos_event to that queue with sys_post_event(), and the scheduler
 * thread dispatches it to the EventListener registered for its `listener`
 * key, on its own thread.
 *
 * A listener's handler finds the payload of the event in
 * platform->current_event (valid for the duration of the call).
 *
 * A post with listener == NULL is a plain wakeup (sys_signal()).
 */

typedef const void *listener_event_t;

struct sandos_event
{
    listener_event_t listener;
    uint32_t a;
    uint32_t b;
    void *ptr;
};

struct EventListener
{
    struct ListHead listeners_list_head;
    event_handler_t handler;
    listener_event_t key;
};

struct PebbleOSPlatformData
{
    struct sandos_event current_event;
    uint32_t lost_events;
    uint32_t max_queue_depth;
};

/**
 * Post an event to the scheduler thread. Safe from any thread and from ISRs.
 * Never blocks. Returns false, and counts a lost event, if the queue is full.
 */
bool sys_post_event(GlobalContext *glb, const struct sandos_event *event);

/**
 * Register a listener that is a static struct (the bindings'): it is never
 * freed. sys_forget_static_listeners() takes them off the list before the
 * global context is destroyed.
 */
void sys_register_static_listener(GlobalContext *glb, struct EventListener *listener);
void sys_forget_static_listeners(GlobalContext *glb);

/** Unregister the listener whose key is `key`, if any. */
void sys_unregister_listener_from_key(GlobalContext *glb, listener_event_t key);

/** The global context, for C code that runs outside of the VM. */
GlobalContext *sys_global_context(void);

#endif
