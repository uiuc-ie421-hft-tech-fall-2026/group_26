U55C_MODE ?= custom
U55C_PART ?= xcu55c-fsvh2892-2L-e
U55C_CLOCK_ID ?= 2
VIVADO ?= vivado
VPP ?= v++
XILINX_XRT ?= /opt/xilinx/xrt

U55C_DIR := fpga/u55c
U55C_BUILD := $(abspath $(U55C_DIR)/build/$(U55C_MODE))
U55C_KERNEL := nettsend_u55c_kernel
ifeq ($(U55C_MODE),legacy)
U55C_LEGACY := $(U55C_DIR)/legacy/rtl
U55C_DATAPATH := rtl/pkg/nettsend_v1_pkg.sv $(U55C_LEGACY)/pkg/types.sv \
	$(U55C_LEGACY)/regfile.sv $(U55C_LEGACY)/cpu_pipeline.sv rtl/memory/tcm_bank.sv \
	rtl/network/tx_pkg.sv rtl/network/tx_stream_adapter.sv $(U55C_DIR)/legacy/replay_datapath.sv
U55C_FIRMWARE := $(U55C_DIR)/legacy/replay.c
U55C_FLAGS :=
else
U55C_DATAPATH := $(RX_SYSTEM_SRCS) $(U55C_DIR)/modern/replay_datapath.sv
U55C_FIRMWARE := sw/rx_replay.c
U55C_FLAGS := $(REPLAY_FLAGS) $(if $(filter custom,$(U55C_MODE)),-DSPOT_PKT_ISA)
endif
U55C_RTL := $(abspath $(U55C_DATAPATH) $(U55C_DIR)/$(U55C_KERNEL).sv)
U55C_ELF := $(U55C_BUILD)/nettsend.elf

.PHONY: u55c-images u55c-xo u55c-xclbin u55c-host u55c-test

$(U55C_BUILD):
	mkdir -p "$@"

$(U55C_ELF): $(RX_SYSTEM_DEPS) $(U55C_FIRMWARE) $(U55C_DIR)/report.S $(U55C_DIR)/mailbox.ld Makefile $(U55C_DIR)/build.mk | $(U55C_BUILD)
	@test -n "$(filter custom load legacy,$(U55C_MODE))"
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -Werror $(U55C_FLAGS) \
		-Wl,--wrap=main,-T,$(U55C_DIR)/mailbox.ld sw/start.S $(U55C_FIRMWARE) $(U55C_DIR)/report.S -o "$@"

u55c-images: $(U55C_ELF)
	$(PYTHON) tools/elf2hex.py "$<" --itcm "$(U55C_BUILD)/itcm.hex" --dtcm "$(U55C_BUILD)/dtcm.hex"
	sed '1d' "$(U55C_BUILD)/itcm.hex" > "$(U55C_BUILD)/nettsend_itcm.mem"
	sed '1d' "$(U55C_BUILD)/dtcm.hex" > "$(U55C_BUILD)/nettsend_dtcm.mem"

u55c-xo: | $(U55C_BUILD)
	cd "$(U55C_BUILD)" && $(VIVADO) -mode batch -source "$(abspath $(U55C_DIR)/package_xo.tcl)" \
		-tclargs "$(U55C_PART)" "$(U55C_BUILD)" $(U55C_RTL)

u55c-xclbin:
	@VPP="$(VPP)" bash "$(U55C_DIR)/link.sh" "$(U55C_BUILD)" "$(abspath $(U55C_PLATFORM))" \
		"$(U55C_CLOCK_ID)" "$(if $(U55C_IP_REPO),$(abspath $(U55C_IP_REPO)))"

u55c-host: | $(U55C_BUILD)
	$(CXX) -std=c++17 -O2 -Wall -Wextra -I"$(XILINX_XRT)/include" $(U55C_DIR)/run_nettsend.cpp \
		-L"$(XILINX_XRT)/lib" -Wl,-rpath,"$(XILINX_XRT)/lib" -lxrt_coreutil -pthread \
		-o "$(U55C_BUILD)/run_nettsend"

u55c-test: u55c-images check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_nettsend_u55c -Mdir "$(U55C_BUILD)/sim" \
		$(U55C_RTL) "$(abspath $(U55C_DIR)/tb_nettsend_u55c.sv)"
	$(PYTHON) $(U55C_DIR)/smoke.py "$(U55C_BUILD)" --simulate
