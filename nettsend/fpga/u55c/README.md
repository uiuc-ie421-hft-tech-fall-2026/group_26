# NettSend U55C kernel

For the live legacy-versus-custom benchmark, follow the [PCIe replay demo README](README.demo.md). It covers image verification, transfer, the on-card test, and what to show in the demo.

`nettsend_u55c_kernel` provides a shared replay interface in the U55C XDMA shell. The XRT host stages complete Ethernet frames over PCIe. The kernel replays them at one 16-byte beat per clock while RX accepts data, then captures complete Ethernet tickets at TX. Physical Ethernet requires a MAC-connected platform.

The replay uses the same lab feed as the [system simulation](../../sim/tb_rx_system.sv). It accepts IPv4 packets from `192.0.2.10:16000` to `239.1.2.3:17000` for session `NETTSEND01` and enables ALPHA (locate 12) and BETA (locate 500). A write to the sequence registers before start changes the default starting sequence.

| Build mode | Datapath |
| --- | --- |
| `legacy` | Historical RV32I pipeline from the bundled `legacy/rtl` (originally `baseline_core/rtl`). Its software validates Ethernet, IPv4, UDP, and MoldUDP64 for the lab replay, applies the same ticket decision to ITCH Add Orders, and serializes the ticket including checksums. The hardware around it transfers bytes and timestamps. |
| `custom` | Full NettSend RX/TX RTL and strategy firmware with `PKT.*` packet reads. |
| `load` | The same NettSend RTL and firmware strategy, using ordinary loads for packet reads. Release and send operations match `custom`. |

Use `legacy` versus `custom` for the normal-core system comparison. Use `load` versus `custom` to isolate the packet-read instructions. The software feed baseline implements the valid lab replay and its end marker. It is scoped to this benchmark and does not reproduce the full NettSend feed fault and recovery behavior.

## Generate RAM images

From the repository root, on a machine with RISC-V-capable Clang and LLD:

```bash
make -C nettsend u55c-images U55C_MODE=custom
make -C nettsend u55c-images U55C_MODE=legacy
```

Each mode creates `nettsend_itcm.mem` and `nettsend_dtcm.mem` in `nettsend/fpga/u55c/build/<mode>/`. If EWS lacks Clang, transfer the two files for the selected mode into that same directory on EWS. Vivado packaging uses the existing files.

## Build on EWS

From the `NettSend-u55c` checkout on EWS:

```bash
module load xilinx/2025.1
source /software/xilinx-2025.1/2025.1/Vitis/settings64.sh
export XILINX_VIVADO=/software/xilinx-2025.1/2025.1/Vivado
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
platform_id=xilinx_u55c_gen3x16_xdma_3_202210_1
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/$platform_id/$platform_id.xpfm"
export U55C_IP_REPO="$HOME/u55c-iprepo"

make -C nettsend u55c-xo U55C_MODE=custom
make -C nettsend u55c-xclbin U55C_MODE=custom

make -C nettsend u55c-xo U55C_MODE=legacy
make -C nettsend u55c-xclbin U55C_MODE=legacy
```

`U55C_IP_REPO` in the example is the alternate-IP repository from the successful lab baseline build. Use the corresponding repository from your baseline run if it has a different path. The link checks the generated clock adapter against that repository before resuming at synthesis. The target uses clock ID 2, the lab platform's fixed 100 MHz clock. Vitis writes the output and logs into the printed `nettsend/fpga/u55c/build/<mode>/link.*/` directory. Use the routed timing report to check the signed-off clock and timing slack. [AMD IP repository precedence](https://docs.amd.com/r/2025.1-English/ug1702-vitis-accelerated-reference/v-General-Options?contentId=iuEbmfjnaSh6z7PTdLQhhQ)

## Smoke test

Use Verilator and the same LLVM tools to test the wrapper locally:

```bash
make -C nettsend u55c-test U55C_MODE=custom
make -C nettsend u55c-test U55C_MODE=legacy
```

The test covers independent AXI-Lite address/data arrival, response backpressure, byte writes, firmware restart, and TX backpressure between two tickets. The Python oracle checks the complete Ethernet, IPv4, UDP, and ticket bytes, including checksums and embedded ingress timestamps.

Build the XRT host executable on a compatible Linux development machine. Prepare the fixtures with Python:

```bash
make -C nettsend u55c-host U55C_MODE=custom XILINX_XRT=/opt/xilinx/xrt
python3 nettsend/fpga/u55c/smoke.py ./nettsend-smoke-legacy
python3 nettsend/fpga/u55c/smoke.py ./nettsend-smoke-custom
```

Transfer `run_nettsend`, both `.xclbin` files in separate `legacy/` and `custom/` directories, and both fixture directories to the lab card host. With authorized card access, set `BDF` to the device listed by `xrt-smi examine` and run:

```bash
source /opt/xilinx/xrt/setup.sh
xrt-smi examine
./run_nettsend "$BDF" ./legacy/nettsend_u55c.xclbin ./nettsend-smoke-legacy
./run_nettsend "$BDF" ./custom/nettsend_u55c.xclbin ./nettsend-smoke-custom
```

Bring each `tickets.txt` back into its corresponding fixture directory on the checkout machine.

```bash
python3 nettsend/fpga/u55c/smoke.py ./nettsend-smoke-legacy \
  --baseline legacy --compare-custom ./nettsend-smoke-custom
```

## Compare performance

For the system comparison, `legacy` and `custom` get the same runtime Ethernet frames, apply the same order decision, and emit equivalent ticket frames. The same replay wrapper and counter timestamp both paths. Check that both routed builds meet timing at the same kernel clock on the same U55C. The measured difference reflects the complete lab packet processing path, including software versus hardware parsing and serialization, as well as the CPU and ISA differences.

For the architecture's E1 comparison, build `load` using the same commands and substitute its capture directory:

```bash
python3 nettsend/fpga/u55c/smoke.py ./nettsend-smoke-load --compare-custom ./nettsend-smoke-custom
```

The comparison checks that the input files match and verifies both outputs against the same wire-format oracle. The ticket's ingress timestamp and UDP checksum can differ between boots. The reported ratio is baseline cycles divided by custom cycles, measured from the first accepted RX beat to the first accepted TX beat. PCIe submission occurs before the first timestamp and PCIe readback occurs after the second. The second ticket can wait for the host to release the first TX slot and is used for correctness. This test measures a single sample of packet replay latency.

The historical bring-up image (preserved in the repository backup at `temp/baseline_core/`) uses the same historical CPU RTL with a different preloaded bid fixture and timer. Build a new `legacy` image here to run the matched workload.

## AXI-Lite register map

All addresses are byte offsets, register accesses are word-aligned, and frame bytes are packed little endian within each host word.

| Offset | Access | Description |
| --- | --- | --- |
| `0x00` | W | 1 starts firmware, 2 resets the replay, 3 submits the RX frame, and 4 releases the captured TX frame |
| `0x04` | R | Bits 0–7 are running, feed armed, RX streaming, RX parser busy, TX frame ready, firmware done, CPU halted, and feed fault |
| `0x08` | RW | RX frame length in bytes, up to 1514 |
| `0x0c` | R | Captured TX frame length, zero until ready |
| `0x10` | R | Feed fault bits from the RX system |
| `0x14` | R | Firmware return code, valid when done |
| `0x18–0x1c` | RW | Low/high starting sequence, writable before starting firmware |
| `0x20–0x24` | R | Low/high ingress timestamp for the captured ticket |
| `0x28–0x2c` | R | Low/high TX launch timestamp for the captured ticket |
| `0x30–0x38` | R | CPU fault code, PC, and value in consecutive words |
| `0x0800–0x0fff` | W | RX frame staging, byte strobes supported |
| `0x1000–0x1063` | R | Captured TX frame, padded in its final word |

Wait for the feed to arm before submitting RX. The host may write the next RX frame when RX streaming is clear. Pace submissions against feed and TX capacity. TX bytes and timestamps remain available until the host releases the frame. A reset clears the replay state, discards staged frame lengths, and restores the default sequence. Submit fresh frame bytes after reset.
