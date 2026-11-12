#ifndef PKT_H
#define PKT_H

#include <stdint.h>

#include "frame_data.h"

/*
 * Packet-window helpers. Host and memory-load baseline walk a runtime
 * .rx_frames image (u32 count, then u16 LE length + bytes per frame).
 * SPOT_PKT_ISA assembles custom-0 opcodes (not run on the host).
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

/* Memory path: cursor into a loader-filled .rx_frames region. */
static const uint8_t *rx_base;
static const uint8_t *rx_cursor;
static const uint8_t *current_frame;
static uint32_t current_frame_len;
static uint32_t rx_remaining;

static inline void pkt_reset_frames(const uint8_t *region)
{
    uint32_t count = (uint32_t)region[0] | ((uint32_t)region[1] << 8) |
                     ((uint32_t)region[2] << 16) | ((uint32_t)region[3] << 24);
    rx_base = region;
    rx_cursor = region + 4;
    rx_remaining = count;
    current_frame = 0;
    current_frame_len = 0;
}

static inline int pkt_next_frame(void)
{
    uint16_t flen;
    if (rx_remaining == 0 || rx_cursor == 0)
        return 0;
    flen = (uint16_t)rx_cursor[0] | ((uint16_t)rx_cursor[1] << 8);
    current_frame = rx_cursor + 2;
    current_frame_len = flen;
    rx_cursor += 2 + flen;
    rx_remaining--;
    return 1;
}

static inline void pkt_set_frame(const uint8_t *frame)
{
    current_frame = frame;
    current_frame_len = FRAME_LEN;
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
    return current_frame != 0;
}

static inline uint32_t pkt_len(void)
{
    return current_frame_len;
}

static inline void pkt_pop(void)
{
}

#endif

#endif
