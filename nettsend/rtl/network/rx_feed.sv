// Single-clock receive path up to the CPU packet context. Control uses a
// quiescent configuration handshake for the later MMIO wrapper.
module rx_feed
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter int SLOT_COUNT = NETTSEND_FRAME_SLOTS,
    parameter int SLOT_BYTES = NETTSEND_FRAME_SLOT_BYTES,
    parameter int DESC_DEPTH = NETTSEND_RX_DESCRIPTOR_DEPTH,
    parameter int SYMBOL_COUNT = 4,
    parameter logic [31:0] EPOCH_RESET = 32'd0
) (
    input logic clk, rst,
    input logic [63:0] timestamp,
    input logic s_valid,
    output logic s_ready,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    input logic s_sop, s_eop, s_mac_error,
    input logic [31:0] s_status,

    input logic cfg_valid,
    output logic cfg_ready,
    input feed_config_t cfg,
    input feed_symbol_t cfg_symbols [SYMBOL_COUNT],
    input logic arm, disarm,
    input logic ticket_id_exhausted,
    output logic configured, armed, session_closed,
    output logic rx_busy, tx_permitted,
    output logic [31:0] epoch, feed_fault,
    output logic [63:0] expected_sequence,
    output rx_stats_t capture_stats,
    output feed_stats_t feed_stats,

    output message_context_t pkt_context,
    input logic pkt_req_valid,
    output logic pkt_req_ready,
    input pkt_request_t pkt_req,
    output logic pkt_rsp_valid,
    input logic pkt_rsp_ready,
    output pkt_response_t pkt_rsp,
    input logic pkt_release_valid,
    output logic pkt_release_ready, release_stale,
    input release_request_t pkt_release,
    output logic [15:0] occupancy
);
    logic alloc_valid, alloc_ready;
    logic [7:0] alloc_slot;
    logic [63:0] alloc_generation;
    logic write_valid, write_ready, write_error;
    logic [7:0] write_slot;
    logic [63:0] write_generation;
    logic [15:0] write_offset;
    logic [8*DATA_BYTES-1:0] write_data;
    logic [DATA_BYTES-1:0] write_keep;
    logic frame_valid, frame_ready, capture_busy;
    captured_frame_t frame;
    logic [31:0] capture_fault;
    logic capture_discard_valid, parser_discard_valid, discard_valid, discard_ready, discard_error;
    logic [7:0] capture_discard_slot, parser_discard_slot, discard_slot;
    logic [63:0] capture_discard_generation, parser_discard_generation, discard_generation;
    logic group_valid, group_ready, group_error, desc_valid, desc_ready, desc_error;
    logic [7:0] group_slot;
    logic [63:0] group_generation;
    logic [15:0] group_size;
    message_descriptor_t descriptor;
    logic commit_valid, abort_valid, commit_ready, abort_ready, generation_exhausted;
    logic frame_read_valid, frame_read_ready, frame_rsp_valid, frame_rsp_ready;
    logic [7:0] frame_read_slot;
    logic [63:0] frame_read_generation;
    logic [15:0] frame_read_offset;
    pkt_width_t frame_read_width;
    pkt_fault_t frame_rsp_fault;
    logic [31:0] frame_rsp_data;

    assign discard_valid = capture_discard_valid || parser_discard_valid;
    assign discard_slot = capture_discard_valid ? capture_discard_slot : parser_discard_slot;
    assign discard_generation = capture_discard_valid ? capture_discard_generation : parser_discard_generation;

    rx_frame_capture #(.DATA_BYTES(DATA_BYTES)) capture (
        .discard_valid(capture_discard_valid), .discard_slot(capture_discard_slot),
        .discard_generation(capture_discard_generation), .stats(capture_stats), .drop_fault(capture_fault), .*
    );
    rx_feed_parser #(.DESC_DEPTH(DESC_DEPTH), .SYMBOL_COUNT(SYMBOL_COUNT), .EPOCH_RESET(EPOCH_RESET)) parser (
        .capture_busy(capture_busy || s_valid), .owner_exhausted(generation_exhausted),
        .discard_valid(parser_discard_valid), .discard_ready(discard_ready && !capture_discard_valid),
        .discard_slot(parser_discard_slot), .discard_generation(parser_discard_generation), .*
    );
    packet_ownership #(.SLOT_COUNT(SLOT_COUNT), .SLOT_BYTES(SLOT_BYTES),
        .DESC_DEPTH(DESC_DEPTH), .WRITE_BYTES(DATA_BYTES)) owner (.*);

`ifndef SYNTHESIS
    initial assert (SLOT_BYTES >= NETTSEND_MAX_FRAME_BYTES)
        else $fatal(1, "frame slots smaller than the receive envelope");
`endif
endmodule
