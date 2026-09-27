#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
SIM_DIR="$REPO_ROOT/verilator/sim"
RESULTS_DIR="$REPO_ROOT/ver_results"

mkdir -p "$RESULTS_DIR"

cd "$SIM_DIR" || {
    echo "ERROR: could not cd into $SIM_DIR"
    exit 1
}

echo "===== Verilator Test Run: $(date) ====="

TESTS=(
    "tests/elf/coremark_im.elf"
    "tests/elf/aes_sha.elf"
    "tests/elf/fft.elf"
    "tests/elf/mergesort.elf"
    "tests/elf/image.elf"
    "tests/elf/compression.elf"
)

for test in "${TESTS[@]}"; do
    name=$(basename "$test" .elf)
    outfile="$RESULTS_DIR/${name}_verilator.txt"

    prog_path="$REPO_ROOT/mp_ooo/$test"

    echo "---------- Running Verilator: $test ----------"

    make run_verilator_top_tb PROG="$prog_path" 2>&1 | tee >(tail -n 100 > "$outfile")

    echo ""
done

echo "===== All Verilator tests complete ====="
echo "Results saved to $RESULTS_DIR/"