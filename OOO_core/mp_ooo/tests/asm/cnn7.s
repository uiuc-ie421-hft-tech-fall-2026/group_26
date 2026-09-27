.section .text
.globl _start

_start:
    # ------------------------------------------------------------
    # Init registers
    # ------------------------------------------------------------
    li x1,  1
    li x2,  2
    li x3,  3
    li x4,  4
    li x5,  5
    li x6,  6
    li x7,  7
    li x8,  8
    li x9,  9
    li x10, 10
    li x11, 11
    li x12, 12
    li x13, 13
    li x14, 14
    li x15, 15
    li x16, 16
    li x17, 17
    li x18, 18
    li x19, 19
    li x20, 20
    li x21, 21
    li x22, 22
    li x23, 23
    li x24, 24
    li x25, 25
    li x26, 26
    li x27, 27
    li x28, 28
    li x29, 29

    # ------------------------------------------------------------
    # Stack-like hot region.
    # All addresses stay in 0xAAAAA000 - 0xFFFFFFFF.
    # ------------------------------------------------------------
    li x31, 0xefff7000        # hot stack-like base
    la x30, evict1            # legal initialized cache-pressure region

    li x24, 4096              # first run; increase to 8192/16384
    li x25, 0x00012345        # seed
    li x26, 0x000006dc
    li x27, 0x00000f8d

main_loop:
    # ============================================================
    # Dynamic x28 generation.
    # Usually x28 = 0xefff7000 + aligned offset.
    # Periodically force exact known failing addresses.
    # ============================================================

    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24
    slli x5, x25, 3
    xor x25, x25, x5

    li x5, 0x00007fc0
    and x6, x25, x5
    andi x6, x6, -4
    add x28, x31, x6

    # Every 64 iterations, force new failing address.
    andi x5, x24, 63
    bne x5, x0, no_force_abc0
    li x28, 0xefffabc0

no_force_abc0:
    # Every 128 iterations offset by 1, force original failing address.
    andi x5, x24, 127
    addi x5, x5, -1
    bne x5, x0, no_force_ad04
    li x28, 0xefffad04

no_force_ad04:

    # ============================================================
    # CASE 1:
    # Exact new failure pattern:
    # stale 0x002170c4 -> final 0x0027a824.
    #
    # Store address is late.
    # Store data is late.
    # Younger load address is ready immediately.
    # ============================================================

    li x5, 0x002170c4
    sw x5, 0(x28)
    lw x6, 0(x28)             # cache/pull stale value

    # Cache / MSHR pressure
    lw x7,    0(x30)
    lw x8,   64(x30)
    lw x9,  128(x30)
    lw x10, 192(x30)
    lw x11, 256(x30)
    lw x12, 320(x30)
    lw x13, 384(x30)
    lw x14, 448(x30)

    # Late address = x28
    li x7, 314159265
    add x7, x7, x24
    li x8, 53
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    # Late data = 0x0027a824
    li x11, 0x0027a824
    mul x12, x25, x27
    divu x13, x12, x2
    remu x14, x12, x3
    xor x13, x13, x14
    sub x13, x13, x13
    add x11, x11, x13

    # Older store, but addr/data are late.
    sw x11, 0(x10)

    # Target shape.
    lw x19, 0(x28)            # EXPECT 0x0027a824


    # ============================================================
    # CASE 2:
    # Same final value built by partial stores.
    # 0x0027a824 = bytes: 24 a8 27 00
    # ============================================================

    li x5, 0x002170c4
    sw x5, 4(x28)
    lw x6, 4(x28)

    # Late base = x28
    li x7, 987654321
    add x7, x7, x24
    li x8, 97
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x24
    sb x11, 4(x10)

    li x12, 0xa8
    sb x12, 5(x10)

    li x13, 0x0027
    sh x13, 6(x10)

    lw x19, 4(x28)            # EXPECT 0x0027a824


    # ============================================================
    # CASE 3:
    # Two older stores same address, both late.
    # Load must choose youngest older store.
    # ============================================================

    li x5, 0x11111111
    sw x5, 8(x28)
    lw x6, 8(x28)

    # First late store to +8
    li x7, 222222227
    add x7, x7, x25
    li x8, 31
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x22222222
    sw x11, 8(x10)

    # Second/youngest late store to +8
    li x7, 444444443
    add x7, x7, x24
    li x8, 29
    divu x9, x7, x8
    sub x9, x9, x9
    add x12, x28, x9

    li x13, 0x33333333
    sw x13, 8(x12)

    lw x19, 8(x28)            # EXPECT 0x33333333


    # ============================================================
    # CASE 4:
    # Load-derived store address.
    # If stale load is allowed, store goes to wrong address.
    # ============================================================

    li x5, 64
    sw x5, 12(x28)
    lw x6, 12(x28)            # x6 should initially be 64

    add x7, x28, x6
    li x8, 0xaaaa1111
    sw x8, 0(x7)              # writes x28 + 64

    # Older late store changes selector to 96
    li x9, 96

    li x10, 135791357
    add x10, x10, x24
    li x11, 43
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12

    sw x9, 12(x13)

    # Correct load should see 96, then write to x28 + 96
    lw x14, 12(x28)
    add x15, x28, x14

    li x16, 0xbbbb2222
    sw x16, 0(x15)

    lw x19, 96(x28)           # EXPECT 0xbbbb2222


    # ============================================================
    # CASE 5:
    # Load cluster + late middle overwrite.
    # Catches load-entry / MSHR response matching.
    # ============================================================

    li x5, 0x10000001
    sw x5, 128(x28)

    li x6, 0x10000002
    sw x6, 132(x28)

    li x7, 0x10000003
    sw x7, 136(x28)

    li x8, 0x10000004
    sw x8, 140(x28)

    lw x20, 128(x28)
    lw x21, 132(x28)
    lw x22, 136(x28)
    lw x23, 140(x28)

    # Mixed FU pressure
    mul x9, x25, x27
    divu x10, x9, x2
    remu x11, x9, x3
    xor x12, x10, x11

    # Late overwrite of middle word
    li x13, 765432123
    li x14, 37
    divu x15, x13, x14
    sub x15, x15, x15
    add x16, x28, x15

    li x17, 0x77778888
    sw x17, 132(x16)

    lw x19, 132(x28)          # EXPECT 0x77778888


    # ============================================================
    # CASE 6:
    # Store address known, data late.
    # Load must wait for store data, not read stale cache.
    # ============================================================

    li x5, 0xaaaa0000
    sw x5, 160(x28)
    lw x6, 160(x28)

    li x7, 0xbbbb0000
    li x8, 0x0000cccc
    or x9, x7, x8             # x9 = 0xbbbbcccc

    # Fake late data dependency
    mul x10, x25, x27
    divu x11, x10, x2
    remu x12, x10, x3
    xor x11, x11, x12
    sub x11, x11, x11
    add x9, x9, x11

    sw x9, 160(x28)
    lw x19, 160(x28)          # EXPECT 0xbbbbcccc


    # ============================================================
    # CASE 7:
    # Same-line adjacent words.
    # Must not line-forward to wrong word.
    # ============================================================

    li x5, 0x20000001
    sw x5, 192(x28)

    li x6, 0x20000002
    sw x6, 196(x28)

    li x7, 0x20000003
    sw x7, 200(x28)

    li x8, 0x20000004
    sw x8, 204(x28)

    lw x20, 192(x28)
    lw x21, 196(x28)
    lw x22, 200(x28)
    lw x23, 204(x28)

    lw x19, 196(x28)          # EXPECT 0x20000002


    # ============================================================
    # CASE 8:
    # Branch wrong-path poison.
    # Wrong-path stores target the same active addresses.
    # ============================================================

    li x5, 0x12345678
    sw x5, 224(x28)

    andi x6, x24, 7
    beq x6, x6, branch_taken

    li x7, 0xffffffff
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 224(x28)

branch_taken:
    lw x19, 224(x28)          # EXPECT 0x12345678


    # ============================================================
    # CASE 9:
    # JALR wrong-path poison.
    # Fall-through stores must be flushed.
    # ============================================================

    li x5, 0x2468ace0
    sw x5, 228(x28)

    la x6, jalr_target
    jalr x1, 0(x6)

    li x7, 0xdead0001
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 228(x28)

jalr_target:
    lw x19, 228(x28)          # EXPECT 0x2468ace0


    # ============================================================
    # CASE 10:
    # Store queue / post-commit drain pressure.
    # Many stores, then mixed work, then loads.
    # ============================================================

    li x5, 0x80000001
    sw x5, 256(x28)

    li x6, 0x80000002
    sw x6, 260(x28)

    li x7, 0x80000003
    sw x7, 264(x28)

    li x8, 0x80000004
    sw x8, 268(x28)

    li x9, 0x80000005
    sw x9, 272(x28)

    li x10, 0x80000006
    sw x10, 276(x28)

    li x11, 0x80000007
    sw x11, 280(x28)

    li x12, 0x80000008
    sw x12, 284(x28)

    # Mixed work to separate commit/drain timing
    mul x13, x25, x27
    divu x14, x13, x2
    remu x15, x13, x3
    add x16, x14, x15
    xor x17, x16, x13
    sltu x18, x17, x16

    lw x5, 256(x28)
    lw x6, 260(x28)
    lw x7, 264(x28)
    lw x8, 268(x28)
    lw x9, 272(x28)
    lw x10, 276(x28)
    lw x11, 280(x28)
    lw x12, 284(x28)


    # ============================================================
    # CASE 11:
    # Exact original CNN-like constant mutation:
    # 0x00063d79 -> 0x001b1281
    # ============================================================

    andi x5, x24, 31
    bne x5, x0, skip_original_cnn_case

    li x5, 0x00063d79
    sw x5, 320(x28)
    lw x6, 320(x28)

    li x7, 0x81
    sb x7, 320(x28)

    li x8, 0x12
    sb x8, 321(x28)

    li x9, 0x001b
    sh x9, 322(x28)

    lw x19, 320(x28)          # EXPECT 0x001b1281

skip_original_cnn_case:


    # ============================================================
    # CASE 12:
    # Exact new CNN-like full-word mutation repeated periodically:
    # 0x002170c4 -> 0x0027a824
    # ============================================================

    andi x5, x24, 15
    bne x5, x0, skip_new_cnn_case

    li x5, 0x002170c4
    sw x5, 384(x28)
    lw x6, 384(x28)

    # Late addr = x28
    li x7, 999999937
    add x7, x7, x24
    li x8, 71
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    # Late data = 0x0027a824
    li x11, 0x0027a824
    mul x12, x25, x27
    divu x13, x12, x2
    sub x13, x13, x13
    add x11, x11, x13

    sw x11, 384(x10)

    lw x19, 384(x28)          # EXPECT 0x0027a824

skip_new_cnn_case:


    # ============================================================
    # End-of-iteration cache pressure.
    # All offsets are legal 12-bit signed immediates.
    # ============================================================

    lw x5,   512(x30)
    lw x6,   576(x30)
    lw x7,   640(x30)
    lw x8,   704(x30)
    lw x9,   768(x30)
    lw x10,  832(x30)
    lw x11,  896(x30)
    lw x12,  960(x30)
    lw x13, 1024(x30)
    lw x14, 1088(x30)
    lw x15, 1152(x30)
    lw x16, 1216(x30)

    addi x24, x24, -1
    bne x24, x0, main_loop


end_test:
    slti x0, x0, -256
    nop
    nop
    nop
    nop
    nop


.section .data
.org 0x3000
.align 5

evict1:
    .rept 4096
    .word 0x12345678
    .endr