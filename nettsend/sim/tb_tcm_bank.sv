module tb_tcm_bank;
    localparam logic [31:0] BASE = 32'haaab0000;
    logic clk = 0, rst = 1;
    logic [31:0] addr = BASE, wdata = 0, rdata;
    logic [3:0] rmask = 0, wmask = 0;
    logic resp, error;
    logic [31:0] ro_rdata;
    logic ro_resp, ro_error;
    always #5 clk = ~clk;

    tcm_bank #(.BASE(BASE), .BYTES(32)) dut (.*);
    tcm_bank #(.BASE(BASE), .BYTES(32), .READ_ONLY(1)) readonly_bank (
        .clk(clk), .rst(rst), .addr(addr), .wdata(wdata), .rmask(rmask), .wmask(wmask),
        .rdata(ro_rdata), .resp(ro_resp), .error(ro_error)
    );

    task automatic transact(
        input logic [31:0] address,
        input logic [3:0] read_mask, write_mask,
        input logic [31:0] data_in, expected,
        input bit expected_error
    );
        addr = address; rmask = read_mask; wmask = write_mask; wdata = data_in;
        #1;
        if (resp || ro_resp) $fatal(1, "TCM responded combinationally");
        @(negedge clk);
        if (!resp || error != expected_error || !ro_resp || ro_error != (expected_error || |write_mask))
            $fatal(1, "bad TCM response @%h", address);
        if (!expected_error && |read_mask && rdata !== expected)
            $fatal(1, "TCM read @%h returned %h instead of %h", address, rdata, expected);
        // Hold all request signals through response consumption, as dmem does.
        @(negedge clk);
        if (resp || ro_resp) $fatal(1, "response lasted more than one cycle");
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        transact(BASE, 0, 4'hf, 32'h12345678, 0, 0);
        transact(BASE, 0, 4'b1010, 32'ha1b2c3d4, 0, 0);
        transact(BASE, 4'hf, 0, 0, 32'ha134c378, 0);
        transact(BASE, 4'h1, 0, 0, 32'ha134c378, 0);
        transact(BASE+28, 0, 4'hf, 32'habcdef01, 0, 0);
        transact(BASE+28, 4'hf, 0, 0, 32'habcdef01, 0);
        transact(BASE+32, 0, 4'hf, 32'hbad, 0, 1);
        transact(BASE-4, 4'hf, 0, 0, 0, 1);
        transact(BASE+1, 0, 4'h1, 32'hbad, 0, 1);
        transact(32'h40000000, 0, 4'hf, 32'hbad, 0, 1);
        transact(BASE, 4'hf, 4'hf, 32'hbad, 0, 1);
        addr = BASE; rmask = 0; wmask = 4'hf; wdata = 32'hdeadbeef;
        @(negedge clk);
        if (!resp) $fatal(1, "missing pending store");
        rst = 1;
        #1;
        if (resp || ro_resp) $fatal(1, "response escaped reset");
        @(negedge clk);
        rst = 0;
        transact(BASE, 4'hf, 0, 0, 32'ha134c378, 0);
        transact(BASE+28, 4'hf, 0, 0, 32'habcdef01, 0);
        $display("PASS synchronous TCM bank byte lanes, bounds, and reset cancellation");
        $finish;
    end
endmodule
