package ethernet_types;

    struct packed {
        logic [55:0]  preamble;
        logic [7:0]   sfd;
        logic [47:0]  dst;
        logic [47:0]  src;
        logic [15:0]  len;
        logic [367:0] data; //46-1500 bytes
        logic [31:0]  crc;
    } frame_type;

endpackage : ethernet_types