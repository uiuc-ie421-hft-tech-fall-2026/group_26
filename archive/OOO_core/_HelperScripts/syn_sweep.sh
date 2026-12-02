#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
SYN_DIR="$MP_OOO/build/syn/top_tb"
CONFIG_FILE="$MP_OOO/configs/config.yaml"
PARSE_SCRIPT="$MP_OOO/../_HelperScripts/parse.sh"

SWEEP_DIR="$REPO_ROOT/syn_sweep_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$SWEEP_DIR"

START=1600
END=1570
STEP=10

# Back up original config
# cp "$CONFIG_FILE" "$CONFIG_FILE.bak"
# echo "Original config backed up to $CONFIG_FILE.bak"

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO"; exit 1; }

for (( clk=START; clk>=END; clk-=STEP )); do
    echo ""
    echo "=============================================="
    echo "  SWEEP: clock_period = ${clk} ps"
    echo "  $(date)"
    echo "=============================================="

    # Patch clock_period in top_tb sim block
    # Matches the indented clock_period under top_tb's sim section
    sed -i -E "s/^(\s*)clock_period:\s*[0-9]+\s*$/\1clock_period: ${clk}/" "$CONFIG_FILE"

    RUN_DIR="$SWEEP_DIR/${clk}"
    mkdir -p "$RUN_DIR"

    TIMESTAMP_FILE="$RUN_DIR/timestamp.txt"

    START_TIME="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "Start time: $START_TIME" > "$TIMESTAMP_FILE"

    # Run synthesis
    echo "---------- scons syn ----------"
    scons syn

    # Run parse script and save its output
    if [[ -f "$PARSE_SCRIPT" ]]; then
        source "$PARSE_SCRIPT" 2>&1 | tee "$RUN_DIR/${clk}_parsed.txt"
    fi

    # Copy reports
    for rpt in area.rpt timing.rpt; do
        if [[ -f "$SYN_DIR/$rpt" ]]; then
            cp "$SYN_DIR/$rpt" "$RUN_DIR/${clk}_${rpt}"
            echo "Saved $rpt -> $RUN_DIR/${clk}_${rpt}"
        else
            echo "WARNING: $rpt not found"
        fi
    done

    # Copy extracted reports if parse.sh generated them
    for ext in extracted_area.rpt extracted_timing.rpt; do
        SRC="$REPO_ROOT/syn_results/$ext"
        if [[ -f "$SRC" ]]; then
            cp "$SRC" "$RUN_DIR/${clk}_${ext}"
        fi
    done

    echo "Done: clock_period=${clk}"

    END_TIME="$(date '+%Y-%m-%d %H:%M:%S')"
    echo "End time: $END_TIME" >> "$TIMESTAMP_FILE"
done

# Restore original config
cp "$CONFIG_FILE.bak" "$CONFIG_FILE"
echo ""
echo "=============================================="
echo "  SWEEP COMPLETE. Restored original config."
echo "  Results in: $SWEEP_DIR"
echo "=============================================="