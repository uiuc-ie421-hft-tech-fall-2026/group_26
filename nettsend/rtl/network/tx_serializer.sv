// The queue retains ownership while the ticket and checksums are prepared.
// Its acceptance edge is exactly the first accepted MAC-stream beat.
module tx_serializer
    import nettsend_v1_pkg::*;
    import tx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter tx_network_config_t NETWORK = NETTSEND_TX_LAB
) (
    input logic clk, rst,
    input logic [63:0] timestamp,
    input logic tx_permitted,
    input logic [31:0] epoch,
    input logic tx_valid,
    output logic tx_ready,
    input ticket_command_t tx_command,

    output logic m_valid,
    input logic m_ready,
    output logic [8*DATA_BYTES-1:0] m_data,
    output logic [DATA_BYTES-1:0] m_keep,
    output logic m_sop, m_eop,

    output logic tx_busy, tx_launch, tx_complete,
    output logic [63:0] tx_launch_timestamp,
    output ticket_command_t tx_launch_command
);
    localparam int TICKET_BITS = 8 * NETTSEND_TICKET_BYTES;
    localparam int UDP_WORDS_PER_CYCLE = 4;
    localparam int UDP_GROUPS = NETTSEND_TICKET_BYTES / (2 * UDP_WORDS_PER_CYCLE);
    localparam int GROUP_BITS = $clog2(UDP_GROUPS);
    localparam logic [15:0] IPV4_LENGTH = 16'(TX_IP_BYTES), UDP_LENGTH = 16'(TX_UDP_BYTES);
    localparam logic [31:0] UDP_INITIAL_SUM =
        32'(NETWORK.source_ip[31:16]) + 32'(NETWORK.source_ip[15:0]) +
        32'(NETWORK.destination_ip[31:16]) + 32'(NETWORK.destination_ip[15:0]) +
        32'd17 + 32'(UDP_LENGTH) + 32'(NETWORK.source_port) + 32'(NETWORK.destination_port) + 32'(UDP_LENGTH);
    localparam logic [159:0] IP_HEADER_WITHOUT_SUM = {
        8'h45, 8'd0, IPV4_LENGTH, 16'd0, 16'h4000, NETWORK.ttl, 8'd17,
        16'd0, NETWORK.source_ip, NETWORK.destination_ip
    };

    function automatic logic [15:0] checksum(input logic [31:0] sum);
        logic [16:0] folded;
        folded = {1'b0, sum[31:16]} + {1'b0, sum[15:0]};
        return ~(folded[15:0] + {15'd0, folded[16]});
    endfunction

    function automatic logic [15:0] ipv4_checksum(input logic [159:0] header);
        logic [31:0] total;
        total = 0;
        for (int i = 0; i < TX_IP_HEADER_BYTES/2; i++) total += 32'(header[159-16*i -: 16]);
        return checksum(total);
    endfunction

    function automatic logic [TICKET_BITS-1:0] pack_ticket(input ticket_command_t command);
        logic [TICKET_BITS-1:0] data;
        data = '0;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_MAGIC_OFFSET -: 32] = NETTSEND_TICKET_MAGIC;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_VERSION_OFFSET -: 16] = NETTSEND_TICKET_VERSION;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_FLAGS_OFFSET -: 16] = {15'd0, command.staging.side};
        data[TICKET_BITS-1-8*NETTSEND_TICKET_EPOCH_OFFSET -: 32] = command.epoch;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_TRIGGER_SEQUENCE_OFFSET -: 64] = command.trigger_sequence;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_TICKET_ID_OFFSET -: 64] = command.ticket_id;
        for (int byte_no = 0; byte_no < NETTSEND_TICKET_SYMBOL_SIZE; byte_no++)
            data[TICKET_BITS-1-8*(NETTSEND_TICKET_SYMBOL_OFFSET + byte_no) -: 8] = command.symbol[8*byte_no +: 8];
        data[TICKET_BITS-1-8*NETTSEND_TICKET_PRICE_OFFSET -: 32] = command.staging.price;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_QUANTITY_OFFSET -: 32] = command.staging.quantity;
        data[TICKET_BITS-1-8*NETTSEND_TICKET_INGRESS_TIMESTAMP_OFFSET -: 64] = command.ingress_timestamp;
        return data;
    endfunction

    typedef enum logic [1:0] {IDLE, SUM_PAYLOAD, PREPARED, STREAMING} state_t;
    state_t state;
    ticket_command_t active_command;
    logic [TICKET_BITS-1:0] payload;
    logic [8*TX_FRAME_BYTES-1:0] frame_data;
    logic [GROUP_BITS-1:0] group_index;
    logic [31:0] udp_sum, group_sum;
    logic [15:0] udp_checksum;
    logic eligible, same_head, frame_candidate;

    assign eligible = tx_valid && tx_permitted && tx_command.epoch == epoch;
    assign same_head = eligible && active_command.epoch == epoch && active_command.ticket_id == tx_command.ticket_id;
    assign payload = pack_ticket(active_command);
    always_comb begin
        group_sum = 0;
        for (int i = 0; i < UDP_WORDS_PER_CYCLE; i++)
            group_sum += 32'(payload[TICKET_BITS-1-16*(int'(group_index)*UDP_WORDS_PER_CYCLE + i) -: 16]);
    end
    assign udp_checksum = checksum(udp_sum);
    assign frame_data = {
        NETWORK.destination_mac, NETWORK.source_mac, 16'h0800,
        IP_HEADER_WITHOUT_SUM[159:80], ipv4_checksum(IP_HEADER_WITHOUT_SUM), IP_HEADER_WITHOUT_SUM[63:0],
        NETWORK.source_port, NETWORK.destination_port, UDP_LENGTH,
        udp_checksum == 0 ? 16'hffff : udp_checksum, payload
    };
    assign frame_candidate = state == PREPARED && same_head;
    assign tx_ready = tx_launch;
    assign tx_busy = !rst && state != IDLE;
    assign tx_launch_timestamp = timestamp;
    assign tx_launch_command = active_command;

    tx_stream_adapter #(.FRAME_BYTES(TX_FRAME_BYTES), .DATA_BYTES(DATA_BYTES)) stream (
        .frame_started(tx_launch), .frame_completed(tx_complete), .*
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            active_command <= '0;
            group_index <= 0;
            udp_sum <= 0;
        end else case (state)
            IDLE: if (eligible) begin
                active_command <= tx_command;
                group_index <= 0;
                udp_sum <= UDP_INITIAL_SUM;
                state <= SUM_PAYLOAD;
            end
            SUM_PAYLOAD: if (!same_head) state <= IDLE;
            else begin
                udp_sum <= udp_sum + group_sum;
                if (group_index == GROUP_BITS'(UDP_GROUPS - 1)) state <= PREPARED;
                else group_index <= group_index + 1'b1;
            end
            PREPARED: if (!same_head) state <= IDLE;
            else if (tx_launch) state <= tx_complete ? IDLE : STREAMING;
            STREAMING: if (tx_complete) state <= IDLE;
            default: state <= IDLE;
        endcase
    end

`ifndef SYNTHESIS
    initial assert (NETTSEND_TICKET_BYTES % (2 * UDP_WORDS_PER_CYCLE) == 0 && UDP_GROUPS > 1)
        else $fatal(1, "ticket layout does not fill checksum groups");
    assert property (@(posedge clk) disable iff (rst) tx_launch |-> same_head && m_sop && m_valid && m_ready)
        else $fatal(1, "ticket launched outside its eligible SOP handshake");
    assert property (@(posedge clk) disable iff (rst) state == STREAMING |-> m_valid && !m_sop)
        else $fatal(1, "in-flight ticket lost its transmit beat");
`endif
endmodule
