module tb_nettsend_cmac;
    logic ap_clk = 0, ap_rst_n = 0;
    always #5 ap_clk = ~ap_clk;

    logic [15:0] s_axi_control_awaddr, s_axi_control_araddr;
    logic [31:0] s_axi_control_wdata, s_axi_control_rdata;
    logic [1:0] s_axi_control_bresp, s_axi_control_rresp;
    logic s_axi_control_awvalid = 0, s_axi_control_wvalid = 0, s_axi_control_arvalid = 0;
    logic s_axi_control_awready, s_axi_control_wready, s_axi_control_arready;
    logic s_axi_control_bvalid, s_axi_control_rvalid;
    logic [511:0] s_axis_rx_tdata, m_axis_tx_tdata;
    logic [63:0] s_axis_rx_tkeep, m_axis_tx_tkeep;
    logic s_axis_rx_tvalid = 0, s_axis_rx_tready, s_axis_rx_tlast;
    logic m_axis_tx_tvalid, m_axis_tx_tready = 0, m_axis_tx_tlast;
    int output_file, tickets = 0;

    nettsend_cmac_kernel dut (
        .s_axi_control_awprot('0), .s_axi_control_arprot('0), .s_axi_control_wstrb('1),
        .s_axi_control_bready(1'b1), .s_axi_control_rready(1'b1), .*
    );

    task automatic write_reg(input logic [15:0] address, input logic [31:0] value,
                             input logic [1:0] expected_response = 2'b00);
        @(negedge ap_clk);
        s_axi_control_wdata = value;
        s_axi_control_wvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_wready);
        @(negedge ap_clk);
        s_axi_control_wvalid = 0;
        s_axi_control_awaddr = address;
        s_axi_control_awvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_awready);
        @(negedge ap_clk);
        s_axi_control_awvalid = 0;
        do @(posedge ap_clk); while (!s_axi_control_bvalid);
        if (s_axi_control_bresp != expected_response)
            $fatal(1, "CMAC write at %h got response %b, expected %b",
                   address, s_axi_control_bresp, expected_response);
    endtask

    task automatic read_reg(input logic [15:0] address, output logic [31:0] value);
        @(negedge ap_clk);
        s_axi_control_araddr = address;
        s_axi_control_arvalid = 1;
        do @(posedge ap_clk); while (!s_axi_control_arready);
        @(negedge ap_clk);
        s_axi_control_arvalid = 0;
        if (!s_axi_control_rvalid || s_axi_control_rresp)
            $fatal(1, "CMAC control read failed at %h", address);
        value = s_axi_control_rdata;
        @(negedge ap_clk);
    endtask

    task automatic rx_beat(input logic [511:0] data, input logic [63:0] keep, input bit last);
        @(negedge ap_clk);
        s_axis_rx_tvalid = 1;
        s_axis_rx_tdata = data;
        s_axis_rx_tkeep = keep;
        s_axis_rx_tlast = last;
        do @(posedge ap_clk); while (!s_axis_rx_tready);
        @(negedge ap_clk);
        s_axis_rx_tvalid = 0;
    endtask

    task automatic send_frame(input string path);
        byte unsigned bytes[1514];
        logic [511:0] data;
        logic [63:0] keep;
        int file, length;
        file = $fopen(path, "rb");
        if (file == 0) $fatal(1, "missing frame %s", path);
        length = $fread(bytes, file);
        $fclose(file);
        for (int offset = 0; offset < length; offset += 64) begin
            data = 0;
            keep = 0;
            for (int lane = 0; lane < 64 && offset + lane < length; lane++) begin
                data[8*lane +: 8] = bytes[offset + lane];
                keep[lane] = 1;
            end
            rx_beat(data, keep, offset + 64 >= length);
        end
    endtask

    always @(negedge ap_clk)
        m_axis_tx_tready <= ap_rst_n && m_axis_tx_tvalid && (dut.timestamp[2:0] inside {3'd1, 3'd2});

    int frame_bytes = 0;
    logic [63:0] ticket_ingress;
    always @(posedge ap_clk) if (dut.tx_launch)
        ticket_ingress <= dut.launch_command.ingress_timestamp;

    always @(posedge ap_clk) if (m_axis_tx_tvalid && m_axis_tx_tready) begin
        if (frame_bytes == 0)
            $fwrite(output_file, "%0d %0d ", dut.timestamp, ticket_ingress);
        if ((frame_bytes == 0 && (m_axis_tx_tlast || m_axis_tx_tkeep != '1)) ||
            (frame_bytes == 64 && (!m_axis_tx_tlast || m_axis_tx_tkeep != 64'h0000_0003_ffff_ffff)))
            $fatal(1, "invalid 512-bit TX packet boundary");
        for (int lane = 0; lane < 64; lane++) if (m_axis_tx_tkeep[lane]) begin
            $fwrite(output_file, "%02x", m_axis_tx_tdata[8*lane +: 8]);
            frame_bytes++;
        end
        if (m_axis_tx_tlast) begin
            if (frame_bytes != 98) $fatal(1, "incorrect ticket size");
            $fwrite(output_file, "\n");
            frame_bytes = 0;
            tickets++;
        end
    end

    // Stall each beat and only offer ready after seeing valid.
    assert property (@(posedge ap_clk) disable iff (!ap_rst_n)
        m_axis_tx_tvalid && !m_axis_tx_tready |=> m_axis_tx_tvalid &&
        $stable({m_axis_tx_tdata, m_axis_tx_tkeep, m_axis_tx_tlast}));

    initial begin
        logic [31:0] value, lo, hi;
        output_file = $fopen("tickets.txt", "w");
        if (!output_file) $fatal(1, "could not open ticket output");
        repeat (3) @(negedge ap_clk);
        ap_rst_n = 1;
        rx_beat('0, '1, 0); // Start a frame while disarmed.
        write_reg(16'h00, 1);
        do begin
            read_reg(16'h04, value);
            if (value[5:4] != 0) $fatal(1, "bring-up fault: %h", value);
        end while (value[1:0] != 2'b11);
        rx_beat('0, '1, 1); // The rest of the disarmed frame must also be discarded.
        // The first order beat and the pending reset write reach the control
        // logic on the same cycle. The reset must be rejected and RX preserved.
        fork
            begin
                write_reg(16'h00, 2, 2'b10);
            end
            begin
                wait (dut.write_pending);
                send_frame("orders.bin");
            end
        join
        wait (tickets == 2);
        send_frame("end.bin");
        do begin
            read_reg(16'h04, value);
            if (value[5:4] != 0) $fatal(1, "wire replay fault: %h", value);
        end while (!value[3]);
        read_reg(16'h24, value);
        if (value != 0) $fatal(1, "firmware returned %h", value);
        read_reg(16'h10, value);
        if (value != 2) $fatal(1, "wrong number of accepted ingress frames: %0d", value);
        read_reg(16'h14, value);
        if (value != 2) $fatal(1, "wrong number of sampled TX frames: %0d", value);
        read_reg(16'h28, lo);
        read_reg(16'h2c, hi);
        if ({hi, lo} != dut.first_ingress) $fatal(1, "first ingress timestamp register mismatch");
        read_reg(16'h30, lo);
        read_reg(16'h34, hi);
        if ({hi, lo} <= dut.first_ingress) $fatal(1, "invalid first-ticket timing");
        write_reg(16'h00, 2);
        read_reg(16'h04, value);
        if (value != 0) $fatal(1, "reset left status %h", value);
        $fclose(output_file);
        $display("PASS 512-bit CMAC stream replay, backpressure, and host control");
        $finish;
    end

    initial begin
        repeat (200000) @(posedge ap_clk);
        $fatal(1, "CMAC replay timed out");
    end
endmodule
