# Taken branch with dependent compare
    li   a0, 1
    li   a1, 2
    beq  a0, a1, fail
    addi a2, a0, 10
    bne  a2, a1, ok
    j    fail
ok:
    li   a3, 99
    sw   a3, 0(x0)
    j    .
fail:
    li   a3, 1
    sw   a3, 0(x0)
    j    .
