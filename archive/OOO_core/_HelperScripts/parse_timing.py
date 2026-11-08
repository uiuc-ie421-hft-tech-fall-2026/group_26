#!/usr/bin/env python3
"""
Parse a Synopsys DC timing report and break the critical path down by module.

Default input:  build/syn/top_tb/timing.rpt           (relative to cwd)
Default output: build/syn/top_tb/extracted_timing.rpt (relative to cwd)

Override input via CLI: python parse_timing.py <input_file>

For each arc in the reported critical path, the Incr delay is attributed to
the first component of the pin's hierarchical name (e.g. 'fetch2_inst/U72/ZN'
-> 'fetch2_inst'). Pins with no slash (e.g. 'U1991/ZN') are attributed to
'<top>' (glue logic in the top-level design itself).
"""
import os
import re
import sys
from collections import defaultdict


def parse_timing_report(filepath):
    with open(filepath) as f:
        content = f.read()
    lines = content.splitlines()

    # Locate the path section: from the "Point ... Incr ... Path" header down
    # to the first "data arrival time" line. (The second "data arrival time"
    # at the end of the slack computation is excluded.)
    start_idx = end_idx = None
    for i, line in enumerate(lines):
        if start_idx is None and re.match(r'\s*Point\s+Incr\s+Path', line):
            start_idx = i
        elif start_idx is not None and 'data arrival time' in line:
            end_idx = i
            break
    if start_idx is None or end_idx is None:
        raise ValueError("Could not locate timing path section "
                         "(missing 'Point' header or 'data arrival time')")
    section = lines[start_idx:end_idx + 1]

    # Merge wrapped lines: long pin names wrap and put numbers on the next
    # line. A wrapped name ends in ')' and has no floating-point numbers.
    merged = []
    i = 0
    while i < len(section):
        line = section[i]
        is_wrapped_name = (
            line.rstrip().endswith(')')
            and not re.search(r'\d+\.\d+', line)
        )
        if is_wrapped_name and i + 1 < len(section):
            merged.append(line.rstrip() + "  " + section[i + 1].lstrip())
            i += 2
        else:
            merged.append(line)
            i += 1

    # A real data arc: "<pin> (<cell_or_design>)  Incr  Path  [r|f]"
    arc_re = re.compile(
        r'^\s*(\S+)\s+\(([^)]+)\)\s+([\d.]+)\s+([\d.]+)\s*([rf]?)\s*$'
    )
    arrival_re = re.compile(r'^\s*data arrival time\s+([\d.]+)\s*$')

    arcs = []
    arrival_time = None
    for line in merged:
        m = arc_re.match(line)
        if m:
            pin, cell, incr, path, direction = m.groups()
            arcs.append({
                'pin': pin,
                'cell': cell,
                'incr': float(incr),
                'path': float(path),
                'dir': direction,
            })
            continue
        m = arrival_re.match(line)
        if m:
            arrival_time = float(m.group(1))

    # Attribute each Incr to the top-level module. Rules:
    #   * >=2 slashes in pin -> first component is the module (e.g.
    #     'fetch2_inst/R_7449/CK' -> 'fetch2_inst')
    #   * 1 slash in pin -> ambiguous. If the cell in parens looks like a
    #     Nangate stdcell ('<name>_X<digit>+'), the pin is a top-level
    #     glue gate (e.g. 'U1991/ZN (NAND2_X1)' -> '<top>'). Otherwise
    #     it's a submodule port boundary (e.g.
    #     'fetch_inst/br_dst[30] (fetch)' -> 'fetch_inst').
    stdcell_re = re.compile(r'_X\d+$')

    def module_of(pin, cell):
        parts = pin.split('/')
        if len(parts) >= 3:
            return parts[0]
        if len(parts) == 2:
            return '<top>' if stdcell_re.search(cell) else parts[0]
        return '<top>'

    module_delays = defaultdict(float)
    module_counts = defaultdict(int)
    for a in arcs:
        mod = module_of(a['pin'], a['cell'])
        module_delays[mod] += a['incr']
        module_counts[mod] += 1

    # Header metadata
    startpoint = endpoint = None
    slack = None
    for line in lines:
        s = line.strip()
        if s.startswith('Startpoint:'):
            startpoint = s[len('Startpoint:'):].strip()
        elif s.startswith('Endpoint:'):
            endpoint = s[len('Endpoint:'):].strip()
        else:
            m = re.match(r'^\s*slack\s*\(([^)]+)\)\s+(-?[\d.]+)\s*$', line)
            if m:
                slack = (m.group(1), float(m.group(2)))

    return {
        'arcs': arcs,
        'module_delays': dict(module_delays),
        'module_counts': dict(module_counts),
        'arrival_time': arrival_time,
        'startpoint': startpoint,
        'endpoint': endpoint,
        'slack': slack,
    }


def format_report(r):
    bar = "=" * 80
    out = [bar, "CRITICAL PATH MODULE BREAKDOWN", bar]

    if r['startpoint']:
        out.append(f"Startpoint: {r['startpoint']}")
    if r['endpoint']:
        out.append(f"Endpoint:   {r['endpoint']}")
    if r['arrival_time'] is not None:
        out.append(f"Data arrival time: {r['arrival_time']:.6f} ns")
    if r['slack']:
        status, val = r['slack']
        out.append(f"Slack ({status}): {val:.6f} ns")
    out.append("")

    total = sum(r['module_delays'].values())
    out.append(f"{'Module':<28} {'Delay (ns)':>12} {'% of path':>11} {'Arcs':>6}")
    out.append("-" * 80)
    for mod, delay in sorted(r['module_delays'].items(),
                             key=lambda x: x[1], reverse=True):
        pct = (delay / total * 100) if total > 0 else 0.0
        out.append(f"{mod:<28} {delay:>12.6f} {pct:>10.2f}% "
                   f"{r['module_counts'][mod]:>6}")
    out.append("-" * 80)
    total_arcs = sum(r['module_counts'].values())
    out.append(f"{'TOTAL':<28} {total:>12.6f} {100.0:>10.2f}% {total_arcs:>6}")
    out.append(bar)
    return "\n".join(out)


INPUT_PATH = "build/syn/top_tb/timing.rpt"
OUTPUT_PATH = "../syn_results/extracted_timing.rpt"


def main():
    input_path = sys.argv[1] if len(sys.argv) > 1 else INPUT_PATH
    output_path = sys.argv[2] if len(sys.argv) > 2 else OUTPUT_PATH
    r = parse_timing_report(input_path)
    formatted = format_report(r)
    print(formatted)

    out_dir = os.path.dirname(OUTPUT_PATH)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    with open(OUTPUT_PATH, 'w') as f:
        f.write(formatted + "\n")
    print(f"\nReport written to {OUTPUT_PATH}")


if __name__ == "__main__":
    main()