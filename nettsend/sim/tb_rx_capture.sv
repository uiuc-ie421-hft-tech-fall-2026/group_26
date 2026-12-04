module tb_rx_capture
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(parameter int DATA_BYTES = 16);
    localparam int LIMIT = NETTSEND_MAX_FRAME_BYTES;
    localparam int SLOTS = NETTSEND_FRAME_SLOTS;
    localparam logic [31:0] LENGTH_FAULT = NETTSEND_FEED_FAULT_LENGTH;
    localparam logic [31:0] MAC_FAULT = NETTSEND_FEED_FAULT_MAC;
    localparam logic [31:0] OVERFLOW = NETTSEND_FEED_FAULT_OVERFLOW;
    localparam logic [31:0] INTERNAL = NETTSEND_FEED_FAULT_INTERNAL;
    localparam logic [31:0] STATUS_SOP = 32'h0000_0010;
    localparam logic [31:0] STATUS_EOP = 32'h8000_0000;
    localparam logic [31:0] STATUS_BODY = 32'h0000_0002;

    logic clk, rst = 1;
    initial clk = 0;
    always #5 clk = ~clk;
    logic [63:0] timestamp;
    always_ff @(posedge clk)
        timestamp <= rst ? 64'h78f3_01a4_ffff_fff0 : timestamp + 64'd1;

    logic s_valid = 0, s_ready, s_sop, s_eop, s_mac_error;
    logic [8*DATA_BYTES-1:0] s_data;
    logic [DATA_BYTES-1:0] s_keep;
    logic [31:0] s_status;
    logic alloc_valid, alloc_ready;
    logic [7:0] alloc_slot, write_slot, discard_slot;
    logic [63:0] alloc_generation, write_generation, discard_generation;
    logic write_valid, write_ready, write_error, owner_write_ready, owner_write_error;
    logic [15:0] write_offset;
    logic [8*DATA_BYTES-1:0] write_data;
    logic [DATA_BYTES-1:0] write_keep;
    logic discard_valid, discard_ready, discard_error, owner_discard_ready;
    logic block_write = 0, fail_write = 0, block_discard = 0;
    logic frame_valid, frame_ready = 1;
    captured_frame_t frame, delivered[$];
    rx_stats_t stats, expected_stats;
    logic [31:0] drop_fault;

    logic group_valid = 0, group_ready, group_error;
    logic [7:0] group_slot;
    logic [63:0] group_generation;
    logic desc_valid = 0, desc_ready, desc_error, commit_valid = 0, commit_ready;
    message_descriptor_t descriptor;
    message_context_t pkt_context;
    logic pkt_req_valid = 0, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready = 0;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid = 0, pkt_release_ready, release_stale;
    release_request_t pkt_release;
    logic [15:0] occupancy;

    int seed = 2, read_checks = 0, outcomes = 0, writes, concurrent_io;
    logic [31:0] rng;

    assign write_ready = owner_write_ready && !block_write;
    assign write_error = owner_write_error || fail_write;
    assign discard_ready = owner_discard_ready && !block_discard;

    rx_frame_capture #(.DATA_BYTES(DATA_BYTES)) capture (.capture_busy(), .*);
    packet_ownership #(.WRITE_BYTES(DATA_BYTES)) owner (
        .clk(clk), .rst(rst),
        .alloc_valid(alloc_valid), .alloc_ready(alloc_ready), .alloc_slot(alloc_slot),
        .alloc_generation(alloc_generation),
        .write_valid(write_valid && !fail_write), .write_ready(owner_write_ready), .write_error(owner_write_error),
        .write_slot(write_slot), .write_generation(write_generation), .write_offset(write_offset),
        .write_data(write_data), .write_keep(write_keep),
        .discard_valid(discard_valid && !block_discard), .discard_ready(owner_discard_ready), .discard_error(discard_error),
        .discard_slot(discard_slot), .discard_generation(discard_generation),
        .group_valid(group_valid), .group_ready(group_ready), .group_error(group_error),
        .group_slot(group_slot), .group_generation(group_generation), .group_size(16'd1),
        .desc_valid(desc_valid), .desc_ready(desc_ready), .desc_error(desc_error), .descriptor(descriptor),
        .commit_valid(commit_valid), .commit_ready(commit_ready), .abort_valid(1'b0), .abort_ready(),
        .pkt_context(pkt_context),
        .pkt_req_valid(pkt_req_valid), .pkt_req_ready(pkt_req_ready), .pkt_req(pkt_req),
        .pkt_rsp_valid(pkt_rsp_valid), .pkt_rsp_ready(pkt_rsp_ready), .pkt_rsp(pkt_rsp),
        .pkt_release_valid(pkt_release_valid), .pkt_release_ready(pkt_release_ready), .pkt_release(pkt_release),
        .release_stale(release_stale), .occupancy(occupancy), .generation_exhausted(),
        .frame_read_valid(1'b0), .frame_read_ready(), .frame_read_slot('0), .frame_read_generation('0),
        .frame_read_offset('0), .frame_read_width(NETTSEND_WIDTH_BYTE),
        .frame_rsp_valid(), .frame_rsp_ready(1'b0), .frame_rsp_data(), .frame_rsp_fault()
    );

    task automatic require(input bit passes, input string description);
        if (!passes) $fatal(1, "bytes=%0d seed=%0d outcome=%0d: %s", DATA_BYTES, seed, outcomes, description);
    endtask

    always @(posedge clk) begin
        if (rst) begin
            delivered.delete();
            require(!s_ready && !alloc_valid && !write_valid && !discard_valid && !frame_valid && drop_fault == 0,
                    "acceptance or notification during reset");
        end else begin
            if (frame_valid && frame_ready)
                delivered.push_back(frame);
            if (write_valid && !fail_write) begin
                require(!owner_write_error && int'(write_offset) + $countones(write_keep) <= LIMIT,
                        "owner rejected a write or wrote past Ethernet length limit");
                writes++;
                if (pkt_req_valid && pkt_req_ready) concurrent_io++;
            end
        end
    end

    function automatic logic [7:0] payload_byte(input int id, input int offset);
        return 8'(id * 151 + offset * 29 + (offset >> 4));
    endfunction

    function automatic int unsigned random_number();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    function automatic logic [DATA_BYTES-1:0] prefix(input int bytes);
        return ({DATA_BYTES{1'b1}} >> (DATA_BYTES - bytes));
    endfunction

    task automatic beat(input int id, input int offset, input logic [DATA_BYTES-1:0] keep,
                        input bit sop, input bit eop, input bit mac_error = 0);
        s_valid = 1;
        s_sop = sop;
        s_eop = eop;
        s_mac_error = mac_error;
        s_status = (sop ? STATUS_SOP : STATUS_BODY) | (eop ? STATUS_EOP : 32'd0);
        s_keep = keep;
        for (int lane = 0; lane < DATA_BYTES; lane++)
            s_data[8*lane +: 8] = keep[lane] ? payload_byte(id, offset + lane) : 8'had;
        #1;
        require(s_ready, "receive backpressured the wire");
        @(negedge clk);
        s_valid = 0;
    endtask

    task automatic send(input int id, input int length, output logic [63:0] ingress,
                        input bit late_mac_error = 0, input bit gaps = 0);
        ingress = timestamp;
        for (int offset = 0; offset < length; offset += DATA_BYTES) begin
            int count;
            bit last;
            count = length - offset;
            last = count <= DATA_BYTES;
            beat(id, offset, prefix(last ? count : DATA_BYTES), offset == 0, last, last && late_mac_error);
            if (gaps && !last && (random_number() & 3) == 0) begin
                // Ignored sidebands on idle cycles must not alter a frame.
                s_mac_error = 1;
                s_status = '1;
                repeat (2) @(negedge clk);
            end
        end
    endtask

    task automatic outcome(input logic [31:0] faults = 0,
                           input bit oversize = 0, input bit malformed = 0);
        expected_stats.frames++;
        if (faults == 0) expected_stats.captured++;
        if ((faults & OVERFLOW) != 0) expected_stats.overflow++;
        if ((faults & MAC_FAULT) != 0) expected_stats.mac_errors++;
        if ((faults & INTERNAL) != 0) expected_stats.internal_errors++;
        if (oversize) expected_stats.oversize++;
        if (malformed) expected_stats.malformed++;
        if (oversize || malformed || (faults & MAC_FAULT) != 0) expected_stats.invalid_frames++;
        require(drop_fault == faults, $sformatf("fault bitmap %08x expected %08x", drop_fault, faults));
        require(stats == expected_stats, $sformatf("stats %h expected %h", stats, expected_stats));
        outcomes++;
    endtask

    task automatic take(input int length, input logic [63:0] ingress, output captured_frame_t result);
        logic [31:0] status;
        status = STATUS_SOP | STATUS_EOP | (length > DATA_BYTES ? STATUS_BODY : 32'd0);
        if (delivered.size() == 0) @(negedge clk);
        require(delivered.size() != 0, "expected a completed frame");
        result = delivered.pop_front();
        require(int'(result.length) == length && result.ingress_timestamp == ingress && result.status == status,
                $sformatf("captured metadata length=%0d time=%h status=%h", result.length, result.ingress_timestamp, result.status));
    endtask

    // Stand in for a validator after checking the completed-frame handoff.
    task automatic publish(input captured_frame_t result);
        group_slot = result.slot;
        group_generation = result.generation;
        group_valid = 1;
        #1;
        require(group_ready && !group_error, "capture handed off an invalid slot token");
        @(negedge clk);
        group_valid = 0;
        descriptor = '0;
        descriptor.slot = result.slot;
        descriptor.slot_generation = result.generation;
        descriptor.message_length = result.length;
        descriptor.ingress_timestamp = result.ingress_timestamp;
        descriptor.status = result.status;
        desc_valid = 1;
        #1;
        require(desc_ready && !desc_error, "slot bytes incomplete at handoff");
        @(negedge clk);
        desc_valid = 0;
        commit_valid = 1;
        #1;
        require(commit_ready, "descriptor commit blocked");
        @(negedge clk);
        commit_valid = 0;
        require(pkt_context.valid && pkt_context.descriptor == descriptor, "owner published incorrect descriptor");
    endtask

    task automatic request(input int offset, input int width);
        pkt_req = '{context_generation: pkt_context.context_generation, offset: 32'(offset), width: pkt_width_t'(width)};
        pkt_req_valid = 1;
        #1;
        require(pkt_req_ready && !pkt_rsp_valid, "read was not accepted synchronously");
    endtask

    task automatic response(input int id, input int offset, input int width, input bit bounds = 0);
        logic [31:0] expected_word;
        expected_word = 0;
        if (!bounds)
            for (int lane = 0; lane < width; lane++)
                expected_word = (expected_word << 8) | {24'd0, payload_byte(id, offset + lane)};
        require(pkt_rsp_valid && pkt_rsp.context_generation == pkt_req.context_generation &&
                pkt_rsp.fault == (bounds ? NETTSEND_READ_BOUNDS : NETTSEND_READ_OK) && pkt_rsp.data == expected_word,
                $sformatf("id=%0d offset=%0d width=%0d data=%h expected=%h", id, offset, width, pkt_rsp.data, expected_word));
        read_checks++;
        pkt_rsp_ready = 1;
        @(negedge clk);
        pkt_rsp_ready = 0;
    endtask

    task automatic read_check(input int id, input int offset, input int width, input bit bounds = 0);
        request(offset, width);
        @(negedge clk);
        pkt_req_valid = 0;
        response(id, offset, width, bounds);
    endtask

    task automatic release_head();
        pkt_release.context_generation = pkt_context.context_generation;
        pkt_release_valid = 1;
        #1;
        require(pkt_release_ready && !release_stale, "could not release captured slot");
        @(negedge clk);
        pkt_release_valid = 0;
    endtask

    task automatic verify_frame(input captured_frame_t result, input int id);
        int length, width;
        length = int'(result.length);
        publish(result);
        // Cover every byte, then check unaligned reads across bank-word boundaries.
        for (int offset = 0; offset < length; offset += width) begin
            width = length - offset >= 4 ? 4 : (length - offset >= 2 ? 2 : 1);
            read_check(id, offset, width);
        end
        for (int boundary = DATA_BYTES; boundary < length; boundary += DATA_BYTES) begin
            read_check(id, boundary - 1, 2);
            if (boundary + 2 < length) read_check(id, boundary - 1, 4);
            read_check(id, boundary - 3, 4);
        end
        read_check(id, length, 1, 1);
        release_head();
    endtask

    task automatic reset_capture();
        rst = 1;
        repeat (2) @(negedge clk);
        require(stats == '0 && occupancy == 0 && !pkt_context.valid && delivered.size() == 0,
                "reset left a frame, counter or descriptor");
        expected_stats = '0;
        rst = 0;
    endtask

    initial begin : run
        logic [63:0] ingress, starts[SLOTS], old_generation;
        captured_frame_t result, retained[SLOTS], held;
        int first_write_count, length;
        logic [31:0] choice;
        if ($value$plusargs("SEED=%d", seed)) begin end
        rng = 32'(seed);
        writes = 0;
        concurrent_io = 0;

        @(negedge clk);
        s_valid = 1;
        s_sop = 1;
        s_eop = 1;
        s_keep = '1;
        reset_capture();
        s_valid = 0;

        // Every final byte count, including a fully populated final beat.
        for (int tail = 1; tail <= DATA_BYTES; tail++) begin
            length = 2 * DATA_BYTES + tail;
            send(tail, length, ingress, 0, 1);
            outcome();
            take(length, ingress, result);
            verify_frame(result, tail);
        end

        // Consecutive one-beat frames fill the real slots without ingress stalls.
        for (int i = 0; i < SLOTS; i++) begin
            send(100 + i, 3, starts[i]);
            outcome();
        end
        for (int i = 0; i < SLOTS; i++) take(3, starts[i], retained[i]);
        old_generation = retained[0].generation;
        require(occupancy == 0 && !pkt_context.valid, "capture published a CPU descriptor independently");
        send(110, 9, ingress);
        outcome(OVERFLOW);
        beat(111, 0, '1, 1, 0);
        verify_frame(retained[0], 100);
        beat(111, DATA_BYTES, prefix(1), 0, 1);
        outcome(OVERFLOW);
        send(112, 3, ingress);
        outcome();
        take(3, ingress, result);
        require(result.slot == retained[0].slot && result.generation > old_generation,
                "slot reuse failed or a dropped suffix acquired it");
        verify_frame(result, 112);
        for (int i = 1; i < SLOTS; i++) verify_frame(retained[i], 100 + i);

        // Hold handoff over a discard, then replace it on the consumption edge.
        frame_ready = 0;
        send(120, 1, starts[0]);
        outcome();
        held = frame;
        send(121, 3 * DATA_BYTES + 1, ingress);
        outcome(OVERFLOW);
        require(frame_valid && frame == held, "handoff changed while the next frame was drained");
        frame_ready = 1;
        send(122, 1, starts[1]);
        outcome();
        take(1, starts[0], result);
        verify_frame(result, 120);
        take(1, starts[1], result);
        verify_frame(result, 122);

        send(130, LIMIT, ingress, 0, 1);
        outcome();
        take(LIMIT, ingress, result);
        verify_frame(result, 130);
        first_write_count = writes;
        send(131, LIMIT + 1, ingress);
        outcome(LENGTH_FAULT, 1);
        require(writes - first_write_count == LIMIT / DATA_BYTES, "oversize beat wrote bytes or stopped too soon");
        send(132, 65536 + DATA_BYTES + 1, ingress, 1);
        outcome(LENGTH_FAULT | MAC_FAULT, 1);
        first_write_count = writes;
        send(133, DATA_BYTES + 1, ingress, 1);
        outcome(MAC_FAULT);
        require(writes - first_write_count == 1 && !frame_valid, "late MAC error leaked the frame");
        send(134, DATA_BYTES + 1, ingress);
        outcome();
        take(DATA_BYTES + 1, ingress, result);
        verify_frame(result, 134);

        beat(140, 0, '1, 0, 1);
        outcome(LENGTH_FAULT, 0, 1);
        beat(141, 0, '1, 1, 0);
        beat(141, DATA_BYTES, prefix(2), 1, 1);
        outcome(LENGTH_FAULT, 0, 1);
        beat(142, 0, '0, 1, 1);
        outcome(LENGTH_FAULT, 0, 1);
        beat(143, 0, DATA_BYTES'(5), 1, 1);
        outcome(LENGTH_FAULT, 0, 1);
        beat(144, 0, prefix(DATA_BYTES - 1), 1, 0);
        beat(144, DATA_BYTES, prefix(1), 0, 1);
        outcome(LENGTH_FAULT, 0, 1);
        first_write_count = writes;
        beat(145, 0, '1, 1, 0);
        beat(145, DATA_BYTES, '1, 0, 0, 1);
        beat(145, 2 * DATA_BYTES, prefix(1), 0, 1);
        outcome(MAC_FAULT);
        require(writes - first_write_count == 1 && !frame_valid, "MAC error cleared before end of frame");

        // Failed writes are drained, and a blocked discard retains its token.
        block_write = 1;
        block_discard = 1;
        beat(150, 0, '1, 1, 0);
        block_write = 0;
        beat(150, DATA_BYTES, prefix(1), 0, 1);
        outcome(OVERFLOW);
        require(discard_valid && alloc_ready, "rejected frame did not retain a discard token with other slots free");
        send(151, 1, ingress);
        outcome(OVERFLOW);
        block_discard = 0;
        fail_write = 1;
        send(152, 1, ingress);
        outcome(INTERNAL);
        fail_write = 0;
        require(!frame_valid, "write error exposed a completed frame");
        send(153, DATA_BYTES + 2, ingress);
        outcome();
        take(DATA_BYTES + 2, ingress, result);
        publish(result);

        // A CPU read crossing write-bank words can coincide with a different
        // slot's allocation and first write.
        request(DATA_BYTES - 1, 2);
        starts[0] = timestamp;
        beat(154, 0, prefix(3), 1, 1);
        pkt_req_valid = 0;
        outcome();
        response(153, DATA_BYTES - 1, 2);
        require(concurrent_io == 1, "test missed concurrent read and receive write");
        release_head();
        take(3, starts[0], result);
        verify_frame(result, 154);

        beat(160, 0, '1, 1, 0);
        reset_capture();
        beat(160, DATA_BYTES, prefix(2), 0, 1);
        outcome(LENGTH_FAULT, 0, 1);
        frame_ready = 0;
        send(161, 1, ingress);
        outcome();
        require(frame_valid, "test missed reset with pending handoff");
        reset_capture();
        frame_ready = 1;
        block_discard = 1;
        send(162, DATA_BYTES + 1, ingress, 1);
        outcome(MAC_FAULT);
        require(discard_valid, "test missed reset with pending discard");
        reset_capture();
        block_discard = 0;

        for (int i = 0; i < 64; i++) begin
            choice = random_number();
            length = int'(random_number() % (LIMIT + 2 * DATA_BYTES)) + 1;
            send(200 + i, length, ingress, choice[0] && choice[1], 1);
            outcome((length > LIMIT ? LENGTH_FAULT : 32'd0) | (choice[0] && choice[1] ? MAC_FAULT : 32'd0),
                    length > LIMIT);
            if (length <= LIMIT && !(choice[0] && choice[1])) begin
                take(length, ingress, result);
                verify_frame(result, 200 + i);
            end
        end
        @(negedge clk);
        require(occupancy == 0 && !frame_valid && !discard_valid && delivered.size() == 0 && drop_fault == 0,
                "leftover receive work or sticky transient fault");
        $display("PASS rx bytes=%0d seed=%0d outcomes=%0d reads=%0d writes=%0d",
                 DATA_BYTES, seed, outcomes, read_checks, writes);
        $finish;
    end
endmodule
