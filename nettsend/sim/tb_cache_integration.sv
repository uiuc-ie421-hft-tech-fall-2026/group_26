// Full CPU + memory subsystem integration test.
module tb_cache_integration;
    import nettsend_v1_pkg::*;
    logic clk, rst;
    logic [31:0] dram_addr, dram_raddr;
    logic dram_read, dram_write, dram_ready, dram_rvalid;
    logic [63:0] dram_wdata, dram_rdata;

    logic pkt_valid;
    logic [15:0] pkt_len, pkt_addr;
    logic pkt_pop;
    logic [31:0] pkt_rdata;

    int seed;
    string prog;
    string trace_path;
    int fd, commits, timeout_cycles;
    logic [31:0] expected_mmio;
    bit expect_mmio;
    int expected_prefix;

    always @(posedge clk) begin
        if (!rst && expect_mmio) begin
            if ((dram_read || dram_write) && (dram_addr - NETTSEND_MMIO_BASE) < NETTSEND_MMIO_SIZE)
                $fatal(1, "MMIO request escaped to DRAM");
            if ((dut.imem_mmio && |dut.memory_subsystem_i.imem_rmask) ||
                (dut.dmem_mmio && (|dut.memory_subsystem_i.dmem_rmask || |dut.memory_subsystem_i.dmem_wmask)))
                $fatal(1, "MMIO request escaped to cache");
        end
    end

    logic [7:0] frames [0:1][0:63];
    int frame_len [0:1];
    int cur_frame, nframes;

    initial begin clk = 0; forever #5 clk = ~clk; end

    always_comb begin
        pkt_valid = (cur_frame < nframes);
        pkt_len = pkt_valid ? frame_len[cur_frame][15:0] : 16'd0;
        pkt_rdata = 32'h0;
        if (pkt_valid) begin
            pkt_rdata[7:0]   = frames[cur_frame][pkt_addr];
            pkt_rdata[15:8]  = frames[cur_frame][pkt_addr+1];
            pkt_rdata[23:16] = frames[cur_frame][pkt_addr+2];
            pkt_rdata[31:24] = frames[cur_frame][pkt_addr+3];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) cur_frame <= 0;
        else if (pkt_pop && pkt_valid) cur_frame <= cur_frame + 1;
    end

    cpu dut (
        .clk(clk), .rst(rst),
        .dram_addr(dram_addr), .dram_read(dram_read), .dram_write(dram_write),
        .dram_wdata(dram_wdata), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid),
        .pkt_valid(pkt_valid), .pkt_len(pkt_len), .pkt_pop(pkt_pop),
        .pkt_addr(pkt_addr), .pkt_rdata(pkt_rdata),
        .halted(), .fault_code(), .fault_pc(), .fault_inst(), .fault_value(),
        .cycle_count(), .instret_count(), .trace(), .events()
    );

    dram_model dram (
        .clk(clk), .rst(rst),
        .dram_addr(dram_addr), .dram_read(dram_read), .dram_write(dram_write),
        .dram_wdata(dram_wdata), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid),
        .seed(seed)
    );

    task automatic load_frames();
        int i;
        nframes = 2;
        frame_len[0] = 52; frame_len[1] = 52;
        for (i = 0; i < 64; i++) begin frames[0][i] = 0; frames[1][i] = 0; end
        frames[0][44] = 0; frames[0][45] = 0; frames[0][46] = 8'h27; frames[0][47] = 8'h10;
        frames[1][44] = 0; frames[1][45] = 0; frames[1][46] = 8'h4e; frames[1][47] = 8'h20;
    endtask

    core_checker #(.CSR_PATH("sim/obj_integration/csr.csv")) checker_i (
        .clk(clk), .rst(rst), .halted(dut.cpu_pipeline_i.halted),
        .cycle_count(dut.cpu_pipeline_i.cycle_count), .instret_count(dut.cpu_pipeline_i.instret_count),
        .trace(dut.cpu_pipeline_i.trace), .events(dut.cpu_pipeline_i.events)
    );

    initial begin
        seed = 1;
        prog = "tests/asm/alu_fwd.hex";
        trace_path = "sim/obj_integration/dut_trace.csv";
        timeout_cycles = 100000;
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("PROG=%s", prog));
        void'($value$plusargs("TRACE=%s", trace_path));
        void'($value$plusargs("TIMEOUT=%d", timeout_cycles));

        expect_mmio = $value$plusargs("EXPECT_MMIO=%h", expected_mmio);
        if (expect_mmio && !$value$plusargs("EXPECT_PREFIX=%d", expected_prefix))
            $fatal(1, "missing expected MMIO retirement count");
        rst = 1;
        load_frames();
        dram.load_hex(prog);
        fd = $fopen(trace_path, "w");
        if (!fd) $fatal(1, "cannot open %s", trace_path);
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");

        repeat (8) @(posedge clk);
        @(negedge clk); rst = 0;
        commits = 0;
        begin
            bit done;
            done = 0;
            for (int c = 0; c < timeout_cycles && !done; c++) begin
                @(posedge clk);
                if (dut.cpu_pipeline_i.halted) begin
                    if (!expect_mmio || dut.cpu_pipeline_i.fault_code != NETTSEND_CORE_BUS_FAULT ||
                        dut.cpu_pipeline_i.fault_value != expected_mmio || commits != expected_prefix)
                        $fatal(1, "unexpected CPU fault code=%0d pc=%h value=%h commits=%0d",
                            dut.cpu_pipeline_i.fault_code, dut.cpu_pipeline_i.fault_pc, dut.cpu_pipeline_i.fault_value, commits);
                    done = 1;
                end else if (dut.cpu_pipeline_i.commit) begin
                    $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                        dut.cpu_pipeline_i.monitor_order,
                        dut.cpu_pipeline_i.monitor_pc_rdata,
                        dut.cpu_pipeline_i.monitor_inst,
                        dut.cpu_pipeline_i.monitor_regf_we ? dut.cpu_pipeline_i.monitor_rd_addr : 0,
                        dut.cpu_pipeline_i.monitor_regf_we ? dut.cpu_pipeline_i.monitor_rd_wdata : 0,
                        dut.cpu_pipeline_i.monitor_mem_addr,
                        dut.cpu_pipeline_i.monitor_mem_rmask,
                        dut.cpu_pipeline_i.monitor_mem_wmask,
                        dut.cpu_pipeline_i.monitor_mem_wdata,
                        dut.cpu_pipeline_i.monitor_mem_rdata,
                        dut.cpu_pipeline_i.trace.pkt_pop ? 1 : 0);
                    commits++;
                    if (dut.cpu_pipeline_i.monitor_inst == 32'h0000006f)
                        done = 1;
                end
            end
            $fclose(fd);
            if (!done || expect_mmio != dut.cpu_pipeline_i.halted)
                $fatal(1, "integration did not reach expected completion commits=%0d", commits);
            if (expect_mmio)
                $display("PASS cached wrapper MMIO fault @%h", expected_mmio);
            else
                $display("PASS integration commits=%0d", commits);
            $finish;
        end
    end
endmodule
