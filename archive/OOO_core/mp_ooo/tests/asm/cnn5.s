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

    la x31, mem1          # hot memory region
    la x30, evict1        # cache pressure region

    li x24, 4000        # loop count; use 32768 if needed
    li x25, 0x00012345    # seed
    li x26, 0x000006dc
    li x27, 0x00000f8d

main_loop:
    # ------------------------------------------------------------
    # Dynamic aligned x28 inside mem1.
    # mem1 = 16 KB. Offset max = 0x3e00, leaving room.
    # ------------------------------------------------------------
    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24
    slli x5, x25, 3
    xor x25, x25, x5

    li x5, 0x00003e00
    and x6, x25, x5
    andi x6, x6, -4
    add x28, x31, x6

    # ============================================================
    # CASE 1:
    # Mixed-latency older store address/data before younger load.
    # This is the main target.
    # ============================================================

    xor x5, x25, x24
    slli x6, x5, 7
    xor x5, x5, x6
    andi x5, x5, -4

    sw x5, 0(x28)
    lw x6, 0(x28)

    # Mixed independent pressure
    mul x7, x25, x27
    divu x8, x7, x2
    remu x9, x7, x3
    add x10, x8, x9
    xor x11, x10, x25
    sltu x12, x11, x7
    sll x13, x12, x2
    srl x14, x13, x1
    or x15, x14, x11
    and x16, x15, x10

    # D-cache/MSHR pressure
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
    divu x8, x7, x3
    remu x9, x7, x4
    xor x8, x8, x9
    sub x8, x8, x8
    add x10, x28, x8

    # Late dynamic data
    mul x11, x25, x27
    divu x12, x11, x2
    remu x13, x11, x3
    xor x11, x11, x12
    add x11, x11, x13
    andi x11, x11, -4

    sw x11, 0(x10)

    # Exact target shape
    lw x19, 0(x28)


    # ============================================================
    # CASE 2:
    # Younger store after older late store.
    # Load must choose youngest older store, not first/oldest match.
    # ============================================================

    sw x5, 4(x28)
    lw x6, 4(x28)

    # First late store
    mul x7, x25, x26
    divu x8, x7, x2
    remu x9, x7, x3
    xor x8, x8, x9
    sub x8, x8, x8
    add x10, x28, x8

    xor x12, x11, x25
    add x12, x12, x24
    andi x12, x12, -4
    sw x12, 4(x10)

    # Second late store, younger
    mul x7, x25, x27
    divu x8, x7, x4
    remu x9, x7, x2
    xor x8, x8, x9
    sub x8, x8, x8
    add x13, x28, x8

    xor x14, x12, x27
    add x14, x14, x26
    andi x14, x14, -4
    sw x14, 4(x13)

    lw x19, 4(x28)


    # ============================================================
    # CASE 3:
    # Branch-dependent store data/address.
    # Correct path writes final value; wrong path poisons same addr.
    # ============================================================

    li x5, 0x11112222
    sw x5, 8(x28)
    lw x6, 8(x28)

    sltu x7, x25, x26
    beq x7, x7, branch_case3_taken

    li x8, 0xffffffff
    sw x8, 8(x28)

branch_case3_taken:
    mul x8, x25, x27
    divu x9, x8, x2
    remu x10, x8, x3
    xor x11, x9, x10
    andi x11, x11, -4

    sw x11, 8(x28)
    lw x19, 8(x28)


    # ============================================================
    # CASE 4:
    # Partial stores mixed with multiply/divide timing.
    # This targets partial-byte merge + stale full-word reload.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 12(x28)
    lw x6, 12(x28)

    mul x7, x25, x27
    divu x8, x7, x2
    remu x9, x7, x3
    sub x9, x9, x9
    add x10, x28, x9

    # byte 0
    andi x11, x25, 0xff
    sb x11, 12(x10)

    # byte 1
    andi x12, x27, 0xff
    sb x12, 13(x10)

    # high halfword
    li x6, 0x0000ffff
    and x13, x25, x6
    sh x13, 14(x10)

    lw x19, 12(x28)


    # ============================================================
    # CASE 5:
    # Load cluster + later middle-word overwrite.
    # Tries to break load-entry/MSHR response matching.
    # ============================================================

    li x5, 0xaaaa0001
    sw x5, 16(x28)
    li x6, 0xaaaa0002
    sw x6, 20(x28)
    li x7, 0xaaaa0003
    sw x7, 24(x28)
    li x8, 0xaaaa0004
    sw x8, 28(x28)

    lw x20, 16(x28)
    lw x21, 20(x28)
    lw x22, 24(x28)
    lw x23, 28(x28)

    # Mixed FU pressure between load cluster and overwrite
    mul x9, x25, x26
    divu x10, x9, x2
    remu x11, x9, x3
    add x12, x10, x11
    xor x13, x12, x9

    li x14, 0x77778888
    sw x14, 20(x28)

    lw x19, 20(x28)


    # ============================================================
    # CASE 6:
    # Store addr known, data late.
    # Load must wait for data, not read stale cache.
    # ============================================================

    li x5, 0xbbbb0000
    sw x5, 32(x28)
    lw x6, 32(x28)

    li x7, 0xcccc0000
    li x8, 0x0000dddd
    or x9, x7, x8

    mul x10, x25, x27
    divu x11, x10, x2
    remu x12, x10, x3
    xor x11, x11, x12
    sub x11, x11, x11
    add x9, x9, x11

    sw x9, 32(x28)
    lw x19, 32(x28)


    # ============================================================
    # CASE 7:
    # Same-line adjacent words + low-bit alias.
    # Catches bad address compare width or line-only forwarding.
    # ============================================================

    li x5, 0x10000001
    sw x5, 36(x28)
    li x6, 0x10000002
    sw x6, 40(x28)
    li x7, 0x10000003
    sw x7, 44(x28)
    li x8, 0x10000004
    sw x8, 48(x28)

    lw x20, 36(x28)
    lw x21, 40(x28)
    lw x22, 44(x28)
    lw x23, 48(x28)

    li x6, 0x00000400
    xor x5, x28, x6
    andi x5, x5, -4

    li x7, 0xaaaa5555
    sw x7, 0(x5)

    li x8, 0xbbbb6666
    sw x8, 52(x28)

    lw x19, 52(x28)


    # ============================================================
    # CASE 8:
    # JAL/JALR mixed into memory update.
    # Function writes a value then returns via JALR.
    # ============================================================

    li x5, 0x22223333
    sw x5, 56(x28)

    jal x1, func_a

after_func_a:
    lw x19, 56(x28)
    j after_call_case

func_a:
    mul x6, x25, x27
    divu x7, x6, x2
    remu x8, x6, x3
    xor x9, x7, x8
    andi x9, x9, -4

    sw x9, 56(x28)

    jalr x0, 0(x1)

after_call_case:


    # ============================================================
    # CASE 9:
    # JALR wrong-path poison.
    # Fall-through stores must not survive.
    # ============================================================

    li x5, 0x2468ace0
    sw x5, 60(x28)

    la x6, jalr_target
    jalr x1, 0(x6)

    li x7, 0xdead0001
    sw x7, 0(x28)
    sw x7, 4(x28)
    sw x7, 60(x28)

jalr_target:
    lw x19, 60(x28)


    # ============================================================
    # CASE 10:
    # Store-buffer drain pressure.
    # Many stores then independent mixed work then loads.
    # ============================================================

    li x5, 0x80000001
    sw x5, 64(x28)
    li x6, 0x80000002
    sw x6, 68(x28)
    li x7, 0x80000003
    sw x7, 72(x28)
    li x8, 0x80000004
    sw x8, 76(x28)
    li x9, 0x80000005
    sw x9, 80(x28)
    li x10, 0x80000006
    sw x10, 84(x28)
    li x11, 0x80000007
    sw x11, 88(x28)
    li x12, 0x80000008
    sw x12, 92(x28)

    mul x13, x25, x27
    divu x14, x13, x2
    remu x15, x13, x3
    add x16, x14, x15
    xor x17, x16, x13
    sltu x18, x17, x16

    lw x5, 64(x28)
    lw x6, 68(x28)
    lw x7, 72(x28)
    lw x8, 76(x28)
    lw x9, 80(x28)
    lw x10, 84(x28)
    lw x11, 88(x28)
    lw x12, 92(x28)


    # ============================================================
    # CASE 11:
    # Fixed CNN-like value mutation:
    # 0x002170c4 -> 0x0027a824
    # ============================================================

    andi x5, x24, 15
    bne x5, x0, skip_fixed

    li x5, 0x002170c4
    sw x5, 96(x28)
    lw x6, 96(x28)

    mul x7, x25, x27
    divu x8, x7, x2
    remu x9, x7, x3
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x0027a824
    sw x11, 96(x10)

    lw x19, 96(x28)

skip_fixed:


    # ============================================================
    # CASE 12:
    # Constant CNN-like partial mutation:
    # 0x00063d79 -> 0x001b1281
    # ============================================================

    andi x5, x24, 31
    bne x5, x0, skip_cnn_const

    li x5, 0x00063d79
    sw x5, 100(x28)
    lw x6, 100(x28)

    li x7, 0x81
    sb x7, 100(x28)

    li x8, 0x12
    sb x8, 101(x28)

    li x9, 0x001b
    sh x9, 102(x28)

    lw x19, 100(x28)

skip_cnn_const:


    # ============================================================
    # End-of-iteration cache pressure.
    # ============================================================

    lw x5,  512(x30)
    lw x6,  576(x30)
    lw x7,  640(x30)
    lw x8,  704(x30)
    lw x9,  768(x30)
    lw x10, 832(x30)
    lw x11, 896(x30)
    lw x12, 960(x30)
    lw x13,1024(x30)
    lw x14,1088(x30)
    lw x15,1152(x30)
    lw x16,1216(x30)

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
    .rept 4096              # 16 KB hot region
    .word 0x00000000
    .endr

.align 5
evict1:
    .rept 8192
    .word 0x12345678
    .endr