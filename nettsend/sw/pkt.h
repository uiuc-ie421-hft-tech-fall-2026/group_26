#ifndef PKT_H
#define PKT_H

#include <stdint.h>

#include "frame_data.h"

/*
 * Packet-window helpers. The host and the memory-load baseline read
 * packet bytes supplied at runtime. SPOT_PKT_ISA assembles custom-0 opcodes and is not run
 * on the host.
 *
 *   funct3 0 PKT.LB, 1 PKT.LH, 2 PKT.LW, 3 PKT.VALID, 4 PKT.LEN, 5 PKT.POP
 */

#ifdef SPOT_PKT_ISA

static inline uint32_t pkt_lb(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x0, %0, %1, 0" : "=r"(value) : "r"(offset));
    return value;
}

static inline uint32_t pkt_lh(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x1, %0, %1, 0" : "=r"(value) : "r"(offset));
    return value;
}

static inline uint32_t pkt_lw(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x2, %0, %1, 0" : "=r"(value) : "r"(offset));
    return value;
}

static inline uint32_t pkt_valid(void)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x3, %0, x0, 0" : "=r"(value));
    return value;
}

static inline uint32_t pkt_len(void)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x4, %0, x0, 0" : "=r"(value));
    return value;
}

static inline void pkt_pop(void)
{
    __asm__ volatile(".insn i 0x0B, 0x5, x0, x0, 0");
}

#else

#ifdef HOST_BUILD
extern volatile uint8_t _packet_image[FRAME_LEN];
#else
// Absolute DTCM symbol provided by the linker. The loader supplies its bytes.
extern const volatile uint8_t _packet_image[FRAME_LEN];
#endif

static inline uint32_t pkt_lb(uint32_t offset)
{
    return _packet_image[offset];
}

static inline uint32_t pkt_lh(uint32_t offset)
{
    uint32_t hi = _packet_image[offset];
    uint32_t lo = _packet_image[offset + 1];
    return (hi << 8) | lo;
}

static inline uint32_t pkt_lw(uint32_t offset)
{
    uint32_t high = pkt_lh(offset);
    uint32_t low = pkt_lh(offset + 2);
    return (high << 16) | low;
}

static inline uint32_t pkt_valid(void)
{
    return 1;
}

static inline uint32_t pkt_len(void)
{
    return FRAME_LEN;
}

static inline void pkt_pop(void)
{
}

#endif

#endif
