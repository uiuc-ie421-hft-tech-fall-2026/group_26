module dp_ff_valid_array #(
    parameter S_INDEX = 4
)(
    input  logic                 clk,
    input  logic                 rst,

    // READ PORT (1-cycle latency: addr registered, async read from array)
    input  logic                 csb_r,
    input  logic [S_INDEX-1:0]   addr_r,
    output logic                 dout,

    // WRITE PORT
    //   din=0 (invalidate): 1-cycle latency (bypasses input register)
    //   din=1 (validate):   2-cycle latency (goes through input register)
    input  logic                 csb_w,
    input  logic                 web_w,
    input  logic [S_INDEX-1:0]   addr_w,
    input  logic                 din_w
);

    localparam NUM_SETS = 2**S_INDEX;

    logic internal_array [NUM_SETS];

    //----------------------------------------
    // Registered read address
    //----------------------------------------
    logic [S_INDEX-1:0] addr_r_reg;

    always_ff @(posedge clk) begin
        if (rst)
            addr_r_reg <= '0;
        else if (!csb_r)
            addr_r_reg <= addr_r;
    end

    //----------------------------------------
    // Registered write inputs (slow path for validate)
    //----------------------------------------
    logic                 web_w_reg;
    logic [S_INDEX-1:0]   addr_w_reg;
    logic                 din_w_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            web_w_reg  <= 1'b1;
            addr_w_reg <= '0;
            din_w_reg  <= '0;
        end else begin
            if (!csb_w) begin
                web_w_reg  <= web_w;
                addr_w_reg <= addr_w;
                din_w_reg  <= din_w;
            end else begin
                web_w_reg  <= 1'b1;  // no pending write
            end
        end
    end

    //----------------------------------------
    // Array writes
    //   Fast path: invalidate (din=0) in 1 cycle
    //   Slow path: validate  (din=1) in 2 cycles
    //----------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SETS; i++)
                internal_array[i] <= '0;
        end else begin
            // Slow path: registered validate
            if (!web_w_reg && din_w_reg)
                internal_array[addr_w_reg] <= 1'b1;

            // Fast path: direct invalidate (wins over slow-path validate
            // on same address in same cycle)
            if (!csb_w && !web_w && !din_w)
                internal_array[addr_w] <= 1'b0;
        end
    end

    //----------------------------------------
    // Async read from registered address
    //----------------------------------------
    assign dout = internal_array[addr_r_reg];

endmodule