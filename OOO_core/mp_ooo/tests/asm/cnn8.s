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

    li x24, 4096          # loop count; try 8192 if needed
    li x25, 0x00012346
    li x26, 0x000006dc
    li x27, 0x00000f8d

main_loop:
    # ------------------------------------------------------------
    # Alternate exact known CNN-like hot addresses.
    # x28 is always the load base for: lw x19, 0(x28)
    # ------------------------------------------------------------

    andi x5, x24, 1
    beq x5, x0, use_abc0

use_ad04:
    li x28, 0xefffad04
    j hot_ready

use_abc0:
    li x28, 0xefffabc0

hot_ready:
    # Previous cache line. Loading this should trigger next-line prefetch
    # into the x28 line if your prefetcher is active.
    addi x17, x28, -32

    # Same-set-ish aliases spaced by 512 bytes.
    # For 32B lines and 16 sets, +512 preserves index.
    addi x20, x28, 512
    addi x21, x20, 512
    addi x22, x21, 512
    addi x23, x22, 512
    addi x29, x23, 512
    addi x18, x29, 512


    # ============================================================
    # CASE 1:
    # Next-line prefetch races with store miss.
    #
    # 1. Write old value to hot line.
    # 2. Evict hot line so memory/cache has stale old value.
    # 3. Load previous line -> should prefetch hot line with old value.
    # 4. Store new value to hot line.
    # 5. Later load must see new value, not old prefetch fill.
    # ============================================================

    li x5, 0x11111111
    sw x5, 0(x17)

    li x5, 0x002170c4
    sw x5, 0(x28)
    lw x6, 0(x28)

    # Evict / disturb hot line using same-set aliases
    li x7, 0xa0000001
    sw x7, 0(x20)
    lw x8, 0(x20)

    li x7, 0xa0000002
    sw x7, 0(x21)
    lw x8, 0(x21)

    li x7, 0xa0000003
    sw x7, 0(x22)
    lw x8, 0(x22)

    li x7, 0xa0000004
    sw x7, 0(x23)
    lw x8, 0(x23)

    li x7, 0xa0000005
    sw x7, 0(x29)
    lw x8, 0(x29)

    li x7, 0xa0000006
    sw x7, 0(x18)
    lw x8, 0(x18)

    # Trigger next-line prefetch of x28 line by reading previous line.
    lw x9, 0(x17)

    # Mixed latency delay, but store should still race with prefetch fill.
    mul x10, x25, x27
    divu x11, x10, x2
    remu x12, x10, x3
    xor x13, x11, x12
    sub x13, x13, x13

    # Store expected new value to hot line.
    li x14, 0x0027a824
    add x14, x14, x13
    sw x14, 0(x28)

    # Let outstanding fills/prefetches return.
    lw x6, 0(x20)
    lw x7, 0(x21)
    lw x8, 0(x22)
    lw x9, 0(x23)

    # Exact target shape.
    lw x19, 0(x28)            # EXPECT 0x0027a824


    # ============================================================
    # CASE 2:
    # Same race, but new value is built by partial stores.
    # Final 0x0027a824 = bytes 24 a8 27 00.
    # This catches prefetch fill overwriting partial-store merge.
    # ============================================================

    li x5, 0x002170c4
    sw x5, 4(x28)
    lw x6, 4(x28)

    # Evict hot line again
    lw x7, 0(x20)
    lw x8, 0(x21)
    lw x9, 0(x22)
    lw x10, 0(x23)
    lw x11, 0(x29)
    lw x12, 0(x18)

    # Trigger next-line prefetch again
    lw x13, 0(x17)

    # Partial stores build expected value at 4(x28)
    li x5, 0x24
    sb x5, 4(x28)

    li x6, 0xa8
    sb x6, 5(x28)

    li x7, 0x0027
    sh x7, 6(x28)

    # More pressure after partial stores
    lw x8, 0(x20)
    lw x9, 0(x21)
    lw x10, 0(x22)
    lw x11, 0(x23)

    lw x19, 4(x28)            # EXPECT 0x0027a824


    # ============================================================
    # CASE 3:
    # Store miss, then younger load after store may have committed
    # out of SQ into post-commit/store-drain path.
    #
    # This targets missing forwarding/blocking from post-commit
    # store buffer or store miss queue.
    # ============================================================

    li x5, 0x00063d79
    sw x5, 8(x28)
    lw x6, 8(x28)

    # Evict hot line
    lw x7, 0(x20)
    lw x8, 0(x21)
    lw x9, 0(x22)
    lw x10, 0(x23)
    lw x11, 0(x29)
    lw x12, 0(x18)

    # Store expected new value; likely a store miss now.
    li x5, 0x001b1281
    sw x5, 8(x28)

    # Lots of independent instructions so the store can commit/drain,
    # but D-cache/store miss may still be pending.
    mul x6, x25, x27
    divu x7, x6, x2
    remu x8, x6, x3
    xor x9, x7, x8
    add x10, x9, x25
    sub x11, x10, x26
    sll x12, x11, x1
    srl x13, x12, x1
    or  x14, x13, x10
    and x15, x14, x9

    # Additional D-cache pressure.
    lw x6, 0(x20)
    lw x7, 0(x21)
    lw x8, 0(x22)
    lw x9, 0(x23)

    lw x19, 8(x28)            # EXPECT 0x001b1281


    # ============================================================
    # CASE 4:
    # Two stores to same word while line is missing.
    # Youngest store must win even if first store miss is outstanding.
    # ============================================================

    li x5, 0x11111111
    sw x5, 12(x28)
    lw x6, 12(x28)

    # Evict hot line
    lw x7, 0(x20)
    lw x8, 0(x21)
    lw x9, 0(x22)
    lw x10, 0(x23)
    lw x11, 0(x29)
    lw x12, 0(x18)

    li x5, 0x22222222
    sw x5, 12(x28)

    li x6, 0x33333333
    sw x6, 12(x28)

    # Delay + pressure
    mul x7, x25, x27
    divu x8, x7, x2
    remu x9, x7, x3
    xor x10, x8, x9

    lw x11, 0(x20)
    lw x12, 0(x21)
    lw x13, 0(x22)

    lw x19, 12(x28)           # EXPECT 0x33333333


    # ============================================================
    # CASE 5:
    # Demand-load miss and prefetch-fill interaction on adjacent line.
    # Store to hot+32 should not be overwritten by prefetch/demand fill.
    # ============================================================

    addi x16, x28, 32

    li x5, 0x44444444
    sw x5, 0(x16)
    lw x6, 0(x16)

    # Evict the next line using same-set aliases from x16.
    addi x11, x16, 512
    addi x12, x11, 512
    addi x13, x12, 512
    addi x14, x13, 512
    addi x15, x14, 512

    lw x7, 0(x11)
    lw x8, 0(x12)
    lw x9, 0(x13)
    lw x10, 0(x14)
    lw x6, 0(x15)

    # Loading x28 may prefetch x28+32.
    lw x7, 0(x28)

    li x5, 0x55556666
    sw x5, 0(x16)

    # Let prefetch return after store.
    lw x8, 0(x11)
    lw x9, 0(x12)
    lw x10, 0(x13)

    lw x19, 0(x16)            # EXPECT 0x55556666


    # ============================================================
    # CASE 6:
    # Branch/JALR poison around prefetch/store race.
    # Wrong-path store must not interact with outstanding prefetch.
    # ============================================================

    li x5, 0x77778888
    sw x5, 16(x28)

    # Trigger prefetch
    lw x6, 0(x17)

    andi x7, x24, 7
    beq x7, x7, branch_taken

    li x8, 0xffffffff
    sw x8, 0(x28)
    sw x8, 4(x28)
    sw x8, 16(x28)

branch_taken:
    lw x19, 16(x28)           # EXPECT 0x77778888

    li x5, 0x2468ace0
    sw x5, 20(x28)

    la x6, jalr_target
    jalr x1, 0(x6)

    li x8, 0xdead0001
    sw x8, 0(x28)
    sw x8, 4(x28)
    sw x8, 20(x28)

jalr_target:
    lw x19, 20(x28)           # EXPECT 0x2468ace0


    # ============================================================
    # Loop update
    # ============================================================

    addi x24, x24, -1
    bne x24, x0, main_loop


end_test:
    slti x0, x0, -256
    nop
    nop
    nop
    nop
    nop