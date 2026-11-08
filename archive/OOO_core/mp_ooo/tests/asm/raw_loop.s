.section .text
.globl _start
_start:
    li x2, 100
    li x1, 0
    li x3, 0
loop:
    addi x1, x1, 1
    addi x3, x1, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    addi x3, x3, 1
    bne  x1, x2, loop

    # some final work so commit isn't empty
    add  a0, x1, x3
    slti a1, a0, 100

    slti x0, x0, -256 # this is the magic instruction to end the simulation
    nop               # preventing fetching illegal instructions
    nop
    nop
    nop
    nop
.section .rodata