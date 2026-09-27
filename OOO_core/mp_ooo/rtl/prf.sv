/*
    MODULE DESCRIPTION

    PHYSICAL REGISTER FILE

    LARGER THAN RETIRED REGISTER FILE
    PARAMETRIZABLE & MULTIPLE WRITE PORTS

*/

module prf 
import params::*;
#(
    parameter NUM_WRITE_PORTS = CDB_NUM-1,
    parameter NUM_VALID_WRITE_PORTS = BACKEND_WIDTH,
    parameter NUM_VALID_READ_PORTS = BACKEND_WIDTH,
    parameter NUM_READ_PORTS = TOTAL_FU_NUM
)(
    input   logic           clk,
    input   logic           rst,

    //Default Data Ports
    input   logic                        regf_we[NUM_WRITE_PORTS],
    input   logic   [31:0]               rd_data[NUM_WRITE_PORTS],
    input   logic   [PRF_DEPTH_LOG2-1:0] rs1_addr[TOTAL_RS1_NUM],  
    input   logic   [PRF_DEPTH_LOG2-1:0] rs2_addr[TOTAL_RS2_NUM],
    input   logic   [PRF_DEPTH_LOG2-1:0] rd_addr[NUM_WRITE_PORTS],
    output  logic   [31:0]               rs1_data[TOTAL_RS1_NUM], 
    output  logic   [31:0]               rs2_data[TOTAL_RS2_NUM],
    
    //Valid Write Coming from Free List
    input   logic   [PRF_DEPTH_LOG2-1:0] rd_vw_addr[NUM_VALID_WRITE_PORTS],
    input   logic                        rd_w_v[NUM_VALID_WRITE_PORTS],

    //Valid Read going out of PRF to Dispatch
    input   logic   [PRF_DEPTH_LOG2-1:0] rs1_vr_addr[NUM_VALID_READ_PORTS], 
    input   logic   [PRF_DEPTH_LOG2-1:0] rs2_vr_addr[NUM_VALID_READ_PORTS],
    output  logic                        rs1_v[NUM_VALID_READ_PORTS], 
    output  logic                        rs2_v[NUM_VALID_READ_PORTS],

    input   logic id_rn_bp,
    input   logic flush
);

    logic   [31:0]  data [PRF_SIZE-1:1];

    //Valid
    logic valid [PRF_SIZE-1:1];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 1; i < PRF_SIZE; i++) begin
                data[i] <= '0;
                valid[i] <= '1;
            end
        end else  begin

            //Set to valid if we snoop cdb
            for (integer unsigned i = 0; i < NUM_WRITE_PORTS; i++) begin
                if (regf_we[i] && rd_addr[i] != '0) begin
                    data[rd_addr[i]] <= rd_data[i];
                    valid[rd_addr[i]] <= '1;
                end
            end

            //Invalidation if freelist issues it
            for (integer unsigned i = 0; i < NUM_VALID_WRITE_PORTS; i++) begin
                if (rd_vw_addr[i] != '0 && !flush && !id_rn_bp) begin
                    valid[rd_vw_addr[i]] <= rd_w_v[i];
                end
            end
        end
    end

    always_comb begin
        for (integer unsigned i = 0; i < NUM_READ_PORTS; i++) begin
            rs1_data[i] = (rs1_addr[i] == '0) ? '0 : data[rs1_addr[i]];
            rs2_data[i] = (rs2_addr[i] == '0) ? '0 : data[rs2_addr[i]];
        end
        
        for (integer unsigned i = 0; i < NUM_VALID_READ_PORTS; i++) begin
            rs1_v[i] = (rs1_vr_addr[i] == '0) ? '1 : valid[rs1_vr_addr[i]];
            rs2_v[i] = (rs2_vr_addr[i] == '0) ? '1 : valid[rs2_vr_addr[i]]; 
        end
    end
    
endmodule : prf
