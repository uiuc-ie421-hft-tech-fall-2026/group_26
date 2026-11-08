# Load-use hazard
    li   t0, 0x1000
    li   t1, 0xAABBCCDD
    sw   t1, 0(t0)
    lw   t2, 0(t0)
    addi t3, t2, 1       # must see loaded value
    sw   t3, 4(t0)
    j    .
