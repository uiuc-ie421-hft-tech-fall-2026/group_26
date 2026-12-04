// Synthetic descriptor replay, synchronous TCM, and programmable stalls.
module tb_pkt_v1 #(parameter bit ENABLE_SEND = 0);
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    message_context_t pkt_context;
    logic pkt_release_valid, pkt_release_ready;
    release_request_t pkt_release;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    pkt_fault_t pkt_read_fault;
    logic [31:0] pkt_status;
    logic pkt_pop;
    logic halted;
    logic [2:0] fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count, instret_count;
    core_trace_t trace;
    core_events_t events;
    ticket_staging_t ticket_staging;
    send_request_t send_req;
    send_response_t send_rsp;
    logic send_valid, send_ready, send_rsp_valid, send_rsp_ready;
    logic wrong_path_send_fetched;
    int send_fd;
    bit stale_send;

    localparam int SLOT_BYTES = 2048;
    localparam int MAX_MESSAGES = 16;
    localparam logic [63:0] GENERATION_BASE = 64'habcde000_ffffffff;
    int head, message_count, release_delay, release_fd;
    logic [63:0] generation_delta = 0;
    logic [15:0] message_lengths [0:MAX_MESSAGES-1];
    int delay_seed, start_offset;
    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0] imem_rmask, dmem_rmask, dmem_wmask;
    logic imem_resp, imem_error, dmem_resp, dmem_error;
    int fetch_delay, data_delay;
    bit wrong_path_pop_fetched;
    logic [31:0] fetch_rng, data_rng, release_rng, packet_rng;

    function automatic logic [31:0] advance_rng(input logic [31:0] previous);
        logic [31:0] state;
        state = previous ^ (previous << 13);
        state = state ^ (state >> 17);
        return state ^ (state << 5);
    endfunction

    function automatic int stall_cycles(input logic [31:0] state, input int slots);
        return delay_seed == 0 ? 0 : int'(state % unsigned'(slots));
    endfunction

    always_comb begin
        pkt_context = '0;
        pkt_context.valid = head < message_count;
        pkt_context.context_generation = (GENERATION_BASE + 64'(head)) ^ generation_delta;
        if (pkt_context.valid) begin
            pkt_context.descriptor.message_offset = 16'(start_offset);
            pkt_context.descriptor.message_length = message_lengths[head];
            pkt_context.descriptor.feed_sequence = 64'hfedcba98_76543210 + 64'(head);
            pkt_context.descriptor.ingress_timestamp = 64'h89abcdef_01234567 + 64'(head);
        end
    end

    assign pkt_release_ready = !rst && release_delay == 0;

    // Delay forwarding a request to the actual synchronous RAM. Both
    // instruction and data traffic may stall independently.
    always @(posedge clk) begin
        if (rst) begin
            fetch_rng <= 32'(delay_seed) ^ 32'h23f68192;
            data_rng <= 32'(delay_seed) ^ 32'h45b13f92;
            release_rng <= 32'(delay_seed) ^ 32'hd42df869;
            fetch_delay <= stall_cycles(32'(delay_seed), 7);
            data_delay <= stall_cycles(32'(delay_seed), 5);
            head <= 0;
            wrong_path_pop_fetched <= 0;
            wrong_path_send_fetched <= 0;
            release_delay <= delay_seed == 0 ? 0 : 2 + stall_cycles(32'(delay_seed), 5);
        end else begin
            if (imem_resp) begin
                if (imem_addr == NETTSEND_RESET_PC + 4 && imem_rdata == 32'h0000500b)
                    wrong_path_pop_fetched <= 1;
                if (imem_addr == NETTSEND_RESET_PC + 4 && imem_rdata[14:12] == 6 && imem_rdata[6:0] == 7'h0b)
                    wrong_path_send_fetched <= 1;
                fetch_rng <= advance_rng(fetch_rng);
                fetch_delay <= stall_cycles(fetch_rng, 11);
            end else if (fetch_delay != 0 && |imem_rmask) begin
                fetch_delay <= fetch_delay - 1;
            end
            if (dmem_resp) begin
                data_rng <= advance_rng(data_rng);
                data_delay <= stall_cycles(data_rng, 7);
            end else if (data_delay != 0 && (|dmem_rmask || |dmem_wmask)) begin
                data_delay <= data_delay - 1;
            end
            if (pkt_release_valid && pkt_release_ready) begin
                if (pkt_release.context_generation != pkt_context.context_generation ||
                    backend_busy || pkt_rsp_valid || |dmem_wmask || !events.pkt_pop)
                    $fatal(1, "out-of-order, stale, or untraced release");
                if (release_fd != 0)
                    $fwrite(release_fd, "%016x %0d %0d\n",
                            pkt_release.context_generation, pkt_context.valid, events.pkt_order);
                if (pkt_context.valid)
                    head <= head + 1;
                release_rng <= advance_rng(release_rng);
                release_delay <= stall_cycles(release_rng, 8);
            end else if (pkt_release_valid && release_delay != 0) begin
                release_delay <= release_delay - 1;
            end
        end
    end

    tcm_bank #(.BASE(NETTSEND_RESET_PC), .BYTES(NETTSEND_ITCM_BYTES), .READ_ONLY(1)) itcm (
        .clk(clk), .rst(rst), .addr(imem_addr), .rmask(fetch_delay == 0 ? imem_rmask : 4'd0),
        .wmask(4'd0), .wdata(32'd0), .rdata(imem_rdata), .resp(imem_resp), .error(imem_error)
    );
    tcm_bank #(.BASE(32'haaab0000), .BYTES(NETTSEND_DTCM_BYTES)) dtcm (
        .clk(clk), .rst(rst), .addr(dmem_addr), .rmask(data_delay == 0 ? dmem_rmask : 4'd0),
        .wmask(data_delay == 0 ? dmem_wmask : 4'd0), .wdata(dmem_wdata), .rdata(dmem_rdata),
        .resp(dmem_resp), .error(dmem_error)
    );
    cpu_pipeline #(.PACKET_V1(1), .ENABLE_SEND(ENABLE_SEND)) dut (
        .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(pkt_pop), .pkt_addr(), .pkt_rdata(32'd0), .*
    );
    core_checker checker_i (.*);

    if (ENABLE_SEND) begin : delayed_send
        int ready_in, reply_in, attempts;
        bit pending;
        assign ticket_staging = '{side: NETTSEND_SIDE_BUY, quantity: 32'd19, price: dtcm.words[0]};
        assign send_ready = !rst && !pending && ready_in == 0;
        assign send_rsp_valid = !rst && pending && reply_in == 0;

        always @(posedge clk) begin
            if (rst) begin
                ready_in <= 3 + stall_cycles(32'(delay_seed), 7);
                reply_in <= 0;
                attempts <= 0;
                pending <= 0;
                send_rsp <= '0;
            end else begin
                if (send_valid && ready_in != 0) ready_in <= ready_in - 1;
                if (send_valid && send_ready) begin
                    if (dut.ex_mem_reg.valid || dut.mem_wb_reg.valid || send_req.staging != ticket_staging)
                        $fatal(1, "SEND overtook older work or used stale ticket staging");
                    if (send_fd != 0)
                        $fwrite(send_fd, "%h %0d %0d %0d\n", send_req.context_generation, send_req.staging.price,
                                dut.id_ex_reg.order, !attempts[0]);
                    attempts <= attempts + 1;
                    pending <= 1;
                    reply_in <= 5 + stall_cycles(32'(delay_seed), 11);
                    send_rsp <= '{context_generation: send_req.context_generation ^ (stale_send ? 64'h0000000100000001 : 64'd0),
                                  success: !attempts[0],
                                  reason: attempts[0] ? NETTSEND_SEND_FULL : NETTSEND_SEND_OK};
                end
                if (pending && reply_in != 0) reply_in <= reply_in - 1;
                if (send_rsp_valid && send_rsp_ready) begin
                    pending <= 0;
                    ready_in <= 2 + stall_cycles(32'(delay_seed), 5);
                end
            end
        end
    end else begin : no_send
        assign ticket_staging = '0;
        assign send_ready = 0;
        assign send_rsp_valid = 0;
        assign send_rsp = '0;
    end

    logic [7:0] backing [0:SLOT_BYTES*MAX_MESSAGES-1];
    logic [31:0] assembled_data;
    bit backend_busy, reject, corrupt_generation;
    int wait_count, request_count, ready_delay;
    int rsp_count;
    int request_fd;

    assign pkt_req_ready = !rst && !backend_busy && !pkt_rsp_valid && ready_delay == 0;
    // Reference storage chooses bytes only after a validated request crosses the interface.
    always_comb begin
        assembled_data = 0;
        for (int k = 0; k < 4; k++)
            if (pkt_context.valid && k < int'(pkt_req.width) && pkt_req.offset + k + 32'(start_offset) < 32'd2048)
                assembled_data = (assembled_data << 8) |
                                 {24'd0, backing[head*SLOT_BYTES + 32'(start_offset) + pkt_req.offset + k]};
    end

    always @(posedge clk) begin
        if (rst) begin
            backend_busy <= 0;
            pkt_rsp_valid <= 0;
            pkt_rsp <= '0;
            wait_count <= 0;
            packet_rng <= 32'(delay_seed) ^ 32'hc48950af;
            ready_delay <= stall_cycles(32'(delay_seed), 6);
            request_count <= 0;
            rsp_count <= 0;
        end else begin
            if (ready_delay > 0 && pkt_req_valid)
                ready_delay <= ready_delay - 1;
            if (pkt_req_valid && pkt_req_ready) begin
                if (!pkt_context.valid || pkt_req.context_generation != pkt_context.context_generation ||
                    33'(pkt_req.offset) + 33'(pkt_req.width) > 33'(pkt_context.descriptor.message_length) ||
                    !(pkt_req.width inside {NETTSEND_WIDTH_BYTE, NETTSEND_WIDTH_HALF, NETTSEND_WIDTH_WORD}))
                    $fatal(1, "invalid request reached the backing storage");
                request_count <= request_count + 1;
                if (request_fd != 0)
                    $fwrite(request_fd, "%0d %0d\n", pkt_req.offset, pkt_req.width);
                pkt_rsp <= '{
                    context_generation: pkt_req.context_generation ^ (corrupt_generation ? 64'h100000000 : 64'd0),
                    data: reject ? 32'hdeadbeef : assembled_data |
                          (pkt_req.width == NETTSEND_WIDTH_BYTE ? 32'hffffff00 :
                           pkt_req.width == NETTSEND_WIDTH_HALF ? 32'hffff0000 : 32'd0),
                    fault: reject ? NETTSEND_READ_BOUNDS : NETTSEND_READ_OK
                };
                packet_rng <= advance_rng(packet_rng);
                wait_count <= stall_cycles(packet_rng, 9);
                backend_busy <= 1;
            end
            if (backend_busy) begin
                if (wait_count == 0) begin
                    backend_busy <= 0;
                    pkt_rsp_valid <= 1;
                end else begin
                    wait_count <= wait_count - 1;
                end
            end
            if (pkt_rsp_valid && pkt_rsp_ready) begin
                pkt_rsp_valid <= 0;
                rsp_count <= rsp_count + 1;
                packet_rng <= advance_rng(packet_rng);
                ready_delay <= stall_cycles(packet_rng, 5);
            end
            if (pkt_pop) $fatal(1, "legacy POP escaped in version 1");
            if (rsp_count > request_count || request_count - rsp_count > 1)
                $fatal(1, "packet controller repeated a transaction");
        end
    end
    assert property (@(posedge clk) disable iff (rst)
        pkt_rsp_valid && !pkt_rsp_ready |=> pkt_rsp_valid && $stable(pkt_rsp))
        else $fatal(1, "synthetic backend failed to hold a response");

    task automatic reset_core();
        rst = 1;
        #1;
        if (pkt_req_valid || pkt_rsp_ready || pkt_pop || pkt_release_valid || send_valid || send_rsp_ready)
            $fatal(1, "packet handshake escaped reset");
        repeat (3) @(negedge clk);
        if (pkt_read_fault != NETTSEND_READ_OK || pkt_rsp_valid || backend_busy)
            $fatal(1, "reset failed to cancel/clear packet state");
        rst = 0;
    endtask

    initial begin
        string image, packet, trace_path, requests_path, state_path;
        string mode, dtcm_path, dump_path, lengths_path, release_path, send_path;
        int length, fd, state_fd;
        logic [31:0] exit_pc;
        bit finished, check_exit;
        int exit_status;
        if (!$value$plusargs("IMAGE=%s", image) || !$value$plusargs("PACKET=%s", packet) ||
            !$value$plusargs("TRACE=%s", trace_path) || !$value$plusargs("REQUESTS=%s", requests_path) ||
            !$value$plusargs("STATE=%s", state_path) || !$value$plusargs("LEN=%d", length) ||
            !$value$plusargs("SEED=%d", delay_seed))
            $fatal(1, "missing packet test input");
        mode = "normal";
        void'($value$plusargs("MODE=%s", mode));
        reject = mode == "reject";
        corrupt_generation = mode == "stale_reply";
        stale_send = mode == "stale_send";
        start_offset = 11;
        void'($value$plusargs("START_OFFSET=%d", start_offset));
        message_count = $test$plusargs("ABSENT") ? 0 : 1;
        message_lengths[0] = 16'(length);
        if ($value$plusargs("LENGTHS=%s", lengths_path)) begin
            if (!$value$plusargs("COUNT=%d", message_count) ||
                message_count < 1 || message_count > MAX_MESSAGES)
                $fatal(1, "bad synthetic replay count");
            $readmemh(lengths_path, message_lengths, 0, message_count-1);
        end
        check_exit = $value$plusargs("EXIT_PC=%h", exit_pc);
        if (check_exit && !$value$plusargs("EXIT_STATUS=%d", exit_status))
            $fatal(1, "missing expected ELF status");
        $readmemh(image, itcm.words);
        if ($value$plusargs("DTCM=%s", dtcm_path))
            $readmemh(dtcm_path, dtcm.words);
        if (message_count != 0)
            $readmemh(packet, backing, 0, message_count*SLOT_BYTES-1);
        reset_core();

        if (ENABLE_SEND && (mode == "reset_send_req" || mode == "reset_send_rsp")) begin
            do @(negedge clk);
            while (mode == "reset_send_req" ? !(send_valid && !send_ready) : !send_rsp_valid);
            reset_core();
        end
        if (mode == "reset_req" || mode == "reset_rsp" || mode == "reset_fault" || mode == "reset_release") begin
            if (mode == "reset_req") wait (pkt_req_valid && !pkt_req_ready);
            else if (mode == "reset_rsp") wait (pkt_rsp_valid);
            else if (mode == "reset_release") wait (pkt_release_valid && !pkt_release_ready);
            else wait (pkt_read_fault != NETTSEND_READ_OK);
            @(negedge clk);
            reset_core();
        end

        request_fd = $fopen(requests_path, "w");
        if (!$value$plusargs("RELEASES=%s", release_path)) $fatal(1, "missing release log");
        release_fd = $fopen(release_path, "w");
        if ($value$plusargs("SENDS=%s", send_path)) begin
            send_fd = $fopen(send_path, "w");
            if (!send_fd) $fatal(1, "could not create SEND log");
        end
        fd = $fopen(trace_path, "w");
        if (!request_fd || !fd || !release_fd) $fatal(1, "could not create packet test outputs");
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
        finished = 0;
        while (!finished) begin
            @(posedge clk);
            if (trace.valid) begin
                $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                    trace.order, trace.pc, trace.inst, trace.reg_write ? trace.rd : 0, trace.rd_data,
                    trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_write_data,
                    trace.mem_read_data, trace.pkt_pop);
                if (check_exit ? trace.pc == exit_pc : trace.inst == 32'h0000006f) begin
                    if (check_exit && (trace.inst != 32'h0000006f ||
                                       dut.regfile.data[10] != unsigned'(exit_status)))
                        $fatal(1, "unexpected ELF exit instruction/status");
                    finished = 1;
                end
            end
            if (halted) finished = 1;
            @(negedge clk);
            // Deliberately violate the context hold contract after response capture.
            if ((mode == "stale_context" && dut.packet_done) ||
                (mode == "stale_release" && pkt_release_valid && !pkt_release_ready))
                generation_delta ^= 64'h100000000;
        end
        if (request_count != rsp_count) $fatal(1, "unconsumed response");
        if ($test$plusargs("CHECK_WRONG_POP") && !wrong_path_pop_fetched)
            $fatal(1, "wrong-path POP never reached the fetch response interface");
        if ($test$plusargs("CHECK_WRONG_SEND") && !wrong_path_send_fetched)
            $fatal(1, "wrong-path SEND never reached the fetch response interface");
        if (send_fd) $fclose(send_fd);
        $fclose(fd);
        $fclose(request_fd);
        request_fd = 0;
        state_fd = $fopen(state_path, "w");
        if (!state_fd) $fatal(1, "could not create packet test state");
        $fwrite(state_fd, "%0d %08x %08x %08x %0d %0d\n",
                fault_code, fault_pc, fault_inst, fault_value, pkt_read_fault, pkt_status);
        $fclose(state_fd);
        $fclose(release_fd);
        release_fd = 0;
        if ($value$plusargs("DUMP=%s", dump_path))
            $writememh(dump_path, dtcm.words);
        $finish;
    end

    initial begin
        repeat (350000) @(posedge clk);
        $fatal(1, "packet test timed out");
    end
endmodule
