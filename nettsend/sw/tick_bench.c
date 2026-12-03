#ifdef HOST_BUILD
#define _POSIX_C_SOURCE 200809L
#endif

#include <stdint.h>

#ifdef HOST_BUILD
#include <stdio.h>
#include <time.h>
#endif

#include "frame_data.h"
#ifdef SPOT_PKT_ISA
#include "pkt.h"
#else
// The legacy benchmark uses whole frames, like the AXI feeder.
static const volatile uint8_t *current_frame;
static uint32_t pkt_lb(uint32_t offset) { return current_frame[offset]; }
static uint32_t pkt_lw(uint32_t offset)
{
    uint32_t hi = ((uint32_t)current_frame[offset] << 8) | current_frame[offset + 1];
    uint32_t lo = ((uint32_t)current_frame[offset + 2] << 8) | current_frame[offset + 3];
    return (hi << 16) | lo;
}
#endif

#define LEVELS 64
#define MAILBOX_MAGIC 0x4e534d42u /* 'NSMB' */

typedef struct {
    uint32_t price;
    uint32_t quantity;
} PriceLevel;

typedef struct {
    PriceLevel bids[LEVELS];
    PriceLevel asks[LEVELS];
} OrderBook;

typedef struct {
    uint32_t cycles;
    uint32_t instret;
} MsgStat;

typedef struct {
    uint32_t magic;
    uint32_t frame_count;
    uint32_t best_bid;
    uint32_t best_ask;
    uint32_t total_cycles;
    uint32_t total_instret;
    MsgStat per_msg[FRAME_COUNT];
} Mailbox;

static OrderBook book;

volatile Mailbox mailbox;

#ifdef __riscv
static inline uint32_t read_cycles(void)
{
    uint32_t cycles;
    __asm__ volatile("rdcycle %0" : "=r"(cycles) :: "memory");
    return cycles;
}

static inline uint32_t read_instret(void)
{
    uint32_t v;
    __asm__ volatile("rdinstret %0" : "=r"(v) :: "memory");
    return v;
}
#else
static inline uint32_t read_cycles(void) { return 0; }
static inline uint32_t read_instret(void) { return 0; }
#endif

static void clear_side(PriceLevel *levels, uint32_t price)
{
    for (int i = 0; i < LEVELS; i++) {
        if (levels[i].quantity != 0 && levels[i].price == price) {
            levels[i].price = 0;
            levels[i].quantity = 0;
            return;
        }
    }
}

static void update_side(PriceLevel *levels, uint32_t price, uint32_t quantity)
{
    if (quantity == 0) {
        clear_side(levels, price);
        return;
    }
    PriceLevel *available = 0;
    for (int i = 0; i < LEVELS; i++) {
        if (levels[i].quantity && levels[i].price == price) {
            levels[i].quantity = quantity;
            return;
        }
        if (!available && levels[i].quantity == 0)
            available = &levels[i];
    }
    if (available) {
        available->price = price;
        available->quantity = quantity;
    }
}

static uint32_t best_bid(const OrderBook *ob)
{
    uint32_t best = 0;
    for (int i = 0; i < LEVELS; i++) {
        if (ob->bids[i].quantity != 0 && ob->bids[i].price > best)
            best = ob->bids[i].price;
    }
    return best;
}

static uint32_t best_ask(const OrderBook *ob)
{
    uint32_t best = 0;
    int found = 0;
    for (int i = 0; i < LEVELS; i++) {
        if (ob->asks[i].quantity != 0) {
            if (!found || ob->asks[i].price < best) {
                best = ob->asks[i].price;
                found = 1;
            }
        }
    }
    return best;
}

volatile uint32_t total_cycles;
volatile uint32_t cycles_per_message;
volatile uint32_t parsed_side;
volatile uint32_t parsed_price;
volatile uint32_t parsed_qty;

static void parse_and_update(void)
{
    uint32_t msg_type = pkt_lb(OFF_MSG_TYPE);
    uint32_t side = pkt_lb(OFF_SIDE);
    uint32_t price = (uint32_t)pkt_lw(OFF_PRICE);
    uint32_t quantity = (uint32_t)pkt_lw(OFF_QTY);

    parsed_side = side;
    parsed_price = (uint32_t)price;
    parsed_qty = (uint32_t)quantity;

    PriceLevel *levels = (side == 0) ? book.bids : book.asks;
    if (msg_type == MSG_TYPE_DEL)
        clear_side(levels, price);
    else
        update_side(levels, price, quantity);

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
        current_frame = all_frame_bytes[i];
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
    run_sequence();

#ifdef HOST_BUILD
    {
        enum { HOST_ITERS = 100 };
        struct timespec t0, t1;
        uint64_t host_ns;

        /* Reset book and re-run for host timing. */
        for (int i = 0; i < LEVELS; i++) {
            book.bids[i].price = book.bids[i].quantity = 0;
            book.asks[i].price = book.asks[i].quantity = 0;
        }

        clock_gettime(CLOCK_MONOTONIC, &t0);
        for (int iter = 0; iter < HOST_ITERS; iter++) {
            for (int i = 0; i < LEVELS; i++) {
                book.bids[i].price = book.bids[i].quantity = 0;
                book.asks[i].price = book.asks[i].quantity = 0;
            }
            run_sequence();
        }
        clock_gettime(CLOCK_MONOTONIC, &t1);
        host_ns = (uint64_t)(t1.tv_sec - t0.tv_sec) * 1000000000ull +
                  (uint64_t)(t1.tv_nsec - t0.tv_nsec);

        printf("messages %u\n", FRAME_COUNT);
        printf("best_bid %u\n", mailbox.best_bid);
        printf("best_ask %u\n", mailbox.best_ask);
        printf("expect_best_bid %u\n", EXPECT_BEST_BID);
        printf("expect_best_ask %u\n", EXPECT_BEST_ASK);
        printf("host_iters %d\n", HOST_ITERS);
        printf("host_ns %llu\n", (unsigned long long)host_ns);
        printf("ns_per_message %llu\n",
               (unsigned long long)(host_ns / (HOST_ITERS * FRAME_COUNT)));
        printf("total_cycles %u\n", mailbox.total_cycles);
        printf("cycles_per_message %u\n", cycles_per_message);
        for (uint32_t i = 0; i < FRAME_COUNT; i++) {
            printf("msg %u cycles %u instret %u\n", i,
                   mailbox.per_msg[i].cycles, mailbox.per_msg[i].instret);
        }

        if (mailbox.best_bid != EXPECT_BEST_BID ||
            mailbox.best_ask != EXPECT_BEST_ASK) {
            return 1;
        }
    }
#endif

    return 0;
}
