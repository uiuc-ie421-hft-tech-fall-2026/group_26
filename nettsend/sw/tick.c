#include <stdint.h>

#ifdef HOST_BUILD
#include <stdio.h>
#include <time.h>
#endif

#include "pkt.h"

#define LEVELS 64

typedef struct {
    int32_t price;
    int32_t quantity;
} PriceLevel;

typedef struct {
    PriceLevel bids[LEVELS];
    PriceLevel asks[LEVELS];
} OrderBook;

static OrderBook book;

#ifdef __riscv
static inline uint32_t read_cycles(void)
{
    uint32_t cycles;
    __asm__ volatile("rdcycle %0" : "=r"(cycles));
    return cycles;
}
#else
static inline uint32_t read_cycles(void)
{
    return 0;
}
#endif

static void update_side(PriceLevel *levels, int32_t price, int32_t quantity)
{
    for (int i = 0; i < LEVELS; i++) {
        if (levels[i].price == price) {
            levels[i].quantity = quantity;
            return;
        }
        if (levels[i].quantity == 0) {
            levels[i].price = price;
            levels[i].quantity = quantity;
            return;
        }
    }
}

static int32_t best_bid(const OrderBook *ob)
{
    int32_t best = 0;
    for (int i = 0; i < LEVELS; i++) {
        if (ob->bids[i].quantity != 0 && ob->bids[i].price > best)
            best = ob->bids[i].price;
    }
    return best;
}

static int32_t best_ask(const OrderBook *ob)
{
    int32_t best = 2147483647;
    for (int i = 0; i < LEVELS; i++) {
        if (ob->asks[i].quantity != 0 && ob->asks[i].price < best)
            best = ob->asks[i].price;
    }
    return best;
}

volatile int32_t result;
volatile uint32_t total_cycles;
volatile uint32_t cycles_per_message;
volatile uint32_t parsed_side;
volatile uint32_t parsed_price;
volatile uint32_t parsed_qty;

static void parse_and_update(void)
{
    uint32_t side = pkt_lb(OFF_SIDE);
    int32_t price = (int32_t)pkt_lw(OFF_PRICE);
    int32_t quantity = (int32_t)pkt_lw(OFF_QTY);

    parsed_side = side;
    parsed_price = (uint32_t)price;
    parsed_qty = (uint32_t)quantity;

    if (side == 0)
        update_side(book.bids, price, quantity);
    else
        update_side(book.asks, price, quantity);

    result = best_bid(&book) + best_ask(&book);
}

int main(void)
{
    uint32_t start = read_cycles();
    parse_and_update();
    uint32_t end = read_cycles();

    total_cycles = end - start;
    cycles_per_message = total_cycles;

#ifdef HOST_BUILD
    {
        enum { HOST_ITERS = 10000 };
        struct timespec t0, t1;
        uint64_t host_ns;

        clock_gettime(CLOCK_MONOTONIC, &t0);
        for (int i = 0; i < HOST_ITERS; i++)
            parse_and_update();
        clock_gettime(CLOCK_MONOTONIC, &t1);
        host_ns = (uint64_t)(t1.tv_sec - t0.tv_sec) * 1000000000ull +
                  (uint64_t)(t1.tv_nsec - t0.tv_nsec);

        printf("side %u\n", parsed_side);
        printf("price %u\n", parsed_price);
        printf("quantity %u\n", parsed_qty);
        printf("best_bid %d\n", best_bid(&book));
        printf("best_ask %d\n", best_ask(&book));
        printf("messages 1\n");
        printf("host_iters %d\n", HOST_ITERS);
        printf("host_ns %llu\n", (unsigned long long)host_ns);
        printf("ns_per_message %llu\n", (unsigned long long)(host_ns / HOST_ITERS));
        printf("rdcycle %u\n", total_cycles);
        printf("cycles_per_message %u\n", cycles_per_message);

        if (parsed_side != EXPECT_SIDE || parsed_price != EXPECT_PRICE ||
            parsed_qty != EXPECT_QTY || best_bid(&book) != EXPECT_PRICE) {
            return 1;
        }
    }
#endif

    return 0;
}
