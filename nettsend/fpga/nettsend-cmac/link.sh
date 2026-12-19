#!/bin/bash
set -e
set -o pipefail

build=$1
platform=$2
vnx=$3
port=$4
clock_id=$5
repo=$6

case "$port" in
    0|1) ;;
    *) echo 'Set CMAC_PORT to the cabled VNx interface, 0 or 1'; exit 1 ;;
esac

test -f "$platform" || { echo 'Set U55C_PLATFORM to the installed .xpfm'; exit 1; }
platform_id="$(basename "$platform" .xpfm)"
hook="$vnx/Ethernet/post_sys_link.tcl"
cmac_xo="$vnx/Ethernet/_x.$platform_id/cmac_$port.xo"
nettsend_xo="$build/nettsend_cmac_kernel.xo"
test -s "$hook" || { echo 'Set VNX_DIR to the AMD network example checkout'; exit 1; }
test -s "$cmac_xo" || {
    printf 'Build the AMD CMAC XO first: make -C %s/Ethernet all DEVICE=%s INTERFACE=%s\n' "$vnx" "$platform" "$port"
    exit 1
}
test -s "$nettsend_xo" || { echo 'Run make cmac-xo first'; exit 1; }

adapter=clk_metadata_adapter_v1_0_vl_rfs.v
alternate="$repo/clk_metadata_adapter_v1_0/hdl/$adapter"
if [ -n "$repo" ]; then
    test -r "$alternate" || { echo "Clock adapter missing from U55C_IP_REPO: $alternate"; exit 1; }
fi

run="$(mktemp -d "$build/link.XXXXXX")"
cd "$run"
printf 'NettSend CMAC build directory: %s\n' "$run"

cat > connectivity.ini <<EOF
[connectivity]
nk=cmac_$port:1:cmac_$port
nk=nettsend_cmac_kernel:1:nettsend_cmac_kernel_1
stream_connect=cmac_$port.M_AXIS:nettsend_cmac_kernel_1.S_AXIS_RX
stream_connect=nettsend_cmac_kernel_1.M_AXIS_TX:cmac_$port.S_AXIS

[advanced]
param=compiler.userPostSysLinkOverlayTcl=$hook
EOF

link() {
    # VNx's Tcl hook connects its GT free-running clock. Keep CMAC on the
    # default clock flow because Vitis rejects partial overrides on a CU.
    "${VPP:-v++}" --link --target hw --platform "$platform" --config connectivity.ini \
        --clock.id="$clock_id:nettsend_cmac_kernel_1.ap_clk" \
        --output nettsend_cmac.xclbin "$@" "$nettsend_xo" "$cmac_xo"
}

if [ -n "$repo" ]; then
    link --user_ip_repo_paths "$repo" --save-temps --to_step vpl.generate_target 2>&1 | tee ip-selection.log
    set -- "$run"/_x/link/vivado/vpl/prj/prj.gen/my_rm/bd/ulp/ipshared/*/hdl/"$adapter"
    test -f "$1" || { echo 'No generated clock adapter found'; exit 1; }
    for selected in "$@"; do
        cmp -s "$selected" "$alternate" || { echo "Vitis selected a different adapter: $selected"; exit 1; }
    done
    echo 'Verified alternate clock adapter. Starting synthesis.'
    link --user_ip_repo_paths "$repo" --save-temps --from_step vpl.synth 2>&1 | tee ews-link.log
else
    link 2>&1 | tee ews-link.log
fi

ls -lh "$run/nettsend_cmac.xclbin"
