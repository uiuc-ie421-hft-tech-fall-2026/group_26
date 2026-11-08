#include <stdint.h>
#include <stddef.h>

#define LEVELS 64
#define NUM_EVENTS 10000

typedef struct {
    int32_t price;
    int32_t quantity;
} PriceLevel;

typedef struct {
    PriceLevel bids[LEVELS];
    PriceLevel asks[LEVELS];
} OrderBook;

typedef struct {
    uint8_t side;      // 0 = bid, 1 = ask
    int32_t price;
    int32_t quantity;  // new quantity
} MarketEvent;

static OrderBook book;
static MarketEvent events[NUM_EVENTS];

#ifdef __riscv
static inline uint32_t read_cycles(void)
{
    uint32_t cycles;

    __asm__ volatile(
        "rdcycle %0"
        : "=r"(cycles)
    );

    return cycles;
}
#else
static inline uint32_t read_cycles(void)
{
    return 0;
}
#endif

static void update_side(
    PriceLevel *levels,
    int32_t price,
    int32_t quantity)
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

static void update_book(
    OrderBook *book,
    const MarketEvent *event)
{
    if (event->side == 0) {
        update_side(
            book->bids,
            event->price,
            event->quantity);
    }
    else {
        update_side(
            book->asks,
            event->price,
            event->quantity);
    }
}

static int32_t best_bid(const OrderBook *book)
{
    int32_t best = 0;

    for (int i = 0; i < LEVELS; i++) {
        if (book->bids[i].quantity != 0 &&
            book->bids[i].price > best) {
            best = book->bids[i].price;
        }
    }

    return best;
}

static int32_t best_ask(const OrderBook *book)
{
    int32_t best = INT32_MAX;

    for (int i = 0; i < LEVELS; i++) {
        if (book->asks[i].quantity != 0 &&
            book->asks[i].price < best) {
            best = book->asks[i].price;
        }
    }

    return best;
}

volatile int32_t result;

int main(void)
{
    /*
     * Deterministic synthetic market data.
     * Prices are stored as integer ticks instead of floats.
     */
    for (int i = 0; i < NUM_EVENTS; i++) {
        events[i].side = i & 1;

        if (events[i].side == 0)
            events[i].price = 10000 - (i % 32);
        else
            events[i].price = 10001 + (i % 32);

        events[i].quantity = 10 + (i % 100);
    }

    uint32_t start = read_cycles();

    for (int i = 0; i < NUM_EVENTS; i++) {
        update_book(&book, &events[i]);
    }

    int32_t bid = best_bid(&book);
    int32_t ask = best_ask(&book);

    uint32_t end = read_cycles();

    result = bid + ask;

    volatile uint32_t total_cycles = end - start;
    volatile uint32_t cycles_per_event =
        total_cycles / NUM_EVENTS;

    /*
     * Inspect these through simulator memory,
     * waveform, UART, or testbench.
     */
    (void)cycles_per_event;

    return 0;
}