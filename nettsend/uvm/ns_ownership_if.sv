interface ns_ownership_if(input logic clk);
    import nettsend_v1_pkg::*;

    logic rst;
    logic alloc_valid, alloc_ready;
    logic [7:0] alloc_slot;
    logic [63:0] alloc_generation;

    logic write_valid, write_ready, write_error;
    logic [7:0] write_slot;
    logic [63:0] write_generation;
    logic [15:0] write_offset;
    logic [31:0] write_data;
    logic [3:0] write_keep;

    logic discard_valid, discard_ready, discard_error;
    logic [7:0] discard_slot;
    logic [63:0] discard_generation;

    logic group_valid, group_ready, group_error;
    logic [7:0] group_slot;
    logic [63:0] group_generation;
    logic [15:0] group_size;
    logic desc_valid, desc_ready, desc_error;
    message_descriptor_t descriptor;
    logic commit_valid, abort_valid, commit_ready, abort_ready;

    message_context_t pkt_context;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid, pkt_release_ready, release_stale;
    release_request_t pkt_release;

    logic frame_read_valid, frame_read_ready;
    logic [7:0] frame_read_slot;
    logic [63:0] frame_read_generation;
    logic [15:0] frame_read_offset;
    pkt_width_t frame_read_width;
    logic frame_rsp_valid, frame_rsp_ready;
    logic [31:0] frame_rsp_data;
    pkt_fault_t frame_rsp_fault;

    logic [15:0] occupancy;
    logic generation_exhausted;
endinterface
