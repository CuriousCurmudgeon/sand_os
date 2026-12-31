/*
 * SandOS: boot AtomVM as the PebbleOS application.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <stdio.h>
#include <stdlib.h>

#include <pbl/kernel/malloc.h>
#include <pbl/kernel/reboot.h>
#include <pbl/kernel/time.h>

#include <avm_version.h>
#include <avmpack.h>
#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <module.h>
#include <utils.h>

#include "bindings.h"
#include "boot.h"
#include "boot_bits.h"
#include "crash.h"
#ifdef CONFIG_SANDOS_FALLBACK
#include "fallback.h"
#endif
#include "pebbleos_sys.h"
#include "vm_heap.h"

extern const uint8_t sandos_avm_start[];
extern const uint8_t sandos_avm_end[];

static void print_heap(const char *when)
{
    struct pbl_heap *heap = pbl_malloc_heap();
    struct sandos_vm_heap_stats vm;
    sandos_vm_heap_stats(&vm);
    printf("sandos: %s: kernel heap %u/%u used; VM heap %u/%u used, peak %u, %lu allocs\n", when,
        (unsigned) pbl_heap_used(heap), (unsigned) pbl_heap_size(heap),
        (unsigned) vm.used, (unsigned) vm.size, (unsigned) vm.high_water,
        (unsigned long) vm.allocs);
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    sandos_vm_heap_init();
    sandos_boot_clock();
    sandos_boot_console();
    sandos_boot_bits_boot();
#ifdef CONFIG_SANDOS_FALLBACK
    sandos_fallback_boot();
#endif
    sandos_crash_boot();
    printf("sandos: AtomVM %s on PebbleOS %s\n", ATOMVM_VERSION, CONFIG_BOARD);
    print_heap("at boot");

    const void *avm = sandos_avm_start;
    uint32_t avm_size = (uint32_t) (sandos_avm_end - sandos_avm_start);

    GlobalContext *glb = globalcontext_new();
    if (IS_NULL_PTR(glb)) {
        printf("sandos: cannot allocate the global context\n");
        abort();
    }

    sandos_bindings_init(glb);
    port_driver_init_all(glb);
    nif_collection_init_all(glb);

    const void *startup_beam;
    uint32_t startup_beam_size;
    const char *startup_module_name;
    if (!avmpack_is_valid(avm, avm_size)
        || !avmpack_find_section_by_flag(avm, BEAM_START_FLAG, BEAM_START_FLAG,
            &startup_beam, &startup_beam_size, &startup_module_name)) {
        printf("sandos: invalid system pack at %p (%lu bytes)\n", avm, (unsigned long) avm_size);
        abort();
    }

    // Freed by globalcontext_destroy(), on the VM heap.
    struct ConstAVMPack *pack = sandos_malloc(sizeof(struct ConstAVMPack));
    if (IS_NULL_PTR(pack)) {
        abort();
    }
    avmpack_data_init(&pack->base, &const_avm_pack_info);
    pack->base.data = avm;
    pack->base.in_use = true;
    synclist_append(&glb->avmpack_data, &pack->base.avmpack_head);

    Module *mod = module_new_from_iff_binary(glb, startup_beam, startup_beam_size);
    if (IS_NULL_PTR(mod)) {
        printf("sandos: cannot load %s\n", startup_module_name);
        abort();
    }
    globalcontext_insert_module(glb, mod);

    printf("sandos: system pack %lu bytes, starting %s\n", (unsigned long) avm_size, startup_module_name);
    print_heap("before start");
    uint64_t t0 = pbl_uptime_ms();

    run_result_t result = globalcontext_run(glb, mod, stdout, 0, NULL);

    printf("sandos: VM exited (%d) after %lu ms\n", (int) result,
        (unsigned long) (pbl_uptime_ms() - t0));
    print_heap("at exit");
    if (result != RUN_SUCCESS) {
        sandos_crash_save(SANDOS_CRASH_VM_EXIT, 0, 0, 0);
        sandos_boot_bits_failure();
    }
    sys_forget_static_listeners(glb);
    nif_collection_destroy_all(glb);
    port_driver_destroy_all(glb);
    globalcontext_destroy(glb);
    print_heap("after destroy");
#ifdef CONFIG_SANDOS_ON_EXIT_REBOOT
    sandos_boot_bits_reboot(false);
#else
    printf("sandos: halted\n");
    return 0;
#endif
}
