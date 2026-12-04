module baseline_core_kernel #(
    parameter string ITCM_INIT_FILE = "baseline_itcm.mem",
    parameter string DTCM_INIT_FILE = "baseline_dtcm.mem",
    parameter int unsigned TIMEOUT_CYCLES = 100000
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
    localparam logic [15:0] COMMAND = 16'h00, STATUS = 16'h04, BEST_BID = 16'h08,
                            HANDLER_CYCLES = 16'h0c, RETIRED = 16'h10, EXIT_STATUS = 16'h14,
                            ELAPSED = 16'h18;
    localparam logic [1:0] AXI_OKAY = 2'b00, AXI_SLVERR = 2'b10;
    localparam logic [27:0] MAILBOX_BASE = 28'h4000100;

    logic have_aw, have_w, write_start, write_pending, start;
    logic [15:0] write_addr;
    logic busy, done, fault;
    logic [31:0] best_bid, handler_cycles, retired, exit_status, elapsed;
    logic core_reset, inst_error, data_error, data_resp, mailbox, mailbox_access, mailbox_write;
    logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_rdata, dmem_wdata, ram_rdata;
    logic [3:0] imem_rmask, dmem_rmask, dmem_wmask;
    logic imem_resp, dmem_resp;

    // The host may send write address and data in either order.
    assign s_axi_control_awready = ap_rst_n && !have_aw && !s_axi_control_bvalid;
    assign s_axi_control_wready = ap_rst_n && !have_w && !s_axi_control_bvalid;
    assign s_axi_control_arready = ap_rst_n && !s_axi_control_rvalid;
    assign write_pending = have_aw && have_w && !s_axi_control_bvalid;
    assign start = write_pending && write_addr == COMMAND && write_start && !busy;

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            have_aw <= 0;
            have_w <= 0;
            write_start <= 0;
            write_addr <= 0;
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
                write_start <= s_axi_control_wstrb[0] && s_axi_control_wdata[0];
            end
            if (write_pending) begin
                have_aw <= 0;
                have_w <= 0;
                s_axi_control_bvalid <= 1;
                s_axi_control_bresp <= write_addr == COMMAND ? AXI_OKAY : AXI_SLVERR;
            end else if (s_axi_control_bvalid && s_axi_control_bready) begin
                s_axi_control_bvalid <= 0;
            end

            if (s_axi_control_arvalid && s_axi_control_arready) begin
                s_axi_control_rvalid <= 1;
                s_axi_control_rresp <= AXI_OKAY;
                case (s_axi_control_araddr)
                    STATUS:         s_axi_control_rdata <= {29'd0, fault, done, busy};
                    BEST_BID:       s_axi_control_rdata <= best_bid;
                    HANDLER_CYCLES: s_axi_control_rdata <= handler_cycles;
                    RETIRED:        s_axi_control_rdata <= retired;
                    EXIT_STATUS:    s_axi_control_rdata <= exit_status;
                    ELAPSED:        s_axi_control_rdata <= elapsed;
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

    assign core_reset = !ap_rst_n || !busy;
    assign mailbox = dmem_addr[31:4] == MAILBOX_BASE;
    assign mailbox_access = mailbox && ((|dmem_rmask) || (|dmem_wmask));
    assign mailbox_write = mailbox_access && dmem_rmask == 0 && dmem_wmask == 4'hf
                           && dmem_addr[1:0] == 0;
    assign dmem_resp = mailbox ? mailbox_access : data_resp;
    assign dmem_rdata = mailbox ? 32'd0 : ram_rdata;

    always_ff @(posedge ap_clk) begin
        if (!ap_rst_n || start) begin
            busy <= ap_rst_n && start;
            done <= 0;
            fault <= 0;
            elapsed <= 0;
            best_bid <= 0;
            handler_cycles <= 0;
            retired <= 0;
            exit_status <= 0;
        end else if (busy) begin
            elapsed <= elapsed + 1;
            if (inst_error || data_error || (mailbox_access && !mailbox_write)
                    || elapsed == TIMEOUT_CYCLES - 1) begin
                busy <= 0;
                done <= 1;
                fault <= 1;
            end else if (mailbox_write) begin
                case (dmem_addr[3:2])
                    2'd0: best_bid <= dmem_wdata;
                    2'd1: handler_cycles <= dmem_wdata;
                    2'd2: retired <= dmem_wdata;
                    2'd3: begin
                        exit_status <= dmem_wdata;
                        busy <= 0;
                        done <= 1;
                    end
                endcase
            end
        end
    end

    cpu_pipeline pipeline (
        .clk(ap_clk), .rst(core_reset),
        .imem_addr, .imem_rmask, .imem_rdata, .imem_resp,
        .dmem_addr, .dmem_rmask, .dmem_wmask, .dmem_rdata, .dmem_wdata, .dmem_resp,
        .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(), .pkt_addr(), .pkt_rdata(32'd0)
    );

    tcm_bank #(.BASE(32'haaaaa000), .BYTES(16384), .READ_ONLY(1), .INIT_FILE(ITCM_INIT_FILE)) itcm (
        .clk(ap_clk), .rst(core_reset), .addr(imem_addr), .rmask(imem_rmask), .wmask(4'd0),
        .wdata(32'd0), .rdata(imem_rdata), .resp(imem_resp), .error(inst_error)
    );

    tcm_bank #(.BASE(32'haaab0000), .BYTES(32768), .INIT_FILE(DTCM_INIT_FILE)) dtcm (
        .clk(ap_clk), .rst(core_reset), .addr(dmem_addr),
        .rmask(mailbox ? 4'd0 : dmem_rmask), .wmask(mailbox ? 4'd0 : dmem_wmask),
        .wdata(dmem_wdata), .rdata(ram_rdata), .resp(data_resp), .error(data_error)
    );
endmodule
