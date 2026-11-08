# Byte/half/word store then load
    li   t0, 0x2000
    li   t1, 0x11223344
    sw   t1, 0(t0)
    lb   a0, 0(t0)       # 0x44
    lbu  a1, 1(t0)       # 0x33
    lh   a2, 2(t0)       # 0x1122
    lw   a3, 0(t0)
    li   t2, 0x55
    sb   t2, 0(t0)
    lbu  a4, 0(t0)       # 0x55
    add  a5, a0, a1
    add  a5, a5, a4
    sw   a5, 8(t0)
    j    .
