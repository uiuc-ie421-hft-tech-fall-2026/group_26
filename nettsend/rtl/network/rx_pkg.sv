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
        logic [63:0] invalid_frames;
    } rx_stats_t;

    typedef struct packed {
        logic [31:0] source_ip, destination_ip;
        logic [15:0] source_port, destination_port;
        logic [79:0] session;
        logic [63:0] first_sequence;
    } feed_config_t;

    typedef struct packed {
        logic enabled;
        logic [15:0] locate;
        // Symbol byte i occupies bits 8*i +: 8, as in the v1 descriptor.
        logic [63:0] symbol;
        logic [31:0] max_ticket_price, max_ticket_quantity;
    } feed_symbol_t;

    typedef struct packed {
        logic [63:0] accepted_frames, messages_admitted, messages_filtered;
        logic [63:0] unsupported_frames, foreign_frames, duplicates, heartbeats, end_sessions;
        logic [63:0] malformed, checksums, gaps, overlaps, session_faults, overflow;
        logic [63:0] invalid_frames;
    } feed_stats_t;

    typedef enum logic [2:0] {
        HEADER_OK, HEADER_UNSUPPORTED, HEADER_FOREIGN, HEADER_LENGTH, HEADER_CHECKSUM
    } frame_header_result_t;

    function automatic logic [15:0] checksum_add(input logic [15:0] sum, word);
        logic [16:0] total;
        total = {1'b0, sum} + {1'b0, word};
        return total[15:0] + {15'd0, total[16]};
    endfunction

    function automatic logic [63:0] add_count(input logic [63:0] count, input logic [15:0] delta);
        logic [64:0] total;
        total = {1'b0, count} + {49'd0, delta};
        return total[64] ? '1 : total[63:0];
    endfunction
endpackage
