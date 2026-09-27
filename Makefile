LLVM_PREFIX ?= $(shell brew --prefix llvm)
LLD_PREFIX ?= $(shell brew --prefix lld)

CC := $(LLVM_PREFIX)/bin/clang
OBJCOPY := $(LLVM_PREFIX)/bin/llvm-objcopy
OBJDUMP := $(LLVM_PREFIX)/bin/llvm-objdump

TARGET := benchmark_simple
SRC := benchmark_simple.c
OBJ := $(SRC:.c=.o)
ELF := $(TARGET).elf
BIN := $(TARGET).bin

CFLAGS ?= -O2 -Wall -Wextra -std=c11 --target=riscv32 -march=rv32im -mabi=ilp32
LDFLAGS ?= --ld-path=$(LLD_PREFIX)/bin/ld.lld -nostdlib -Wl,-e,main

all: $(ELF) $(BIN)

$(OBJ): $(SRC)
	$(CC) $(CFLAGS) -c $< -o $@

$(ELF): $(OBJ)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $^

$(BIN): $(ELF)
	$(OBJCOPY) -O binary $< $@

asm: $(ELF)
	$(OBJDUMP) -d $< > $(TARGET).dis

clean:
	rm -f $(OBJ) $(ELF) $(BIN) $(TARGET).dis

.PHONY: all asm clean
