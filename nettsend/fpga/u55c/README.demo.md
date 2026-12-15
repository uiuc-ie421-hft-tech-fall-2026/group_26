# NettSend PCIe replay demo on Alveo U55C

Run the same Ethernet order fixture through `legacy` and `custom` on the same U55C. Verify the two tickets returned by each design and report the first-ticket speedup. The host injects and retrieves the raw frame bytes through PCIe and the XRT-controlled AXI-Lite registers. The benchmark can run with the QSFP ports disconnected.

## Use the images already in Git

Commit `7356b4f` added [`nettsend/fpga/nettsend-pcie-demo.tar.gz`](../nettsend-pcie-demo.tar.gz) with both finished hardware images, the routed timing reports, and the Vitis logs. Both hardware links completed. Offline inspection confirmed that each XCLBIN is a partial image for `xilinx_u55c_gen3x16_xdma_3_202210_1` with `nettsend_u55c_kernel` and interface UUID `b7ac1abe-1e3e-1cb6-86d5-a81232452676`. The original build source revision and the on-card benchmark still need confirmation. [AMD XRT binary format](https://xilinx.github.io/XRT/2023.1/html/formats.html)

On the Linux lab host, pull `u55c-impl` in `~/NettSend-u55c` and run the following once. It verifies the archive against the EWS checksum and sets up the paths used by the benchmark. Then complete the read-only checks in [section 5](#5-inspect-the-files-and-build-the-linux-host-runner).

```bash
(
  set -eo pipefail
  cd "$HOME/NettSend-u55c"
  archive=nettsend/fpga/nettsend-pcie-demo.tar.gz
  bundle="$HOME/nettsend-pcie-demo"
  test ! -e "$bundle" || { echo "Bundle already exists at $bundle"; exit 1; }

  printf '%s  %s\n' e637e9cf01acf08c168426f51783937285731c2aef1b10f0361be826aade8d0d "$archive" | sha256sum -c -
  mkdir "$bundle"
  tar -xzf "$archive" -C "$bundle"
  ln -s link.ByzR44/nettsend_u55c.xclbin "$bundle/legacy/nettsend_u55c.xclbin"
  ln -s link.KSJ5pv/nettsend_u55c.xclbin "$bundle/custom/nettsend_u55c.xclbin"
  git log -1 --format=%H -- "$archive" > "$bundle/archive-commit.txt"

  cd "$bundle"
  cat > SHA256SUMS <<'HASHES'
76d6bd200f20b5ecfc96d94785c9abb5c77af65a762518f96f8c4961e6ed4587  legacy/nettsend_u55c.xclbin
250d767bb159112365f15c8567160341a608cd2e2337a52ec2047dd519c231b7  custom/nettsend_u55c.xclbin
HASHES
  sha256sum -c SHA256SUMS
)
```

## 1. Verify the images before using the card

Both modes use the same `nettsend_u55c_kernel` wrapper. Its top-level ports are the application clock, reset, and AXI-Lite control interface. `package_xo.tcl` packages it as a user-managed kernel, and `link.sh` links it with `v++ --link --target hw` against the U55C XDMA platform. At run time, `run_nettsend` calls `xrt::device::load_xclbin` on the selected user PCI device. That programs the XRT application region and preserves the installed shell. The replay runner's reset is an AXI-Lite command to its own kernel. [Replay RTL](nettsend_u55c_kernel.sv) · [Link script](link.sh) · [XRT loader](run_nettsend.cpp) · [Alveo partition compatibility](https://xilinx.github.io/XRT/2022.1/html/platforms_partitions.html)

This is the expected Alveo application loading path. XRT checks the image's interface UUID against the installed shell, and Vitis checks that the design fits the reconfigurable region. A bad kernel can still hang application transactions or temporarily put the device out of service. The source, simulation, and archived implementation results give evidence about the bundled design. Check the actual lab card and complete the on-card test before signing off the demo. [AMD XRT partition and AXI protection](https://xilinx.github.io/XRT/2022.1/html/security.html)

The local Verilator check verified both tickets for each mode. It measured 5,018 cycles for `legacy` and 398 cycles for `custom`, a simulated speedup of 12.608×. Use a successful on-card run for the hardware result.

| Check | Evidence to collect before loading |
| --- | --- |
| Image origin | Both files came from successful, separate `u55c-xclbin` runs with `U55C_MODE=legacy` and `U55C_MODE=custom`. Save the source commit, mode, and run directory for each. Both images have the same default filename and kernel name, so use the build records to distinguish them. |
| Build status | Record successful Vitis hardware links and review the routed reports for both images. Confirm setup and hold timing pass, there are no unresolved implementation or DRC errors, and the application clock is 100 MHz in both builds. |
| File integrity | Compare SHA-256 checksums made on EWS with the files on the lab host. |
| Shell compatibility | Inspect both files with `xclbinutil` and the assigned U55C with `xrt-smi examine` or `xbutil examine`. Each image should target `xilinx_u55c_gen3x16_xdma_3_202210_1` and contain `nettsend_u55c_kernel`. The installed shell may show its deployment name, such as `xilinx_u55c_gen3x16_xdma_base_3`. Confirm it corresponds to the development target. When comparing UUIDs, use the image's parent interface UUID and shell's child interface UUID. The image UUID and shell logic UUID identify different objects. |
| Hardware access | Use the user BDF shown by XRT on the U55C assigned to the team. Load one image at a time while the card is available for the demo. Keep shell flashing and device resets with lab staff. |

For a hardware load error, record the exact XRT message and BDF and stop the run. In particular, a shell mismatch calls for checking the image and installed shell. An AXI timeout or a device that disappears from XRT calls for reporting the failure to the lab.

## 2. Get the source and identify the correct pair

Use the `u55c-impl` branch in your own checkout. The matched replay build was introduced in commit `8309135`. Build both modes from the same source revision, and use that revision for the host runner and fixture checker. If you already have a checkout, switch and pull there.

```bash
cd "$HOME"
git clone --branch u55c-impl https://github.com/IE421-497/NettSend.git NettSend-u55c
cd "$HOME/NettSend-u55c"
git log -1 --oneline
```

| Mode | What runs |
| --- | --- |
| `legacy` | Historical RV32I pipeline. Software handles the replay's Ethernet, IPv4, UDP, and MoldUDP64 parsing, order decision, and ticket serialization. |
| `custom` | NettSend's hardware RX and TX paths, strategy firmware, and `PKT.*` packet reads. |

Use `nettsend/fpga/u55c/build/legacy/link.*/nettsend_u55c.xclbin` and `nettsend/fpga/u55c/build/custom/link.*/nettsend_u55c.xclbin`. Choose the directories from the successful link messages. The older `baseline_core.xclbin` runs a different preloaded fixture. The `nettsend_cmac.xclbin` image is for the separate wire test. The `load` mode is available for an instruction-level comparison within the NettSend datapath. [Modes and register map](README.md)

## 3. Build the pair on EWS if needed

An existing pair with its build records can go straight to [transfer](#4-transfer-the-verified-pair-to-the-lab-host). To rebuild, use a Linux build host with Vivado and Vitis 2025.1, and the U55C development platform installed under `~/fpga_platforms/opt/xilinx/platforms`. The `.xpfm` needs the rest of its extracted platform directory, including `hw/`. The EWS setup uses the standard Vivado tool license for synthesis and implementation. [AMD U55C downloads](https://www.amd.com/en/support/downloads/alveo-downloads.html/accelerators/alveo/u55c.html)

**Generate the firmware RAM images.** Run on a machine with RISC-V-capable Clang, LLD, and Python 3. Run from the repo root. If this machine differs from your EWS build host, copy each pair into the same mode-specific directory on EWS.

```bash
make -C nettsend u55c-images U55C_MODE=legacy
make -C nettsend u55c-images U55C_MODE=custom
```

Each of `nettsend/fpga/u55c/build/legacy/` and `nettsend/fpga/u55c/build/custom/` needs its own `nettsend_itcm.mem` and `nettsend_dtcm.mem`. Preserve the mode names when transferring them. The `.xo` packaging target consumes these files directly.

**Package and link each image.** Run from the repo root on EWS in Bash. If the build host needs the lab's alternate clock-adapter repository, export `U55C_IP_REPO` to its absolute path in the same shell before running this block. In the original lab build it was under `baseline_core/build/clock-ip-retry.AC4hf9/iprepo`. On a different account, use a copy of the known working repository or the corresponding repository from that account's successful baseline build. `link.sh` validates the generated IP against the alternate before resuming synthesis. [Platform setup and adapter details](README.md#build-on-ews)

```bash
(
  set -eo pipefail
  cd "$HOME/NettSend-u55c"

  module load xilinx/2025.1
  source /software/xilinx-2025.1/2025.1/Vitis/settings64.sh
  export XILINX_VIVADO=/software/xilinx-2025.1/2025.1/Vivado
  export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
  platform_id=xilinx_u55c_gen3x16_xdma_3_202210_1
  export U55C_PLATFORM="$PLATFORM_REPO_PATHS/$platform_id/$platform_id.xpfm"
  test -r "$U55C_PLATFORM" || { echo "Missing $U55C_PLATFORM"; exit 1; }

  git log -1 --oneline
  for mode in legacy custom; do
    for image in nettsend_itcm.mem nettsend_dtcm.mem; do
      test -s "nettsend/fpga/u55c/build/$mode/$image" || {
        echo "Missing firmware image for $mode: $image"
        exit 1
      }
    done
    make -C nettsend u55c-xo U55C_MODE="$mode"
    make -C nettsend u55c-xclbin U55C_MODE="$mode" U55C_CLOCK_ID=2 \
      U55C_IP_REPO="${U55C_IP_REPO:-}"
  done
)
```

Each link prints a `link.*` directory and ends by listing `nettsend_u55c.xclbin`. `ews-link.log` contains the hardware link log. Runs using the alternate IP also emit `ip-selection.log`. Look in `_x/link/vivado/vpl/prj/prj.runs/impl_1/` or `_x/reports/link/` within each successful run for the routed timing summary and implementation reports. Read the setup and hold summary and confirm the replay kernel uses the fixed 100 MHz clock, ID 2. Use the routed clock report for this check. The XRT container can also list the shell's scalable clocks. [AMD timing summary reference](https://docs.amd.com/r/2025.1-English/ug835-vivado-tcl-commands/report_timing_summary)

### Save the reports for each image

Set `run` to the full path printed by the successful link and run the following on EWS. Repeat for the second mode.

```bash
read -r -p 'Full link directory: ' run
find "$run/_x" -type f \( -iname '*timing*summary*.rpt' \
  -o -iname '*utilization*.rpt' -o -iname '*drc*.rpt' \) -print
```

Keep the final routed timing summary, the implementation utilization report, and `ews-link.log` with the corresponding image or in the team artifact store. Use the **Design Timing Summary** and **Clock Summary** from final implementation, including post-route physical optimization if it ran. Confirm nonnegative worst setup and hold slack and zero failing setup and hold endpoints. Record both clock periods and the following values in a short text or Markdown results file. Use the same utilization scope for both modes when comparing LUTs, FFs, BRAM, or DSPs. [AMD timing closure guide](https://docs.amd.com/r/2025.1-English/ug1388-acap-system-integration-validation-methodology/Timing-Closure)

These are the final routed **design-wide** figures in the bundled reports. Each image's replay kernel timing paths use `io_clk_freerun_00_clk_p` with a 10 ns period. The corresponding clock-domain setup slack is `+3.328 ns` for legacy and `+0.942 ns` for custom. Both clock domains have `+0.011 ns` hold slack. The design-wide setup and hold figures below include the remaining shell clocks.

| Mode | Replay clock | WNS / TNS (ns) | Setup failing endpoints | WHS / THS (ns) | Hold failing endpoints |
| --- | --- | --- | --- | --- | --- |
| `legacy` | 100 MHz | +0.003 / 0.000 | 0 | +0.009 / 0.000 | 0 |
| `custom` | 100 MHz | +0.003 / 0.000 | 0 | +0.009 / 0.000 | 0 |

The bundled timing summary for each mode is under its `link.*` directory at `_x/reports/link/imp/impl_1_hw_bb_locked_timing_summary_routed.rpt`. The per-kernel synthesis utilization report under `_x/reports/link/syn/` lists 3,167 LUTs, 3,205 registers, and 14 BRAM tiles for legacy, and 10,102 LUTs, 11,436 registers, and 22 BRAM tiles for custom. These are kernel-only synthesis counts.

The team can commit that summary with the source commit and image checksums. Bring the original reports to the demo so the timing and utilization are traceable to the two files you load.

## 4. Transfer the verified pair to the lab host

On EWS, make one transfer bundle. Paste the **full path of each successful `link.*` directory** when prompted. The commands copy both images, all `.rpt` and `.rpx` reports, and the main Vitis link logs. The report paths under each mode stay intact. Enter the source commit used to build the pair when prompted.

```bash
(
  set -eo pipefail
  read -r -p 'Full legacy link directory: ' legacy_run
  read -r -p 'Full custom link directory: ' custom_run
  read -r -p 'Git commit used to build both images: ' source_commit

  test -n "$source_commit"
  test -s "$legacy_run/nettsend_u55c.xclbin"
  test -s "$custom_run/nettsend_u55c.xclbin"

  bundle="$HOME/nettsend-pcie-demo"
  if [ -e "$bundle" ]; then
    echo "There is already a bundle at $bundle. Use that pair or choose a fresh bundle path."
    exit 1
  fi
  for mode in legacy custom; do
    run="$legacy_run"
    if [ "$mode" = custom ]; then run="$custom_run"; fi
    mkdir -p "$bundle/$mode/reports"
    cp "$run/nettsend_u55c.xclbin" "$bundle/$mode/"
    (
      cd "$run"
      find . -type f \( -iname '*.rpt' -o -iname '*.rpx' \
        -o -name 'ews-link.log' -o -name 'ip-selection.log' -o -name '*.xclbin.info' \) \
        -exec cp --parents -t "$bundle/$mode/reports" {} +
    )
  done
  printf '%s\n' "$source_commit" > "$bundle/source-commit.txt"
  cd "$bundle"
  sha256sum legacy/nettsend_u55c.xclbin custom/nettsend_u55c.xclbin > SHA256SUMS
)
```

Put the directory at `~/nettsend-pcie-demo` on the lab host. Use `hft05` when that card is assigned to the team. If lab SSH can reach EWS, run this on the lab host with the actual EWS account and full hostname. Otherwise, download the bundle to your workstation and use the lab's Guacamole upload or its approved file-transfer route. Keep the two mode directories separate. [Guacamole file transfers](https://guacamole.apache.org/doc/gug/using-guacamole.html#transferring-files)

```bash
read -r -p 'EWS NetID: ' EWS_NETID
read -r -p 'Full EWS hostname: ' EWS_HOST
scp -r "$EWS_NETID@$EWS_HOST:nettsend-pcie-demo" "$HOME/"
```

For a single upload, run `tar -czf "$HOME/nettsend-pcie-demo.tar.gz" -C "$HOME" nettsend-pcie-demo` on EWS. Share that file through the team artifact store or attach it to a GitHub Release. On the destination, `tar -xzf "$HOME/nettsend-pcie-demo.tar.gz" -C "$HOME"` recreates the directory layout used below. [GitHub release asset limits](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases#storage-and-bandwidth-quotas)

## 5. Inspect the files and build the Linux host runner

On the lab host, use a checkout containing the matching source and the lab's XRT installation. These commands inspect the images and compile the C++ host executable. They leave the card configuration alone.

```bash
cd "$HOME/NettSend-u55c"
source /opt/xilinx/xrt/setup.sh

bundle="$HOME/nettsend-pcie-demo"
if [ -f "$bundle/source-commit.txt" ]; then
  cat "$bundle/source-commit.txt"
else
  cat "$bundle/archive-commit.txt"
fi
git rev-parse HEAD
(cd "$bundle" && sha256sum -c SHA256SUMS)

xclbinutil --info --input "$bundle/legacy/nettsend_u55c.xclbin"
xclbinutil --info --input "$bundle/custom/nettsend_u55c.xclbin"
xrt-smi examine

make -C nettsend u55c-host U55C_MODE=custom XILINX_XRT=/opt/xilinx/xrt
```

Use `xbutil examine` if that is the installed XRT CLI. With the BDF identified, `xrt-smi examine -d "$BDF" -r platform` shows more detail when supported. Verify the image and shell as described in section 1. The host runner is `nettsend/fpga/u55c/build/custom/run_nettsend` and takes either image. If the lab host lacks the C++ compiler or XRT headers, build this executable on a compatible Linux machine and copy it to that path on the lab host. [AMD XCLBIN inspection](https://docs.amd.com/r/2024.1-English/ug1393-vitis-application-acceleration/xclbinutil-Utility)

## 6. Run the benchmark on the assigned U55C

The next block **loads and runs both images in sequence**. Have the person operating the lab card enter the user BDF they just checked. `run_nettsend` loads the selected `.xclbin`, starts firmware, submits `orders.bin`, captures both ticket frames, sends `end.bin`, and checks firmware completion. The Python checker verifies the two inputs match across modes and checks each returned frame against the expected protocol bytes and checksums.

```bash
(
  set -eo pipefail
  cd "$HOME/NettSend-u55c"
  source /opt/xilinx/xrt/setup.sh

  bundle="$HOME/nettsend-pcie-demo"
  runner=nettsend/fpga/u55c/build/custom/run_nettsend
  test -x "$runner"
  (cd "$bundle" && sha256sum -c SHA256SUMS)
  read -r -p 'U55C user BDF from XRT: ' BDF
  test -n "$BDF"

  trial=$(mktemp -d "$bundle/trial.XXXXXX")
  printf 'Results directory: %s\n' "$trial"
  for mode in legacy custom; do
    python3 nettsend/fpga/u55c/smoke.py "$trial/$mode"
    "$runner" "$BDF" "$bundle/$mode/nettsend_u55c.xclbin" "$trial/$mode" \
      2>&1 | tee "$trial/$mode/host.log"
  done

  python3 nettsend/fpga/u55c/smoke.py "$trial/legacy" \
    --baseline legacy --compare-custom "$trial/custom" | tee "$trial/comparison.txt"
)
```

The comparison must print two `PASS ticket` lines for each mode and `First-ticket speedup at the same clock`. Each mode's directory contains `orders.bin`, `end.bin`, `tickets.txt`, and `host.log`. The trial directory also has `comparison.txt`. Rerunning the block creates a new trial directory. Record the BDF, source commit, exact pair, and test context alongside any result you present.

| Failure | What to check |
| --- | --- |
| Metadata shows a different kernel or target | Locate the build directories again and select the two `nettsend_u55c.xclbin` files from the matching modes. |
| File checksum fails | Recopy the affected image from the verified bundle. |
| XRT reports a shell mismatch, busy device, or permission error | Save the exact error. Check the selected user BDF, assigned card, shell, and lab access. |
| Host times out waiting for firmware or tickets | Keep `host.log`. Check the mode's firmware images, the matching host/source revision, and the correct kernel name. Report device or driver errors to the lab. |
| Oracle fails or input fixtures differ | Keep the two trial directories and the error output. Regenerate both fixture directories from the same checkout before repeating the comparison. |

## 7. Present the demo and report the result

1. Explain the input. One synthetic orders frame contains two ALPHA orders. Both designs produce the same verified ticket decisions and wire-format fields. The firmware also receives an end-of-session frame.
2. Run the paired test and show `comparison.txt`. Read out each design's first-ticket cycles and the speedup. If you have several successful pairs, report the median latency for each mode and the number of pairs.
3. Explain the counter. The measurement starts at the first accepted RX beat and ends at the first accepted TX beat. PCIe staging occurs before that interval and host readback occurs afterward. The second ticket checks correctness and can include waiting for the host to release the first captured ticket. [Benchmark timing and scope](README.md#compare-performance)

Calculate **system speedup = legacy cycles ÷ custom cycles**. At the confirmed 100 MHz replay clock, one cycle is 10 ns. The result measures the combined datapath changes in the historical-core comparison, including parsing, packet reads, and ticket serialization. For a fallback, show a recorded successful hardware run with its `comparison.txt`, or run the simulation and label the numbers as simulated. [Simulation commands](README.md#smoke-test)

### Hand this to another coding agent

> Read `nettsend/fpga/u55c/README.demo.md`. Identify the current host, checkout commit, and two image paths. Prepare or verify the legacy and custom bundle, confirm the routed timing and metadata, and report any missing evidence. On the lab host, use the read-only XRT commands to verify the assigned user BDF and installed shell. Walk the operator through section 6 when they have the card. Preserve both `host.log` and `tickets.txt` files and `comparison.txt`. Quote hardware measurements only from a successful lab trial. The benchmark is the matched legacy and custom PCIe replay pair.
