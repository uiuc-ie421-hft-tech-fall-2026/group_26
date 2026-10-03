# Homebrew prefixes. Resolved without calling brew so a missing formula API
# does not block the build. Override LLVM_PREFIX / LLD_PREFIX if they live elsewhere.
LLVM_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/llvm/bin/clang ]; then echo /opt/homebrew/opt/llvm; \
	elif [ -x /usr/local/opt/llvm/bin/clang ]; then echo /usr/local/opt/llvm; fi)
LLD_PREFIX ?= $(shell if [ -x /opt/homebrew/opt/lld/bin/ld.lld ]; then echo /opt/homebrew/opt/lld; \
	elif [ -x /usr/local/opt/lld/bin/ld.lld ]; then echo /usr/local/opt/lld; fi)

ifneq ($(LLVM_PREFIX),)
CC := $(LLVM_PREFIX)/bin/clang
OBJCOPY := $(LLVM_PREFIX)/bin/llvm-objcopy
OBJDUMP := $(LLVM_PREFIX)/bin/llvm-objdump
else
CC := clang
OBJCOPY := llvm-objcopy
OBJDUMP := llvm-objdump
endif

ifneq ($(LLD_PREFIX),)
LD_PATH := $(LLD_PREFIX)/bin/ld.lld
else
LD_PATH := ld.lld
endif

RV_CFLAGS := -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32i_zicsr -mabi=ilp32 \
	-ffreestanding -fno-builtin -fno-stack-protector -Isw
RV_LDFLAGS := -nostdlib -nostartfiles --ld-path=$(LD_PATH) -Wl,-T,sw/link.ld

HOST_CC ?= clang
HOST_CFLAGS := -O2 -Wall -Wextra -std=c11 -DHOST_BUILD -Isw

SIM_DIR := sim/obj
VERILATOR ?= verilator

.PHONY: all tools fixtures check host riscv sim clean

all: tools fixtures host riscv sim

tools:
	@command -v $(CC) >/dev/null 2>&1 || { echo "missing LLVM/clang: $(CC)"; exit 1; }
	@command -v $(LD_PATH) >/dev/null 2>&1 || { echo "missing lld: $(LD_PATH)"; exit 1; }
	@echo "cc $(CC)"
	@if command -v $(VERILATOR) >/dev/null 2>&1; then \
		echo "verilator $$($(VERILATOR) --version)"; \
	else \
		echo "verilator not installed; sim will be skipped"; \
	fi

fixtures: sw/frame_data.h

sw/frame_data.h: tests/fixtures/build_frame.py
	python3 tests/fixtures/build_frame.py

check: sw/frame_data.h sw/tick_host
	python3 tests/fixtures/build_frame.py --check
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

sim: fixtures
	@if command -v $(VERILATOR) >/dev/null 2>&1; then \
		$(VERILATOR) --binary --timing -j 1 --top-module tb_top \
			--timescale 1ns/1ps \
			-Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
			-Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-UNOPTFLAT \
			-Mdir $(SIM_DIR) \
			-Irtl -Irtl/pkg \
			rtl/pkg/types.sv rtl/regfile.sv rtl/cpu.sv \
			sim/pkt_axis_feeder.sv sim/tb_top.sv && \
		$(SIM_DIR)/Vtb_top; \
	else \
		echo "verilator not installed; skipping sim"; \
	fi

clean:
	rm -f sw/tick_host sw/tick.elf sw/tick.bin sw/tick_pkt.elf
	rm -rf $(SIM_DIR)
