import random
import rv_config


CONFIG = rv_config.CONFIG
HAZARDS = rv_config.HAZARDS
MEM_COUNT = rv_config.MEM_COUNT

REGS = [f"x{i}" for i in range(30)]         
REGS_NO_X0 = [f"x{i}" for i in range(1, 30)]
MEM_BYTE  = [f"mem{i}" for i in range(1, MEM_COUNT+1)]
MEM_HALF  = [f"mem{i}" for i in range(1, MEM_COUNT+1) if (i-1) % 2 == 0]
MEM_WORD  = [f"mem{i}" for i in range(1, MEM_COUNT+1) if (i-1) % 4 == 0]

JUMP_LIMIT = rv_config.JUMPS["JUMP_LIMIT"]
MAX_FWD_BYTES = JUMP_LIMIT * 4

jump_id = 0  
branch_id = 0
haz_cooldown = 0 

recent_dests = []

# -------------------------
# Instruction groups
# -------------------------

R_TYPE = [
    "add","sub","sll","slt","sltu",
    "xor","srl","sra","or","and"
]

I_TYPE = [
    "addi","slti","sltiu","xori","ori","andi","slli","srli","srai"
]

LOADS = ["lb","lh","lw","lbu","lhu"]
STORES = ["sb","sh","sw"]
BRANCH = ["beq","bne","blt","bge","bltu","bgeu"]
UPPER = ["lui","auipc"]
JUMP = ["jal","jalr"]

MULDIV = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]

# -------------------------
# Helpers
# -------------------------

def reset_generator():
    recent_dests.clear()

def record_dest(r):
    if r != "x0":
        recent_dests.append(r)
        if len(recent_dests) > HAZARDS["history"]:
            recent_dests.pop(0)

def enabled_groups(br_en):
    groups = [k for k, v in CONFIG.items() if v]

    if not br_en:
        groups = [g for g in groups if g not in ("BRANCH", "JUMP")]

    if "JUMP" in groups and random.random() > rv_config.JUMPS["PROBABILITY"]:
        groups.remove("JUMP")
        
    if "BRANCH" in groups and random.random() > rv_config.BRANCHES["PROBABILITY"]:
        groups.remove("BRANCH")
        
    if "MULDIV" in groups and random.random() > rv_config.MULDIVS["PROBABILITY"]:
        groups.remove("MULDIV")

    return groups


def src_reg():
    """Choose a source register with optional RAW avoidance"""

    # If hazards enabled → inject dependencies
    if (
        HAZARDS["allow_raw"]
        and recent_dests
        and random.random() < HAZARDS["probability"]
    ):
        return random.choice(recent_dests)

    # Otherwise AVOID dependencies
    if recent_dests:
        candidates = [r for r in REGS if r not in recent_dests]
    else:
        candidates = REGS

    # fallback (can happen if history too large)
    if not candidates:
        candidates = REGS

    return random.choice(candidates)

def src_reg_nox0():
    """Choose a source register for jalr, never x0"""
    # If hazards enabled → inject dependencies
    if (
        HAZARDS["allow_raw"]
        and recent_dests
        and random.random() < HAZARDS["probability"]
    ):
        # avoid choosing x0
        candidates = [r for r in recent_dests if r != "x0"]
        if candidates:
            return random.choice(candidates)

    # Otherwise pick from REGS_NO_X0
    return random.choice(REGS_NO_X0)


def rd():
    return random.choice(REGS)

def rd_nox0():
    return random.choice(REGS_NO_X0)

def imm12():
    return random.randint(-2048, 2047)

def shamt():
    return random.randint(0, 31)

def imm20():
    return random.randint(0, (1<<20)-1)

#Should only jump up to 16 instructions forward for both
def branch_offset():
    return random.randrange(4, MAX_FWD_BYTES, 4)

def jump_offset_jal():
    return random.randrange(4, MAX_FWD_BYTES, 4)

def jump_offset_jalr():
    return random.randrange(12, MAX_FWD_BYTES, 4)

def mem_label(size):
    pool = {1: MEM_BYTE, 2: MEM_HALF, 4: MEM_WORD}[size]
    if not pool:
        raise ValueError("MEM_COUNT too small for alignment requirements")
    return random.choice(pool)

# -------------------------
# Generators
# -------------------------

def gen_r():
    op = random.choice(R_TYPE)
    d = rd()
    s1 = src_reg()
    s2 = src_reg()
    record_dest(d)
    return f"{op} {d}, {s1}, {s2}"

def gen_i():
    op = random.choice(I_TYPE)
    d = rd()
    s1 = src_reg()
    record_dest(d)

    if op in ("slli", "srli", "srai"):
        return f"{op} {d}, {s1}, {shamt()}"
    else:
        return f"{op} {d}, {s1}, {imm12()}"

def gen_load():
    op = random.choice(LOADS)
    d = rd_nox0()
    record_dest(d)

    if op in ("lb", "lbu"):
        label = mem_label(1)
    elif op in ("lh", "lhu"):
        label = mem_label(2)
    else:  # lw
        label = mem_label(4)

    return f"{op} {d}, {label}"

def gen_store():
    op = random.choice(STORES)

    if op == "sb":
        offset = random.randint(0, min(MEM_COUNT-1, 2047))
    elif op == "sh":
        offset = random.randrange(0, MEM_COUNT, 2)
        offset = min(offset, 2047)
    else:  # sw
        offset = random.randrange(0, MEM_COUNT, 4)
        offset = min(offset, 2047)

    return f"{op} {src_reg()}, {offset}(x31)"

def gen_branch():
    global haz_cooldown, branch_id  # reuse jump_id for unique labels

    op = random.choice(BRANCH)
    s1 = src_reg()
    s2 = src_reg()
    offset = branch_offset()

    label = f"br{branch_id}"
    branch_id += 1

    # apply cooldown
    haz_cooldown = (offset // 4) * 2

    # return in the same two-line format as jal/jalr
    return (
        f".set {label}, . + {offset}\n"
        f"{op} {s1}, {s2}, {label}"
    )

def gen_upper():
    op = random.choice(UPPER)
    d = rd()
    record_dest(d)
    return f"{op} {d}, {imm20()}"

def gen_jump():
    global jump_id, haz_cooldown

    op = random.choice(JUMP)
    d = rd()
    record_dest(d)

    if op == "jal":
        offset = jump_offset_jal()
        label = f"tgt{jump_id}"
        jump_id += 1
        haz_cooldown = (offset // 4) * 2

        return (
            f".set {label}, . + {offset}\n"
            f"jal {d}, {label}"
        )

    else:  # jalr
        base = src_reg_nox0()   # <-- use non-x0 source
        offset = jump_offset_jalr()
        haz_cooldown = (offset // 4) * 2
        return (
            f"auipc {base}, 0\n"
            f"andi {base}, {base}, -4\n"
            f"jalr {d}, {offset}({base})"
        )

def gen_muldiv():
    op = random.choice(MULDIV)
    d = rd()
    s1 = src_reg()
    s2 = src_reg()
    record_dest(d)
    return f"{op} {d}, {s1}, {s2}"

GENERATORS = {
    "R": gen_r,
    "I": gen_i,
    "LOAD": gen_load,
    "STORE": gen_store,
    "BRANCH": gen_branch,
    "UPPER": gen_upper,
    "JUMP": gen_jump,
    "MULDIV": gen_muldiv
}

# -------------------------
# Main API
# -------------------------

def generate_instruction(br_en):
    global haz_cooldown

    groups = enabled_groups(br_en)

    # if cooldown is active, remove JALR from candidate instructions
    # in generate_instruction
    if haz_cooldown > 0:
        # block JALR and maybe LOAD with labels
        groups = [g for g in groups if g not in ("JUMP", "LOAD", "BRANCH")]
        haz_cooldown -= 1


    if not groups:
        raise ValueError("All instruction types disabled!")

    kind = random.choice(groups)
    instr_text = GENERATORS[kind]()

    # Note: cooldown for jal/jalr is already applied in gen_jump
    return instr_text

