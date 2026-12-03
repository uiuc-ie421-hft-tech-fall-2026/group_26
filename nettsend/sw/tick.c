#ifdef HOST_BUILD
#define _POSIX_C_SOURCE 200809L
#include <inttypes.h>
#include <stdio.h>
#include <time.h>
#endif
#include <stdint.h>

#include "pkt.h"

#define LEVELS 64
#define WORKLOAD_PENDING UINT32_MAX

#ifdef NETTSEND_PACKET_V1
#define MESSAGE_ORIGIN OFF_MSG_TYPE
#else
#define MESSAGE_ORIGIN 0
#endif

typedef struct {
    uint32_t price;
    uint32_t quantity;
} PriceLevel;

static PriceLevel bids[LEVELS];
static PriceLevel asks[LEVELS];

volatile uint32_t workload_status = WORKLOAD_PENDING;
volatile uint32_t total_cycles;
volatile uint32_t cycles_per_message;
volatile uint32_t parsed_side;
volatile uint32_t parsed_price;
volatile uint32_t parsed_qty;
volatile uint32_t best_bid_price;
volatile uint32_t best_ask_price;
#ifdef NETTSEND_PACKET_V1
volatile uint32_t messages_seen;
volatile uint32_t messages_rejected;
#endif

// Zero price denotes an empty side. Valid inputs have nonzero price and quantity.
static uint32_t best_price(const PriceLevel *levels, int ask)
{
    uint32_t best = 0;
    for (int i = 0; i < LEVELS; i++) {
        uint32_t price = levels[i].price;
        if (levels[i].quantity && (!best || (ask ? price < best : price > best)))
            best = price;
    }
    return best;
}

static void update_side(PriceLevel *levels, uint32_t price, uint32_t quantity)
{
    if (quantity == 0) {
        clear_side(levels, price);
        return;
    }
    for (int i = 0; i < LEVELS; i++) {
        if (levels[i].price == price || levels[i].quantity == 0) {
            levels[i].price = price;
            levels[i].quantity = quantity;
            return;
        }
    }
}

static __attribute__((noinline)) int parse_and_update(void)
{
    uint32_t type = pkt_lb(OFF_MSG_TYPE - MESSAGE_ORIGIN);
    uint32_t side = pkt_lb(OFF_SIDE - MESSAGE_ORIGIN);
    uint32_t price = pkt_lw(OFF_PRICE - MESSAGE_ORIGIN);
    uint32_t quantity = pkt_lw(OFF_QTY - MESSAGE_ORIGIN);

    parsed_side = side;
    parsed_price = price;
    parsed_qty = quantity;
    if (type != 'A' || side > 1 || !price || !quantity)
        return 1;
#ifdef NETTSEND_PACKET_V1
    if (pkt_status_word() & NETTSEND_STATUS_READ_FAULT)
        return 1;
#endif

    update_side(side == 0 ? bids : asks, price, quantity);
    best_bid_price = best_price(bids, 0);
    best_ask_price = best_price(asks, 1);
    return 0;
}

#ifdef HOST_BUILD
volatile uint8_t _packet_image[FRAME_LEN];

int main(int argc, char **argv)
{
    uint8_t input[FRAME_LEN];
    if (argc > 2)
        return 2;
    if (argc == 2) {
        FILE *frame = fopen(argv[1], "rb");
        if (!frame)
            return 2;
        size_t count = fread(input, 1, sizeof(input), frame);
        int extra = fgetc(frame);
        int failed = ferror(frame);
        fclose(frame);
        if (count != FRAME_LEN || extra != EOF || failed)
            return 2;
    }
    for (unsigned i = 0; i < FRAME_LEN; i++)
        _packet_image[i] = argc == 2 ? input[i] : frame_bytes[i];

    workload_status = (uint32_t)parse_and_update();
    if (workload_status)
        return (int)workload_status;

    enum { HOST_ITERS = 10000 };
    struct timespec start, end;
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (int i = 0; i < HOST_ITERS; i++)
        parse_and_update();
    clock_gettime(CLOCK_MONOTONIC, &end);
    int64_t ns = (end.tv_sec - start.tv_sec) * INT64_C(1000000000) + end.tv_nsec - start.tv_nsec;

    printf("side %" PRIu32 "\nprice %" PRIu32 "\nquantity %" PRIu32 "\n", parsed_side, parsed_price, parsed_qty);
    printf("best_bid %" PRIu32 "\nbest_ask %" PRIu32 "\n", best_bid_price, best_ask_price);
    printf("messages 1\nhost_iters %d\nhost_ns %" PRId64 "\nns_per_message %" PRId64 "\n",
           HOST_ITERS, ns, ns / HOST_ITERS);

    if (argc == 1 && (parsed_side != EXPECT_SIDE || parsed_price != EXPECT_PRICE ||
                      parsed_qty != EXPECT_QTY || best_bid_price != EXPECT_PRICE))
        return 1;
    return 0;
}
#else
static inline uint32_t read_cycles(void)
{
    uint32_t cycles;
    __asm__ volatile("rdcycle %0" : "=r"(cycles) :: "memory");
    return cycles;
}

static void run_sequence(void)
{
    uint32_t sum_c = 0;
    uint32_t sum_i = 0;

    mailbox.magic = MAILBOX_MAGIC;
    mailbox.frame_count = FRAME_COUNT;

    for (uint32_t i = 0; i < FRAME_COUNT; i++) {
#ifdef SPOT_PKT_ISA
        while (!pkt_valid()) {
        }
#else
        pkt_set_frame(all_frame_bytes[i]);
#endif
        uint32_t c0 = read_cycles();
        uint32_t i0 = read_instret();
        parse_and_update();
#ifdef SPOT_PKT_ISA
        pkt_pop();
#endif
        uint32_t c1 = read_cycles();
        uint32_t i1 = read_instret();
        uint32_t dc = c1 - c0;
        uint32_t di = i1 - i0;
        mailbox.per_msg[i].cycles = dc;
        mailbox.per_msg[i].instret = di;
        sum_c += dc;
        sum_i += di;
    }

    mailbox.best_bid = (uint32_t)best_bid(&book);
    mailbox.best_ask = (uint32_t)best_ask(&book);
    mailbox.total_cycles = sum_c;
    mailbox.total_instret = sum_i;
    total_cycles = sum_c;
    cycles_per_message = FRAME_COUNT ? (sum_c / FRAME_COUNT) : 0;
}

int main(void)
{
    if (workload_status != WORKLOAD_PENDING)
        return 2;

    uint32_t start = read_cycles();
#ifdef NETTSEND_PACKET_V1
    uint32_t seen = 0;
    uint32_t rejected = 0;
    while (pkt_valid()) {
        // Check the full body first so the ordinary-load parser cannot piece
        // together a partial field from successful individual byte loads.
        if (pkt_len() != FRAME_LEN - OFF_MSG_TYPE || parse_and_update())
            rejected++;
        seen++;
        pkt_pop();
    }
    int status = 0;
#else
    int status = parse_and_update();
#endif
    uint32_t end = read_cycles();

    total_cycles = end - start;
#ifdef NETTSEND_PACKET_V1
    messages_seen = seen;
    messages_rejected = rejected;
    // Store the average outside the measured region using RV32I operations.
    uint32_t remaining = total_cycles;
    uint32_t average = 0;
    if (seen != 0) {
        for (unsigned bit = 32; bit-- != 0;) {
            if ((remaining >> bit) >= seen) {
                remaining -= seen << bit;
                average |= UINT32_C(1) << bit;
            }
        }
    }
    cycles_per_message = average;
#else
    cycles_per_message = total_cycles;
#endif
    workload_status = (uint32_t)status;
    return status;
}
#endif
