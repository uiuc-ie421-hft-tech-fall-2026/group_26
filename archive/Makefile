LLVM_PREFIX ?= $(shell brew --prefix llvm)
LLD_PREFIX ?= $(shell brew --prefix lld)

CC := $(LLVM_PREFIX)/bin/clang
OBJCOPY := $(LLVM_PREFIX)/bin/llvm-objcopy
OBJDUMP := $(LLVM_PREFIX)/bin/llvm-objdump

SOURCES := $(wildcard *.c)
HOST_SOURCES := $(filter daniel.c,$(SOURCES))
RISC_V_SOURCES := $(filter-out $(HOST_SOURCES),$(SOURCES))
HOST_PROGRAMS := $(HOST_SOURCES:.c=)
RISC_V_PROGRAMS := $(RISC_V_SOURCES:.c=)
HOST_OBJECTS := $(HOST_SOURCES:.c=.o)
RISC_V_OBJECTS := $(RISC_V_SOURCES:.c=.o)
HOST_ELFS := $(HOST_PROGRAMS:%=%.elf)
RISC_V_ELFS := $(RISC_V_PROGRAMS:%=%.elf)
HOST_BINS := $(HOST_PROGRAMS:%=%.bin)
RISC_V_BINS := $(RISC_V_PROGRAMS:%=%.bin)
ELFS := $(HOST_ELFS) $(RISC_V_ELFS)
BINS := $(HOST_BINS) $(RISC_V_BINS)

CFLAGS ?= -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32im -mabi=ilp32
LDFLAGS ?= --ld-path=$(LLD_PREFIX)/bin/ld.lld -nostdlib -Wl,-e,main
HOST_CC ?= clang
HOST_CFLAGS ?= -O2 -Wall -Wextra -std=c11
HOST_LDFLAGS ?=

all: $(ELFS) $(BINS)

$(RISC_V_OBJECTS): %.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

$(RISC_V_ELFS): %.elf: %.o
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $^

$(HOST_OBJECTS): %.o: %.c
	$(HOST_CC) $(HOST_CFLAGS) -c $< -o $@

$(HOST_ELFS): %.elf: %.o
	$(HOST_CC) $(HOST_LDFLAGS) -o $@ $^

$(RISC_V_BINS) $(HOST_BINS): %.bin: %.elf
	$(OBJCOPY) -O binary $< $@

asm: $(ELFS)
	@for elf in $(ELFS); do \
		$(OBJDUMP) -d "$$elf" > "$${elf%.elf}.dis"; \
	done

clean:
	rm -f $(OBJECTS) $(ELFS) $(BINS) $(PROGRAMS:%=%.dis)

.PHONY: all asm clean
