#include <stddef.h>
#include <stdint.h>

#include "pkt.h"

#ifndef NETTSEND_REPLAY_MAX_MESSAGES
#define NETTSEND_REPLAY_MAX_MESSAGES 64
#endif

enum {
    ADD_TYPE = 0,
    ADD_SIDE = 19,
    ADD_SHARES = 20,
    ADD_PRICE = 32,
    ADD_LENGTH = 36,
    MAX_ROUNDS = 2,
    MAX_MESSAGES = NETTSEND_REPLAY_MAX_MESSAGES,
    TELEMETRY_WORDS = (NETTSEND_REG_TELEM_TX_QUEUE_HIGH_WATER_HI - NETTSEND_REG_TELEM_RX_FRAMES_LO) / 4 + 1
};

typedef struct {
    uint32_t sequence_lo, sequence_hi;
    uint32_t timestamp_lo, timestamp_hi;
    uint32_t symbol_lo, symbol_hi;
    uint32_t type_locate, side, shares, price, staged_quantity;
    uint32_t send_result, send_reason;
} ReplayMessage;

_Static_assert(sizeof(ReplayMessage) == 52 && offsetof(ReplayMessage, staged_quantity) == 40,
               "replay record layout used by the measurement harness");

typedef struct {
    uint32_t fault, epoch, status, messages, cycles, instructions;
    uint32_t staging_side, staging_price, staging_quantity;
    uint32_t telemetry[TELEMETRY_WORDS];
} ReplayRound;

volatile uint32_t replay_rounds = 1;
volatile uint32_t replay_messages;
volatile ReplayMessage replay_records[MAX_MESSAGES];
volatile ReplayRound replay_results[MAX_ROUNDS];

static uint32_t reg_read(uint32_t offset)
{
    return *(const volatile uint32_t *)(NETTSEND_MMIO_BASE + offset);
}

static void reg_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(NETTSEND_MMIO_BASE + offset) = value;
}

static uint32_t read_cycles(void)
{
    uint32_t result;
    __asm__ volatile("rdcycle %0" : "=r"(result) :: "memory");
    return result;
}

static uint32_t read_instructions(void)
{
    uint32_t result;
    __asm__ volatile("rdinstret %0" : "=r"(result) :: "memory");
    return result;
}

static int consume_message(void)
{
    if (replay_messages >= MAX_MESSAGES || pkt_len() != ADD_LENGTH || pkt_lbu(ADD_TYPE) != 'A')
        return 1;

    volatile ReplayMessage *record = &replay_records[replay_messages];
    record->sequence_lo = reg_read(NETTSEND_REG_SEQUENCE_LO);
    record->sequence_hi = reg_read(NETTSEND_REG_SEQUENCE_HI);
    record->timestamp_lo = reg_read(NETTSEND_REG_INGRESS_TIMESTAMP_LO);
    record->timestamp_hi = reg_read(NETTSEND_REG_INGRESS_TIMESTAMP_HI);
    record->symbol_lo = reg_read(NETTSEND_REG_SYMBOL_LO);
    record->symbol_hi = reg_read(NETTSEND_REG_SYMBOL_HI);
    record->type_locate = reg_read(NETTSEND_REG_MESSAGE_TYPE_LOCATE);
    uint32_t side = pkt_lbu(ADD_SIDE);
    uint32_t shares = pkt_lw(ADD_SHARES);
    uint32_t price = pkt_lw(ADD_PRICE);
    record->side = side;
    record->shares = shares;
    record->price = price;

    uint32_t status = pkt_status_word();
    if ((status & NETTSEND_STATUS_READ_FAULT) || (side != 'B' && side != 'S'))
        return 1;
    record->send_result = 0;
    record->send_reason = 0;
    uint32_t quantity = 0;
    if ((status & NETTSEND_STATUS_ARMED) && side == 'S' && shares >= 100 && price > 0 && price <= 105000) {
        quantity = shares < 150 ? shares : 150;
        reg_write(NETTSEND_REG_TICKET_SIDE, NETTSEND_SIDE_BUY);
        reg_write(NETTSEND_REG_TICKET_PRICE, price);
        reg_write(NETTSEND_REG_TICKET_QUANTITY, quantity);
    }
    // The retirement of this single decision store marks strategy completion.
    record->staged_quantity = quantity;
    if (quantity != 0) {
        record->send_result = net_send();
        record->send_reason = reg_read(NETTSEND_REG_SEND_REASON);
    }
    pkt_pop();
    replay_messages++;
    return 0;
}

int main(void)
{
    uint32_t rounds = replay_rounds;
    if (rounds == 0 || rounds > MAX_ROUNDS || reg_read(NETTSEND_REG_ISA_VERSION) != NETTSEND_ISA_VERSION)
        return 1;

    for (uint32_t round = 0; round < rounds; round++) {
        uint32_t first_message = replay_messages;
        // The replay driver quiesces the stream between rounds.
        reg_write(NETTSEND_REG_RESYNC, 1);
        reg_write(NETTSEND_REG_CONTROL, NETTSEND_CONTROL_ARM);
        uint32_t start_cycle = read_cycles();
        uint32_t start_instruction = read_instructions();
        uint32_t status;
        for (;;) {
            if (pkt_valid()) {
                if (consume_message())
                    return 2;
                continue;
            }
            status = pkt_status_word();
            if ((status & (NETTSEND_STATUS_MESSAGE_VALID | NETTSEND_STATUS_ARMED)) == 0)
                break;
        }
        uint32_t end_cycle = read_cycles();
        uint32_t end_instruction = read_instructions();

        volatile ReplayRound *result = &replay_results[round];
        result->fault = reg_read(NETTSEND_REG_FEED_FAULT);
        result->epoch = reg_read(NETTSEND_REG_EPOCH);
        result->status = status;
        result->messages = replay_messages - first_message;
        result->cycles = end_cycle - start_cycle;
        result->instructions = end_instruction - start_instruction;
        result->staging_side = reg_read(NETTSEND_REG_TICKET_SIDE);
        result->staging_price = reg_read(NETTSEND_REG_TICKET_PRICE);
        result->staging_quantity = reg_read(NETTSEND_REG_TICKET_QUANTITY);
        for (uint32_t i = 0; i < TELEMETRY_WORDS; i++)
            result->telemetry[i] = reg_read(NETTSEND_REG_TELEM_RX_FRAMES_LO + 4 * i);
    }
    return 0;
}
