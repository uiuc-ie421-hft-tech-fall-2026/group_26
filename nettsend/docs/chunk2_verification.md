# Chunk 2 verification

Verified December 2, 2026 against baseline revision `b0f9357` with the chunk 2 changes applied. Verilator 5.054 ran the RTL on macOS arm64. Homebrew Clang and LLD 23.1.2 built the RISC-V program.

## Local memory and software contract

Select `cpu_tcm` as the local-memory RTL top or `cpu` as the cached top. Both expose the same pipeline fault, counter, packet, and trace signals. The TCM top provides registered instruction and data responses. A store updates its selected byte lanes when the CPU consumes the response. A reset before that edge cancels the store while retaining RAM contents.

| Region | Byte addresses | Contents |
| --- | --- | --- |
| ITCM, 16 KiB | `0xAAAAA000–0xAAAAE000` | Read-only instructions. The reset PC and ELF entry are `0xAAAAA000`. |
| DTCM, 32 KiB | `0xAAAB0000–0xAAAB8000` | Read-only constants, writable globals, BSS, runtime input, and stack. |
| Runtime input reservation | `0xAAAB7000–0xAAAB7100` | The baseline loader places one 52-byte synthetic frame at `_packet_image`. |
| Stack reservation | `0xAAAB7800–0xAAAB8000` | 2 KiB. Startup sets `sp` to the exclusive upper bound. |
| Local MMIO reservation | `0x40000000–0x40001000` | Core accesses return a bus fault on both paths. The cached wrapper blocks these core requests before they enter either cache. |

Upper endpoints are exclusive. The linker and ELF loader both enforce the data segment limit before the packet reservation. The loader places file bytes at their linked addresses and fills zero-initialized storage. Startup independently clears BSS. Module parameters `ITCM_INIT_FILE` and `DTCM_INIT_FILE` accept generated RAM images. The Verilator harness loads the same image format at runtime.

The C workload reports bid and ask prices separately and uses zero for an empty side. This removes the signed overflow from summing a bid with the old empty-ask sentinel. The synthetic workload accepts an Add Order with side 0 or 1 and a nonzero unsigned price and quantity. It rejects other inputs with exit status 1. The full RV32 executable runs from `_start` through C and returns its status in `a0` at the retired `_exit` marker.

## Verification

Run from `nettsend/`.

```sh
make test-elf
make test check riscv
```

To generate the two RAM images directly, use the following command. Each output file starts at RAM word index zero. ELF addresses and linker symbols are byte addresses.

```sh
python3 tools/elf2hex.py sw/tick.elf \
    --itcm itcm.hex --dtcm dtcm.hex --packet tests/fixtures/add_order.bin
```

- All eight inputs used the same ordinary-load ELF. Each boot reached `_exit` and matched the ISS retirement trace and all 32 KiB of final DTCM. A separate Python oracle checked parsed fields, the book outputs, and status. A sanitizer build of the host program checked the same inputs.
- The runner audited the compiled instruction encodings and confirmed ten actual byte loads from the message fields inside the measured region. The runtime ask started with BSS filled with `0xA5` to check startup clearing independently of the loader.
- A run with an unreachable exit marker triggered the HDL timeout. The RAM unit test covered byte masks, consecutive requests without an idle cycle, synchronous response latency, first and last words, invalid accesses, and canceled writes on reset.
- Five loader tests covered segmented images, BSS zero-fill, endian conversion, truncation, invalid permissions and addresses, overlaps, and frame length. The three cache MMIO cases checked read, write, and fetch faults and checked that those transactions reached neither cache nor DRAM.
- The full regression passed with 232 core-contract cases, 160 pipeline comparisons, and 80 cache integration comparisons. TCM lint and both firmware builds also passed.

The measurement starts at the first `rdcycle` sample in `main` and ends at the second sample after `parse_and_update` returns. It includes the call, return, and counter boundary overhead. The bench counts clock edges and retirements independently. The software cycle delta agrees with the bench, and the retirement difference counts the half-open interval between the samples.

| Frame | Cycles | Retired instructions in region | Full boot retirements | Exit |
| --- | ---: | ---: | ---: | ---: |
| Checked-in bid | 3,861 | 1,151 | 2,234 | 0 |
| Runtime ask, dirty BSS | 4,248 | 1,280 | 2,363 | 0 |
| Bid with high bits set in price and quantity | 3,861 | 1,151 | 2,234 | 0 |
| Ask at maximum unsigned price and quantity | 4,248 | 1,280 | 2,363 | 0 |
| Invalid side | 123 | 38 | 1,121 | 1 |
| Invalid message type | 117 | 36 | 1,119 | 1 |
| Zero price | 126 | 39 | 1,122 | 1 |
| Zero quantity | 129 | 40 | 1,123 | 1 |

Local logs are in `sim/obj_chunk2/regression.log`. Per-frame traces, RAM dumps, and logs are in `sim/obj_elf/`. These measurements cover the simulated TCM baseline. An FPGA build is needed to establish memory inference and clock timing. The executable test uses the starter synthetic fixture format. The synchronous version 1 packet path is covered in later chunks.
