// Single-clock NettSend system from ingress through the MAC-facing TX stream.
// Firmware applies staged feed configuration through the v1 RESYNC register.
module nettsend_rx_system
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter int SLOT_COUNT = NETTSEND_FRAME_SLOTS,
    parameter int DESC_DEPTH = NETTSEND_RX_DESCRIPTOR_DEPTH,
    parameter int SYMBOL_COUNT = 4,
    parameter string ITCM_INIT_FILE = "",
    parameter string DTCM_INIT_FILE = "",
    parameter int TX_DEPTH = NETTSEND_TX_COMMAND_DEPTH,
    parameter logic [63:0] FIRST_TICKET_ID = 64'd1,
    parameter int TX_DATA_BYTES = DATA_BYTES,
    parameter tx_network_config_t TX_NETWORK = NETTSEND_TX_LAB
) (
    input logic clk, rst,
    input logic [63:0] timestamp,
    input logic s_valid,
    output logic s_ready,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    input logic s_sop, s_eop, s_mac_error,
    input logic [31:0] s_status,
    input logic config_valid,
    output logic config_ready,
    input feed_config_t config_data,
    input feed_symbol_t config_symbols [SYMBOL_COUNT],

    output logic configured, armed, session_closed, rx_busy,
    output logic [31:0] epoch, feed_fault,
    output logic [63:0] expected_sequence,
    output logic [15:0] occupancy,
    output ticket_staging_t ticket_staging,
    output logic m_valid,
    input logic m_ready,
    output logic [8*TX_DATA_BYTES-1:0] m_data,
    output logic [TX_DATA_BYTES-1:0] m_keep,
    output logic m_sop, m_eop,
    output logic tx_busy, tx_launch,
    output logic [63:0] tx_launch_timestamp,
    output ticket_command_t tx_launch_command,
    output logic [15:0] tx_occupancy,
    output logic halted,
    output logic [2:0] fault_code,
    output logic [31:0] fault_pc, fault_inst, fault_value,
    output logic [63:0] cycle_count, instret_count,
    output core_trace_t trace,
    output core_events_t events
);
    message_context_t pkt_context;
    logic pkt_release_valid, pkt_release_ready;
    release_request_t pkt_release;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    pkt_fault_t pkt_read_fault;
    rx_stats_t capture_stats;
    feed_stats_t feed_stats;
    feed_config_t staged_config;
    feed_symbol_t staged_symbols [SYMBOL_COUNT], active_symbols [SYMBOL_COUNT];
    logic staged_valid, cfg_ready, arm, disarm, apply_config;
    logic [31:0] mmio_addr, mmio_wdata, mmio_rdata;
    logic [3:0] mmio_rmask, mmio_wmask;
    logic mmio_resp, mmio_error;
    logic send_valid, send_ready, send_rsp_valid, send_rsp_ready, ticket_id_exhausted, tx_permitted;
    send_request_t send_req;
    send_response_t send_rsp;
    send_reason_t send_reason;
    logic [63:0] send_successes, send_rejections;
    logic tx_valid, tx_ready, tx_complete;
    ticket_command_t tx_command;

    assign config_ready = !rst && !armed && !apply_config && !arm;
    always_ff @(posedge clk) begin
        if (rst) begin
            staged_config <= '0;
            foreach (staged_symbols[i]) staged_symbols[i] <= '0;
            foreach (active_symbols[i]) active_symbols[i] <= '0;
            staged_valid <= 0;
        end else begin
            if (config_valid && config_ready) begin
                staged_config <= config_data;
                staged_symbols <= config_symbols;
                staged_valid <= 1;
            end
            if (apply_config) active_symbols <= staged_symbols;
        end
    end

    rx_feed #(.DATA_BYTES(DATA_BYTES), .SLOT_COUNT(SLOT_COUNT), .DESC_DEPTH(DESC_DEPTH),
              .SYMBOL_COUNT(SYMBOL_COUNT)) receiver (
        .cfg_valid(apply_config), .cfg_ready(cfg_ready), .cfg(staged_config), .cfg_symbols(staged_symbols),
        .release_stale(), .*
    );
    cpu_tcm #(.ITCM_INIT_FILE(ITCM_INIT_FILE), .DTCM_INIT_FILE(DTCM_INIT_FILE),
              .PACKET_V1(1'b1), .EXTERNAL_MMIO(1'b1), .ENABLE_SEND(1'b1)) cpu (
        .pkt_valid(1'b0), .pkt_len('0), .pkt_rdata('0), .pkt_addr(), .pkt_pop(), .pkt_status(), .*
    );
    tx_command_queue #(.DEPTH(TX_DEPTH), .SYMBOL_COUNT(SYMBOL_COUNT), .FIRST_TICKET_ID(FIRST_TICKET_ID)) transmitter (.*);
    tx_serializer #(.DATA_BYTES(TX_DATA_BYTES), .NETWORK(TX_NETWORK)) serializer (.*);
    nettsend_mmio registers (
        .occupied_release(pkt_release_valid && pkt_release_ready && pkt_context.valid),
        .read_fault_event(events.pkt_read_fault),
        .resync_ready(staged_valid && cfg_ready && tx_occupancy == 0 && !tx_busy), .*
    );
endmodule
