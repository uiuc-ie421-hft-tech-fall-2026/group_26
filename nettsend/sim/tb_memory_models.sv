// Black-box check: reset replays seed-dependent latency without changing data.
module tb_memory_models;
    logic clk = 0;
    logic rst = 1;
    int seed = 17;
    logic [31:0] mem_addr = 0;
    logic [3:0] mem_rmask = 0;
    logic [31:0] mem_rdata;
    logic mem_resp;
    logic [31:0] dram_addr = 0;
    logic dram_read = 0;
    logic dram_ready, dram_rvalid;
    logic [31:0] dram_raddr;
    logic [63:0] dram_rdata;
    int mem_latency [0:2][0:3];
    int dram_latency [0:2][0:3];
    localparam logic [255:0] LINE = 256'hffeeddccbbaa9988_7766554433221100_89abcdef01234567_0123456789abcdef;

    always #5 clk = ~clk;
    mem_delay memory_i (
        .clk(clk), .rst(rst), .addr(mem_addr), .rmask(mem_rmask),
        .wmask(4'd0), .wdata(32'd0), .rdata(mem_rdata), .resp(mem_resp), .seed(seed)
    );
    dram_model dram_i (
        .clk(clk), .rst(rst), .dram_addr(dram_addr), .dram_read(dram_read),
        .dram_write(1'b0), .dram_wdata(64'd0), .dram_ready(dram_ready),
        .dram_raddr(dram_raddr), .dram_rdata(dram_rdata), .dram_rvalid(dram_rvalid), .seed(seed)
    );

    initial begin
        bit changed;
        int elapsed, beats;
        @(negedge clk);
        for (int n = 0; n < 4; n++) begin
            memory_i.store_word(32'h1000 + 32*n, 4'hf, 32'h89abcdef);
            dram_i.store_line(32'h1000 + 32*n, LINE);
        end
        for (int trial = 0; trial < 3; trial++) begin
            @(negedge clk);
            rst = 1;
            seed = (trial == 2) ? 18 : 17;
            repeat (3) @(posedge clk);
            @(negedge clk);
            rst = 0;
            for (int n = 0; n < 4; n++) begin
                mem_addr = 32'h1000 + 32*n;
                mem_rmask = 4'hf;
                elapsed = 0;
                do begin
                    @(posedge clk); #1; elapsed++;
                end while (!mem_resp);
                assert (mem_rdata == 32'h89abcdef) else $fatal(1, "memory data changed");
                mem_latency[trial][n] = elapsed;
                @(negedge clk); mem_rmask = 0;
                // Let the response pulse clear before issuing the next request.
                @(negedge clk);
                dram_addr = 32'h1000 + 32*n;
                dram_read = 1;
                assert (dram_ready) else $fatal(1, "DRAM not ready between bursts");
                @(posedge clk);
                @(negedge clk); dram_read = 0;
                elapsed = 0;
                beats = 0;
                while (beats < 4) begin
                    @(posedge clk); #1; elapsed++;
                    if (dram_rvalid) begin
                        assert (dram_raddr == dram_addr && dram_rdata == LINE[64*beats +: 64])
                            else $fatal(1, "DRAM burst data/address changed");
                        beats++;
                    end
                end
                dram_latency[trial][n] = elapsed;
                @(negedge clk);
            end
        end
        changed = 0;
        for (int n = 0; n < 4; n++) begin
            assert (mem_latency[0][n] == mem_latency[1][n]) else $fatal(1, "memory seed not replayed after reset");
            assert (dram_latency[0][n] == dram_latency[1][n]) else $fatal(1, "DRAM seed not replayed after reset");
            if (mem_latency[0][n] != mem_latency[2][n] || dram_latency[0][n] != dram_latency[2][n])
                changed = 1;
        end
        assert (changed) else $fatal(1, "different seeds did not change observed latency");
        $display("PASS memory models: data integrity, seed-dependent latency, reset replay");
        $finish;
    end

    initial begin
        repeat (10000) @(posedge clk);
        $fatal(1, "memory-model test timeout");
    end
endmodule
