// Synthetic single-message storage with neighboring bytes and programmable stalls.
module tb_pkt_v1;
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    message_context_t pkt_context;
    logic pkt_release_complete = 0;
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

    cpu_tcm #(.PACKET_V1(1)) dut (
        .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(pkt_pop), .pkt_addr(), .pkt_rdata(32'd0), .*
    );
    core_checker checker_i (.*);

    int start_offset;
    logic [7:0] backing [0:2047];
    logic [31:0] assembled_data;
    bit backend_busy, reject, corrupt_generation;
    int wait_count, request_count, delay_seed, ready_delay;
    int rsp_count;
    int request_fd;

    assign pkt_req_ready = !rst && !backend_busy && !pkt_rsp_valid && ready_delay == 0;
    // Reference storage chooses bytes only after a validated request crosses the interface.
    always_comb begin
        assembled_data = 0;
        for (int k = 0; k < 4; k++)
            if (k < int'(pkt_req.width) && pkt_req.offset + k + 32'(start_offset) < 32'd2048)
                assembled_data = (assembled_data << 8) |
                                 {24'd0, backing[32'(start_offset) + pkt_req.offset + k]};
    end

    always @(posedge clk) begin
        if (rst) begin
            backend_busy <= 0;
            pkt_rsp_valid <= 0;
            pkt_rsp <= '0;
            wait_count <= 0;
            ready_delay <= delay_seed % 6;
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
                wait_count <= (request_count * 11 + delay_seed) % 9;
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
                ready_delay <= (request_count + delay_seed * 3) % 5;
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
        if (pkt_req_valid || pkt_rsp_ready || pkt_pop) $fatal(1, "packet handshake escaped reset");
        repeat (3) @(negedge clk);
        if (pkt_read_fault != NETTSEND_READ_OK || pkt_rsp_valid || backend_busy)
            $fatal(1, "reset failed to cancel/clear packet state");
        rst = 0;
    endtask

    initial begin
        string image, packet, trace_path, requests_path, state_path;
        string mode;
        bit absent, clear_check;
        int length, fd, state_fd;
        bit finished;
        if (!$value$plusargs("IMAGE=%s", image) || !$value$plusargs("PACKET=%s", packet) ||
            !$value$plusargs("TRACE=%s", trace_path) || !$value$plusargs("REQUESTS=%s", requests_path) ||
            !$value$plusargs("STATE=%s", state_path) || !$value$plusargs("LEN=%d", length) ||
            !$value$plusargs("SEED=%d", delay_seed))
            $fatal(1, "missing packet test input");
        mode = "normal";
        void'($value$plusargs("MODE=%s", mode));
        absent = $test$plusargs("ABSENT");
        clear_check = $test$plusargs("CLEAR");
        reject = mode == "reject";
        corrupt_generation = mode == "stale_reply";
        pkt_context = '0;
        pkt_context.valid = !absent;
        pkt_context.context_generation = 64'habcde000_feed4321;
        start_offset = 11;
        void'($value$plusargs("START_OFFSET=%d", start_offset));
        pkt_context.descriptor.message_offset = 16'(start_offset);
        pkt_context.descriptor.message_length = 16'(length);
        $readmemh(image, dut.itcm.words);
        $readmemh(packet, backing);
        reset_core();

        if (mode == "reset_req" || mode == "reset_rsp" || mode == "reset_fault") begin
            if (mode == "reset_req") wait (pkt_req_valid && !pkt_req_ready);
            else if (mode == "reset_rsp") wait (pkt_rsp_valid);
            else wait (pkt_read_fault != NETTSEND_READ_OK);
            @(negedge clk);
            reset_core();
        end

        request_fd = $fopen(requests_path, "w");
        fd = $fopen(trace_path, "w");
        if (!request_fd || !fd) $fatal(1, "could not create packet test outputs");
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
        finished = 0;
        while (!finished) begin
            @(posedge clk);
            if (trace.valid) begin
                $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                    trace.order, trace.pc, trace.inst, trace.reg_write ? trace.rd : 0, trace.rd_data,
                    trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_write_data,
                    trace.mem_read_data, trace.pkt_pop);
                if (trace.inst == 32'h0000006f) finished = 1;
            end
            if (halted) finished = 1;
            @(negedge clk);
            // Deliberately violate the context hold contract after response capture.
            if (mode == "stale_context" && dut.cpu_pipeline_i.packet_done)
                pkt_context.context_generation ^= 64'h100000000;
        end
        if (request_count != rsp_count) $fatal(1, "unconsumed response");
        $fclose(fd);
        $fclose(request_fd);
        request_fd = 0;
        state_fd = $fopen(state_path, "w");
        if (!state_fd) $fatal(1, "could not create packet test state");
        $fwrite(state_fd, "%0d %08x %08x %08x %0d %0d\n",
                fault_code, fault_pc, fault_inst, fault_value, pkt_read_fault, pkt_status);
        $fclose(state_fd);
        if (clear_check) begin
            if (pkt_read_fault == NETTSEND_READ_OK) $fatal(1, "release test did not latch a fault");
            pkt_release_complete = 1;
            @(negedge clk);
            pkt_release_complete = 0;
            if (pkt_read_fault != NETTSEND_READ_OK || (pkt_status & NETTSEND_STATUS_READ_FAULT) != 0)
                $fatal(1, "accepted external release did not clear the sticky fault");
        end
        $finish;
    end

    initial begin
        repeat (12000) @(posedge clk);
        $fatal(1, "packet test timed out");
    end
endmodule
