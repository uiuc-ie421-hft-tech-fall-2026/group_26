// Passive verification interface for the current (legacy packet-window) CPU.
// Instantiate this interface in a UVM top and connect its signals directly to
// cpu_pipeline.  The response-side signals are driven by memory/packet agents.
interface ns_cpu_if(input logic clk);
    logic rst;

    logic [31:0] imem_addr;
    logic [3:0]  imem_rmask;
    logic [31:0] imem_rdata;
    logic        imem_resp;
    logic        imem_error;

    logic [31:0] dmem_addr;
    logic [3:0]  dmem_rmask;
    logic [3:0]  dmem_wmask;
    logic [31:0] dmem_wdata;
    logic [31:0] dmem_rdata;
    logic        dmem_resp;
    logic        dmem_error;

    logic        pkt_valid;
    logic [15:0] pkt_len;
    logic        pkt_pop;
    logic [15:0] pkt_addr;
    logic [31:0] pkt_rdata;

    logic        halted;
    logic [2:0]  fault_code;
    logic [31:0] fault_pc;
    logic [31:0] fault_inst;
    logic [31:0] fault_value;
    logic [63:0] cycle_count;
    logic [63:0] instret_count;

    // Flattened core_trace_t, so this interface is independent of package
    // compile order and can be connected to either cpu_pipeline or cpu.
    logic        trace_valid;
    logic [63:0] trace_order;
    logic [31:0] trace_pc, trace_next_pc, trace_inst;
    logic        trace_reg_write;
    logic [4:0]  trace_rd;
    logic [31:0] trace_rd_data;
    logic        trace_mem_complete;
    logic [31:0] trace_mem_addr, trace_mem_write_data, trace_mem_read_data;
    logic [3:0]  trace_mem_rmask, trace_mem_wmask;
    logic        trace_pkt_read, trace_pkt_pop, trace_ticket_enqueue;
    logic [31:0] trace_pkt_offset;

    logic        event_mem_complete;
    logic [63:0] event_mem_order;
    logic        event_pkt_read, event_pkt_pop;
    logic [63:0] event_pkt_order;
    logic        event_csr_sample;
    logic [63:0] event_csr_order;
    logic [11:0] event_csr_address;
    logic        event_ticket_enqueue;
endinterface
