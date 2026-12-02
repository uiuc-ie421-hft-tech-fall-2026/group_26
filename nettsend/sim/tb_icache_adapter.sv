// Focused I-cache adapter test: sequential fetch + miss fill.
module tb_icache_adapter;
    import params::*;
    import cache_types::*;

    logic clk, rst;
    logic [31:0] imem_addr, imem_rdata;
    logic [3:0]  imem_rmask;
    logic        imem_resp;

    logic [31:0] dram_addr, dram_raddr;
    logic        dram_read, dram_write, dram_ready, dram_rvalid;
    logic [63:0] dram_wdata, dram_rdata;
    int seed;

    // Adapter <-> cache
    logic [31:0] ufp_addr, ufp_rdata;
    logic ufp_read, ufp_resp, ufp_busy, ufp_interrupt;

    // Cache DFP / arbiter / adapter
    logic [31:0] icache_addr, dcache_addr;
    logic icache_read, icache_prio, icache_acc;
    logic dcache_read, dcache_write, dcache_acc;
    logic [255:0] dcache_wdata;
    logic [31:0] adapter_addr, adapter_raddr;
    logic adapter_read, adapter_write, adapter_acc, adapter_resp;
    logic [255:0] adapter_wdata, adapter_rdata;
    logic cachebus_resp;
    logic [255:0] cachebus_rdata;
    logic [31:0] cachebus_raddr;
    logic dram_dcache_match;

    initial begin clk = 0; forever #5 clk = ~clk; end

    icache_adapter dut (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata), .imem_resp(imem_resp),
        .ufp_addr(ufp_addr), .ufp_read(ufp_read),
        .ufp_rdata(ufp_rdata), .ufp_resp(ufp_resp),
        .ufp_busy(ufp_busy), .ufp_interrupt(ufp_interrupt)
    );

    cache_ro_dm_prf_nb #(.LINE_SIZE(256), .UFP_LINE_SIZE(32), .SET_NUM_LOG2(ICACHE_SET_NUM_LOG2))
    icache (
        .clk(clk), .rst(rst),
        .ufp_addr(ufp_addr), .ufp_read(ufp_read), .ufp_rdata(ufp_rdata),
        .ufp_resp(ufp_resp), .ufp_busy(ufp_busy), .ufp_interrupt(ufp_interrupt),
        .dfp_addr(icache_addr), .dfp_read(icache_read), .dfp_acc(icache_acc),
        .dfp_prio(icache_prio), .dfp_rdata(cachebus_rdata), .dfp_resp(cachebus_resp),
        .dfp_raddr(cachebus_raddr), .dfp_dcache_match(dram_dcache_match)
    );

    assign dcache_addr = '0;
    assign dcache_read = 0;
    assign dcache_write = 0;
    assign dcache_wdata = '0;
    assign dram_dcache_match = 0;

    cache_arbiter arb (
        .clk(clk), .rst(rst),
        .dfp_addr(adapter_addr), .dfp_read(adapter_read), .dfp_write(adapter_write),
        .dfp_wdata(adapter_wdata), .dfp_acc(adapter_acc), .dfp_resp(adapter_resp),
        .dfp_raddr(adapter_raddr), .dfp_rdata(adapter_rdata),
        .icache_addr(icache_addr), .icache_read(icache_read), .icache_prio(icache_prio),
        .icache_acc(icache_acc),
        .dcache_addr(dcache_addr), .dcache_read(dcache_read), .dcache_write(dcache_write),
        .dcache_wdata(dcache_wdata), .dcache_acc(dcache_acc),
        .ufp_resp(cachebus_resp), .ufp_rdata(cachebus_rdata), .ufp_raddr(cachebus_raddr)
    );

    cache_adapter_nb #(.UFP_DATA_WIDTH(256), .DRAM_DATA_WIDTH(64)) bad (
        .clk(clk), .rst(rst),
        .ufp_addr(adapter_addr), .ufp_read(adapter_read), .ufp_write(adapter_write),
        .ufp_wdata(adapter_wdata), .ufp_acc(adapter_acc), .ufp_resp(adapter_resp),
        .ufp_raddr(adapter_raddr), .ufp_rdata(adapter_rdata),
        .dram_addr(dram_addr), .dram_read(dram_read), .dram_write(dram_write),
        .dram_wdata(dram_wdata), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid)
    );

    dram_model dram (
        .clk(clk), .rst(rst),
        .dram_addr(dram_addr), .dram_read(dram_read), .dram_write(dram_write),
        .dram_wdata(dram_wdata), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid),
        .seed(seed)
    );

    initial begin
        string prog;
        int got;
        seed = 7;
        prog = "tests/asm/alu_fwd.hex";
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("PROG=%s", prog));
        rst = 1;
        imem_rmask = 0; imem_addr = 32'haaaaa000;
        dram.load_hex(prog);
        // Also build expected words from hex via $readmemh-like parse in dram already
        repeat (4) @(posedge clk);
        rst = 0;

        // Fetch 8 consecutive instructions
        got = 0;
        imem_addr = 32'haaaaa000;
        imem_rmask = 4'hf;
        for (int n = 0; n < 8; n++) begin
            int waited;
            logic [255:0] expected_line;
            logic [31:0] expected_word;
            waited = 0;
            while (!imem_resp) begin
                @(posedge clk);
                waited++;
                if (waited > 5000) $fatal(1, "icache timeout at word %0d", n);
            end
            expected_line = dram.load_line(imem_addr);
            expected_word = expected_line[32*imem_addr[4:2] +: 32];
            if (imem_rdata !== expected_word)
                $fatal(1, "icache data mismatch @%h got %h expected %h", imem_addr, imem_rdata, expected_word);
            $display("FETCH %08x -> %08x", imem_addr, imem_rdata);
            got++;
            // next address in resp cycle (contract)
            imem_addr = imem_addr + 4;
            @(posedge clk);
        end
        imem_rmask = 0;
        $display("PASS icache_adapter fetched %0d words", got);
        $finish;
    end
endmodule
