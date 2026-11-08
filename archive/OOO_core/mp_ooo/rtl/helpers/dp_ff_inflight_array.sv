module dp_ff_inflight_array #(
    parameter S_INDEX = 4
)(
    input  logic                 clk,
    input  logic                 rst,

    // READ PORT (1-cycle latency: addr registered, async read)
    input  logic                 csb_r,
    input  logic [S_INDEX-1:0]   addr_r,
    output logic                 dout,

    // WRITE PORT
    //   din=1 (set inflight):   1-cycle latency (fast path)
    //   din=0 (clear inflight): 2-cycle latency (slow path)
    input  logic                 csb_w,
    input  logic                 web_w,
    input  logic [S_INDEX-1:0]   addr_w,
    input  logic                 din_w
);

    localparam NUM_SETS = 2**S_INDEX;

    logic internal_array [NUM_SETS];

    // Registered read address
    logic [S_INDEX-1:0] addr_r_reg;

    always_ff @(posedge clk) begin
        if (rst)
            addr_r_reg <= '0;
        else if (!csb_r)
            addr_r_reg <= addr_r;
    end

    // Registered write inputs (slow path for clear)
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
                web_w_reg  <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SETS; i++)
                internal_array[i] <= '0;
        end else begin
            // Slow path: registered clear
            if (!web_w_reg && !din_w_reg)
                internal_array[addr_w_reg] <= 1'b0;

            // Fast path: direct set (wins on same-address collision)
            if (!csb_w && !web_w && din_w)
                internal_array[addr_w] <= 1'b1;
        end
    end

    assign dout = internal_array[addr_r_reg];

endmodule