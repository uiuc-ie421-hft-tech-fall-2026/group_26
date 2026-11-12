.section .text.start
.globl _start
_start:
    la sp, _stack_top
    la t0, _sbss
    la t1, _ebss
1:
    bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    call main
    /* Completion marker: rewrite mailbox magic so the TB can rely on it. */
    la t0, _mailbox_start
    li t1, 0x4e534d42
    sw t1, 0(t0)
3:
    j 3b
