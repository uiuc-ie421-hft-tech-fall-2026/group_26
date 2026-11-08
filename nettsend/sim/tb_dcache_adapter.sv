// Focused D-cache adapter test with shadow memory checks.
module tb_dcache_adapter;
    import params::*;
    import cache_types::*;

    logic clk, rst;
    logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    logic [3:0]  dmem_rmask, dmem_wmask;
    logic        dmem_resp;

    logic [31:0] ufp_addr, ufp_wdata, ufp_raddr;
    logic [3:0]  ufp_wmask;
    logic        ufp_read, ufp_pload, ufp_resp, ufp_acc;
    logic [255:0] ufp_rdata;

    logic [31:0] dram_addr, dram_raddr;
    logic dram_read, dram_write, dram_ready, dram_rvalid;
    logic [63:0] dram_wdata, dram_rdata;
    int seed;

    logic [31:0] dcache_addr, icache_addr;
    logic dcache_read, dcache_write, dcache_acc, icache_read, icache_prio, icache_acc;
    logic [255:0] dcache_wdata;
    logic [31:0] adapter_addr, adapter_raddr;
    logic adapter_read, adapter_write, adapter_acc, adapter_resp;
    logic [255:0] adapter_wdata, adapter_rdata;
    logic cachebus_resp;
    logic [255:0] cachebus_rdata;
    logic [31:0] cachebus_raddr;
    logic dram_dcache_match;

    // Shadow mem
    logic [7:0] shadow [0:65535];

    initial begin clk = 0; forever #5 clk = ~clk; end

    dcache_adapter dut (
        .clk(clk), .rst(rst),
        .dmem_addr(dmem_addr), .dmem_rmask(dmem_rmask), .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata), .dmem_resp(dmem_resp),
        .ufp_addr(ufp_addr), .ufp_read(ufp_read), .ufp_wmask(ufp_wmask),
        .ufp_pload(ufp_pload), .ufp_wdata(ufp_wdata), .ufp_rdata(ufp_rdata),
        .ufp_resp(ufp_resp), .ufp_acc(ufp_acc), .ufp_raddr(ufp_raddr)
    );

    cache_nb_npp_4a dcache (
        .clk(clk), .rst(rst),
        .ufp_addr(ufp_addr), .ufp_read(ufp_read), .ufp_wmask(ufp_wmask),
        .ufp_pload(ufp_pload), .ufp_rdata(ufp_rdata), .ufp_wdata(ufp_wdata),
        .ufp_resp(ufp_resp), .ufp_acc(ufp_acc), .ufp_raddr(ufp_raddr),
        .dfp_addr(dcache_addr), .dfp_read(dcache_read), .dfp_write(dcache_write),
        .dfp_rdata(cachebus_rdata), .dfp_wdata(dcache_wdata), .dfp_resp(cachebus_resp),
        .dcache_raddr(cachebus_raddr), .dfp_acc(dcache_acc),
        .dfp_dcache_match(dram_dcache_match)
    );

    assign icache_addr = '0;
    assign icache_read = 0;
    assign icache_prio = 0;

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

    task automatic do_store(input logic [31:0] a, input logic [3:0] m, input logic [31:0] d);
        int w;
        dmem_rmask = 0; dmem_wmask = 0;
        @(posedge clk); // ensure bus idle so adapter re-arms
        dmem_addr = a; dmem_wmask = m; dmem_wdata = d; dmem_rmask = 0;
        w = 0;
        @(posedge clk);
        while (!dmem_resp) begin
            @(posedge clk);
            w++;
            if (w > 5000) $fatal(1, "store timeout @%h", a);
        end
        for (int i = 0; i < 4; i++)
            if (m[i]) shadow[a[15:0]+i] = d[8*i +: 8];
        dmem_wmask = 0;
        @(posedge clk);
    endtask

    task automatic do_load(input logic [31:0] a, input logic [3:0] m, output logic [31:0] d);
        int w;
        logic [31:0] exp;
        dmem_rmask = 0; dmem_wmask = 0;
        @(posedge clk); // ensure bus idle so adapter re-arms
        dmem_addr = a; dmem_rmask = m; dmem_wmask = 0; dmem_wdata = 0;
        w = 0;
        @(posedge clk);
        while (!dmem_resp) begin
            @(posedge clk);
            w++;
            if (w > 5000) $fatal(1, "load timeout @%h", a);
        end
        d = dmem_rdata;
        exp = 0;
        for (int i = 0; i < 4; i++)
            if (m[i]) exp[8*i +: 8] = shadow[a[15:0]+i];
        for (int i = 0; i < 4; i++)
            if (m[i] && d[8*i +: 8] !== exp[8*i +: 8])
                $fatal(1, "load mismatch @%h byte %0d got %02x exp %02x", a, i, d[8*i +: 8], exp[8*i +: 8]);
        dmem_rmask = 0;
        @(posedge clk);
    endtask

    initial begin
        logic [31:0] rdata;
        seed = 3;
        void'($value$plusargs("SEED=%d", seed));
        rst = 1;
        dmem_addr = 0; dmem_rmask = 0; dmem_wmask = 0; dmem_wdata = 0;
        for (int i = 0; i < 65536; i++) shadow[i] = 0;
        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        do_store(32'h00001000, 4'hf, 32'hAABBCCDD);
        do_load (32'h00001000, 4'hf, rdata);
        if (rdata !== 32'hAABBCCDD) $fatal(1, "word RAW failed %h", rdata);

        do_store(32'h00001004, 4'h1, 32'h00000055);
        do_load (32'h00001004, 4'h1, rdata);
        if (rdata[7:0] !== 8'h55) $fatal(1, "byte store/load failed");

        do_store(32'h00002000, 4'hf, 32'h11223344);
        do_store(32'h00003000, 4'hf, 32'h55667788); // force another line
        do_load (32'h00002000, 4'hf, rdata);
        if (rdata !== 32'h11223344) $fatal(1, "miss/reload failed %h", rdata);

        $display("PASS dcache_adapter");
        $finish;
    end
endmodule
