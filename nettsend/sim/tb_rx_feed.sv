module tb_rx_feed
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter int DESC_DEPTH = 16,
    parameter bit NEAR_EPOCH = 0
);
    localparam int SYMBOL_COUNT = 3;
    localparam int MAX_TAGS = 512;
    localparam int MAX_BYTES = NETTSEND_MAX_FRAME_BYTES + 4;
    logic clk, rst = 1;
    initial clk = 0;
    always #5 clk = ~clk;

    logic [63:0] timestamp;
    always_ff @(posedge clk)
        timestamp <= rst ? 64'h6de1_abcd_ffff_ff00 : timestamp + 64'd1;
    logic s_valid = 0, s_ready, s_sop, s_eop, s_mac_error;
    logic [8*DATA_BYTES-1:0] s_data;
    logic [DATA_BYTES-1:0] s_keep;
    logic [31:0] s_status;
    logic cfg_valid = 0, cfg_ready, arm = 0, disarm = 0;
    logic configured, armed, session_closed, rx_busy;
    logic ticket_id_exhausted = 0, tx_permitted;
    feed_config_t cfg;
    feed_symbol_t cfg_symbols [SYMBOL_COUNT];
    logic [31:0] epoch, feed_fault;
    logic [63:0] expected_sequence;
    rx_stats_t capture_stats;
    feed_stats_t feed_stats;
    message_context_t pkt_context;
    logic pkt_req_valid = 0, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready = 0;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid = 0, pkt_release_ready, release_stale;
    release_request_t pkt_release;
    logic [15:0] occupancy;

    logic [7:0] frame_bytes [MAX_TAGS][MAX_BYTES];
    logic [63:0] starts [MAX_TAGS], accept_times [MAX_TAGS];
    int cases_checked = 0, descriptors_checked = 0, packet_reads = 0;
    int contended, aborts, committed, scenario_line = 0, seed;
    logic [15:0] expected_occupancy;

    rx_feed #(.DATA_BYTES(DATA_BYTES), .DESC_DEPTH(DESC_DEPTH), .SYMBOL_COUNT(SYMBOL_COUNT),
        .EPOCH_RESET(NEAR_EPOCH ? 32'hffff_fffe : 32'd0)) dut (.*);

    task automatic require(input bit passes, input string description);
        if (!passes)
            $fatal(1, "width=%0d depth=%0d seed=%0d line=%0d: %s", DATA_BYTES, DESC_DEPTH, seed, scenario_line, description);
    endtask

    always @(posedge clk) begin
        if (rst) begin
            expected_occupancy = 0;
            require(!s_ready && !pkt_req_ready && !pkt_rsp_valid && !pkt_release_ready && !cfg_ready,
                    "handshake exposed during reset");
        end else begin
            require(occupancy == expected_occupancy, "descriptors exposed outside atomic publish/release");
            if (dut.commit_valid && dut.commit_ready) begin
                require(feed_fault == 0 && dut.capture_fault == 0, "committed after a feed fault");
                expected_occupancy += dut.group_size;
                committed++;
            end
            if (dut.abort_valid && dut.abort_ready) aborts++;
            if (pkt_release_valid && pkt_release_ready && pkt_context.valid)
                expected_occupancy--;
            if (dut.frame_read_valid && pkt_req_valid) contended++;
        end
    end

    task automatic wait_idle();
        int cycles;
        cycles = 0;
        #1;
        while (rx_busy) begin
            @(negedge clk);
            cycles++;
            require(cycles < 10000, "receive parser timed out");
        end
    endtask

    task automatic config_feed(input logic [63:0] first, input bit accept);
        cfg = '{source_ip: 32'hc000_020a, destination_ip: 32'hef01_0203,
                source_port: 16'd16000, destination_port: 16'd17000,
                session: 80'h4e45545453454e443031, first_sequence: first};
        cfg_valid = 1;
        #1;
        require(cfg_ready == accept, "configuration handshake did not match");
        @(negedge clk);
        cfg_valid = 0;
        if (accept) require(expected_sequence == first && configured && !armed && feed_fault == 0,
                            "configuration did not establish a clean, disarmed sequence");
    endtask

    task automatic drive_frame(input int tag, input int length, input bit mac_error);
        starts[tag] = timestamp;
        for (int offset = 0; offset < length; offset += DATA_BYTES) begin
            s_valid = 1;
            s_sop = offset == 0;
            s_eop = offset + DATA_BYTES >= length;
            s_mac_error = s_eop && mac_error;
            s_status = 32'(tag) | (s_sop ? 32'h1000_0000 : 32'd0) | (s_eop ? 32'h8000_0000 : 32'd0);
            for (int lane = 0; lane < DATA_BYTES; lane++) begin
                s_keep[lane] = offset + lane < length;
                s_data[8*lane +: 8] = s_keep[lane] ? frame_bytes[tag][offset+lane] : 8'had;
            end
            #1;
            require(s_ready, "capture backpressured the source");
            @(negedge clk);
        end
        s_valid = 0;
    endtask

    task automatic packet_read(input int tag, input int begin_at, input int offset, input int width,
                               input bit bounds = 0);
        logic [31:0] expected_data;
        int cycles;
        expected_data = 0;
        if (!bounds)
            for (int i = 0; i < width; i++)
                expected_data = (expected_data << 8) | {24'd0, frame_bytes[tag][begin_at+offset+i]};
        pkt_req = '{context_generation: pkt_context.context_generation, offset: 32'(offset), width: pkt_width_t'(width)};
        pkt_req_valid = 1;
        cycles = 0;
        do begin
            #1;
            if (pkt_req_ready) break;
            @(negedge clk);
            cycles++;
            require(cycles < 100, "CPU request starved behind the frame reader");
        end while (1);
        @(negedge clk);
        pkt_req_valid = 0;
        require(pkt_rsp_valid && pkt_rsp.context_generation == pkt_req.context_generation &&
                pkt_rsp.data == expected_data && pkt_rsp.fault == (bounds ? NETTSEND_READ_BOUNDS : NETTSEND_READ_OK),
                $sformatf("CPU response tag=%0d offset=%0d width=%0d data=%h expected=%h fault=%h",
                          tag, offset, width, pkt_rsp.data, expected_data, pkt_rsp.fault));
        pkt_rsp_ready = 1;
        @(negedge clk);
        pkt_rsp_ready = 0;
        packet_reads++;
    endtask

    task automatic check_descriptor(input int tag, input int offset, input logic [63:0] sequence_number,
                                    input logic [31:0] expected_epoch, input logic [15:0] locate,
                                    input logic [63:0] symbol);
        message_descriptor_t head;
        head = pkt_context.descriptor;
        require(pkt_context.valid && head.message_offset == 16'(offset) && head.message_length == 36 &&
                head.feed_sequence == sequence_number && head.epoch == expected_epoch &&
                head.message_type == 8'h41 && head.stock_locate == locate &&
                head.symbol == symbol && head.status == (32'h9000_0000 | 32'(tag)) &&
                head.ingress_timestamp == starts[tag] && head.accept_timestamp > starts[tag] &&
                head.accept_timestamp < timestamp, "published descriptor metadata did not match the replay");
        if (accept_times[tag] == 0) accept_times[tag] = head.accept_timestamp;
        else require(accept_times[tag] == head.accept_timestamp, "one frame received two acceptance timestamps");
        for (int word_offset = 0; word_offset < 36; word_offset += 4)
            packet_read(tag, offset, word_offset, 4);
        packet_read(tag, offset, 1, 2);
        packet_read(tag, offset, 19, 1);
        packet_read(tag, offset, 34, 4, 1);
        pkt_release.context_generation = pkt_context.context_generation;
        pkt_release_valid = 1;
        #1;
        require(pkt_release_ready && !release_stale, "could not release descriptor");
        @(negedge clk);
        pkt_release_valid = 0;
        descriptors_checked++;
    endtask

    initial begin : run
        string path, command;
        int fixture, tag, offset, len, mac_error, accept, before_probe, cycles;
        logic [63:0] seq_value, symbol;
        logic [31:0] epoch_value, faults_value;
        logic closed_value, arm_value, configured_value;
        logic [15:0] queued;
        logic [63:0] counter_words [15];
        feed_stats_t expected_stats;
        contended = 0;
        aborts = 0;
        committed = 0;
        require($value$plusargs("FIXTURE=%s", path) && $value$plusargs("SEED=%d", seed), "missing replay arguments");
        fixture = $fopen(path, "r");
        require(fixture != 0, "could not open replay");
        cfg_symbols[0] = '{enabled: 1'b1, locate: 16'd12, symbol: 64'h2020204148504c41, default: '0};
        cfg_symbols[1] = '{enabled: 1'b1, locate: 16'd500, symbol: 64'h2020202041544542, default: '0};
        cfg_symbols[2] = '{enabled: 1'b0, locate: 16'd999, symbol: 64'h44454c4241534944, default: '0};
        foreach (accept_times[i]) accept_times[i] = 0;
        @(negedge clk);
        while ($fscanf(fixture, "%s", command) == 1) begin
            scenario_line++;
            case (command)
                "R": begin
                    rst = 1;
                    repeat (2) @(negedge clk);
                    ticket_id_exhausted = 0;
                    rst = 0;
                end
                "X": begin
                    ticket_id_exhausted = 1;
                    @(negedge clk);
                end
                "C": begin
                    require($fscanf(fixture, "%h %h", seq_value, accept) == 2, "bad configuration command");
                    config_feed(seq_value, accept != 0);
                end
                "A", "U": begin
                    arm = command == "A";
                    disarm = command == "U";
                    @(negedge clk);
                    arm = 0;
                    disarm = 0;
                end
                "F": begin
                    require($fscanf(fixture, "%h %h %h", tag, len, mac_error) == 3, "bad frame command");
                    require(tag > 0 && tag < MAX_TAGS && len > 0 && len <= MAX_BYTES, "fixture dimensions invalid");
                    for (int i = 0; i < len; i++)
                        require($fscanf(fixture, "%h", frame_bytes[tag][i]) == 1, "truncated fixture");
                    drive_frame(tag, len, mac_error != 0);
                end
                "G": begin
                    require($fscanf(fixture, "%h %h %h %h %h %h %h",
                        seq_value, faults_value, epoch_value, arm_value, closed_value, configured_value, queued) == 7,
                        "bad checkpoint");
                    for (int i = 0; i < 15; i++)
                        require($fscanf(fixture, "%h", counter_words[i]) == 1, "bad counter checkpoint");
                    expected_stats = '{
                        accepted_frames: counter_words[0], messages_admitted: counter_words[1],
                        messages_filtered: counter_words[2], unsupported_frames: counter_words[3],
                        foreign_frames: counter_words[4], duplicates: counter_words[5], heartbeats: counter_words[6],
                        end_sessions: counter_words[7], malformed: counter_words[8], checksums: counter_words[9],
                        gaps: counter_words[10], overlaps: counter_words[11], session_faults: counter_words[12],
                        overflow: counter_words[13], invalid_frames: counter_words[14]
                    };
                    wait_idle();
                    require(expected_sequence == seq_value && feed_fault == faults_value && epoch == epoch_value &&
                            armed == arm_value && session_closed == closed_value && configured == configured_value &&
                            occupancy == queued && pkt_context.valid == (queued != 0),
                            $sformatf("seq=%h/%h fault=%h/%h epoch=%h/%h arm=%b/%b closed=%b/%b count=%0d/%0d",
                                      expected_sequence, seq_value, feed_fault, faults_value, epoch, epoch_value,
                                      armed, arm_value, session_closed, closed_value, occupancy, queued));
                    require(feed_stats === expected_stats, $sformatf("feed counters %h expected %h", feed_stats, expected_stats));
                    require(tx_permitted == (armed && feed_fault == 0 && !session_closed),
                            "TX permission disagreed with settled receive state");
                    cases_checked++;
                end
                "D": begin
                    require($fscanf(fixture, "%h %h %h %h %h %h", tag, offset, seq_value, epoch_value, len, symbol) == 6,
                            "bad descriptor command");
                    check_descriptor(tag, offset, seq_value, epoch_value, 16'(len), symbol);
                end
                "P": begin
                    require($fscanf(fixture, "%h %h", tag, offset) == 2, "bad contention probe");
                    before_probe = contended;
                    for (int i = 0; i < 12; i++) packet_read(tag, offset, i, 4);
                    require(contended > before_probe, "probe missed CPU/validator arbitration");
                end
                "W": begin
                    cycles = 0;
                    #1;
                    while (!(dut.desc_valid && dut.parser.emit_index + 16'd1 == dut.group_size)) begin
                        @(negedge clk);
                        cycles++;
                        require(cycles < 10000, "missed final staged descriptor");
                    end
                    // The next command drives the last-stage interval before its edge.
                end
                default: $fatal(1, "unknown replay command %s", command);
            endcase
        end
        require(occupancy == 0 && !pkt_context.valid, "descriptor leaked after replay");
        if (NEAR_EPOCH) begin
            require(cases_checked == 5 && descriptors_checked == 1, "epoch exhaustion test coverage was not reached");
            $display("PASS feed epoch exhaustion");
        end else begin
            require(cases_checked > 100 && descriptors_checked > 100 && contended > 0 && aborts == 1,
                    "expected coverage was not reached");
            $display("PASS feed bytes=%0d depth=%0d seed=%0d checkpoints=%0d descriptors=%0d reads=%0d commits=%0d aborts=%0d contention=%0d",
                     DATA_BYTES, DESC_DEPTH, seed, cases_checked, descriptors_checked, packet_reads, committed, aborts, contended);
        end
        $fclose(fixture);
        $finish;
    end
endmodule
