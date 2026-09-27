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

    la x31, mem1
    la x30, evict1

    li x24, 8192          # loop count
    li x25, 0x00012345    # seed
    li x26, 0x000006dc
    li x27, 0x00000f8d

main_loop:
    # ------------------------------------------------------------
    # Dynamic x28 inside mem1 only.
    # mem1 has 4096 bytes. Use offsets 0..3968, aligned.
    # Leave room for +64 accesses.
    # ------------------------------------------------------------

    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24

    li x5, 0x00000f80     # max offset 3968
    and x6, x25, x5
    andi x6, x6, -4
    add x28, x31, x6      # x28 = valid aligned data address

    # ============================================================
    # CASE 1:
    # Dynamic stale value, late older store, younger load.
    # ============================================================

    xor x5, x25, x24
    slli x6, x5, 3
    xor x5, x5, x6
    andi x5, x5, -4

    sw x5, 0(x28)
    lw x6, 0(x28)

    # Eviction / MSHR pressure
    lw x7,   0(x30)
    lw x8,  64(x30)
    lw x9, 128(x30)
    lw x10, 192(x30)
    lw x11, 256(x30)
    lw x12, 320(x30)

    # Late address = x28
    li x7, 314159265
    add x7, x7, x24
    li x8, 53
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    # Late data
    mul x11, x25, x27
    xor x11, x11, x24
    add x11, x11, x26
    andi x11, x11, -4

    sw x11, 0(x10)

    lw x19, 0(x28)        # EXPECT x11


    # ============================================================
    # CASE 2:
    # Two late older stores same address.
    # Load must see youngest older store.
    # ============================================================

    sw x5, 4(x28)
    lw x6, 4(x28)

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

    lw x19, 4(x28)        # EXPECT x14


    # ============================================================
    # CASE 3:
    # Partial stores with late address. All aligned/legal.
    # Final read is word load.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 8(x28)
    lw x6, 8(x28)

    li x7, 135791357
    li x8, 43
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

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
    # Multiple loads and late middle-word store.
    # ============================================================

    li x5, 0x11110000
    sw x5, 12(x28)

    li x6, 0x22220000
    sw x6, 16(x28)

    li x7, 0x33330000
    sw x7, 20(x28)

    lw x8, 384(x30)
    lw x9, 448(x30)
    lw x10, 512(x30)

    lw x20, 12(x28)
    lw x21, 16(x28)
    lw x22, 20(x28)

    li x7, 444444443
    li x8, 29
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x77778888
    sw x11, 16(x10)

    lw x19, 16(x28)       # EXPECT 0x77778888


    # ============================================================
    # CASE 5:
    # Same-line / adjacent-word correctness.
    # ============================================================

    li x5, 0x80000001
    sw x5, 32(x28)

    li x6, 0x80000002
    sw x6, 36(x28)

    li x7, 0x80000003
    sw x7, 40(x28)

    li x8, 0x80000004
    sw x8, 44(x28)

    lw x5, 32(x28)
    lw x6, 36(x28)
    lw x7, 40(x28)
    lw x8, 44(x28)


    # ============================================================
    # CASE 6:
    # Branch wrong-path poison.
    # ============================================================

    li x5, 0x12345678
    sw x5, 48(x28)

    andi x6, x24, 7
    beq x6, x6, branch_taken

    li x7, 0xffffffff
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 48(x28)

branch_taken:
    lw x19, 48(x28)       # EXPECT 0x12345678


    # ============================================================
    # CASE 7:
    # JALR wrong-path poison.
    # ============================================================

    li x5, 0x2468ace0
    sw x5, 52(x28)

    la x6, jalr_target
    jalr x1, 0(x6)

    li x7, 0xdead0001
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 52(x28)

jalr_target:
    lw x19, 52(x28)       # EXPECT 0x2468ace0


    # ============================================================
    # CASE 8:
    # Exact fixed-value repro, but inside valid data memory.
    # stale 0x002170c4 -> final 0x0027a824
    # ============================================================

    andi x5, x24, 15
    bne x5, x0, skip_fixed_case

    li x5, 0x002170c4
    sw x5, 56(x28)
    lw x6, 56(x28)

    li x7, 999999937
    li x8, 71
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x0027a824
    sw x11, 56(x10)

    lw x19, 56(x28)       # EXPECT 0x0027a824

skip_fixed_case:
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
    .rept 1024            # 4096 bytes
    .word 0x00000000
    .endr

.align 5
evict1:
    .rept 2048
    .word 0x12345678
    .endr