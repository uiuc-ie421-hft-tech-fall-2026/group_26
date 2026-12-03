# IE 497 — Alveo U55C Development & Deployment Guide

**UIUC EWS + Vivado/Vitis 2025.1 + hft01 + XRT 2025.1**  
Setup status: December 2, 2026 (local time)

This is a practical reference for developing SystemVerilog designs for the Alveo U55C, compiling them on EWS, and running them on the IE 497 hardware server. Commands are labeled by the machine on which they should be executed. The setup steps are based on the actual terminal output; the build and deployment steps are the next proposed workflow, not completed tests.

> **Important:** The instructor explicitly said not to build on `hft01`. Use EWS (or another instructor-approved development machine) for FPGA synthesis, implementation, and `.xclbin` generation. Use `hft01` only for authorized execution and testing. Type `exit` when finished with the HFT session.

## Contents

1. [Quick start — returning to work](#1-quick-start--returning-to-work)
2. [What is already accomplished](#2-what-is-already-accomplished)
3. [How the two machines work together](#3-how-the-two-machines-work-together)
4. [EWS setup and platform installation](#4-ews-setup-and-platform-installation)
5. [Develop and simulate SystemVerilog in Vivado](#5-develop-and-simulate-systemverilog-in-vivado)
6. [Package an RTL kernel into an XO](#6-package-an-rtl-kernel-into-an-xo)
7. [Build an XCLBIN on EWS](#7-build-an-xclbin-on-ews)
8. [Transfer the build to hft01](#8-transfer-the-build-to-hft01)
9. [Use hft01 and XRT](#9-use-hft01-and-xrt)
10. [Run a design from host software](#10-run-a-design-from-host-software)
11. [U55C resources and HBM](#11-u55c-resources-and-hbm)
12. [Troubleshooting](#12-troubleshooting)
13. [Next milestones](#13-next-milestones)
14. [Reference links](#14-reference-links)

---

## 1. Quick start — returning to work

### A. Open EWS for development

**Local terminal (Mac):**

```bash
ssh cvasi@linux.ews.illinois.edu
```

**EWS terminal:**

```bash
module load xilinx/2025.1
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/xilinx_u55c_gen3x16_xdma_3_202210_1/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm"
platforminfo --platform "$U55C_PLATFORM"
```

Once the optional setup script in section 4 has been created, replace the first three commands with `source ~/setup_u55c.sh`.

To open Vivado from a graphical EWS session:

```bash
vivado &
```

For an existing project containing `kernel.xo`, build from an approved EWS development session (not on hft01):

```bash
v++ -l --platform "$U55C_PLATFORM" --target hw kernel.xo -o kernel.xclbin
```

This build command is a template; no successful XO or XCLBIN build has been demonstrated yet.

### B. Open hft01 for hardware testing

Connect through the same IE 497 remote access portal/session used previously. The exact external hostname or SSH gateway has not been established; do not assume that `ssh hft01` works from outside the lab network.

**hft01 terminal:**

```bash
hostname
source /opt/xilinx/xrt/setup.sh
xrt-smi examine
```

The observed user device is `0000:83:00.1`. Verify it each session before selecting it:

```bash
export BDF=0000:83:00.1
xrt-smi examine -d "$BDF" -r platform
```

After transferring a valid hardware `.xclbin` and confirming permission/exclusive use:

```bash
xrt-smi program -d "$BDF" --user ./kernel.xclbin
```

This loads hardware; it does not automatically run most host-controlled designs. Use the matching host executable or runtime interface to operate the kernel. Some host programs load the XCLBIN themselves, making the separate programming command unnecessary.

When finished, stop your own application, release the card according to the lab's procedure, and log out:

```bash
exit
```

---

## 2. What is already accomplished

### Confirmed by terminal output

- [x] Connected to `hft01` and identified the FPGA through PCIe.
- [x] Loaded XRT and confirmed that the U55C is reported ready.
- [x] Located Vivado/Vitis 2024.2 and 2025.1 on `hft01` (do not use them to build there).
- [x] Connected to EWS using SSH (`linux-ssh-09` was the assigned host).
- [x] Loaded `xilinx/2025.1` and located Vivado, Vitis, and `v++` on EWS.
- [x] Determined that the U55C platform was not in the default Vitis platform search paths.
- [x] Downloaded the correct U55C development RPM from AMD.
- [x] Transferred the RPM into the EWS home directory.
- [x] Extracted it into `~/fpga_platforms` without administrator privileges.
- [x] Configured `PLATFORM_REPO_PATHS` and `U55C_PLATFORM`.
- [x] Successfully ran `platforminfo --platform "$U55C_PLATFORM"`.
- [x] Confirmed the U55C now appears in `platforminfo --list`.
- [x] Confirmed EWS has approximately 21 GB of available quota after extraction.

### Not yet completed / verified

- [ ] Save and test the optional persistent environment script.
- [ ] Open the Vivado GUI on EWS or establish a batch-mode flow.
- [ ] Confirm EWS build permissions, licensing, device support and adequate build resources.
- [ ] Create and simulate the first RTL kernel.
- [ ] Package the first `.xo` and successfully link it with Vitis 2025.1.
- [ ] Check timing and obtain a hardware `.xclbin`.
- [ ] Establish the exact file-transfer route into hft01.
- [ ] Successfully run FPGA validation (the card reports ready, but a full passing validation log has not been supplied).
- [ ] Program the card and run a host-side correctness test.

### Recorded environment

| Item | EWS | hft01 |
| --- | --- | --- |
| Purpose | FPGA development/build | FPGA execution/test |
| Observed host | `linux-ssh-09` | `hft01` |
| OS | RHEL 9.9 | Ubuntu 22.04.5 LTS |
| Vivado | 2025.1 module available | 2024.2 and 2025.1 found |
| Vitis | 2025.1 module available | 2024.2 and 2025.1 found |
| XRT | Not verified or required for basic RTL packaging | 2025.1 / 2.19.194 |
| Development platform | Extracted and recognized | Not found in searched paths; not required for execution |
| Physical U55C | Not required for build | Ready at `0000:83:00.1` when checked |
| Storage | 25 GB total quota; 4.5 GB used; 21 GB reported available | Not checked |

The U55C platform metadata reports hardware support, hardware emulation support, and partial reconfiguration. The platform was originally generated with 2022.1; Vitis 2025.1 can read its metadata. A complete hardware link still needs to be tested.

---

## 3. How the two machines work together

```text
Local computer / EWS remote desktop
            |
            v
EWS (development)
  SystemVerilog + testbench
            |
            v
  Vivado simulation and RTL IP packaging
            |
            v
  kernel.xo
            |
            v
  Vitis v++ --link + U55C development platform (.xpfm)
            |
            v
  kernel.xclbin + timing/utilization reports
            |
            | transfer using approved SFTP/SCP or portal
            v
hft01 (execution)
  XRT + matching installed shell
            |
            v
  Alveo U55C <- PCIe -> host application
            |
            v
  Correctness tests and hardware measurements
```

| Term | Meaning |
| --- | --- |
| Vivado | RTL design, simulation, synthesis, implementation and IP packaging |
| Vitis / `v++` | Links kernel objects into the platform and drives the FPGA build |
| XRT | Runtime, drivers and APIs used to manage devices and run applications |
| `.sv` / `.v` | SystemVerilog / Verilog source files |
| `.xci` | Vivado IP configuration |
| `.xpfm` | Vitis development platform descriptor |
| `.xsa` | Hardware platform archive referenced by the platform |
| `.xo` | Packaged accelerator kernel; not directly programmable onto the board |
| `.xclbin` | Device binary with programmable logic and runtime metadata |
| Shell | Preinstalled static infrastructure, including PCIe and memory connectivity |
| Kernel | Your custom logic in the programmable/reconfigurable partition |
| Host application | Software running on the server CPU that controls or supplies data to the FPGA |
| HBM | High-bandwidth memory attached to the FPGA |
| BDF | PCIe domain:bus:device.function address |

The shell is already installed. There is no need to replace its firmware, create a new PCIe shell, or generate a standalone full-board `.bit` file for the intended flow.

---

## 4. EWS setup and platform installation

### 4.1 Connect and load tools

**Local computer:**

```bash
ssh cvasi@linux.ews.illinois.edu
```

Use the UIUC VPN if the campus service requires it from your network. The SSH endpoint may assign a different EWS host next time; your network home directory should remain accessible.

**EWS:**

```bash
hostname
module avail 2>&1 | grep -Ei 'xilinx|vivado|vitis'
module load xilinx/2025.1
module list
which vivado
which vitis
which v++
which platforminfo
```

Observed locations:

```text
/software/xilinx-2025.1/2025.1/Vivado/bin/vivado
/software/xilinx-2025.1/2025.1/Vitis/bin/vitis
/software/xilinx-2025.1/2025.1/Vitis/bin/v++
```

Other advertised modules include `xilinx/2023.1` and `xilinx/2024.1`. Use 2025.1 for this workflow. Check `vivado -version` and `v++ --version` if uncertain. A version command does not verify license checkout or successful synthesis.

### 4.2 Install the development platform — already done

Only repeat this if setting up a new home directory or recovering deleted files.

**Exact package:**

```text
xilinx-u55c-gen3x16-xdma-3-202210-1-dev-1-3514517.noarch.rpm
```

Get it from [AMD U55C downloads](https://www.amd.com/en/support/downloads/alveo-downloads.html/accelerators/alveo/u55c.html) or the [previous versions page](https://www.amd.com/en/support/downloads/alveo-previous-downloads.html/accelerators/alveo/u55c.html). Look for Vitis 2025.1, RHEL/CentOS, **Development Target Platform**. The RPM was successfully extracted on RHEL 9.9 even though AMD's download category is for an older RHEL release. This procedure does not install a driver or system package.

Transfer it to your EWS home directory with the remote file manager (drag and drop) or from your **Mac terminal**:

```bash
scp ~/Downloads/xilinx-u55c-gen3x16-xdma-3-202210-1-dev-1-3514517.noarch.rpm \
    cvasi@linux.ews.illinois.edu:~/
```

On **EWS**:

```bash
ls ~/*.rpm
mkdir -p ~/fpga_platforms
cd ~/fpga_platforms
rpm2cpio ~/xilinx-u55c-gen3x16-xdma-3-202210-1-dev-1-3514517.noarch.rpm | cpio -idm
find ~/fpga_platforms -name '*.xpfm'
```

Observed extraction: `351146 blocks`.

Expected file (confirmed):

```text
/home/cvasi/fpga_platforms/opt/xilinx/platforms/xilinx_u55c_gen3x16_xdma_3_202210_1/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm
```

Keep the entire extracted platform directory, including `hw/` and `hw_emu/`, not just the `.xpfm`. No `sudo` is needed. The original RPM can be kept as a recovery copy or deleted after verifying the extracted files if space is needed.

### 4.3 Make Vitis recognize the platform

```bash
module load xilinx/2025.1
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/xilinx_u55c_gen3x16_xdma_3_202210_1/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm"
platforminfo --platform "$U55C_PLATFORM"
platforminfo --list
```

Expected identifying details:

```text
Board:                     U55C (gen3x16_xdma_3)
Version:                   202210.1
Generated Version:         2022.1
Supports Hardware Target:  1
FPGA Device:               xcu55c
Board Part:                xcu55c-fsvh2892-2L-e
```

`xilinx_u55c_gen3x16_xdma_3_202210_1` should now appear in the platform list. This was successfully verified.

### 4.4 Optional: save a reusable environment script

Create once on EWS (this script was proposed but its creation was not shown in the terminal logs):

```bash
cat > ~/setup_u55c.sh <<'SETUP'
module load xilinx/2025.1
export PLATFORM_REPO_PATHS="$HOME/fpga_platforms/opt/xilinx/platforms"
export U55C_PLATFORM="$PLATFORM_REPO_PATHS/xilinx_u55c_gen3x16_xdma_3_202210_1/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm"
SETUP
```

In each new EWS shell:

```bash
source ~/setup_u55c.sh
platforminfo --platform "$U55C_PLATFORM"
```

Use `source`, not `bash ~/setup_u55c.sh`, so the environment variables and module affect the current shell. Avoid adding this to `.bashrc` automatically if you use other Xilinx versions for coursework.

### 4.5 Check disk space and build resources

```bash
ews-quota
du -sh ~
df -h .
free -h
nproc
```

`ews-quota` works; the standard `quota -s` and `quota -v` produced no useful output in this session. `df` reports filesystem capacity, not your personal storage quota.

FPGA builds can generate several gigabytes of files and take a long time. Before running a full link, confirm which EWS VM or other development resource is appropriate for a heavy course build, including session limits, CPU/RAM and scratch storage. Do not bypass EWS policy or run an unlimited background job. Keep final artifacts and logs in persistent storage; use temporary storage only if approved and copy important results back before logout.

EWS is an instructional resource; for research work consult its research computing policy and use an approved research system if required.

---

## 5. Develop and simulate SystemVerilog in Vivado

### 5.1 Start a project

**EWS:**

```bash
source ~/setup_u55c.sh  # if created; otherwise run section 4.3
mkdir -p ~/u55c_test
cd ~/u55c_test
echo "$DISPLAY"
```

If using a graphical EWS desktop (for example, [EWS FastX](https://fastx.ews.illinois.edu)), start:

```bash
vivado &
```

For a terminal-only session, use Tcl/batch mode instead:

```bash
vivado -mode batch -source package_kernel.tcl
```

`package_kernel.tcl` is a script you must create for your design; it does not exist automatically. The Tcl console in Vivado can be used to capture the commands from a successful GUI workflow for later automation.

Suggested project structure:

```text
u55c_test/
  rtl/                 # synthesizable SystemVerilog, including AXI wrapper
  sim/                 # testbenches
  scripts/             # Vivado Tcl, build scripts
  config/              # optional Vitis connectivity settings
  host/                # C++ or Python host application
  build/               # generated XO, XCLBIN, logs, reports
  README.md
```

For a new RTL project in Vivado:

1. Create an RTL project in the project directory.
2. Add the `.sv` files under Design Sources and testbench files under Simulation Sources.
3. Select the U55C FPGA part `xcu55c-fsvh2892-2L-e` (as reported by the installed platform) if creating a part-based project. The Vitis platform itself is selected later during linking.
4. Set the synthesizable RTL wrapper as the design top. Set the testbench as the simulation top.
5. Use Run Simulation > Run Behavioral Simulation and inspect outputs/waveforms.
6. Use synthesis as a preliminary RTL/resource check if authorized on the selected EWS machine. Final timing and resource use depend on the integrated Vitis build.

### 5.2 First recommended design: a 32-bit adder

Start with a small test design rather than a large accelerator. The following is the arithmetic core only, **not a complete deployable kernel**:

```systemverilog
module adder_core (
    input  logic [31:0] a,
    input  logic [31:0] b,
    output logic [31:0] sum
);
    assign sum = a + b;
endmodule
```

Basic simulation cases:

| A | B | Expected 32-bit sum |
| --- | --- | --- |
| 17 | 25 | 42 |
| 0 | 0 | 0 |
| `0xffffffff` | 1 | 0 (wraparound) |
| `0xffffffff` | 0 | `0xffffffff` |

Once the core works, wrap it in an AXI4-Lite slave that exposes input and output registers to the CPU. Use a tested AXI implementation or Vivado-generated peripheral template; do not assume independent AXI write-address and write-data handshakes happen in the same cycle.

For a simple user-managed example, use the following **proposed custom register map**, which you must implement in RTL and describe during IP packaging:

| Byte offset | Name | Access | Purpose |
| --- | --- | --- | --- |
| `0x10` | A | RW | Input A |
| `0x14` | B | RW | Input B |
| `0x18` | SUM | RO | Current sum (modulo 2^32) |

There is no start/done register in this particular example because SUM is continuously derived from A and B. More complex designs typically need start, status and completion behavior. This custom map is not the standard XRT-managed control protocol.

---

## 6. Package an RTL kernel into an XO

### 6.1 What interfaces you need

A bare arithmetic module cannot directly become an accelerator accessible from PCIe. The shell connects to the kernel through defined interfaces. Depending on your design, use:

| Interface | Use |
| --- | --- |
| Clock (e.g. `ap_clk`) | Kernel clock supplied by platform |
| Reset (e.g. `ap_rst_n`) | Optional active-low reset associated with the kernel clock |
| AXI4-Lite slave (e.g. `s_axi_control`) | Host register access, commands and status |
| AXI4 memory-mapped master (e.g. `m_axi_gmem`) | Burst read/write of HBM buffers |
| AXI4-Stream | Streaming connection to other kernels or supported platform endpoints |

The interfaces and clock/reset associations must meet [Vitis RTL kernel requirements](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Requirements-of-an-RTL-Kernel). For the small adder, AXI4-Lite alone is the intended control/data path; an HBM master is not needed.

### 6.2 Choose the control protocol

| Protocol | Use |
| --- | --- |
| `user_managed` | Custom control/register map; host uses `xrt::ip` |
| `ap_ctrl_hs` | Standard XRT-managed start/done/idle/ready behavior; host uses `xrt::kernel` |
| `ap_ctrl_chain` | XRT-managed overlapping/pipelined execution |
| `ap_ctrl_none` | Data-driven/free-running kernels where appropriate |

For the register-only adder above, use `user_managed`. If using an existing tutorial/example, preserve the protocol and metadata it expects rather than changing it arbitrarily.

### 6.3 Vivado IP packaging procedure (2025.1)

This is the documented Vivado flow for existing RTL. The actual wrapper and packaging have not yet been created or tested in this setup.

1. Open the project containing your synthesizable top-level RTL and its dependencies.
2. Use **Tools > Create and Package New IP** and choose to package the current project. Select an output directory and finish the wizard.
3. In the IP Packager's **Compatibility** settings, enable **Package for Vitis** and choose the control protocol matching the RTL. Check the associated IPI/frequency options as described in the 2025.1 guide.
4. In **Ports and Interfaces**, verify the clock, reset, and bus interfaces. Associate each AXI interface with its actual clock and associate the reset where applicable. All top-level ports need suitable interface metadata.
5. In **Addressing and Memory**, define the AXI-Lite address block, register offsets and widths matching the RTL. For memory pointers, associate the appropriate AXI master interface in the metadata.
6. In **Review and Package**, inspect the checks and enable creation of the IP archive in the packaging settings. Package the IP; Vivado can generate an XO in this process.
7. Locate the resulting file and confirm the kernel name, interface names, register map and included RTL sources.

```bash
find ~/u55c_test -name '*.xo'
```

If only the IP is produced, refer to Vivado's `package_xo` Tcl command (run `help package_xo` inside Vivado) and AMD's packaging guide. Do not rename an IP archive to `.xo`; the XO has kernel metadata required by Vitis.

For a reproducible working reference before writing your own wrapper, AMD's [Getting Started with RTL Kernels tutorial (2025.1)](https://docs.amd.com/r/en-US/Vitis-Tutorials-Vitis-Hardware-Acceleration/Getting-Started-with-RTL-Kernels) includes an RTL vector accumulation design, packaging steps and a host application. Adapt the platform to your U55C and preserve the example's expected interface. This is a reference workflow, not a verified local build.

---

## 7. Build an XCLBIN on EWS

### 7.1 Link a packaged kernel

On the instructor-approved **EWS development machine**, navigate to the directory containing the generated XO:

```bash
source ~/setup_u55c.sh  # or section 4.3
ls -lh kernel.xo
platforminfo --platform "$U55C_PLATFORM"
```

Build for physical hardware:

```bash
v++ -l \
    --platform "$U55C_PLATFORM" \
    --target hw \
    kernel.xo \
    -o kernel.xclbin
```

Equivalent course-note command (works only if the named platform is registered):

```bash
v++ -l \
    --platform xilinx_u55c_gen3x16_xdma_3_202210_1 \
    --target hw \
    kernel.xo \
    -o kernel.xclbin
```

`-l` is the link step. It integrates the kernel with the platform, runs the required Vivado implementation flow, and creates the device binary. Use the absolute platform path if name resolution fails.

### 7.2 Hardware emulation (optional)

```bash
v++ -l --platform "$U55C_PLATFORM" --target hw_emu \
    kernel.xo -o kernel_hw_emu.xclbin
```

The platform reports hardware emulation support. Running the emulated system also requires the appropriate emulation runtime, simulator and host setup, which have not been verified on EWS. When configured, `XCL_EMULATION_MODE=hw_emu` is used for emulation execution; unset it before physical hardware runs. A hardware-emulation XCLBIN is not the physical deployment artifact.

### 7.3 Capture output and check the build

For a build with saved logs, use this **instead of** the regular link command:

```bash
set -o pipefail
v++ -l --platform "$U55C_PLATFORM" --target hw \
    kernel.xo -o kernel.xclbin 2>&1 | tee build.log
```

After successful completion:

```bash
ls -lh kernel.xclbin
find . -name '*.rpt' -o -name '*.log'
grep -i 'error' build.log | tail -30
```

Review the actual exit status and logs, timing summary, utilization, connectivity and build reports. A grep result is only a diagnostic aid. Confirm timing closure (e.g. nonnegative setup/hold slack), no critical implementation errors, and correct kernel/port mappings before using the device binary. If installed, `xclbinutil --info --input kernel.xclbin` can inspect its metadata without programming the board.

---

## 8. Transfer the build to hft01

The two servers should be treated as separate filesystems. Do not assume the EWS home directory is mounted on hft01.

### Option A — remote file manager / portal

1. Download `kernel.xclbin` (and host executable or inputs, if needed) from EWS to the local computer.
2. Open the IE 497 file-transfer interface for hft01, if provided.
3. Upload the files to a directory you own, such as `~/u55c_test`.
4. On hft01, verify the files are present with `ls -lh`.

The course notes mention **Ctrl + Alt + Shift** for clipboard access in the remote interface. That is for clipboard handling, not necessarily binary file transfer.

### Option B — SCP if the approved SSH route supports it

From the **local computer**, pull the built artifact from EWS (adjust the actual build path):

```bash
scp cvasi@linux.ews.illinois.edu:~/u55c_test/kernel.xclbin .
```

For hft01, use the actual course-provided SSH hostname/gateway and destination. For example, the following is a template, not a verified host address:

```bash
scp ./kernel.xclbin <netid>@<approved-hft-ssh-host>:~/u55c_test/
```

Replace both angle-bracket placeholders before running it. If using a Mac as an intermediary, the FPGA binary is just a file; the Mac does not need Vitis installed. Do not try to run a Linux host executable on macOS.

Optional integrity check on the Linux source and destination (run on each machine):

```bash
sha256sum kernel.xclbin
```

The hashes should match. Preserve your source, register map and the exact host application corresponding to the XCLBIN.

---

## 9. Use hft01 and XRT

### 9.1 Initialize and find the card

**hft01 only:**

```bash
hostname
source /opt/xilinx/xrt/setup.sh
xrt-smi examine
lspci | grep -Ei 'xilinx|alveo'
```

Previously observed:

```text
XRT branch: 2025.1
XRT version: 2.19.194
User BDF: 0000:83:00.1
Shell: xilinx_u55c_gen3x16_xdma_base_3
Logic UUID: 97088961-FEAE-DA91-52A2-1D9DFD63CCEF
Device Ready: Yes
```

`xbutil examine` also worked after sourcing XRT. Prefer `xrt-smi` in new notes and scripts. `xrt-smi examine` reports XRT version as part of its system summary.

### 9.2 Understand the PCIe BDF

```text
0000:83:00.1
 |    |  | |
 |    |  | +-- function (1 = user, 0 = management for this card)
 |    |  +---- device
 |    +------- bus
 +------------ PCIe domain
```

Observed PCIe functions were `83:00.0` (management) and `83:00.1` (user). Use the user function for regular XRT operations. Management actions belong to the lab administrators. Recheck the actual address each session rather than assuming it cannot change.

### 9.3 Read-only inspection commands

```bash
export BDF=0000:83:00.1    # only after confirming this is your assigned card
xrt-smi examine
xrt-smi examine -d "$BDF" -r platform
xrt-smi examine -d "$BDF" -r all
xrt-smi examine -d "$BDF" -r electrical thermal
xrt-smi examine -d "$BDF" -r all -f JSON -o out.json
```

These inspect the host, platform, telemetry and device reports. Report availability depends on the installed shell and XRT version. For the exact syntax supported by the installed release:

```bash
xrt-smi --help
xrt-smi examine --help
xrt-smi validate --help
xrt-smi program --help
```

### 9.4 Validate the FPGA (requires permission/exclusive access)

Validation can program test kernels or run workloads; it is not simply a read-only check. Only run it if the course permits it and nobody else is using the assigned card.

```bash
xrt-smi validate -d "$BDF"
xrt-smi validate -d "$BDF" --verbose
xrt-smi validate -d "$BDF" --run DMA
```

The DMA-only command and verbose option are from the course notes; confirm the supported test names/options with `xrt-smi validate --help` if rejected. Some tests can be unavailable because validation artifacts or optional capabilities are missing. Record the actual failing test and output rather than treating every failure as a defective FPGA. No successful full validation has been established in our logs.

### 9.5 Program the card (requires permission/exclusive access)

```bash
cd ~/u55c_test
ls -lh kernel.xclbin
xrt-smi examine -d "$BDF" -r platform
xrt-smi program -d "$BDF" --user ./kernel.xclbin
```

The installed shell and device binary must be compatible. If programming reports a platform/UUID mismatch, check the EWS target and XCLBIN metadata; do not flash the shell yourself.

After programming, use your host application to execute/control the kernel. To inspect runtime status, try `xrt-smi examine -d "$BDF" -r dynamic-regions` if that report is supported by the installed CLI.

### 9.6 Administrative commands — reference only

These appeared in the course notes, but are **not normal setup steps**. Do not run them on a shared server without explicit instructor/admin approval and the required permissions:

| Command | What it changes |
| --- | --- |
| `sudo xrt-smi configure -d "$BDF" --host-mem enable --size 1G` | Host memory capability/configuration |
| `sudo xrt-smi configure -d "$BDF" --p2p enable` | Peer-to-peer configuration |
| `xrt-smi reset -d "$BDF"` | Device reset; may disrupt active users |
| `xbmgmt` firmware/shell operations | Privileged board management |

Syntax, capability and permission requirements may vary. Normal adder testing does not require any of these. If a kernel gets stuck, report it rather than resetting the card without authorization.

### 9.7 End the session

Stop your own running host processes, preserve results, and follow the lab's release procedure. Do not reset the device automatically or kill other users' jobs. Then:

```bash
exit
```

---

## 10. Run a design from host software

### 10.1 How the CPU talks to your RTL

```text
Host C++ application
  | XRT calls
  v
PCIe / installed U55C shell
  | AXI4-Lite register accesses
  v
Custom kernel registers and logic
  | optional AXI4 master reads/writes
  v
HBM buffers
```

Two common host approaches:

- **User-managed kernel:** `xrt::ip` reads/writes the custom register map. Your RTL defines how it starts, when it finishes and how it reports results.
- **XRT-managed kernel:** `xrt::kernel` and `xrt::run` set arguments, launch the operation and wait for completion under the standard control protocol.

### 10.2 Example host for the proposed register-only adder

The following is an illustrative C++ test for the custom register map in section 5. It is **not tested against hardware**, and will only work once a user-managed kernel named `adder_kernel` with those exact offsets has been packaged and linked. If your kernel or instance has a different name, use the actual name in the XCLBIN metadata.

Save as `host.cpp`:

```cpp
#include <cstdint>
#include <iostream>
#include <xrt/xrt_device.h>
#if __has_include(<xrt/experimental/xrt_ip.h>)
#include <xrt/experimental/xrt_ip.h>
#else
#include <experimental/xrt_ip.h>
#endif

int main(int argc, char** argv) {
    if (argc != 3) {
        std::cerr << "Usage: ./host <BDF> <hardware.xclbin>\n";
        return 1;
    }
    auto device = xrt::device(std::string(argv[1]));
    auto uuid = device.load_xclbin(argv[2]);
    auto ip = xrt::ip(device, uuid, "adder_kernel");

    auto check = [&](uint32_t a, uint32_t b) {
        ip.write_register(0x10, a);
        ip.write_register(0x14, b);
        uint32_t got = ip.read_register(0x18);
        uint32_t expected = a + b;
        std::cout << a << " + " << b << " = " << got
                  << (got == expected ? " PASS\n" : " FAIL\n");
        return got == expected;
    };

    bool ok = true;
    ok &= check(17, 25);
    ok &= check(0, 0);
    ok &= check(0xffffffffu, 1);
    return ok ? 0 : 1;
}
```

A common Linux host build command is:

```bash
g++ -std=c++17 -O2 host.cpp \
    -I"$XILINX_XRT/include" -L"$XILINX_XRT/lib" \
    -lxrt_coreutil -pthread -o host
```

This is CPU software compilation, not an FPGA build. Because hft01 is intended for execution only, confirm whether even small host builds are allowed there; otherwise compile on an approved Linux machine with compatible XRT headers/libraries and target ABI. EWS is RHEL 9.9 while hft01 is Ubuntu 22.04 (GLIBC 2.35 was observed); do not assume an executable built on EWS will run on hft01. A matching Ubuntu 22.04 environment or an approved container may be appropriate. Host compiler/headers/linking are not yet verified.

After obtaining a compatible executable and valid hardware XCLBIN, on **hft01**, with authorized exclusive access:

```bash
source /opt/xilinx/xrt/setup.sh
unset XCL_EMULATION_MODE
./host 0000:83:00.1 ./kernel.xclbin
```

The program loads the XCLBIN itself; skip the separate `xrt-smi program` if using this example. Desired output includes `17 + 25 = 42 PASS` and all test cases passing. The example assumes the SUM register reflects the latest completed input writes.

### 10.3 When adding HBM

For bulk data, use an AXI4 master in the RTL and XRT buffer objects (`xrt::bo`) in the host. Allocate buffers in banks matching the linked connectivity, populate host data, synchronize to device, pass device addresses to the kernel (according to its register/argument format), execute, wait for completion, and synchronize results back to host. AXI-Lite is appropriate for control, not bulk throughput.

---

## 11. U55C resources and HBM

The following are **platform-reported available resources**, not raw chip totals or guarantees of successful routability.

| Resource | Available |
| --- | ---: |
| LUTs | 1,146,240 |
| FFs | 2,292,480 |
| BRAMs | 1,776 |
| DSPs | 8,376 |
| URAMs | 960 |
| SLRs | 3 |
| HBM segments | 32 (0–31) |
| PLRAM segments | 6 (0–5) |
| Host memory segment | 1 (explicit connection) |

### Clock options from platforminfo

| Clock index | Frequency | Type |
| --- | ---: | --- |
| 0 | 300 MHz | Scalable; default |
| 1 | 500 MHz | Scalable |
| 2 | 100 MHz | Fixed |

The platform default is not a guaranteed achievable frequency for your design. Select an appropriate requested kernel clock and verify final timing. Large designs may need pipelining or a lower frequency.

### Resources by SLR

| Resource | SLR0 | SLR1 | SLR2 |
| --- | ---: | ---: | ---: |
| LUTs | 386,880 | 364,320 | 395,040 |
| FFs | 773,760 | 728,640 | 790,080 |
| BRAMs | 600 | 576 | 600 |
| DSPs | 2,664 | 2,784 | 2,928 |
| URAMs | 320 | 320 | 320 |

The card has 16 GB HBM2 and a vendor-rated aggregate bandwidth of up to 460 GB/s. Actual achievable throughput is workload- and implementation-dependent. The 32 HBM pseudo-channel segments provide about 512 MB each (using binary capacity units). The platform reports the HBM interface on SLR0.

### Optional explicit bank mapping

For a later HBM-enabled kernel, a Vitis connectivity config may look like:

```ini
[connectivity]
sp=my_kernel_1.m_axi_gmem:HBM[0]
```

This is an example only: substitute the actual compute-unit instance and memory port names from the packaged metadata. Include the config with `v++ -l ... --config connectivity.cfg`. Verify the resulting connection in the link report/XCLBIN metadata and ensure the host buffer uses the same bank. The adder example does not require this configuration.

The installed platform also reports that only some HBM segments are tagged as default and suggests the optional advanced compiler setting `--advanced.param compiler.normalizeDefaultMemoryBanks=true`. Leave it alone for the initial test; consider it only when deliberately designing or benchmarking HBM connectivity.

---

## 12. Troubleshooting

| Symptom | What to check / do |
| --- | --- |
| `platforminfo: command not found` on EWS | `module load xilinx/2025.1`; check `which platforminfo`. |
| `vivado`, `vitis` or `v++` not found on EWS | Reload the Xilinx module in the current shell; `module list`. |
| `No platform found` | Restore the exports in section 4.3; use the absolute `.xpfm` path; confirm the file exists. |
| Platform missing on hft01 | Expected for our setup; do not try to install/build there. |
| XRT tools not found on hft01 | `source /opt/xilinx/xrt/setup.sh`. |
| `groups: cannot find name for group ID ...` | Likely server account/group lookup issue. Report if it affects file or device permissions. |
| `quota -s` or `quota -v` gives no output | Use `ews-quota`, `du -sh ~`; check the actual quota before large builds. |
| `find /software/...` takes a long time | Cancel with Ctrl+C; the extracted U55C path is known. No broad search is needed. |
| Vivado GUI fails / DISPLAY empty | Use FastX graphical EWS desktop, or a Tcl batch workflow. |
| Vivado cannot find device or check out a license | Capture the exact error; ask EWS support/instructor about 2025.1 device support and license availability. |
| Build uses too much disk or memory | Check quota/resources; use an approved build VM/scratch location, not hft01. |
| XO missing or invalid | Review IP packaging checks, AXI interfaces, clock associations and kernel metadata. |
| Link fails with platform/version errors | Verify exact platform and 2025.1 module; capture log; ask instructor about a supported tool/platform combination. |
| Timing failure | Inspect routed reports; pipeline critical paths, revise constraints or target a supported lower clock. |
| FPGA not ready / permission denied | Confirm BDF and card assignment. Report to lab staff; do not reset/flash or use sudo to bypass. |
| Validation fails | Check the specific test, optional capabilities, validation artifacts and access policy; keep logs. |
| XCLBIN incompatible | Verify hardware target, matching shell and artifact integrity. Never flash to force compatibility. |
| Host executable has GLIBC or library errors | Build for a compatible Linux/XRT environment; check `ldd ./host` and XRT setup. |
| Host cannot find kernel | Check the exact kernel/compute-unit name and control protocol in the binary. |
| Host returns wrong values | Test AXI-Lite reads/writes, register map, reset and RTL logic in simulation; check synchronization if using HBM. |
| Kernel hangs | Check handshakes, reset, status protocol, addresses and completion logic; do not reset shared hardware without approval. |

### Quick diagnostic bundle — EWS

```bash
hostname
module list
vivado -version
v++ --version
echo "$PLATFORM_REPO_PATHS"
echo "$U55C_PLATFORM"
ls -l "$U55C_PLATFORM"
platforminfo --list
ews-quota
```

### Quick diagnostic bundle — hft01

```bash
hostname
source /opt/xilinx/xrt/setup.sh
xrt-smi examine
xrt-smi examine -d 0000:83:00.1 -r platform
```

Update the BDF if the assigned device has changed. Include exact errors, tool versions, platform name, command and relevant logs when requesting support. Do not include passwords or private access tokens.

---

## 13. Next milestones

The immediate objective is a small, verified round trip from SystemVerilog to hardware and back to host software.

| Step | Success criterion |
| --- | --- |
| 1. Save setup script | Fresh EWS shell recognizes platform using one source command |
| 2. Choose build session | Instructor-approved EWS resources and synthesis license available |
| 3. RTL and wrapper | Adder or official sample passes simulation, including bus accesses |
| 4. IP packaging | Valid XO produced with expected kernel name and interfaces |
| 5. Vitis hardware link | Hardware XCLBIN produced, timing and implementation checks pass |
| 6. Transfer | Correct XCLBIN present on hft01; file hash matches |
| 7. Host program | Compatible executable and matching register/argument contract |
| 8. Hardware test | Authorized card runs inputs and returns expected outputs repeatedly |
| 9. Document and iterate | Save final logs, utilization, clock, timings, results and reproducible scripts |

Only after that basic path works should you move to a larger SystemVerilog design, memory bandwidth experiments or more advanced accelerators.

---

## 14. Reference links

### Course-specific evidence

- IE 497 instructor messages (October 7 and November 18, 2026): use EWS to compile U55C designs; do not build on hft01.
- Course XRT command notes: runtime setup, device inspection, validation, programming, and logout.
- December 2 terminal logs: hft01 XRT detection; EWS Xilinx module, RPM extraction, quota check and successful platform discovery. The platform resource tables in this README come from the successful `platforminfo` output.

### UIUC

- [EWS remote access](https://answers.uillinois.edu/page.php?id=81693)
- [EWS SSH instructions](https://answers.uillinois.edu/79993)
- [EWS software modules](https://answers.uillinois.edu/84701)
- [EWS disk quota](https://answers.uillinois.edu/85717)
- [EWS research computing policy](https://answers.uillinois.edu/107719)
- [EWS FastX](https://fastx.ews.illinois.edu)
- [UIUC AMD/Xilinx Center of Excellence](https://xilinx-center.csl.illinois.edu/) — alternative resource if approved; access has not been established.

### AMD Vivado / Vitis

- [Alveo U55C downloads](https://www.amd.com/en/support/downloads/alveo-downloads.html/accelerators/alveo/u55c.html)
- [Alveo U55C previous downloads](https://www.amd.com/en/support/downloads/alveo-previous-downloads.html/accelerators/alveo/u55c.html)
- [RTL kernel requirements (UG1700, 2025.1)](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Requirements-of-an-RTL-Kernel)
- [Package RTL as a Vitis XO (UG1700, 2025.1)](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Packaging-the-RTL-Code-as-a-Vitis-XO)
- [Getting Started with RTL Kernels (XD099)](https://docs.amd.com/r/en-US/Vitis-Tutorials-Vitis-Hardware-Acceleration/Getting-Started-with-RTL-Kernels)
- [User-managed kernels and host API (UG1700, 2025.1)](https://docs.amd.com/r/2025.1-English/ug1700-vitis-accelerated-data-center/Working-with-User-Managed-Kernels)
- [Vitis Tutorials repository](https://github.com/Xilinx/Vitis-Tutorials) — select the 2025.1 release/branch when using it.
- [U55C product information](https://www.amd.com/en/products/accelerators/alveo/u55c.html)

### XRT

- [XRT 2025.1 documentation](https://xilinx.github.io/XRT/2025.1/html/index.html)
- [XRT/Vitis platform overview (2025.1)](https://xilinx.github.io/XRT/2025.1/html/platforms.html)
- [XRT 2025.1 release changes](https://docs.amd.com/r/en-US/ug1451-xrt-release-notes/New-Features-and-Changes)
- [xrt-smi Alveo CLI reference (current reference; check local 2025.1 help for differences)](https://xilinx.github.io/XRT/master/html/xrt-smi-alveo.html)

**Bottom line:** The U55C development platform is successfully configured and recognized on EWS. The physical FPGA and XRT are accessible on hft01. The missing proof is the first successful RTL-to-XCLBIN build, followed by a hardware correctness test.
