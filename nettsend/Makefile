# NettSend host + RTL build
ROOT := $(abspath .)
OOO  := $(abspath ../archive/OOO_core/mp_ooo)

LLVM_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/llvm/bin/clang ]; then echo /opt/homebrew/opt/llvm; \
	elif [ -x /usr/local/opt/llvm/bin/clang ]; then echo /usr/local/opt/llvm; fi)
LLD_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/lld/bin/ld.lld ]; then echo /opt/homebrew/opt/lld; \
	elif [ -x /usr/local/opt/lld/bin/ld.lld ]; then echo /usr/local/opt/lld; fi)

ifneq ($(LLVM_PREFIX),)
CC := $(LLVM_PREFIX)/bin/clang
OBJCOPY := $(LLVM_PREFIX)/bin/llvm-objcopy
else
CC := clang
OBJCOPY := llvm-objcopy
endif

ifneq ($(LLD_PREFIX),)
LD_PATH := $(LLD_PREFIX)/bin/ld.lld
else
LD_PATH := ld.lld
endif

HOST_CC ?= clang
VERILATOR ?= verilator
PYTHON ?= python3

RV_CFLAGS := -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 \
	-ffreestanding -fno-builtin -fno-stack-protector -Isw
RV_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,-T,sw/link.ld
HOST_CFLAGS := -O2 -Wall -Wextra -std=c11 -DHOST_BUILD -Isw

# Packages first
PKG_SRCS := \
	$(OOO)/rtl/pkg/params.sv \
	$(OOO)/rtl/pkg/cache_types.sv \
	$(OOO)/rtl/pkg/rv32im_types.sv \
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

MEM_SRCS := \
	rtl/memory/icache_adapter.sv \
	rtl/memory/dcache_adapter.sv \
	rtl/memory/memory_subsystem.sv \
	rtl/cpu.sv

COMMON_VL_FLAGS := --binary --timing -j 1 --timescale 1ns/1ps \
	-Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	-Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY \
	-Wno-IMPORTSTAR -Wno-SYMRSVDWORD -Wno-EOFNEWLINE -Wno-VARHIDDEN \
	-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-ASCRANGE

ASM_SRC := $(wildcard tests/asm/*.s)
ASM_HEX := $(ASM_SRC:.s=.hex)

.PHONY: all tools fixtures check host riscv asm sim \
	test-pipeline test-icache test-dcache test-integration bench test clean

all: tools fixtures host riscv asm sim

tools:
	@command -v $(CC) >/dev/null 2>&1 || { echo "missing clang: $(CC)"; exit 1; }
	@command -v $(LD_PATH) >/dev/null 2>&1 || { echo "missing lld: $(LD_PATH)"; exit 1; }
	@echo "cc $(CC)"
	@if command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator $$($(VERILATOR) --version)"; \
	else echo "verilator not installed"; fi

fixtures: sw/frame_data.h

sw/frame_data.h: tests/fixtures/build_frame.py
	$(PYTHON) tests/fixtures/build_frame.py

check: sw/frame_data.h sw/tick_host
	$(PYTHON) tests/fixtures/build_frame.py --check
	./sw/tick_host

host: sw/tick_host
sw/tick_host: sw/tick.c sw/pkt.h sw/frame_data.h
	$(HOST_CC) $(HOST_CFLAGS) sw/tick.c -o $@

riscv: sw/tick.elf sw/tick.bin sw/tick_pkt.elf
sw/tick.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
sw/tick_pkt.elf: sw/tick.c sw/start.S sw/link.ld sw/pkt.h sw/frame_data.h
	$(CC) $(RV_CFLAGS) -DSPOT_PKT_ISA $(RV_LDFLAGS) sw/start.S sw/tick.c -o $@
sw/tick.bin: sw/tick.elf
	$(OBJCOPY) -O binary $< $@
sw/tick.hex: sw/tick.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@
sw/tick_pkt.hex: sw/tick_pkt.elf tools/elf2hex.py
	$(PYTHON) tools/elf2hex.py $< -o $@

asm: $(ASM_HEX)
tests/asm/%.hex: tests/asm/%.s tools/asm2hex.py
	$(PYTHON) tools/asm2hex.py $< -o $@

# ---- Smoke test (pipeline only, no caches) ----
sim: fixtures
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing; skip sim"; exit 0; fi
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_top \
		-Mdir sim/obj \
		-Irtl -Irtl/pkg \
		rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv \
		sim/pkt_axis_feeder.sv sim/tb_top.sv
	sim/obj/Vtb_top

# ---- Pipeline random-latency suite ----
test-pipeline: asm
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing"; exit 1; fi
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_pipeline \
		-Mdir sim/obj_pipeline \
		-Irtl -Irtl/pkg \
		rtl/pkg/types.sv rtl/regfile.sv rtl/cpu_pipeline.sv \
		sim/mem_delay.sv sim/tb_pipeline.sv
	@mkdir -p sim/obj_pipeline
	@for prog in $(ASM_HEX); do \
	  for seed in 1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67; do \
	    echo "== pipeline $$prog seed=$$seed =="; \
	    sim/obj_pipeline/Vtb_pipeline +PROG=$$prog +SEED=$$seed +TRACE=sim/obj_pipeline/dut.csv +TIMEOUT=30000; \
	    $(PYTHON) tools/rv32i_iss.py --mem $$prog --pkt tests/fixtures/add_order.bin \
	      --pkt tests/fixtures/add_order2.bin --trace sim/obj_pipeline/iss.csv --max-inst 2000 \
	      --compare sim/obj_pipeline/dut.csv || exit 1; \
	  done; \
	done
	@echo "PASS test-pipeline"

# ---- Adapter tests ----
test-icache: asm
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing"; exit 1; fi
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

test-dcache:
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing"; exit 1; fi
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
test-integration: asm
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing"; exit 1; fi
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_cache_integration \
		-Mdir sim/obj_integration \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) \
		$(PIPE_SRCS) $(MEM_SRCS) \
		sim/dram_model.sv sim/tb_cache_integration.sv
	@mkdir -p sim/obj_integration
	@for prog in $(ASM_HEX); do \
	  for seed in 1 2 3 5 7 11 13 17 19 23; do \
	    echo "== integration $$prog seed=$$seed =="; \
	    sim/obj_integration/Vtb_cache_integration +PROG=$$prog +SEED=$$seed \
	      +TRACE=sim/obj_integration/dut.csv +TIMEOUT=100000; \
	    $(PYTHON) tools/rv32i_iss.py --mem $$prog --pkt tests/fixtures/add_order.bin \
	      --pkt tests/fixtures/add_order2.bin --trace sim/obj_integration/iss.csv --max-inst 5000 \
	      --compare sim/obj_integration/dut.csv || exit 1; \
	  done; \
	done
	@echo "PASS test-integration"

# ---- Three-layer latency bench ----
bench: fixtures riscv sw/tick.hex sw/tick_pkt.hex host
	@if ! command -v $(VERILATOR) >/dev/null 2>&1; then echo "verilator missing"; exit 1; fi
	$(VERILATOR) $(COMMON_VL_FLAGS) --top-module tb_bench \
		-Mdir sim/obj_bench \
		-Irtl -Irtl/pkg -Irtl/memory \
		$(PKG_SRCS) $(HELPER_SRCS) $(SRAM_SRCS) $(CACHE_SRCS) \
		$(PIPE_SRCS) $(MEM_SRCS) \
		sim/dram_model.sv sim/pkt_axis_feeder.sv sim/tb_bench.sv
	@mkdir -p sim/obj_bench
	@./sw/tick_host > sim/obj_bench/host.txt
	@for seed in 1 2 3 5 7 11 13 17 19 23; do \
	  echo "== bench tick.elf (loads) seed=$$seed =="; \
	  sim/obj_bench/Vtb_bench +PROG=sw/tick.hex +SEED=$$seed +USE_PKT=0 \
	    +STATS=sim/obj_bench/stats_l2_$$seed.csv +TRACE=sim/obj_bench/dut_l2.csv \
	    +TIMEOUT=500000 || exit 1; \
	  echo "== bench tick_pkt.elf seed=$$seed =="; \
	  sim/obj_bench/Vtb_bench +PROG=sw/tick_pkt.hex +SEED=$$seed +USE_PKT=1 \
	    +FRAMES=tests/fixtures/frames.bin \
	    +STATS=sim/obj_bench/stats_l3_$$seed.csv +TRACE=sim/obj_bench/dut_l3.csv \
	    +TIMEOUT=500000 || exit 1; \
	done
	$(PYTHON) tools/rv32i_iss.py --mem sw/tick.hex --base 0xaaaaa000 --max-inst 50000 \
	  --trace sim/obj_bench/iss_l2.csv --compare sim/obj_bench/dut_l2.csv
	$(PYTHON) tools/rv32i_iss.py --mem sw/tick_pkt.hex --base 0xaaaaa000 \
	  --frames tests/fixtures/frames.bin --max-inst 50000 \
	  --trace sim/obj_bench/iss_l3.csv --compare sim/obj_bench/dut_l3.csv
	$(PYTHON) tools/latency_report.py \
	  --host sim/obj_bench/host.txt \
	  --l2 'sim/obj_bench/stats_l2_*.csv' \
	  --l3 'sim/obj_bench/stats_l3_*.csv' \
	  --out docs/latency_results.md
	@echo "PASS bench"

test: sim test-pipeline test-icache test-dcache test-integration bench
	@echo "PASS all NettSend tests"

clean:
	rm -f sw/tick_host sw/tick.elf sw/tick.bin sw/tick_pkt.elf sw/tick.hex sw/tick_pkt.hex
	rm -f tests/asm/*.hex
	rm -rf sim/obj sim/obj_pipeline sim/obj_icache sim/obj_dcache sim/obj_integration sim/obj_bench
