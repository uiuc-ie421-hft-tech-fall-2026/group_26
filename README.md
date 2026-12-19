# NettSend

**A programmable FPGA path from market data to a verified trading decision.**

NettSend explores a practical question: how much work can we remove between receiving a market update and sending a response, while keeping the decision logic programmable?

The project combines a custom RISC-V processor with hardware that validates incoming packets, manages message ownership, and constructs outgoing order tickets. A small C program makes the decision. Custom packet instructions let that program read network fields directly, and a guarded send operation hands the response back to hardware.

NettSend is an IE421/497 Group 26 research prototype for the AMD Alveo U55C. In the matched on-card replay, it reduced first-ticket latency from **5,027 to 395 cycles (12.73×)**. A separate live Ethernet run processed two Nasdaq ITCH orders selected from a Databento capture and returned both tickets over the physical link.

[Results](#results-and-evidence) · [Verification](#verification) · [Quick start](#quick-start-without-an-fpga) · [PCIe demo](#run-the-u55c-pcie-demo) · [Databento demo](#replay-selected-databento-orders) · [Troubleshooting](#current-limitations-and-troubleshooting)

**Team.** Sreeram led architecture, Ethan led RTL, Daniel led UVM verification, and Constantine led FPGA bring-up.

## What the system does

The main demonstration receives a synthetic Ethernet frame containing two ITCH Add Order messages. It validates the feed, runs a simple decision rule, and emits two independently checked Ethernet/IPv4/UDP ticket frames.

```mermaid
flowchart LR
    A[Market-data Ethernet frame] --> B[Hardware validation and symbol filtering]
    B --> C[Packet storage and message queue]
    C --> D[RISC-V processor running C strategy]
    D --> E[Guarded NET.SEND queue]
    E --> F[Hardware packet formatting and checksums]
    F --> G[Outgoing order ticket]
```

The current strategy considers sell-side Add Orders with at least 100 shares and a positive price no greater than 105,000 in the feed's integer price units. It proposes a buy ticket for up to 150 shares. This deliberately small rule makes the execution path easy to compare and verify; it is not a claim of a profitable trading strategy.

The output is the project's **56-byte NTSD ticket**, carried in a 98-byte Ethernet frame before the MAC adds framing and FCS. It is a demonstration protocol, not an exchange-native order-entry message.

### Where hardware helps

| Component | Responsibility |
| --- | --- |
| Receive path | Check Ethernet, IPv4, UDP, MoldUDP64 session/sequence, and supported ITCH messages; filter configured symbols. |
| Packet ownership | Keep a message's bytes stable while software uses them; prevent released or reused storage from being read as a new message. |
| RISC-V core | Execute the C decision logic using ordinary loads or custom `PKT.*` reads. |
| Send admission | Check feed state, message identity, price/quantity limits, duplicate triggers, and queue capacity. |
| Transmit path | Format the ticket, calculate IPv4/UDP checksums, and hold output stable when the receiver pauses. |

`PKT.LBU`, `PKT.LHU`, and `PKT.LW` read fields relative to the current accepted message and handle network byte order. `PKT.VALID` and `PKT.LEN` describe that message; `PKT.POP` releases it. `NET.SEND` reports whether a ticket was accepted into the transmit queue. Acceptance is distinct from transmission: a later feed fault can invalidate a queued ticket before it launches.

The integrated version-1 system uses 16 KiB of instruction memory, 32 KiB of data memory, four 2 KiB frame slots, a 16-entry descriptor queue, and an eight-entry transmit-command queue. These are implementation defaults, not measured throughput guarantees. The older cached CPU is retained for regression and historical benchmarks. See the [version-1 interface contract](nettsend/docs/rtl_interface_v1.md) for exact instruction, memory, and fault behavior.

## Results and evidence

The instruction study holds the hardware path fixed and changes the packet reads. The PCIe benchmark compares the complete software and hardware packet paths. The CMAC run demonstrates live Ethernet with captured market data.

### Same system, different packet-read instructions

The [December 3 replay study](nettsend/docs/chunk11_verification.md) compared ordinary loads with custom packet reads using the same C strategy, input bytes, memory timing, and simulated network model. At the matched steady arrival period of 1,200 cycles per frame:

| Metric | Ordinary loads | Custom packet reads | Change |
| --- | ---: | ---: | ---: |
| Median handler latency | 224 cycles | 170 cycles | 24.1% lower |
| Median handler instructions | 68 | 55 | 19.1% fewer |
| Median receive-to-egress latency | 474 cycles | 413 cycles | 12.9% lower |
| 99th-percentile receive-to-egress latency | 1,090 cycles | 901 cycles | 17.3% lower |
| Fastest lossless tested steady arrival period | 500 cycles/frame | 400 cycles/frame | 25% higher offered frame rate |

The matched latency sample contained 1,056 handled messages and 768 launched tickets per mode across three seeds. The full sweep covered 162 trials and 31,104 offered data frames. The lossless operating points apply to the tested 192-frame workloads and pacing model; they do not establish unlimited sustained throughput.

### Full software path versus NettSend hardware path

The recorded `hft01` run used the same 100 MHz clock, input bytes and strategy for both images. The historical RV32I path reads a memory-mapped frame, parses the feed in software and constructs the reply in software. NettSend parses and serializes in hardware and uses custom packet reads in its C strategy.

| Mode | First ticket | At 100 MHz | Second ticket |
| --- | ---: | ---: | --- |
| Historical RV32I | 5,027 cycles | 50.27 µs | Passed under TX backpressure |
| NettSend | 395 cycles | 3.95 µs | Passed under TX backpressure |

The first ticket was **12.727× faster** in this run. The fixture and frame oracle verify both complete ticket frames before reporting the ratio. The hardware timestamps run from the first accepted RX beat to the first accepted TX beat inside the FPGA application. Host PCIe submission and readback are outside that interval. The [PCIe demo guide](nettsend/fpga/u55c/README.demo.md) identifies the exact image pair and records the earlier **5,018 versus 398 cycles** simulation separately. The repository-isolation check reproduced the legacy simulation with LLVM 15 compatibility flags at 5,270 cycles and did not reproduce a paired custom result.

Both tested images met the 10 ns application clock constraint. The routed application-clock setup slack was **+3.328 ns** for legacy and **+1.187 ns** for fixed custom. The per-kernel synthesis reports show the resource cost of moving packet handling into hardware. Legacy used 3,167 LUTs, 3,205 registers and 14 BRAM tiles. Fixed custom used 10,121 LUTs, 11,436 registers and 22 BRAM tiles.

### Physical Ethernet with Databento market data

On `hft05`, the U55C CMAC aligned with the Mellanox NIC using RS-FEC. The Linux peer replayed an order frame and a session-end frame. It captured two UDP ticket replies. The selected input orders were **VOXX, 100 shares at $7.54** and **AMDL, 100 shares at $6.80**. Each returned `ALPHA` buy ticket preserved the corresponding price and 100-share quantity.

The host recorded four frames forwarded to RX, two TX frames accepted by CMAC, and a clean firmware exit. The RX count includes background traffic that reached the parser. First-ticket latency was **396 cycles (3.96 µs at 100 MHz)** from application RX start to the first TX beat accepted by the CMAC-side interface. The repeatable [replay preparation procedure](#replay-selected-databento-orders) selects two eligible ITCH messages, maps their stock locates to the lab's `ALPHA` slot, and rebuilds the network and MoldUDP64 headers for the configured feed. This paced test exercised the physical 100 GbE link. Sustained throughput, raw capture compatibility and external wire-to-wire latency remain future measurements.

## Verification

The [UVM environments](nettsend/uvm/README.md) exercise CPU retirement and memory behavior, packet ownership, RX feed handling, TX admission and serialization, and the complete firmware-driven RX-to-TX system. Seeded stimulus covers stalls and error cases. Monitors and scoreboards check architectural effects against a RISC-V instruction-set model, descriptor ordering, ticket contents and checksums, and transmit stability under backpressure. Coverage records what the tests exercised. The historical verification records and the hardware tests below cover specific revisions and workloads.

| Evidence | Status |
| --- | --- |
| Packet ownership, feed validation, transmit formatting, and full replay | Detailed historical simulation records in [verification notes](nettsend/docs/). |
| Independent ticket validation | Python oracle checks complete frame bytes, checksums, identifiers, and timestamps. |
| Self-contained source layout | Cache simulations, integration tests, receive-system lint, and legacy U55C simulation passed in an isolated copy without the old `archive/` directory. |
| PCIe FPGA images | The repository contains the tested legacy image and an earlier custom image with implementation reports. The successful run used a separately rebuilt custom image with the packet-offset fix. |
| Current full regression | Not fully passing; known source and toolchain issues are listed [below](#current-limitations-and-troubleshooting). |
| Hardware demos | Both PCIe images returned two verified tickets on `hft01`. The physical CMAC test returned two UDP tickets on `hft05`. |

## Repository layout

```text
NettSend/
├── nettsend/
│   ├── Makefile                 Simulation, firmware, verification, FPGA targets
│   ├── contracts/               Shared hardware/software interface definition
│   ├── rtl/                     RISC-V core, memory, receive and transmit logic
│   │   └── cache_legacy/        Bundled historical cache RTL
│   ├── sw/                      C workloads, packet helpers, startup and linker files
│   ├── sim/                     Directed testbenches and simulation memory models
│   ├── uvm/                     UVM agents, scoreboards, coverage and system tests
│   ├── tests/                   Python tests, assembly programs and input fixtures
│   ├── tools/                   Assembler, ELF loader, reference models and runners
│   ├── fpga/u55c/               PCIe replay kernel, XRT host and matched baseline
│   │   └── legacy/rtl/          Historical CPU used by U55C_MODE=legacy
│   ├── fpga/nettsend-cmac/      Physical Ethernet wrapper and wire replay tools
│   └── docs/                    Architecture, contracts and verification records
└── baseline_core/               Separate historical CPU bring-up demonstration
```

`nettsend/` contains its required project sources. It does not need the removed root `archive/` or root `build/`. `baseline_core/` reuses files from `nettsend/`; keep those two folders as siblings if running the standalone baseline.

Generated files belong to each component: simulations use `nettsend/sim/obj_*`, PCIe builds use `nettsend/fpga/u55c/build/<mode>`, and the physical Ethernet build uses `nettsend/fpga/nettsend-cmac/build/`. The `.tools/` directory holds locally installed verification tools.

## Quick start without an FPGA

All commands below run from the **repository root** unless stated otherwise. Start with these checks before attempting firmware compilation or FPGA implementation.

### 1. Get the source and tools

```bash
git clone https://github.com/IE421-497/NettSend.git
cd NettSend
git rev-parse HEAD
```

Record the commit when collecting results. Older lab notes may refer to the pre-merge `u55c-impl` branch.

| Work | Tools required |
| --- | --- |
| Python checks and fixture generation | Python 3.9 or newer, GNU Make |
| RTL simulation | Above, plus a C++ compiler and Verilator; the setup script pins Verilator 5.054 |
| Firmware builds | RISC-V-capable Clang, LLD, `llvm-nm`, and `llvm-objcopy`; the default architecture flag is `rv32i_zicsr` |
| UVM | Compatible UVM library; installed by the setup script |
| FPGA image build | Lab Vivado/Vitis 2025.1, U55C development platform, and applicable licenses |
| Run on the card | Compatible Linux XRT runtime; XRT headers/libraries and a C++17 compiler to build the host runner |

The supplied Verilator installer needs `git`, `autoconf`, `make`, `g++`, `flex`, `bison`, `perl`, `curl`, and network access:

```bash
bash nettsend/tools/setup_verilator.sh
```

It installs into `nettsend/.tools/`, which the Makefile selects automatically. To use an existing simulator instead, pass `VERILATOR=/absolute/path/to/verilator` to `make`.

### 2. Check contracts, fixtures, and source paths

```bash
make -C nettsend contract-check check-cache
python3 nettsend/tests/fixtures/build_frame.py --check
PYTHONPATH=nettsend/tests python3 -m unittest test_build.BuildTests -v
make -C nettsend lint-rx-system
```

These checks verify generated interface files, fixture consistency, bundled cache sources, build failure handling, and the integrated receive-system RTL. The six `BuildTests` are a targeted subset; the broader `test-build` target also runs older ELF-helper tests with known failures.

### 3. Run the cache and CPU integration simulations

```bash
make -C nettsend test-icache test-dcache test-integration
```

Expect passing instruction-cache and data-cache checks, instruction-set reference comparisons, and a final `PASS test-integration`. This path uses the project's Python assembler and does not require a RISC-V C compiler. These tests passed after the source cleanup with the old archive absent.

## Run the replay in simulation

The replay boots firmware, injects Ethernet frames, and validates the outgoing tickets. First make the LLVM tools available on `PATH`, or supply installation prefixes:

```bash
# Replace these with the installations on your machine.
export LLVM_PREFIX=/absolute/path/to/llvm
export LLD_PREFIX=/absolute/path/to/lld
```

The prefixes must contain `bin/clang` and `bin/ld.lld`, respectively. On hosts where they are already on `PATH`, leave these variables unset. `HOST_CC` separately selects the native C compiler.

### Choose the comparison

| Mode | What it runs | Question it answers |
| --- | --- | --- |
| `legacy` | Historical RV32I CPU; software parses the lab feed, makes the decision, and formats tickets. | How does the full software path compare with NettSend? |
| `load` | NettSend hardware RX/TX and C strategy, with ordinary packet loads. | What is the baseline for the custom read instructions? |
| `custom` | Same NettSend path, with `PKT.*` reads. | What improves when packet fields are read directly? |

The following is the intended paired workflow. The current checkout's firmware/toolchain blockers are documented in [troubleshooting](#current-limitations-and-troubleshooting); a successful legacy run alone is not a paired result.

```bash
make -C nettsend u55c-test U55C_MODE=legacy
make -C nettsend u55c-test U55C_MODE=custom

python3 nettsend/fpga/u55c/smoke.py nettsend/fpga/u55c/build/legacy \
  --baseline legacy --compare-custom nettsend/fpga/u55c/build/custom
```

Successful runs print two `PASS ticket` lines per mode and `First-ticket speedup at the same clock`. The checker compares input fixtures and validates the returned frames before calculating the ratio. The first ticket supplies the latency sample; the second checks correctness under transmit backpressure.

To isolate the packet-read instructions, also run `u55c-test U55C_MODE=load`, then compare its directory with `custom` using `--baseline load`.

### Broader verification and measurements

| Command, from the repository root | Purpose |
| --- | --- |
| `make -C nettsend test-pipeline` | CPU programs with randomized memory delays and reference-model checks. |
| `make -C nettsend test-ownership test-rx` | Packet storage, release, protocol validation, filtering, and recovery. |
| `make -C nettsend test-tx test-tx-serializer` | Send admission and complete Ethernet/IPv4/UDP output checks. |
| `make -C nettsend test-e2e` | Integrated firmware replay and open-loop smoke trials. |
| `make -C nettsend bench-replay` | Replay rate sweep and latency distributions. |
| `make -C nettsend test-uvm-smoke test-uvm-suite` | UVM CPU tests, coverage collection, and offline reference comparisons. |
| `make -C nettsend test-uvm-ownership test-uvm-rx test-uvm-tx test-uvm-e2e` | UVM subsystem and integrated-system tests. |
| `make -C nettsend test` | Aggregate non-UVM regression; currently blocked by the issues below. |

`bench-replay` writes its report and CSV evidence under `nettsend/sim/obj_replay/sweep/`. It is distinct from `make bench`, the older cached full-frame benchmark. See the [replay measurement definitions](nettsend/docs/chunk11_verification.md) before comparing their numbers. UVM coverage files are evidence to inspect, not a claim of complete coverage; Verilator's two-state simulation also does not establish X/Z behavior.

## Run the U55C PCIe demo

This demo replays raw Ethernet frames **through PCIe-controlled registers**. It can run without a QSFP cable. Both images use the same replay wrapper and return their captured tickets to the host.

### Prepare the image pair

The checked-in [PCIe bundle](nettsend/fpga/nettsend-pcie-demo.tar.gz) contains the tested legacy image and an older custom image that timed out on `hft01`. For the recorded result, use the legacy image below and obtain the lab's separately rebuilt `nettsend-fixed-custom-hft01.tar.gz` from the team, or rebuild `custom` from source containing the [packet-read offset fix](https://github.com/IE421-497/NettSend/commit/937ee8c). The [demo guide](nettsend/fpga/u55c/README.demo.md) documents the tested image hashes, timing and platform checks.

```bash
printf '%s  %s\n' \
  e637e9cf01acf08c168426f51783937285731c2aef1b10f0361be826aade8d0d \
  nettsend/fpga/nettsend-pcie-demo.tar.gz | sha256sum -c - &&

bundle=$(mktemp -d "$HOME/nettsend-pcie-demo.XXXXXX") &&
tar -xzf nettsend/fpga/nettsend-pcie-demo.tar.gz -C "$bundle" \
  legacy/link.ByzR44/nettsend_u55c.xclbin &&
export LEGACY_XCLBIN="$bundle/legacy/link.ByzR44/nettsend_u55c.xclbin"

# Set this to the verified fixed custom image extracted from the lab archive,
# or to the custom image from a new build containing the fix.
export CUSTOM_XCLBIN=/absolute/path/to/fixed/custom/nettsend_u55c.xclbin
```

Alternatively, set these two variables to a newly built, matched pair from the same source revision. Keep the mode directories: both images have the same filename and kernel name.

### Build the host and identify the card

On the Linux card host, or a compatible Linux machine used to build its runner:

```bash
source /opt/xilinx/xrt/setup.sh
make -C nettsend u55c-host U55C_MODE=custom XILINX_XRT=/opt/xilinx/xrt
xrt-smi examine
```

Use `xbutil examine` if that is the installed XRT CLI. Confirm the assigned card's user BDF, installed shell compatibility, and the image's `nettsend_u55c_kernel`. The bundle targets `xilinx_u55c_gen3x16_xdma_3_202210_1`. Review routed timing for both images at the same application clock. An image build is not by itself an on-card test.

### Execute and check both modes

The runner below loads each image onto the selected card in sequence. Run it when that card is available to your team. Keep the image variables from the preceding step in the same shell.

```bash
(
  set -eo pipefail
  read -r -p 'U55C user BDF reported by XRT: ' BDF
  test -n "$BDF"
  test -f "$LEGACY_XCLBIN"
  test -f "$CUSTOM_XCLBIN"

  trial=$(mktemp -d "$HOME/nettsend-trial.XXXXXX")
  runner=nettsend/fpga/u55c/build/custom/run_nettsend
  git rev-parse HEAD > "$trial/source-commit.txt"
  sha256sum "$LEGACY_XCLBIN" "$CUSTOM_XCLBIN" > "$trial/images.sha256"
  printf '%s\n' "$BDF" > "$trial/device.txt"

  for mode in legacy custom; do
    python3 nettsend/fpga/u55c/smoke.py "$trial/$mode"
    if [ "$mode" = legacy ]; then
      image="$LEGACY_XCLBIN"
    else
      image="$CUSTOM_XCLBIN"
    fi
    "$runner" "$BDF" "$image" "$trial/$mode" 2>&1 | tee "$trial/$mode/host.log"
  done

  python3 nettsend/fpga/u55c/smoke.py "$trial/legacy" \
    --baseline legacy --compare-custom "$trial/custom" | tee "$trial/comparison.txt"
  printf 'Saved results: %s\n' "$trial"
)
```

Keep `host.log`, `tickets.txt`, `comparison.txt`, image hashes, source commit, and device identity together. Report **legacy cycles ÷ custom cycles** only after both outputs pass. A single replay supplies a first-ticket sample; report repeated trials and their distribution before making claims about variability or tail latency.

## Build for the U55C

Build firmware first, package it with RTL into `.xo` kernel files, then link each kernel against the U55C platform to produce an `.xclbin`.

Bring-up exposed three distinct failures. A controlled synthesis check identified a working clock-adapter IP variant for the lab platform. A CMAC receive-control feedback loop blocked implementation until it was removed. The first custom PCIe image built successfully and then timed out on the board. A synthesized-netlist replay reproduced the failure and isolated it to the packet-read offset path. The forwarded-operand declaration fix was verified in netlist simulation and in the rebuilt on-card replay.

```bash
make -C nettsend u55c-images U55C_MODE=legacy
make -C nettsend u55c-images U55C_MODE=custom
```

Each mode generates `nettsend_itcm.mem` and `nettsend_dtcm.mem` under `nettsend/fpga/u55c/build/<mode>/`. If firmware compilation and FPGA implementation happen on different machines, copy both memory files into the corresponding mode directory on the build host.

For the project's EWS setup:

```bash
module load xilinx/2025.1
source /software/xilinx-2025.1/2025.1/Vitis/settings64.sh
export XILINX_VIVADO=/software/xilinx-2025.1/2025.1/Vivado
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
platform_id=xilinx_u55c_gen3x16_xdma_3_202210_1
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/$platform_id/$platform_id.xpfm"
test -r "$U55C_PLATFORM"

(
  set -e
  for mode in legacy custom; do
    make -C nettsend u55c-xo U55C_MODE="$mode"
    make -C nettsend u55c-xclbin U55C_MODE="$mode"
  done
)
```

The platform installation must include its supporting files, not just the `.xpfm`. If your lab setup needs the alternate clock-adapter IP used in the recorded builds, set `U55C_IP_REPO` to that existing `iprepo` directory before linking. It is an external lab dependency and is not bundled with the project.

Each link prints a new `link.*` output directory. Preserve the successful directory, tool versions, firmware images, source commit, timing reports, and logs. The replay configuration selects clock ID 2, documented for this platform as 100 MHz; confirm the actual implementation clock when reporting time in nanoseconds.

### Physical Ethernet demonstration

The separate [CMAC workflow](nettsend/fpga/nettsend-cmac/README.md) connects NettSend to the U55C's physical Ethernet port through AMD VNx. It requires the vendor Ethernet project, CMAC license, matching QSFP/NIC setup, source and peer MAC addresses, and compatible FEC settings.

Its targets are `cmac-images`, `cmac-test`, `cmac-xo`, `cmac-xclbin`, and `cmac-host`, all invoked with `make -C nettsend`. The FPGA host runner is `run_cmac`. The peer can use `wire_replay.py` for the synthetic fixture or `tcpreplay` and `tcpdump` for the Databento-derived fixture.

A 100 GbE physical link does not mean this application sustains 100 Gb/s. Its 512-bit application stream at 100 MHz has a raw ceiling of 51.2 Gb/s before stalls and processing limits. The wire demo is a paced functional test; sustained rate, loss, and external wire-to-wire latency need separate measurements.

### Replay selected Databento orders

[prepare-databento-cmac.py](nettsend/fpga/nettsend-cmac/prepare-databento-cmac.py) reads a classic Ethernet PCAP or a `.pcap.zst` with `zstd` installed. It accepts frames with an optional single 802.1Q tag, selects the first two compatible sell Add Orders from IPv4 UDP/MoldUDP64, and copies their prices and quantities into a new two-frame lab PCAP. It uses the lab's multicast feed address, UDP ports, session and starting sequence, then appends the end-of-session frame. The original capture stays on the lab host.

Run on `hft05` from the repo root with the assigned CMAC link. The [wire guide](nettsend/fpga/nettsend-cmac/README.md#4-replay-selected-databento-orders) shows how to arm the fixed image and capture the replies.

```bash
PEER_IF=ens1np0  # Confirm the Mellanox interface cabled to the U55C.
capture=/mnt/md/xnas_pcaps/20250203/ny4-xnas-tvitch-a-20250203T143000.pcap.zst
python3 nettsend/fpga/nettsend-cmac/prepare-databento-cmac.py \
  "$capture" "$HOME/cmac-databento.pcap" \
  --peer-mac "$(cat "/sys/class/net/$PEER_IF/address")"
```

The helper prints the original symbols, prices and quantities alongside the expected ticket quantities. The FPGA processes the selected orders under the lab's `ALPHA` symbol configuration. Unmodified exchange captures can have VLAN headers, feed identifiers, symbol locates and timing outside the current firmware contract.

### Standalone baseline

`baseline_core/` is the older bring-up demo with a preloaded fixture:

```bash
make -C baseline_core test
```

It needs LLVM and Verilator; set `RISCV_CC`, `RISCV_LD`, and `VERILATOR` when they are outside `PATH`. Its outputs go under `baseline_core/build/`. This demonstration uses a different workload and timing boundary from the matched U55C replay. Use `U55C_MODE=legacy` for the system speedup comparison. See the [baseline guide](baseline_core/README.md).

## Current limitations and troubleshooting

The source-cleanup checks on December 18, 2026 established that the retained projects no longer need the deleted archive. They did not establish that every target in the merged checkout passes.

| Symptom or limitation | Explanation / next action |
| --- | --- |
| `make test-build` reports missing `elf2hex` functions | Two older tests call `write_hex_from_mem`, `check_regions`, or `build_rx_blob`, which the current loader does not provide. Reconcile the old tests and loader contract. The six build-path tests in the quick start pass independently. |
| Host build reports undeclared `frame_bytes` | `sw/tick.c` expects embedded fixture bytes, while the generated `sw/frame_data.h` contains constants only. The older benchmark also expects embedded frame tables. Restore agreement between the host workloads and fixture generator; `make all`, `make check`, and the old benchmark are not reliable entry points yet. |
| LLVM 15 rejects `rv32i_zicsr` or treats `-nostartfiles` as an unused argument | Use a compatible RISC-V toolchain. The local legacy validation required `-march=rv32i` and omission of `-nostartfiles` for that older compiler; those were test overrides, not changes to the default build. |
| Custom/load firmware fails to link with `undefined symbol: __mulsi3` | Observed with the available LLVM 15 configuration. Resolve the compiler/runtime support for RV32I multiplication before claiming a successful rebuild of these modes. |
| Missing Verilator or `uvm_pkg.sv` | Run the setup script, or provide `VERILATOR` and `UVM_HOME` pointing to compatible installations. |
| CI runs `make` in the repository root | The existing GitHub workflow still targets the retired root C build. It needs migration to the current `make -C nettsend ...` targets. |
| XRT reports a shell mismatch or the host times out | Preserve the exact error and host log; check the card BDF, image/platform pairing, firmware, and selected kernel. Follow the lab's procedure for device-level faults. |

The feed implementation supports a defined subset: untagged Ethernet, IPv4 without options or fragmentation, UDP, MoldUDP64 sequencing, and selected ITCH Add Orders. It is not a complete exchange feed handler or order-management system. The software legacy replay covers the valid lab workload and does not duplicate all of NettSend's fault and recovery behavior.

## Extending the project

Next steps are to make the full regression reproducible, pin a working firmware toolchain, and collect repeated on-card measurements with exact image provenance. Native exchange replay would add VLAN handling and configurable feed and symbol mapping, followed by sustained-rate, loss and latency-distribution measurements.

Change the decision rule in [sw/rx_replay.c](nettsend/sw/rx_replay.c), and update the matching fixture/oracle expectations. Change shared interface definitions in [contracts/nettsend_v1.json](nettsend/contracts/nettsend_v1.json), then regenerate and check them:

```bash
make -C nettsend contract
make -C nettsend contract-check
```

Generated C and SystemVerilog definitions must stay synchronized. Preserve the distinction between the version-1 message-relative interface and the older frame-relative cached benchmark when adding instructions or tests.

## Further reading

| Document | Use it for |
| --- | --- |
| [Architecture master](nettsend/docs/Architecture_Master.pdf) | Design intent and system constraints. |
| [Version-1 RTL interface](nettsend/docs/rtl_interface_v1.md) | ISA, ownership, queue, wire-format, and control contracts. |
| [CPU contract](nettsend/docs/core_contract.md) | Processor execution, retirement, and fault behavior. |
| [Replay measurements](nettsend/docs/chunk11_verification.md) | Workloads, timing boundaries, sample counts, and historical results. |
| [Transmit verification](nettsend/docs/chunk10_verification.md) | Packet bytes, checksums, and backpressure checks. |
| [UVM environment](nettsend/uvm/README.md) | Agents, scoreboards, coverage, and test commands. |
| [U55C kernel guide](nettsend/fpga/u55c/README.md) | Build modes and AXI-Lite register map. |
| [PCIe demo procedure](nettsend/fpga/u55c/README.demo.md) | Detailed image checks and paired hardware replay. |
| [Physical Ethernet guide](nettsend/fpga/nettsend-cmac/README.md) | CMAC integration, cabling, and peer replay. |
| [Changelog](nettsend/docs/CHANGELOG.md) | Implementation history. |

Historical verification notes describe the revisions named in those notes. Use the current Makefiles and interface contract for the active source layout, and preserve new run evidence when updating a performance claim.
