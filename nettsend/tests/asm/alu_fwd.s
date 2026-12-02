# ALU + forwarding smoke test
    li   a0, 5
    li   a1, 7
    add  a2, a0, a1      # 12
    sub  a3, a2, a0      # 7
    xor  a4, a3, a1      # 0
    addi a5, a4, 42      # 42
    sw   a5, 0(x0)
    j    .
