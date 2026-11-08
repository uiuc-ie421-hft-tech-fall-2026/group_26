GEN_COUNT = 100000
MEM_COUNT = 1000

CONFIG = {
    "R": True,
    "I": True,
    "LOAD": True,
    "STORE": True,
    "BRANCH": True,
    "UPPER": True,
    "JUMP": True,
    "MULDIV": True
}

HAZARDS = {
    "allow_raw": True,
    "probability": 0.4,  # chance next instruction depends on previous
    "history": 20        # how many past dest regs we remember
}

JUMPS = {
    "JUMP_LIMIT" : 32,
    "PROBABILITY": 0.7
}

BRANCHES = {
    "PROBABILITY": 0.7
}

MULDIVS = {
    "PROBABILITY": 0.7
}
