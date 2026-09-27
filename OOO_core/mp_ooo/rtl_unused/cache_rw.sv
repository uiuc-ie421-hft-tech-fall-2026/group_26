module cache_rw
import rv32im_types::*;
import cache_types::*;
#(
parameter LINE_SIZE = 256
)(
input   logic           clk,
input   logic           rst,

// cpu side signals, ufp -> upward facing port
input   logic   [31:0]          ufp_addr,
input   logic   [3:0]           ufp_rmask,
input   logic   [3:0]           ufp_wmask,
output  logic   [31:0]          ufp_rdata,
input   logic   [31:0]          ufp_wdata,
output  logic                   ufp_resp,

// memory side signals, dfp -> downward facing port
output  logic   [31:0]          dfp_addr,
output  logic                   dfp_read,
output  logic                   dfp_write,
input   logic   [LINE_SIZE-1:0] dfp_rdata,
output  logic   [LINE_SIZE-1:0] dfp_wdata,
input   logic                   dfp_resp
); 
// Tag    [31:9]
// Index  [8:5]
// Offset [4:0]

//Registered Inputs
logic   [31:0]  ufp_addr_d;
logic   [3:0]   ufp_rmask_d;
logic   [3:0]   ufp_wmask_d;
logic   [31:0]  ufp_wdata_d;

logic csb;
logic [3:0] addr, addr_w;

logic [3:0] data_web;
logic [31:0] data_wmask;
logic [255:0] data_din;
logic [255:0] data_dout[4];
logic [3:0] tag_web;
logic [22:0] tag_din;
logic [22:0] tag_dout[4];
logic [3:0] valid_web;
logic valid_in;
logic valid_out[4];
logic dirty_in;
logic dirty_out[4];

//PLRU Signals
logic plru_web;
logic [2:0] plru_out;
logic [2:0] plru_in;
logic [1:0] way_s;

//For s_tag matching
logic hit;
logic [1:0] matched_way;

//Hazard detection
logic raw_hazard;

enum integer unsigned {
    s_idle,
    s_tag,
    s_write,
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
                ufp_addr_d  <= ufp_addr;
                ufp_rmask_d <= ufp_rmask;
                ufp_wmask_d <= ufp_wmask;
                ufp_wdata_d <= ufp_wdata;
            end
            s_tag: begin
                if (ufp_resp & csb) begin
                    ufp_addr_d  <= ufp_addr;
                    ufp_rmask_d <= ufp_rmask;
                    ufp_wmask_d <= ufp_wmask;
                    ufp_wdata_d <= ufp_wdata;
                end
            end
            default: begin end
        endcase
    end
end

always_comb begin
    ufp_rdata = '0;
    ufp_resp = '0;
    dfp_addr = '0;
    dfp_read = '0;
    dfp_write = '0;
    dfp_wdata = '0;

    csb = '0;
    addr = '0;
    addr_w = '0;
    data_web = '0;
    data_wmask = '0;
    data_din = '0;
    tag_web = '0;
    tag_din = '0;
    valid_web = '0;
    valid_in = '0;
    dirty_in = '0;
    plru_web = '0;
    plru_in = '0;

    hit = '0;
    matched_way = '0;

    raw_hazard = '0;

    unique casez (plru_out)
        3'b00? : way_s = 2'd0;
        3'b01? : way_s = 2'd1;
        3'b1?0 : way_s = 2'd2;
        3'b1?1 : way_s = 2'd3;
        default: way_s = 2'd0;
    endcase

    unique case (state)
        s_idle: begin
            csb = (ufp_wmask != '0) || (ufp_rmask != '0);
            addr = ufp_addr[8:5];

            state_next = csb ? s_tag : s_idle;
        end
        s_tag: begin
            addr = ufp_addr[8:5];
            tag_din = ufp_addr_d[31:9];
            addr_w = ufp_addr_d[8:5];
            raw_hazard = (ufp_wmask_d != '0) && (ufp_addr[31:2] == ufp_addr_d[31:2]) && (ufp_rmask != '0);

            for (integer unsigned i = 0; i < 4; i += 1) begin
                if (tag_dout[i] == tag_din && valid_out[i]) begin
                    hit = '1;
                    matched_way = 2'(i);
                end
            end

            if (hit) begin
                csb = ((ufp_wmask != '0) || (ufp_rmask != '0)) && !raw_hazard;
                //Handle reads
                ufp_rdata = data_dout[matched_way][32*ufp_addr_d[4:2] +: 32];   //Clamp to lower word
                ufp_resp = '1;

                //Handle Writes
                if (ufp_wmask_d != '0) begin    
                    data_web[matched_way] = '1;  
                    tag_web[matched_way] = '1;     
                    data_wmask = {28'd0, ufp_wmask_d} << ({2'b0, ufp_addr_d[4:2]} << 2);
                    data_din = {224'd0, ufp_wdata_d} << ({5'b0, ufp_addr_d[4:2]} << 5);
                    dirty_in = '1;
                end

                //Update PLRU
                plru_web = '1;
                plru_in = plru_out;
                case (matched_way)
                    2'd0: begin plru_in[2] = '1;  plru_in[1] = '1; end
                    2'd1: begin plru_in[2] = '1;  plru_in[1] = '0; end
                    2'd2: begin plru_in[2] = '0;  plru_in[0] = '1; end
                    2'd3: begin plru_in[2] = '0;  plru_in[0] = '0; end
                endcase

                state_next = csb ? s_tag : s_idle;
            end else begin
                //Start write now to reduce 1 cycle
                state_next = (dirty_out[way_s] & valid_out[way_s] ? s_write : s_alloc);
            end
        end
        s_write: begin
            //Write-back state
            dfp_addr = {tag_dout[way_s], ufp_addr_d[8:5], 5'd0};
            dfp_write = '1; 
            dfp_wdata = data_dout[way_s];

            state_next = dfp_resp ? s_alloc : s_write;
        end
        s_alloc: begin
            dfp_addr = {ufp_addr_d[31:5], 5'd0};
            dfp_read = '1; 

            data_wmask = dfp_resp ? 32'hFFFF_FFFF : 32'h0;
            addr_w = ufp_addr_d[8:5];
            data_web[way_s] = dfp_resp;
            data_din = dfp_rdata;
            tag_web[way_s] = dfp_resp;
            tag_din = ufp_addr_d[31:9];
            valid_web[way_s] = dfp_resp;
            valid_in = '1;    
            dirty_in = '0;

            //Implement dfp_counter here, since write takes 2 memcycles to write
            state_next = dfp_resp ? s_recheck : s_alloc;
        end
        s_recheck: begin
            csb = '1;
            addr = ufp_addr_d[8:5];

            state_next = s_tag;
        end
        default: begin
            state_next = s_idle;
        end
    endcase
end



generate for (genvar i = 0; i < 4; i++) begin : arrays
    mp_cache_data_array data_array (
        .clk0   (clk),          
        .csb0   (~data_web[i]),         
        .addr0  (addr_w),
        .wmask0 (data_wmask),
        .din0   (data_din),

        .clk1   (clk),          
        .csb1   (~csb),         
        .addr1  (addr),
        .dout1  (data_dout[i])
    );
    mp_cache_tag_array tag_array (
        .clk0   (clk),          
        .csb0   (~tag_web[i]),         
        .addr0  (addr_w),
        .din0   ({tag_din, dirty_in}),

        .clk1   (clk),          
        .csb1   (~csb),         
        .addr1  (addr),
        .dout1  ({tag_dout[i], dirty_out[i]})
    );
    dp_ff_array valid_array (
        .clk       (clk),
        .rst       (rst),

        // READ PORT
        .csb0       (~csb),
        .web0       ('1),
        .addr0      (addr),
        .din0       ('0),
        .dout0      (valid_out[i]),

        // WRITE PORT
        .csb1  (~valid_web[i]),
        .web1  (~valid_web[i]),
        .addr1 (addr_w),
        .din1  (valid_in),
        .dout1 ()
    );
end endgenerate

//Use for PLRU
dp_ff_array #(
    .S_INDEX    (4),
    .WIDTH      (3)
) lru_array (
    .clk  (clk),
    .rst  (rst),

    // READ PORT
    .csb0  (~csb),
    .web0  ('1),
    .addr0 (addr),
    .din0  ('0),
    .dout0 (plru_out),

    // WRITE PORT
    .csb1  (~plru_web),
    .web1  (~plru_web),
    .addr1 (addr_w),
    .din1  (plru_in),
    .dout1 ()
);

endmodule