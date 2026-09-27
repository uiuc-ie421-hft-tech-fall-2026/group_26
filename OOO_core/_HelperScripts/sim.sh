#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
RESULTS_DIR="$REPO_ROOT/test_results"
PARAMS_FILE="$MP_OOO/rtl/pkg/params.sv"

# Check for no_dump flag
DUMP_FLAG=""
if [ "$1" = "nd" ]; then
    DUMP_FLAG="DUMP_FSDB=0"
    shift
fi

if [ "$#" -eq 0 ]; then
    echo "Usage: source sim.sh [nd] <test1.elf> [test2.elf ...]"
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
    scons sim PROG="$test" $DUMP_FLAG 2>&1 | tee >(tail -n 100 > "$outfile")
    echo ""
done
echo "===== All tests complete ====="

# Generate memory access report from commit log
COMMIT_LOG="$MP_OOO/build/sim/vcs/top_tb/commit.log"
MEM_REPORT="$RESULTS_DIR/mem_report.txt"
if [ -f "$COMMIT_LOG" ]; then
    python "$REPO_ROOT/_HelperScripts/parse_mem.py" "$COMMIT_LOG" "$MEM_REPORT"
    echo "Memory report saved to $MEM_REPORT"
else
    echo "WARNING: commit.log not found at $COMMIT_LOG, skipping memory report"
fi
echo "Results saved to $RESULTS_DIR/"