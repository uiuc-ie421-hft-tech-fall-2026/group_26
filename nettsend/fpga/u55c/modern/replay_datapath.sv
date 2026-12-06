// NettSend packet-processing datapath behind the common replay wrapper.
module replay_datapath #(
    parameter int DATA_BYTES = 16,
    parameter string ITCM_INIT_FILE = "",
    parameter string DTCM_INIT_FILE = ""
) (
    input logic clk, rst,
    input logic [63:0] timestamp, first_sequence,
    input logic s_valid, s_sop, s_eop,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    output logic s_ready,
    output logic armed, rx_busy, finished, halted,
    output logic [31:0] feed_fault, exit_status, fault_pc, fault_value,
    output logic [2:0] fault_code,
    output logic m_valid, m_eop, tx_launch,
    input logic m_ready,
    output logic [8*DATA_BYTES-1:0] m_data,
    output logic [63:0] packet_ingress
);
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;

    localparam int SYMBOL_COUNT = 4;
    localparam logic [31:0] EXIT_MAILBOX = 32'haaab_6ffc;
    feed_config_t config_data;
    feed_symbol_t config_symbols [SYMBOL_COUNT];
    logic config_sent, config_ready;
    core_trace_t trace;
    ticket_command_t launch_command;

    assign config_data = '{source_ip: 32'hc000_020a, destination_ip: 32'hef01_0203,
        source_port: 16'd16000, destination_port: 16'd17000,
        session: 80'h4e45545453454e443031, first_sequence: first_sequence};
    assign config_symbols[0] = '{enabled: 1'b1, locate: 16'd12, symbol: 64'h2020204148504c41,
        max_ticket_price: 32'd105000, max_ticket_quantity: 32'd150};
    assign config_symbols[1] = '{enabled: 1'b1, locate: 16'd500, symbol: 64'h2020202041544542,
        max_ticket_price: 32'd104910, max_ticket_quantity: 32'd150};
    assign config_symbols[2] = '0;
    assign config_symbols[3] = '0;
    assign packet_ingress = launch_command.ingress_timestamp;

    always_ff @(posedge clk) begin
        if (rst) begin
            config_sent <= 0;
            finished <= 0;
            exit_status <= 0;
        end else begin
            if (config_ready) config_sent <= 1;
            if (trace.valid && trace.mem_complete && trace.mem_wmask == 4'hf &&
                trace.mem_addr == EXIT_MAILBOX) begin
                exit_status <= trace.mem_write_data;
                finished <= 1;
            end
        end
    end

    nettsend_rx_system #(
        .DATA_BYTES(DATA_BYTES), .SYMBOL_COUNT(SYMBOL_COUNT),
        .ITCM_INIT_FILE(ITCM_INIT_FILE), .DTCM_INIT_FILE(DTCM_INIT_FILE)
    ) system_i (
        .clk, .rst, .timestamp,
        .s_valid, .s_ready, .s_data, .s_keep, .s_sop, .s_eop, .s_mac_error(1'b0), .s_status(32'd0),
        .config_valid(!config_sent), .config_ready, .config_data, .config_symbols,
        .configured(), .armed, .session_closed(), .rx_busy, .epoch(), .feed_fault,
        .expected_sequence(), .occupancy(), .ticket_staging(),
        .m_valid, .m_ready, .m_data, .m_keep(), .m_sop(), .m_eop,
        .tx_busy(), .tx_launch, .tx_launch_timestamp(), .tx_launch_command(launch_command),
        .tx_occupancy(), .halted, .fault_code, .fault_pc, .fault_inst(), .fault_value,
        .cycle_count(), .instret_count(), .trace, .events()
    );
endmodule
