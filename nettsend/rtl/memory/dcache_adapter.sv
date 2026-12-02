// Translate blocking dmem (hold until resp) into the OoO non-blocking D-cache UFP.
// Present each request until ufp_acc; complete on ufp_resp matched by line address.
module dcache_adapter (
    input  logic        clk,
    input  logic        rst,

    // Processor dmem
    input  logic [31:0] dmem_addr,
    input  logic [3:0]  dmem_rmask,
    input  logic [3:0]  dmem_wmask,
    input  logic [31:0] dmem_wdata,
    output logic [31:0] dmem_rdata,
    output logic        dmem_resp,

    // D-cache UFP
    output logic [31:0]  ufp_addr,
    output logic         ufp_read,
    output logic [3:0]   ufp_wmask,
    output logic         ufp_pload,
    output logic [31:0]  ufp_wdata,
    input  logic [255:0] ufp_rdata,
    input  logic         ufp_resp,
    input  logic         ufp_acc,
    input  logic [31:0]  ufp_raddr
);
    typedef enum logic [1:0] {
        S_IDLE,
        S_WAIT_ACC,
        S_WAIT_RESP
    } state_t;

    state_t state, state_n;

    logic [31:0] addr_q;
    logic [3:0]  rmask_q, wmask_q;
    logic [31:0] wdata_q;
    logic        is_read_q;
    logic        armed;    // ready to accept after request has been low

    logic        req_valid;
    logic        req_new;
    logic [31:0] word;

    assign ufp_pload = 1'b0;
    assign req_valid = (|dmem_rmask) || (|dmem_wmask);
    // Contract: request still visible in the response cycle is not new.
    // Re-arm only after the bus goes idle once after a completion.
    assign req_new = req_valid && armed;

    assign word = ufp_rdata[32*addr_q[4:2] +: 32];

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            addr_q   <= '0;
            rmask_q  <= '0;
            wmask_q  <= '0;
            wdata_q  <= '0;
            is_read_q<= 1'b0;
            armed    <= 1'b1;
        end else begin
            state  <= state_n;
            if (dmem_resp)
                armed <= 1'b0;
            else if (!req_valid)
                armed <= 1'b1;

            if (state == S_IDLE && req_new) begin
                addr_q    <= dmem_addr;
                rmask_q   <= dmem_rmask;
                wmask_q   <= dmem_wmask;
                wdata_q   <= dmem_wdata;
                is_read_q <= |dmem_rmask;
            end
        end
    end

    always_comb begin
        state_n   = state;
        ufp_addr  = '0;
        ufp_read  = 1'b0;
        ufp_wmask = 4'h0;
        ufp_wdata = '0;
        dmem_resp = 1'b0;
        dmem_rdata = '0;

        unique case (state)
            S_IDLE: begin
                if (req_new) begin
                    ufp_addr  = dmem_addr;
                    ufp_read  = |dmem_rmask;
                    ufp_wmask = dmem_wmask;
                    ufp_wdata = dmem_wdata;
                    if (ufp_acc) begin
                        if (ufp_resp) begin
                            dmem_resp  = 1'b1;
                            dmem_rdata = ufp_rdata[32*dmem_addr[4:2] +: 32];
                            state_n    = S_IDLE;
                        end else begin
                            state_n = S_WAIT_RESP;
                        end
                    end else begin
                        state_n = S_WAIT_ACC;
                    end
                end
            end
            S_WAIT_ACC: begin
                ufp_addr  = addr_q;
                ufp_read  = is_read_q;
                ufp_wmask = wmask_q;
                ufp_wdata = wdata_q;
                if (ufp_acc) begin
                    if (ufp_resp) begin
                        dmem_resp  = 1'b1;
                        dmem_rdata = word;
                        state_n    = S_IDLE;
                    end else begin
                        state_n = S_WAIT_RESP;
                    end
                end
            end
            S_WAIT_RESP: begin
                // Do not re-present after acceptance
                if (ufp_resp && (ufp_raddr[31:5] == addr_q[31:5])) begin
                    dmem_resp  = 1'b1;
                    dmem_rdata = word;
                    state_n    = S_IDLE;
                end
            end
            default: state_n = S_IDLE;
        endcase
    end
endmodule
