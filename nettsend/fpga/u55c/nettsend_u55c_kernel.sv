// PCIe replay kernel for the U55C XDMA shell. The core sees complete frames.
module nettsend_u55c_kernel
    import nettsend_v1_pkg::*;
    import tx_pkg::*;
#(
    parameter string ITCM_INIT_FILE = "nettsend_itcm.mem",
    parameter string DTCM_INIT_FILE = "nettsend_dtcm.mem"
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 ap_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME ap_clk, ASSOCIATED_BUSIF S_AXI_CONTROL, ASSOCIATED_RESET ap_rst_n" *)
    input logic ap_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 ap_rst_n RST" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME ap_rst_n, POLARITY ACTIVE_LOW" *)
    input logic ap_rst_n,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL AWADDR" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME S_AXI_CONTROL, PROTOCOL AXI4LITE, ADDR_WIDTH 16, DATA_WIDTH 32" *)
    input logic [15:0] s_axi_control_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL AWPROT" *)
    input logic [2:0] s_axi_control_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL AWVALID" *)
    input logic s_axi_control_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL AWREADY" *)
    output logic s_axi_control_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL WDATA" *)
    input logic [31:0] s_axi_control_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL WSTRB" *)
    input logic [3:0] s_axi_control_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL WVALID" *)
    input logic s_axi_control_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL WREADY" *)
    output logic s_axi_control_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL BRESP" *)
    output logic [1:0] s_axi_control_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL BVALID" *)
    output logic s_axi_control_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL BREADY" *)
    input logic s_axi_control_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL ARADDR" *)
    input logic [15:0] s_axi_control_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL ARPROT" *)
    input logic [2:0] s_axi_control_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL ARVALID" *)
    input logic s_axi_control_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL ARREADY" *)
    output logic s_axi_control_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL RDATA" *)
    output logic [31:0] s_axi_control_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL RRESP" *)
    output logic [1:0] s_axi_control_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL RVALID" *)
    output logic s_axi_control_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI_CONTROL RREADY" *)
    input logic s_axi_control_rready
);
    localparam logic [15:0] COMMAND = 16'h00, STATUS = 16'h04, RX_LENGTH = 16'h08,
        TX_LENGTH = 16'h0c, FEED_FAULT = 16'h10, EXIT_STATUS = 16'h14,
        FIRST_SEQUENCE_LO = 16'h18, FIRST_SEQUENCE_HI = 16'h1c,
        INGRESS_LO = 16'h20, INGRESS_HI = 16'h24, LAUNCH_LO = 16'h28, LAUNCH_HI = 16'h2c,
        CPU_FAULT = 16'h30, CPU_FAULT_PC = 16'h34, CPU_FAULT_VALUE = 16'h38;
    localparam logic [31:0] START = 1, RESET = 2, RX_SUBMIT = 3, TX_RELEASE = 4;
    localparam logic [15:0] RX_BASE = 16'h0800, TX_BASE = 16'h1000;
    localparam logic [1:0] AXI_OKAY = 2'b00, AXI_SLVERR = 2'b10;
    localparam logic [63:0] DEFAULT_FIRST_SEQUENCE = 64'h0220_f00d_ffff_fffc;
    localparam int DATA_BYTES = 16, RX_BEATS = NETTSEND_FRAME_SLOT_BYTES / DATA_BYTES;
    localparam int RX_INDEX_BITS = $clog2(RX_BEATS);
    localparam int TX_BEATS = (TX_FRAME_BYTES + DATA_BYTES - 1) / DATA_BYTES;
    localparam int TX_INDEX_BITS = $clog2(TX_BEATS);
    logic [63:0] first_sequence, timestamp, tx_ingress, tx_launch_time, packet_ingress;
    logic running, finished, halted, armed, rx_busy, core_reset;
    logic [31:0] exit_status, feed_fault, fault_pc, fault_value;
    logic [2:0] fault_code;

    logic have_aw, have_w, write_pending, write_ok, start, reset, submit, release_tx;
    logic [15:0] write_addr;
    logic [31:0] write_data, read_data;
    logic [3:0] write_strb;
    logic read_ok, rx_write, tx_read;
    logic [TX_INDEX_BITS-1:0] tx_read_index;

    logic [127:0] rx_buffer [RX_BEATS], tx_buffer [TX_BEATS];
    logic [127:0] rx_data, tx_data;
    logic [15:0] rx_length, rx_keep;
    logic [RX_INDEX_BITS-1:0] rx_index, rx_fetch_index, rx_last_index;
    logic [TX_INDEX_BITS-1:0] tx_index;
    logic rx_active, rx_valid, rx_ready, rx_fetch, rx_take, rx_eop;
    logic tx_valid, tx_ready, tx_eop, tx_full, tx_launch;

    // Capture address and data independently and hold responses under backpressure.
    assign s_axi_control_awready = ap_rst_n && !have_aw && !s_axi_control_bvalid;
    assign s_axi_control_wready = ap_rst_n && !have_w && !s_axi_control_bvalid;
    assign s_axi_control_arready = ap_rst_n && !s_axi_control_rvalid;
    assign write_pending = have_aw && have_w && !s_axi_control_bvalid;
    assign rx_write = write_addr >= RX_BASE &&
        write_addr < RX_BASE + 16'(NETTSEND_FRAME_SLOT_BYTES) && write_addr[1:0] == 0;
    assign start = write_pending && write_ok && write_addr == COMMAND && write_data == START;
    assign reset = write_pending && write_ok && write_addr == COMMAND && write_data == RESET;
    assign submit = write_pending && write_ok && write_addr == COMMAND && write_data == RX_SUBMIT;
    assign release_tx = write_pending && write_ok && write_addr == COMMAND && write_data == TX_RELEASE;

    always_comb begin
        write_ok = rx_write && !rx_active;
        if (write_strb == 4'hf) case (write_addr)
            COMMAND: case (write_data)
                START:      write_ok = !running;
                RESET:      write_ok = 1;
                RX_SUBMIT:  write_ok = running && armed && !finished && !halted && !rx_active && rx_length != 0;
                TX_RELEASE: write_ok = tx_full;
                default:    write_ok = 0;
            endcase
            RX_LENGTH: write_ok = !rx_active && write_data <= NETTSEND_MAX_FRAME_BYTES;
            FIRST_SEQUENCE_LO, FIRST_SEQUENCE_HI: write_ok = !running;
            default: ;
        endcase
    end

    assign tx_read = tx_full && s_axi_control_araddr >= TX_BASE &&
        s_axi_control_araddr < TX_BASE + 16'(((TX_FRAME_BYTES + 3) / 4) * 4) &&
        s_axi_control_araddr[1:0] == 0;
    assign tx_read_index = TX_INDEX_BITS'(s_axi_control_araddr >> 4);

    always_comb begin
        read_ok = 1;
        read_data = 0;
        case (s_axi_control_araddr)
            STATUS: read_data = {24'd0, |feed_fault, halted, finished, tx_full,
                                 rx_busy, rx_active, armed, running};
            RX_LENGTH: read_data = 32'(rx_length);
            TX_LENGTH: read_data = tx_full ? 32'(TX_FRAME_BYTES) : 32'd0;
            FEED_FAULT: read_data = feed_fault;
            EXIT_STATUS: read_data = exit_status;
            FIRST_SEQUENCE_LO: read_data = first_sequence[31:0];
            FIRST_SEQUENCE_HI: read_data = first_sequence[63:32];
            INGRESS_LO: read_data = tx_ingress[31:0];
            INGRESS_HI: read_data = tx_ingress[63:32];
            LAUNCH_LO: read_data = tx_launch_time[31:0];
            LAUNCH_HI: read_data = tx_launch_time[63:32];
            CPU_FAULT: read_data = 32'(fault_code);
            CPU_FAULT_PC: read_data = fault_pc;
            CPU_FAULT_VALUE: read_data = fault_value;
            default: begin
                read_ok = tx_read;
                if (tx_read) read_data = tx_buffer[tx_read_index][32*s_axi_control_araddr[3:2] +: 32];
            end
        endcase
    end

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            have_aw <= 0;
            have_w <= 0;
            write_addr <= 0;
            write_data <= 0;
            write_strb <= 0;
            s_axi_control_bvalid <= 0;
            s_axi_control_bresp <= AXI_OKAY;
            s_axi_control_rvalid <= 0;
            s_axi_control_rresp <= AXI_OKAY;
            s_axi_control_rdata <= 0;
        end else begin
            if (s_axi_control_awvalid && s_axi_control_awready) begin
                have_aw <= 1;
                write_addr <= s_axi_control_awaddr;
            end
            if (s_axi_control_wvalid && s_axi_control_wready) begin
                have_w <= 1;
                write_data <= s_axi_control_wdata;
                write_strb <= s_axi_control_wstrb;
            end
            if (write_pending) begin
                have_aw <= 0;
                have_w <= 0;
                s_axi_control_bvalid <= 1;
                s_axi_control_bresp <= write_ok ? AXI_OKAY : AXI_SLVERR;
            end else if (s_axi_control_bvalid && s_axi_control_bready) begin
                s_axi_control_bvalid <= 0;
            end
            if (s_axi_control_arvalid && s_axi_control_arready) begin
                s_axi_control_rvalid <= 1;
                s_axi_control_rresp <= read_ok ? AXI_OKAY : AXI_SLVERR;
                s_axi_control_rdata <= read_data;
            end else if (s_axi_control_rvalid && s_axi_control_rready) begin
                s_axi_control_rvalid <= 0;
            end
        end
    end

    assign core_reset = !ap_rst_n || !running || reset;
    assign rx_take = rx_valid && rx_ready;
    assign rx_fetch = rx_active && (!rx_valid || (rx_take && !rx_eop));
    assign rx_fetch_index = rx_index + RX_INDEX_BITS'(rx_valid);
    assign rx_last_index = RX_INDEX_BITS'((rx_length - 16'd1) >> 4);
    assign rx_eop = rx_index == rx_last_index;
    assign rx_keep = rx_eop && rx_length[3:0] != 0 ? (16'hffff >> (5'd16 - {1'b0, rx_length[3:0]})) : 16'hffff;
    assign tx_ready = running && !tx_full;

    // A registered wide read lets the staged ingress frame run at one beat per cycle.
    always_ff @(posedge ap_clk) begin
        if (write_pending && write_ok && rx_write && ap_rst_n)
            for (int lane = 0; lane < DATA_BYTES; lane++)
                if (write_addr[3:2] == 2'(lane / 4) && write_strb[lane % 4])
                    rx_buffer[write_addr[RX_INDEX_BITS+3:4]][8*lane +: 8] <= write_data[8*(lane % 4) +: 8];
        if (rx_fetch) rx_data <= rx_buffer[rx_fetch_index];
        if (tx_valid && tx_ready) tx_buffer[tx_index] <= tx_data;
    end

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n || reset) begin
            running <= 0;
            first_sequence <= DEFAULT_FIRST_SEQUENCE;
            timestamp <= 0;
            rx_length <= 0;
            rx_active <= 0;
            rx_valid <= 0;
            rx_index <= 0;
            tx_index <= 0;
            tx_full <= 0;
            tx_ingress <= 0;
            tx_launch_time <= 0;
        end else begin
            if (start) running <= 1;
            if (running) timestamp <= timestamp + 1;
            if (write_pending && write_ok) case (write_addr)
                RX_LENGTH: rx_length <= write_data[15:0];
                FIRST_SEQUENCE_LO: first_sequence[31:0] <= write_data;
                FIRST_SEQUENCE_HI: first_sequence[63:32] <= write_data;
                default: ;
            endcase

            if (submit) begin
                rx_active <= 1;
                rx_index <= 0;
            end
            if (rx_fetch) begin
                rx_valid <= 1;
                rx_index <= rx_fetch_index;
            end else if (rx_take) begin
                rx_valid <= 0;
                rx_active <= 0;
            end

            if (release_tx) tx_full <= 0;
            if (tx_launch) begin
                tx_ingress <= packet_ingress;
                tx_launch_time <= timestamp;
            end
            if (tx_valid && tx_ready) begin
                tx_index <= tx_eop ? '0 : tx_index + 1'b1;
                if (tx_eop) tx_full <= 1;
            end
        end
    end

    replay_datapath #(
        .DATA_BYTES(DATA_BYTES),
        .ITCM_INIT_FILE(ITCM_INIT_FILE), .DTCM_INIT_FILE(DTCM_INIT_FILE)
    ) datapath (
        .clk(ap_clk), .rst(core_reset), .timestamp, .first_sequence,
        .s_valid(rx_valid), .s_ready(rx_ready), .s_data(rx_data), .s_keep(rx_keep),
        .s_sop(rx_index == 0), .s_eop(rx_eop),
        .armed, .rx_busy, .feed_fault, .finished, .exit_status, .halted, .fault_code, .fault_pc, .fault_value,
        .m_valid(tx_valid), .m_ready(tx_ready), .m_data(tx_data), .m_eop(tx_eop), .tx_launch, .packet_ingress
    );
endmodule
