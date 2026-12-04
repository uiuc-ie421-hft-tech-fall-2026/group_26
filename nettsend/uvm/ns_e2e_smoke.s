    lui s0, 0x40000000
    li t0, 1
    sw t0, 0x204(s0)
    sw t0, 0x200(s0)
poll:
    lw t0, 4(s0)
    andi t1, t0, 2
    beq t1, zero, done
    pkt.valid t1
    beq t1, zero, poll
    pkt.lbu t2, 19(zero)
    li t3, 83
    bne t2, t3, release
    pkt.lw t4, 20(zero)
    li t5, 150
    bltu t4, t5, use_shares
    addi t6, t5, 0
    j set_ticket
use_shares:
    addi t6, t4, 0
set_ticket:
    pkt.lw s2, 32(zero)
    sw zero, 0x100(s0)
    sw s2, 0x104(s0)
    sw t6, 0x108(s0)
    net.send t1
release:
    pkt.pop
    j poll
done:
    j done
