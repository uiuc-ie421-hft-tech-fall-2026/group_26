#!/usr/bin/env bash
# Run both parsers. The .py files live next to this script; their input
# and output paths are resolved relative to $PWD (wherever you invoke
# this from), not to the script's own location.
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

python3 "$SCRIPT_DIR/parse_area.py"
echo
python3 "$SCRIPT_DIR/parse_timing.py"