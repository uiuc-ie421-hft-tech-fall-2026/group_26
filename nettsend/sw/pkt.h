#ifndef PKT_H
#define PKT_H

#include <stdint.h>

#include "frame_data.h"
#include "nettsend_v1.h"

/*
 * Packet-window helpers. The host and the memory-load baseline read
 * packet bytes supplied at runtime. SPOT_PKT_ISA assembles custom-0 opcodes and is not run
 * on the host.
 *
 *   funct3 0 PKT.LB, 1 PKT.LH, 2 PKT.LW, 3 PKT.VALID, 4 PKT.LEN, 5 PKT.POP
 */

#ifdef SPOT_PKT_ISA

static inline uint32_t pkt_lbu(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x0, %0, %1, 0" : "=r"(value) : "r"(offset) : "memory");
    return value;
}

static inline uint32_t pkt_lhu(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x1, %0, %1, 0" : "=r"(value) : "r"(offset) : "memory");
    return value;
}

static inline uint32_t pkt_lw(uint32_t offset)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x2, %0, %1, 0" : "=r"(value) : "r"(offset) : "memory");
    return value;
}

static inline uint32_t pkt_valid(void)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x3, %0, x0, 0" : "=r"(value) :: "memory");
    return value;
}

static inline uint32_t pkt_len(void)
{
    uint32_t value;
    __asm__ volatile(".insn i 0x0B, 0x4, %0, x0, 0" : "=r"(value) :: "memory");
    return value;
}

#else

#ifdef HOST_BUILD
extern volatile uint8_t _packet_image[FRAME_LEN];
#else
// Absolute DTCM symbol provided by the linker. The loader supplies its bytes.
extern const volatile uint8_t _packet_image[];
#endif

static inline uint32_t pkt_lbu(uint32_t offset)
{
    return _packet_image[offset];
}

static inline uint32_t pkt_lhu(uint32_t offset)
{
    uint32_t hi = _packet_image[offset];
    uint32_t lo = _packet_image[offset + 1];
    return (hi << 8) | lo;
}

static inline uint32_t pkt_lw(uint32_t offset)
{
    uint32_t high = pkt_lhu(offset);
    uint32_t low = pkt_lhu(offset + 2);
    return (high << 16) | low;
}

static inline uint32_t pkt_valid(void)
{
#ifdef NETTSEND_PACKET_V1
    return (*(const volatile uint32_t *)(NETTSEND_MMIO_BASE + NETTSEND_REG_STATUS) &
            NETTSEND_STATUS_MESSAGE_VALID) != 0;
#else
    return 1;
#endif
}

static inline uint32_t pkt_len(void)
{
#ifdef NETTSEND_PACKET_V1
    return *(const volatile uint32_t *)(NETTSEND_MMIO_BASE + NETTSEND_REG_MESSAGE_LENGTH);
#else
    return FRAME_LEN;
#endif
}

#endif

static inline void pkt_pop(void)
{
#if defined(SPOT_PKT_ISA) || defined(NETTSEND_PACKET_V1)
    __asm__ volatile(".insn i 0x0B, 0x5, x0, x0, 0" ::: "memory");
#endif
}

// Legacy names also returned unsigned byte and halfword values.
static inline uint32_t pkt_lb(uint32_t offset) { return pkt_lbu(offset); }
static inline uint32_t pkt_lh(uint32_t offset) { return pkt_lhu(offset); }

#ifdef NETTSEND_PACKET_V1
static inline uint32_t pkt_status_word(void)
{
    return *(const volatile uint32_t *)(NETTSEND_MMIO_BASE + NETTSEND_REG_STATUS);
}

#ifdef NETTSEND_ENABLE_SEND
// Enable once the version 1 core has the SEND queue connected.
static inline uint32_t net_send(void)
{
    uint32_t accepted;
    __asm__ volatile(".insn i 0x0B, 0x6, %0, x0, 0" : "=r"(accepted) :: "memory");
    return accepted;
}
#endif
#endif

#endif
