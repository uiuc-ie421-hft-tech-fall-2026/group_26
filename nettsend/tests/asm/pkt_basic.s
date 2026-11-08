# Packet window: wait, read price at offset 44, pop
wait:
    pkt.valid a0
    beq  a0, x0, wait
    li   a1, 44
    pkt.lw a2, 0(a1)
    sw   a2, 0(x0)
    pkt.pop
    j    .
