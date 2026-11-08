#!/usr/bin/env python3
"""
Parse a Synopsys DC area report.

Default input:  build/syn/area.rpt              (relative to cwd)
Default output: ../reports/extracted_area.rpt   (relative to cwd)

Override input via CLI: python parse_area.py <input_file>

Extracts:
  - Top-level modules (hierarchical cells with no '/' in the name)
  - CPU (top-level design) area
  - Grand total row at the bottom
  - Trimmed report body starting from "Combinational area:"
"""
import os
import re
import sys


def parse_area_report(filepath):
    with open(filepath) as f:
        content = f.read()

    # Strip everything before "Combinational area:"
    idx = content.find("Combinational area:")
    if idx < 0:
        raise ValueError("Could not find 'Combinational area:' marker in report")
    content = content[idx:]

    lines = content.splitlines()

    # Merge wrapped-name lines with their data line.
    # A wrapped hierarchical name starts at col 0, contains '/' (only
    # deep hierarchical names are long enough to wrap), and has no
    # numeric data on this line.
    merged = []
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        is_name_only = (
            stripped
            and not line[0].isspace()
            and '/' in stripped.split()[0]
            and not re.search(r'\d+\.\d+', line)
        )
        if is_name_only and i + 1 < len(lines):
            merged.append(line.rstrip() + "  " + lines[i + 1].lstrip())
            i += 2
        else:
            merged.append(line)
            i += 1

    # Hierarchical row: name abs_total pct combi noncombi blackbox design
    row_re = re.compile(
        r'^(\S+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+(\S+)\s*$'
    )
    # Bottom total row: just three numbers
    total_re = re.compile(r'^Total\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*$')

    modules = []
    total = None
    for line in merged:
        m = row_re.match(line)
        if m:
            name, tot, pct, combi, noncombi, bbox, design = m.groups()
            modules.append({
                'name': name,
                'total': float(tot),
                'pct': float(pct),
                'combi': float(combi),
                'noncombi': float(noncombi),
                'blackbox': float(bbox),
                'design': design,
            })
            continue
        m = total_re.match(line)
        if m:
            total = {
                'combi': float(m.group(1)),
                'noncombi': float(m.group(2)),
                'blackbox': float(m.group(3)),
            }

    top_level = [m for m in modules if '/' not in m['name']]
    cpu = next((m for m in modules if m['name'] == 'cpu'), None)

    return {
        'trimmed': content,
        'modules': modules,
        'top_level': top_level,
        'cpu': cpu,
        'total': total,
    }


def format_report(r):
    bar = "=" * 104
    out = [bar]
    if r['cpu']:
        c = r['cpu']
        out.append(f"CPU (top-level) area: {c['total']:.4f}")
        out.append(f"  combinational : {c['combi']:>14.4f}")
        out.append(f"  noncombi      : {c['noncombi']:>14.4f}")
        out.append(f"  blackbox      : {c['blackbox']:>14.4f}")
    out.append("")
    out.append(f"{'Top-level module':<38} {'Total':>14} {'%':>6} "
               f"{'Combi':>14} {'Noncombi':>14} {'Blackbox':>14}")
    out.append("-" * 104)
    for m in sorted(r['top_level'], key=lambda x: x['total'], reverse=True):
        out.append(f"{m['name']:<38} {m['total']:>14.4f} {m['pct']:>6.1f} "
                   f"{m['combi']:>14.4f} {m['noncombi']:>14.4f} {m['blackbox']:>14.4f}")
    out.append("-" * 104)
    if r['total']:
        t = r['total']
        grand = t['combi'] + t['noncombi'] + t['blackbox']
        out.append(f"{'GRAND TOTAL':<38} {grand:>14.4f} {'':>6} "
                   f"{t['combi']:>14.4f} {t['noncombi']:>14.4f} {t['blackbox']:>14.4f}")
    out.append(bar)
    return "\n".join(out)


# Defaults resolved relative to cwd (the directory you run the script from),
# not the script's own location.
INPUT_PATH = "build/syn/top_tb/area.rpt"
OUTPUT_PATH = "../syn_results/extracted_area.rpt"


def main():
    input_path = sys.argv[1] if len(sys.argv) > 1 else INPUT_PATH
    output_path = sys.argv[2] if len(sys.argv) > 2 else OUTPUT_PATH
    r = parse_area_report(input_path)
    formatted = format_report(r)
    print(formatted)

    out_dir = os.path.dirname(output_path)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    with open(output_path, 'w') as f:
        f.write(formatted + "\n")
    print(f"\nReport written to {output_path}")


if __name__ == "__main__":
    main()