module tb_nettsend_u55c;
    logic ap_clk = 0, ap_rst_n = 0;
    always #5 ap_clk = ~ap_clk;

    logic [15:0] s_axi_control_awaddr, s_axi_control_araddr;
    logic [31:0] s_axi_control_wdata, s_axi_control_rdata;
    logic [3:0] s_axi_control_wstrb;
    logic [1:0] s_axi_control_bresp, s_axi_control_rresp;
    logic s_axi_control_awvalid = 0, s_axi_control_wvalid = 0, s_axi_control_arvalid = 0;
    logic s_axi_control_awready, s_axi_control_wready, s_axi_control_arready;
    logic s_axi_control_bvalid, s_axi_control_rvalid;
    logic s_axi_control_bready = 0, s_axi_control_rready = 0;
    nettsend_u55c_kernel dut(.s_axi_control_awprot('0), .s_axi_control_arprot('0), .*);

    task automatic address(input logic [15:0] addr);
        @(negedge ap_clk);
        s_axi_control_awaddr = addr;
        s_axi_control_awvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_awready);
        @(negedge ap_clk);
        s_axi_control_awvalid = 0;
    endtask

    task automatic data(input logic [31:0] value, input logic [3:0] strb);
        @(negedge ap_clk);
        s_axi_control_wdata = value;
        s_axi_control_wstrb = strb;
        s_axi_control_wvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_wready);
        @(negedge ap_clk);
        s_axi_control_wvalid = 0;
    endtask

    task automatic write_reg(input logic [15:0] addr, input logic [31:0] value,
                             input logic [3:0] strb = '1, input logic [1:0] resp = 0,
                             input bit data_first = 0);
        if (data_first) begin
            data(value, strb);
            address(addr);
        end else begin
            address(addr);
            data(value, strb);
        end
        do @(negedge ap_clk); while (!s_axi_control_bvalid);
        repeat (2) @(negedge ap_clk);
        if (!s_axi_control_bvalid || s_axi_control_bresp != resp)
            $fatal(1, "write response at %h was %h, expected %h", addr, s_axi_control_bresp, resp);
        s_axi_control_bready = 1;
        @(negedge ap_clk);
        s_axi_control_bready = 0;
    endtask

    task automatic read_reg(input logic [15:0] addr, output logic [31:0] value);
        @(negedge ap_clk);
        s_axi_control_araddr = addr;
        s_axi_control_arvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_arready);
        @(negedge ap_clk);
        s_axi_control_arvalid = 0;
        value = s_axi_control_rdata;
        repeat (2) @(negedge ap_clk);
        if (!s_axi_control_rvalid || s_axi_control_rresp != 0 || s_axi_control_rdata != value)
            $fatal(1, "invalid read response at %h", addr);
        s_axi_control_rready = 1;
        @(negedge ap_clk);
        s_axi_control_rready = 0;
    endtask

    task automatic wait_status(input logic [31:0] mask);
        logic [31:0] value, fault, pc;
        do begin
            read_reg(16'h04, value);
            if (value & 32'hc0) begin
                read_reg(16'h30, fault);
                read_reg(16'h34, pc);
                $fatal(1, "NettSend fault: status=%h, CPU code=%h, PC=%h", value, fault, pc);
            end
        end while ((value & mask) != mask);
    endtask

    task automatic send_frame(input string path);
        byte unsigned frame[1514];
        logic [31:0] word;
        logic [3:0] strb;
        int file, length;
        file = $fopen(path, "rb");
        if (file == 0) $fatal(1, "missing frame %s", path);
        length = $fread(frame, file);
        $fclose(file);
        if (length == 0) $fatal(1, "empty frame %s", path);
        for (int pos = 0; pos < length; pos += 4) begin
            word = 0;
            strb = 0;
            for (int lane = 0; lane < 4 && pos + lane < length; lane++) begin
                word[8*lane +: 8] = frame[pos + lane];
                strb[lane] = 1;
            end
            write_reg(16'h0800 + 16'(pos), word, strb);
        end
        write_reg(16'h08, length);
        write_reg(16'h00, 3);
    endtask

    task automatic capture_ticket(input int file);
        logic [31:0] length, word, ingress_lo, ingress_hi, launch_lo, launch_hi;
        wait_status(32'h10);
        read_reg(16'h0c, length);
        if (length != 98) $fatal(1, "wrong TX length %0d", length);
        read_reg(16'h20, ingress_lo);
        read_reg(16'h24, ingress_hi);
        read_reg(16'h28, launch_lo);
        read_reg(16'h2c, launch_hi);
        $fwrite(file, "%0d %0d ", {launch_hi, launch_lo}, {ingress_hi, ingress_lo});
        for (int pos = 0; pos < length; pos += 4) begin
            read_reg(16'h1000 + 16'(pos), word);
            for (int lane = 0; lane < 4 && pos + lane < length; lane++)
                $fwrite(file, "%02x", word[8*lane +: 8]);
        end
        $fwrite(file, "\n");
        write_reg(16'h00, 4, '1, 0, 1);
    endtask

    initial begin
        int tickets;
        logic [31:0] value;
        repeat (3) @(negedge ap_clk);
        ap_rst_n = 1;
        write_reg(16'h00, 3, '1, 2, 1); // Reject ingress while stopped.
        write_reg(16'h08, 1515, '1, 2);
        for (int replay = 0; replay < 2; replay++) begin
            write_reg(16'h00, 1, '1, 0, 1);
            wait_status(32'h03);
            write_reg(16'h18, 0, '1, 2); // The active feed sequence cannot be changed.
            send_frame("orders.bin");
            tickets = $fopen("tickets.txt", "w");
            if (tickets == 0) $fatal(1, "could not open capture");
            capture_ticket(tickets);
            capture_ticket(tickets);
            $fclose(tickets);
            send_frame("end.bin");
            wait_status(32'h20);
            read_reg(16'h14, value);
            if (value != 0) $fatal(1, "firmware exit %0d", value);
            write_reg(16'h00, 2);
            read_reg(16'h04, value);
            if (value != 0) $fatal(1, "reset left status %h", value);
        end
        $display("PASS U55C AXI-Lite packet replay and restart");
        $finish;
    end

    initial begin
        repeat (250000) @(posedge ap_clk);
        $fatal(1, "U55C replay timed out");
    end
endmodule
