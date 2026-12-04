// Legacy smoke test: drive cpu_pipeline + pkt feeder (no caches).
module tb_top;
    localparam int FRAME_LEN = 52;
    localparam int FEEDER_CAPACITY = 256;
    localparam logic [31:0] EXPECT_PRICE = 32'h00002710;
    localparam logic [31:0] RESET_PC = 32'haaaaa000;

    logic clk, rst_feeder, rst_cpu;
    logic [7:0] axis_tdata;
    logic axis_tvalid, axis_tlast, axis_tready;
    logic pkt_valid;
    logic [15:0] pkt_len, pkt_addr;
    logic [15:0] probe_addr;
    logic pkt_pop;
    logic [31:0] pkt_rdata;
    logic [15:0] dbg_addr;
    logic [7:0]  dbg_byte;

    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0]  imem_rmask, dmem_rmask, dmem_wmask;
    logic        imem_resp, dmem_resp;

    logic [31:0] imem_addr_q;
    logic [3:0]  imem_rmask_q;
    logic [31:0] dmem_addr_q;
    logic [3:0]  dmem_rmask_q, dmem_wmask_q;
    logic [31:0] dmem_wdata_q;
    logic        saw_store;
    logic [31:0] store_data;
    logic [7:0]  expected [0:FRAME_LEN-1];

    initial clk = 0;
    always #5 clk = ~clk;
    initial $readmemh("tests/fixtures/add_order.hex", expected);

    function automatic logic [31:0] instr_at(input logic [31:0] addr);
        case (addr)
            RESET_PC + 32'h00: instr_at = 32'h0000360b; // PKT.VALID x12
            RESET_PC + 32'h04: instr_at = 32'hfe060ee3; // beq x12,x0,-4
            RESET_PC + 32'h08: instr_at = 32'h02c00593; // addi x11,x0,44
            RESET_PC + 32'h0c: instr_at = 32'h0005a50b; // PKT.LW x10,0(x11)
            RESET_PC + 32'h10: instr_at = 32'h00a02023; // sw x10,0(x0)
            RESET_PC + 32'h14: instr_at = 32'h0000006f; // jal x0,0
            default:           instr_at = 32'h00000013;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst_cpu) begin
            imem_addr_q <= '0; imem_rmask_q <= '0;
            dmem_addr_q <= '0; dmem_rmask_q <= '0; dmem_wmask_q <= '0; dmem_wdata_q <= '0;
            saw_store <= 0; store_data <= '0;
        end else begin
            imem_addr_q <= imem_addr; imem_rmask_q <= imem_rmask;
            dmem_addr_q <= dmem_addr; dmem_rmask_q <= dmem_rmask;
            dmem_wmask_q <= dmem_wmask; dmem_wdata_q <= dmem_wdata;
            if (|dmem_wmask_q) begin
                saw_store <= 1'b1;
                store_data <= dmem_wdata_q;
            end
        end
    end

    // One-cycle memory responses (compatible with new pipeline contract)
    assign imem_resp  = |imem_rmask_q;
    assign imem_rdata = instr_at(imem_addr_q);
    assign dmem_resp  = (|dmem_rmask_q) || (|dmem_wmask_q);
    assign dmem_rdata = 32'h0;

    pkt_axis_feeder #(.MAX_LEN(FEEDER_CAPACITY)) feeder (
        .clk(clk), .rst(rst_feeder),
        .s_axis_tdata(axis_tdata), .s_axis_tvalid(axis_tvalid),
        .s_axis_tlast(axis_tlast), .s_axis_tready(axis_tready),
        .pkt_addr(rst_cpu ? probe_addr : pkt_addr), .pkt_rdata(pkt_rdata),
        .pkt_valid(pkt_valid), .pkt_len(pkt_len), .pkt_pop(pkt_pop),
        .dbg_addr(dbg_addr), .dbg_byte(dbg_byte)
    );

    cpu_pipeline cpu_i (
        .clk(clk), .rst(rst_cpu),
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

    initial begin
        rst_feeder = 1; rst_cpu = 1;
        axis_tdata = 0; axis_tvalid = 0; axis_tlast = 0; dbg_addr = 0;
        probe_addr = 16'hffff;
        repeat (4) @(posedge clk);
        if (axis_tready) $fatal(1, "feeder accepted data during reset");
        @(negedge clk);
        rst_feeder = 0;

        for (int i = 0; i <= FEEDER_CAPACITY; i++) begin
            @(negedge clk);
            axis_tvalid = 1; axis_tdata = 8'ha5;
            axis_tlast = (i == FEEDER_CAPACITY);
            @(posedge clk);
            if (!axis_tready) $fatal(1, "feeder stalled while draining oversize packet");
        end
        @(negedge clk); axis_tvalid = 0; axis_tlast = 0;
        @(posedge clk);
        if (pkt_valid) $fatal(1, "feeder published an oversize packet");

        for (int i = 0; i < FRAME_LEN; i++) begin
            @(negedge clk);
            axis_tvalid = 1; axis_tdata = expected[i];
            axis_tlast = (i == FRAME_LEN-1);
            @(posedge clk);
            if (!axis_tready) $fatal(1, "feeder stalled");
        end
        @(negedge clk); axis_tvalid = 0; axis_tlast = 0;
        @(posedge clk);
        if (!pkt_valid || pkt_len != FRAME_LEN[15:0])
            $fatal(1, "feeder did not capture frame");
        if (pkt_rdata != 0) $fatal(1, "feeder read wrapped to the start of a frame");
        $display("PASS feeder reset, oversize drain, recovery, and read bounds");
        @(negedge clk);
        rst_cpu = 0;
        begin
            int got;
            got = 0;
            for (int c = 0; c < 400; c++) begin
                @(posedge clk);
                if (saw_store) begin got = 1; break; end
            end
            if (!got) $fatal(1, "timeout waiting for price store");
            if (store_data !== EXPECT_PRICE)
                $fatal(1, "store %h expected %h", store_data, EXPECT_PRICE);
            $display("PASS price %0d", store_data);
            $finish;
        end
    end
endmodule
