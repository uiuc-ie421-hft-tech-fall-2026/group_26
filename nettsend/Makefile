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
OBJDUMP := $(LLVM_PREFIX)/bin/llvm-objdump
NM := $(LLVM_PREFIX)/bin/llvm-nm
else
CC := clang
OBJCOPY := llvm-objcopy
OBJDUMP := llvm-objdump
NM := llvm-nm
endif

ifneq ($(LLD_PREFIX),)
LD_PATH := $(LLD_PREFIX)/bin/ld.lld
else
LD_PATH := ld.lld
endif

HOST_CC ?= clang
VERILATOR ?= $(if $(wildcard $(ROOT)/.tools/verilator-install/bin/verilator),$(ROOT)/.tools/verilator-install/bin/verilator,verilator)
UVM_HOME ?= $(ROOT)/.tools/uvm-verilator
export PERL5LIB := $(ROOT)/.tools/perl5:$(PERL5LIB)
PYTHON ?= python3
PIPELINE_SEEDS ?= 1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67
INTEGRATION_SEEDS ?= 1 2 3 5 7 11 13 17 19 23
PIPELINE_TIMEOUT ?= 30000
INTEGRATION_TIMEOUT ?= 100000

RV_CFLAGS := -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 \
	-ffreestanding -fno-builtin -fno-stack-protector -Isw
RV_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,-T,sw/link.ld
RV_LDFLAGS_TCM := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,-T,sw/link_tcm.ld
HOST_CFLAGS := -O2 -Wall -Wextra -std=c11 -DHOST_BUILD -Isw

# Cache-map regions for elf2hex range checks
CACHE_REGIONS := \
	--region ram:0xaaaaa000:0xd000 \
	--region rx_frames:0xaaaad000:0x1000 \
	--region mailbox:0xaaaae000:0x1000
TCM_REGIONS := \
	--region itcm:0xaaaaa000:0x4000 \
	--region dtcm:0xaaaae000:0x4000 \
	--region rx_frames:0xaaab2000:0x1000 \
	--region mailbox:0xaaab3000:0x400 \
	--region stack_res:0xaaab3400:0x2c00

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
	rtl/regfile.sv \
	rtl/cpu_pipeline.sv

UVM_SRCS := \
	$(UVM_HOME)/src/uvm_pkg.sv \
	rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
	rtl/regfile.sv rtl/cpu_pipeline.sv sim/core_checker.sv \
	uvm/ns_cpu_if.sv uvm/ns_cpu_uvm_pkg.sv uvm/ns_cpu_tb.sv

UVM_VL_FLAGS := --timing --assert --coverage-user --top-module ns_cpu_tb \
	-Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	+define+UVM_NO_DPI +incdir+$(UVM_HOME)/src +incdir+uvm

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

.PHONY: all tools fixtures check host riscv asm sim check-verilator check-cache \
	contract contract-check test-contract test-build test-host test-memory-models test-core-contract lint-core \
	test-pipeline test-icache test-dcache test-integration bench test \
	check-uvm build-uvm-verilator build-uvm-verilator-rollover test-uvm-smoke test-uvm-sequences test-uvm-suite clean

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

test-host: fixtures host
	$(PYTHON) -m unittest discover -s tests -p 'test_tick_host.py' -v

lint-core: contract-check check-verilator
	$(VERILATOR) --lint-only --timing --assert -Wall \
		-Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-EOFNEWLINE \
		--top-module cpu_pipeline rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv

check-uvm: check-verilator
	@test -f "$(UVM_HOME)/src/uvm_pkg.sv" || { echo "missing UVM library: $(UVM_HOME)"; exit 1; }
	$(VERILATOR) --lint-only $(UVM_VL_FLAGS) $(UVM_SRCS)

sim/obj_uvm_verilator/Vns_cpu_tb: Makefile $(UVM_SRCS) uvm/ns_cpu_coverage.svh uvm/ns_cpu_effect_scoreboard.svh uvm/ns_cpu_sequences.svh uvm/ns_cpu_tests.svh | check-verilator
	$(VERILATOR) --binary $(UVM_VL_FLAGS) -j 8 -Mdir sim/obj_uvm_verilator $(UVM_SRCS)

build-uvm-verilator: sim/obj_uvm_verilator/Vns_cpu_tb

sim/obj_uvm_verilator_rollover/Vns_cpu_tb: Makefile $(UVM_SRCS) uvm/ns_cpu_coverage.svh uvm/ns_cpu_effect_scoreboard.svh uvm/ns_cpu_sequences.svh uvm/ns_cpu_tests.svh | check-verilator
	$(VERILATOR) --binary $(UVM_VL_FLAGS) -j 8 \
		-GCYCLE_RESET_VALUE=64\'h00000000fffffff0 -GINSTRET_RESET_VALUE=64\'h00000000fffffffc \
		-Mdir sim/obj_uvm_verilator_rollover $(UVM_SRCS)

build-uvm-verilator-rollover: sim/obj_uvm_verilator_rollover/Vns_cpu_tb

test-uvm-smoke: build-uvm-verilator
	$(PYTHON) tools/run_uvm_verilator.py

test-uvm-sequences: build-uvm-verilator
	$(PYTHON) tools/run_uvm_sequences.py

test-uvm-suite:
	$(PYTHON) tools/run_uvm_suite.py --run
	$(PYTHON) tools/run_uvm_sequences.py

test-core-contract: contract-check check-verilator lint-core
	$(PYTHON) -m unittest discover -s tests -p 'test_iss.py' -v
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_core_contract \
		-Mdir sim/obj_core_contract rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
		rtl/regfile.sv rtl/cpu_pipeline.sv sim/mem_delay.sv sim/core_checker.sv sim/tb_core_contract.sv
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_core_contract \
		-GCYCLE_RESET_VALUE=64\'h00000000fffffff0 -GINSTRET_RESET_VALUE=64\'h00000000fffffffc \
		-Mdir sim/obj_core_rollover rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv \
		rtl/regfile.sv rtl/cpu_pipeline.sv sim/mem_delay.sv sim/core_checker.sv sim/tb_core_contract.sv
	$(PYTHON) tools/test_core_contract.py

test-memory-models: check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_memory_models \
		-Mdir sim/obj_memory_models sim/mem_delay.sv sim/dram_model.sv sim/tb_memory_models.sv
	sim/obj_memory_models/Vtb_memory_models

fixtures: sw/frame_data.h

sw/frame_data.h: tests/fixtures/build_frame.py
	$(PYTHON) tests/fixtures/build_frame.py

check: sw/frame_data.h sw/tick_host
	$(PYTHON) tests/fixtures/build_frame.py --check
	./sw/tick_host

host: sw/tick_host
sw/tick_host: sw/tick.c sw/pkt.h sw/frame_data.h
	$(HOST_CC) $(HOST_CFLAGS) sw/tick.c -o $@

riscv: sw/tick.elf sw/tick.bin sw/tick_pkt.elf sw/tick_tcm.elf sw/tick_pkt_tcm.elf \
	sw/tick.hex sw/tick_pkt.hex sw/tick_tcm.hex
sw/tick.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
	$(PYTHON) tools/check_disasm.py $@ --objdump $(OBJDUMP) --nm $(NM) --require-rx
sw/tick_pkt.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) -DSPOT_PKT_ISA $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
	$(PYTHON) tools/check_disasm.py $@ --objdump $(OBJDUMP) --nm $(NM)
sw/tick_tcm.elf: sw/tick.c sw/start.S sw/link_tcm.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS_TCM) sw/start.S sw/tick.c -o $@
	$(PYTHON) tools/check_disasm.py $@ --objdump $(OBJDUMP) --nm $(NM) --require-rx
	$(NM) $@ > sw/tick_tcm.map.txt
sw/tick_pkt_tcm.elf: sw/tick.c sw/start.S sw/link_tcm.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) -DSPOT_PKT_ISA $(RV_LDFLAGS_TCM) sw/start.S sw/tick.c -o $@
	$(PYTHON) tools/check_disasm.py $@ --objdump $(OBJDUMP) --nm $(NM)
sw/tick.bin: sw/tick.elf
	$(OBJCOPY) -O binary $< $@
sw/tick.hex: sw/tick.elf tools/elf2hex.py tests/fixtures/frames.bin
	$(PYTHON) tools/elf2hex.py $< -o $@ $(CACHE_REGIONS) \
		--frames tests/fixtures/frames.bin --rx-addr 0xaaaad000
sw/tick_pkt.hex: sw/tick_pkt.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@ $(CACHE_REGIONS)
sw/tick_tcm.hex: sw/tick_tcm.elf tools/elf2hex.py tests/fixtures/frames.bin
	$(PYTHON) tools/elf2hex.py $< -o $@ $(TCM_REGIONS) --split \
		--frames tests/fixtures/frames.bin --rx-addr 0xaaab2000
sw/tick_pkt_tcm.hex: sw/tick_pkt_tcm.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@ $(TCM_REGIONS) --split

asm: $(ASM_HEX)
tests/asm/%.hex: tests/asm/%.s tools/asm2hex.py
	$(PYTHON) tools/asm2hex.py $< -o $@

# ---- Smoke test (pipeline only, no caches) ----
sim: fixtures check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_top \
		-Mdir sim/obj \
		-Irtl -Irtl/pkg \
		rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv \
		sim/pkt_axis_feeder.sv sim/tb_top.sv
	sim/obj/Vtb_top

# ---- Pipeline random-latency suite ----
test-pipeline: asm check-verilator
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pipeline \
		-Mdir sim/obj_pipeline \
		-Irtl -Irtl/pkg \
		rtl/pkg/nettsend_v1_pkg.sv rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv \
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
test-integration: asm check-verilator check-cache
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
	@echo "PASS test-integration"

# ---- Three-layer latency bench (cache hierarchy) ----
bench: fixtures riscv sw/tick.hex sw/tick_pkt.hex host check-verilator check-cache
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_bench \
		-Mdir sim/obj_bench \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) \
		$(PIPE_SRCS) $(MEM_SRCS) \
		sim/dram_model.sv sim/pkt_axis_feeder.sv sim/core_checker.sv sim/tb_bench.sv
	@mkdir -p sim/obj_bench
	@./sw/tick_host > sim/obj_bench/host.txt
	@set -eu; for seed in 1 2 3 5 7 11 13 17 19 23; do \
	  echo "== bench tick.elf (loads) seed=$$seed =="; \
	  sim/obj_bench/Vtb_bench +PROG=sw/tick.hex +SEED=$$seed +USE_PKT=0 \
	    +STATS=sim/obj_bench/stats_l2_$$seed.csv +TRACE=sim/obj_bench/dut_l2.csv \
	    +CSR_EVENTS=sim/obj_bench/csr_l2.csv \
	    +TIMEOUT=500000; \
	  echo "== bench tick_pkt.elf seed=$$seed =="; \
	  sim/obj_bench/Vtb_bench +PROG=sw/tick_pkt.hex +SEED=$$seed +USE_PKT=1 \
	    +FRAMES=tests/fixtures/frames.bin \
	    +STATS=sim/obj_bench/stats_l3_$$seed.csv +TRACE=sim/obj_bench/dut_l3.csv \
	    +CSR_EVENTS=sim/obj_bench/csr_l3.csv \
	    +TIMEOUT=500000; \
	done
	$(PYTHON) tools/rv32i_iss.py --mem sw/tick.hex --base 0xaaaaa000 --max-inst 50000 \
	  --csr-events sim/obj_bench/csr_l2.csv \
	  --trace sim/obj_bench/iss_l2.csv --compare sim/obj_bench/dut_l2.csv
	$(PYTHON) tools/rv32i_iss.py --mem sw/tick_pkt.hex --base 0xaaaaa000 \
	  --frames tests/fixtures/frames.bin --max-inst 50000 \
	  --csr-events sim/obj_bench/csr_l3.csv \
	  --trace sim/obj_bench/iss_l3.csv --compare sim/obj_bench/dut_l3.csv
	$(PYTHON) tools/latency_report.py \
	  --host sim/obj_bench/host.txt \
	  --l2 'sim/obj_bench/stats_l2_*.csv' \
	  --l3 'sim/obj_bench/stats_l3_*.csv' \
	  --out docs/latency_results.md
	@echo "PASS bench"

test: test-build test-host test-contract test-memory-models test-core-contract lint-core sim \
	test-pipeline test-icache test-dcache test-integration bench
	@echo "PASS all NettSend tests"

clean:
	rm -f sw/tick_host sw/tick.elf sw/tick.bin sw/tick_pkt.elf sw/tick.hex sw/tick_pkt.hex
	rm -f sw/tick_tcm.elf sw/tick_pkt_tcm.elf sw/tick_tcm.hex sw/tick_pkt_tcm.hex
	rm -f sw/tick_tcm.map.txt sw/tick_tcm_*.hex sw/tick_pkt_tcm_*.hex
	rm -f tests/asm/*.hex
	rm -rf sim/obj sim/obj_pipeline sim/obj_icache sim/obj_dcache sim/obj_integration \
		sim/obj_contract sim/obj_memory_models sim/obj_core_contract sim/obj_core_rollover \
		sim/obj_bench
