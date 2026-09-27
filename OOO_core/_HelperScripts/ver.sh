#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
SIM_DIR="$REPO_ROOT/verilator/sim"
RESULTS_DIR="$REPO_ROOT/ver_results"

if [ "$#" -eq 0 ]; then
    echo "Usage: source sim_verilator.sh <test1.elf> [test2.elf ...]"
    return 1 2>/dev/null || exit 1
fi

mkdir -p "$RESULTS_DIR"

cd "$SIM_DIR" || {
    echo "ERROR: could not cd into $SIM_DIR"
    return 1 2>/dev/null || exit 1
}

echo "===== Verilator Test Run: $(date) ====="

for test in "$@"; do
    name=$(basename "$test" .elf)
    outfile="$RESULTS_DIR/${name}_verilator.txt"

    echo "---------- Running Verilator test: $test ----------"

    make run_verilator_top_tb PROG="$REPO_ROOT/mp_ooo/$test" 2>&1 | tee >(tail -n 100 > "$outfile")

    echo ""
done

echo "===== All Verilator tests complete ====="
echo "Results saved to $RESULTS_DIR/"