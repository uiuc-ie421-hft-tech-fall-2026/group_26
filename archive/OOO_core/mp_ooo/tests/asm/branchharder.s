.align 4
.section .text
.globl _start
# Test bench for M-extension: MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU
# Tests basic operations, edge cases, and dependencies
_start:

# ---- initialize registers ----
    li x1,  7
    li x2,  3
    li x3,  -7         # 0xFFFFFFF9
    li x4,  -3         # 0xFFFFFFFD
    li x5,  0
    li x6,  1
    li x7,  -1         # 0xFFFFFFFF
    li x8,  0x7FFFFFFF  # INT_MAX
    li x9,  0x80000000  # INT_MIN
    nop
    nop
    nop
    nop
    nop

# ============================================
# MUL (lower 32 bits of product)
# ============================================

# basic positive * positive
    mul x10, x1, x2     # 7 * 3 = 21

# positive * negative
    mul x11, x1, x4     # 7 * (-3) = -21

# negative * negative
    mul x12, x3, x4     # (-7) * (-3) = 21

# multiply by zero
    mul x13, x1, x5     # 7 * 0 = 0

# multiply by one
    mul x14, x1, x6     # 7 * 1 = 7

# multiply by -1
    mul x15, x1, x7     # 7 * (-1) = -7

# ============================================
# MULH (upper 32 bits, signed * signed)
# ============================================

    mulh x16, x8, x2    # INT_MAX * 3, upper bits
    mulh x17, x9, x2    # INT_MIN * 3, upper bits

# ============================================
# MULHU (upper 32 bits, unsigned * unsigned)
# ============================================

    mulhu x18, x7, x7   # 0xFFFFFFFF * 0xFFFFFFFF, upper = 0xFFFFFFFE

# ============================================
# MULHSU (upper 32 bits, signed * unsigned)
# ============================================

    mulhsu x19, x3, x2  # (-7) signed * 3 unsigned, upper bits

# ============================================
# DIV (signed division)
# ============================================

# basic positive / positive
    div x20, x1, x2     # 7 / 3 = 2

# negative / positive
    div x21, x3, x2     # -7 / 3 = -2 (truncates toward zero)

# positive / negative
    div x22, x1, x4     # 7 / (-3) = -2

# negative / negative
    div x23, x3, x4     # -7 / -3 = 2

# divide by zero (spec: result = -1)
    div x24, x1, x5     # 7 / 0 = -1 (0xFFFFFFFF)

# overflow: INT_MIN / -1 (spec: result = INT_MIN)
    div x25, x9, x7     # 0x80000000 / -1 = 0x80000000

# ============================================
# DIVU (unsigned division)
# ============================================

    divu x26, x1, x2    # 7 / 3 = 2

# large unsigned value
    divu x27, x7, x2    # 0xFFFFFFFF / 3 = 0x55555555

# unsigned divide by zero (spec: result = 0xFFFFFFFF)
    divu x28, x1, x5    # 7 / 0 = 0xFFFFFFFF

# ============================================
# REM (signed remainder)
# ============================================

    rem x29, x1, x2     # 7 % 3 = 1

# negative dividend
    rem x30, x3, x2     # -7 % 3 = -1

# remainder of divide by zero (spec: result = dividend)
    rem x31, x1, x5     # 7 % 0 = 7

# ============================================
# REMU (unsigned remainder)
# ============================================

    remu x10, x7, x2    # 0xFFFFFFFF % 3 = 0 (since 0xFFFFFFFF = 3*0x55555555)

# ============================================
# Dependency chains: MUL -> use result
# ============================================

    li x11, 4
    li x12, 5
    mul x13, x11, x12   # 4 * 5 = 20
    add x14, x13, x6    # RAW on mul result: 20 + 1 = 21

# ============================================
# Dependency chains: DIV -> use result
# ============================================

    li x15, 100
    li x16, 10
    div x17, x15, x16   # 100 / 10 = 10
    add x18, x17, x6    # RAW on div result: 10 + 1 = 11

# ============================================
# MUL -> DIV chain
# ============================================

    li x19, 6
    li x20, 7
    mul x21, x19, x20   # 6 * 7 = 42
    div x22, x21, x19   # 42 / 6 = 7 (RAW: div reads mul result)

# ============================================
# DIV -> MUL chain
# ============================================

    li x23, 63
    li x24, 9
    div x25, x23, x24   # 63 / 9 = 7
    mul x26, x25, x24   # 7 * 9 = 63 (RAW: mul reads div result)

# ============================================
# Back-to-back MULs (structural hazard)
# ============================================

    li x10, 2
    li x11, 3
    li x12, 4
    li x13, 5
    mul x14, x10, x11   # 2 * 3 = 6
    mul x15, x12, x13   # 4 * 5 = 20
    mul x16, x14, x15   # 6 * 20 = 120 (RAW on both prior muls)

# ============================================
# Back-to-back DIVs (structural hazard)
# ============================================

    li x10, 120
    li x11, 6
    li x12, 2
    div x13, x10, x11   # 120 / 6 = 20
    div x14, x10, x12   # 120 / 2 = 60
    div x15, x13, x12   # 20 / 2 = 10 (RAW on first div)

# ============================================
# MUL/DIV interleaved with branches
# ============================================

    li x16, 5
    li x17, 5
    mul x18, x16, x17   # 5 * 5 = 25
    li x19, 25
    beq x18, x19, mul_br_ok  # branch depends on mul result
    jal x0, fail
mul_br_ok:

    li x20, 50
    li x21, 5
    div x22, x20, x21   # 50 / 5 = 10
    li x23, 10
    beq x22, x23, div_br_ok  # branch depends on div result
    jal x0, fail
div_br_ok:

halt:
    slti x0, x0, -256

fail:
    slti x0, x0, -256