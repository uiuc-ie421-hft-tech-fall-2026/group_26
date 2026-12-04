module tb_rx_system;
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;

    localparam int DATA_BYTES = 16, SYMBOL_COUNT = 3;
    logic clk, rst;
    initial clk = 0;
    always #5 clk = ~clk;

    logic [63:0] timestamp;
    always_ff @(posedge clk)
        timestamp <= rst ? 64'h1020_3040_ffff_fef0 : timestamp + 64'd1;
    logic s_valid, s_ready, s_sop, s_eop, s_mac_error;
    logic [8*DATA_BYTES-1:0] s_data;
    logic [DATA_BYTES-1:0] s_keep;
    logic [31:0] s_status;
    logic config_valid, config_ready;
    feed_config_t config_data;
    feed_symbol_t config_symbols [SYMBOL_COUNT];
    logic configured, armed, session_closed, rx_busy;
    logic [31:0] epoch, feed_fault;
    logic [63:0] expected_sequence;
    logic [15:0] occupancy;
    ticket_staging_t ticket_staging;
    ticket_command_t tx_launch_command;
    logic [63:0] tx_launch_timestamp;
    logic tx_busy, tx_launch, m_valid, m_ready, m_sop, m_eop;
    logic [8*DATA_BYTES-1:0] m_data;
    logic [DATA_BYTES-1:0] m_keep;
    logic [15:0] tx_occupancy;
    logic halted;
    logic [2:0] fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count, instret_count;
    core_trace_t trace;
    core_events_t events;

    int effect_fd, trace_fd;
    int queue_accepts, retired_tickets;
    bit hold_tx, hold_inflight, saw_inflight_fault;
    logic inflight_launched;
    logic [15:0] observed_high_water, observed_tx_high_water;
    int egress_length, packets_completed;
    logic [63:0] egress_id;
    logic [7:0] egress_bytes[TX_FRAME_BYTES];
    logic [7:0] frame_bytes[NETTSEND_MAX_FRAME_BYTES + 4];
    nettsend_rx_system #(.DATA_BYTES(DATA_BYTES), .SYMBOL_COUNT(SYMBOL_COUNT)) dut (.*);
    core_checker core_monitor (.*);
    assign m_ready = !rst && (hold_tx ? !dut.tx_permitted :
        (timestamp[2:0] == 0 && !(hold_inflight && inflight_launched && dut.tx_permitted)));
    always_ff @(posedge clk) begin
        if (rst) inflight_launched <= 0;
        else if (tx_launch) inflight_launched <= 1;
    end

    always @(posedge clk) begin
        if (rst) begin
            observed_high_water = 0;
            observed_tx_high_water = 0;
            queue_accepts = 0;
            retired_tickets = 0;
            egress_length = 0;
            packets_completed = 0;
            saw_inflight_fault = 0;
        end
        else begin
            if (hold_inflight && egress_length != 0 && feed_fault != 0 && !saw_inflight_fault) begin
                saw_inflight_fault = 1;
                $fwrite(effect_fd, "I %h\n", egress_id);
            end
            if (occupancy > observed_high_water) observed_high_water = occupancy;
            if (tx_occupancy > observed_tx_high_water) observed_tx_high_water = tx_occupancy;
            if (dut.pkt_req_valid && dut.pkt_req_ready)
                $fwrite(effect_fd, "R %h %h %h %h\n", dut.pkt_context.descriptor.feed_sequence,
                        dut.pkt_context.descriptor.epoch, dut.pkt_req.offset, dut.pkt_req.width);
            if (dut.pkt_release_valid && dut.pkt_release_ready && dut.pkt_context.valid)
                $fwrite(effect_fd, "P %h %h\n", dut.pkt_context.descriptor.feed_sequence, dut.pkt_context.descriptor.epoch);
            if (dut.apply_config) $fwrite(effect_fd, "C %h\n", epoch);
            if (dut.arm) $fwrite(effect_fd, "A %h\n", epoch);
            if (dut.disarm) $fwrite(effect_fd, "D %h\n", epoch);
            if (dut.transmitter.enqueue) queue_accepts++;
            if (dut.send_rsp_valid && dut.send_rsp_ready) begin
                if (events.ticket_enqueue != dut.send_rsp.success) $fatal(1, "SEND response and core event disagreed");
                $fwrite(effect_fd, "S %h %h %h %h\n", dut.pkt_context.descriptor.feed_sequence,
                        dut.pkt_context.descriptor.epoch, dut.send_rsp.success, dut.send_rsp.reason);
            end
            if (dut.registers.accept && dut.mmio_rmask == 4'hf &&
                dut.mmio_addr == NETTSEND_MMIO_BASE + NETTSEND_REG_TELEM_RX_FRAMES_LO)
                $fwrite(effect_fd, "H %h %h %h\n", observed_high_water, observed_tx_high_water, packets_completed);
            if (tx_launch != (m_valid && m_ready && m_sop)) $fatal(1, "launch differed from the accepted first beat");
            if (tx_launch) begin
                if (!dut.tx_permitted || tx_launch_command.epoch != epoch || tx_launch_timestamp != timestamp)
                    $fatal(1, "invalid TX launch");
                egress_id = tx_launch_command.ticket_id;
                $fwrite(effect_fd, "L %h %h %h %h %h %h %h %h %h\n",
                        tx_launch_command.ticket_id, tx_launch_command.trigger_sequence, tx_launch_command.epoch,
                        tx_launch_command.symbol, tx_launch_command.ingress_timestamp, tx_launch_command.staging.side,
                        tx_launch_command.staging.price, tx_launch_command.staging.quantity, tx_launch_timestamp);
            end
            if (m_valid && m_ready) begin
                if (m_sop != (egress_length == 0)) $fatal(1, "unexpected TX start marker");
                for (int lane = 0; lane < DATA_BYTES; lane++) begin
                    if (m_keep[lane] != (egress_length < TX_FRAME_BYTES)) $fatal(1, "invalid TX byte mask");
                    if (m_keep[lane]) begin
                        egress_bytes[egress_length] = m_data[8*lane +: 8];
                        egress_length++;
                    end
                end
                if (m_eop != (egress_length == TX_FRAME_BYTES)) $fatal(1, "unexpected TX end marker");
                if (m_eop) begin
                    $fwrite(effect_fd, "T %h ", egress_id);
                    foreach (egress_bytes[i]) $fwrite(effect_fd, "%02x", egress_bytes[i]);
                    $fwrite(effect_fd, "\n");
                    egress_length = 0;
                    packets_completed++;
                end
            end
            if (trace.valid) begin
                if (trace.ticket_enqueue) retired_tickets++;
                $fwrite(trace_fd, "%0d %h %h %h %h %h %h %h\n", trace.order, trace.pc, trace.inst,
                        trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_read_data, trace.mem_write_data);
            end
        end
    end

    task automatic drive_frame(input int id, input int length, input bit mac_error);
        $fwrite(effect_fd, "F %h %h\n", id, timestamp);
        for (int offset = 0; offset < length; offset += DATA_BYTES) begin
            s_valid = 1;
            s_sop = offset == 0;
            s_eop = offset + DATA_BYTES >= length;
            s_mac_error = s_eop && mac_error;
            s_status = 32'(id);
            for (int lane = 0; lane < DATA_BYTES; lane++) begin
                s_keep[lane] = offset + lane < length;
                s_data[8*lane +: 8] = s_keep[lane] ? frame_bytes[offset + lane] : 8'had;
            end
            #1;
            if (!s_ready) $fatal(1, "capture stalled live input");
            @(negedge clk);
        end
        s_valid = 0;
    endtask

    task automatic play(input string path);
        int source, round_no, next_round, tag, length, wait_rule, gap, mac;
        logic [63:0] start_sequence;
        source = $fopen(path, "r");
        if (!source) $fatal(1, "could not open frame replay");
        round_no = 0;
        while ($fscanf(source, "%d %h %h %h %d %d %d",
                       next_round, start_sequence, tag, length, wait_rule, gap, mac) == 7) begin
            if (tag <= 0 || length <= 0 || length > $size(frame_bytes)) $fatal(1, "invalid replay frame dimensions");
            if (next_round != round_no) begin
                if (round_no != 0) begin
                    while (armed) @(negedge clk);
                    config_data.first_sequence = start_sequence;
                    config_valid = 1;
                    #1;
                    if (!config_ready) $fatal(1, "disarmed control plane could not stage a new sequence");
                    @(negedge clk);
                    config_valid = 0;
                end
                while (!armed) @(negedge clk);
                if (expected_sequence != start_sequence) $fatal(1, "RESYNC applied the wrong staged sequence");
                round_no = next_round;
            end
            if (wait_rule != 0) begin
                #1;
                while (rx_busy || (wait_rule >= 2 && occupancy != 0) ||
                       (wait_rule == 3 && egress_length == 0)) @(negedge clk);
            end
            repeat (gap) @(negedge clk);
            for (int i = 0; i < length; i++)
                if ($fscanf(source, "%h", frame_bytes[i]) != 1) $fatal(1, "truncated frame replay");
            drive_frame(tag, length, mac != 0);
        end
        $fclose(source);
    endtask

    initial begin : run
        string itcm_path, dtcm_path, dump_path, effect_path, trace_path, fixture_path;
        logic [31:0] exit_pc, fault_address, expected_fault_pc;
        int expect_fault;
        bit replay_requested, finished;
        rst = 1;
        s_valid = 0;
        config_valid = 0;
        finished = 0;
        hold_tx = $test$plusargs("HOLD_TX");
        hold_inflight = $test$plusargs("HOLD_INFLIGHT");
        if (!$value$plusargs("ITCM=%s", itcm_path) || !$value$plusargs("DTCM=%s", dtcm_path) ||
            !$value$plusargs("DUMP=%s", dump_path) || !$value$plusargs("TRACE=%s", trace_path) ||
            !$value$plusargs("EFFECTS=%s", effect_path) || !$value$plusargs("EXIT_PC=%h", exit_pc))
            $fatal(1, "missing system test arguments");
        expect_fault = 0;
        if ($value$plusargs("FAULT=%d", expect_fault)) begin
            if (!$value$plusargs("FAULT_ADDRESS=%h", fault_address) ||
                !$value$plusargs("FAULT_PC=%h", expected_fault_pc))
                $fatal(1, "missing expected architectural fault details");
        end
        replay_requested = $value$plusargs("FRAMES=%s", fixture_path);
        $readmemh(itcm_path, dut.cpu.itcm.words);
        $readmemh(dtcm_path, dut.cpu.dtcm.words);
        trace_fd = $fopen(trace_path, "w");
        effect_fd = $fopen(effect_path, "w");
        if (!trace_fd || !effect_fd) $fatal(1, "could not create replay evidence");
        config_data = '{source_ip: 32'hc000_020a, destination_ip: 32'hef01_0203,
            source_port: 16'd16000, destination_port: 16'd17000, session: 80'h4e45545453454e443031,
            first_sequence: 64'h0220_f00d_ffff_fffc};
        config_symbols[0] = '{enabled: 1'b1, locate: 16'd12, symbol: 64'h2020204148504c41,
                              max_ticket_price: 32'd105000, max_ticket_quantity: 32'd150};
        config_symbols[1] = '{enabled: 1'b1, locate: 16'd500, symbol: 64'h2020202041544542,
                              max_ticket_price: 32'd104910, max_ticket_quantity: 32'd150};
        config_symbols[2] = '0;
        repeat (3) @(negedge clk);
        rst = 0;
        config_valid = 1;
        #1;
        if (!config_ready || armed || configured) $fatal(1, "reset or configuration staging state was wrong");
        @(negedge clk);
        config_valid = 0;
        if (configured || armed || epoch != 0) $fatal(1, "configuration applied before RESYNC");
        if (replay_requested) fork
            play(fixture_path);
        join_none

        repeat (200000) begin
            @(negedge clk);
            if (armed && config_ready) $fatal(1, "live armed feed accepted staged configuration");
            if (halted) begin
                if (expect_fault == 0 || int'(fault_code) != expect_fault ||
                    fault_pc != expected_fault_pc || fault_value != fault_address)
                    $fatal(1, "wrong CPU fault code=%0d pc=%h inst=%h value=%h", fault_code, fault_pc, fault_inst, fault_value);
                repeat (2) @(negedge clk);
                $display("PASS system precise CPU fault code=%0d addr=%h", fault_code, fault_value);
                finished = 1;
                break;
            end
            if (trace.valid && trace.pc == exit_pc) begin
                if (trace.inst != 32'h0000006f || expect_fault != 0 || dut.cpu.cpu_pipeline_i.regfile.data[10] != 0)
                    $fatal(1, "unexpected firmware exit status %h", dut.cpu.cpu_pipeline_i.regfile.data[10]);
                // Allow the monitor to observe the exit retirement.
                @(negedge clk);
                if (replay_requested && (occupancy != 0 || tx_occupancy != 0 || armed || rx_busy || tx_busy ||
                                         egress_length != 0 || dut.pkt_context.valid))
                    $fatal(1, "receive work escaped the replay");
                $display("PASS system ELF exit pc=%h cycles=%0d retired=%0d", exit_pc, cycle_count, instret_count);
                finished = 1;
                break;
            end
        end
        if (!finished) $fatal(1, "timeout waiting for system result");
        if (hold_inflight && !saw_inflight_fault) $fatal(1, "feed fault missed the stalled in-flight packet");
        if (queue_accepts != retired_tickets) $fatal(1, "queue accepted commands without matching SEND retirement");
        $fclose(trace_fd);
        $fclose(effect_fd);
        $writememh(dump_path, dut.cpu.dtcm.words);
        $finish;
    end
endmodule
