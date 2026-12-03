package rx_pkg;
    typedef struct packed {
        logic [7:0] slot;
        logic [63:0] generation;
        logic [15:0] length;
        logic [63:0] ingress_timestamp;
        logic [31:0] status;
    } captured_frame_t;

    typedef struct packed {
        logic [63:0] frames;
        logic [63:0] captured;
        logic [63:0] overflow;
        logic [63:0] oversize;
        logic [63:0] malformed;
        logic [63:0] mac_errors;
        logic [63:0] internal_errors;
    } rx_stats_t;
endpackage
