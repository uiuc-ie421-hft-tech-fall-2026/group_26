#ifndef FRAME_DATA_H
#define FRAME_DATA_H

#include <stdint.h>

#define FRAME_LEN 52
#define FRAME_COUNT 32
#define MAX_FRAMES 64
#define OFF_ETH_TYPE 12
#define OFF_IP_PROTO 23
#define OFF_MSG_TYPE 42
#define OFF_SIDE 43
#define OFF_PRICE 44
#define OFF_QTY 48
#define MSG_TYPE_ADD 0x41
#define MSG_TYPE_DEL 0x44
#define EXPECT_PRICE 10000
#define EXPECT_QTY 100
#define EXPECT_SIDE 0
#define EXPECT_BEST_BID 10005
#define EXPECT_BEST_ASK 10010

#endif
