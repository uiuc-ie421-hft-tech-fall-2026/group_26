// Full-system bench: cpu + caches + multi-frame feeder + mailbox snoop.
module tb_bench;
    import rv32i_types::*;

    localparam logic [31:0] MAILBOX_BASE = 32'haaaae000;
    localparam logic [31:0] MAGIC = 32'h4e534d42; // NSMB

    // Mailbox layout (must match sw/tick.c Mailbox). Header is 40 bytes;
    // per_msg[i] is cycles+instret at MBOX_PER_MSG + i*8.
    localparam int MBOX_PER_MSG = 40;

    logic clk, rst;
    logic [31:0] dram_addr, dram_raddr;
    logic        dram_read, dram_write, dram_ready, dram_rvalid;
    logic [63:0] dram_wdata, dram_rdata;

    logic        pkt_valid, pkt_pop;
    logic [15:0] pkt_len, pkt_addr;
    logic [31:0] pkt_rdata;

    logic        halted;
    logic [2:0]  fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count_dut, instret_count_dut;
    core_trace_t  trace;
    core_events_t events;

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
    int use_pkt; // 1 = stream frames via AXIS (layer 3)

    logic [7:0] mbox [0:8191];
    bit         mbox_magic_seen;
    int         commits;
    int         pops_seen;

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
        .halted(halted), .fault_code(fault_code),
        .fault_pc(fault_pc), .fault_inst(fault_inst), .fault_value(fault_value),
        .cycle_count(cycle_count_dut), .instret_count(instret_count_dut),
        .trace(trace), .events(events)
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

    core_checker #(.CSR_PATH("sim/obj_bench/csr.csv")) checker_i (
        .clk(clk), .rst(rst), .halted(halted),
        .cycle_count(cycle_count_dut), .instret_count(instret_count_dut),
        .trace(trace), .events(events)
    );

    // Snoop committed stores into mailbox via retirement trace.
    always_ff @(posedge clk) begin
        if (rst) begin
            mbox_magic_seen <= 0;
            pops_seen <= 0;
        end else begin
            if (trace.valid && |trace.mem_wmask &&
                (trace.mem_addr >= MAILBOX_BASE) &&
                (trace.mem_addr < MAILBOX_BASE + 32'h2000)) begin
                for (int b = 0; b < 4; b++) begin
                    if (trace.mem_wmask[b]) begin
                        int off;
                        off = trace.mem_addr - MAILBOX_BASE + b;
                        if (off >= 0 && off < 8192)
                            mbox[off] <= trace.mem_write_data[8*b +: 8];
                    end
                end
                if (trace.mem_addr == MAILBOX_BASE &&
                    trace.mem_wmask == 4'hf &&
                    trace.mem_write_data == MAGIC)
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
            beat_cycle[frame_idx_in] = cycle_count;
            for (int i = 0; i < flen; i++) begin
                rc = $fread(b, fd);
                if (rc == 0) $fatal(1, "short frame");
                @(negedge clk);
                while (!axis_tready) @(negedge clk);
                axis_tvalid = 1;
                axis_tdata  = b;
                axis_tlast  = (i == flen - 1);
                @(posedge clk);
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

        rst = 1;
        axis_tdata = 0; axis_tvalid = 0; axis_tlast = 0; dbg_addr = 0;
        for (int i = 0; i < 8192; i++) mbox[i] = 0;
        frame_idx_pop = 0;

        dram.load_hex(prog);
        fd_trace = $fopen(trace_path, "w");
        if (!fd_trace) $fatal(1, "cannot open %s", trace_path);
        $fwrite(fd_trace, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");

        repeat (8) @(posedge clk);
        rst = 0;

        if (use_pkt)
            fork
                drive_frames(frames_path);
            join_none

        commits = 0;
        done = 0;
        for (int c = 0; c < timeout_cycles && !done; c++) begin
            @(posedge clk);
            if (halted)
                $fatal(1, "bench unexpected fault code=%0d pc=%h inst=%h value=%h",
                    fault_code, fault_pc, fault_inst, fault_value);
            if (trace.valid) begin
                $fwrite(fd_trace, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                    trace.order,
                    trace.pc,
                    trace.inst,
                    trace.reg_write ? trace.rd : 0,
                    trace.reg_write ? trace.rd_data : 0,
                    trace.mem_addr,
                    trace.mem_rmask,
                    trace.mem_wmask,
                    trace.mem_write_data,
                    trace.mem_read_data,
                    trace.pkt_pop ? 1 : 0);
                commits++;
                if (trace.inst == 32'h0000006f) begin
                    repeat (20) @(posedge clk);
                    done = 1;
                end
            end
        end
        $fclose(fd_trace);

        if (!done)
            $fatal(1, "bench timeout commits=%0d", commits);

        fc = int'(mbox_u32(4));
        if (mbox_u32(0) != MAGIC)
            $fatal(1, "mailbox magic missing: %08x", mbox_u32(0));
        if (fc == 0 || fc > 64)
            $fatal(1, "bad frame_count %0d", fc);

        fd_stats = $fopen(stats_path, "w");
        if (!fd_stats) $fatal(1, "cannot open %s", stats_path);
        $fwrite(fd_stats, "msg,cycles,instret,beat_to_pop\n");
        for (int i = 0; i < fc; i++) begin
            longint b2p;
            b2p = 0;
            if (use_pkt && i < frame_idx_pop)
                b2p = pop_cycle[i] - beat_cycle[i];
            $fwrite(fd_stats, "%0d,%0d,%0d,%0d\n",
                i, mbox_u32(MBOX_PER_MSG + i*8), mbox_u32(MBOX_PER_MSG + i*8 + 4), b2p);
        end
        $fwrite(fd_stats, "# best_bid %0d best_ask %0d total_cycles %0d total_instret %0d\n",
            mbox_u32(8), mbox_u32(12), mbox_u32(16), mbox_u32(20));
        $fclose(fd_stats);

        $display("PASS bench commits=%0d frames=%0d best_bid=%0d best_ask=%0d",
            commits, fc, mbox_u32(8), mbox_u32(12));
        $finish;
    end
endmodule
