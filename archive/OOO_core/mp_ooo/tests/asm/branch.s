.align 4
.section .text
.globl _start
# Test bench for branches, JAL, JALR
# Covers: BEQ, BNE, BLT, BGE, BLTU, BGEU, JAL, JALR
# Tests both taken and not-taken paths
_start:

# ---- initialize registers ----
    li x1,  1
    li x2,  2
    li x3,  3
    li x4,  1          # x4 == x1 for equality tests
    li x5,  -1         # 0xFFFFFFFF for unsigned comparisons
    li x6,  0
    li x7,  0          # accumulator, should be 7 at the end
    nop
    nop
    nop
    nop
    nop

# ---- BEQ taken ----
    beq x1, x4, beq_taken #ord 12, br mask 0
    add x7, x7, x3     # should be skipped
beq_taken:
    add x7, x7, x1     # x7 = 1

# ---- BEQ not taken ----
    beq x1, x2, beq_skip #ord 14, br mask 1
    add x7, x7, x1     # should execute, x7 = 2
beq_skip:

# ---- BNE taken ----
    bne x1, x2, bne_taken #ord 16, br mask 2
    add x7, x7, x3     # should be skipped
bne_taken:
    add x7, x7, x1     # x7 = 3

# ---- BNE not taken ----
    bne x1, x4, bne_skip
    add x7, x7, x1     # should execute, x7 = 4
bne_skip:

# ---- BLT taken (1 < 2) ----
    blt x1, x2, blt_taken
    add x7, x7, x3     # should be skipped
blt_taken:

# ---- BLT not taken (2 < 1 is false) ----
    blt x2, x1, blt_skip
    nop                 # should execute
blt_skip:

# ---- BGE taken (2 >= 1) ----
    bge x2, x1, bge_taken
    add x7, x7, x3     # should be skipped
bge_taken:

# ---- BGE not taken (1 >= 2 is false) ----
    bge x1, x2, bge_skip
    nop                 # should execute
bge_skip:

# ---- BLTU: unsigned compare (-1 is 0xFFFFFFFF, so x5 > x1 unsigned) ----
    bltu x1, x5, bltu_taken    # 1 < 0xFFFFFFFF unsigned -> taken
    add x7, x7, x3     # should be skipped
bltu_taken:

# ---- BGEU: unsigned compare ----
    bgeu x5, x1, bgeu_taken    # 0xFFFFFFFF >= 1 unsigned -> taken
    add x7, x7, x3     # should be skipped
bgeu_taken:

# ---- JAL: simple forward jump ----
    jal x8, jal_target  # x8 = PC+4
    add x7, x7, x3     # should be skipped
    add x7, x7, x3     # should be skipped
jal_target:
    add x7, x7, x1     # x7 = 5

# ---- JAL: backward jump (small loop, 2 iterations) ----
    li x9, 0            # loop counter
    li x10, 2           # loop limit
loop_top:
    beq x9, x10, loop_done
    addi x9, x9, 1
    jal x0, loop_top    # unconditional backward jump (discard link)
loop_done:
    add x7, x7, x1     # x7 = 6

# ---- JALR: indirect jump ----
    la x11, jalr_target  # load address of target
    jalr x12, x11, 0    # x12 = PC+4, jump to x11+0
    add x7, x7, x3     # should be skipped
    add x7, x7, x3     # should be skipped
jalr_target:
    add x7, x7, x1     # x7 = 7

# ---- JALR as function call/return ----
    jal x1, func        # call func, x1 = return address
    nop                 # lands here after return
    jal x0, after_func  # skip past function body
func:
    addi x13, x6, 42   # x13 = 42
    jalr x0, x1, 0     # return to caller (x1)
after_func:

# ---- branch after RAW dependency ----
    li x14, 10
    addi x14, x14, 5   # x14 = 15
    li x15, 15
    beq x14, x15, dep_taken  # depends on x14 just computed
    add x7, x7, x3     # should be skipped
dep_taken:

# ---- branch with mul latency ----
    li x16, 3
    li x17, 5
    mul x18, x16, x17  # x18 = 15
    beq x18, x15, mul_dep_taken  # depends on mul result
    add x7, x7, x3     # should be skipped
mul_dep_taken:

# ---- chained JALR (two levels of indirection) ----
    la x19, chain_a
    jalr x20, x19, 0   # jump to chain_a
    jal x0, chain_done
chain_a:
    la x19, chain_b
    jalr x21, x19, 0   # jump to chain_b
    # should not reach here
chain_b:
    jalr x0, x20, 0    # return to original caller
chain_done:

# ---- final check: x7 should be 7 ----
    li x22, 7
    bne x7, x22, fail
    nop

halt:
    slti x0, x0, -256

fail:
    # if we get here, something went wrong
    # x7 != 7 indicates a branch/jump error
    slti x0, x0, -256