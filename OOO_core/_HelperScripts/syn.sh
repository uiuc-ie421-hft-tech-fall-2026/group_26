#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
SYN_DIR="$MP_OOO/build/syn/top_tb"
RESULTS_DIR="$REPO_ROOT/syn_results"
PARAMS_FILE="$MP_OOO/rtl/pkg/params.sv"
PARSE_SCRIPT="$MP_OOO/../_HelperScripts/parse.sh"

mkdir -p "$RESULTS_DIR"
cp "$PARAMS_FILE" "$RESULTS_DIR/params.txt"

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO";}

echo "===== Synthesis Run: $(date) ====="

OUTFILE="$RESULTS_DIR/syn_output.txt"

echo "---------- Running: scons syn ----------"
scons syn

echo ""
echo "---------- Running: parse.sh ----------"

if [[ -f "$PARSE_SCRIPT" ]]; then
    # Source the script so it runs in current shell context
    source "$PARSE_SCRIPT"
else
    echo "ERROR: parse.sh not found at $PARSE_SCRIPT"
fi

echo ""
echo "---------- Copying reports ----------"

AREA_RPT_SRC="$SYN_DIR/area.rpt"
TIMING_RPT_SRC="$SYN_DIR/timing.rpt"
AREA_RPT_DST="$RESULTS_DIR/original_area.rpt"
TIMING_RPT_DST="$RESULTS_DIR/original_timing.rpt"

if [[ -f "$AREA_RPT_SRC" ]]; then
    cp "$AREA_RPT_SRC" "$AREA_RPT_DST"
    echo "Copied area.rpt"
else
    echo "WARNING: area.rpt not found at $AREA_RPT_SRC"
fi

if [[ -f "$TIMING_RPT_SRC" ]]; then
    cp "$TIMING_RPT_SRC" "$TIMING_RPT_DST"
    echo "Copied timing.rpt"
else
    echo "WARNING: timing.rpt not found at $TIMING_RPT_SRC"
fi

echo ""
echo "========== OUTPUT FILES =========="

EXTRACTED_AREA="$RESULTS_DIR/extracted_area.rpt"
EXTRACTED_TIMING="$RESULTS_DIR/extracted_timing.rpt"

print_if_exists () {
    if [[ -f "$1" ]]; then
        echo "$1"
    else
        echo "(missing) $1"
    fi
}

print_if_exists "$OUTFILE"
print_if_exists "$RESULTS_DIR/params.txt"
print_if_exists "$AREA_RPT_DST"
print_if_exists "$TIMING_RPT_DST"
print_if_exists "$EXTRACTED_AREA"
print_if_exists "$EXTRACTED_TIMING"
