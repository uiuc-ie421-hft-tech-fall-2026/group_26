.section .text
.globl _start
_start:
    # Initialize some registers
    li x2,  1000      # loop counter
    la x31, mem1      # base address

load_loop:
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    lw x3, 0(x31)     # load from same address
    addi x2, x2, -1
    bnez x2, load_loop

    slti x0, x0, -256 # magic instruction to end simulation
    nop
    nop
    nop
    nop
    nop

.section .data
.align 4
mem1: .word 0x12345678