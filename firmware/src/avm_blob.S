/* The system AVM pack, linked into flash so code runs in place. */
    .section .rodata.pos_avm, "a"
    .balign 16
    .global pos_avm_start
pos_avm_start:
    .incbin POS_AVM_PATH
    .global pos_avm_end
pos_avm_end:
    .byte 0
