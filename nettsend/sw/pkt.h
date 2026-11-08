#ifndef PKT_H
#define PKT_H

#include <stdint.h>

#include "frame_data.h"

/*
 * Packet-window helpers. Host and memory-load baseline index a frame
 * image. SPOT_PKT_ISA assembles custom-0 opcodes (not run on the host).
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

/* Memory path: set current_frame before parsing each message. */
static const uint8_t *current_frame = frame_bytes;

static inline void pkt_set_frame(const uint8_t *frame)
{
    current_frame = frame;
}

static inline uint32_t pkt_lb(uint32_t offset)
{
    return current_frame[offset];
}

static inline uint32_t pkt_lh(uint32_t offset)
{
    return ((uint32_t)current_frame[offset] << 8) | current_frame[offset + 1];
}

static inline uint32_t pkt_lw(uint32_t offset)
{
    return ((uint32_t)current_frame[offset] << 24) |
           ((uint32_t)current_frame[offset + 1] << 16) |
           ((uint32_t)current_frame[offset + 2] << 8) |
           current_frame[offset + 3];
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
