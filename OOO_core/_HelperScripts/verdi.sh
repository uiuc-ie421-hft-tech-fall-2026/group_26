#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
RESULTS_DIR="$REPO_ROOT/test_results"

if [ "$#" -ne 1 ]; then
    echo "Usage: source verdi.sh <test.elf>"
    return 1 2>/dev/null || exit 1
fi

TEST="$1"
NAME=$(basename "$TEST" .elf)

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO"; return 1 2>/dev/null || exit 1; }

echo "---------- Running Verdi on: $TEST ----------"
scons verdi PROG="$TEST" &

echo ""
echo "===== Verdi run complete ====="