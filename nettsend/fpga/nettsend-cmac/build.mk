CMAC_DIR := fpga/nettsend-cmac
CMAC_BUILD := $(abspath $(CMAC_DIR)/build)
CMAC_MEM := $(abspath fpga/u55c/build/custom)
CMAC_RTL := $(abspath $(RX_SYSTEM_SRCS) $(CMAC_DIR)/nettsend_cmac_kernel.sv)

.PHONY: cmac-images cmac-xo cmac-xclbin cmac-test cmac-host

$(CMAC_BUILD):
	mkdir -p "$@"

cmac-images:
	$(MAKE) u55c-images U55C_MODE=custom

cmac-xo: | $(CMAC_BUILD)
	cd "$(CMAC_BUILD)" && $(VIVADO) -mode batch -source "$(abspath $(CMAC_DIR)/package_xo.tcl)" \
		-tclargs "$(U55C_PART)" "$(CMAC_BUILD)" "$(CMAC_MEM)" "$(CMAC_SOURCE_MAC)" "$(CMAC_PEER_MAC)" $(CMAC_RTL)

cmac-xclbin:
	@VPP="$(VPP)" bash "$(CMAC_DIR)/link.sh" "$(CMAC_BUILD)" "$(abspath $(U55C_PLATFORM))" \
		"$(abspath $(VNX_DIR))" "$(CMAC_PORT)" "$(U55C_CLOCK_ID)" "$(abspath $(U55C_IP_REPO))"

cmac-test: cmac-images check-verilator | $(CMAC_BUILD)
	cp "$(CMAC_MEM)"/nettsend_itcm.mem "$(CMAC_MEM)"/nettsend_dtcm.mem "$(CMAC_BUILD)/"
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_nettsend_cmac -Mdir "$(CMAC_BUILD)/sim" \
		"$(abspath $(CMAC_DIR)/lab_config.sv)" $(CMAC_RTL) "$(abspath $(CMAC_DIR)/tb_nettsend_cmac.sv)"
	$(PYTHON) fpga/u55c/smoke.py "$(CMAC_BUILD)"
	cd "$(CMAC_BUILD)" && ./sim/Vtb_nettsend_cmac
	$(PYTHON) fpga/u55c/smoke.py "$(CMAC_BUILD)" --check

cmac-host: | $(CMAC_BUILD)
	$(CXX) -std=c++17 -O2 -Wall -Wextra -I"$(XILINX_XRT)/include" $(CMAC_DIR)/run_cmac.cpp \
		-L"$(XILINX_XRT)/lib" -Wl,-rpath,"$(XILINX_XRT)/lib" -lxrt_coreutil -pthread -o "$(CMAC_BUILD)/run_cmac"
