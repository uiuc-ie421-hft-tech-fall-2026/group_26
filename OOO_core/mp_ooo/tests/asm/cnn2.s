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
    # Stack-like region, matching CNN behavior
    # Valid range: 0xAAAAA000 - 0xFFFFFFFF
    # ------------------------------------------------------------
    li x31, 0xefff7b80      # low hot stack-like base
    li x30, 0xefffabc0      # special target address from new failure
    li x18, 0xefffcf60      # frame-ish base seen in logs

    # Loop counter
    li x24, 32768

    # Seed / iteration state
    li x25, 0x00012345
    li x26, 0x000006dc
    li x27, 0x00000f8d


main_loop:
    # ============================================================
    # Generate dynamic x28.
    #
    # Pattern intentionally creates stack-like changing addresses:
    # 0xefff7xxx, 0xefff9xxx, 0xefffabc0, 0xefffcxxx, etc.
    # x28 is always word-aligned.
    # ============================================================

    # x25 = pseudo-random-ish update
    mul x25, x25, x27
    add x25, x25, x26
    xor x25, x25, x24

    # offset = (x25 & 0x5ffc), stays within about 24KB window
    li x5, 0x00005ffc
    and x6, x25, x5

    add x28, x31, x6       # dynamic hot addr
    andi x28, x28, -4      # force word aligned

    # Every few iterations force exact failing address 0xefffabc0
    andi x5, x24, 31
    bne x5, x0, not_exact_target
    add x28, x30, x0

not_exact_target:

    # ============================================================
    # CASE A:
    # Dynamic stale value first.
    # Pull it into cache/load path.
    # ============================================================

    # stale = function(iter)
    xor x5, x25, x24
    slli x6, x5, 3
    xor x5, x5, x6
    andi x5, x5, -4

    sw x5, 0(x28)
    lw x6, 0(x28)


    # ============================================================
    # CASE B:
    # Older store with LATE ADDRESS and LATE DATA.
    # Younger lw x19, 0(x28) has address ready immediately.
    #
    # This is the core LSQ-disambiguation trap.
    # ============================================================

    # Late address chain: result is x28, but only after divu dependency.
    li x7, 314159265
    add x7, x7, x24
    li x8, 53
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9       # x10 = x28, late

    # Late dynamic data.
    # new_data = mixed value, not constant.
    mul x11, x25, x27
    xor x11, x11, x24
    add x11, x11, x26
    andi x11, x11, -4

    # First older store writes dynamic value.
    sw x11, 0(x10)


    # ============================================================
    # CASE C:
    # Younger older-store to same address with even later address.
    # Load must choose this youngest older store, not the previous one.
    # ============================================================

    li x7, 987654321
    add x7, x7, x25
    li x8, 97
    divu x9, x7, x8
    sub x9, x9, x9
    add x12, x28, x9       # x12 = x28, later

    # final_data = another dynamic value
    xor x13, x11, x25
    add x13, x13, x24
    xor x13, x13, x27
    andi x13, x13, -4

    sw x13, 0(x12)         # youngest older store to same addr

    # Independent issue noise
    add x14, x1, x2
    xor x15, x14, x3
    add x16, x15, x4
    sub x17, x16, x5

    # Critical CNN-shaped load.
    # EXPECT x19 = x13
    lw x19, 0(x28)


    # ============================================================
    # CASE D:
    # Partial stores to same dynamic address.
    # This catches stale full-word / partial merge issues.
    # ============================================================

    # Start from stale-ish base.
    sw x5, 4(x28)
    lw x6, 4(x28)

    # Build final word dynamically:
    # byte0 from x13[7:0]
    # byte1 from x11[7:0]
    # half2 from x25[15:0]
    # Spike will know exact result; DUT must preserve byte merging.
    andi x7, x13, 0xff

    li x8, 111111111
    li x9, 31
    divu x10, x8, x9
    sub x10, x10, x10
    add x20, x28, x10      # late base = x28

    sb x7, 4(x20)

    andi x7, x11, 0xff
    sb x7, 5(x20)

    li x6, 0x0000ffff
    and x7, x25, x6
    sh x7, 6(x20)

    lw x21, 4(x28)


    # ============================================================
    # CASE E:
    # Same cache line but different word.
    # Must not false-forward by line-only match.
    # ============================================================

    xor x5, x25, x26
    sw x5, 8(x28)

    xor x6, x25, x27
    sw x6, 12(x28)

    xor x7, x26, x27
    sw x7, 16(x28)

    lw x22, 8(x28)
    lw x23, 12(x28)
    lw x29, 16(x28)


    # ============================================================
    # CASE F:
    # Older unknown store to different dynamic address.
    # Conservative LSQ may block, but correctness requires no false forward.
    # If your address compare uses too few bits, this catches it.
    # ============================================================

    # Alias address shares many low bits but is a different word.
    li x6, 0x00002000
    xor x5, x28, x6

    li x6, 222222222
    li x7, 17
    divu x8, x6, x7
    sub x8, x8, x8
    add x9, x5, x8         # late alias address

    xor x10, x13, x11
    sw x10, 0(x9)

    # Load original x28 again. Must still see x13 from Case C.
    lw x19, 0(x28)


    # ============================================================
    # CASE G:
    # Branch wrong-path store poison around the exact load shape.
    # ============================================================

    andi x5, x24, 7
    beq x5, x5, branch_taken

    li x6, 0xffffffff
    sw x6, 0(x28)
    sw x6, 4(x28)
    sw x6, 8(x28)

branch_taken:
    lw x19, 0(x28)


    # ============================================================
    # CASE H:
    # JALR redirect wrong-path store poison.
    # ============================================================

    la x5, jalr_target
    jalr x1, 0(x5)

    li x6, 0xdead0001
    sw x6, 0(x28)
    sw x6, 4(x28)
    sw x6, 8(x28)

jalr_target:
    lw x19, 0(x28)


    # ============================================================
    # Loop update
    # ============================================================

    addi x24, x24, -1
    bne x24, x0, main_loop


    # ============================================================
    # Final exact failing address check: 0xefffabc0
    # Uses dynamic late-store sequence again.
    # ============================================================

    add x28, x30, x0       # x28 = 0xefffabc0

    li x5, 0x002170c4
    sw x5, 0(x28)
    lw x6, 0(x28)

    li x7, 123456789
    li x8, 37
    divu x9, x7, x8
    sub x9, x9, x9
    add x10, x28, x9

    li x11, 0x0027a824
    sw x11, 0(x10)

    lw x19, 0(x28)         # EXPECT 0x0027a824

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
    