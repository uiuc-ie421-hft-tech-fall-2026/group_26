// Local-memory alternative to the cached cpu.sv wrapper.
module cpu_tcm
import rv32i_types::*;
import nettsend_v1_pkg::*;
#(
    parameter string ITCM_INIT_FILE = "",
    parameter string DTCM_INIT_FILE = "",
    parameter bit PACKET_V1 = 0
) (
    input  logic clk, rst,
    input  logic pkt_valid,
    input  logic [15:0] pkt_len,
    output logic pkt_pop,
    output logic [15:0] pkt_addr,
    input  logic [31:0] pkt_rdata,
    input message_context_t pkt_context,
    output logic pkt_release_valid,
    input logic pkt_release_ready,
    output release_request_t pkt_release,
    output logic pkt_req_valid,
    input logic pkt_req_ready,
    output pkt_request_t pkt_req,
    input logic pkt_rsp_valid,
    output logic pkt_rsp_ready,
    input pkt_response_t pkt_rsp,
    output pkt_fault_t pkt_read_fault,
    output logic [31:0] pkt_status,
    output logic halted,
    output logic [2:0] fault_code,
    output logic [31:0] fault_pc, fault_inst, fault_value,
    output logic [63:0] cycle_count, instret_count,
    output core_trace_t trace,
    output core_events_t events
);
    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata;
    logic [3:0] imem_rmask, dmem_rmask, dmem_wmask;
    logic imem_resp, imem_error, dmem_resp, dmem_error;

    cpu_pipeline #(.PACKET_V1(PACKET_V1)) cpu_pipeline_i (.*);

    tcm_bank #(.BASE(NETTSEND_RESET_PC), .BYTES(NETTSEND_ITCM_BYTES),
               .READ_ONLY(1), .INIT_FILE(ITCM_INIT_FILE)) itcm (
        .clk(clk), .rst(rst), .addr(imem_addr), .rmask(imem_rmask),
        .wmask(4'd0), .wdata(32'd0), .rdata(imem_rdata), .resp(imem_resp), .error(imem_error)
    );
    tcm_bank #(.BASE(32'haaab0000), .BYTES(NETTSEND_DTCM_BYTES),
               .INIT_FILE(DTCM_INIT_FILE)) dtcm (
        .clk(clk), .rst(rst), .addr(dmem_addr), .rmask(dmem_rmask),
        .wmask(dmem_wmask), .wdata(dmem_wdata), .rdata(dmem_rdata), .resp(dmem_resp), .error(dmem_error)
    );
endmodule
