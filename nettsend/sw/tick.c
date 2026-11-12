#include <stdint.h>

#ifdef HOST_BUILD
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#endif

#include "pkt.h"

#define LEVELS 16
#define MAILBOX_MAGIC 0x4e534d42u /* 'NSMB' */
#define FLAG_EMPTY_BID 0x1u
#define FLAG_EMPTY_ASK 0x2u
#define FLAG_BOTH_SIDES 0x4u

typedef struct {
    int32_t price;
    int32_t quantity;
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
    uint32_t flags;
    uint32_t dropped;
    uint32_t missing_deletes;
    uint32_t overhead_cycles;
    MsgStat per_msg[MAX_FRAMES];
} Mailbox;

static OrderBook book;
static uint32_t g_dropped;
static uint32_t g_missing_deletes;

#ifdef __riscv
__attribute__((section(".mailbox"))) volatile Mailbox mailbox;
extern char _rx_frames_start[];
#else
static volatile Mailbox mailbox;
static uint8_t host_rx_storage[4 + MAX_FRAMES * (2 + FRAME_LEN)];
static uint8_t *host_rx_frames = host_rx_storage;
#endif

#ifdef __riscv
static inline uint32_t read_cycles(void)
{
    uint32_t cycles;
    __asm__ volatile("rdcycle %0" : "=r"(cycles));
    return cycles;
}

static inline uint32_t read_instret(void)
{
    uint32_t v;
    __asm__ volatile("rdinstret %0" : "=r"(v));
    return v;
}
#else
static inline uint32_t read_cycles(void) { return 0; }
static inline uint32_t read_instret(void) { return 0; }
#endif

static void clear_side(PriceLevel *levels, int32_t price)
{
    for (int i = 0; i < LEVELS; i++) {
        if (levels[i].price == price && levels[i].quantity != 0) {
            levels[i].price = 0;
            levels[i].quantity = 0;
            return;
        }
    }
    g_missing_deletes++;
}

static void update_side(PriceLevel *levels, int32_t price, int32_t quantity)
{
    if (quantity == 0) {
        clear_side(levels, price);
        return;
    }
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
    g_dropped++;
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
    int32_t best = 0;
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

volatile int32_t result;
volatile uint32_t total_cycles;
volatile uint32_t cycles_per_message;
volatile uint32_t parsed_side;
volatile uint32_t parsed_price;
volatile uint32_t parsed_qty;

static void parse_and_update(void)
{
    uint32_t msg_type = pkt_lb(OFF_MSG_TYPE);
    uint32_t side = pkt_lb(OFF_SIDE);
    int32_t price = (int32_t)pkt_lw(OFF_PRICE);
    int32_t quantity = (int32_t)pkt_lw(OFF_QTY);

    parsed_side = side;
    parsed_price = (uint32_t)price;
    parsed_qty = (uint32_t)quantity;

    PriceLevel *levels = (side == 0) ? book.bids : book.asks;
    if (msg_type == MSG_TYPE_DEL)
        clear_side(levels, price);
    else
        update_side(levels, price, quantity);

    {
        int32_t bb = best_bid(&book);
        int32_t ba = best_ask(&book);
        if (bb != 0 && ba != 0)
            result = ba - bb; /* spread when both sides present */
        else
            result = 0;
    }
}

static uint32_t measure_overhead(void)
{
    uint32_t c0 = read_cycles();
    uint32_t c1 = read_cycles();
    return c1 - c0;
}

static void run_sequence(uint32_t frame_count)
{
    uint32_t sum_c = 0;
    uint32_t sum_i = 0;
    uint32_t overhead;

    if (frame_count > MAX_FRAMES)
        frame_count = MAX_FRAMES;

    g_dropped = 0;
    g_missing_deletes = 0;
    overhead = measure_overhead();

    mailbox.magic = MAILBOX_MAGIC;
    mailbox.frame_count = frame_count;
    mailbox.overhead_cycles = overhead;

#ifndef SPOT_PKT_ISA
#ifdef __riscv
    pkt_reset_frames((const uint8_t *)(void *)_rx_frames_start);
#else
    pkt_reset_frames(host_rx_frames);
#endif
#endif

    for (uint32_t i = 0; i < frame_count; i++) {
#ifdef SPOT_PKT_ISA
        while (!pkt_valid()) {
        }
#else
        if (!pkt_next_frame())
            break;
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

    {
        int32_t bb = best_bid(&book);
        int32_t ba = best_ask(&book);
        uint32_t flags = 0;
        if (bb == 0)
            flags |= FLAG_EMPTY_BID;
        if (ba == 0)
            flags |= FLAG_EMPTY_ASK;
        if (bb != 0 && ba != 0)
            flags |= FLAG_BOTH_SIDES;
        mailbox.best_bid = (uint32_t)bb;
        mailbox.best_ask = (uint32_t)ba;
        mailbox.flags = flags;
    }
    mailbox.dropped = g_dropped;
    mailbox.missing_deletes = g_missing_deletes;
    mailbox.total_cycles = sum_c;
    mailbox.total_instret = sum_i;
    total_cycles = sum_c;
    /* Avoid libgcc soft-div on bare RV32I; host may compute a mean. */
    cycles_per_message = 0;
#ifdef HOST_BUILD
    cycles_per_message = frame_count ? (sum_c / frame_count) : 0;
#endif
}

#ifdef HOST_BUILD
static int load_frames_bin(const char *path)
{
    FILE *fp = fopen(path, "rb");
    size_t nread;
    uint32_t count = 0;
    size_t off = 4;

    if (!fp)
        return -1;
    memset(host_rx_storage, 0, sizeof(host_rx_storage));
    while (count < MAX_FRAMES) {
        uint8_t hdr[2];
        uint16_t flen;
        if (fread(hdr, 1, 2, fp) != 2)
            break;
        flen = (uint16_t)hdr[0] | ((uint16_t)hdr[1] << 8);
        if (flen == 0 || flen > FRAME_LEN || off + 2 + flen > sizeof(host_rx_storage))
            break;
        host_rx_storage[off] = hdr[0];
        host_rx_storage[off + 1] = hdr[1];
        nread = fread(host_rx_storage + off + 2, 1, flen, fp);
        if (nread != flen)
            break;
        off += 2 + flen;
        count++;
    }
    fclose(fp);
    host_rx_storage[0] = (uint8_t)(count & 0xff);
    host_rx_storage[1] = (uint8_t)((count >> 8) & 0xff);
    host_rx_storage[2] = (uint8_t)((count >> 16) & 0xff);
    host_rx_storage[3] = (uint8_t)((count >> 24) & 0xff);
    host_rx_frames = host_rx_storage;
    return (int)count;
}
#endif

int main(int argc, char **argv)
{
    uint32_t frame_count = FRAME_COUNT;

#ifdef HOST_BUILD
    {
        const char *path = "tests/fixtures/frames.bin";
        int n;
        if (argc > 1)
            path = argv[1];
        n = load_frames_bin(path);
        if (n <= 0) {
            fprintf(stderr, "failed to load %s\n", path);
            return 2;
        }
        frame_count = (uint32_t)n;
    }
#else
    (void)argc;
    (void)argv;
#ifdef __riscv
#ifndef SPOT_PKT_ISA
    {
        const uint8_t *hdr = (const uint8_t *)(void *)_rx_frames_start;
        frame_count = (uint32_t)hdr[0] | ((uint32_t)hdr[1] << 8) |
                      ((uint32_t)hdr[2] << 16) | ((uint32_t)hdr[3] << 24);
        if (frame_count == 0 || frame_count > MAX_FRAMES)
            frame_count = FRAME_COUNT;
    }
#else
    frame_count = FRAME_COUNT;
#endif
#endif
#endif

    run_sequence(frame_count);

#ifdef HOST_BUILD
    {
        enum { HOST_ITERS = 100 };
        struct timespec t0, t1;
        uint64_t host_ns;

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
            run_sequence(frame_count);
        }
        clock_gettime(CLOCK_MONOTONIC, &t1);
        host_ns = (uint64_t)(t1.tv_sec - t0.tv_sec) * 1000000000ull +
                  (uint64_t)(t1.tv_nsec - t0.tv_nsec);

        printf("messages %u\n", mailbox.frame_count);
        printf("best_bid %u\n", mailbox.best_bid);
        printf("best_ask %u\n", mailbox.best_ask);
        printf("flags %u\n", mailbox.flags);
        printf("dropped %u\n", mailbox.dropped);
        printf("missing_deletes %u\n", mailbox.missing_deletes);
        printf("expect_best_bid %u\n", EXPECT_BEST_BID);
        printf("expect_best_ask %u\n", EXPECT_BEST_ASK);
        printf("host_iters %d\n", HOST_ITERS);
        printf("host_ns %llu\n", (unsigned long long)host_ns);
        printf("ns_per_message %llu\n",
               (unsigned long long)(host_ns / (HOST_ITERS * (mailbox.frame_count ? mailbox.frame_count : 1))));
        printf("total_cycles %u\n", mailbox.total_cycles);
        printf("cycles_per_message %u\n", cycles_per_message);
        for (uint32_t i = 0; i < mailbox.frame_count; i++) {
            printf("msg %u cycles %u instret %u\n", i,
                   mailbox.per_msg[i].cycles, mailbox.per_msg[i].instret);
        }

        if (argc <= 1) {
            if (mailbox.best_bid != EXPECT_BEST_BID ||
                mailbox.best_ask != EXPECT_BEST_ASK) {
                return 1;
            }
        }
    }
#endif

    return 0;
}
