.section .text
.globl _start
_start:
    # Initialize some registers
    li x1,  1
    li x2,  100      # loop counter
    li x3,  0x1234
    la x31, mem1      # base address

store_loop:
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)     # store to same address
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    sw x3, 0(x31)
    addi x2, x2, -1
    bnez x2, store_loop

    slti x0, x0, -256 # magic instruction to end simulation
    nop
    nop
    nop
    nop
    nop

.section .data
.align 4
mem1: .word 0
