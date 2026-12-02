#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
RESULTS_DIR="$REPO_ROOT/syn_results"
PARAMS_FILE="$MP_OOO/rtl/pkg/params.sv"
PARSE_SCRIPT="$MP_OOO/../_HelperScripts/parse.sh"

mkdir -p "$RESULTS_DIR"
cp "$PARAMS_FILE" "$RESULTS_DIR/params.txt"

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO";}

echo "===== Lint Run: $(date) ====="

echo "---------- Running: scons lint ----------"
scons lint 

echo ""
echo "===== Lint complete ====="