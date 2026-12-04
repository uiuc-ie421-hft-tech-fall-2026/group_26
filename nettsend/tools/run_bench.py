#!/usr/bin/env python3
"""Run the merged frame benchmark without overwriting the historical report."""

import argparse
from pathlib import Path
from shutil import copyfile
import subprocess
import sys
from tempfile import TemporaryDirectory


def run(*command):
    result = subprocess.run([str(arg) for arg in command], text=True, capture_output=True, timeout=60)
    if result.returncode:
        raise RuntimeError(f"{command[0]} returned {result.returncode}\n{result.stdout}\n{result.stderr}")
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", required=True)
    parser.add_argument("--seeds", nargs="+", type=int, required=True)
    args = parser.parse_args()
    out = Path("sim/obj_bench")
    host = run(out / "host")
    (out / "host.txt").write_text(host)
    expected = dict(line.split() for line in host.splitlines() if len(line.split()) == 2)
    frames = Path("tests/fixtures/frames.bin")
    for mode, layer in (("load", 2), ("custom", 3)):
        symbols = {name: addr for addr, _, name in
                   (line.split() for line in run(args.nm, "--defined-only", out / f"{mode}.elf").splitlines())}
        for seed in args.seeds:
            stats = out / f"stats_l{layer}_{seed}.csv"
            trace = out / f"trace_l{layer}_{seed}.csv"
            csr = out / f"csr_l{layer}_{seed}.csv"
            availability = out / f"availability_l{layer}_{seed}.csv"
            sim = run(out / "Vtb_bench", f"+PROG={out / (mode + '.hex')}", f"+SEED={seed}",
                      f"+USE_PKT={int(layer == 3)}", f"+STATS={stats}", f"+TRACE={trace}",
                      f"+CSR_EVENTS={csr}", f"+FRAMES={frames}", f"+AVAILABILITY={availability}",
                      f"+MAILBOX={symbols['mailbox']}", f"+EXIT_PC={symbols['_exit']}")
            print(sim.splitlines()[0])
            records = stats.read_text().splitlines()
            final = records[-1].split()
            if len(records) - 2 != int(expected["messages"]) or final[2] != expected["expect_best_bid"] or final[4] != expected["expect_best_ask"]:
                raise RuntimeError(f"{mode} seed {seed}: incorrect benchmark output. See {stats}")
            stream_args = ("--frames", frames, "--pkt-availability", availability) if layer == 3 else ()
            print(run(sys.executable, "tools/rv32i_iss.py", "--mem", out / f"{mode}.hex", *stream_args,
                      "--csr-events", csr, "--trace", out / "reference.csv", "--compare", trace).strip())

    # Stage only the requested seeds so earlier runs cannot affect the report.
    with TemporaryDirectory(dir=out) as report_dir:
        report = Path(report_dir)
        for layer in (2, 3):
            for seed in args.seeds:
                file = f"stats_l{layer}_{seed}.csv"
                copyfile(out / file, report / file)
        print(run(sys.executable, "tools/latency_report.py", "--host", out / "host.txt",
                  "--l2", report / "stats_l2_*.csv", "--l3", report / "stats_l3_*.csv",
                  "--out", out / "latency_results.md").strip())
    print("PASS bench")


if __name__ == "__main__":
    main()
