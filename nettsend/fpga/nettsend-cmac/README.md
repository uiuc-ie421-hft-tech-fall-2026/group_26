# NettSend on the U55C 100 GbE port

The first milestone is two valid NettSend order tickets returned over a physical 100 GbE link between the U55C and the Mellanox ConnectX-4 in `hft05`. Both devices are in the same server. For a direct test, cable the NIC port to the selected U55C QSFP port. Use the same two-order fixture as the [PCIe replay benchmark](../u55c/README.md). PCIe loads the `.xclbin` and reads status. The feed frames and returned tickets travel over the physical link.

```text
hft05 ConnectX-4 <-> QSFP cable <-> U55C VNx CMAC <-> 512-bit streams <-> NettSend RX, CPU and TX
                                                                        ^
                                                                hft05 XRT / PCIe
```

VNx supplies the CMAC, GT wiring, FCS handling and crossings between the Ethernet clock and its application clock. NettSend processes raw frames directly and reuses the custom-instruction firmware. NettSend's application clock uses the shell's fixed 100 MHz clock, ID 2. VNx uses its default clock flow, including the free-running GT clock wired by AMD's Tcl hook. Vitis can insert AXI4-Stream clock converters between the kernels when their application clocks differ. Check the generated block design for those crossings. This is a paced functional demo on a 100 GbE link. NettSend's 512-bit stream at 100 MHz can carry at most 51.2 Gb/s before application stalls, and the wrapper registers TX beats. Sustained packet rate and loss need their own measurement. [AMD VNx Ethernet kernel](https://github.com/Xilinx/xup_vitis_network_example/tree/master/Ethernet) · [Vitis clock options](https://docs.amd.com/r/2025.1-English/ug1702-vitis-accelerated-reference/clock-Options)

## 1. Verify the AMD CMAC on EWS

Run this from the `NettSend-u55c` checkout containing this folder. AMD lists the same `xilinx_u55c_gen3x16_xdma_3_202210_1` platform. Its VNx README lists tool combinations through Vitis 2022.2, so first check XO packaging on EWS 2025.1. Vivado needs an UltraScale+ Integrated 100G Ethernet Subsystem license to build the image. [VNx tools and platforms](https://github.com/Xilinx/xup_vitis_network_example#support)

```bash
cd "$HOME/NettSend-u55c"
module load xilinx/2025.1
source /software/xilinx-2025.1/2025.1/Vitis/settings64.sh
export XILINX_VIVADO=/software/xilinx-2025.1/2025.1/Vivado
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
platform_id=xilinx_u55c_gen3x16_xdma_3_202210_1
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/$platform_id/$platform_id.xpfm"
test -f "$U55C_PLATFORM"
export VNX_DIR="$HOME/xup_vitis_network_example"
git clone --recurse-submodules https://github.com/Xilinx/xup_vitis_network_example.git "$VNX_DIR"
git -C "$VNX_DIR" rev-parse HEAD
```

Reuse the existing VNx clone if you already have one. Save the VNx commit printed above with the build logs. Set the port for the test you intend to cable. The card's bracket label **QSFP 1** maps to VNx interface `0`, and **QSFP 2** maps to interface `1`. Confirm that label, the `hft05` interface name, and whether the peer uses RS-FEC with the lab. [U55C port mapping](https://docs.amd.com/r/en-US/ds978-u55c/Network-Interfaces)

```bash
read -r -p 'VNx interface (0 or 1): ' CMAC_PORT
export CMAC_PORT
set -o pipefail
make -C "$VNX_DIR/Ethernet" all DEVICE="$U55C_PLATFORM" INTERFACE="$CMAC_PORT" \
  2>&1 | tee "$HOME/vnx-cmac-${CMAC_PORT}-xo.log"
```

This packages the vendor CMAC `.xo`. To validate the link independently of NettSend, build or obtain AMD's `basic` reference image for that same port. The stock build command is below. If its shell build hits the same encrypted clock adapter error seen in the PCIe build, inspect its `v++` log before retrying. The NettSend link target below has the tested adapter selection check built in.

```bash
make -C "$VNX_DIR" all DEVICE="$U55C_PLATFORM" INTERFACE="$CMAC_PORT" DESIGN=basic \
  2>&1 | tee "$HOME/vnx-basic-${CMAC_PORT}.log"
```

The output is `basic.intf<port>.<platform>/vnx_basic_if<port>.xclbin` under VNx. On the lab hosts, use AMD's `test_link` to confirm RX alignment and the VNx `ping_fpga` example to verify bidirectional traffic before combining it with NettSend. [VNx reference host examples](https://github.com/Xilinx/xup_vitis_network_example/tree/master/xrt_host_api/examples)

## 2. Package NettSend and link both kernels on EWS

Use the U55C MAC assigned to this link as `CMAC_SOURCE_MAC`. Use the physical `hft05` NIC's MAC as `CMAC_PEER_MAC` (`cat /sys/class/net/<interface>/address` on `hft05`). The build puts these in the TX packet headers. If the cable moves to a different QSFP port, rebuild the link with that port's VNx XO. If either MAC changes, rerun XO packaging and link.

Use the two custom `nettsend_itcm.mem` and `nettsend_dtcm.mem` files already used by the `custom` PCIe build. They belong in `nettsend/fpga/u55c/build/custom/`. If you have a RISC-V Clang toolchain on the build host, `make -C nettsend cmac-images` regenerates them.

```bash
export U55C_IP_REPO="$HOME/u55c-iprepo"
read -r -p 'U55C source MAC: ' CMAC_SOURCE_MAC
read -r -p 'hft05 peer NIC MAC: ' CMAC_PEER_MAC
make -C nettsend cmac-xo CMAC_SOURCE_MAC="$CMAC_SOURCE_MAC" CMAC_PEER_MAC="$CMAC_PEER_MAC" &&
make -C nettsend cmac-xclbin VNX_DIR="$VNX_DIR" CMAC_PORT="$CMAC_PORT" \
  U55C_PLATFORM="$U55C_PLATFORM" U55C_IP_REPO="$U55C_IP_REPO"
```

Use your successful baseline run's `iprepo` if its path differs. The link script checks the generated clock adapter against that alternate IP before resuming synthesis. It connects `cmac_<port>.M_AXIS` to NettSend RX and NettSend TX to `cmac_<port>.S_AXIS`. The AMD post-link Tcl connects the pins and reference clocks to the shell. Each run prints a new `nettsend/fpga/nettsend-cmac/build/link.*` directory with `ip-selection.log`, `ews-link.log`, and the final `nettsend_cmac.xclbin` on success. Keep the routed timing summary and verify setup and hold slack at the actual clocks before using the image. [AMD GT attachment script](https://github.com/Xilinx/xup_vitis_network_example/blob/master/Ethernet/post_sys_link.tcl)

## 3. Run the two-ticket wire test

Run both test programs on `hft05` in separate terminals. The lab inventory lists the Mellanox NIC at `04:00.0` and the two Xilinx PCI functions at `83:00.0` and `83:00.1`. To identify the Linux NIC interface and the FPGA user-function BDF, run:

```bash
ls /sys/bus/pci/devices/0000:04:00.0/net/
xbutil examine
```

Confirm which NIC interface and U55C QSFP port the cable connects. `ethtool <interface>` and `ethtool --show-fec <interface>` show the NIC's link and FEC settings. With the card reserved and the `.xclbin` copied to `hft05`, load the XRT environment used for the other U55C tests. Set `DEVICE_BDF` to the user-function BDF reported by XRT and `CMAC_FEC` to `rs` or `off` to match the NIC.

```bash
make -C nettsend cmac-host
nettsend/fpga/nettsend-cmac/build/run_cmac "$DEVICE_BDF" "$CMAC_XCLBIN" "$CMAC_PORT" "$CMAC_FEC"
```

After the host prints `NettSend armed`, run the peer tool within 90 seconds in the second `hft05` terminal. The peer tool uses the cabled Mellanox interface directly and requires permission to open a raw socket.

```bash
python3 nettsend/fpga/nettsend-cmac/wire_replay.py "$PEER_IF" "$CMAC_SOURCE_MAC"
```

The peer sends one order frame, validates both returned tickets including their checksums and sequence numbers, then sends the feed end marker. The runner requires at least two RX frames forwarded, exactly two TX frames accepted by CMAC, and `firmware exit=0`. The RX count includes background frames forwarded to the parser while the design is armed. The demo uses the lab feed `192.0.2.10:16000 → 239.1.2.3:17000` and session `NETTSEND01`. The peer tool captures raw Ethernet and can verify replies to `192.0.2.2:18001` without configuring that IP on the peer.

The FPGA result measures first-ticket cycles from RX start as seen by the NettSend wrapper to the first TX beat accepted by VNx. Cable time, peer NIC time and the CMAC crossings outside that interval require separate measurement. Use the matched `legacy` and `custom` PCIe replay builds for the baseline speedup. The wire demo establishes live NettSend RX and TX on the U55C.

## 4. Replay selected Databento orders

Prepare the PCAP as shown in the [root README](../../../README.md#replay-selected-databento-orders). The helper repackages two eligible Nasdaq ITCH orders and the session-end marker for the lab feed. The new capture has one second between those two frames. The test uses the fixed CMAC image in [`nettsend-cmac-fixed.tar.gz`](../nettsend-cmac-fixed.tar.gz). Its extracted `nettsend_cmac.xclbin` has SHA-256 `885599a6f265b543a50d6e749b99ea06aff46e9770931ab07585b3bf529c3592`.

Use the assigned U55C user BDF and the cabled VNx interface in the procedure above. The recorded run used VNx interface `1` and `rs` FEC. After `run_cmac` reports that the link is aligned and NettSend is armed, run the following in the peer pane. This uses the lab's existing permissions for `tcpdump` and `tcpreplay`.

```bash
PEER_IF=ens1np0  # Confirm the cabled Mellanox interface.
timeout -s INT 20s tcpdump -Q in -p -nn -X -i "$PEER_IF" -c 2 \
  'udp and src host 192.0.2.1 and src port 18000 and dst port 18001 and udp[8:4] = 0x4e545344' &
capture_pid=$!
sleep 1
/usr/bin/tcpreplay --intf1="$PEER_IF" "$HOME/cmac-databento.pcap" &&
wait "$capture_pid"
```

The two input frames should produce two inbound `NTSD` ticket datagrams. Compare their price and share fields against the values printed by the preparation script. For the recorded capture, the two prices were `0x00012688` and `0x000109a0` in units of $0.0001, and each ticket quantity was `0x00000064` (100 shares). The FPGA reported `RX frames forwarded=4 TX frames accepted by CMAC=2 firmware exit=0` and 396 first-ticket cycles. Use `wire_replay.py` with the synthetic fixture for automatic full-frame and checksum validation.

## Local regression test

```bash
make -C nettsend cmac-test
```

The test builds the existing firmware, verifies the wrapper's AXI-Lite control, drops a frame straddling the arm event, replays the shared order fixture, and compares the two complete TX frames against the same packet oracle used for PCIe replay. It rejects a reset request arriving with the first order beat and preserves the frame. It tests 512-bit beat boundaries and confirms TX works with a sink that asserts ready only after seeing valid. The local test passed in Verilator. Check final Vitis implementation, timing, and the physical link on the lab systems.
