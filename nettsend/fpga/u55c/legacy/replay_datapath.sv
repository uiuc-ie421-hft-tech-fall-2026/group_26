// Normal RV32I core with raw frame buffers. Software owns packet processing.
module replay_datapath #(
    parameter int DATA_BYTES = 16,
    parameter string ITCM_INIT_FILE = "",
    parameter string DTCM_INIT_FILE = ""
) (
    input logic clk, rst,
    input logic [63:0] timestamp, first_sequence,
    input logic s_valid, s_sop, s_eop,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    output logic s_ready,
    output logic armed, rx_busy, finished, halted,
    output logic [31:0] feed_fault, exit_status, fault_pc, fault_value,
    output logic [2:0] fault_code,
    output logic m_valid, m_eop, tx_launch,
    input logic m_ready,
    output logic [8*DATA_BYTES-1:0] m_data,
    output logic [63:0] packet_ingress
);
    import nettsend_v1_pkg::*;
    import tx_pkg::*;

    localparam logic [31:0] IO_BASE = 32'h5000_0000, EXIT_MAILBOX = 32'haaab_6ffc;
    localparam logic [12:0] STATUS = 13'h0000, RX_SIZE = 13'h0004, ING_LO = 13'h0008,
        ING_HI = 13'h000c, SEQ_LO = 13'h0010, SEQ_HI = 13'h0014, COMMAND = 13'h0018,
        RX_BASE = 13'h0800, TX_BASE = 13'h1000;
    localparam logic [31:0] ARM = 1, RX_RELEASE = 2, TX_SUBMIT = 3;
    localparam int RX_BEATS = NETTSEND_FRAME_SLOT_BYTES / DATA_BYTES, RX_BITS = $clog2(RX_BEATS);
    localparam int TX_WORDS = (TX_FRAME_BYTES + 3) / 4;

    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata, ram_data, io_data;
    logic [3:0] imem_rmask, dmem_rmask, dmem_wmask;
    logic imem_resp, imem_error, dmem_resp, dtcm_resp, dtcm_error;
    logic io_select, io_accept, io_pending, rx_window, tx_window, io_legal, read_io;
    logic [12:0] offset;
    logic rx_full, tx_pending, tx_complete, rx_take;
    logic [15:0] rx_length;
    logic [63:0] rx_ingress;
    logic [RX_BITS-1:0] rx_index;
    logic [DATA_BYTES*8-1:0] rx_buffer [RX_BEATS];
    logic [31:0] tx_buffer [TX_WORDS];
    logic [TX_FRAME_BYTES*8-1:0] frame_data;

    cpu_pipeline cpu (
        .clk, .rst, .imem_addr, .imem_rmask, .imem_rdata, .imem_resp,
        .dmem_addr, .dmem_rmask, .dmem_wmask, .dmem_rdata, .dmem_wdata, .dmem_resp,
        .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(), .pkt_addr(), .pkt_rdata(32'd0)
    );
    tcm_bank #(.BASE(NETTSEND_RESET_PC), .BYTES(NETTSEND_ITCM_BYTES),
               .READ_ONLY(1), .INIT_FILE(ITCM_INIT_FILE)) itcm (
        .clk, .rst, .addr(imem_addr), .rmask(imem_rmask), .wmask(4'd0),
        .wdata(32'd0), .rdata(imem_rdata), .resp(imem_resp), .error(imem_error)
    );
    tcm_bank #(.BASE(32'haaab0000), .BYTES(NETTSEND_DTCM_BYTES), .INIT_FILE(DTCM_INIT_FILE)) dtcm (
        .clk, .rst, .addr(dmem_addr), .rmask(io_select ? 4'd0 : dmem_rmask),
        .wmask(io_select ? 4'd0 : dmem_wmask), .wdata(dmem_wdata), .rdata(ram_data),
        .resp(dtcm_resp), .error(dtcm_error)
    );

    assign offset = dmem_addr[12:0];
    assign io_select = (dmem_addr - IO_BASE) < 32'h2000;
    assign io_accept = !rst && !halted && io_select && !io_pending && (|dmem_rmask || |dmem_wmask);
    assign read_io = |dmem_rmask;
    assign rx_window = offset >= RX_BASE && offset < RX_BASE + 13'(NETTSEND_FRAME_SLOT_BYTES);
    assign tx_window = offset >= TX_BASE && offset < TX_BASE + 13'(4*TX_WORDS);
    assign dmem_resp = io_select ? io_pending : dtcm_resp;
    assign dmem_rdata = io_select ? io_data : ram_data;
    assign io_legal = read_io ?
        ((rx_window && rx_full) || offset inside {STATUS, RX_SIZE, ING_LO, ING_HI, SEQ_LO, SEQ_HI}) :
        (dmem_wmask == 4'hf && ((tx_window && !tx_pending) ||
            (offset == COMMAND && ((dmem_wdata == ARM && !armed) ||
                (dmem_wdata == RX_RELEASE && rx_full) || (dmem_wdata == TX_SUBMIT && rx_full && !tx_pending)))));

    assign rx_busy = rx_full || rx_index != 0;
    assign s_ready = !rst && armed && !rx_full && !halted;
    assign rx_take = s_valid && s_ready;
    assign feed_fault = finished ? exit_status : 0;
    for (genvar byte_no = 0; byte_no < TX_FRAME_BYTES; byte_no++) begin : tx_byte
        assign frame_data[8*(TX_FRAME_BYTES - byte_no) - 1 -: 8] = tx_buffer[byte_no/4][8*(byte_no%4) +: 8];
    end
    tx_stream_adapter #(.FRAME_BYTES(TX_FRAME_BYTES), .DATA_BYTES(DATA_BYTES)) egress (
        .clk, .rst, .frame_candidate(tx_pending), .frame_data,
        .frame_started(tx_launch), .frame_completed(tx_complete),
        .m_valid, .m_ready, .m_data, .m_keep(), .m_sop(), .m_eop
    );

    // RX is a synchronous local RAM from software's point of view.
    always_ff @(posedge clk) begin
        if (rx_take) rx_buffer[rx_index] <= s_data;
        if (io_accept && io_legal && !read_io && tx_window)
            tx_buffer[$clog2(TX_WORDS)'(offset >> 2)] <= dmem_wdata;
        if (io_accept && read_io) case (offset)
            STATUS:  io_data <= {30'd0, !tx_pending, rx_full};
            RX_SIZE: io_data <= 32'(rx_length);
            ING_LO:  io_data <= rx_ingress[31:0];
            ING_HI:  io_data <= rx_ingress[63:32];
            SEQ_LO:  io_data <= first_sequence[31:0];
            SEQ_HI:  io_data <= first_sequence[63:32];
            default: io_data <= rx_buffer[RX_BITS'(32'(offset - RX_BASE) / DATA_BYTES)]
                [8*(int'(offset) % DATA_BYTES) +: 32];
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            armed <= 0;
            io_pending <= 0;
            rx_index <= 0;
            rx_length <= 0;
            rx_full <= 0;
            rx_ingress <= 0;
            tx_pending <= 0;
            packet_ingress <= 0;
            halted <= 0;
            fault_code <= 0;
            fault_pc <= 0;
            fault_value <= 0;
            finished <= 0;
            exit_status <= 0;
        end else begin
            io_pending <= io_accept;
            if (rx_take) begin
                if (s_sop) rx_ingress <= timestamp;
                rx_length <= rx_length + 16'($countones(s_keep));
                rx_index <= s_eop ? '0 : rx_index + 1'b1;
                if (s_eop) rx_full <= 1;
            end

            if (tx_complete) tx_pending <= 0;
            if (io_accept && io_legal && !read_io && offset == COMMAND) case (dmem_wdata)
                ARM: armed <= 1;
                RX_RELEASE: begin
                    rx_full <= 0;
                    rx_length <= 0;
                end
                TX_SUBMIT: begin
                    tx_pending <= 1;
                    packet_ingress <= rx_ingress;
                end
                default: ;
            endcase
            if (!io_select && dtcm_resp && !dtcm_error && dmem_wmask == 4'hf && dmem_addr == EXIT_MAILBOX) begin
                finished <= 1;
                exit_status <= dmem_wdata;
                armed <= 0;
            end
            if (!halted && (imem_error || dtcm_error || (io_accept && !io_legal))) begin
                halted <= 1;
                fault_code <= 3'(NETTSEND_CORE_BUS_FAULT);
                fault_pc <= imem_error ? imem_addr : 0;
                fault_value <= imem_error ? imem_addr : dmem_addr;
            end
        end
    end
endmodule
