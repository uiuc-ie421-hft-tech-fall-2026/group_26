# NettSend host + RTL build
ROOT := $(abspath .)
# Override with `make OOO=/path/to/mp_ooo ...` for another checkout layout.
OOO ?= $(abspath ../archive/OOO_core/mp_ooo)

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
VERILATOR ?= verilator
PYTHON ?= python3
PIPELINE_SEEDS ?= 1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67
INTEGRATION_SEEDS ?= 1 2 3 5 7 11 13 17 19 23
PIPELINE_TIMEOUT ?= 30000
INTEGRATION_TIMEOUT ?= 100000
BENCH_REPORT ?= docs/latency_results.md
BENCH_DIR := sim/obj_bench
BENCH_FRAMES := tests/fixtures/frames.bin
BENCH_SW := sw/bench_tick.c sw/pkt.h sw/frame_data.h sw/nettsend_v1.h $(BENCH_DIR)/bench_frames.h

RV_CFLAGS := -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 \
	-ffreestanding -fno-builtin -fno-stack-protector -msmall-data-limit=0 -Isw
RV_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,--no-relax,-T,sw/link.ld
BENCH_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,--no-relax,-T,sw/bench_link.ld
BENCH_CFLAGS := -DNETTSEND_CACHED_BENCH -I$(BENCH_DIR)
HOST_CFLAGS := -O2 -Wall -Wextra -std=c11 -DHOST_BUILD -Isw

# Packages first
PKG_SRCS := \
	$(OOO)/rtl/pkg/params.sv \
	$(OOO)/rtl/pkg/cache_types.sv \
	$(OOO)/rtl/pkg/rv32im_types.sv \
	rtl/pkg/nettsend_v1_pkg.sv \
	rtl/pkg/types.sv

HELPER_SRCS := \
	$(OOO)/rtl/helpers/dp_ff_array.sv \
	$(OOO)/rtl/helpers/dp_ff_array_rwr.sv \
	$(OOO)/rtl/helpers/dp_ff_array_rwr2.sv \
	$(OOO)/rtl/helpers/dp_ff_valid_array.sv \
	$(OOO)/rtl/helpers/dp_ff_inflight_array.sv

CACHE_SRCS := \
	$(OOO)/rtl/memory/cache_ro_dm_prf_nb.sv \
	$(OOO)/rtl/memory/cache_nb_npp_4a.sv \
	$(OOO)/rtl/memory/cache_arbiter.sv \
	$(OOO)/rtl/memory/cache_adapter_nb.sv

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

.PHONY: all tools fixtures check host riscv fpga-images asm sim check-verilator check-cache \
	contract contract-check test-contract test-build test-memory-models test-core-contract lint-core \
	test-pipeline test-icache test-dcache test-integration lint-tcm lint-pkt-v1 test-elf test-pkt-v1 bench test clean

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
	@test -f "$(OOO)/rtl/pkg/params.sv" || { echo "missing cache sources at $(OOO); set OOO=/path/to/mp_ooo"; exit 1; }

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

test-pkt-v1: lint-pkt-v1
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pkt_v1 \
		-Mdir sim/obj_pkt_v1 $(CORE_PKGS) $(PIPE_SRCS) $(TCM_SRCS) sim/core_checker.sv sim/tb_pkt_v1.sv
	$(PYTHON) tools/test_pkt_v1.py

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

fpga-images: sw/tick.elf
	@mkdir -p build/fpga
	$(PYTHON) tools/elf2hex.py $< --itcm build/fpga/itcm.hex --dtcm build/fpga/dtcm.hex \
		--packet tests/fixtures/add_order.bin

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
		$(OOO)/rtl/memory/cache_ro_dm_prf_nb.sv \
		$(OOO)/rtl/memory/cache_arbiter.sv \
		$(OOO)/rtl/memory/cache_adapter_nb.sv \
		rtl/memory/icache_adapter.sv \
		sim/dram_model.sv sim/tb_icache_adapter.sv
	sim/obj_icache/Vtb_icache_adapter +PROG=tests/asm/alu_fwd.hex +SEED=7

test-dcache: check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_dcache_adapter \
		-Mdir sim/obj_dcache \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) \
		$(OOO)/rtl/memory/cache_nb_npp_4a.sv \
		$(OOO)/rtl/memory/cache_arbiter.sv \
		$(OOO)/rtl/memory/cache_adapter_nb.sv \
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

# ---- Three-layer cached latency benchmark ----
$(BENCH_DIR)/bench_frames.h: tests/fixtures/build_bench_frames.py tests/fixtures/build_frame.py $(BENCH_FRAMES)
	@mkdir -p $(BENCH_DIR)
	$(PYTHON) $< --check --header $@

$(BENCH_DIR)/tick_host: $(BENCH_SW)
	$(HOST_CC) $(HOST_CFLAGS) $(BENCH_CFLAGS) $< -o $@

$(BENCH_DIR)/tick.elf: $(BENCH_SW) sw/start.S sw/bench_link.ld
	$(CC) $(RV_CFLAGS) $(BENCH_CFLAGS) $(BENCH_LDFLAGS) sw/start.S $< -o $@

$(BENCH_DIR)/tick_pkt.elf: $(BENCH_SW) sw/start.S sw/bench_link.ld
	$(CC) $(RV_CFLAGS) $(BENCH_CFLAGS) -DSPOT_PKT_ISA $(BENCH_LDFLAGS) sw/start.S $< -o $@

$(BENCH_DIR)/%.hex: $(BENCH_DIR)/%.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@

bench: $(BENCH_DIR)/tick.hex $(BENCH_DIR)/tick_pkt.hex $(BENCH_DIR)/tick_host check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_bench \
		-Mdir $(BENCH_DIR) -Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) $(PIPE_SRCS) $(MEM_SRCS) \
		sim/dram_model.sv sim/core_checker.sv sim/pkt_axis_feeder.sv sim/tb_bench.sv
	$(BENCH_DIR)/tick_host > $(BENCH_DIR)/host.txt
	@set -eu; for seed in 1 2 3 5 7 11 13 17 19 23; do \
	  $(BENCH_DIR)/Vtb_bench +PROG=$(BENCH_DIR)/tick.hex +SEED=$$seed +USE_PKT=0 \
	    +CSR_EVENTS=$(BENCH_DIR)/csr_l2.csv +TRACE=$(BENCH_DIR)/dut_l2.csv \
	    +STATS=$(BENCH_DIR)/stats_l2_$$seed.csv; \
	  $(BENCH_DIR)/Vtb_bench +PROG=$(BENCH_DIR)/tick_pkt.hex +SEED=$$seed +USE_PKT=1 \
	    +CSR_EVENTS=$(BENCH_DIR)/csr_l3.csv +TRACE=$(BENCH_DIR)/dut_l3.csv \
	    +STATS=$(BENCH_DIR)/stats_l3_$$seed.csv +FRAMES=$(BENCH_FRAMES); \
	done
	$(PYTHON) tools/rv32i_iss.py --mem $(BENCH_DIR)/tick.hex --max-inst 50000 \
		--csr-events $(BENCH_DIR)/csr_l2.csv --trace $(BENCH_DIR)/iss_l2.csv --compare $(BENCH_DIR)/dut_l2.csv
	$(PYTHON) tools/rv32i_iss.py --mem $(BENCH_DIR)/tick_pkt.hex --frames $(BENCH_FRAMES) --max-inst 50000 \
		--csr-events $(BENCH_DIR)/csr_l3.csv --trace $(BENCH_DIR)/iss_l3.csv --compare $(BENCH_DIR)/dut_l3.csv
	$(PYTHON) tools/latency_report.py --host $(BENCH_DIR)/host.txt \
		--l2 '$(BENCH_DIR)/stats_l2_*.csv' --l3 '$(BENCH_DIR)/stats_l3_*.csv' --out "$(BENCH_REPORT)"
	@echo "PASS bench"

test: test-build test-contract test-memory-models test-core-contract test-elf test-pkt-v1 sim test-pipeline test-icache test-dcache test-integration bench
	@echo "PASS all NettSend tests"

clean:
	rm -f sw/tick_host sw/tick.elf sw/tick.bin sw/tick_pkt.elf
	rm -f build/fpga/itcm.hex build/fpga/dtcm.hex
	rm -f tests/asm/*.hex tests/mmio/*.hex
	rm -rf sim/obj sim/obj_pipeline sim/obj_icache sim/obj_dcache sim/obj_integration \
		sim/obj_contract sim/obj_memory_models sim/obj_core_contract sim/obj_core_rollover sim/obj_tcm_bank sim/obj_elf sim/obj_pkt_v1 $(BENCH_DIR)
