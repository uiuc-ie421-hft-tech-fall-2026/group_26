# Read-only cycle / instret CSR smoke test
    rdcycle   a0
    rdcycle   a1
    # a1 should be >= a0 (monotonic)
    bltu      a1, a0, fail
    rdinstret a2
    nop
    nop
    rdinstret a3
    # a3 should be > a2
    beq       a3, a2, fail
    bltu      a3, a2, fail
    li        a4, 1
    sw        a4, 0(x0)
    j         .
fail:
    li        a4, 0
    sw        a4, 0(x0)
    j         .
