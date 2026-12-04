NETTSEND := ../nettsend
BUILD := build
RISCV_CC ?= clang
RISCV_LD ?= ld.lld
PYTHON ?= python3
VERILATOR ?= verilator
VIVADO ?= vivado
VPP ?= v++
XILINX_XRT ?= /opt/xilinx/xrt
FPGA_PART ?= xcu55c-fsvh2892-2L-e
U55C_CLOCK_ID ?= 2

KERNEL := baseline_core_kernel
CORE_RTL := rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv
RTL := $(CORE_RTL) $(NETTSEND)/rtl/memory/tcm_bank.sv rtl/$(KERNEL).sv
SW := $(NETTSEND)/sw
ELF := $(BUILD)/baseline.elf

.PHONY: all images test xo xclbin host clean

all: test

$(BUILD):
	mkdir -p $@

$(ELF): $(SW)/start.S $(SW)/tick.c $(SW)/frame_data.h $(SW)/pkt.h $(SW)/nettsend_v1.h \
        $(SW)/link.ld sw/report.S Makefile | $(BUILD)
	$(RISCV_CC) --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 -O2 -Wall -Wextra \
		-ffreestanding -fno-builtin -fno-stack-protector -msmall-data-limit=0 -nostdlib \
		--ld-path="$(RISCV_LD)" -Wl,--no-relax,--wrap=main,-T,$(SW)/link.ld \
		-I$(SW) $(SW)/start.S $(SW)/tick.c sw/report.S -o $@

images: $(ELF)
	$(PYTHON) $(NETTSEND)/tools/elf2hex.py $(ELF) \
		--packet $(NETTSEND)/tests/fixtures/add_order.bin \
		--itcm $(BUILD)/baseline_itcm.hex --dtcm $(BUILD)/baseline_dtcm.hex
	sed '1d' $(BUILD)/baseline_itcm.hex > $(BUILD)/baseline_itcm.mem
	sed '1d' $(BUILD)/baseline_dtcm.hex > $(BUILD)/baseline_dtcm.mem

test: images
	cd $(BUILD) && $(VERILATOR) --binary --timing --assert --timescale 1ns/1ps \
		-Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT \
		--top-module tb_baseline --Mdir sim $(abspath $(RTL) sim/tb_baseline.sv)
	cd $(BUILD) && ./sim/Vtb_baseline

xo: images
	cd $(BUILD) && $(VIVADO) -mode batch -source ../package_xo.tcl -tclargs "$(FPGA_PART)"

xclbin:
	@test -f "$(U55C_PLATFORM)" || { echo "Set U55C_PLATFORM to the U55C .xpfm path"; exit 1; }
	$(MAKE) xo
	cd $(BUILD) && $(VPP) --link --target hw --platform "$(abspath $(U55C_PLATFORM))" \
		--clock.id="$(U55C_CLOCK_ID):$(KERNEL)_1.ap_clk" \
		--output baseline_core.xclbin $(KERNEL).xo

host: $(BUILD)/run_baseline

$(BUILD)/run_baseline: host/run_baseline.cpp | $(BUILD)
	$(CXX) -std=c++17 -O2 -Wall -Wextra -I"$(XILINX_XRT)/include" $< \
		-L"$(XILINX_XRT)/lib" -Wl,-rpath,"$(XILINX_XRT)/lib" -lxrt_coreutil -pthread -o $@

clean:
	rm -rf $(BUILD)
