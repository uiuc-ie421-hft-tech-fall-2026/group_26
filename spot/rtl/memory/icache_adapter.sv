// Translate the pipeline imem contract into the OoO I-cache UFP.
// imem: hold addr+rmask until resp; may present next addr in resp cycle.
// icache: ufp_read is a one-cycle pulse; hold offs while ufp_busy.
module icache_adapter (
    input  logic        clk,
    input  logic        rst,

    // Processor imem
    input  logic [31:0] imem_addr,
    input  logic [3:0]  imem_rmask,
    output logic [31:0] imem_rdata,
    output logic        imem_resp,

    // I-cache UFP
    output logic [31:0] ufp_addr,
    output logic        ufp_read,
    input  logic [31:0] ufp_rdata,
    input  logic        ufp_resp,
    input  logic        ufp_busy,
    output logic        ufp_interrupt
);
    logic        outstanding;
    logic [31:0] pending_addr;
    logic        new_req;

    assign ufp_interrupt = 1'b0;
    assign imem_rdata    = ufp_rdata;
    assign imem_resp     = ufp_resp && outstanding;

    assign new_req = (|imem_rmask) && (!outstanding || (outstanding && ufp_resp));

    always_ff @(posedge clk) begin
        if (rst) begin
            outstanding  <= 1'b0;
            pending_addr <= '0;
        end else begin
            if (ufp_resp && outstanding)
                outstanding <= 1'b0;
            if (ufp_read) begin
                outstanding  <= 1'b1;
                pending_addr <= imem_addr;
            end
        end
    end

    always_comb begin
        ufp_addr = imem_addr;
        ufp_read = 1'b0;
        if (!rst && new_req && !ufp_busy)
            ufp_read = 1'b1;
        // While waiting, do not pulse read again
        if (outstanding && !ufp_resp)
            ufp_read = 1'b0;
    end
endmodule
