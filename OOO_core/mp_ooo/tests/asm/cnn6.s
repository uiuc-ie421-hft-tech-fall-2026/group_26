.section .text
.globl _start

_start:
    # ------------------------------------------------------------
    # Init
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

    la x31, hotA
    la x30, hotB
    la x29, evict1

    li x24, 4000              # increase to 16384/32768 if needed
    li x25, 0x13579bdf        # seed
    li x26, 0x2468ace0
    li x27, 0x00000f8d

main_loop:
    # ============================================================
    # Generate two dynamic aligned hot addresses:
    # x28 -> hotA offset
    # x23 -> hotB offset
    # ============================================================

    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24
    slli x5, x25, 5
    xor x25, x25, x5

    li x5, 0x00001e00
    and x6, x25, x5
    andi x6, x6, -4
    add x28, x31, x6

    srli x7, x25, 3
    li x5, 0x00001e00
    and x8, x7, x5
    andi x8, x8, -4
    add x23, x30, x8


    # ============================================================
    # CASE 1:
    # Load-derived store address.
    # If earlier load is stale, later store hits wrong location.
    # ============================================================

    # store offset selector into hotA
    li x5, 64
    sw x5, 0(x28)
    lw x6, 0(x28)              # x6 = 64

    add x7, x28, x6            # address = x28 + 64
    li x8, 0x11112222
    sw x8, 0(x7)

    # overwrite selector through late store
    li x9, 96

    li x10, 314159265
    add x10, x10, x24
    li x11, 53
    divu x12, x10, x11
    sub x12, x12, x12
    add x13, x28, x12

    sw x9, 0(x13)              # older late store changes selector to 96

    lw x14, 0(x28)             # must be 96
    add x15, x28, x14

    li x16, 0x33334444
    sw x16, 0(x15)

    lw x19, 96(x28)            # EXPECT 0x33334444


    # ============================================================
    # CASE 2:
    # Store data comes from older load, plus overwrite after cache pressure.
    # ============================================================

    li x5, 0x002170c4
    sw x5, 4(x28)
    lw x6, 4(x28)

    # cache pressure before updating
    lw x7,   0(x29)
    lw x8,  64(x29)
    lw x9, 128(x29)
    lw x10,192(x29)

    # produce final data through load + arithmetic
    li x11, 0x00063760
    add x12, x6, x11            # 0x0027a824

    # late address path
    li x13, 222222227
    li x14, 31
    divu x15, x13, x14
    sub x15, x15, x15
    add x16, x28, x15

    sw x12, 4(x16)
    lw x19, 4(x28)              # EXPECT 0x0027a824


    # ============================================================
    # CASE 3:
    # Cross-cache-line boundary.
    # Use offsets 28, 32, 36 relative to x28.
    # Catches line fill / word offset / forwarding boundary bugs.
    # ============================================================

    li x5, 0xaaaa0001
    sw x5, 28(x28)

    li x6, 0xbbbb0002
    sw x6, 32(x28)

    li x7, 0xcccc0003
    sw x7, 36(x28)

    lw x20, 28(x28)
    lw x21, 32(x28)
    lw x22, 36(x28)

    # late overwrite of boundary word
    li x8, 0xdddd0004
    li x9, 987654321
    li x10, 97
    divu x11, x9, x10
    sub x11, x11, x11
    add x12, x28, x11

    sw x8, 32(x12)
    lw x19, 32(x28)             # EXPECT 0xdddd0004


    # ============================================================
    # CASE 4:
    # Ping-pong between hotA/hotB with same offsets.
    # Catches weak address compare / alias / cache-index issues.
    # ============================================================

    li x5, 0x10000001
    sw x5, 0(x28)

    li x6, 0x20000002
    sw x6, 0(x23)

    li x7, 0x30000003
    sw x7, 4(x28)

    li x8, 0x40000004
    sw x8, 4(x23)

    lw x9, 0(x28)
    lw x10,0(x23)
    lw x11,4(x28)
    lw x12,4(x23)

    # hotA and hotB must not cross-forward
    lw x19, 0(x28)
    lw x18, 0(x23)


    # ============================================================
    # CASE 5:
    # Alternating branch direction + wrong-path store poison.
    # Uses low bit of loop counter to alternate.
    # ============================================================

    li x5, 0x55556666
    sw x5, 8(x28)

    andi x6, x24, 1
    beq x6, x0, branch_even

branch_odd:
    li x7, 0x77778888
    sw x7, 8(x28)
    j branch_join

branch_even:
    li x8, 0xffffffff
    sw x8, 12(x28)             # correct path unrelated poison
    li x7, 0x77778888
    sw x7, 8(x28)

branch_join:
    lw x19, 8(x28)             # EXPECT 0x77778888


    # ============================================================
    # CASE 6:
    # JALR target chosen dynamically.
    # Function writes to memory and returns.
    # ============================================================

    li x5, 0x99990000
    sw x5, 16(x28)

    andi x6, x24, 2
    beq x6, x0, choose_func_a

choose_func_b:
    la x7, func_b
    jalr x1, 0(x7)
    j after_func_call

choose_func_a:
    la x7, func_a
    jalr x1, 0(x7)

after_func_call:
    lw x19, 16(x28)            # EXPECT either func value, but Spike checks


    # ============================================================
    # CASE 7:
    # Store queue burst followed by mixed-latency ops and loads.
    # ============================================================

    li x5, 0x81000001
    sw x5, 40(x28)
    li x6, 0x81000002
    sw x6, 44(x28)
    li x7, 0x81000003
    sw x7, 48(x28)
    li x8, 0x81000004
    sw x8, 52(x28)
    li x9, 0x81000005
    sw x9, 56(x28)
    li x10, 0x81000006
    sw x10, 60(x28)
    li x11, 0x81000007
    sw x11, 64(x28)
    li x12, 0x81000008
    sw x12, 68(x28)

    mul x13, x25, x27
    divu x14, x13, x2
    remu x15, x13, x3
    xor x16, x14, x15
    sltu x17, x16, x13
    sll x18, x17, x2

    lw x5, 40(x28)
    lw x6, 44(x28)
    lw x7, 48(x28)
    lw x8, 52(x28)
    lw x9, 56(x28)
    lw x10,60(x28)
    lw x11,64(x28)
    lw x12,68(x28)


    # ============================================================
    # CASE 8:
    # Partial stores generated from mul/div/rem results.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 72(x28)
    lw x6, 72(x28)

    mul x7, x25, x27
    divu x8, x7, x2
    remu x9, x7, x3

    andi x10, x8, 0xff
    sb x10, 72(x28)

    andi x11, x9, 0xff
    sb x11, 73(x28)

    li x13, 0x0000ffff
    and x12, x25, x13
    sh x12, 74(x28)

    lw x19, 72(x28)


    # ============================================================
    # CASE 9:
    # Load-use chain into branch condition and memory address.
    # ============================================================

    li x5, 0
    sw x5, 80(x28)

    lw x6, 80(x28)
    beq x6, x0, load_branch_taken

    li x7, 0xdeaddead
    sw x7, 84(x28)

load_branch_taken:
    li x8, 0xabcdef01
    sw x8, 84(x28)

    lw x19, 84(x28)


    # ============================================================
    # CASE 10:
    # Repeated exact target instruction after heavy mixed activity.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 88(x28)
    lw x6, 88(x28)

    li x7, 0x81
    sb x7, 88(x28)

    li x8, 0x12
    sb x8, 89(x28)

    li x9, 0x001b
    sh x9, 90(x28)

    lw x19, 88(x28)            # EXPECT 0x001b1281


    # ============================================================
    # End pressure
    # ============================================================

    lw x5,   256(x29)
    lw x6,   512(x29)
    lw x7,   768(x29)
    lw x8,  1024(x29)
    lw x9,  1280(x29)
    lw x10, 1536(x29)
    lw x11, 1792(x29)
    lw x12, 2044(x29)

    addi x24, x24, -1
    bne x24, x0, main_loop

    j end_test


# ================================================================
# Functions called through JALR.
# They write different values to 16(x28).
# ================================================================

func_a:
    mul x5, x25, x27
    divu x6, x5, x2
    remu x7, x5, x3
    xor x8, x6, x7
    andi x8, x8, -4
    sw x8, 16(x28)
    jalr x0, 0(x1)

func_b:
    li x5, 0x1234abcd
    sw x5, 16(x28)

    # extra branch inside function
    andi x6, x24, 4
    beq x6, x0, func_b_ret

    li x7, 0x4321dcba
    sw x7, 16(x28)

func_b_ret:
    jalr x0, 0(x1)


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

hotA:
    .rept 4096              # 16 KB
    .word 0x00000000
    .endr

.align 5
hotB:
    .rept 4096              # 16 KB
    .word 0x00000000
    .endr

.align 5
evict1:
    .rept 8192
    .word 0x12345678
    .endr