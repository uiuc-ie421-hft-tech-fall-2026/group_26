.section .text
.globl _start
_start:
    li x2,  100
    li x3,  0x1234
    li x5,  0x5678
    la x28, mem_base

pload_test_loop:
    sw   x3,  0(x28)
    sw   x5,  32(x28)
    sw   x3,  64(x28)
    sw   x5,  96(x28)
    sw   x3,  128(x28)
    sw   x5,  160(x28)
    lw   x4,  0(x28)     # load line 0, was stored to 6 stores ago
    sw   x3,  192(x28)
    sw   x5,  224(x28)
    sw   x3,  256(x28)
    sw   x5,  288(x28)
    lw   x6,  32(x28)    # load line 1
    sw   x3,  320(x28)
    sw   x5,  352(x28)
    sw   x3,  384(x28)
    sw   x5,  416(x28)
    lw   x7,  64(x28)    # load line 2
    sw   x3,  448(x28)
    sw   x5,  480(x28)
    sw   x3,  512(x28)
    sw   x5,  544(x28)
    lw   x9,  96(x28)    # load line 3
    sw   x3,  576(x28)
    sw   x5,  608(x28)
    sw   x3,  640(x28)
    sw   x5,  672(x28)
    lw   x4,  128(x28)   # load line 4
    sw   x3,  704(x28)
    sw   x5,  736(x28)
    sw   x3,  768(x28)
    sw   x5,  800(x28)
    lw   x6,  160(x28)   # load line 5
    sw   x3,  832(x28)
    sw   x5,  864(x28)
    sw   x3,  896(x28)
    sw   x5,  928(x28)
    lw   x7,  192(x28)   # load line 6
    addi x28, x28, 960  # advance base each iteration to fresh cache lines
    addi x2, x2, -1
    bnez x2, pload_test_loop

    slti x0, x0, -256
    nop
    nop
    nop
    nop
    nop

.section .data
.align 5
mem_base: .space 96000