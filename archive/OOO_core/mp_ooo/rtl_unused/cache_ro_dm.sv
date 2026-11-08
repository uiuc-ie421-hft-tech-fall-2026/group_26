/*
    READ ONLY DIRECT MAPPED CACHE
    USE FOR I-CACHE

    POTENTIAL IMPROVEMENTS:
    - OUTPUT RELEVANT WORD IN ALLOC ASAP
    - PREFETCHER
    - VICTIM CACHE
*/

module cache_ro_dm
import rv32im_types::*;
import cache_types::*;
import params::*;
#(
    parameter LINE_SIZE = 256,
    parameter UFP_LINE_SIZE = 32*SUPERSCALAR_WIDTH,
    parameter SET_NUM_LOG2 = ICACHE_SET_NUM_LOG2
)(
    input   logic           clk,
    input   logic           rst,

    input   logic   [31:0]                  ufp_addr,
    input   logic                           ufp_rmask,
    output  logic   [UFP_LINE_SIZE-1:0]     ufp_rdata,
    output  logic                           ufp_resp,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]          dfp_addr,
    output  logic                   dfp_read,
    input   logic   [LINE_SIZE-1:0] dfp_rdata,
    output  logic   [LINE_SIZE-1:0] dfp_wdata,
    input   logic                   dfp_resp
); 
    //Local Parameters
    localparam RMASK_WIDTH = UFP_LINE_SIZE / 8;
    localparam WMASK_WIDTH = LINE_SIZE / 8;
    localparam SET_NUM = 1 << SET_NUM_LOG2;

    localparam OFFSET_HIGH = $clog2(LINE_SIZE/8) - 1;       // clog2(256/8)-1 = clog2(32)-1 = 5-1 = 4
    localparam OFFSET_LOW  = 0;                             // always 0, byte offset starts at bit 0
    localparam INDEX_HIGH  = OFFSET_HIGH + SET_NUM_LOG2;    // 4 + 4 = 8
    localparam INDEX_LOW   = OFFSET_HIGH + 1;               // 4 + 1 = 5
    localparam TAG_HIGH    = 31;                            // always 31 for 32-bit address
    localparam TAG_LOW     = INDEX_HIGH + 1;                // 8 + 1 = 9
    localparam TAG_WIDTH   = TAG_HIGH - TAG_LOW + 1;          

    //Registered Inputs
    logic   [31:0]  ufp_addr_d;
    
    logic csb;
    logic [SET_NUM_LOG2-1:0] addr;

    logic data_web;
    logic [LINE_SIZE-1:0] data_din;
    logic [LINE_SIZE-1:0] data_dout;
    logic tag_web;
    logic [TAG_WIDTH-1:0] tag_din;
    logic [TAG_WIDTH-1:0] tag_dout;
    logic valid_web;
    logic valid_in;
    logic valid_out;

    logic hit;

    enum integer unsigned {
        s_idle,
        s_tag,
        s_alloc,
        s_recheck
    } state, state_next;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= s_idle;
        end else begin
            state <= state_next;
            unique case (state)
                s_idle: begin
                    if (ufp_rmask) begin
                        ufp_addr_d  <= ufp_addr;
                    end
                end
                s_tag: begin
                    if (ufp_resp && csb) begin
                        ufp_addr_d  <= ufp_addr;
                    end
                end
                default: begin end
            endcase
        end
    end

    assign ufp_rdata = data_dout[32*ufp_addr_d[OFFSET_HIGH:2] +: UFP_LINE_SIZE];   //Clamp to lower word

    always_comb begin
        ufp_resp = '0;
        dfp_addr = '0;
        dfp_read = '0;
        dfp_wdata = '0;

        csb = '0;
        addr = '0;
        data_web = '0;
        data_din = '0;
        tag_web = '0;
        tag_din = '0;
        valid_web = '0;
        valid_in = '0;

        hit = '0;

        unique case (state)
            s_idle: begin
                csb = (ufp_rmask != '0);
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];

                state_next = csb ? s_tag : s_idle;
            end
            s_tag: begin
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];
                tag_din = ufp_addr_d[TAG_HIGH:TAG_LOW];

                if (tag_dout == tag_din && valid_out) begin
                    hit = '1;
                end

                if (hit) begin
                    csb = (ufp_rmask != '0);
                    ufp_resp = '1;
                    
                    state_next = csb ? s_tag : s_idle;
                end else begin
                    state_next = s_alloc;
                end
            end
            s_alloc: begin
                dfp_addr = {ufp_addr_d[TAG_HIGH:INDEX_LOW], {(OFFSET_HIGH+1){1'b0}}};
                dfp_read = '1;

                csb = dfp_resp;
                addr = ufp_addr_d[INDEX_HIGH:INDEX_LOW];
                data_web = dfp_resp;
                data_din = dfp_rdata;
                tag_web = dfp_resp;
                tag_din = ufp_addr_d[TAG_HIGH:TAG_LOW];
                valid_web = dfp_resp;
                valid_in = '1;

                state_next = dfp_resp ? s_recheck : s_alloc;
            end
            s_recheck: begin
                csb = '1;
                addr = ufp_addr_d[INDEX_HIGH:INDEX_LOW];

                state_next = s_tag;
            end
            default: begin
                state_next = s_idle;
            end
        endcase
    end

    cache_ro_dm_data_array data_array (
        .clk0       (clk),
        .csb0       (~csb),
        .web0       (~data_web),
        .addr0      (addr),
        .din0       (data_din),
        .dout0      (data_dout)
    );
    cache_ro_dm_tag_array tag_array (
        .clk0       (clk),
        .csb0       (~csb),
        .web0       (~tag_web),
        .addr0      (addr),
        .din0       (tag_din),
        .dout0      (tag_dout)
    );
    sp_ff_array #(
        .S_INDEX(SET_NUM_LOG2)
    ) valid_array (
        .clk0       (clk),
        .rst0       (rst),
        .csb0       (~csb),
        .web0       (~valid_web),
        .addr0      (addr),
        .din0       (valid_in),
        .dout0      (valid_out)
    );

endmodule