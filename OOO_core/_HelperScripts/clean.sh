#!/bin/bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"

DIRS=(
    "$REPO_ROOT/test_results"
    "$REPO_ROOT/ver_results"
    "$REPO_ROOT/syn_results"
)

echo "===== Cleaning build artifacts ====="

for dir in "${DIRS[@]}"; do
    if [ -d "$dir" ]; then
        echo "Cleaning: $dir"
        rm -rf "${dir:?}/"* "${dir:?}"/.[!.]* "${dir:?}"/..?* 2>/dev/null || true
    else
        echo "Skipping (not found): $dir"
    fi
done

echo "===== Clean complete ====="