module tb_packet_ownership
    import nettsend_v1_pkg::*;
#(
    parameter int SLOT_COUNT = 4,
    parameter int DESC_DEPTH = 16,
    parameter bit NEAR_WRAP = 0
);
    localparam int SLOT_BYTES = NETTSEND_FRAME_SLOT_BYTES;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;
    logic alloc_valid = 0, alloc_ready;
    logic [7:0] alloc_slot;
    logic [63:0] alloc_generation;
    logic write_valid = 0, write_ready, write_error;
    logic [7:0] write_slot;
    logic [63:0] write_generation;
    logic [15:0] write_offset;
    logic [31:0] write_data;
    logic [3:0] write_keep;
    logic discard_valid = 0, discard_ready, discard_error;
    logic [7:0] discard_slot;
    logic [63:0] discard_generation;
    logic group_valid = 0, group_ready, group_error;
    logic [7:0] group_slot;
    logic [63:0] group_generation;
    logic [15:0] group_size;
    logic desc_valid = 0, desc_ready, desc_error;
    message_descriptor_t descriptor;
    logic commit_valid = 0, abort_valid = 0, commit_ready, abort_ready;
    message_context_t pkt_context;
    logic pkt_req_valid = 0, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready = 0;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid = 0, pkt_release_ready, release_stale;
    release_request_t pkt_release;
    logic [15:0] occupancy;
    logic generation_exhausted;
    logic frame_read_valid = 0, frame_read_ready;
    logic [7:0] frame_read_slot;
    logic [63:0] frame_read_generation;
    logic [15:0] frame_read_offset;
    pkt_width_t frame_read_width;
    logic frame_rsp_valid, frame_rsp_ready = 0;
    logic [31:0] frame_rsp_data;
    pkt_fault_t frame_rsp_fault;

    packet_ownership #(
        .SLOT_COUNT(SLOT_COUNT), .SLOT_BYTES(SLOT_BYTES), .DESC_DEPTH(DESC_DEPTH),
        .SLOT_GENERATION_RESET(NEAR_WRAP ? 64'hffff_ffff_ffff_fffe : 64'd0),
        .CONTEXT_GENERATION_RESET(NEAR_WRAP ? 64'hffff_ffff_ffff_fffe : 64'd0)
    ) dut (.*);

    typedef struct packed {logic [7:0] slot; logic [63:0] generation;} token_t;
    token_t active[SLOT_COUNT];
    int read_checks = 0;
    logic [31:0] rng = 1;

    task automatic require(input bit passes, input string description);
        if (!passes) $fatal(1, "%s", description);
    endtask

    function automatic logic [7:0] source_byte(input int pattern, input int offset);
        return 8'(pattern * 31 + offset * 73);
    endfunction

    task automatic next_edge();
        @(negedge clk);
    endtask

    task automatic allocate(output token_t token);
        alloc_valid = 1;
        #1;
        require(alloc_ready, "expected a free slot");
        token = '{slot: alloc_slot, generation: alloc_generation};
        next_edge();
        alloc_valid = 0;
    endtask

    task automatic prepare_write(input token_t token, input int offset, input int pattern, input int width);
        write_slot = token.slot;
        write_generation = token.generation;
        write_offset = 16'(offset);
        for (int lane = 0; lane < 4; lane++) write_data[8*lane +: 8] = source_byte(pattern, offset + lane);
        write_keep = 4'((1 << width) - 1);
        write_valid = 1;
    endtask

    task automatic write_beat(input token_t token, input int offset, input int pattern,
                              input int width, input bit error_expected = 0);
        prepare_write(token, offset, pattern, width);
        #1;
        require(write_ready && write_error == error_expected, "unexpected write admission");
        next_edge();
        write_valid = 0;
    endtask

    task automatic fill(input token_t token, input int pattern, input int length);
        for (int offset = 0; offset < length; offset += 4)
            write_beat(token, offset, pattern, length - offset >= 4 ? 4 : length - offset);
    endtask

    task automatic declare_group(input token_t token, input int count, input bit error_expected = 0);
        group_slot = token.slot;
        group_generation = token.generation;
        group_size = 16'(count);
        group_valid = 1;
        #1;
        require(group_ready && group_error == error_expected, "unexpected reservation response");
        next_edge();
        group_valid = 0;
    endtask

    task automatic push_desc(input token_t token, input int offset, input int length,
                             input int sequence_no, input bit error_expected = 0);
        descriptor = '0;
        descriptor.slot = token.slot;
        descriptor.slot_generation = token.generation;
        descriptor.message_offset = 16'(offset);
        descriptor.message_length = 16'(length);
        descriptor.feed_sequence = 64'hface_1234_0000_0000 + 64'(sequence_no);
        descriptor.epoch = 32'h12345678;
        descriptor.message_type = 8'h41;
        descriptor.stock_locate = 16'hbeef;
        descriptor.ingress_timestamp = 64'habc0_0000_0123_4567;
        descriptor.accept_timestamp = 64'habcd_0000_0123_4567;
        descriptor.symbol = 64'h2020_2020_4443_4241;
        descriptor.status = 32'hddcc_bbaa;
        desc_valid = 1;
        #1;
        require(desc_ready && desc_error == error_expected, "unexpected descriptor admission");
        next_edge();
        desc_valid = 0;
    endtask

    task automatic commit();
        commit_valid = 1;
        #1;
        require(commit_ready, "complete group did not publish");
        next_edge();
        commit_valid = 0;
    endtask

    task automatic discard_frame(input token_t token, input bit error_expected = 0);
        discard_slot = token.slot;
        discard_generation = token.generation;
        discard_valid = 1;
        #1;
        require(discard_ready && discard_error == error_expected, "unexpected discard response");
        next_edge();
        discard_valid = 0;
    endtask

    task automatic check_head(input int count, input token_t token, input int sequence_no);
        require(occupancy == 16'(count) && pkt_context.valid == (count != 0), "unexpected queue occupancy");
        if (count != 0)
            require(pkt_context.descriptor.slot == token.slot &&
                    pkt_context.descriptor.slot_generation == token.generation &&
                    pkt_context.descriptor.feed_sequence == 64'hface_1234_0000_0000 + 64'(sequence_no) &&
                    pkt_context.descriptor.epoch == 32'h12345678 && pkt_context.descriptor.stock_locate == 16'hbeef &&
                    pkt_context.descriptor.message_type == 8'h41 &&
                    pkt_context.descriptor.ingress_timestamp == 64'habc0_0000_0123_4567 &&
                    pkt_context.descriptor.accept_timestamp == 64'habcd_0000_0123_4567 &&
                    pkt_context.descriptor.symbol == 64'h2020_2020_4443_4241 &&
                    pkt_context.descriptor.status == 32'hddcc_bbaa, "descriptor metadata/order corruption");
    endtask

    task automatic pop_current();
        logic [63:0] prior_generation;
        bit occupied;
        prior_generation = pkt_context.context_generation;
        occupied = pkt_context.valid;
        pkt_release.context_generation = prior_generation;
        pkt_release_valid = 1;
        #1;
        require(pkt_release_ready && !release_stale, "current release refused");
        next_edge();
        pkt_release_valid = 0;
        require(pkt_context.context_generation == prior_generation + 64'(occupied),
                "wrong context generation transition");
    endtask

    task automatic read_field(input logic [63:0] generation, input logic [31:0] offset,
                              input int width, input int pattern, input int absolute_offset,
                              input pkt_fault_t expected_fault, input int hold_cycles);
        logic [31:0] expected_data;
        pkt_response_t saved_response;
        expected_data = 0;
        if (expected_fault == NETTSEND_READ_OK)
            for (int i = 0; i < width; i++)
                expected_data = (expected_data << 8) | {24'd0, source_byte(pattern, absolute_offset + i)};
        pkt_req = '{context_generation:generation, offset:offset, width:pkt_width_t'(width)};
        pkt_req_valid = 1;
        #1;
        require(pkt_req_ready && !pkt_rsp_valid, "read was not accepted synchronously");
        next_edge();
        pkt_req_valid = 0;
        require(pkt_rsp_valid && pkt_rsp.context_generation == generation &&
                pkt_rsp.fault == expected_fault && pkt_rsp.data == expected_data, "wrong packet read response");
        saved_response = pkt_rsp;
        repeat (hold_cycles) begin
            next_edge();
            require(pkt_rsp_valid && pkt_rsp == saved_response, "response changed under backpressure");
        end
        pkt_rsp_ready = 1;
        next_edge();
        pkt_rsp_ready = 0;
        require(!pkt_rsp_valid, "response replayed after capture");
        read_checks++;
    endtask

    task automatic read_private(input token_t token, input int offset, input pkt_fault_t fault);
        logic [31:0] data;
        data = 0;
        if (fault == NETTSEND_READ_OK)
            for (int i = 0; i < 4; i++) data = (data << 8) | {24'd0, source_byte(23, offset + i)};
        frame_read_slot = token.slot;
        frame_read_generation = token.generation;
        frame_read_offset = 16'(offset);
        frame_read_width = NETTSEND_WIDTH_WORD;
        frame_read_valid = 1;
        #1;
        require(frame_read_ready && !frame_rsp_valid, "private request was not accepted synchronously");
        next_edge();
        frame_read_valid = 0;
        repeat (3) begin
            require(frame_rsp_valid && frame_rsp_fault == fault && frame_rsp_data == data && !pkt_req_ready,
                    "private response incorrect or changed before consumption");
            next_edge();
        end
        frame_rsp_ready = 1;
        next_edge();
        frame_rsp_ready = 0;
        require(!frame_rsp_valid, "private response replayed after consumption");
    endtask

    task automatic private_reads();
        token_t token, reused;
        allocate(token);
        fill(token, 23, 7);
        read_private(token, 3, NETTSEND_READ_OK);
        read_private(token, 4, NETTSEND_READ_BOUNDS);
        discard_frame(token);
        allocate(reused);
        require(reused.slot == token.slot && reused.generation != token.generation, "test did not reuse the slot");
        fill(reused, 23, 7);
        read_private(token, 3, NETTSEND_READ_STALE);
        discard_frame(reused);
    endtask

    task automatic reset_all();
        rst = 1;
        #1;
        require(!alloc_ready && !pkt_req_ready && !pkt_rsp_valid && !pkt_release_ready && !pkt_context.valid,
                "handshake escaped reset");
        repeat (2) next_edge();
        rst = 0;
        #1;
        require(occupancy == 0 && !pkt_context.valid && alloc_ready && !generation_exhausted, "reset leaked ownership");
    endtask

    task automatic exhaustion();
        for (int i = 0; i < SLOT_COUNT; i++) allocate(active[i]);
        for (int i = 0; i < SLOT_COUNT; i++) discard_frame(active[i]);
        alloc_valid = 1;
        next_edge();
        require(!alloc_ready && generation_exhausted, "exhausted slot generation wrapped");
        alloc_valid = 0;
        reset_all();
        allocate(active[0]);
        fill(active[0], 3, 4);
        declare_group(active[0], 1);
        push_desc(active[0], 0, 4, 0);
        commit();
        pkt_release.context_generation = pkt_context.context_generation;
        pkt_release_valid = 1;
        next_edge();
        require(!pkt_release_ready && generation_exhausted && occupancy == 1 &&
                pkt_context.context_generation == 64'hffff_ffff_ffff_ffff, "context generation wrapped");
        pkt_release_valid = 0;
        reset_all();
        $display("PASS ownership generation exhaustion");
    endtask

    task automatic directed();
        token_t recycled;
        logic [63:0] start_generation;
        int count;
        start_generation = pkt_context.context_generation;
        pop_current();
        read_field(start_generation, 0, 4, 0, 0, NETTSEND_READ_NO_CONTEXT, 2);
        write_beat('0, 0, 1, 4, 1);
        for (int i = 0; i < SLOT_COUNT; i++) begin
            allocate(active[i]);
            require(active[i].slot == 8'(i), "duplicate allocation");
        end
        require(!alloc_ready, "allocated an extra slot");
        write_beat(active[0], 4, 1, 4, 1); // An unwritten hole.
        fill(active[0], 1, 15);
        write_beat(active[0], 15, 1, 1, 1); // A partial beat terminates writes.
        fill(active[1], 2, SLOT_BYTES);
        write_beat(active[1], SLOT_BYTES, 2, 4, 1);

        declare_group(active[0], DESC_DEPTH+1, 1);
        declare_group(active[0], DESC_DEPTH);
        push_desc(active[0], 14, 2, 0, 1);
        push_desc(active[0], 0, 0, 0, 1);
        for (int n = 0; n < DESC_DEPTH; n++) begin
            push_desc(active[0], n % 4, 9, n);
            require(occupancy == 0 && !pkt_context.valid, "partial group became visible");
            require(n == DESC_DEPTH-1 || !commit_ready, "partial group became ready");
        end
        write_beat(active[0], 0, 99, 4, 1);
        commit();
        check_head(DESC_DEPTH, active[0], 0);
        require(pkt_context.context_generation == start_generation + 1, "initial publication did not advance context");
        group_slot = active[1].slot;
        group_generation = active[1].generation;
        group_size = 1;
        group_valid = 1;
        #1;
        require(!group_ready && !group_error, "reservation overcommitted a full queue");
        next_edge();
        group_valid = 0;

        pkt_release.context_generation = start_generation;
        pkt_release_valid = 1;
        #1;
        require(release_stale && !pkt_release_ready, "stale release accepted");
        next_edge();
        pkt_release_valid = 0;
        read_field(start_generation, 0, 4, 1, 0, NETTSEND_READ_STALE, 0);
        read_field(pkt_context.context_generation, 32'hffff_ffff, 4, 1, 0, NETTSEND_READ_BOUNDS, 0);
        read_field(pkt_context.context_generation, 7, 4, 1, 0, NETTSEND_READ_BOUNDS, 0);

        // Simultaneous read, release and receive write. The read owns the
        // head through response capture, while a different slot can fill.
        pkt_release.context_generation = pkt_context.context_generation;
        pkt_release_valid = 1;
        pkt_req = '{context_generation:pkt_context.context_generation, offset:32'd3, width:NETTSEND_WIDTH_WORD};
        pkt_req_valid = 1;
        prepare_write(active[2], 0, 3, 4);
        #1;
        require(pkt_req_ready && !pkt_release_ready && write_ready && !write_error, "read/write arbitration failed");
        next_edge();
        pkt_req_valid = 0;
        write_valid = 0;
        repeat (3) begin
            require(pkt_rsp_valid && pkt_rsp.data == 32'hfa438cd5 && !pkt_release_ready, "read released early or was corrupted");
            next_edge();
        end
        pkt_rsp_ready = 1;
        next_edge();
        pkt_rsp_ready = 0;
        #1;
        require(pkt_release_ready && occupancy == 16'(DESC_DEPTH), "response capture did not unlock release");
        next_edge();
        pkt_release_valid = 0;
        require(!alloc_ready, "first of several releases freed its slot");

        declare_group(active[1], 1);
        push_desc(active[1], SLOT_BYTES - 5, 5, DESC_DEPTH);
        pkt_release.context_generation = pkt_context.context_generation;
        pkt_release_valid = 1;
        commit_valid = 1;
        #1;
        require(pkt_release_ready && commit_ready, "could not commit another group while popping");
        next_edge();
        commit_valid = 0;
        pkt_release_valid = 0;
        count = DESC_DEPTH - 1;
        for (int n = 2; n < DESC_DEPTH; n++) begin
            check_head(count, active[0], n);
            read_field(pkt_context.context_generation, 3, 4, 1, n % 4 + 3, NETTSEND_READ_OK, 1);
            pop_current();
            count--;
        end
        check_head(1, active[1], DESC_DEPTH);
        read_field(pkt_context.context_generation, 1, 4, 2, SLOT_BYTES - 4, NETTSEND_READ_OK, 0);
        allocate(recycled);
        require(recycled.slot == active[0].slot && recycled.generation == active[0].generation + 1,
                "slot was not recycled with a new identity");
        write_beat(active[0], 0, 99, 4, 1);
        discard_frame(active[0], 1);
        declare_group(active[0], 1, 1);
        fill(recycled, 4, 2);
        declare_group(recycled, 1);
        push_desc(recycled, 0, 3, 0, 1); // No bytes from the previous owner.
        push_desc(recycled, 0, 2, 81);
        abort_valid = 1;
        #1;
        require(abort_ready && !commit_ready, "abort must win over publication");
        next_edge();
        abort_valid = 0;
        allocate(recycled);
        declare_group(recycled, 0);
        commit();
        allocate(recycled);
        discard_frame(recycled);
        for (int i = 2; i < SLOT_COUNT; i++) discard_frame(active[i]);
        pop_current();
        check_head(0, '0, 0);
        pop_current();
    endtask

    function automatic logic [31:0] next_random(input logic [31:0] current);
        logic [31:0] state;
        state = current ^ (current << 13);
        state = state ^ (state >> 17);
        return state ^ (state << 5);
    endfunction

    task automatic randomized(input int seed);
        token_t token;
        int length, group_length, offset, width, message_length;
        rng = 32'(seed);
        for (int batch = 0; batch < 96; batch++) begin
            rng = next_random(rng);
            length = 5 + int'(rng % 59);
            group_length = 1 + int'((rng >> 13) % 32'(DESC_DEPTH));
            allocate(token);
            fill(token, batch, length);
            declare_group(token, group_length);
            for (int entry = 0; entry < group_length; entry++)
                push_desc(token, entry % 4, length - entry % 4, batch*DESC_DEPTH + entry);
            commit();
            for (int entry = 0; entry < group_length; entry++) begin
                check_head(group_length-entry, token, batch*DESC_DEPTH + entry);
                rng = next_random(rng);
                width = 1 << (rng % 3);
                message_length = length - entry % 4;
                if (width > message_length) width = 1;
                offset = int'(rng >> 9) % (message_length - width + 1);
                read_field(pkt_context.context_generation, 32'(offset), width, batch, offset + entry % 4,
                           NETTSEND_READ_OK, int'((rng >> 15) % 4));
                pop_current();
            end
        end
    endtask

    initial begin
        int seed;
        token_t token;
        seed = 2;
        void'($value$plusargs("SEED=%d", seed));
        reset_all();
        if (NEAR_WRAP) begin
            exhaustion();
        end else begin
            private_reads();
            directed();
            randomized(seed);
            allocate(token);
            fill(token, 17, 8);
            declare_group(token, 1);
            push_desc(token, 1, 7, 400);
            commit();
            pkt_req = '{context_generation:pkt_context.context_generation, offset:32'd0, width:NETTSEND_WIDTH_WORD};
            pkt_req_valid = 1;
            next_edge();
            pkt_req_valid = 0;
            require(pkt_rsp_valid, "reset scenario did not reach pending response");
            reset_all();
            check_head(0, '0, 0);
            allocate(token);
            declare_group(token, 1);
            reset_all();
            check_head(0, '0, 0);
            $display("PASS ownership slots=%0d depth=%0d seed=%0d read_checks=%0d",
                     SLOT_COUNT, DESC_DEPTH, seed, read_checks);
        end
        $finish;
    end

    initial begin
        repeat (500000) @(posedge clk);
        $fatal(1, "ownership timeout");
    end
endmodule
