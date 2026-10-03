// Clocks the in-order core and the packet feeder on the shared fixture.
// Instruction and data memories are one-cycle responses, matching the
// pipeline's imem_resp / dmem_resp handshake.
module tb_top;
    localparam int FRAME_LEN = 52;
    localparam logic [31:0] EXPECT_PRICE = 32'h00002710;
    localparam logic [31:0] RESET_PC = 32'haaaaa000;

    logic clk;
    logic rst_feeder;
    logic rst_cpu;

    logic [7:0] axis_tdata;
    logic       axis_tvalid;
    logic       axis_tlast;
    logic       axis_tready;

    logic        pkt_valid;
    logic [15:0] pkt_len;
    logic        pkt_pop;
    logic [15:0] pkt_addr;
    logic [31:0] pkt_rdata;
    logic [15:0] dbg_addr;
    logic [7:0]  dbg_byte;

    logic [31:0] imem_addr;
    logic [3:0]  imem_rmask;
    logic [31:0] imem_rdata;
    logic        imem_resp;
    logic [31:0] dmem_addr;
    logic [3:0]  dmem_rmask;
    logic [3:0]  dmem_wmask;
    logic [31:0] dmem_rdata;
    logic [31:0] dmem_wdata;
    logic        dmem_resp;

    logic [31:0] imem_addr_q;
    logic [3:0]  imem_rmask_q;
    logic [31:0] dmem_addr_q;
    logic [3:0]  dmem_rmask_q;
    logic [3:0]  dmem_wmask_q;
    logic [31:0] dmem_wdata_q;

    logic [7:0] expected [0:FRAME_LEN-1];
    logic       saw_store;
    logic [31:0] store_data;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial $readmemh("tests/fixtures/add_order.hex", expected);

    function automatic logic [31:0] instr_at(input logic [31:0] addr);
        case (addr)
            RESET_PC + 32'h00: instr_at = 32'h0000360b; // PKT.VALID x12
            RESET_PC + 32'h04: instr_at = 32'hfe060ee3; // beq x12, x0, -4
            RESET_PC + 32'h08: instr_at = 32'h02c00593; // addi x11, x0, 44
            RESET_PC + 32'h0c: instr_at = 32'h0005a50b; // PKT.LW x10, 0(x11)
            RESET_PC + 32'h10: instr_at = 32'h00a02023; // sw x10, 0(x0)
            RESET_PC + 32'h14: instr_at = 32'h0000006f; // jal x0, 0
            default:           instr_at = 32'h00000013;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst_cpu) begin
            imem_addr_q  <= '0;
            imem_rmask_q <= '0;
            dmem_addr_q  <= '0;
            dmem_rmask_q <= '0;
            dmem_wmask_q <= '0;
            dmem_wdata_q <= '0;
            saw_store    <= 1'b0;
            store_data   <= '0;
        end else begin
            imem_addr_q  <= imem_addr;
            imem_rmask_q <= imem_rmask;
            dmem_addr_q  <= dmem_addr;
            dmem_rmask_q <= dmem_rmask;
            dmem_wmask_q <= dmem_wmask;
            dmem_wdata_q <= dmem_wdata;
            if (|dmem_wmask_q) begin
                saw_store  <= 1'b1;
                store_data <= dmem_wdata_q;
            end
        end
    end

    assign imem_resp  = |imem_rmask_q;
    assign imem_rdata = instr_at(imem_addr_q);
    assign dmem_resp  = (|dmem_rmask_q) || (|dmem_wmask_q);
    assign dmem_rdata = 32'h0;

    pkt_axis_feeder feeder (
        .clk(clk),
        .rst(rst_feeder),
        .s_axis_tdata(axis_tdata),
        .s_axis_tvalid(axis_tvalid),
        .s_axis_tlast(axis_tlast),
        .s_axis_tready(axis_tready),
        .pkt_addr(pkt_addr),
        .pkt_rdata(pkt_rdata),
        .pkt_valid(pkt_valid),
        .pkt_len(pkt_len),
        .pkt_pop(pkt_pop),
        .dbg_addr(dbg_addr),
        .dbg_byte(dbg_byte)
    );

    cpu cpu_i (
        .clk(clk),
        .rst(rst_cpu),
        .imem_addr(imem_addr),
        .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata),
        .imem_resp(imem_resp),
        .dmem_addr(dmem_addr),
        .dmem_rmask(dmem_rmask),
        .dmem_wmask(dmem_wmask),
        .dmem_rdata(dmem_rdata),
        .dmem_wdata(dmem_wdata),
        .dmem_resp(dmem_resp),
        .pkt_valid(pkt_valid),
        .pkt_len(pkt_len),
        .pkt_pop(pkt_pop),
        .pkt_addr(pkt_addr),
        .pkt_rdata(pkt_rdata)
    );

    initial begin
        rst_feeder = 1'b1;
        rst_cpu = 1'b1;
        axis_tdata = '0;
        axis_tvalid = 1'b0;
        axis_tlast = 1'b0;
        dbg_addr = '0;

        repeat (4) @(posedge clk);
        rst_feeder = 1'b0;
        @(posedge clk);

        for (int i = 0; i < FRAME_LEN; i++) begin
            @(negedge clk);
            axis_tvalid = 1'b1;
            axis_tdata = expected[i];
            axis_tlast = (i == FRAME_LEN - 1);
            @(posedge clk);
            if (!axis_tready) begin
                $fatal(1, "feeder stalled before the frame was done");
            end
        end

        @(negedge clk);
        axis_tvalid = 1'b0;
        axis_tlast = 1'b0;
        @(posedge clk);

        if (!pkt_valid || pkt_len != FRAME_LEN[15:0])
            $fatal(1, "feeder did not capture the frame");

        for (int i = 0; i < FRAME_LEN; i++) begin
            dbg_addr = i[15:0];
            #1;
            if (dbg_byte !== expected[i])
                $fatal(1, "byte %0d is %02x, fixture has %02x", i, dbg_byte, expected[i]);
        end

        rst_cpu = 1'b0;

        begin
            int got_store;
            got_store = 0;
            for (int cycle = 0; cycle < 400; cycle++) begin
                @(posedge clk);
                if (saw_store) begin
                    got_store = 1;
                    break;
                end
            end
            if (!got_store)
                $fatal(1, "timed out waiting for the price store");
            if (store_data !== EXPECT_PRICE)
                $fatal(1, "store data %h, expected %h", store_data, EXPECT_PRICE);
            $display("PASS price %0d", store_data);
            $finish;
        end
    end
endmodule
