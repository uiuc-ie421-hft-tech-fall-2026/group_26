/*
    NON BLOCKING CACHE
    USE FOR D-CACHE

    UFP INTERFACE DETAILS:
    - ON HIT: ACC = 1, RESP = 1
    - ON MISS: ACC = 1, RESP = 0
    - ON MSHR: ACC = 0, RESP = 1

    UFP INTERFACE NOTES:
    - HOLD THE REQUEST UNTIL ACC = 1
    
    DFP INTERFACE NOTES:
    - REQUEST WILL BE HELD UNTIL ACC IS HIGH, MAKE SURE ACC IS HIGH ONLY AFTER REQUEST IS PROCESSED FULLY
    - MAKE SURE DFP TAKES INTO ACCOUNT NUM_MSHR AS MAX_REQUEST COUNT, TO MAKE SURE NO OVERFLOW IN FIFO
    - PASS THROUGH THE RELEVANT ADDRESS UPON RETURNING DATA

    POTENTIAL IMPROVEMENTS:
    - EXPERIMENT WITH ASSOCIATIVITY / CACHE SIZE
    - MERGE MSHRS WITH SAME TAG
*/

module cache_nb_pp_4a
import rv32im_types::*;
import cache_types::*;
import params::*;
#(
    parameter LINE_SIZE = CACHE_LINE_SIZE,
    parameter NUM_MSHR = DCACHE_NUM_MSHR
)(
    input   logic           clk,
    input   logic           rst,

    // cpu side signals, ufp -> upward facing port
    input   logic   [31:0]          ufp_addr,
    input   logic   [3:0]           ufp_rmask,
    input   logic   [3:0]           ufp_wmask,
    input   logic                   ufp_pload,
    output  logic   [LINE_SIZE-1:0] ufp_rdata,
    input   logic   [31:0]          ufp_wdata,
    output  logic                   ufp_resp, 

    // non-blocking handshake signals
    output  logic                   ufp_acc,
    output  logic   [31:0]          ufp_raddr,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]          dfp_addr,
    output  logic                   dfp_read,
    output  logic                   dfp_write,
    input   logic   [LINE_SIZE-1:0] dfp_rdata,
    output  logic   [LINE_SIZE-1:0] dfp_wdata,
    input   logic                   dfp_resp,

    //To check which MSHR corresponds to
    input   logic   [31:0]          dcache_raddr,    
    input   logic                   dfp_acc,
    
    //Tell icache if the request is for dcache
    output  logic                   dfp_dcache_match 
); 

//Registered Inputs
logic   [31:0]  ufp_addr_d;
logic   [3:0]   ufp_rmask_d;
logic   [3:0]   ufp_wmask_d;
logic           ufp_pload_d;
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

//For f_tag matching
logic hit;
logic [1:0] matched_way;

//Hazard detection
logic raw_hazard;

//Non-Blocking Variables
logic [31:0]            mshr_addr       [NUM_MSHR];  
logic [31:0]            mshr_line_wmask [NUM_MSHR];
logic [LINE_SIZE-1:0]   mshr_line_wdata [NUM_MSHR];
logic                   mshr_pload      [NUM_MSHR];
logic [LINE_SIZE-1:0]   mshr_wb_data    [NUM_MSHR];
logic [31:0]            mshr_wb_addr    [NUM_MSHR];
logic [1:0]             mshr_way_s      [NUM_MSHR];
logic [LINE_SIZE-1:0]   mshr_line_data  [NUM_MSHR], mshr_line_data_next[NUM_MSHR];  
logic                   mshr_line_valid [NUM_MSHR], mshr_line_valid_next[NUM_MSHR];

logic [$clog2(NUM_MSHR)-1:0] free_mshr;         //Which mshr slot can be filled in
logic mshr_available;

logic [$clog2(NUM_MSHR)-1:0] service_mshr;      //Which mshr slot can start writeback
logic mshr_servicable;

logic [$clog2(NUM_MSHR)-1:0] wr_pending_mshr;   //Which mshr need to write to SRAM
logic mshr_wr_pending;

logic [$clog2(NUM_MSHR)-1:0] matching_mshr;
logic mshr_addr_match;                          //Is the incoming miss already in an mshr?

logic [LINE_SIZE/8-1:0] store_line_wmask;
logic [LINE_SIZE-1:0]   store_line_wdata;

//Each MSHR has its own states
enum integer unsigned {
    mshr_idle,
    mshr_write,
    mshr_alloc,
    mshr_wait
} mshr_state[NUM_MSHR], mshr_state_next[NUM_MSHR];

//Front end states
enum integer unsigned {
    f_idle,
    f_tag
} f_state, f_state_next;

logic service_active;
logic [$clog2(NUM_MSHR)-1:0] service_mshr_r;
logic                        svc_valid;
logic [$clog2(NUM_MSHR)-1:0] svc_idx;

assign svc_valid = service_active ? '1 : mshr_servicable;
assign svc_idx   = service_active ? service_mshr_r : service_mshr;

always_ff @(posedge clk) begin
    if (rst) begin
        service_active <= '0;
        service_mshr_r <= '0;
    end else begin
        if (service_active) begin
            // release when the active MSHR leaves write/alloc
            if (mshr_state_next[service_mshr_r] != mshr_write &&
                mshr_state_next[service_mshr_r] != mshr_alloc)
                service_active <= '0;
        end else if (mshr_servicable) begin
            service_active <= '1;
            service_mshr_r <= service_mshr; // latch from priority encoder
        end
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_state      [i] <= mshr_idle;
            mshr_addr       [i] <= '0;
            mshr_line_wmask      [i] <= '0;
            mshr_pload      [i] <= '0;
            mshr_line_wdata      [i] <= '0;
            mshr_wb_data    [i] <= '0;
            mshr_wb_addr    [i] <= '0;
            mshr_way_s      [i] <= '0;
            mshr_line_data  [i] <= '0;    
            mshr_line_valid [i] <= '0;    
        end
        f_state <= f_idle;
    end else begin
        f_state <= f_state_next;
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_state[i] <= mshr_state_next[i];
        end
        case (f_state) 
            //Latch incoming request
            f_idle: begin
                ufp_addr_d  <= ufp_addr;
                ufp_rmask_d <= ufp_rmask;
                ufp_wmask_d <= ufp_wmask;
                ufp_pload_d <= ufp_pload;
                ufp_wdata_d <= ufp_wdata;
            end
            f_tag: begin
                //Only latch if there is an incoming request
                if (ufp_acc & csb) begin
                    ufp_addr_d  <= ufp_addr;
                    ufp_rmask_d <= ufp_rmask;
                    ufp_wmask_d <= ufp_wmask;
                    ufp_pload_d <= ufp_pload;
                    ufp_wdata_d <= ufp_wdata;
                end

                //If not a hit, the available mshr will latch for writeback
                if (mshr_available & !hit & !mshr_addr_match) begin
                    mshr_addr[free_mshr]  <= ufp_addr_d;
                    mshr_line_wmask[free_mshr] <= store_line_wmask;
                    mshr_pload[free_mshr] <= ufp_pload_d;
                    mshr_line_wdata[free_mshr] <= store_line_wdata;
                    mshr_wb_data[free_mshr] <= data_dout[way_s];
                    mshr_wb_addr[free_mshr] <= {tag_dout[way_s], ufp_addr_d[8:5], 5'd0};
                    mshr_way_s[free_mshr] <= way_s;
                end

                // New: merge store into its own preload's MSHR
                if (mshr_addr_match & !hit & (ufp_wmask_d != '0)) begin
                    mshr_addr[matching_mshr]  <= ufp_addr_d;
                    for (integer unsigned b = 0; b < unsigned'(LINE_SIZE/8); b++) begin
                        if (store_line_wmask[b]) begin
                            mshr_line_wmask[matching_mshr][b] <= '1;
                            mshr_line_wdata[matching_mshr][b*8 +: 8] <= store_line_wdata[b*8 +: 8];
                        end
                    end
                    mshr_pload[matching_mshr] <= '0;  // no longer a preload
                end

                if (mshr_addr_match & !hit & (ufp_rmask_d != '0) & mshr_pload[matching_mshr]) begin
                    mshr_pload[matching_mshr] <= '0;
                end
            end
            default: begin end 
        endcase
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_line_data  [i] <= mshr_line_data_next[i];    
            mshr_line_valid [i] <= mshr_line_valid_next[i];
        end
    end
end

//Find a free MSHR (match first available)
always_comb begin
    mshr_available = '0;
    free_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] == mshr_idle && !mshr_available) begin
            mshr_available = '1;
            free_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end

//Find a servicable MSHR (match first available)
always_comb begin
    mshr_servicable = '0;
    service_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if ((mshr_state[i] == mshr_write || mshr_state[i] == mshr_alloc) && !mshr_servicable) begin
            mshr_servicable = '1;
            service_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end    

//Find a MSHR that needs to write to SRAM (match first available)
always_comb begin
    mshr_wr_pending = '0;
    wr_pending_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if ((mshr_state[i] == mshr_wait) && !mshr_wr_pending && mshr_line_valid[i]) begin
            mshr_wr_pending = '1;
            wr_pending_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end    

//Check if any mshr matches the incoming request (only 1 should match at any given time)
always_comb begin
    mshr_addr_match = '0;
    matching_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] != mshr_idle && mshr_addr[i][31:5] == ufp_addr_d[31:5]) begin
            mshr_addr_match = '1;
            matching_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end

assign store_line_wmask = (LINE_SIZE/8)'(ufp_wmask_d) << {ufp_addr_d[4:2], 2'b0};
assign store_line_wdata = (LINE_SIZE)'(ufp_wdata_d)   << {ufp_addr_d[4:2], 5'b0};

always_comb begin
    ufp_rdata = '0;
    ufp_resp = '0;
    dfp_addr = '0;
    dfp_read = '0;
    dfp_write = '0;
    dfp_wdata = '0;

    ufp_raddr = '0;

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

    ufp_acc = '0;

    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        mshr_state_next[i] = mshr_state[i];
        mshr_line_data_next[i]  = mshr_line_data[i];
        mshr_line_valid_next[i] = mshr_line_valid[i];
    end 

    unique casez (plru_out)
        3'b00? : way_s = 2'd0;
        3'b01? : way_s = 2'd1;
        3'b1?0 : way_s = 2'd2;
        3'b1?1 : way_s = 2'd3;
        default: way_s = 2'd0;
    endcase

    unique case (f_state)
        f_idle: begin
            addr = ufp_addr[8:5];
            raw_hazard = mshr_wr_pending && (mshr_addr[wr_pending_mshr][8:5] == ufp_addr[8:5]);// && (ufp_rmask != '0);
            csb = ((ufp_wmask != '0) || (ufp_rmask != '0) || ufp_pload) & !raw_hazard;

            if (mshr_wr_pending) begin
                data_web[mshr_way_s[wr_pending_mshr]] = '1;  
                tag_web[mshr_way_s[wr_pending_mshr]] = '1;     
                addr_w    = mshr_addr[wr_pending_mshr][8:5];
                data_wmask = '1;
                if (mshr_line_wmask[wr_pending_mshr] != '0)
                    dirty_in = '1;
                data_din = mshr_line_data[wr_pending_mshr];

                for (integer unsigned b = 0; b < unsigned'(LINE_SIZE/8); b++) begin
                    if (mshr_line_wmask[wr_pending_mshr][b])
                        data_din[b*8 +: 8] = mshr_line_wdata[wr_pending_mshr][b*8 +: 8];
                end
                valid_web[mshr_way_s[wr_pending_mshr]] = '1;
                valid_in  = '1;
                tag_din   = mshr_addr[wr_pending_mshr][31:9];   
            end

            f_state_next = csb ? f_tag : f_idle;
        end
        f_tag: begin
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
                csb = ((ufp_wmask != '0) || (ufp_rmask != '0) || ufp_pload) && !raw_hazard;
                ufp_acc = '1;
                //Handle reads
                ufp_rdata = data_dout[matched_way];   //Clamp to lower word
                ufp_resp = !ufp_pload_d;
                ufp_raddr = ufp_addr_d;

                //Handle Writes
                if (ufp_wmask_d != '0) begin    
                    data_web[matched_way] = '1; 
                    tag_web[matched_way] = '1;
                    data_wmask = {28'd0, ufp_wmask_d} << ({2'b0, ufp_addr_d[4:2]} << 2);
                    data_din = {224'd0, ufp_wdata_d} << ({5'b0, ufp_addr_d[4:2]} << 5);
                    dirty_in = '1;
                end

                for (integer unsigned i = 0; i < 32; i++) begin
                    if (data_wmask[i])
                        ufp_rdata[i*8 +: 8] = data_din[i*8 +: 8];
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

                f_state_next = csb ? f_tag : f_idle;
            end else begin
                //Handle MSHR
                csb = ((ufp_wmask != '0) || (ufp_rmask != '0) || ufp_pload);
                f_state_next = csb ? f_tag : f_idle;
                if (mshr_addr_match && (ufp_wmask_d == '0)) begin
                    ufp_acc = '1;
                end if (mshr_available & !mshr_addr_match) begin// & !mshr_idx_match) begin
                    ufp_acc = '1;

                    mshr_state_next[free_mshr] = dirty_out[way_s] && valid_out[way_s] ? mshr_write : mshr_alloc;

                    //Invalidate the cacheline that is writing back
                    valid_web[way_s] = '1;

                    //Update PLRU
                    plru_web = '1;
                    plru_in = plru_out;
                    case (way_s)
                        2'd0: begin plru_in[2] = '1;  plru_in[1] = '1; end
                        2'd1: begin plru_in[2] = '1;  plru_in[1] = '0; end
                        2'd2: begin plru_in[2] = '0;  plru_in[0] = '1; end
                        2'd3: begin plru_in[2] = '0;  plru_in[0] = '0; end
                    endcase
                end else begin
                    csb = '0;
                    f_state_next = f_idle;
                end
            end
        end
        default: f_state_next = f_idle;
    endcase

    if (svc_valid) begin case (mshr_state[svc_idx])
        mshr_write: begin
            dfp_addr  = {mshr_wb_addr[svc_idx][31:5], 5'd0};
            dfp_write = '1;
            dfp_wdata = mshr_wb_data[svc_idx];
            mshr_state_next[svc_idx] = dfp_acc ? mshr_alloc : mshr_write;
        end
        mshr_alloc: begin
            dfp_addr = {mshr_addr[svc_idx][31:5], 5'd0};
            dfp_read = '1;
            mshr_state_next[svc_idx] = dfp_acc ? mshr_wait : mshr_alloc;
        end
        default: ;
    endcase end

    //DFP Response Checks (only one of these should be true at a time)
    dfp_dcache_match = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] == mshr_wait) begin
            if (dfp_resp && dcache_raddr[31:5] == mshr_addr[i][31:5]) begin
                mshr_line_valid_next[i] = '1;
                mshr_line_data_next[i] = dfp_rdata;
                dfp_dcache_match = '1;
            end 
        end
    end

    //Send to idle once we can write to SRAM
    if (mshr_wr_pending && (f_state == f_idle)) begin
        mshr_state_next[wr_pending_mshr] = mshr_idle;
        mshr_line_valid_next[wr_pending_mshr] = '0;

        //Send result to output
        ufp_resp = !mshr_pload[wr_pending_mshr];
        ufp_raddr = mshr_addr[wr_pending_mshr];
        ufp_rdata = data_din;
    end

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
    dp_ff_array_reg valid_array (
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
