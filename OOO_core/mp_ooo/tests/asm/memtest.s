.section .text
.globl _start
_start:
    addi x1, x0, 1
    addi x2, x0, 2
    addi x3, x0, 3
    addi x4, x0, 4
    sw x1, 0(x0)
    sw x2, 4(x0)
    addi x5, x0, 5
    addi x6, x0, 6
    lw x7, 0(x0)
    lw x8, 4(x0)
    addi x9, x0, 9
    addi x10, x0, 10
    slti x0, x0, -256