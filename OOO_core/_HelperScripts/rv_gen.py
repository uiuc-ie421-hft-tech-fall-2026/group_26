#!/usr/bin/env python3
import sys
from rv_rand_gen import generate_instruction

import rv_config 

GEN_COUNT = rv_config.GEN_COUNT
MEM_COUNT = rv_config.MEM_COUNT

HEADER_PATH = "./header.s"
FOOTER_PATH = "./footer.s"

def main():
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output_file>")
        sys.exit(1)

    output_path = sys.argv[1]

    try:
        with open(output_path, "w") as f:
            with open(HEADER_PATH, "r") as header:
                f.write(header.read())
                
            for i in range(GEN_COUNT):
                remaining = GEN_COUNT - i

                # Disable control flow when we are too close to the end
                br_en = remaining > rv_config.JUMPS["JUMP_LIMIT"]

                f.write(generate_instruction(br_en) + "\n")

                
            with open(FOOTER_PATH, "r") as footer:
                f.write(footer.read())
                
            for i in range(1, MEM_COUNT + 1):
                val = i % 0x100          # wrap at 255 (one byte)
                f.write(f"mem{i}: .byte 0x{val:02x}\n")
                
        print(f"Wrote to {output_path}")

    except OSError as e:
        print(f"Error writing file: {e}")
        sys.exit(1)


if __name__ == "__main__":
    main()