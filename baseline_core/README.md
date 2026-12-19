# Baseline core

Builds the historical NettSend RV32 pipeline from [`34873bd`](https://github.com/IE421-497/NettSend/tree/34873bd/nettsend/rtl) with local instruction and data memory. The three historical RTL files in `rtl/` are pinned to that revision. The AXI-Lite wrapper lets an XRT host start the core and read the result. Keep this folder inside the checkout so the build can reuse NettSend's [RAM module](../nettsend/rtl/memory/tcm_bank.sv), [ordinary-load firmware](../nettsend/sw/tick.c), [linker script](../nettsend/sw/link.ld), and [ELF loader](../nettsend/tools/elf2hex.py).

## Simulate locally

From the repository root, with RISC-V-capable Clang, LLD, Python 3, Verilator, and a C++ compiler on your path:

```sh
make -C baseline_core test
```

The build links the ordinary-load firmware and generates the two local RAM initialization images with the checked-in bid fixture. The testbench boots twice, sends AXI-Lite write address and data in both orders, and checks that responses hold under backpressure. Expect two `PASS baseline` lines with best bid `10000` and exit status `0`. The local simulation reported `3861` handler cycles, `2250` retired instructions at the firmware reporting point, and `7974` elapsed cycles per boot.

The `images` target generates the ELF and RAM files independently of simulation. Set `RISCV_CC` and `RISCV_LD` if your LLVM executables are outside `PATH`. Generated files, Vivado logs, and Vitis outputs go under `baseline_core/build/`.

## Build for the U55C on EWS

Use the EWS 2025.1 tools and the U55C development platform from the [lab setup guide](../README.md#43-make-vitis-recognize-the-platform). Set `U55C_PLATFORM` to the full path of the installed `.xpfm`.

```sh
module load xilinx/2025.1
make -C baseline_core xclbin U55C_PLATFORM="$U55C_PLATFORM"
```

`make xo` runs the Vivado packaging script by itself and produces `build/baseline_core_kernel.xo`. The `xclbin` target then links it into `build/baseline_core.xclbin` for the installed shell. It selects clock index 2, which the lab platform reports as 100 MHz. Check `platforminfo` and set `U55C_CLOCK_ID` if using a different platform clock. Vivado packaging, timing closure, and on-card validation are pending. [AMD XO packaging](https://docs.amd.com/r/2025.1-English/ug1702-vitis-accelerated-reference/package_xo-Command) · [Lab platform clocks](../README.md#11-u55c-resources-and-hbm)

## Run the hardware smoke test

Build the host executable on an approved Linux development machine with XRT headers and libraries compatible with the runtime on `hft01`.

```sh
make -C baseline_core host XILINX_XRT=/opt/xilinx/xrt
```

Transfer `build/run_baseline` and `build/baseline_core.xclbin` to `hft01`. With authorized card access, load XRT, use `xrt-smi examine` to confirm the device address, and run the host tool with that BDF. The host tool loads the image as part of the test. [Lab execution guide](../README.md#9-use-hft01-and-xrt) · [AMD user-managed kernel API](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Working-with-User-Managed-Kernels)

```sh
source /opt/xilinx/xrt/setup.sh
xrt-smi examine
./run_baseline "$BDF" ./baseline_core.xclbin
```

The pass condition is best bid `10000`, exit status `0`, positive counters, and no reported fault. A memory-access error or a core that takes 100,000 cycles to report completion sets the fault bit.

## AXI-Lite register map

| Offset | Register | Meaning |
| --- | --- | --- |
| `0x00` | `COMMAND` | Write bit 0 to start when idle. |
| `0x04` | `STATUS` | Bit 0 busy, bit 1 done, bit 2 fault. Starting a new run clears the previous result. |
| `0x08` | `BEST_BID` | Best bid reported by the firmware. |
| `0x0c` | `HANDLER_CYCLES` | `rdcycle` delta around one parse and book update. |
| `0x10` | `RETIRED` | `rdinstret` sample taken after the handler and result reporting have begun. |
| `0x14` | `EXIT_STATUS` | Return value from the firmware. |
| `0x18` | `ELAPSED` | Kernel clocks from start to completion, including startup and result reporting. |

The demo uses the older pipeline with 16 KiB instruction RAM, 32 KiB data RAM, and a preloaded packet. Its handler counter covers a software parse and book update. For a direct comparison with full NettSend, build the [matched `legacy` and `custom` U55C images](../nettsend/fpga/u55c/README.md#compare-performance). The `legacy` image reuses this historical RTL and runs the shared Ethernet-to-ticket workload in software.
