// Full-system bench: cpu + caches + multi-frame feeder + mailbox snoop.
module tb_bench;
    logic [31:0] mailbox_base, exit_pc;
    localparam logic [31:0] MAGIC = 32'h4e534d42; // NSMB

    logic clk, rst;
    logic [31:0] dram_addr, dram_raddr;
    logic        dram_read, dram_write, dram_ready, dram_rvalid;
    logic [63:0] dram_wdata, dram_rdata;

    logic        pkt_valid, pkt_pop;
    logic [15:0] pkt_len, pkt_addr;
    logic [31:0] pkt_rdata;

    logic [7:0]  axis_tdata;
    logic        axis_tvalid, axis_tlast, axis_tready;
    logic [15:0] dbg_addr;
    logic [7:0]  dbg_byte;

    int seed;
    string prog;
    string frames_path;
    string stats_path;
    string trace_path;
    int timeout_cycles;
    int availability_fd;
    int use_pkt; // 1 = stream frames via AXIS (layer 3)

    // Mailbox mirror (byte-accurate via store snoops)
    logic [7:0] mbox [0:8191];
    bit         mbox_magic_seen;
    int         commits;
    int         pops_seen;

    // Beat-to-pop timing (layer 3)
    longint     beat_cycle [0:63];
    longint     pop_cycle  [0:63];
    int         frame_idx_in;
    int         frame_idx_pop;
    longint     cycle_count;

    initial begin clk = 0; forever #5 clk = ~clk; end

    always_ff @(posedge clk) begin
        if (rst) cycle_count <= 0;
        else cycle_count <= cycle_count + 1;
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

    core_checker checker_i (
        .clk(clk), .rst(rst), .halted(dut.halted), .cycle_count(dut.cycle_count),
        .instret_count(dut.instret_count), .trace(dut.trace), .events(dut.events)
    );

    dram_model dram (
        .clk(clk), .rst(rst),
        .dram_addr(dram_addr), .dram_read(dram_read), .dram_write(dram_write),
        .dram_wdata(dram_wdata), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid),
        .seed(seed)
    );

    pkt_axis_feeder #(.MAX_LEN(256), .DEPTH(8)) feeder (
        .clk(clk), .rst(rst),
        .s_axis_tdata(axis_tdata), .s_axis_tvalid(axis_tvalid),
        .s_axis_tlast(axis_tlast), .s_axis_tready(axis_tready),
        .pkt_addr(pkt_addr), .pkt_rdata(pkt_rdata),
        .pkt_valid(pkt_valid), .pkt_len(pkt_len), .pkt_pop(pkt_pop),
        .dbg_addr(dbg_addr), .dbg_byte(dbg_byte)
    );

    // The streamed reference sees physical feeder availability at the
    // actual sample edge. Its decoded bytes and counter checks stay exact.
    always @(posedge clk)
        if (!rst && use_pkt && dut.cpu_pipeline_i.ex_fire &&
            dut.cpu_pipeline_i.id_ex_reg.inst[6:0] == 7'h0b &&
            dut.cpu_pipeline_i.id_ex_reg.funct3 == 3)
            $fwrite(availability_fd, "%0d,%0d\n", dut.cpu_pipeline_i.id_ex_reg.order, pkt_valid);

    // Snoop committed stores into mailbox
    always_ff @(posedge clk) begin
        if (rst) begin
            mbox_magic_seen <= 0;
            pops_seen <= 0;
            frame_idx_pop <= 0;
        end else begin
            if (dut.cpu_pipeline_i.commit &&
                |dut.cpu_pipeline_i.monitor_mem_wmask &&
                (dut.cpu_pipeline_i.monitor_mem_addr >= mailbox_base) &&
                (dut.cpu_pipeline_i.monitor_mem_addr < mailbox_base + 32'h2000)) begin
                for (int b = 0; b < 4; b++) begin
                    if (dut.cpu_pipeline_i.monitor_mem_wmask[b]) begin
                        int off;
                        off = dut.cpu_pipeline_i.monitor_mem_addr - mailbox_base + b;
                        if (off >= 0 && off < 8192)
                            mbox[off] <= dut.cpu_pipeline_i.monitor_mem_wdata[8*b +: 8];
                    end
                end
                if (dut.cpu_pipeline_i.monitor_mem_addr == mailbox_base &&
                    dut.cpu_pipeline_i.monitor_mem_wmask == 4'hf &&
                    dut.cpu_pipeline_i.monitor_mem_wdata == MAGIC)
                    mbox_magic_seen <= 1;
            end
            if (pkt_pop && pkt_valid) begin
                pop_cycle[frame_idx_pop] <= cycle_count;
                frame_idx_pop <= frame_idx_pop + 1;
                pops_seen <= pops_seen + 1;
            end
        end
    end

    function automatic logic [31:0] mbox_u32(input int off);
        return {mbox[off+3], mbox[off+2], mbox[off+1], mbox[off]};
    endfunction

    // Stream frames.bin onto AXIS
    task automatic drive_frames(input string path);
        int fd, rc;
        logic [7:0] lo, hi, b;
        int flen;
        int gap;
        fd = $fopen(path, "rb");
        if (!fd) $fatal(1, "cannot open %s", path);
        frame_idx_in = 0;
        while (!$feof(fd)) begin
            rc = $fread(lo, fd);
            if (rc == 0) break;
            rc = $fread(hi, fd);
            if (rc == 0) break;
            flen = {hi, lo};
            if (flen == 0 || flen > 256) $fatal(1, "bad frame len %0d", flen);
            if (frame_idx_in == 64) $fatal(1, "too many benchmark frames");
            for (int i = 0; i < flen; i++) begin
                rc = $fread(b, fd);
                if (rc == 0) $fatal(1, "short frame");
                @(negedge clk);
                axis_tvalid = 0;
                while (!axis_tready) @(negedge clk);
                axis_tvalid = 1;
                axis_tdata  = b;
                axis_tlast  = (i == flen - 1);
                @(posedge clk);
                if (i == 0) beat_cycle[frame_idx_in] = cycle_count;
            end
            @(negedge clk);
            axis_tvalid = 0;
            axis_tlast  = 0;
            frame_idx_in++;
            gap = 2 + (seed % 5);
            repeat (gap) @(posedge clk);
        end
        $fclose(fd);
    endtask

    initial begin
        string availability_path;
        int fd_stats, fd_trace;
        int fc;
        bit done;

        seed = 1;
        prog = "sw/tick.hex";
        frames_path = "tests/fixtures/frames.bin";
        stats_path = "sim/obj_bench/stats.csv";
        trace_path = "sim/obj_bench/dut.csv";
        timeout_cycles = 500000;
        use_pkt = 0;
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("PROG=%s", prog));
        void'($value$plusargs("FRAMES=%s", frames_path));
        void'($value$plusargs("STATS=%s", stats_path));
        void'($value$plusargs("TRACE=%s", trace_path));
        void'($value$plusargs("TIMEOUT=%d", timeout_cycles));
        void'($value$plusargs("USE_PKT=%d", use_pkt));

        if (!$value$plusargs("MAILBOX=%h", mailbox_base) || !$value$plusargs("EXIT_PC=%h", exit_pc))
            $fatal(1, "missing benchmark ELF symbols");
        rst = 1;
        axis_tdata = 0; axis_tvalid = 0; axis_tlast = 0; dbg_addr = 0;
        for (int i = 0; i < 8192; i++) mbox[i] = 0;

        if (!$value$plusargs("AVAILABILITY=%s", availability_path))
            $fatal(1, "missing feeder availability log");
        availability_fd = $fopen(availability_path, "w");
        if (!availability_fd) $fatal(1, "cannot open feeder availability log");
        $fwrite(availability_fd, "order,valid\n");
        dram.load_hex(prog);
        fd_trace = $fopen(trace_path, "w");
        if (!fd_trace) $fatal(1, "cannot open %s", trace_path);
        $fwrite(fd_trace, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");

        repeat (8) @(negedge clk);
        rst = 0;

        if (use_pkt)
            fork
                drive_frames(frames_path);
            join_none

        commits = 0;
        done = 0;
        for (int c = 0; c < timeout_cycles && !done; c++) begin
            @(posedge clk);
            if (dut.halted)
                $fatal(1, "benchmark CPU fault %0d pc=%h", dut.fault_code, dut.fault_pc);
            if (dut.cpu_pipeline_i.commit) begin
                $fwrite(fd_trace, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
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
                    dut.trace.pkt_pop ? 1 : 0);
                commits++;
                if (dut.trace.pc == exit_pc && dut.trace.inst == 32'h0000006f) begin
                    // Wait a few cycles for final mailbox stores
                    repeat (20) @(posedge clk);
                    done = 1;
                end
            end
        end
        $fclose(fd_trace);
        $fclose(availability_fd);

        if (!done)
            $fatal(1, "bench timeout commits=%0d", commits);

        fc = mbox_u32(4);
        if (mbox_u32(0) != MAGIC)
            $fatal(1, "mailbox magic missing: %08x", mbox_u32(0));
        if (fc == 0 || fc > 64)
            $fatal(1, "bad frame_count %0d", fc);

        if (use_pkt && (pops_seen != fc || frame_idx_in != fc))
            $fatal(1, "benchmark frame count disagrees with stream releases");

        fd_stats = $fopen(stats_path, "w");
        if (!fd_stats) $fatal(1, "cannot open %s", stats_path);
        $fwrite(fd_stats, "msg,cycles,instret,beat_to_pop\n");
        for (int i = 0; i < fc; i++) begin
            longint b2p;
            b2p = 0;
            if (use_pkt && i < frame_idx_pop)
                b2p = pop_cycle[i] - beat_cycle[i];
            $fwrite(fd_stats, "%0d,%0d,%0d,%0d\n",
                i, mbox_u32(24 + i*8), mbox_u32(24 + i*8 + 4), b2p);
        end
        $fwrite(fd_stats, "# best_bid %0d best_ask %0d total_cycles %0d total_instret %0d\n",
            mbox_u32(8), mbox_u32(12), mbox_u32(16), mbox_u32(20));
        $fclose(fd_stats);

        $display("PASS bench commits=%0d frames=%0d best_bid=%0d best_ask=%0d",
            commits, fc, mbox_u32(8), mbox_u32(12));
        $finish;
    end
endmodule
