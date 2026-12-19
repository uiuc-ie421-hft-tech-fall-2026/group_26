// Raw Ethernet offload kernel. VNx provides the PHY, FCS and clock crossings.
module nettsend_cmac_kernel (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 ap_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME ap_clk, ASSOCIATED_BUSIF S_AXI_CONTROL:S_AXIS_RX:M_AXIS_TX, ASSOCIATED_RESET ap_rst_n" *)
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
    input logic s_axi_control_rready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS_RX TDATA" *)
    input logic [511:0] s_axis_rx_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS_RX TKEEP" *)
    input logic [63:0] s_axis_rx_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS_RX TLAST" *)
    input logic s_axis_rx_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS_RX TVALID" *)
    input logic s_axis_rx_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS_RX TREADY" *)
    output logic s_axis_rx_tready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS_TX TDATA" *)
    output logic [511:0] m_axis_tx_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS_TX TKEEP" *)
    output logic [63:0] m_axis_tx_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS_TX TLAST" *)
    output logic m_axis_tx_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS_TX TVALID" *)
    output logic m_axis_tx_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS_TX TREADY" *)
    input logic m_axis_tx_tready
);
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
    import nettsend_cmac_config::*;

    localparam logic [15:0] COMMAND = 16'h00, STATUS = 16'h04, FIRST_SEQ_LO = 16'h08,
        FIRST_SEQ_HI = 16'h0c, RX_FRAMES = 16'h10, TX_FRAMES = 16'h14, FEED_FAULT = 16'h18,
        CPU_FAULT = 16'h1c, CPU_FAULT_PC = 16'h20, EXIT_STATUS = 16'h24,
        FIRST_INGRESS_LO = 16'h28, FIRST_INGRESS_HI = 16'h2c,
        FIRST_LAUNCH_LO = 16'h30, FIRST_LAUNCH_HI = 16'h34;

    localparam logic [1:0] AXI_OKAY = 2'b00, AXI_SLVERR = 2'b10;
    localparam logic [63:0] DEFAULT_SEQUENCE = 64'h0220_f00d_ffff_fffc;
    // fpga/u55c/mailbox.ld reserves this word for the firmware return value.
    localparam logic [31:0] EXIT_MAILBOX = 32'haaab_6ffc;
    localparam tx_network_config_t NETWORK = '{
        source_mac: CMAC_SOURCE_MAC, destination_mac: CMAC_PEER_MAC,
        source_ip: NETTSEND_TX_LAB.source_ip, destination_ip: NETTSEND_TX_LAB.destination_ip,
        source_port: NETTSEND_TX_LAB.source_port, destination_port: NETTSEND_TX_LAB.destination_port,
        ttl: NETTSEND_TX_LAB.ttl
    };

    logic have_aw, have_w, write_pending, write_ok, start, soft_reset;
    logic [15:0] write_address;
    logic [31:0] write_data;
    logic [3:0] write_strobes;

    logic running, rst, armed, finished, halted, rx_busy, tx_busy, core_tx_busy, config_ready, config_sent;
    logic [31:0] feed_fault, fault_pc, exit_status, rx_frames, tx_frames;
    logic [2:0] fault_code;
    logic [63:0] timestamp, first_sequence, first_ingress, first_launch;
    logic frame_open, frame_forward, forward_rx, rx_ready, rx_take, tx_launch;
    logic tx_valid, tx_ready, tx_last, tx_sop, tx_take;
    logic [511:0] tx_data;
    logic [63:0] tx_keep;
    feed_config_t config_data;
    feed_symbol_t config_symbols [4];
    ticket_command_t launch_command;
    core_trace_t trace;

    assign config_data = '{source_ip: 32'hc000_020a, destination_ip: 32'hef01_0203,
        source_port: 16'd16000, destination_port: 16'd17000,
        session: 80'h4e45545453454e443031, first_sequence: first_sequence};
    assign config_symbols[0] = '{enabled: 1'b1, locate: 16'd12, symbol: 64'h2020204148504c41,
        max_ticket_price: 32'd105000, max_ticket_quantity: 32'd150};
    assign config_symbols[1] = '{enabled: 1'b1, locate: 16'd500, symbol: 64'h2020202041544542,
        max_ticket_price: 32'd104910, max_ticket_quantity: 32'd150};
    assign config_symbols[2] = '0;
    assign config_symbols[3] = '0;

    assign s_axi_control_awready = ap_rst_n && !have_aw && !s_axi_control_bvalid;
    assign s_axi_control_wready = ap_rst_n && !have_w && !s_axi_control_bvalid;
    assign s_axi_control_arready = ap_rst_n && !s_axi_control_rvalid;
    assign write_pending = have_aw && have_w && !s_axi_control_bvalid;
    assign start = write_pending && write_ok && write_address == COMMAND && write_data == 1;
    assign soft_reset = write_pending && write_ok && write_address == COMMAND && write_data == 2;
    assign rst = !ap_rst_n || !running;

    always_comb begin
        write_ok = 0;
        if (write_strobes == 4'hf) case (write_address)
            COMMAND: case (write_data)
                1: write_ok = !running;
                2: write_ok = !frame_open && !rx_busy && !tx_busy;
                default: ;
            endcase
            FIRST_SEQ_LO, FIRST_SEQ_HI: write_ok = !running;
            default: ;
        endcase
    end

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            have_aw <= 0;
            have_w <= 0;
            write_address <= 0;
            write_data <= 0;
            write_strobes <= 0;
            s_axi_control_bvalid <= 0;
            s_axi_control_bresp <= AXI_OKAY;
            s_axi_control_rvalid <= 0;
            s_axi_control_rresp <= AXI_OKAY;
            s_axi_control_rdata <= 0;
        end else begin
            if (s_axi_control_awvalid && s_axi_control_awready) begin
                have_aw <= 1;
                write_address <= s_axi_control_awaddr;
            end
            if (s_axi_control_wvalid && s_axi_control_wready) begin
                have_w <= 1;
                write_data <= s_axi_control_wdata;
                write_strobes <= s_axi_control_wstrb;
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
                s_axi_control_rresp <= AXI_OKAY;
                case (s_axi_control_araddr)
                    STATUS:           s_axi_control_rdata <= {26'd0, |feed_fault, halted, finished, tx_busy, armed, running};
                    FIRST_SEQ_LO:     s_axi_control_rdata <= first_sequence[31:0];
                    FIRST_SEQ_HI:     s_axi_control_rdata <= first_sequence[63:32];
                    RX_FRAMES:        s_axi_control_rdata <= rx_frames;
                    TX_FRAMES:        s_axi_control_rdata <= tx_frames;
                    FEED_FAULT:       s_axi_control_rdata <= feed_fault;
                    CPU_FAULT:        s_axi_control_rdata <= 32'(fault_code);
                    CPU_FAULT_PC:     s_axi_control_rdata <= fault_pc;
                    EXIT_STATUS:      s_axi_control_rdata <= exit_status;
                    FIRST_INGRESS_LO: s_axi_control_rdata <= first_ingress[31:0];
                    FIRST_INGRESS_HI: s_axi_control_rdata <= first_ingress[63:32];
                    FIRST_LAUNCH_LO:  s_axi_control_rdata <= first_launch[31:0];
                    FIRST_LAUNCH_HI:  s_axi_control_rdata <= first_launch[63:32];
                    default: begin
                        s_axi_control_rdata <= 0;
                        s_axi_control_rresp <= AXI_SLVERR;
                    end
                endcase
            end else if (s_axi_control_rvalid && s_axi_control_rready) begin
                s_axi_control_rvalid <= 0;
            end
        end
    end

    // Drain complete wire frames while disarmed. Never switch a frame between
    // the drain and datapath if firmware arms or faults during that frame.
    // An arriving frame takes priority over a reset write: forwarding raises
    // rx_busy, which rejects the reset without feeding back into forwarding.
    assign forward_rx = frame_open ? frame_forward : running && armed && !halted && !finished;
    assign s_axis_rx_tready = ap_rst_n && (!forward_rx || rx_ready);
    assign rx_take = s_axis_rx_tvalid && s_axis_rx_tready;

    // The internal serializer starts on a credit. Register one beat so the
    // external AXI stream advertises valid before the CMAC asserts ready.
    assign tx_ready = !m_axis_tx_tvalid;
    assign tx_take = m_axis_tx_tvalid && m_axis_tx_tready;
    assign tx_busy = core_tx_busy || m_axis_tx_tvalid;

    always_ff @(posedge ap_clk) begin
        if (rst) begin
            m_axis_tx_tvalid <= 0;
            m_axis_tx_tdata <= 0;
            m_axis_tx_tkeep <= 0;
            m_axis_tx_tlast <= 0;
            tx_sop <= 0;
        end else if (tx_valid && tx_ready) begin
            m_axis_tx_tvalid <= 1;
            m_axis_tx_tdata <= tx_data;
            m_axis_tx_tkeep <= tx_keep;
            m_axis_tx_tlast <= tx_last;
            tx_sop <= tx_launch;
        end else if (tx_take) begin
            m_axis_tx_tvalid <= 0;
        end
    end

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            frame_open <= 0;
            frame_forward <= 0;
        end else if (rx_take) begin
            frame_open <= !s_axis_rx_tlast;
            frame_forward <= forward_rx;
        end

        if (!ap_rst_n || soft_reset) begin
            running <= 0;
            config_sent <= 0;
            finished <= 0;
            exit_status <= 0;
            first_sequence <= DEFAULT_SEQUENCE;
            timestamp <= 0;
            first_ingress <= 0;
            first_launch <= 0;
            rx_frames <= 0;
            tx_frames <= 0;
        end else begin
            if (start) running <= 1;
            if (running) timestamp <= timestamp + 1;
            if (config_ready) config_sent <= 1;
            if (write_pending && write_ok) case (write_address)
                FIRST_SEQ_LO: first_sequence[31:0] <= write_data;
                FIRST_SEQ_HI: first_sequence[63:32] <= write_data;
                default: ;
            endcase
            if (rx_take && forward_rx && s_axis_rx_tlast) rx_frames <= rx_frames + 1;
            if (tx_launch && tx_frames == 0) first_ingress <= launch_command.ingress_timestamp;
            if (tx_take && tx_sop && tx_frames == 0) first_launch <= timestamp;
            if (tx_take && m_axis_tx_tlast) tx_frames <= tx_frames + 1;
            if (trace.valid && trace.mem_complete && trace.mem_wmask == 4'hf &&
                trace.mem_addr == EXIT_MAILBOX) begin
                finished <= 1;
                exit_status <= trace.mem_write_data;
            end
        end
    end

    nettsend_rx_system #(
        .DATA_BYTES(64), .TX_DATA_BYTES(64), .TX_NETWORK(NETWORK),
        .ITCM_INIT_FILE("nettsend_itcm.mem"), .DTCM_INIT_FILE("nettsend_dtcm.mem")
    ) system_i (
        .clk(ap_clk), .rst, .timestamp,
        .s_valid(s_axis_rx_tvalid && forward_rx), .s_ready(rx_ready),
        .s_data(s_axis_rx_tdata), .s_keep(s_axis_rx_tkeep), .s_sop(!frame_open), .s_eop(s_axis_rx_tlast),
        .s_mac_error(1'b0), .s_status(32'd0),
        .config_valid(!config_sent), .config_ready, .config_data, .config_symbols,
        .configured(), .armed, .session_closed(), .rx_busy, .epoch(), .feed_fault,
        .expected_sequence(), .occupancy(), .ticket_staging(),
        .m_valid(tx_valid), .m_ready(tx_ready), .m_data(tx_data),
        .m_keep(tx_keep), .m_sop(), .m_eop(tx_last),
        .tx_busy(core_tx_busy), .tx_launch, .tx_launch_timestamp(), .tx_launch_command(launch_command),
        .tx_occupancy(), .halted, .fault_code, .fault_pc, .fault_inst(), .fault_value(),
        .cycle_count(), .instret_count(), .trace, .events()
    );
endmodule
