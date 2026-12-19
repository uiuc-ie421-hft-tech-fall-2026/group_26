#!/bin/bash
set -e
set -o pipefail

build=$1
platform=$2
clock_id=$3
repo=$4
xo="$build/nettsend_u55c_kernel.xo"
test -s "$xo" || { echo "Run make u55c-xo first"; exit 1; }
test -f "$platform" || { echo "Set U55C_PLATFORM to the installed .xpfm"; exit 1; }

adapter=clk_metadata_adapter_v1_0_vl_rfs.v
alternate="$repo/clk_metadata_adapter_v1_0/hdl/$adapter"
if [ -n "$repo" ]; then
    test -r "$alternate" || { echo "Clock adapter missing from U55C_IP_REPO: $alternate"; exit 1; }
fi

run="$(mktemp -d "$build/link.XXXXXX")"
cd "$run"
printf 'NettSend build directory: %s\n' "$run"

link() {
    "${VPP:-v++}" --link --target hw --platform "$platform" \
        --clock.id="$clock_id:nettsend_u55c_kernel_1.ap_clk" \
        --output nettsend_u55c.xclbin "$@" "$xo"
}

if [ -n "$repo" ]; then
    link --user_ip_repo_paths "$repo" --save-temps --to_step vpl.generate_target 2>&1 | tee ip-selection.log
    set -- "$run"/_x/link/vivado/vpl/prj/prj.gen/my_rm/bd/ulp/ipshared/*/hdl/"$adapter"
    test -f "$1" || { echo "No generated clock adapter found"; exit 1; }
    for selected in "$@"; do
        cmp -s "$selected" "$alternate" || { echo "Vitis selected a different adapter: $selected"; exit 1; }
    done
    echo 'Verified alternate clock adapter. Starting synthesis.'
    link --user_ip_repo_paths "$repo" --save-temps --from_step vpl.synth 2>&1 | tee ews-link.log
else
    link 2>&1 | tee ews-link.log
fi

ls -lh "$run/nettsend_u55c.xclbin"
