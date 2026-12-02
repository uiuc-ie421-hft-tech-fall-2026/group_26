import re
import sys

# -------------------------
# Instruction register fields
# -------------------------

# R-type: op rd, rs1, rs2
R_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*x(\d+),\s*x(\d+)')
# I-type: op rd, rs1, imm
I_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*x(\d+),\s*[-\d]+')
# LOAD: op rd, imm(rs1)
LOAD_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*[-\d]+\(\s*x(\d+)\s*\)')
# STORE: op rs2, imm(rs1)
STORE_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*[-\d]+\(\s*x(\d+)\s*\)')
# Branch: op rs1, rs2, offset
BRANCH_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*x(\d+),\s*[-\d]+')
# Upper: lui/auipc rd, imm
UPPER_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*[-\d]+')
# Jump: jal rd, offset | jalr rd, imm(rs1)
JAL_PATTERN = re.compile(r'^\s*(\w+)\s+x(\d+),\s*[-\d]+\(?x?(\d+)?\)?')

# -------------------------
# Parse one instruction
# -------------------------
def parse_instr(line):
    line = line.strip()
    if not line or line.startswith('#'):
        return None, [], []

    # Try patterns
    m = R_PATTERN.match(line)
    if m:
        rd, rs1, rs2 = int(m.group(2)), int(m.group(3)), int(m.group(4))
        return line, [rd], [rs1, rs2]

    m = I_PATTERN.match(line)
    if m:
        rd, rs1 = int(m.group(2)), int(m.group(3))
        return line, [rd], [rs1]

    m = LOAD_PATTERN.match(line)
    if m:
        rd, rs1 = int(m.group(2)), int(m.group(3))
        return line, [rd], [rs1]

    m = STORE_PATTERN.match(line)
    if m:
        rs2, rs1 = int(m.group(2)), int(m.group(3))
        return line, [], [rs1, rs2]  # store doesn't write to rd

    m = BRANCH_PATTERN.match(line)
    if m:
        rs1, rs2 = int(m.group(2)), int(m.group(3))
        return line, [], [rs1, rs2]

    m = UPPER_PATTERN.match(line)
    if m:
        rd = int(m.group(2))
        return line, [rd], []

    m = JAL_PATTERN.match(line)
    if m:
        rd = int(m.group(2))
        rs1 = int(m.group(3)) if m.group(3) else None
        read_regs = [rs1] if rs1 is not None else []
        return line, [rd], read_regs

    return line, [], []

# -------------------------
# Check dependencies
# -------------------------
def check_dependencies(filename, window=5):
    with open(filename) as f:
        lines = f.readlines()

    # Keep track of last `window` instructions' destination registers
    last_writes = []
    
    raw_exists = False

    for idx, line in enumerate(lines):
        line_str, writes, reads = parse_instr(line)
        if line_str is None:
            continue

        # Check RAW hazards against the last N instructions
        hazards = []
        for r in reads:
            if r != 0 and any(r in past for past in last_writes):
                hazards.append(r)

        if hazards:
            print(f"RAW hazard detected at line {idx+1}: {line_str}")
            print(f"  Depends on recently written registers: {hazards}")
            raw_exists = True

        # Update the history: append current instruction writes
        last_writes.append(writes)
        if len(last_writes) > window:
            last_writes.pop(0)
    
    if (raw_exists):
        print("HAZARDS DETECTED!")
    else:
        print("NO HAZARDS DETECTED!")

# -------------------------
# Main
# -------------------------
if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: python check_deps.py <asm_file>")
        sys.exit(1)

    check_dependencies(sys.argv[1], window=5)
