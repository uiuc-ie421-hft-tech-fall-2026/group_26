# Two frames: pop first, then read second
wait0:
    pkt.valid a0
    beq  a0, x0, wait0
    pkt.pop
wait1:
    pkt.valid a0
    beq  a0, x0, wait1
    li   a1, 44
    pkt.lw a2, 0(a1)
    sw   a2, 0(x0)
    pkt.pop
    j    .
