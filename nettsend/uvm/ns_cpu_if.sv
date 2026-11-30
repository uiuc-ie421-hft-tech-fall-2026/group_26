// Verification interface for the current (legacy packet-window) CPU.
// Instantiate this interface in a UVM top and connect its signals directly to
// cpu_pipeline.  The response-side signals are driven by memory/packet agents.
interface ns_cpu_if(input logic clk);
    localparam int MAX_PACKET_FRAMES = 16;
    localparam int MAX_PACKET_BYTES = 2048;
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
    byte unsigned packet_bytes [MAX_PACKET_FRAMES][MAX_PACKET_BYTES];
    int unsigned packet_lengths [MAX_PACKET_FRAMES];
    int unsigned packet_count = 0;
    int unsigned packet_cursor = 0;

    function automatic byte unsigned packet_byte(int unsigned frame, int unsigned offset);
        if (frame >= packet_count || offset >= packet_lengths[frame] ||
            offset >= MAX_PACKET_BYTES) return 0;
        return packet_bytes[frame][offset];
    endfunction

    function automatic void load_packet_byte(int unsigned frame, int unsigned offset,
                                              byte unsigned value);
        if (frame < MAX_PACKET_FRAMES && offset < MAX_PACKET_BYTES)
            packet_bytes[frame][offset] = value;
    endfunction

    function automatic void publish_packet(int unsigned length);
        if (packet_count < MAX_PACKET_FRAMES && length <= MAX_PACKET_BYTES) begin
            packet_lengths[packet_count] = length;
            packet_count++;
        end
    endfunction

    assign pkt_valid = packet_cursor < packet_count;
    assign pkt_len = pkt_valid ? 16'(packet_lengths[packet_cursor]) : 16'd0;
    always_comb begin
        pkt_rdata = '0;
        for (int i = 0; i < 4; i++)
            pkt_rdata[8*i +: 8] = packet_byte(packet_cursor, int'(pkt_addr) + i);
    end
    always_ff @(posedge clk) begin
        if (rst) packet_cursor <= 0;
        else if (pkt_pop && pkt_valid) packet_cursor <= packet_cursor + 1;
    end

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
