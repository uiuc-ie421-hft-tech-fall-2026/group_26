interface ns_tx_if(input logic clk);
    import nettsend_v1_pkg::*;
    import rx_pkg::*;

    logic rst;
    logic [63:0] timestamp;
    logic tx_permitted;
    logic [31:0] epoch;
    message_context_t pkt_context;
    pkt_fault_t pkt_read_fault;
    feed_symbol_t active_symbols[2];

    logic send_valid, send_ready;
    send_request_t send_req;
    logic send_rsp_valid, send_rsp_ready;
    send_response_t send_rsp;
    send_reason_t send_reason;
    logic [63:0] send_successes, send_rejections;
    logic ticket_id_exhausted;

    logic tx_valid, tx_ready;
    ticket_command_t tx_command;
    logic [15:0] tx_occupancy;
    logic m_valid, m_ready, m_sop, m_eop;
    logic [127:0] m_data;
    logic [15:0] m_keep;
    logic tx_busy, tx_launch, tx_complete;
    logic [63:0] tx_launch_timestamp;
    ticket_command_t tx_launch_command;
endinterface
