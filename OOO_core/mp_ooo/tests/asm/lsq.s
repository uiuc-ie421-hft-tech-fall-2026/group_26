.section .text
.globl _start
_start:
    # Base address
    la   x31, mem1

    # Initial data
    li   x1, 1
    sw   x1, 0(x31)

    # Loop counter
    li   x2, 10000

loop:
    lw   x3, 0(x31)      # load same address
    sw   x3, 0(x31)      # store same address
    lw   x4, 0(x31)      # load same address
    sw   x4, 0(x31)      # store same address
    lw   x5, 0(x31)      # load same address
    sw   x5, 0(x31)      # store same address
    lw   x6, 0(x31)      # load same address
    sw   x6, 0(x31)      # store same address

    addi x2, x2, -1
    bnez x2, loop

    slti x0, x0, -256    # magic end instruction
    nop
    nop
    nop
    nop
    nop

.section .data
.align 4
mem1: .word 0x12345678