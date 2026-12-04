module ns_e2e_tb;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
    import rv32i_types::*;
    import ns_e2e_uvm_pkg::*;

    logic clk=0;always #5 clk=~clk;
    ns_e2e_if vif(clk);
    always_ff @(posedge clk)vif.timestamp<=vif.rst?64'h1020_3040_ffff_fef0:vif.timestamp+64'd1;

    nettsend_rx_system #(.DATA_BYTES(16),.SYMBOL_COUNT(3)) dut (
        .clk(clk),.rst(vif.rst),.timestamp(vif.timestamp),
        .s_valid(vif.s_valid),.s_ready(vif.s_ready),.s_data(vif.s_data),.s_keep(vif.s_keep),
        .s_sop(vif.s_sop),.s_eop(vif.s_eop),.s_mac_error(vif.s_mac_error),.s_status(vif.s_status),
        .config_valid(vif.config_valid),.config_ready(vif.config_ready),.config_data(vif.config_data),
        .config_symbols(vif.config_symbols),.configured(vif.configured),.armed(vif.armed),
        .session_closed(vif.session_closed),.rx_busy(vif.rx_busy),.epoch(vif.epoch),.feed_fault(vif.feed_fault),
        .expected_sequence(vif.expected_sequence),.occupancy(vif.occupancy),.ticket_staging(vif.ticket_staging),
        .m_valid(vif.m_valid),.m_ready(vif.m_ready),.m_data(vif.m_data),.m_keep(vif.m_keep),
        .m_sop(vif.m_sop),.m_eop(vif.m_eop),.tx_busy(vif.tx_busy),.tx_launch(vif.tx_launch),
        .tx_launch_timestamp(vif.tx_launch_timestamp),.tx_launch_command(vif.tx_launch_command),
        .tx_occupancy(vif.tx_occupancy),.halted(vif.halted),.fault_code(vif.fault_code),
        .fault_pc(vif.fault_pc),.fault_inst(vif.fault_inst),.fault_value(vif.fault_value),
        .cycle_count(vif.cycle_count),.instret_count(vif.instret_count),.trace(vif.trace),.events(vif.events)
    );
    assign vif.send_successes=dut.send_successes;
    assign vif.send_rejections=dut.send_rejections;
    assign vif.tx_packets=dut.registers.tx_packets;

    core_checker #(.CSR_PATH("sim/obj_uvm_e2e/csr.csv")) cpu_checker (
        .clk(clk),.rst(vif.rst),.halted(vif.halted),.cycle_count(vif.cycle_count),
        .instret_count(vif.instret_count),.trace(vif.trace),.events(vif.events)
    );

    initial begin
        string itcm_path,dtcm_path,test_name;
        logic [31:0] exit_addr;
        vif.rst=1;vif.timestamp=0;vif.s_valid=0;vif.s_data=0;vif.s_keep=0;vif.s_sop=0;vif.s_eop=0;
        vif.s_mac_error=0;vif.s_status=0;vif.config_valid=0;vif.config_data='0;
        vif.config_symbols[0]='0;vif.config_symbols[1]='0;vif.config_symbols[2]='0;vif.m_ready=0;
        if(!$value$plusargs("ITCM=%s",itcm_path)||!$value$plusargs("DTCM=%s",dtcm_path)||
           !$value$plusargs("EXIT_PC=%h",exit_addr))$fatal(1,"missing firmware images or exit PC");
        $readmemh(itcm_path,dut.cpu.itcm.words);$readmemh(dtcm_path,dut.cpu.dtcm.words);
        vif.exit_pc={32'd0,exit_addr};
        uvm_config_db#(virtual ns_e2e_if)::set(null,"uvm_test_top*","vif",vif);
        test_name="ns_e2e_test";void'($value$plusargs("UVM_TESTNAME=%s",test_name));run_test(test_name);
    end
endmodule
