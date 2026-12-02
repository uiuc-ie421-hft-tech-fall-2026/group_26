# Ordered CSR reads, adjacent dependencies, and a memory delay in the region.
    rdinstret a0
    addi a1, a0, 7
    sw a1, 0(x0)
    lw a2, 0(x0)
    rdcycle a3
    rdinstret a4
    rdcycleh a5
    rdinstreth a6
    sub a7, a4, a0
    sw a7, 4(x0)
    j .
