/* The system AVM pack, linked into flash so code runs in place. */
    .section .rodata.sandos_avm, "a"
    .balign 16
    .global sandos_avm_start
sandos_avm_start:
    .incbin SANDOS_AVM_PATH
    .global sandos_avm_end
sandos_avm_end:
    .byte 0
