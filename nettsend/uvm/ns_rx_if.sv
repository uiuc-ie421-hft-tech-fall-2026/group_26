interface ns_rx_if(input logic clk);
    import nettsend_v1_pkg::*;
    import rx_pkg::*;

    logic rst;
    logic [63:0] timestamp;
    logic s_valid, s_ready;
    logic [127:0] s_data;
    logic [15:0] s_keep;
    logic s_sop, s_eop, s_mac_error;
    logic [31:0] s_status;

    logic cfg_valid, cfg_ready;
    feed_config_t cfg;
    feed_symbol_t cfg_symbols[4];
    logic arm, disarm, ticket_id_exhausted;
    logic configured, armed, session_closed, rx_busy, tx_permitted;
    logic [31:0] epoch, feed_fault;
    logic [63:0] expected_sequence;
    rx_stats_t capture_stats;
    feed_stats_t feed_stats;

    message_context_t pkt_context;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid, pkt_release_ready, release_stale;
    release_request_t pkt_release;
    logic [15:0] occupancy;
endinterface
