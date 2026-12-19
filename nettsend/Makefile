# NettSend host + RTL build
ROOT := $(abspath .)
# Bundled historical cache RTL. OOO remains an optional external checkout override.
ifdef OOO
CACHE_RTL := $(OOO)/rtl
else
CACHE_RTL := rtl/cache_legacy
endif

LLVM_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/llvm/bin/clang ]; then echo /opt/homebrew/opt/llvm; \
	elif [ -x /usr/local/opt/llvm/bin/clang ]; then echo /usr/local/opt/llvm; fi)
LLD_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/lld/bin/ld.lld ]; then echo /opt/homebrew/opt/lld; \
	elif [ -x /usr/local/opt/lld/bin/ld.lld ]; then echo /usr/local/opt/lld; fi)

ifneq ($(LLVM_PREFIX),)
CC := $(LLVM_PREFIX)/bin/clang
OBJCOPY := $(LLVM_PREFIX)/bin/llvm-objcopy
NM := $(LLVM_PREFIX)/bin/llvm-nm
else
CC := clang
OBJCOPY := llvm-objcopy
NM := llvm-nm
endif

ifneq ($(LLD_PREFIX),)
LD_PATH := $(LLD_PREFIX)/bin/ld.lld
else
LD_PATH := ld.lld
endif

HOST_CC ?= clang
VERILATOR ?= $(if $(wildcard $(ROOT)/.tools/verilator-install/bin/verilator),$(ROOT)/.tools/verilator-install/bin/verilator,verilator)
PYTHON ?= python3
PERL5LIB := $(ROOT)/.tools/perl5$(if $(PERL5LIB),:$(PERL5LIB))
export PERL5LIB
PIPELINE_SEEDS ?= 1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67
INTEGRATION_SEEDS ?= 1 2 3 5 7 11 13 17 19 23
PIPELINE_TIMEOUT ?= 30000
INTEGRATION_TIMEOUT ?= 100000

RV_CFLAGS := -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 \
	-ffreestanding -fno-builtin -fno-stack-protector -msmall-data-limit=0 -Isw
RV_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,--no-relax,-T,sw/link.ld
HOST_CFLAGS := -O2 -Wall -Wextra -std=c11 -DHOST_BUILD -Isw

# Packages first
PKG_SRCS := \
	$(CACHE_RTL)/pkg/params.sv \
	$(CACHE_RTL)/pkg/cache_types.sv \
	$(CACHE_RTL)/pkg/rv32im_types.sv \
	rtl/pkg/nettsend_v1_pkg.sv \
	rtl/pkg/types.sv

HELPER_SRCS := \
	$(CACHE_RTL)/helpers/dp_ff_array.sv \
	$(CACHE_RTL)/helpers/dp_ff_array_rwr.sv \
	$(CACHE_RTL)/helpers/dp_ff_array_rwr2.sv \
	$(CACHE_RTL)/helpers/dp_ff_valid_array.sv \
	$(CACHE_RTL)/helpers/dp_ff_inflight_array.sv

CACHE_SRCS := \
	$(CACHE_RTL)/memory/cache_ro_dm_prf_nb.sv \
	$(CACHE_RTL)/memory/cache_nb_npp_4a.sv \
	$(CACHE_RTL)/memory/cache_arbiter.sv \
	$(CACHE_RTL)/memory/cache_adapter_nb.sv

SRAM_SRCS := \
	sim/sram/cache_ro_dm_data_array.sv \
	sim/sram/cache_ro_dm_tag_array.sv \
	sim/sram/mp_cache_data_array.sv \
	sim/sram/mp_cache_tag_array.sv

PIPE_SRCS := \
	rtl/network/pkt_exec.sv \
	rtl/regfile.sv \
	rtl/cpu_pipeline.sv

CORE_PKGS := rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv
TCM_SRCS := rtl/memory/tcm_bank.sv rtl/cpu_tcm.sv
OWNERSHIP_SRCS := rtl/network/packet_store.sv rtl/network/slot_allocator.sv \
                  rtl/network/descriptor_queue.sv rtl/network/packet_ownership.sv
RX_SRCS := rtl/network/rx_pkg.sv rtl/network/rx_stream_adapter.sv rtl/network/rx_frame_capture.sv
FEED_SRCS := rtl/network/rx_feed_header.sv rtl/network/rx_feed_parser.sv rtl/network/rx_feed.sv
TX_SERIAL_SRCS := rtl/network/tx_pkg.sv rtl/network/tx_stream_adapter.sv rtl/network/tx_serializer.sv
RX_SYSTEM_SRCS := $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) $(RX_SRCS) $(OWNERSHIP_SRCS) $(FEED_SRCS) \
                  $(TX_SERIAL_SRCS) rtl/network/tx_command_queue.sv rtl/network/nettsend_mmio.sv rtl/nettsend_rx_system.sv

MEM_SRCS := \
	rtl/memory/icache_adapter.sv \
	rtl/memory/dcache_adapter.sv \
	rtl/memory/memory_subsystem.sv \
	rtl/cpu.sv

COMMON_VL_FLAGS := --binary --timing --assert -j 1 --timescale 1ns/1ps \
	-Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	-Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY \
	-Wno-IMPORTSTAR -Wno-SYMRSVDWORD -Wno-EOFNEWLINE -Wno-VARHIDDEN \
	-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-ASCRANGE

ASM_SRC := $(wildcard tests/asm/*.s)
ASM_HEX := $(ASM_SRC:.s=.hex)
MMIO_HEX := $(patsubst %.s,%.hex,$(wildcard tests/mmio/*.s))

UVM_HOME ?= $(ROOT)/.tools/uvm-verilator
UVM_FLAGS := --binary --timing --assert --coverage-user -j 1 --timescale 1ns/1ps -CFLAGS -O0 \
	-Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	-Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY \
	-Wno-IMPORTSTAR -Wno-SYMRSVDWORD -Wno-EOFNEWLINE -Wno-VARHIDDEN \
	-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-ASCRANGE +define+UVM_NO_DPI \
	-I$(UVM_HOME)/src -Iuvm
UVM_RTL_SRCS := $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
	uvm/ns_cpu_if.sv uvm/ns_cpu_uvm_pkg.sv rtl/network/pkt_exec.sv rtl/regfile.sv \
	rtl/cpu_pipeline.sv sim/core_checker.sv uvm/ns_cpu_tb.sv
UVM_BINARY := sim/obj_uvm_verilator/Vns_cpu_tb
UVM_ROLLOVER_BINARY := sim/obj_uvm_verilator_rollover/Vns_cpu_tb
UVM_OWNERSHIP_BINARY := sim/obj_uvm_ownership/Vns_ownership_tb
UVM_RX_BINARY := sim/obj_uvm_rx/Vns_rx_tb
UVM_TX_BINARY := sim/obj_uvm_tx/Vns_tx_tb
UVM_E2E_DIR := sim/obj_uvm_e2e
UVM_E2E_BINARY := $(UVM_E2E_DIR)/Vns_e2e_tb
UVM_E2E_HEX := $(UVM_E2E_DIR)/itcm.hex $(UVM_E2E_DIR)/dtcm.hex $(UVM_E2E_DIR)/exit_pc.txt

.PHONY: all tools fixtures check host riscv asm sim check-verilator check-cache \
	contract contract-check test-contract test-build test-memory-models test-core-contract test-pkt-exec test-nettsend-mmio lint-core \
	check-uvm build-uvm-verilator build-uvm-verilator-rollover build-uvm-ownership-verilator \
	build-uvm-tx-verilator build-uvm-e2e-verilator test-uvm-e2e \
	test-uvm-smoke test-uvm-sequences test-uvm-suite test-uvm-ownership test-uvm-rx test-uvm-tx \
	test-pipeline test-icache test-dcache test-integration lint-tcm lint-pkt-v1 test-elf test-pkt-v1 \
	lint-ownership test-ownership lint-rx test-rx test-rx-feed lint-rx-system test-rx-system test-tx test-tx-serializer \
	test-e2e bench-replay bench test clean

all: tools fixtures host riscv asm sim

tools:
	@command -v $(CC) >/dev/null 2>&1 || { echo "missing clang: $(CC)"; exit 1; }
	@command -v $(LD_PATH) >/dev/null 2>&1 || { echo "missing lld: $(LD_PATH)"; exit 1; }
	@echo "cc $(CC)"
	@if command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator $$($(VERILATOR) --version)"; \
	else echo "verilator not installed"; fi

check-verilator:
	@command -v $(VERILATOR) >/dev/null 2>&1 || { echo "missing Verilator: $(VERILATOR)"; exit 1; }

check-cache:
	@test -f "$(CACHE_RTL)/pkg/params.sv" || { echo "missing cache sources at $(CACHE_RTL); set OOO=/path/to/mp_ooo"; exit 1; }

contract:
	$(PYTHON) tools/gen_contract.py

contract-check:
	$(PYTHON) tools/gen_contract.py --check

test-contract: contract-check check-verilator
	$(PYTHON) -m unittest discover -s tests -p 'test_contract.py' -v
	@mkdir -p sim/obj_contract
	$(HOST_CC) -std=c11 -Wall -Wextra -Werror -Isw tests/contract_header.c -o sim/obj_contract/contract_header
	sim/obj_contract/contract_header
	$(VERILATOR) --binary --timing --assert -j 1 --top-module tb_contract \
		-Mdir sim/obj_contract rtl/pkg/nettsend_v1_pkg.sv sim/tb_contract.sv
	sim/obj_contract/Vtb_contract

test-build:
	$(PYTHON) -m unittest discover -s tests -p 'test_build.py' -v

lint-core: contract-check check-verilator
	$(VERILATOR) --lint-only --timing --assert -Wall \
		-Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-EOFNEWLINE \
		--top-module cpu_pipeline $(CORE_PKGS) $(PIPE_SRCS)

test-core-contract: contract-check check-verilator lint-core
	$(PYTHON) -m unittest discover -s tests -p 'test_iss.py' -v
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_core_contract \
		-Mdir sim/obj_core_contract rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
		$(PIPE_SRCS) sim/mem_delay.sv sim/core_checker.sv sim/tb_core_contract.sv
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_core_contract \
		-GCYCLE_RESET_VALUE=64\'h00000000fffffff0 -GINSTRET_RESET_VALUE=64\'h00000000fffffffc \
		-Mdir sim/obj_core_rollover rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
		$(PIPE_SRCS) sim/mem_delay.sv sim/core_checker.sv sim/tb_core_contract.sv
	$(PYTHON) tools/test_core_contract.py

test-pkt-exec: check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pkt_exec \
		-Mdir sim/obj_pkt_exec rtl/pkg/nettsend_v1_pkg.sv rtl/network/pkt_exec.sv sim/tb_pkt_exec.sv
	sim/obj_pkt_exec/Vtb_pkt_exec

test-nettsend-mmio: check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_nettsend_mmio \
		-Mdir sim/obj_nettsend_mmio rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv \
		rtl/network/nettsend_mmio.sv sim/tb_nettsend_mmio.sv
	sim/obj_nettsend_mmio/Vtb_nettsend_mmio

check-uvm: check-verilator
	@test -f "$(UVM_HOME)/src/uvm_pkg.sv" || { echo "missing UVM sources at $(UVM_HOME); run tools/setup_verilator.sh"; exit 1; }

$(UVM_BINARY): $(UVM_RTL_SRCS) uvm/ns_cpu_coverage.svh uvm/ns_cpu_effect_scoreboard.svh \
		uvm/ns_cpu_sequences.svh uvm/ns_cpu_tests.svh | check-uvm
	@mkdir -p sim/obj_uvm_verilator
	$(VERILATOR) $(UVM_FLAGS) \
		--top-module ns_cpu_tb -Mdir sim/obj_uvm_verilator $(UVM_RTL_SRCS)

$(UVM_ROLLOVER_BINARY): $(UVM_RTL_SRCS) uvm/ns_cpu_coverage.svh uvm/ns_cpu_effect_scoreboard.svh \
		uvm/ns_cpu_sequences.svh uvm/ns_cpu_tests.svh | check-uvm
	@mkdir -p sim/obj_uvm_verilator_rollover
	$(VERILATOR) $(UVM_FLAGS) \
		--top-module ns_cpu_tb -GCYCLE_RESET_VALUE=64\'h00000000fffffff0 \
		-GINSTRET_RESET_VALUE=64\'h00000000fffffffc -Mdir sim/obj_uvm_verilator_rollover $(UVM_RTL_SRCS)

build-uvm-verilator: $(UVM_BINARY)

build-uvm-verilator-rollover: $(UVM_ROLLOVER_BINARY)

test-uvm-smoke: build-uvm-verilator
	$(PYTHON) tools/run_uvm_verilator.py

test-uvm-sequences: build-uvm-verilator
	$(PYTHON) tools/run_uvm_sequences.py

test-uvm-suite: build-uvm-verilator build-uvm-verilator-rollover
	$(PYTHON) tools/run_uvm_suite.py --run

$(UVM_OWNERSHIP_BINARY): $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv \
		uvm/ns_ownership_if.sv uvm/ns_ownership_uvm_pkg.sv uvm/ns_ownership_sequences.svh \
		uvm/ns_ownership_tests.svh uvm/ns_ownership_tb.sv rtl/network/packet_store.sv \
		rtl/network/slot_allocator.sv rtl/network/descriptor_queue.sv rtl/network/packet_ownership.sv | check-uvm
	@mkdir -p sim/obj_uvm_ownership
	$(VERILATOR) $(UVM_FLAGS) --top-module ns_ownership_tb \
		-Mdir sim/obj_uvm_ownership $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv \
		uvm/ns_ownership_if.sv uvm/ns_ownership_uvm_pkg.sv rtl/network/packet_store.sv \
		rtl/network/slot_allocator.sv rtl/network/descriptor_queue.sv rtl/network/packet_ownership.sv \
		uvm/ns_ownership_tb.sv

build-uvm-ownership-verilator: $(UVM_OWNERSHIP_BINARY)

test-uvm-ownership: build-uvm-ownership-verilator
	$(PYTHON) tools/run_uvm_ownership.py --sim $(UVM_OWNERSHIP_BINARY)

$(UVM_RX_BINARY): $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv \
		uvm/ns_rx_if.sv uvm/ns_rx_uvm_pkg.sv uvm/ns_rx_sequences.svh uvm/ns_rx_tests.svh uvm/ns_rx_tb.sv \
		rtl/network/rx_stream_adapter.sv rtl/network/rx_frame_capture.sv rtl/network/packet_store.sv \
		rtl/network/slot_allocator.sv rtl/network/descriptor_queue.sv rtl/network/packet_ownership.sv \
		rtl/network/rx_feed_header.sv rtl/network/rx_feed_parser.sv rtl/network/rx_feed.sv | check-uvm
	@mkdir -p sim/obj_uvm_rx
	$(VERILATOR) $(UVM_FLAGS) --top-module ns_rx_tb \
		-Mdir sim/obj_uvm_rx $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv \
		uvm/ns_rx_if.sv uvm/ns_rx_uvm_pkg.sv rtl/network/rx_stream_adapter.sv \
		rtl/network/rx_frame_capture.sv rtl/network/packet_store.sv rtl/network/slot_allocator.sv \
		rtl/network/descriptor_queue.sv rtl/network/packet_ownership.sv rtl/network/rx_feed_header.sv \
		rtl/network/rx_feed_parser.sv rtl/network/rx_feed.sv uvm/ns_rx_tb.sv

build-uvm-rx-verilator: $(UVM_RX_BINARY)

test-uvm-rx: build-uvm-rx-verilator
	$(PYTHON) tools/run_uvm_rx.py --sim $(UVM_RX_BINARY)

$(UVM_TX_BINARY): $(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv \
		rtl/network/tx_pkg.sv uvm/ns_tx_if.sv uvm/ns_tx_uvm_pkg.sv uvm/ns_tx_sequences.svh \
		uvm/ns_tx_tests.svh uvm/ns_tx_tb.sv rtl/network/tx_command_queue.sv \
		rtl/network/tx_stream_adapter.sv rtl/network/tx_serializer.sv | check-uvm
	@mkdir -p sim/obj_uvm_tx
	$(VERILATOR) $(UVM_FLAGS) --top-module ns_tx_tb -Mdir sim/obj_uvm_tx \
		$(UVM_HOME)/src/uvm_pkg.sv rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv rtl/network/tx_pkg.sv \
		uvm/ns_tx_if.sv uvm/ns_tx_uvm_pkg.sv rtl/network/tx_command_queue.sv \
		rtl/network/tx_stream_adapter.sv rtl/network/tx_serializer.sv uvm/ns_tx_tb.sv

build-uvm-tx-verilator: $(UVM_TX_BINARY)

test-uvm-tx: build-uvm-tx-verilator
	$(PYTHON) tools/run_uvm_tx.py --sim $(UVM_TX_BINARY)

$(UVM_E2E_HEX) &: uvm/ns_e2e_smoke.s tools/build_uvm_e2e.py tools/asm2hex.py tools/elf2hex.py
	$(PYTHON) tools/build_uvm_e2e.py --outdir $(UVM_E2E_DIR)

$(UVM_E2E_BINARY): $(UVM_HOME)/src/uvm_pkg.sv $(CORE_PKGS) rtl/network/rx_pkg.sv rtl/network/tx_pkg.sv \
		uvm/ns_e2e_if.sv uvm/ns_e2e_uvm_pkg.sv uvm/ns_e2e_sequences.svh uvm/ns_e2e_tests.svh \
		uvm/ns_e2e_tb.sv sim/core_checker.sv $(PIPE_SRCS) $(TCM_SRCS) $(RX_SRCS) $(OWNERSHIP_SRCS) \
		$(FEED_SRCS) $(TX_SERIAL_SRCS) rtl/network/tx_command_queue.sv rtl/network/nettsend_mmio.sv \
		rtl/nettsend_rx_system.sv | check-uvm
	@mkdir -p $(UVM_E2E_DIR)
	$(VERILATOR) $(UVM_FLAGS) --top-module ns_e2e_tb -Mdir $(UVM_E2E_DIR) \
		$(UVM_HOME)/src/uvm_pkg.sv $(CORE_PKGS) rtl/network/rx_pkg.sv rtl/network/tx_pkg.sv \
		uvm/ns_e2e_if.sv uvm/ns_e2e_uvm_pkg.sv $(PIPE_SRCS) $(TCM_SRCS) \
		rtl/network/rx_stream_adapter.sv rtl/network/rx_frame_capture.sv $(OWNERSHIP_SRCS) \
		rtl/network/rx_feed_header.sv rtl/network/rx_feed_parser.sv rtl/network/rx_feed.sv \
		rtl/network/tx_stream_adapter.sv rtl/network/tx_serializer.sv rtl/network/tx_command_queue.sv \
		rtl/network/nettsend_mmio.sv rtl/nettsend_rx_system.sv sim/core_checker.sv uvm/ns_e2e_tb.sv

build-uvm-e2e-verilator: $(UVM_E2E_BINARY) $(UVM_E2E_HEX)

test-uvm-e2e: build-uvm-e2e-verilator
	$(PYTHON) tools/run_uvm_e2e.py --sim $(UVM_E2E_BINARY) --images $(UVM_E2E_DIR)

test-memory-models: check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_memory_models \
		-Mdir sim/obj_memory_models sim/mem_delay.sv sim/dram_model.sv sim/tb_memory_models.sv
	sim/obj_memory_models/Vtb_memory_models

lint-tcm: contract-check check-verilator
	$(VERILATOR) --lint-only --timing --assert -Wall \
		-Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-EOFNEWLINE \
		--top-module cpu_tcm $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS)

lint-pkt-v1: contract-check check-verilator
	$(VERILATOR) --lint-only --timing --assert -Wall \
		-Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-EOFNEWLINE \
		--top-module cpu_tcm -GPACKET_V1=1\'b1 $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS)

V1_ELF_DIR := sim/obj_pkt_v1
V1_ELFS := $(V1_ELF_DIR)/load.elf $(V1_ELF_DIR)/custom.elf
V1_ELF_DEPS := sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h sw/nettsend_v1.h

$(V1_ELF_DIR)/load.elf: $(V1_ELF_DEPS)
	@mkdir -p $(V1_ELF_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -DNETTSEND_PACKET_V1 sw/start.S sw/tick.c -o $@

$(V1_ELF_DIR)/custom.elf: $(V1_ELF_DEPS)
	@mkdir -p $(V1_ELF_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -DNETTSEND_PACKET_V1 -DSPOT_PKT_ISA sw/start.S sw/tick.c -o $@

test-pkt-v1: lint-pkt-v1 $(V1_ELFS)
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pkt_v1 \
		-Mdir sim/obj_pkt_v1 $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) sim/core_checker.sv sim/tb_pkt_v1.sv
	$(PYTHON) tools/test_pkt_v1.py
	$(PYTHON) tools/test_pkt_workload.py --nm "$(NM)"

test-elf: sw/tick.elf lint-tcm
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_tcm_bank \
		-Mdir sim/obj_tcm_bank rtl/memory/tcm_bank.sv sim/tb_tcm_bank.sv
	sim/obj_tcm_bank/Vtb_tcm_bank
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_elf \
		-Mdir sim/obj_elf $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) sim/core_checker.sv sim/tb_elf.sv
	$(HOST_CC) $(HOST_CFLAGS) -Werror -fsanitize=undefined -fno-sanitize-recover=undefined \
		sw/tick.c -o sim/obj_elf/tick_sanitized
	$(PYTHON) -m unittest discover -s tests -p 'test_elf2hex.py' -v
	$(PYTHON) tools/test_elf.py --nm "$(NM)"

fixtures: sw/frame_data.h

sw/frame_data.h: tests/fixtures/build_frame.py
	$(PYTHON) tests/fixtures/build_frame.py

check: sw/frame_data.h sw/tick_host
	$(PYTHON) tests/fixtures/build_frame.py --check
	./sw/tick_host

host: sw/tick_host
sw/tick_host: sw/tick.c sw/pkt.h sw/frame_data.h sw/nettsend_v1.h
	$(HOST_CC) $(HOST_CFLAGS) sw/tick.c -o $@

riscv: sw/tick.elf sw/tick.bin sw/tick_pkt.elf
sw/tick.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h sw/nettsend_v1.h
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
sw/tick_pkt.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h sw/nettsend_v1.h
	$(CC) $(RV_CFLAGS) -DSPOT_PKT_ISA $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
sw/tick.bin: sw/tick.elf
	$(OBJCOPY) -O binary $< $@

asm: $(ASM_HEX)
tests/mmio/%.hex: tests/mmio/%.s tools/asm2hex.py
	$(PYTHON) tools/asm2hex.py $< -o $@

tests/asm/%.hex: tests/asm/%.s tools/asm2hex.py
	$(PYTHON) tools/asm2hex.py $< -o $@

# ---- Smoke test (pipeline only, no caches) ----
sim: fixtures check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_top \
		-Mdir sim/obj \
		-Irtl -Irtl/pkg \
		$(CORE_PKGS) $(PIPE_SRCS) \
		sim/pkt_axis_feeder.sv sim/tb_top.sv
	sim/obj/Vtb_top

# ---- Pipeline random-latency suite ----
test-pipeline: asm check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pipeline \
		-Mdir sim/obj_pipeline \
		-Irtl -Irtl/pkg \
		$(CORE_PKGS) $(PIPE_SRCS) \
		sim/mem_delay.sv sim/core_checker.sv sim/tb_pipeline.sv
	@mkdir -p sim/obj_pipeline
	@set -eu; for prog in $(ASM_HEX); do \
	  for seed in $(PIPELINE_SEEDS); do \
	    echo "== pipeline $$prog seed=$$seed =="; \
	    sim/obj_pipeline/Vtb_pipeline +PROG=$$prog +SEED=$$seed +TRACE=sim/obj_pipeline/dut.csv +TIMEOUT=$(PIPELINE_TIMEOUT); \
	    $(PYTHON) tools/rv32i_iss.py --mem $$prog --pkt tests/fixtures/add_order.bin \
	      --pkt tests/fixtures/add_order2.bin --trace sim/obj_pipeline/iss.csv --max-inst 2000 \
	      --csr-events sim/obj_pipeline/csr.csv --compare sim/obj_pipeline/dut.csv || exit 1; \
	  done; \
	done
	@echo "PASS test-pipeline"

# ---- Adapter tests ----
test-icache: asm check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_icache_adapter \
		-Mdir sim/obj_icache \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) \
		$(CACHE_RTL)/memory/cache_ro_dm_prf_nb.sv \
		$(CACHE_RTL)/memory/cache_arbiter.sv \
		$(CACHE_RTL)/memory/cache_adapter_nb.sv \
		rtl/memory/icache_adapter.sv \
		sim/dram_model.sv sim/tb_icache_adapter.sv
	sim/obj_icache/Vtb_icache_adapter +PROG=tests/asm/alu_fwd.hex +SEED=7

test-dcache: check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_dcache_adapter \
		-Mdir sim/obj_dcache \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) \
		$(CACHE_RTL)/memory/cache_nb_npp_4a.sv \
		$(CACHE_RTL)/memory/cache_arbiter.sv \
		$(CACHE_RTL)/memory/cache_adapter_nb.sv \
		rtl/memory/dcache_adapter.sv \
		sim/dram_model.sv sim/tb_dcache_adapter.sv
	sim/obj_dcache/Vtb_dcache_adapter +SEED=3

# ---- Full integration ----
test-integration: asm $(MMIO_HEX) check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_cache_integration \
		-Mdir sim/obj_integration \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) \
		$(PIPE_SRCS) $(MEM_SRCS) \
		sim/dram_model.sv sim/core_checker.sv sim/tb_cache_integration.sv
	@mkdir -p sim/obj_integration
	@set -eu; for prog in $(ASM_HEX); do \
	  for seed in $(INTEGRATION_SEEDS); do \
	    echo "== integration $$prog seed=$$seed =="; \
	    sim/obj_integration/Vtb_cache_integration +PROG=$$prog +SEED=$$seed \
	      +TRACE=sim/obj_integration/dut.csv +TIMEOUT=$(INTEGRATION_TIMEOUT); \
	    $(PYTHON) tools/rv32i_iss.py --mem $$prog --pkt tests/fixtures/add_order.bin \
	      --pkt tests/fixtures/add_order2.bin --trace sim/obj_integration/iss.csv --max-inst 5000 \
	      --csr-events sim/obj_integration/csr.csv --compare sim/obj_integration/dut.csv || exit 1; \
	  done; \
	done
	sim/obj_integration/Vtb_cache_integration +PROG=tests/mmio/read.hex +EXPECT_MMIO=40000ffc +EXPECT_PREFIX=2
	sim/obj_integration/Vtb_cache_integration +PROG=tests/mmio/write.hex +EXPECT_MMIO=40000000 +EXPECT_PREFIX=1
	sim/obj_integration/Vtb_cache_integration +PROG=tests/mmio/fetch.hex +EXPECT_MMIO=40000000 +EXPECT_PREFIX=2
	@echo "PASS test-integration"

lint-ownership: contract-check check-verilator
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
		--top-module packet_ownership rtl/pkg/nettsend_v1_pkg.sv $(OWNERSHIP_SRCS)

test-ownership: lint-ownership $(V1_ELFS)
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_packet_ownership -Mdir sim/obj_ownership \
		rtl/pkg/nettsend_v1_pkg.sv $(OWNERSHIP_SRCS) sim/tb_packet_ownership.sv
	@set -eu; for seed in 2 5 9 16; do sim/obj_ownership/Vtb_packet_ownership +SEED=$$seed; done
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_packet_ownership -GSLOT_COUNT=3 -GDESC_DEPTH=5 \
		-Mdir sim/obj_ownership_odd rtl/pkg/nettsend_v1_pkg.sv $(OWNERSHIP_SRCS) sim/tb_packet_ownership.sv
	@set -eu; for seed in 2 5 9 16; do sim/obj_ownership_odd/Vtb_packet_ownership +SEED=$$seed; done
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_packet_ownership -GNEAR_WRAP=1\'b1 \
		-Mdir sim/obj_ownership_wrap rtl/pkg/nettsend_v1_pkg.sv $(OWNERSHIP_SRCS) sim/tb_packet_ownership.sv
	sim/obj_ownership_wrap/Vtb_packet_ownership
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_owned_workload -Mdir sim/obj_owned \
		$(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) $(OWNERSHIP_SRCS) sim/core_checker.sv sim/tb_owned_workload.sv
	$(PYTHON) tools/test_pkt_workload.py --owned --nm "$(NM)"

lint-rx: lint-ownership
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
		--top-module rx_feed rtl/pkg/nettsend_v1_pkg.sv $(RX_SRCS) $(OWNERSHIP_SRCS) $(FEED_SRCS)

RX_FEED_WIDTHS ?= 4 16 64
RX_FEED_SEEDS ?= 2 5 9 16

test-rx: lint-rx test-rx-feed
	@set -eu; for width in 4 16 64; do \
	  dir=sim/obj_rx/bytes_$$width; mkdir -p $$dir; \
	  $(VERILATOR) --binary --timing --assert -j 1 --timescale 1ns/1ps -Wall \
	    -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-BLKSEQ \
	    --top-module tb_rx_capture -GDATA_BYTES=$$width \
	    -Mdir $$dir rtl/pkg/nettsend_v1_pkg.sv $(RX_SRCS) $(OWNERSHIP_SRCS) sim/tb_rx_capture.sv; \
	  for seed in 2 5 9 16; do $$dir/Vtb_rx_capture +SEED=$$seed; done; \
	done

test-rx-feed: lint-rx
	@set -eu; for width in $(RX_FEED_WIDTHS); do \
	  depth=16; if [ $$width = 4 ]; then depth=5; fi; \
	  dir=sim/obj_rx_feed/bytes_$$width; mkdir -p $$dir; \
	  $(VERILATOR) --binary --timing --assert -j 1 --timescale 1ns/1ps -Wall \
	    -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ \
	    --top-module tb_rx_feed -GDATA_BYTES=$$width -GDESC_DEPTH=$$depth -Mdir $$dir \
	    rtl/pkg/nettsend_v1_pkg.sv $(RX_SRCS) $(OWNERSHIP_SRCS) $(FEED_SRCS) sim/tb_rx_feed.sv; \
	  $(PYTHON) tools/test_rx_feed.py --sim $$dir/Vtb_rx_feed --depth $$depth --seeds $(RX_FEED_SEEDS); \
	done
	@mkdir -p sim/obj_rx_feed/epoch
	$(VERILATOR) --binary --timing --assert -j 1 --timescale 1ns/1ps -Wall \
		-Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ --top-module tb_rx_feed -GNEAR_EPOCH=1\'b1 \
		-Mdir sim/obj_rx_feed/epoch rtl/pkg/nettsend_v1_pkg.sv $(RX_SRCS) $(OWNERSHIP_SRCS) $(FEED_SRCS) sim/tb_rx_feed.sv
	$(PYTHON) tools/test_rx_feed.py --sim sim/obj_rx_feed/epoch/Vtb_rx_feed --depth 16 --seeds 2 --near-epoch

RX_SYSTEM_DIR := sim/obj_rx_system
RX_SYSTEM_ELFS := $(RX_SYSTEM_DIR)/load.elf $(RX_SYSTEM_DIR)/custom.elf
RX_SYSTEM_DEPS := sw/rx_replay.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h sw/nettsend_v1.h
RX_SYSTEM_SEEDS ?= 2 5 9

$(RX_SYSTEM_DIR)/load.elf: $(RX_SYSTEM_DEPS)
	@mkdir -p $(RX_SYSTEM_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -Werror -DNETTSEND_PACKET_V1 -DNETTSEND_ENABLE_SEND sw/start.S sw/rx_replay.c -o $@

$(RX_SYSTEM_DIR)/custom.elf: $(RX_SYSTEM_DEPS)
	@mkdir -p $(RX_SYSTEM_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -Werror -DNETTSEND_PACKET_V1 -DNETTSEND_ENABLE_SEND -DSPOT_PKT_ISA sw/start.S sw/rx_replay.c -o $@

lint-rx-system: contract-check check-verilator
	$(VERILATOR) --lint-only --timing --assert -Wall \
		-Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-EOFNEWLINE \
		--top-module nettsend_rx_system $(RX_SYSTEM_SRCS)

$(RX_SYSTEM_DIR)/Vtb_rx_system: $(RX_SYSTEM_SRCS) sim/core_checker.sv sim/tb_rx_system.sv | check-verilator
	@mkdir -p $(RX_SYSTEM_DIR)
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_rx_system -Mdir $(RX_SYSTEM_DIR) \
		$(RX_SYSTEM_SRCS) sim/core_checker.sv sim/tb_rx_system.sv

test-rx-system: lint-rx-system $(RX_SYSTEM_ELFS) $(RX_SYSTEM_DIR)/Vtb_rx_system
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_nettsend_mmio -Mdir $(RX_SYSTEM_DIR)/mmio \
		rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv rtl/network/nettsend_mmio.sv sim/tb_nettsend_mmio.sv
	$(RX_SYSTEM_DIR)/mmio/Vtb_nettsend_mmio
	$(PYTHON) tools/test_rx_system.py --nm "$(NM)" --seeds $(RX_SYSTEM_SEEDS)

TX_TEST_DIR := sim/obj_tx
test-tx: lint-rx-system
	@set -eu; for depth in 8 3; do \
	  dir=$(TX_TEST_DIR)/depth_$$depth; mkdir -p $$dir; \
	  $(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_tx_command_queue -GDEPTH=$$depth -Mdir $$dir \
	    rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv rtl/network/tx_command_queue.sv sim/tb_tx_command_queue.sv; \
	  for seed in 2 5 9 16; do $$dir/Vtb_tx_command_queue +SEED=$$seed; done; \
	done
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_tx_command_queue -GNEAR_ID=1\'b1 \
		-Mdir $(TX_TEST_DIR)/near_id rtl/pkg/nettsend_v1_pkg.sv rtl/network/rx_pkg.sv \
		rtl/network/tx_command_queue.sv sim/tb_tx_command_queue.sv
	$(TX_TEST_DIR)/near_id/Vtb_tx_command_queue
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pkt_v1 -GENABLE_SEND=1\'b1 -Mdir $(TX_TEST_DIR) \
		$(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) sim/core_checker.sv sim/tb_pkt_v1.sv
	$(PYTHON) tools/test_send_core.py

TX_SERIAL_TEST_DIR := sim/obj_tx_serializer
TX_SERIAL_WIDTHS ?= 4 7 16 64 128
test-tx-serializer: lint-rx-system
	@set -eu; for width in $(TX_SERIAL_WIDTHS); do \
	  alt=0; options=; \
	  if [ $$width = 7 ] || [ $$width = 64 ]; then alt=1; options=--alternate; fi; \
	  dir=$(TX_SERIAL_TEST_DIR)/bytes_$$width; mkdir -p $$dir; \
	  $(VERILATOR) --binary --timing --assert -j 1 --timescale 1ns/1ps -Wall \
	    -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ \
	    --top-module tb_tx_serializer -GDATA_BYTES=$$width -GALT_NETWORK=1\'b$$alt -Mdir $$dir \
	    rtl/pkg/nettsend_v1_pkg.sv $(TX_SERIAL_SRCS) sim/tb_tx_serializer.sv; \
	  $(PYTHON) tools/test_tx_serializer.py --sim $$dir/Vtb_tx_serializer --width $$width $$options; \
	done

REPLAY_DIR := sim/obj_replay
REPLAY_ELFS := $(REPLAY_DIR)/load.elf $(REPLAY_DIR)/custom.elf
REPLAY_FLAGS := -DNETTSEND_PACKET_V1 -DNETTSEND_ENABLE_SEND -DNETTSEND_REPLAY_MAX_MESSAGES=384

$(REPLAY_DIR)/load.elf: $(RX_SYSTEM_DEPS)
	@mkdir -p $(REPLAY_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -Werror $(REPLAY_FLAGS) sw/start.S sw/rx_replay.c -o $@

$(REPLAY_DIR)/custom.elf: $(RX_SYSTEM_DEPS)
	@mkdir -p $(REPLAY_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -Werror $(REPLAY_FLAGS) -DSPOT_PKT_ISA sw/start.S sw/rx_replay.c -o $@

test-e2e: test-rx-system $(REPLAY_ELFS)
	$(PYTHON) tools/bench_replay.py --nm "$(NM)" --smoke

bench-replay: lint-rx-system $(REPLAY_ELFS) $(RX_SYSTEM_DIR)/Vtb_rx_system
	$(PYTHON) tools/bench_replay.py --nm "$(NM)" --verilator "$(VERILATOR)" --cc "$(CC)"

# Legacy full-frame AXI/cache benchmark from main.
BENCH_DIR := sim/obj_bench
BENCH_DEPS := sw/tick_bench.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h sw/nettsend_v1.h
BENCH_SEEDS ?= $(INTEGRATION_SEEDS)

$(BENCH_DIR)/host: $(BENCH_DEPS)
	@mkdir -p $(BENCH_DIR)
	$(HOST_CC) $(HOST_CFLAGS) sw/tick_bench.c -o $@

$(BENCH_DIR)/load.elf: $(BENCH_DEPS)
	@mkdir -p $(BENCH_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) sw/start.S sw/tick_bench.c -o $@

$(BENCH_DIR)/custom.elf: $(BENCH_DEPS)
	@mkdir -p $(BENCH_DIR)
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) -DSPOT_PKT_ISA sw/start.S sw/tick_bench.c -o $@

$(BENCH_DIR)/%.hex: $(BENCH_DIR)/%.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@

bench: $(BENCH_DIR)/host $(BENCH_DIR)/load.hex $(BENCH_DIR)/custom.hex check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_bench \
		-Mdir $(BENCH_DIR) $(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) \
		$(PIPE_SRCS) $(MEM_SRCS) sim/dram_model.sv sim/core_checker.sv sim/pkt_axis_feeder.sv sim/tb_bench.sv
	$(PYTHON) tools/run_bench.py --nm "$(NM)" --seeds $(BENCH_SEEDS)

test: test-build test-contract test-memory-models test-core-contract test-pkt-exec test-nettsend-mmio test-elf test-pkt-v1 test-ownership test-rx test-e2e test-tx test-tx-serializer sim test-pipeline test-icache test-dcache test-integration bench
	@echo "PASS all NettSend tests"

clean:
	rm -f sw/tick_host sw/tick.elf sw/tick.bin sw/tick_pkt.elf
	rm -f tests/asm/*.hex tests/mmio/*.hex
	rm -rf sim/obj sim/obj_pipeline sim/obj_icache sim/obj_dcache sim/obj_integration \
		sim/obj_contract sim/obj_memory_models sim/obj_core_contract sim/obj_core_rollover sim/obj_tcm_bank sim/obj_elf sim/obj_pkt_v1 sim/obj_bench \
		sim/obj_ownership sim/obj_ownership_odd sim/obj_ownership_wrap sim/obj_owned sim/obj_rx sim/obj_rx_feed \
		sim/obj_pkt_exec sim/obj_nettsend_mmio sim/obj_uvm_verilator sim/obj_uvm_verilator_rollover \
		sim/obj_uvm_cases sim/obj_uvm sim/obj_uvm_sequences sim/obj_uvm_ownership sim/obj_uvm_rx sim/obj_uvm_tx sim/obj_uvm_e2e \
		$(RX_SYSTEM_DIR) $(TX_TEST_DIR) $(TX_SERIAL_TEST_DIR) $(REPLAY_DIR)

include fpga/u55c/build.mk
include fpga/nettsend-cmac/build.mk
