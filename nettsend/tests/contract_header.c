/* Independent software expectations for the version 1 interface. */
#include "nettsend_v1.h"

_Static_assert(NETTSEND_ISA_VERSION == 1, "version");
_Static_assert(NETTSEND_CUSTOM_OPCODE == 0x0b, "custom opcode");
_Static_assert(NETTSEND_PKT_LBU == 0 && NETTSEND_PKT_LHU == 1 && NETTSEND_PKT_LW == 2, "read encodings");
_Static_assert(NETTSEND_PKT_POP == 5 && NETTSEND_NET_SEND == 6 && NETTSEND_PKT_RESERVED == 7, "side effects");
_Static_assert(NETTSEND_MMIO_BASE == 0x40000000 && NETTSEND_MMIO_SIZE == 4096, "MMIO region");
_Static_assert(NETTSEND_REG_SEND_REASON == 0x01c && NETTSEND_REG_CONTROL == 0x200, "register offsets");
_Static_assert(NETTSEND_SEND_OK == 0 && NETTSEND_SEND_DUPLICATE == 5, "send reasons");
_Static_assert(NETTSEND_TICKET_MAGIC == 0x4e545344, "wire magic NTSD");
_Static_assert(NETTSEND_TICKET_BYTES == 56, "payload size");
_Static_assert(NETTSEND_TICKET_TRIGGER_SEQUENCE_SIZE == 8, "full sequence");
_Static_assert(NETTSEND_TICKET_INGRESS_TIMESTAMP_OFFSET + NETTSEND_TICKET_INGRESS_TIMESTAMP_SIZE == NETTSEND_TICKET_BYTES, "final field bounds");
_Static_assert(NETTSEND_REG_TELEM_RX_FRAMES_LO == 0x300 && NETTSEND_REG_TELEM_RX_FRAMES_HI == 0x304, "counter halves");

int main(void) { return 0; }
