// Blocking CPU-local register port. Writes take effect on a successful response
// edge. A reset cancels any pending response and side effect.
module nettsend_mmio
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
(
    input logic clk, rst,
    input logic [31:0] mmio_addr, mmio_wdata,
    input logic [3:0] mmio_rmask, mmio_wmask,
    output logic [31:0] mmio_rdata,
    output logic mmio_resp, mmio_error,

    input message_context_t pkt_context,
    input pkt_fault_t pkt_read_fault,
    input logic occupied_release, read_fault_event,
    input logic [15:0] occupancy, tx_occupancy,
    input send_reason_t send_reason,
    input logic [63:0] send_successes, send_rejections,
    input logic tx_complete,
    input logic configured, armed, session_closed, resync_ready,
    input logic [31:0] epoch, feed_fault,
    input rx_stats_t capture_stats,
    input feed_stats_t feed_stats,
    output logic arm, disarm, apply_config,
    output ticket_staging_t ticket_staging
);
    localparam logic [31:0] TELEM_BASE = NETTSEND_REG_TELEM_RX_FRAMES_LO;
    localparam logic [31:0] TELEM_LAST = NETTSEND_REG_TELEM_TX_QUEUE_HIGH_WATER_HI;
    localparam int TELEM_COUNT = (TELEM_LAST - TELEM_BASE + 4) / 8;
    localparam int TELEM_INDEX_BITS = $clog2(TELEM_COUNT);
    typedef enum logic [2:0] {NONE, SIDE, PRICE, QUANTITY, ARM, DISARM, RESYNC} write_t;

    logic pending, saved_error, accept, success, decoded_error, snapshot_read, telemetry_word;
    logic [31:0] offset, decoded_data, saved_wdata, telemetry_offset;
    logic [TELEM_COUNT-1:0][63:0] live, snapshot;
    logic [TELEM_INDEX_BITS-1:0] telemetry_index;
    logic [63:0] releases, read_faults, high_water, current_high_water, tx_high_water, current_tx_high_water;
    logic [63:0] tx_packets;
    write_t decoded_write, saved_write;

    function automatic logic [63:0] sat_sum(input logic [63:0] left, right);
        logic [64:0] total;
        total = {1'b0, left} + {1'b0, right};
        return total[64] ? '1 : total[63:0];
    endfunction

    assign current_high_water = {48'd0, occupancy} > high_water ? {48'd0, occupancy} : high_water;
    assign current_tx_high_water = {48'd0, tx_occupancy} > tx_high_water ? {48'd0, tx_occupancy} : tx_high_water;
    assign live[(NETTSEND_REG_TELEM_RX_FRAMES_LO - TELEM_BASE)/8] = capture_stats.frames;
    assign live[(NETTSEND_REG_TELEM_ACCEPTED_FRAMES_LO - TELEM_BASE)/8] = feed_stats.accepted_frames;
    assign live[(NETTSEND_REG_TELEM_MALFORMED_FRAMES_LO - TELEM_BASE)/8] =
        sat_sum(capture_stats.invalid_frames, feed_stats.invalid_frames);
    assign live[(NETTSEND_REG_TELEM_RX_OVERFLOW_LO - TELEM_BASE)/8] = feed_stats.overflow;
    assign live[(NETTSEND_REG_TELEM_FILTERED_MESSAGES_LO - TELEM_BASE)/8] = feed_stats.messages_filtered;
    assign live[(NETTSEND_REG_TELEM_SEQUENCE_FAULTS_LO - TELEM_BASE)/8] =
        sat_sum(sat_sum(feed_stats.gaps, feed_stats.overlaps), feed_stats.session_faults);
    assign live[(NETTSEND_REG_TELEM_RELEASED_MESSAGES_LO - TELEM_BASE)/8] = releases;
    assign live[(NETTSEND_REG_TELEM_READ_FAULTS_LO - TELEM_BASE)/8] = read_faults;
    assign live[(NETTSEND_REG_TELEM_SEND_SUCCESSES_LO - TELEM_BASE)/8] = send_successes;
    assign live[(NETTSEND_REG_TELEM_SEND_REJECTIONS_LO - TELEM_BASE)/8] = send_rejections;
    assign live[(NETTSEND_REG_TELEM_TX_PACKETS_LO - TELEM_BASE)/8] = tx_packets;
    assign live[(NETTSEND_REG_TELEM_RX_QUEUE_HIGH_WATER_LO - TELEM_BASE)/8] = current_high_water;
    assign live[(NETTSEND_REG_TELEM_TX_QUEUE_HIGH_WATER_LO - TELEM_BASE)/8] = current_tx_high_water;

    assign offset = mmio_addr - NETTSEND_MMIO_BASE;
    assign telemetry_word = offset >= TELEM_BASE && offset <= TELEM_LAST;
    assign telemetry_offset = offset - TELEM_BASE;
    assign telemetry_index = TELEM_INDEX_BITS'(telemetry_offset >> 3);
    assign accept = !rst && !pending && ((|mmio_rmask) || (|mmio_wmask));
    assign mmio_resp = !rst && pending;
    assign mmio_error = mmio_resp && (saved_error ||
                       (saved_write == RESYNC && (!resync_ready || armed || occupancy != 0)) ||
                       (saved_write == ARM && (!configured || feed_fault != 0 || session_closed)));
    assign success = mmio_resp && !mmio_error;
    assign arm = success && saved_write == ARM;
    assign disarm = success && saved_write == DISARM;
    assign apply_config = success && saved_write == RESYNC;

    always_comb begin
        decoded_data = 0;
        decoded_write = NONE;
        decoded_error = 0;
        snapshot_read = 0;
        if (offset >= NETTSEND_MMIO_SIZE || offset[1:0] != 0) decoded_error = 1;
        else if (mmio_rmask == 4'hf && mmio_wmask == 0) begin
            case (offset)
                NETTSEND_REG_ISA_VERSION: decoded_data = NETTSEND_ISA_VERSION;
                NETTSEND_REG_STATUS:
                    decoded_data = (pkt_context.valid ? NETTSEND_STATUS_MESSAGE_VALID : 32'd0) |
                                   (armed ? NETTSEND_STATUS_ARMED : 32'd0) |
                                   (feed_fault != 0 ? NETTSEND_STATUS_FEED_FAULT : 32'd0) |
                                   (pkt_read_fault != NETTSEND_READ_OK ? NETTSEND_STATUS_READ_FAULT : 32'd0);
                NETTSEND_REG_MESSAGE_LENGTH:
                    if (pkt_context.valid) decoded_data = {16'd0, pkt_context.descriptor.message_length};
                NETTSEND_REG_MESSAGE_TYPE_LOCATE:
                    if (pkt_context.valid)
                        decoded_data = {pkt_context.descriptor.stock_locate, 8'd0, pkt_context.descriptor.message_type};
                NETTSEND_REG_SEQUENCE_LO:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.feed_sequence[31:0];
                NETTSEND_REG_SEQUENCE_HI:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.feed_sequence[63:32];
                NETTSEND_REG_EPOCH: decoded_data = epoch;
                NETTSEND_REG_SEND_REASON: decoded_data = 32'(send_reason);
                NETTSEND_REG_INGRESS_TIMESTAMP_LO:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.ingress_timestamp[31:0];
                NETTSEND_REG_INGRESS_TIMESTAMP_HI:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.ingress_timestamp[63:32];
                NETTSEND_REG_SYMBOL_LO:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.symbol[31:0];
                NETTSEND_REG_SYMBOL_HI:
                    if (pkt_context.valid) decoded_data = pkt_context.descriptor.symbol[63:32];
                NETTSEND_REG_QUEUE_OCCUPANCY: decoded_data = {tx_occupancy, occupancy};
                NETTSEND_REG_TICKET_SIDE: decoded_data = {31'd0, ticket_staging.side};
                NETTSEND_REG_TICKET_PRICE: decoded_data = ticket_staging.price;
                NETTSEND_REG_TICKET_QUANTITY: decoded_data = ticket_staging.quantity;
                NETTSEND_REG_CONTROL: decoded_data = armed ? NETTSEND_CONTROL_ARM : 32'd0;
                NETTSEND_REG_FEED_FAULT: decoded_data = feed_fault;
                TELEM_BASE: begin
                    snapshot_read = 1;
                    decoded_data = capture_stats.frames[31:0];
                end
                default: begin
                    if (telemetry_word)
                        decoded_data = offset[2] ? snapshot[telemetry_index][63:32] : snapshot[telemetry_index][31:0];
                    else decoded_error = 1;
                end
            endcase
        end else if (mmio_wmask == 4'hf && mmio_rmask == 0) begin
            case (offset)
                NETTSEND_REG_TICKET_SIDE:
                    if (mmio_wdata[31:1] == 0) decoded_write = SIDE;
                    else decoded_error = 1;
                NETTSEND_REG_TICKET_PRICE: decoded_write = PRICE;
                NETTSEND_REG_TICKET_QUANTITY: decoded_write = QUANTITY;
                NETTSEND_REG_CONTROL:
                    if (mmio_wdata == 0) decoded_write = DISARM;
                    else if (mmio_wdata == NETTSEND_CONTROL_ARM) decoded_write = ARM;
                    else decoded_error = 1;
                NETTSEND_REG_RESYNC:
                    if (mmio_wdata == 1) decoded_write = RESYNC;
                    else decoded_error = 1;
                default: decoded_error = 1;
            endcase
        end else decoded_error = 1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            pending <= 0;
            saved_error <= 0;
            saved_write <= NONE;
            saved_wdata <= 0;
            mmio_rdata <= 0;
            snapshot <= '0;
            ticket_staging <= '0;
            releases <= 0;
            read_faults <= 0;
            high_water <= 0;
            tx_high_water <= 0;
            tx_packets <= 0;
        end else begin
            pending <= accept;
            if (accept) begin
                saved_error <= decoded_error;
                saved_write <= decoded_write;
                saved_wdata <= mmio_wdata;
                mmio_rdata <= decoded_data;
                if (snapshot_read) snapshot <= live;
            end
            if (success) case (saved_write)
                SIDE: ticket_staging.side <= ticket_side_t'(saved_wdata[0]);
                PRICE: ticket_staging.price <= saved_wdata;
                QUANTITY: ticket_staging.quantity <= saved_wdata;
                RESYNC: ticket_staging <= '0;
                default: ;
            endcase
            if (occupied_release) releases <= add_count(releases, 16'd1);
            if (read_fault_event) read_faults <= add_count(read_faults, 16'd1);
            high_water <= current_high_water;
            tx_high_water <= current_tx_high_water;
            if (tx_complete) tx_packets <= add_count(tx_packets, 16'd1);
        end
    end
endmodule
