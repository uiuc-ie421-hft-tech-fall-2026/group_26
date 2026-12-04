// Runtime programs with independently injected bus errors and reset interruption.
module tb_core_contract #(
    parameter logic [63:0] CYCLE_RESET_VALUE = 0,
    parameter logic [63:0] INSTRET_RESET_VALUE = 0
);
    import rv32i_types::*;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;
    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0] imem_rmask, dmem_rmask, dmem_wmask;
    logic imem_resp, dmem_resp, imem_error, dmem_error;
    logic pkt_pop;
    logic [15:0] pkt_addr;
    int seed = 1;
    logic [31:0] bad_fetch = 32'hffffffff, bad_data = 32'hffffffff;
    string program_path, trace_path, state_path, reset_mode;
    int fd, state_fd, commits, pops;
    int fetch_errors_seen = 0;
    always @(posedge clk) begin
        if (rst) fetch_errors_seen = 0;
        else if (imem_resp && imem_error) fetch_errors_seen++;
    end
    bit done;
    bit error_noise = 0;
    logic [63:0] halted_instret;
    core_trace_t trace;
    core_events_t events;
    logic halted;
    logic [2:0] fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count, instret_count;

    assign imem_error = (imem_resp && imem_addr == bad_fetch) || (error_noise && !imem_resp);
    assign dmem_error = (dmem_resp && dmem_addr == bad_data) || (error_noise && !dmem_resp);
    mem_delay #(.MAX_LAT(6)) imem (
        .clk(clk), .rst(rst), .addr(imem_addr), .rmask(imem_rmask),
        .wmask(4'd0), .wdata(32'd0), .rdata(imem_rdata), .resp(imem_resp), .seed(seed)
    );
    // A faulting store is serviced as a read: the error response has no write effect.
    mem_delay #(.MAX_LAT(13)) dmem (
        .clk(clk), .rst(rst), .addr(dmem_addr),
        .rmask(dmem_addr == bad_data && |dmem_wmask ? 4'hf : dmem_rmask),
        .wmask(dmem_addr == bad_data ? 4'd0 : dmem_wmask),
        .wdata(dmem_wdata), .rdata(dmem_rdata), .resp(dmem_resp), .seed(seed ^ 32'h12345678)
    );
    cpu_pipeline #(.CYCLE_RESET_VALUE(CYCLE_RESET_VALUE), .INSTRET_RESET_VALUE(INSTRET_RESET_VALUE)) dut (
        .clk(clk), .rst(rst), .imem_addr(imem_addr), .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata), .imem_resp(imem_resp), .imem_error(imem_error),
        .dmem_addr(dmem_addr), .dmem_rmask(dmem_rmask), .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata), .dmem_resp(dmem_resp), .dmem_error(dmem_error),
        .pkt_valid(1'b1), .pkt_len(16'd52), .pkt_pop(pkt_pop), .pkt_addr(pkt_addr), .pkt_rdata(32'h10270000),
        .pkt_context('0), .pkt_release_valid(), .pkt_release_ready(1'b0), .pkt_release(),
        .pkt_req_valid(), .pkt_req_ready(1'b0), .pkt_req(),
        .pkt_rsp_valid(1'b0), .pkt_rsp_ready(), .pkt_rsp('0),
        .pkt_read_fault(), .pkt_status(),
        .ticket_staging('0), .send_valid(), .send_ready(1'b0), .send_req(),
        .send_rsp_valid(1'b0), .send_rsp_ready(), .send_rsp('0),
        .halted(halted), .fault_code(fault_code), .fault_pc(fault_pc), .fault_inst(fault_inst), .fault_value(fault_value),
        .cycle_count(cycle_count), .instret_count(instret_count), .trace(trace), .events(events)
    );
    core_checker #(.CYCLE_RESET_VALUE(CYCLE_RESET_VALUE), .INSTRET_RESET_VALUE(INSTRET_RESET_VALUE)) checker_i (
        .clk(clk), .rst(rst), .halted(halted), .cycle_count(cycle_count), .instret_count(instret_count),
        .trace(trace), .events(events)
    );

    task automatic reset_core();
        @(negedge clk); rst = 1;
        repeat (3) @(posedge clk);
        @(negedge clk);
        assert (!halted && fault_code == 0 && instret_count == INSTRET_RESET_VALUE)
            else $fatal(1, "reset did not clear halt/fault/counters");
        rst = 0;
    endtask

    initial begin
        program_path = ""; trace_path = ""; state_path = ""; reset_mode = "none";
        void'($value$plusargs("PROG=%s", program_path));
        void'($value$plusargs("TRACE=%s", trace_path));
        void'($value$plusargs("STATE=%s", state_path));
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("BAD_FETCH=%h", bad_fetch));
        void'($value$plusargs("BAD_DATA=%h", bad_data));
        void'($value$plusargs("RESET_MODE=%s", reset_mode));
        void'($value$plusargs("ERROR_NOISE=%d", error_noise));
        // Initialize before the first active edge; reset cancels requests, not RAM contents.
        imem.load_hex(program_path);
        for (int n = 0; n < 64; n++) dmem.store_word(32'h1000 + 4*n, 4'hf, 0);
        dmem.store_word(0, 4'hf, 0);
        reset_core();
        if (reset_mode != "none") begin
            if (reset_mode == "fetch") wait (dut.fetch_pending && !imem_resp);
            else if (reset_mode == "memory") wait (dut.mem_busy);
            else if (reset_mode == "csr") wait (events.csr_sample);
            else if (reset_mode == "pop") wait (events.pkt_pop);
            else if (reset_mode == "fault") wait (halted);
            else $fatal(1, "unknown reset mode");
            reset_core();
        end
        fd = $fopen(trace_path, "w");
        if (!fd) $fatal(1, "cannot open trace");
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
        commits = 0; pops = 0; done = 0;
        while (!done) begin
            @(posedge clk);
            if (events.pkt_pop) pops++;
            if (trace.valid) begin
                $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                    trace.order, trace.pc, trace.inst, trace.reg_write ? trace.rd : 0, trace.rd_data,
                    trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_write_data, trace.mem_read_data,
                    trace.pkt_pop ? 1 : 0);
                commits++;
                if (trace.inst == 32'h0000006f) done = 1;
            end
            if (halted) done = 1;
        end
        $fclose(fd);
        // Allow the final WB edge to commit before checking architectural state.
        @(negedge clk);
        if (halted) begin
            halted_instret = instret_count;
            repeat (5) @(negedge clk);
            assert (instret_count == halted_instret) else $fatal(1, "retirement continued after halt");
        end
        state_fd = $fopen(state_path, "w");
        if (!state_fd) $fatal(1, "cannot open state");
        $fwrite(state_fd, "{\"code\":%0d,\"pc\":%0d,\"inst\":%0d,\"value\":%0d,\"commits\":%0d,\"pops\":%0d,\"fetch_errors_seen\":%0d,\"regs\":[",
            fault_code, fault_pc, fault_inst, fault_value, commits, pops, fetch_errors_seen);
        for (int n = 0; n < 32; n++) $fwrite(state_fd, "%s%0d", n == 0 ? "" : ",", dut.regfile.data[n]);
        $fwrite(state_fd, "],\"memory\":[");
        for (int n = 0; n < 64; n++) $fwrite(state_fd, "%s%0d", n == 0 ? "" : ",", dmem.load_word(32'h1000 + 4*n));
        $fwrite(state_fd, "]}\n");
        $fclose(state_fd);
        $display("PASS core harness completed commits=%0d fault=%0d", commits, fault_code);
        $finish;
    end
    initial begin
        repeat (30000) @(posedge clk);
        $fatal(1, "core contract timeout");
    end
endmodule
