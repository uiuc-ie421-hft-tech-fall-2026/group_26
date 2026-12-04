// Validate one privately owned slot at a time. Descriptors remain local until
// framing, integrity, and sequence checks have finished for the entire frame.
module rx_feed_parser
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DESC_DEPTH = NETTSEND_RX_DESCRIPTOR_DEPTH,
    parameter int SYMBOL_COUNT = 4,
    parameter logic [31:0] EPOCH_RESET = 32'd0
) (
    input logic clk, rst,
    input logic [63:0] timestamp,
    input logic frame_valid,
    output logic frame_ready,
    input captured_frame_t frame,
    input logic capture_busy,
    input logic [31:0] capture_fault,
    input logic owner_exhausted, ticket_id_exhausted,

    input logic cfg_valid,
    output logic cfg_ready,
    input feed_config_t cfg,
    input feed_symbol_t cfg_symbols [SYMBOL_COUNT],
    input logic arm, disarm,
    output logic configured, armed, session_closed,
    output logic rx_busy, tx_permitted,
    output logic [31:0] epoch, feed_fault,
    output logic [63:0] expected_sequence,
    output feed_stats_t feed_stats,

    output logic frame_read_valid,
    input logic frame_read_ready,
    output logic [7:0] frame_read_slot,
    output logic [63:0] frame_read_generation,
    output logic [15:0] frame_read_offset,
    output pkt_width_t frame_read_width,
    input logic frame_rsp_valid,
    output logic frame_rsp_ready,
    input logic [31:0] frame_rsp_data,
    input pkt_fault_t frame_rsp_fault,

    output logic discard_valid,
    input logic discard_ready, discard_error,
    output logic [7:0] discard_slot,
    output logic [63:0] discard_generation,
    output logic group_valid,
    input logic group_ready, group_error,
    output logic [7:0] group_slot,
    output logic [63:0] group_generation,
    output logic [15:0] group_size,
    output logic desc_valid,
    input logic desc_ready, desc_error,
    output message_descriptor_t descriptor,
    output logic commit_valid, abort_valid,
    input logic commit_ready, abort_ready,
    input logic [15:0] occupancy
);
    localparam int ENTRY_BITS = DESC_DEPTH <= 1 ? 1 : $clog2(DESC_DEPTH);
    localparam logic [7:0] ADD_ORDER = 8'h41;
    localparam logic [15:0] ADD_BYTES = 16'd36;
    typedef enum logic [3:0] {
        IDLE, READ_BEAT, READ_RESPONSE, CHECK_HEADER, CHECK_MOLD, NEXT_BLOCK,
        RESERVE, STAGE, COMMIT, DISCARD, ABORT
    } state_t;
    typedef enum logic [2:0] { PREFIX, UDP_SUM, BLOCK_LENGTH, MESSAGE_KEY, MESSAGE_SIDE } read_phase_t;
    typedef enum logic [2:0] { NONE, DATA, DUPLICATE, HEARTBEAT, END_SESSION, UNSUPPORTED, FOREIGN } disposition_t;
    state_t state, next_state;
    read_phase_t phase;
    disposition_t disposition;
    captured_frame_t active;
    feed_config_t feed_config;
    feed_symbol_t symbols [SYMBOL_COUNT];
    message_descriptor_t staged [DESC_DEPTH];
    frame_header_result_t header_result;
    logic [15:0] header [31];
    logic [15:0] ip_checksum_sum, udp_checksum_sum, udp_pseudo_sum, header_udp_end, udp_end;
    logic [15:0] read_offset, message_offset, message_length, locate, blocks_done;
    logic [15:0] count, candidates, filtered, emit_index;
    logic [16:0] block_end, next_word;
    logic [63:0] first_sequence, symbol, accepted_at;
    logic [64:0] sequence_end;
    logic [79:0] session;
    logic [7:0] message_type;
    logic [15:0] check_word, sum_with_word;
    logic [31:0] sequence_fault, local_fault, faults;
    logic control_packet, duplicate, selected, too_many, stop, quiescent, configured_now;
    logic admitted, released, clean_discard, data_done;

    rx_feed_header headers ( .frame_length(active.length), .header(header), .ip_checksum_sum(ip_checksum_sum),
        .feed_config(feed_config), .result(header_result), .udp_end(header_udp_end), .udp_pseudo_sum(udp_pseudo_sum) );

    assign session = {header[21], header[22], header[23], header[24], header[25]};
    assign first_sequence = {header[26], header[27], header[28], header[29]};
    assign count = header[30];
    assign control_packet = count == 0 || count == 16'hffff;
    assign duplicate = first_sequence < expected_sequence;
    assign sequence_end = {1'b0, first_sequence} + (control_packet ? 65'd0 : {49'd0, count});
    always_comb begin
        sequence_fault = 0;
        if (session != feed_config.session ||
            (session_closed && !(count == 16'hffff && first_sequence == expected_sequence)))
            sequence_fault = NETTSEND_FEED_FAULT_SESSION;
        else if (first_sequence > expected_sequence)
            sequence_fault = NETTSEND_FEED_FAULT_SEQUENCE_GAP;
        else if (sequence_end[64])
            sequence_fault = NETTSEND_FEED_FAULT_GENERATION_EXHAUSTED;
        else if (duplicate && sequence_end[63:0] > expected_sequence)
            sequence_fault = NETTSEND_FEED_FAULT_OVERLAP;
    end

    always_comb begin
        selected = 0;
        symbol = 0;
        for (int i = 0; i < SYMBOL_COUNT; i++)
            if (!selected && symbols[i].enabled && symbols[i].locate == locate) begin
                selected = 1;
                symbol = symbols[i].symbol;
            end
    end

    assign frame_ready = !rst && state == IDLE;
    assign rx_busy = !rst && (state != IDLE || frame_valid || capture_busy);
    assign quiescent = state == IDLE && !frame_valid && !capture_busy && occupancy == 0;
    assign stop = feed_fault != 0 || capture_fault != 0 || owner_exhausted || ticket_id_exhausted;
    assign cfg_ready = !rst && !armed && quiescent && !owner_exhausted && !ticket_id_exhausted &&
                       capture_fault == 0 && !(&epoch);
    assign configured_now = cfg_valid && cfg_ready;
    assign faults = local_fault | capture_fault |
                    ((owner_exhausted || ticket_id_exhausted || (cfg_valid && !armed && quiescent && (&epoch))) ?
                        NETTSEND_FEED_FAULT_GENERATION_EXHAUSTED : 32'd0);
    // Suppress a launch on the very edge that records an integrity fault or a close.
    assign tx_permitted = !rst && armed && !stop && faults == 0 && !disarm &&
                          !(clean_discard && disposition == END_SESSION);

    assign frame_read_valid = !rst && state == READ_BEAT;
    assign frame_rsp_ready = !rst && state == READ_RESPONSE;
    assign frame_read_slot = active.slot;
    assign frame_read_generation = active.generation;
    assign frame_read_offset = read_offset;
    always_comb begin
        case (phase)
            UDP_SUM: frame_read_width = ({1'b0, read_offset} + 17'd1 == {1'b0, udp_end}) ?
                                         NETTSEND_WIDTH_BYTE : NETTSEND_WIDTH_HALF;
            MESSAGE_KEY: frame_read_width = message_length >= 4 ? NETTSEND_WIDTH_WORD : NETTSEND_WIDTH_BYTE;
            MESSAGE_SIDE: frame_read_width = NETTSEND_WIDTH_BYTE;
            default: frame_read_width = NETTSEND_WIDTH_HALF;
        endcase
    end
    assign next_word = {1'b0, read_offset} + 17'd2;
    assign block_end = next_word + {1'b0, frame_rsp_data[15:0]};
    assign check_word = frame_read_width == NETTSEND_WIDTH_BYTE ? {frame_rsp_data[7:0], 8'd0} : frame_rsp_data[15:0];
    assign sum_with_word = checksum_add(udp_checksum_sum, check_word);
    assign message_type = frame_read_width == NETTSEND_WIDTH_WORD ? frame_rsp_data[31:24] : frame_rsp_data[7:0];

    assign group_valid = !rst && state == RESERVE && !stop;
    assign group_slot = active.slot;
    assign group_generation = active.generation;
    assign group_size = candidates;
    assign desc_valid = !rst && state == STAGE && !stop;
    always_comb begin
        descriptor = '0;
        if (emit_index < candidates) begin
            descriptor = staged[ENTRY_BITS'(emit_index)];
            descriptor.accept_timestamp = accepted_at;
        end
    end
    assign commit_valid = !rst && state == COMMIT && !stop;
    assign abort_valid = !rst && (state == ABORT || (stop && (state == COMMIT || state == STAGE)));
    assign discard_valid = !rst && state == DISCARD;
    assign discard_slot = active.slot;
    assign discard_generation = active.generation;
    assign admitted = commit_valid && commit_ready;
    assign released = discard_valid && discard_ready;
    assign clean_discard = released && !discard_error && !stop;
    assign data_done = admitted || (clean_discard && disposition == DATA);

    always_comb begin
        next_state = state;
        local_fault = 0;
        case (state)
            IDLE: if (frame_valid) begin
                if (!configured || stop) next_state = DISCARD;
                else if (frame.length < 14 || frame.length > 16'(NETTSEND_MAX_FRAME_BYTES)) begin
                    local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    next_state = DISCARD;
                end else next_state = READ_BEAT;
            end
            READ_BEAT: if (frame_read_ready) next_state = READ_RESPONSE;
            READ_RESPONSE: if (frame_rsp_valid) begin
                next_state = READ_BEAT;
                if (stop) next_state = DISCARD;
                else if (frame_rsp_fault != NETTSEND_READ_OK) local_fault = NETTSEND_FEED_FAULT_INTERNAL;
                else case (phase)
                    PREFIX: if (next_word >= 62 || next_word + 17'd2 > {1'b0, active.length})
                        next_state = CHECK_HEADER;
                    UDP_SUM: if (next_word >= {1'b0, udp_end}) begin
                        if (sum_with_word != 16'hffff) local_fault = NETTSEND_FEED_FAULT_CHECKSUM;
                        else next_state = CHECK_MOLD;
                    end
                    BLOCK_LENGTH: if (frame_rsp_data[15:0] == 0 || block_end > {1'b0, udp_end})
                        local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    else if (duplicate) next_state = NEXT_BLOCK;
                    MESSAGE_KEY: if (message_type != ADD_ORDER) next_state = NEXT_BLOCK;
                    else if (message_length != ADD_BYTES) local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    MESSAGE_SIDE: if (!(frame_rsp_data[7:0] inside {8'h42, 8'h53}))
                        local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    else next_state = NEXT_BLOCK;
                    default: local_fault = NETTSEND_FEED_FAULT_INTERNAL;
                endcase
                if (local_fault != 0) next_state = DISCARD;
            end
            CHECK_HEADER: begin
                next_state = DISCARD;
                if (!stop) case (header_result)
                    HEADER_OK: next_state = header[20] == 0 ? CHECK_MOLD : READ_BEAT;
                    HEADER_LENGTH: local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    HEADER_CHECKSUM: local_fault = NETTSEND_FEED_FAULT_CHECKSUM;
                    default: ;
                endcase
            end
            CHECK_MOLD: begin
                next_state = DISCARD;
                if (!stop) begin
                    if (control_packet && udp_end != 62) local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    else if (sequence_fault != 0) local_fault = sequence_fault;
                    else if (!control_packet) next_state = NEXT_BLOCK;
                end
            end
            NEXT_BLOCK: begin
                next_state = DISCARD;
                if (!stop) begin
                    if (blocks_done == count) begin
                        if (read_offset != udp_end) local_fault = NETTSEND_FEED_FAULT_LENGTH;
                        else if (too_many || int'(occupancy) + int'(candidates) > DESC_DEPTH)
                            local_fault = NETTSEND_FEED_FAULT_OVERFLOW;
                        else if (candidates != 0) next_state = RESERVE;
                    end else if (next_word > {1'b0, udp_end}) local_fault = NETTSEND_FEED_FAULT_LENGTH;
                    else next_state = READ_BEAT;
                end
            end
            RESERVE: if (stop) next_state = DISCARD;
            else if (group_ready) begin
                if (group_error) begin
                    next_state = DISCARD;
                    local_fault = NETTSEND_FEED_FAULT_INTERNAL;
                end else next_state = STAGE;
            end
            STAGE: if (stop) next_state = abort_ready ? IDLE : ABORT;
            else if (desc_ready) begin
                if (desc_error) begin
                    next_state = ABORT;
                    local_fault = NETTSEND_FEED_FAULT_INTERNAL;
                end else if (emit_index + 16'd1 == candidates) next_state = COMMIT;
            end
            COMMIT: if (stop) next_state = abort_ready ? IDLE : ABORT;
            else if (commit_ready) next_state = IDLE;
            ABORT: if (abort_ready) next_state = IDLE;
            DISCARD: if (discard_ready) begin
                next_state = IDLE;
                if (discard_error) local_fault = NETTSEND_FEED_FAULT_INTERNAL;
            end
            default: begin
                next_state = IDLE;
                local_fault = NETTSEND_FEED_FAULT_INTERNAL;
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            phase <= PREFIX;
            disposition <= NONE;
            active <= '0;
            read_offset <= 0;
            ip_checksum_sum <= 0;
            udp_checksum_sum <= 0;
            udp_end <= 0;
            message_offset <= 0;
            message_length <= 0;
            locate <= 0;
            blocks_done <= 0;
            candidates <= 0;
            filtered <= 0;
            emit_index <= 0;
            too_many <= 0;
            accepted_at <= 0;
        end else begin
            state <= next_state;
            if (state == IDLE && frame_valid) begin
                phase <= PREFIX;
                disposition <= NONE;
                active <= frame;
                read_offset <= 0;
                ip_checksum_sum <= 0;
                candidates <= 0;
                filtered <= 0;
                blocks_done <= 0;
                emit_index <= 0;
                too_many <= 0;
            end
            if (!stop && local_fault == 0) begin
                case (state)
                    READ_RESPONSE: if (frame_rsp_valid) case (phase)
                        PREFIX: begin
                            header[read_offset[5:1]] <= frame_rsp_data[15:0];
                            read_offset <= next_word[15:0];
                            if (read_offset >= 14 && read_offset < 34)
                                ip_checksum_sum <= checksum_add(ip_checksum_sum, frame_rsp_data[15:0]);
                        end
                        UDP_SUM: begin
                            udp_checksum_sum <= sum_with_word;
                            read_offset <= next_word[15:0];
                        end
                        BLOCK_LENGTH: begin
                            if (duplicate) begin
                                read_offset <= block_end[15:0];
                                blocks_done <= blocks_done + 16'd1;
                            end else begin
                                message_length <= frame_rsp_data[15:0];
                                message_offset <= next_word[15:0];
                                read_offset <= next_word[15:0];
                                phase <= MESSAGE_KEY;
                            end
                        end
                        MESSAGE_KEY: if (message_type == ADD_ORDER) begin
                            locate <= frame_rsp_data[23:8];
                            read_offset <= message_offset + 16'd19;
                            phase <= MESSAGE_SIDE;
                        end else begin
                            filtered <= filtered + 16'd1;
                            blocks_done <= blocks_done + 16'd1;
                            read_offset <= message_offset + message_length;
                        end
                        MESSAGE_SIDE: begin
                            blocks_done <= blocks_done + 16'd1;
                            read_offset <= message_offset + message_length;
                            if (!selected) filtered <= filtered + 16'd1;
                            else if (int'(candidates) == DESC_DEPTH) too_many <= 1;
                            else begin
                                staged[ENTRY_BITS'(candidates)] <= '{
                                    slot: active.slot, slot_generation: active.generation,
                                    message_offset: message_offset, message_length: message_length,
                                    feed_sequence: first_sequence + {48'd0, blocks_done}, epoch: epoch,
                                    message_type: ADD_ORDER, stock_locate: locate, symbol: symbol,
                                    ingress_timestamp: active.ingress_timestamp, accept_timestamp: 64'd0,
                                    status: active.status
                                };
                                candidates <= candidates + 16'd1;
                            end
                        end
                        default: ;
                    endcase
                    CHECK_HEADER: case (header_result)
                        HEADER_OK: begin
                            udp_end <= header_udp_end;
                            udp_checksum_sum <= udp_pseudo_sum;
                            read_offset <= 34;
                            phase <= UDP_SUM;
                        end
                        HEADER_UNSUPPORTED: disposition <= UNSUPPORTED;
                        HEADER_FOREIGN: disposition <= FOREIGN;
                        default: ;
                    endcase
                    CHECK_MOLD: begin
                        read_offset <= 62;
                        if (duplicate) disposition <= DUPLICATE;
                        else if (count == 0) disposition <= HEARTBEAT;
                        else if (count == 16'hffff) disposition <= END_SESSION;
                        else disposition <= DATA;
                    end
                    NEXT_BLOCK: phase <= BLOCK_LENGTH;
                    RESERVE: if (group_ready) accepted_at <= timestamp;
                    STAGE: if (desc_ready) emit_index <= emit_index + 16'd1;
                    default: ;
                endcase
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            configured <= 0;
            armed <= 0;
            session_closed <= 0;
            epoch <= EPOCH_RESET;
            feed_fault <= 0;
            expected_sequence <= 0;
            feed_config <= '0;
            foreach (symbols[i]) symbols[i] <= '0;
            feed_stats <= '0;
        end else begin
            if (faults != 0) begin
                feed_fault <= feed_fault | faults |
                              ((&epoch) ? NETTSEND_FEED_FAULT_GENERATION_EXHAUSTED : 32'd0);
                if (feed_fault == 0 && !(&epoch)) epoch <= epoch + 32'd1;
                armed <= 0;
            end else if (configured_now) begin
                configured <= 1;
                armed <= 0;
                session_closed <= 0;
                epoch <= epoch + 32'd1;
                feed_fault <= 0;
                feed_config <= cfg;
                expected_sequence <= cfg.first_sequence;
                symbols <= cfg_symbols;
            end else begin
                if (data_done) expected_sequence <= sequence_end[63:0];
                if (clean_discard && disposition == END_SESSION) session_closed <= 1;
                if (disarm || (clean_discard && disposition == END_SESSION)) armed <= 0;
                else if (arm && configured && !session_closed && feed_fault == 0) armed <= 1;
            end
            if (data_done) begin
                feed_stats.accepted_frames <= add_count(feed_stats.accepted_frames, 16'd1);
                feed_stats.messages_admitted <= add_count(feed_stats.messages_admitted, candidates);
                feed_stats.messages_filtered <= add_count(feed_stats.messages_filtered, filtered);
            end
            if (clean_discard) case (disposition)
                UNSUPPORTED: feed_stats.unsupported_frames <= add_count(feed_stats.unsupported_frames, 16'd1);
                FOREIGN: feed_stats.foreign_frames <= add_count(feed_stats.foreign_frames, 16'd1);
                DUPLICATE: feed_stats.duplicates <= add_count(feed_stats.duplicates, 16'd1);
                HEARTBEAT: feed_stats.heartbeats <= add_count(feed_stats.heartbeats, 16'd1);
                END_SESSION: feed_stats.end_sessions <= add_count(feed_stats.end_sessions, 16'd1);
                default: ;
            endcase
            if ((faults & NETTSEND_FEED_FAULT_LENGTH) != 0)
                feed_stats.malformed <= add_count(feed_stats.malformed, 16'd1);
            if ((faults & NETTSEND_FEED_FAULT_CHECKSUM) != 0)
                feed_stats.checksums <= add_count(feed_stats.checksums, 16'd1);
            if ((faults & NETTSEND_FEED_FAULT_SEQUENCE_GAP) != 0)
                feed_stats.gaps <= add_count(feed_stats.gaps, 16'd1);
            if ((faults & NETTSEND_FEED_FAULT_OVERLAP) != 0)
                feed_stats.overlaps <= add_count(feed_stats.overlaps, 16'd1);
            if ((faults & NETTSEND_FEED_FAULT_SESSION) != 0)
                feed_stats.session_faults <= add_count(feed_stats.session_faults, 16'd1);
            if ((faults & NETTSEND_FEED_FAULT_OVERFLOW) != 0)
                feed_stats.overflow <= add_count(feed_stats.overflow, 16'd1);
            if ((local_fault & (NETTSEND_FEED_FAULT_LENGTH | NETTSEND_FEED_FAULT_CHECKSUM)) != 0)
                feed_stats.invalid_frames <= add_count(feed_stats.invalid_frames, 16'd1);
        end
    end

`ifndef SYNTHESIS
    initial assert (DESC_DEPTH >= 1 && DESC_DEPTH <= 65535 && SYMBOL_COUNT > 0)
        else $fatal(1, "invalid feed parser dimensions");
    assert property (@(posedge clk) disable iff (rst)
        frame_read_valid |-> {1'b0, frame_read_offset} + 17'(frame_read_width) <= {1'b0, active.length})
        else $fatal(1, "private read exceeded captured bytes");
    assert property (@(posedge clk) disable iff (rst)
        frame_read_valid && !frame_read_ready |=> frame_read_valid &&
        $stable({frame_read_slot, frame_read_generation, frame_read_offset, frame_read_width}))
        else $fatal(1, "private read changed before acceptance");
    assert property (@(posedge clk) disable iff (rst)
        admitted |-> sequence_fault == 0 && !duplicate && blocks_done == count && candidates != 0)
        else $fatal(1, "invalid frame was published");
`endif
endmodule
