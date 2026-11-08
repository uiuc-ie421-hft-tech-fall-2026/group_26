#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
RESULTS_DIR="$REPO_ROOT/test_results"
PARAMS_FILE="$MP_OOO/rtl/pkg/params.sv"

if [ "$#" -eq 0 ]; then
    echo "Usage: source power.sh <test1.elf> [test2.elf ...]"
    return 1 2>/dev/null || exit 1
fi

mkdir -p "$RESULTS_DIR"
cp "$PARAMS_FILE" "$RESULTS_DIR/params.txt"

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO"; return 1 2>/dev/null || exit 1; }
echo "===== Test Run: $(date) ====="

for test in "$@"; do
    name=$(basename "$test" .elf)
    outfile="$RESULTS_DIR/${name}.txt"

    echo "---------- Running: $test ----------"
    scons power PROG="$test" 2>&1 | tee >(tail -n 100 > "$outfile")
    echo ""
done

echo "===== All tests complete ====="
echo "Results saved to $RESULTS_DIR/"