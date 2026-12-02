#!/usr/bin/env python3
"""
Parses a RISC-V execution trace and counts memory access addresses.
Also analyzes the distribution of bit ranges [8:5], [7:5], and [9:5],
and reports the number of unique tag lines per index slot per bit range.
Usage: python parse_mem.py <input_file> <output_file>
"""
import sys
from collections import Counter, defaultdict


def extract_bits(addr_int, high, low):
    """Extract bits [high:low] (inclusive) from an integer."""
    mask = (1 << (high - low + 1)) - 1
    return (addr_int >> low) & mask


def main():
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <input_file> <output_file>")
        sys.exit(1)

    input_file = sys.argv[1]
    output_file = sys.argv[2]

    addr_counts = Counter()

    bit_ranges = {
        "[9:5]": (9, 5),
        "[8:5]": (8, 5),
        "[7:5]": (7, 5),
    }

    bit_counters = {name: Counter() for name in bit_ranges}
    # For each bit range and each index value, track the set of unique tag values
    tag_sets = {name: defaultdict(set) for name in bit_ranges}

    with open(input_file, "r") as f:
        for line in f:
            parts = line.split()
            for i, token in enumerate(parts):
                if token == "mem" and i + 1 < len(parts):
                    addr = parts[i + 1]
                    addr_counts[addr] += 1
                    addr_int = int(addr, 16)
                    for name, (high, low) in bit_ranges.items():
                        index_val = extract_bits(addr_int, high, low)
                        bit_counters[name][index_val] += 1
                        # Tag = all bits above the index range
                        tag_val = addr_int >> (high + 1)
                        tag_sets[name][index_val].add(tag_val)

    total = sum(addr_counts.values())

    with open(output_file, "w") as f:
        f.write(f"Memory Access Report\n")
        f.write(f"{'=' * 40}\n")
        f.write(f"Total memory accesses: {total}\n")
        f.write(f"Unique addresses:      {len(addr_counts)}\n")
        f.write(f"{'=' * 40}\n\n")

        f.write(f"{'Address':<20} {'Count':>8} {'% of Total':>10}\n")
        f.write(f"{'-' * 40}\n")
        for addr, count in addr_counts.most_common():
            pct = (count / total) * 100
            f.write(f"{addr:<20} {count:>8} {pct:>9.2f}%\n")

        # Bit range analysis
        for name in bit_ranges:
            high, low = bit_ranges[name]
            width = high - low + 1
            counter = bit_counters[name]

            f.write(f"\n\nBit Range {name} ({width}-bit, most-used values)\n")
            f.write(f"{'=' * 60}\n")
            f.write(
                f"{'Value':<10} {'Binary':<10} {'Count':>8} {'% of Total':>10} {'Unique Tags':>12}\n"
            )
            f.write(f"{'-' * 60}\n")
            for val, count in counter.most_common():
                pct = (count / total) * 100
                num_tags = len(tag_sets[name][val])
                f.write(
                    f"0x{val:<8x} {val:>0{width}b}{'':>5} {count:>8} {pct:>9.2f}% {num_tags:>12}\n"
                )

            # Summary: unique tags across all slots
            all_slots = sorted(tag_sets[name].keys())
            total_slots_used = len(all_slots)
            max_slots = 1 << width
            f.write(f"\nSlots used: {total_slots_used}/{max_slots}\n")
            if all_slots:
                tag_counts = [len(tag_sets[name][s]) for s in all_slots]
                f.write(f"Unique tags per slot — "
                        f"min: {min(tag_counts)}, "
                        f"max: {max(tag_counts)}, "
                        f"avg: {sum(tag_counts)/len(tag_counts):.1f}\n")

    print(
        f"Done. {total} accesses across {len(addr_counts)} unique addresses -> {output_file}"
    )


if __name__ == "__main__":
    main()