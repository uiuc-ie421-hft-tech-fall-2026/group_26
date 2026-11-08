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
    li x29, 29

    # ------------------------------------------------------------
    # CNN-like stack address region
    # x28 = exact bad load address from cnn.elf: 0xefffad04
    # ------------------------------------------------------------
    li x31, 0xefffad00
    addi x28, x31, 4

    # eviction/noise base from actual data section
    la x30, evict1

    # loop counter: raise this if needed
    li x24, 8192


main_loop:
    # ============================================================
    # CASE 1:
    # Exact CNN-like target:
    # stale value = 0x00063d79
    # final value = 0x001b1281
    #
    # Older partial stores have LATE ADDRESSES.
    # Younger lw x19, 0(x28) has address ready immediately.
    # If LSQ allows the load to bypass unknown older store addresses,
    # it will read stale 0x00063d79.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 0(x28)
    lw x6, 0(x28)              # pull stale value into cache/load path

    # Late address dependency for sb byte0
    li x10, 123456789
    li x11, 37
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12          # x13 = x28, but late

    li x7, 0x81
    sb x7, 0(x13)              # older store, late addr

    # Late address dependency for sb byte1
    li x10, 987654321
    li x11, 41
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12          # x13 = x28, but late

    li x8, 0x12
    sb x8, 1(x13)              # older store, late addr

    # Late address + late data dependency for sh byte2/byte3
    li x10, 314159265
    li x11, 53
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12          # x13 = x28, but late

    li x14, 54
    li x15, 2
    divu x9, x14, x15          # x9 = 27 = 0x001b, but late
    sh x9, 2(x13)              # older store, late addr + late data

    # Younger load address is ready the whole time.
    # This is the real hazard.
    lw x19, 0(x28)             # EXPECT 0x001b1281


    # ============================================================
    # CASE 2:
    # Full-word older store with late address.
    # Load must not read stale cache before store address resolves.
    # ============================================================

    li x5, 0x11112222
    sw x5, 8(x28)
    lw x6, 8(x28)

    li x10, 222222222
    li x11, 17
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12          # x13 = x28, late

    li x7, 0x33334444
    sw x7, 8(x13)              # older store to x28 + 8, late addr

    lw x20, 8(x28)             # EXPECT 0x33334444


    # ============================================================
    # CASE 3:
    # Full-word older store with late DATA.
    # Address is known, data is not.
    # Matching younger load must block until store data exists.
    # ============================================================

    li x5, 0x55556666
    sw x5, 12(x28)
    lw x6, 12(x28)

    li x10, 0xaaaa0000
    li x11, 0x0000bbbb
    or x12, x10, x11           # x12 = 0xaaaabbbb

    li x14, 12345
    li x15, 7
    divu x16, x14, x15
    xor x16, x16, x16
    add x12, x12, x16          # fake late data dependency

    sw x12, 12(x28)            # older store, addr known, data late

    lw x21, 12(x28)            # EXPECT 0xaaaabbbb


    # ============================================================
    # CASE 4:
    # Multiple older stores same address, some late.
    # Load must choose youngest older store, not first match.
    # ============================================================

    li x5, 0x01010101
    sw x5, 16(x28)

    li x6, 0x02020202
    sw x6, 16(x28)

    li x10, 111111111
    li x11, 19
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12

    li x7, 0x03030303
    sw x7, 16(x13)             # youngest older store, late addr

    lw x22, 16(x28)            # EXPECT 0x03030303


    # ============================================================
    # CASE 5:
    # Same cache line, different words.
    # Must not forward by line-only match.
    # ============================================================

    li x5, 0x44444444
    sw x5, 20(x28)

    li x6, 0x55555555
    sw x6, 24(x28)

    li x7, 0x66666666
    sw x7, 28(x28)

    lw x23, 20(x28)            # EXPECT 0x44444444
    lw x25, 24(x28)            # EXPECT 0x55555555
    lw x26, 28(x28)            # EXPECT 0x66666666


    # ============================================================
    # CASE 6:
    # Wrong-path stores after taken branch.
    # EBR/branch-mask must kill them before they update SQ/cache.
    # ============================================================

    li x5, 0x77778888
    sw x5, 32(x28)

    li x6, 1
    beq x6, x6, branch_taken_1

    li x7, 0xffffffff
    sw x7, 0(x28)
    sw x7, 8(x28)
    sw x7, 16(x28)
    sw x7, 32(x28)

branch_taken_1:
    lw x27, 32(x28)            # EXPECT 0x77778888


    # ============================================================
    # CASE 7:
    # JALR redirect with wrong-path store poison.
    # Fall-through stores must be flushed.
    # ============================================================

    la x5, jalr_target_1
    jalr x1, 0(x5)

    li x6, 0xdead0001
    sw x6, 0(x28)
    sw x6, 4(x28)
    sw x6, 8(x28)
    sw x6, 12(x28)

jalr_target_1:
    lw x18, 0(x28)             # EXPECT 0x001b1281


    # ============================================================
    # CASE 8:
    # Store-buffer / committed-but-undrained pressure.
    # Many stores, then loads back from them.
    # ============================================================

    li x5, 0x88880001
    sw x5, 36(x28)

    li x6, 0x88880002
    sw x6, 40(x28)

    li x7, 0x88880003
    sw x7, 44(x28)

    li x8, 0x88880004
    sw x8, 48(x28)

    li x9, 0x88880005
    sw x9, 52(x28)

    li x10, 0x88880006
    sw x10, 56(x28)

    # Noise to let commit/drain separate
    add x11, x1, x2
    xor x12, x11, x3
    add x13, x12, x4
    sub x14, x13, x5
    or  x15, x14, x6
    and x16, x15, x7

    lw x5, 36(x28)             # EXPECT 0x88880001
    lw x6, 40(x28)             # EXPECT 0x88880002
    lw x7, 44(x28)             # EXPECT 0x88880003
    lw x8, 48(x28)             # EXPECT 0x88880004
    lw x9, 52(x28)             # EXPECT 0x88880005
    lw x10, 56(x28)            # EXPECT 0x88880006


    # ============================================================
    # CASE 9:
    # Cache/MSHR/prefetch/PLRU pressure.
    # Access many other cache lines between store and reload.
    # ============================================================

    li x5, 0xcafebabe
    sw x5, 60(x28)

    lw x6,   0(x30)
    lw x7,  32(x30)
    lw x8,  64(x30)
    lw x9,  96(x30)
    lw x10, 128(x30)
    lw x11, 160(x30)
    lw x12, 192(x30)
    lw x13, 224(x30)
    lw x14, 256(x30)
    lw x15, 288(x30)
    lw x16, 320(x30)
    lw x17, 352(x30)
    lw x18, 384(x30)
    lw x20, 416(x30)
    lw x21, 448(x30)
    lw x22, 480(x30)

    lw x11, 60(x28)            # EXPECT 0xcafebabe


    # ============================================================
    # CASE 10:
    # Move hot address across a stack-like region.
    # This creates queue/cache/pointer wrap pressure while keeping
    # addresses inside valid memory range.
    # ============================================================

    addi x28, x28, 64

    li x5, 0xefffbf04
    bltu x28, x5, no_hot_wrap

    li x31, 0xefffad00
    addi x28, x31, 4

no_hot_wrap:
    addi x24, x24, -1
    bne x24, x0, main_loop


    # ============================================================
    # Final exact CNN check at exact address 0xefffad04.
    # ============================================================

    li x31, 0xefffad00
    addi x28, x31, 4

    li x5, 0x00063d79
    sw x5, 0(x28)
    lw x6, 0(x28)

    li x10, 123456789
    li x11, 37
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12

    li x7, 0x81
    sb x7, 0(x13)

    li x8, 0x12
    sb x8, 1(x13)

    li x14, 54
    li x15, 2
    divu x9, x14, x15
    sh x9, 2(x13)

    lw x19, 0(x28)             # EXPECT 0x001b1281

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
    .rept 1024
    .word 0x12345678
    .endr