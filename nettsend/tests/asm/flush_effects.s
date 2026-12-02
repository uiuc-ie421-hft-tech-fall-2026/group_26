# None of the wrong-path store, release, or illegal word may have an effect.
    li a0, 9
    sw a0, 0(x0)
    lw a1, 0(x0)
    beq a0, a1, target
    sw x0, 0(x0)
    pkt.pop
    .word 0xffffffff
target:
    pkt.valid a2
    fence
    lw a3, 0(x0)
    sw a3, 4(x0)
    j .
