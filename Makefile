CC ?= riscv64-unknown-elf-gcc
OBJCOPY ?= riscv64-unknown-elf-objcopy
OBJDUMP ?= riscv64-unknown-elf-objdump

TARGET := benchmark_simple
SRC := benchmark_simple.c
OBJ := $(SRC:.c=.o)
ELF := $(TARGET).elf
BIN := $(TARGET).bin

CFLAGS ?= -O2 -Wall -Wextra -std=c11 -march=rv32im -mabi=ilp32
LDFLAGS ?=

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
