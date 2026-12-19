module tb_baseline;
    bit ap_clk = 0;
    always #5 ap_clk = ~ap_clk;
    bit ap_rst_n;

    logic [15:0] awaddr, araddr;
    logic [31:0] wdata, rdata;
    logic awvalid, awready, wvalid, wready, bvalid, bready;
    logic arvalid, arready, rvalid, rready;
    logic [1:0] bresp, rresp;

    baseline_core_kernel dut (
        .ap_clk, .ap_rst_n,
        .s_axi_control_awaddr(awaddr), .s_axi_control_awprot(3'd0),
        .s_axi_control_awvalid(awvalid), .s_axi_control_awready(awready),
        .s_axi_control_wdata(wdata), .s_axi_control_wstrb(4'hf),
        .s_axi_control_wvalid(wvalid), .s_axi_control_wready(wready),
        .s_axi_control_bvalid(bvalid), .s_axi_control_bready(bready), .s_axi_control_bresp(bresp),
        .s_axi_control_araddr(araddr), .s_axi_control_arprot(3'd0),
        .s_axi_control_arvalid(arvalid), .s_axi_control_arready(arready),
        .s_axi_control_rdata(rdata), .s_axi_control_rresp(rresp),
        .s_axi_control_rvalid(rvalid), .s_axi_control_rready(rready)
    );

    task automatic send_address(input logic [15:0] addr);
        @(negedge ap_clk);
        awaddr = addr;
        awvalid = 1;
        do @(posedge ap_clk); while (!awready);
        @(negedge ap_clk);
        awvalid = 0;
    endtask

    task automatic send_data(input logic [31:0] data);
        @(negedge ap_clk);
        wdata = data;
        wvalid = 1;
        do @(posedge ap_clk); while (!wready);
        @(negedge ap_clk);
        wvalid = 0;
    endtask

    task automatic start_core(input bit address_first);
        if (address_first) begin
            send_address(16'h00);
            send_data(32'h1);
        end else begin
            send_data(32'h1);
            send_address(16'h00);
        end
        do @(negedge ap_clk); while (!bvalid);
        repeat (2) @(negedge ap_clk);
        assert (bvalid && bresp == 0) else $fatal(1, "write response lost under backpressure");
        bready = 1;
        @(negedge ap_clk);
        bready = 0;
    endtask

    task automatic read_reg(input logic [15:0] addr, output logic [31:0] value);
        @(negedge ap_clk);
        araddr = addr;
        arvalid = 1;
        do @(posedge ap_clk); while (!arready);
        @(negedge ap_clk);
        arvalid = 0;
        assert (rvalid && rresp == 0) else $fatal(1, "read failed at %h", addr);
        value = rdata;
        repeat (2) @(negedge ap_clk);
        assert (rvalid && rdata == value && rresp == 0)
            else $fatal(1, "read response changed under backpressure");
        rready = 1;
        @(negedge ap_clk);
        rready = 0;
    endtask

    task automatic run_core(input bit address_first);
        logic [31:0] status, best_bid, cycles, retired, exit_status, elapsed;
        start_core(address_first);
        do begin
            read_reg(16'h04, status);
        end while (status[0]);
        assert (status == 32'h2) else $fatal(1, "core failed, kernel status=%h", status);
        read_reg(16'h08, best_bid);
        read_reg(16'h0c, cycles);
        read_reg(16'h10, retired);
        read_reg(16'h14, exit_status);
        read_reg(16'h18, elapsed);
        assert (best_bid == 10000 && exit_status == 0)
            else $fatal(1, "unexpected result best_bid=%0d exit=%0d", best_bid, exit_status);
        assert (cycles > 0 && retired > 0 && elapsed > cycles)
            else $fatal(1, "unexpected counters cycles=%0d retired=%0d elapsed=%0d", cycles, retired, elapsed);
        $display("PASS baseline best_bid=%0d exit=%0d handler_cycles=%0d retired=%0d elapsed=%0d",
                 best_bid, exit_status, cycles, retired, elapsed);
    endtask

    initial begin
        repeat (3) @(negedge ap_clk);
        ap_rst_n = 1;
        run_core(1);
        run_core(0);
        $finish;
    end

    initial begin
        #3000000;
        $fatal(1, "baseline simulation timed out");
    end
endmodule
