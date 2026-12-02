
#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
MP_OOO="$REPO_ROOT/mp_ooo"
RESULTS_DIR="$REPO_ROOT/test_results"
PARAMS_FILE="$MP_OOO/rtl/pkg/params.sv"

mkdir -p "$RESULTS_DIR"
cp "$PARAMS_FILE" "$RESULTS_DIR/params.txt"

cd "$MP_OOO" || { echo "ERROR: could not cd into $MP_OOO"; }
echo "===== Test Run: $(date) ====="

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
    outfile="$RESULTS_DIR/${name}.txt"

    echo "---------- Running: $test ----------"
    scons sim PROG="$test" DUMP_FSDB=0 2>&1 | tee >(tail -n 100 > "$outfile")
    echo ""
done

echo "===== All tests complete ====="
echo "Results saved to $RESULTS_DIR/"