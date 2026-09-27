.section .text
.globl _start

_start:
    # ------------------------------------------------------------
    # Register init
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

    la x31, mem1              # hot data region
    la x30, evict1            # cache pressure region

    li x24, 8192             # loop count; use 32768 if needed
    li x25, 0x00012345        # PRNG-ish seed
    li x26, 0x000006dc
    li x27, 0x00000f8d


main_loop:
    # ============================================================
    # Dynamic valid x28 inside mem1.
    # mem1 size = 8192 bytes.
    # offset max = 0x1f00, leaving room for +128.
    # ============================================================

    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24

    li x5, 0x00001f00
    and x6, x25, x5
    andi x6, x6, -4
    add x28, x31, x6          # x28 = valid aligned dynamic address


    # ============================================================
    # CASE 1:
    # Old value in cache, older store addr late, younger load ready.
    # Critical shape: lw x19, 0(x28)
    # ============================================================

    xor x5, x25, x24
    slli x6, x5, 5
    xor x5, x5, x6
    andi x5, x5, -4

    sw x5, 0(x28)
    lw x6, 0(x28)

    # create cache/MSHR pressure before the real dependency resolves
    lw x7,    0(x30)
    lw x8,   64(x30)
    lw x9,  128(x30)
    lw x10, 192(x30)
    lw x11, 256(x30)
    lw x12, 320(x30)
    lw x13, 384(x30)
    lw x14, 448(x30)

    # late addr = x28
    li x7, 314159265
    add x7, x7, x24
    li x8, 53
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    # late dynamic data
    mul x11, x25, x27
    xor x11, x11, x24
    add x11, x11, x26
    andi x11, x11, -4

    sw x11, 0(x10)

    # Younger load must wait/replay if it issued too early.
    lw x19, 0(x28)


    # ============================================================
    # CASE 2:
    # Two older late stores to same address.
    # Youngest older store must win.
    # ============================================================

    sw x5, 4(x28)
    lw x6, 4(x28)

    # first late store to +4
    li x7, 987654321
    add x7, x7, x25
    li x8, 97
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    xor x12, x11, x25
    add x12, x12, x24
    andi x12, x12, -4

    sw x12, 4(x10)

    # second later/younger store to same +4
    li x7, 222222227
    add x7, x7, x24
    li x8, 31
    divu x9, x7, x8
    sub x9, x9, x9
    add x13, x28, x9

    xor x14, x12, x27
    add x14, x14, x26
    andi x14, x14, -4

    sw x14, 4(x13)

    lw x19, 4(x28)


    # ============================================================
    # CASE 3:
    # Partial stores with late base.
    # Catches byte/half merge + stale full-word reload.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 8(x28)
    lw x6, 8(x28)

    li x7, 135791357
    add x7, x7, x24
    li x8, 43
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9          # late base = x28

    andi x11, x25, 0xff
    sb x11, 8(x10)

    andi x12, x27, 0xff
    sb x12, 9(x10)

    li x6, 0x0000ffff
    and x13, x25, x6
    sh x13, 10(x10)

    lw x19, 8(x28)


    # ============================================================
    # CASE 4:
    # Many same-line words.
    # Catches line-only forwarding / wrong word select.
    # ============================================================

    xor x5, x25, x26
    sw x5, 16(x28)

    xor x6, x25, x27
    sw x6, 20(x28)

    xor x7, x26, x27
    sw x7, 24(x28)

    xor x8, x5, x7
    sw x8, 28(x28)

    lw x20, 16(x28)
    lw x21, 20(x28)
    lw x22, 24(x28)
    lw x23, 28(x28)


    # ============================================================
    # CASE 5:
    # Load cluster before late store to one of the words.
    # Catches wrong MSHR/load response matching.
    # ============================================================

    li x5, 0x11110000
    sw x5, 32(x28)

    li x6, 0x22220000
    sw x6, 36(x28)

    li x7, 0x33330000
    sw x7, 40(x28)

    li x8, 0x44440000
    sw x8, 44(x28)

    lw x9,  512(x30)
    lw x10, 576(x30)
    lw x11, 640(x30)
    lw x12, 704(x30)

    lw x20, 32(x28)
    lw x21, 36(x28)
    lw x22, 40(x28)
    lw x23, 44(x28)

    # late overwrite of middle word
    li x7, 444444443
    add x7, x7, x24
    li x8, 29
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x77778888
    sw x11, 36(x10)

    lw x19, 36(x28)


    # ============================================================
    # CASE 6:
    # Store with known addr but data late.
    # Matching load must block until store data ready.
    # ============================================================

    li x5, 0xaaaa0000
    sw x5, 48(x28)
    lw x6, 48(x28)

    li x7, 0xbbbb0000
    li x8, 0x0000cccc
    or x9, x7, x8

    li x10, 1234567
    add x10, x10, x24
    li x11, 13
    divu x12, x10, x11
    sub x12, x12, x12
    add x9, x9, x12          # data late but unchanged

    sw x9, 48(x28)
    lw x19, 48(x28)


    # ============================================================
    # CASE 7:
    # Low-bit alias different word/address.
    # Must not false-forward using only index/low bits.
    # ============================================================

    li x6, 0x00000400
    xor x5, x28, x6
    andi x5, x5, -4

    # Ensure alias stays in mem1 by wrapping manually if beyond end.
    # Since x28 is mem1 + <=0x1f00, xor 0x400 remains in range.
    li x7, 0xaaaa5555
    sw x7, 0(x5)

    li x8, 0xbbbb6666
    sw x8, 52(x28)

    lw x19, 52(x28)


    # ============================================================
    # CASE 8:
    # Store-buffer / drain pressure.
    # Many stores then loads back.
    # ============================================================

    li x5, 0x80000001
    sw x5, 56(x28)

    li x6, 0x80000002
    sw x6, 60(x28)

    li x7, 0x80000003
    sw x7, 64(x28)

    li x8, 0x80000004
    sw x8, 68(x28)

    li x9, 0x80000005
    sw x9, 72(x28)

    li x10, 0x80000006
    sw x10, 76(x28)

    li x11, 0x80000007
    sw x11, 80(x28)

    li x12, 0x80000008
    sw x12, 84(x28)

    add x13, x1, x2
    xor x14, x13, x3
    add x15, x14, x4
    sub x16, x15, x5
    or  x17, x16, x6
    and x18, x17, x7

    lw x5, 56(x28)
    lw x6, 60(x28)
    lw x7, 64(x28)
    lw x8, 68(x28)
    lw x9, 72(x28)
    lw x10, 76(x28)
    lw x11, 80(x28)
    lw x12, 84(x28)


    # ============================================================
    # CASE 9:
    # Branch wrong-path poison.
    # Wrong-path stores target active hot region.
    # ============================================================

    li x5, 0x12345678
    sw x5, 88(x28)

    andi x6, x24, 7
    beq x6, x6, branch_taken

    li x7, 0xffffffff
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 8(x28)
    sw x7, 88(x28)

branch_taken:
    lw x19, 88(x28)


    # ============================================================
    # CASE 10:
    # JALR wrong-path poison.
    # ============================================================

    li x5, 0x2468ace0
    sw x5, 92(x28)

    la x6, jalr_target
    jalr x1, 0(x6)

    li x7, 0xdead0001
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 92(x28)

jalr_target:
    lw x19, 92(x28)


    # ============================================================
    # CASE 11:
    # Call/return store update.
    # Tests RAS/JALR around memory without infinite loops.
    # ============================================================

    li x5, 0x11112222
    sw x5, 96(x28)

    jal x1, func_a

after_func_a:
    lw x19, 96(x28)
    j after_call_case

func_a:
    li x6, 0x33334444
    sw x6, 96(x28)

    add x7, x1, x2
    xor x8, x7, x3

    jalr x0, 0(x1)

after_call_case:


    # ============================================================
    # CASE 12:
    # Fixed-value CNN-like case inside valid data.
    # stale 0x002170c4 -> final 0x0027a824.
    # ============================================================

    andi x5, x24, 15
    bne x5, x0, skip_fixed_case

    li x5, 0x002170c4
    sw x5, 100(x28)
    lw x6, 100(x28)

    li x7, 999999937
    add x7, x7, x24
    li x8, 71
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x0027a824
    sw x11, 100(x10)

    lw x19, 100(x28)

skip_fixed_case:


    # ============================================================
    # CASE 13:
    # Repeated exact target shape at base word.
    # partial stores build 0x001b1281.
    # ============================================================

    andi x5, x24, 31
    bne x5, x0, skip_cnn_constant

    li x5, 0x00063d79
    sw x5, 0(x28)
    lw x6, 0(x28)

    li x7, 0x81
    sb x7, 0(x28)

    li x8, 0x12
    sb x8, 1(x28)

    li x9, 0x001b
    sh x9, 2(x28)

    lw x19, 0(x28)

skip_cnn_constant:


    # ============================================================
    # Extra cache pressure at end of iteration.
    # ============================================================

    lw x5,  768(x30)
    lw x6,  832(x30)
    lw x7,  896(x30)
    lw x8,  960(x30)
    lw x9, 1024(x30)
    lw x10,1088(x30)
    lw x11,1152(x30)
    lw x12,1216(x30)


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

mem1:
    .rept 2048              # 8192 bytes
    .word 0x00000000
    .endr

.align 5
evict1:
    .rept 4096
    .word 0x12345678
    .endr