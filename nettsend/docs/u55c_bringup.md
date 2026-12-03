# NettSend FPGA bring-up on the Alveo U55C

This handoff records the branch review, the firmware image build added to `constantine`, and the simulation evidence available as of December 2, 2026. The first hardware milestone is a single-clock `cpu_tcm` boot that processes a synthetic bid from local memory. The committed build target produces the RAM inputs for that milestone. Vivado implementation and on-card testing are pending.

## Branch review

The review checked all five branches listed by the GitHub remote. The revisions below are the tips at the start of the review.

| Branch and revision | What the review found |
| --- | --- |
| `ethan` at `ba1d0a1` | Selected as the FPGA baseline because it has `cpu_tcm`, synchronous instruction and data RAM, the split-bank ELF loader, and V1 packet-read RTL. The packet-read regression uses a synthetic message backend. |
| `daniel` at `6fe046e` | Has UVM stimulus, scoreboards, and a standalone V1 protocol checker. The smoke tests, RV32I and packet sequence tests, and the checker self-test passed. Wiring that checker to Ethan's V1 ports remains an integration task. |
| `sreeram` at `9f1b9c0` | Has the 32-frame workload, host oracle, and latency benchmark. The host checks passed. Under Verilator 5.054, `make bench` stopped on a multiple-driver warning for `frame_idx_pop`. Moving its initialization into the clocked reset block in a temporary checkout let the benchmark pass. That edit was a diagnostic experiment. |
| `main` at `34873bd` | Has the older cached-core integration and simulated latency baseline. The host fixture check and RTL smoke test passed. |
| `constantine` at `993356c` | Started with the earlier `spot/` tree and a minimal UVM harness. The host check passed. Its original `make sim` stopped because the source list omitted the `rv32im_types` package. |

Trial merges of Ethan's branch with `main`, `daniel`, and `sreeram` found conflicts in shared build, firmware, linker, or reference-model files. A trial merge with `constantine` succeeded. The original `spot/sim/uvm/` files were carried through that merge byte for byte.

## What landed on `constantine`

The FPGA image patch was first built and tested in a temporary checkout at Ethan's tip. It depends on the ELF loader and local-memory RTL from that branch. To bring it onto `constantine`, the assistant staged a merge with `git merge --no-commit --no-ff origin/ethan`, then applied the image patch to the working tree. This left the merge staged and the two image-build changes unstaged for separate commits.

The local history now records both changes as separate commits, and the tracked `origin/constantine` ref points to the image-build commit.

| Commit | Contents |
| --- | --- |
| [`4363198`](https://github.com/IE421-497/NettSend/commit/43631982c1249b5ff0e305a0b6a7d1dc31859917) | Merge of the `constantine` and `ethan` histories, bringing in the TCM baseline and preserving the authorship of the imported work. |
| [`84bebe8`](https://github.com/IE421-497/NettSend/commit/84bebe87af3486213998d1eaca1c265f0e02f67d) | FPGA image-build patch, touching only [`Makefile`](../Makefile) and [`.gitignore`](../.gitignore). |

The committed patch adds the phony `fpga-images` target to [`Makefile`](../Makefile). It builds the ordinary-load `sw/tick.elf` using the existing RISC-V rules, creates `build/fpga/`, and runs [`tools/elf2hex.py`](../tools/elf2hex.py) to split the ELF into two RAM images. It overlays the checked-in 52-byte `tests/fixtures/add_order.bin` into DTCM at `0xAAAB7000`. The patch also teaches `make clean` to remove the two generated images and adds `/build/fpga/` to the project's ignore rules.

From the repository root, use RISC-V-capable Clang, LLD, and Python to build the images and run the build checks.

```sh
make -C nettsend fpga-images test-build
```

| Generated file | Contents | CPU byte address | RAM words |
| --- | --- | --- | ---: |
| `nettsend/build/fpga/itcm.hex` | Executable code and reset entry | `0xAAAAA000` | 4,096 |
| `nettsend/build/fpga/dtcm.hex` | Program data, zero-initialized storage, and the bid fixture | `0xAAAB0000` | 8,192 |

Both files use little-endian 32-bit words and start with the bank-local word index `@00000000`. When connecting the images to [`cpu_tcm`](../rtl/cpu_tcm.sv), set `ITCM_INIT_FILE` and `DTCM_INIT_FILE` to the respective paths and use `PACKET_V1=0` for this smoke test.

## What was verified

- **FPGA image target on the merged `constantine` checkout.** `make -C nettsend fpga-images test-build` succeeded, including all five build unit tests. Both generated images were byte-for-byte identical to the images used in the parameter-based boot simulation. Git recognized both files as ignored. The cleanup rule was exercised in the temporary checkout.
- **Full Ethan regression in a temporary checkout.** With Verilator 5.054, Clang 23.1.6, and LLD 23.1.7, the build and tests reported 232 core-contract comparisons, 160 pipeline comparisons, 80 cache-integration comparisons, 192 V1 packet-read comparisons, and eight ordinary-load firmware cases. The packet backend checked 164 accepted requests. See the [TCM verification record](chunk2_verification.md) and [V1 packet verification record](chunk3_verification.md).
- **ELF testbench completion.** Under the tested Verilator build, the original [`tb_elf.sv`](../sim/tb_elf.sv) could print its success marker and then a timeout after `$finish` while returning status zero. A temporary testbench edit explicitly exited the loop after success and kept the timeout on the failure path. All eight fixture runs then completed with clean logs. The intentionally unreachable exit marker still triggered the timeout. The testbench edit remains a separate candidate change.
- **Boot through the RAM initialization parameters.** A temporary simulation harness loaded the images through `ITCM_INIT_FILE` and `DTCM_INIT_FILE`. The simulated core reached `_exit` at `0xAAAAA030` with `a0=0`, after 7,915 cycles and 2,234 retired instructions. Its retirement trace and final DTCM matched the original fixture run. The fixture expects a bid price of 10,000, quantity 100, best bid 10,000, and an empty ask side represented by zero. Use the ELF symbol table to find `_exit` again if the firmware changes.

## U55C hardware handoff

The U55C is an UltraScale+ accelerator card with an XCU55C FPGA. For a standalone Vivado build, start from AMD's U55C board files or XDC and use a `.bit` image through the USB maintenance port if the lab provides JTAG access. If the lab uses an existing Vitis/XRT platform, confirm its platform version and package a compatible `.xclbin`. [AMD U55C Vivado flow](https://docs.amd.com/r/en-US/ug1469-alveo-u55c/Creating-a-Vivado-RTL-Project) · [JTAG configuration](https://docs.amd.com/r/en-US/ug1469-alveo-u55c/UltraScale-Device-Configuration) · [Vitis platform flow](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Working-with-Alveo-Accelerator-Cards)

1. **Build the CPU smoke design.** Add a U55C wrapper, clock and reset constraints, and a batch Vivado build. Register the two generated RAM images with Vivado and pass their paths to `cpu_tcm`. Capture the retired PC, result, and fault status with board-visible debug signals. Verify block RAM inference and post-route timing.
2. **Capture the first on-card boot.** Run the checked-in bid fixture and confirm retirement at `_exit`, status zero, bid price 10,000, and no core fault. Record the tested commit, tool version, clock, utilization, timing slack, and capture.
3. **Bring up one physical Ethernet port.** Confirm the lab's cable or optics, FEC, link partner, and tool compatibility. AMD documents two QSFP28 ports capable of up to 100G, and AMD OpenNIC provides an `au55c` reference with CMAC support. Validate link and loopback before connecting NettSend's packet path. [U55C network interfaces](https://docs.amd.com/r/en-US/ds978-u55c/Network-Interfaces) · [AMD OpenNIC shell](https://github.com/Xilinx/open-nic-shell)
4. **Integrate replay and transmit as the RTL becomes available.** The CPU fixture boot, Ethernet loopback, and full receive-to-ticket replay have separate acceptance criteria. The full path depends on serialized `PKT.POP`, packet storage and descriptors, receive validation and parsing, `NET.SEND`, and ticket serialization. [RTL implementation plan](ethanrtl.md)
