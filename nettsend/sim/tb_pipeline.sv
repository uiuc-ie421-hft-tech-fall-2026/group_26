// Pipeline unit test with random-latency memories and commit-trace dump.
module tb_pipeline;
    logic clk, rst;
    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0]  imem_rmask, dmem_rmask, dmem_wmask;
    logic        imem_resp, dmem_resp;
    logic        pkt_valid;
    logic [15:0] pkt_len, pkt_addr;
    logic        pkt_pop;
    logic [31:0] pkt_rdata;

    int seed;
    string prog;
    string trace_path;
    int fd;
    int commits;
    int timeout_cycles;
    int pkt_pops;

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    mem_delay #(.MAX_LAT(6), .IS_IMEM(1)) imem (
        .clk(clk), .rst(rst),
        .addr(imem_addr), .rmask(imem_rmask), .wmask(4'h0), .wdata(32'h0),
        .rdata(imem_rdata), .resp(imem_resp), .seed(seed)
    );

    mem_delay #(.MAX_LAT(8), .IS_IMEM(0)) dmem (
        .clk(clk), .rst(rst),
        .addr(dmem_addr), .rmask(dmem_rmask), .wmask(dmem_wmask), .wdata(dmem_wdata),
        .rdata(dmem_rdata), .resp(dmem_resp), .seed(seed ^ 32'hdeadbeef)
    );

    // Simple single/multi frame packet window for tests
    logic [7:0] frames [0:1][0:63];
    int frame_len [0:1];
    int cur_frame;
    int nframes;

    always_comb begin
        pkt_valid = (cur_frame < nframes);
        pkt_len   = pkt_valid ? frame_len[cur_frame][15:0] : 16'd0;
        pkt_rdata = 32'h0;
        if (pkt_valid) begin
            pkt_rdata[7:0]   = frames[cur_frame][pkt_addr];
            pkt_rdata[15:8]  = frames[cur_frame][pkt_addr+1];
            pkt_rdata[23:16] = frames[cur_frame][pkt_addr+2];
            pkt_rdata[31:24] = frames[cur_frame][pkt_addr+3];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cur_frame <= 0;
            pkt_pops  <= 0;
        end else if (pkt_pop && pkt_valid) begin
            cur_frame <= cur_frame + 1;
            pkt_pops  <= pkt_pops + 1;
        end
    end

    cpu_pipeline dut (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata), .imem_resp(imem_resp), .imem_error(1'b0),
        .dmem_addr(dmem_addr), .dmem_rmask(dmem_rmask),
        .dmem_wmask(dmem_wmask), .dmem_rdata(dmem_rdata),
        .dmem_wdata(dmem_wdata), .dmem_resp(dmem_resp), .dmem_error(1'b0),
        .pkt_valid(pkt_valid), .pkt_len(pkt_len),
        .pkt_pop(pkt_pop), .pkt_addr(pkt_addr), .pkt_rdata(pkt_rdata),
        .pkt_context('0), .pkt_release_valid(), .pkt_release_ready(1'b0), .pkt_release(),
        .pkt_req_valid(), .pkt_req_ready(1'b0), .pkt_req(),
        .pkt_rsp_valid(1'b0), .pkt_rsp_ready(), .pkt_rsp('0),
        .pkt_read_fault(), .pkt_status(),
        .ticket_staging('0), .send_valid(), .send_ready(1'b0), .send_req(),
        .send_rsp_valid(1'b0), .send_rsp_ready(), .send_rsp('0),
        .halted(), .fault_code(), .fault_pc(), .fault_inst(), .fault_value(),
        .cycle_count(), .instret_count(), .trace(), .events()
    );

    // Load a synthetic ITCH-like frame (price at offset 44 = 10000)
    task automatic load_default_frames();
        int i;
        nframes = 1;
        frame_len[0] = 52;
        for (i = 0; i < 64; i++) frames[0][i] = 8'h00;
        frames[0][12] = 8'h08; frames[0][13] = 8'h00;
        frames[0][23] = 8'd17;
        frames[0][42] = 8'h41;
        frames[0][43] = 8'h00;
        frames[0][44] = 8'h00; frames[0][45] = 8'h00;
        frames[0][46] = 8'h27; frames[0][47] = 8'h10; // 10000 BE
        frames[0][48] = 8'h00; frames[0][49] = 8'h00;
        frames[0][50] = 8'h00; frames[0][51] = 8'h64;
        // second frame with price 20000
        nframes = 2;
        frame_len[1] = 52;
        for (i = 0; i < 64; i++) frames[1][i] = frames[0][i];
        frames[1][46] = 8'h4e; frames[1][47] = 8'h20; // 20000
    endtask

    core_checker #(.CSR_PATH("sim/obj_pipeline/csr.csv")) checker_i (
        .clk(clk), .rst(rst), .halted(dut.halted),
        .cycle_count(dut.cycle_count), .instret_count(dut.instret_count),
        .trace(dut.trace), .events(dut.events)
    );

    initial begin
        seed = 1;
        prog = "tests/asm/alu_fwd.hex";
        trace_path = "sim/obj_pipeline/dut_trace.csv";
        timeout_cycles = 20000;
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("PROG=%s", prog));
        void'($value$plusargs("TRACE=%s", trace_path));
        void'($value$plusargs("TIMEOUT=%d", timeout_cycles));

        rst = 1;
        load_default_frames();
        imem.load_hex(prog);
        // mirror program into dmem space too (same addresses)
        dmem.load_hex(prog);

        fd = $fopen(trace_path, "w");
        if (!fd) $fatal(1, "cannot open trace %s", trace_path);
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");

        repeat (5) @(posedge clk);
        @(negedge clk); rst = 0;

        commits = 0;
        begin
            bit done;
            done = 0;
            for (int c = 0; c < timeout_cycles && !done; c++) begin
                @(posedge clk);
                if (dut.halted) $fatal(1, "unexpected CPU fault code=%0d pc=%h", dut.fault_code, dut.fault_pc);
                if (dut.commit) begin
                    $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                        dut.monitor_order,
                        dut.monitor_pc_rdata,
                        dut.monitor_inst,
                        dut.monitor_regf_we ? dut.monitor_rd_addr : 0,
                        dut.monitor_regf_we ? dut.monitor_rd_wdata : 0,
                        dut.monitor_mem_addr,
                        dut.monitor_mem_rmask,
                        dut.monitor_mem_wmask,
                        dut.monitor_mem_wdata,
                        dut.monitor_mem_rdata,
                        dut.trace.pkt_pop ? 1 : 0
                    );
                    commits++;
                    if (dut.monitor_inst == 32'h0000006f)
                        done = 1;
                end
            end
            $fclose(fd);
            if (!done)
                $fatal(1, "timeout after %0d cycles, commits=%0d", timeout_cycles, commits);
            $display("PASS pipeline commits=%0d pops=%0d", commits, pkt_pops);
            $finish;
        end
    end
endmodule
