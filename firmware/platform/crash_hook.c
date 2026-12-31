/*
 * Tells SandOS.CrashLog of every process that dies of an error.
 *
 * AtomVM calls context_dump() for one, which prints its state to the console,
 * the only place that has the stack trace. It calls mailbox_crashdump(), which
 * nothing else does, and the link puts this in between (--wrap,
 * cmake/atomvm.cmake): context_dump() itself is called from its own file, out
 * of the linker's reach.
 *
 *   {sandos_crash, Name | undefined, Class, Reason, Stacktrace}
 *
 * Name is the one it is registered under, or for an app its module
 * (SandOS.App.Server puts it in the process dictionary). Reason is an atom: the kind of error without its values, which may be
 * what a notification says.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <context.h>
#include <defaultatoms.h>
#include <dictionary.h>
#include <globalcontext.h>
#include <memory.h>
#include <stacktrace.h>
#include <term.h>

void __real_mailbox_crashdump(Context *ctx);
void __wrap_mailbox_crashdump(Context *ctx);

// badmatch of {badmatch, V}, 'Elixir.RuntimeError' of an Elixir exception.
static term kind_of(term reason, GlobalContext *glb)
{
    for (int depth = 0; depth < 4; depth++) {
        if (term_is_atom(reason)) {
            return reason;
        }
        if (term_is_tuple(reason) && term_get_tuple_arity(reason) > 0) {
            reason = term_get_tuple_element(reason, 0);
        } else if (term_is_map(reason)) {
            reason = term_get_map_assoc(reason, globalcontext_make_atom(glb, ATOM_STR("\xA", "__struct__")), glb);
            if (term_is_invalid_term(reason)) {
                break;
            }
        } else {
            break;
        }
    }
    return globalcontext_make_atom(glb, ATOM_STR("\x5", "other"));
}

void __wrap_mailbox_crashdump(Context *ctx)
{
    GlobalContext *glb = ctx->global;
    term log = globalcontext_get_registered_process(
        glb, term_to_atom_index(globalcontext_make_atom(glb, ATOM_STR("\x16", "Elixir.SandOS.CrashLog"))));
    if (term_is_local_pid(log) && term_to_local_process_id(log) != ctx->process_id) {
        // May collect garbage: take the registers after it.
        term stack = stacktrace_build(ctx, &ctx->x[2], 3);
        term name = globalcontext_get_registered_name_process(glb, ctx->process_id);
        if (term_is_invalid_term(name)
            && (dictionary_get(&ctx->dictionary, globalcontext_make_atom(glb, ATOM_STR("\xA", "sandos_app")), &name, glb) != DictionaryOk
                || !term_is_atom(name))) {
            name = UNDEFINED_ATOM;
        }

        BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(5), heap)
        term msg = term_alloc_tuple(5, &heap);
        term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xC", "sandos_crash")));
        term_put_tuple_element(msg, 1, name);
        term_put_tuple_element(msg, 2, ctx->x[0]);
        term_put_tuple_element(msg, 3, kind_of(ctx->x[1], glb));
        term_put_tuple_element(msg, 4, stack);
        globalcontext_send_message(glb, term_to_local_process_id(log), msg);
        END_WITH_STACK_HEAP(heap, glb)
    }
    __real_mailbox_crashdump(ctx);
}
