#include <stddef.h>
#include <stdint.h>

#include "nettsend_v1.h"

enum {
    IO_BASE = 0x50000000,
    STATUS = 0x00, RX_SIZE = 0x04, INGRESS_LO = 0x08, INGRESS_HI = 0x0c,
    FIRST_SEQ_LO = 0x10, FIRST_SEQ_HI = 0x14, COMMAND = 0x18,
    RX_BASE = 0x0800, TX_BASE = 0x1000,
    RX_FULL = 1, TX_IDLE = 2, ARM = 1, RELEASE_RX = 2, SUBMIT_TX = 3,
    ETH_SIZE = 14, IPV4_SIZE = 20, UDP_SIZE = 8, MOLD_SIZE = 20,
    TICKET_START = ETH_SIZE + IPV4_SIZE + UDP_SIZE,
    TX_SIZE = TICKET_START + NETTSEND_TICKET_BYTES,
    ADD_SIZE = 36, ADD_SIDE = 19, ADD_SHARES = 20, ADD_PRICE = 32
};

static const uint8_t session[10] = {'N', 'E', 'T', 'T', 'S', 'E', 'N', 'D', '0', '1'};
static const uint8_t alpha[8] = {'A', 'L', 'P', 'H', 'A', ' ', ' ', ' '};
static const uint8_t beta[8] = {'B', 'E', 'T', 'A', ' ', ' ', ' ', ' '};

// The static Ethernet and IP addresses match the existing lab TX configuration.
static const uint8_t tx_header[TICKET_START] = {
    2, 0, 0, 0, 0, 2, 2, 0, 0, 0, 0, 1, 8, 0,
    0x45, 0, 0, TX_SIZE - ETH_SIZE, 0, 0, 0x40, 0, 64, 17, 0, 0,
    192, 0, 2, 1, 192, 0, 2, 2,
    0x46, 0x50, 0x46, 0x51, 0, TX_SIZE - ETH_SIZE - IPV4_SIZE, 0, 0
};

static uint32_t read_reg(unsigned offset)
{
    return *(volatile const uint32_t *)(IO_BASE + offset);
}

static void write_reg(unsigned offset, uint32_t value)
{
    *(volatile uint32_t *)(IO_BASE + offset) = value;
}

static uint64_t read_pair(unsigned offset)
{
    uint32_t lo = read_reg(offset);
    return (uint64_t)read_reg(offset + 4) << 32 | lo;
}

static uint16_t be16(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] << 8 | p[1]);
}

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)be16(p) << 16 | be16(p + 2);
}

static uint64_t be64(const uint8_t *p)
{
    return (uint64_t)be32(p) << 32 | be32(p + 4);
}

static void put16(uint8_t *p, uint16_t value)
{
    p[0] = value >> 8;
    p[1] = value;
}

static void put32(uint8_t *p, uint32_t value)
{
    put16(p, value >> 16);
    put16(p + 2, value);
}

static void put64(uint8_t *p, uint64_t value)
{
    put32(p, value >> 32);
    put32(p + 4, value);
}

static uint32_t sum_words(const uint8_t *bytes, unsigned length)
{
    uint32_t sum = 0;
    while (length >= 2) {
        sum += be16(bytes);
        bytes += 2;
        length -= 2;
    }
    if (length)
        sum += (uint32_t)bytes[0] << 8;
    return sum;
}

static uint16_t checksum(uint32_t sum)
{
    sum = (sum >> 16) + (sum & 0xffff);
    sum = (sum >> 16) + (sum & 0xffff);
    return (uint16_t)~sum;
}

static uint32_t udp_pseudo_sum(const uint8_t *ip, unsigned udp_length)
{
    return sum_words(ip + 12, 8) + 17 + udp_length;
}

// Return the length of the MoldUDP64 payload, or zero for a malformed lab frame.
static unsigned validate_envelope(const uint8_t *frame, unsigned length)
{
    if (length < TICKET_START + MOLD_SIZE || be16(frame + 12) != 0x0800)
        return 0;

    const uint8_t *ip = frame + ETH_SIZE;
    unsigned ip_length = be16(ip + 2);
    if (ip[0] != 0x45 || ip_length != length - ETH_SIZE ||
        ip_length < IPV4_SIZE + UDP_SIZE + MOLD_SIZE || ip[9] != 17 ||
        (be16(ip + 6) & 0xbfff) != 0 || be32(ip + 12) != 0xc000020a ||
        be32(ip + 16) != 0xef010203 || checksum(sum_words(ip, IPV4_SIZE)))
        return 0;

    const uint8_t *udp = ip + IPV4_SIZE;
    unsigned udp_length = be16(udp + 4);
    if (be16(udp) != 16000 || be16(udp + 2) != 17000 || udp_length != ip_length - IPV4_SIZE ||
        (be16(udp + 6) != 0 && checksum(udp_pseudo_sum(ip, udp_length) + sum_words(udp, udp_length))))
        return 0;
    return udp_length - UDP_SIZE;
}

static int valid_messages(const uint8_t *next, unsigned bytes, unsigned count)
{
    for (unsigned i = 0; i < count; ++i) {
        if (bytes < 2)
            return 0;
        unsigned length = be16(next);
        if (length == 0 || length > bytes - 2 || (next[2] == 'A' && length != ADD_SIZE))
            return 0;
        next += length + 2;
        bytes -= length + 2;
    }
    return bytes == 0;
}

static void emit_ticket(const uint8_t *symbol, uint32_t price, uint32_t quantity,
                        uint64_t sequence, uint64_t ticket_id, uint64_t ingress)
{
    union {
        uint8_t bytes[100];
        uint32_t words[25];
    } output;
    for (unsigned i = 0; i < TICKET_START; ++i)
        output.bytes[i] = tx_header[i];
    output.bytes[TX_SIZE] = 0;
    output.bytes[TX_SIZE + 1] = 0;

    uint8_t *ticket = output.bytes + TICKET_START;
    put32(ticket + NETTSEND_TICKET_MAGIC_OFFSET, NETTSEND_TICKET_MAGIC);
    put16(ticket + NETTSEND_TICKET_VERSION_OFFSET, NETTSEND_TICKET_VERSION);
    put16(ticket + NETTSEND_TICKET_FLAGS_OFFSET, NETTSEND_SIDE_BUY);
    put32(ticket + NETTSEND_TICKET_EPOCH_OFFSET, 1);
    put32(ticket + NETTSEND_TICKET_RESERVED_OFFSET, 0);
    put64(ticket + NETTSEND_TICKET_TRIGGER_SEQUENCE_OFFSET, sequence);
    put64(ticket + NETTSEND_TICKET_TICKET_ID_OFFSET, ticket_id);
    for (unsigned i = 0; i < 8; ++i)
        ticket[NETTSEND_TICKET_SYMBOL_OFFSET + i] = symbol[i];
    put32(ticket + NETTSEND_TICKET_PRICE_OFFSET, price);
    put32(ticket + NETTSEND_TICKET_QUANTITY_OFFSET, quantity);
    put64(ticket + NETTSEND_TICKET_INGRESS_TIMESTAMP_OFFSET, ingress);

    uint8_t *ip = output.bytes + ETH_SIZE;
    uint8_t *udp = ip + IPV4_SIZE;
    const unsigned udp_length = UDP_SIZE + NETTSEND_TICKET_BYTES;
    put16(ip + 10, checksum(sum_words(ip, IPV4_SIZE)));
    uint16_t udp_checksum = checksum(udp_pseudo_sum(ip, udp_length) + sum_words(udp, udp_length));
    put16(udp + 6, udp_checksum ? udp_checksum : 0xffff);

    while ((read_reg(STATUS) & TX_IDLE) == 0) {}
    for (unsigned i = 0; i < sizeof(output.words) / sizeof(output.words[0]); ++i)
        write_reg(TX_BASE + 4 * i, output.words[i]);
    write_reg(COMMAND, SUBMIT_TX);
}

int main(void)
{
    const uint8_t *frame = (const uint8_t *)(IO_BASE + RX_BASE);
    uint64_t sequence = read_pair(FIRST_SEQ_LO);
    uint64_t ticket_id = 1;
    write_reg(COMMAND, ARM);

    for (;;) {
        while ((read_reg(STATUS) & RX_FULL) == 0) {}
        // Frame RAM is filled by hardware while software waits for ownership.
        __asm__ volatile("" ::: "memory");
        unsigned payload_size = validate_envelope(frame, read_reg(RX_SIZE));
        if (!payload_size)
            return 1;

        const uint8_t *mold = frame + TICKET_START;
        for (unsigned i = 0; i < sizeof(session); ++i)
            if (mold[i] != session[i])
                return 2;
        if (be64(mold + 10) != sequence)
            return 3;

        unsigned count = be16(mold + 18);
        if (count == 0xffff)
            return payload_size == MOLD_SIZE ? 0 : 4;
        if (!valid_messages(mold + MOLD_SIZE, payload_size - MOLD_SIZE, count))
            return 4;

        uint64_t ingress = read_pair(INGRESS_LO);
        const uint8_t *next = mold + MOLD_SIZE;
        for (unsigned i = 0; i < count; ++i, ++sequence) {
            const uint8_t *message = next + 2;
            next = message + be16(next);
            if (message[0] != 'A')
                continue;
            unsigned locate = be16(message + 1);
            if (locate != 12 && locate != 500)
                continue;
            unsigned side = message[ADD_SIDE];
            uint32_t shares = be32(message + ADD_SHARES);
            uint32_t price = be32(message + ADD_PRICE);
            if (side != 'B' && side != 'S')
                return 5;
            uint32_t max_price = locate == 12 ? 105000 : 104910;
            if (side == 'S' && shares >= 100 && price != 0 && price <= max_price)
                emit_ticket(locate == 12 ? alpha : beta, price, shares < 150 ? shares : 150,
                            sequence, ticket_id++, ingress);
        }

        __asm__ volatile("" ::: "memory");
        write_reg(COMMAND, RELEASE_RX);
    }
}
